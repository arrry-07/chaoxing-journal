package com.example.studyassistant

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class FlutterCheckWorkerShutdownTest {
    private class ScheduledTimer(
        val delayMs: Long,
        private val action: () -> Unit,
    ) {
        var cancelled = false
            private set
        var fired = false
            private set

        fun cancel() {
            cancelled = true
        }

        fun fire() {
            if (!cancelled && !fired) {
                fired = true
                action()
            }
        }
    }

    private class Harness(
        cancelTimeoutMs: Long = HeadlessWorkerShutdownCoordinator.DEFAULT_CANCEL_TIMEOUT_MS,
    ) {
        val mainQueue = ArrayDeque<() -> Unit>()
        val timers = mutableListOf<ScheduledTimer>()
        val cancelFailures = mutableListOf<RuntimeException>()
        var unattachedCleanupCount = 0

        val coordinator = HeadlessWorkerShutdownCoordinator(
            dispatch = { action -> mainQueue.addLast(action) },
            scheduleTimeout = { delayMs, action ->
                val timer = ScheduledTimer(delayMs, action)
                timers.add(timer)
                val cancel: () -> Unit = { timer.cancel() }
                cancel
            },
            cancelTimeoutMs = cancelTimeoutMs,
            onUnattachedCleanup = { unattachedCleanupCount++ },
            onCancelFailure = { cancelFailures.add(it) },
        )

        fun drainMain() {
            while (mainQueue.isNotEmpty()) {
                mainQueue.removeFirst().invoke()
            }
        }
    }

    @Test
    fun onStoppedAndImmediateCleanupDeliverCancelBeforeDestroy() {
        val harness = Harness()
        val events = mutableListOf<String>()
        var cancelReply: (() -> Unit)? = null
        var destroyCount = 0

        assertTrue(
            harness.coordinator.attach(
                cancel = { onComplete ->
                    events.add("cancel")
                    cancelReply = onComplete
                },
                destroy = {
                    events.add("destroy")
                    destroyCount++
                },
            ),
        )

        // Simulate onStopped() queuing cancel + immediate cleanup, plus the
        // awakened worker thread also requesting cancel + cleanup before the
        // main handler drains.
        harness.coordinator.requestCancellation()
        harness.coordinator.requestCleanup()
        harness.coordinator.requestCancellation()
        harness.coordinator.requestCleanup()

        assertEquals(1, harness.timers.size)
        assertEquals(
            HeadlessWorkerShutdownCoordinator.DEFAULT_CANCEL_TIMEOUT_MS,
            harness.timers.single().delayMs,
        )

        harness.drainMain()
        assertEquals(listOf("cancel"), events)
        assertEquals(0, destroyCount)
        assertFalse(harness.timers.single().cancelled)

        // Dart acknowledges cancel; destroy runs strictly once afterward.
        cancelReply!!.invoke()
        assertTrue(harness.timers.single().cancelled)
        harness.drainMain()

        assertEquals(listOf("cancel", "destroy"), events)
        assertEquals(1, destroyCount)
        assertEquals(0, harness.unattachedCleanupCount)

        // Extra stop/cleanup calls after teardown remain strict no-ops.
        harness.coordinator.requestCancellation()
        harness.coordinator.requestCleanup()
        harness.drainMain()
        assertEquals(1, destroyCount)
    }

    @Test
    fun unresponsiveDartHitsBoundedTimeoutAndDestroysOnce() {
        val harness = Harness(cancelTimeoutMs = 1_500L)
        val events = mutableListOf<String>()
        var lateCancelReply: (() -> Unit)? = null
        var destroyCount = 0

        assertTrue(
            harness.coordinator.attach(
                cancel = { onComplete ->
                    events.add("cancel")
                    lateCancelReply = onComplete
                },
                destroy = {
                    events.add("destroy")
                    destroyCount++
                },
            ),
        )

        harness.coordinator.requestCancellation()
        harness.coordinator.requestCleanup()
        harness.drainMain()

        assertEquals(listOf("cancel"), events)
        assertEquals(0, destroyCount)
        assertEquals(1, harness.timers.size)

        // Dart never replies; bounded fallback timer fires and destroys engine.
        harness.timers.single().fire()
        harness.drainMain()
        assertEquals(listOf("cancel", "destroy"), events)
        assertEquals(1, destroyCount)

        // A late Dart reply after timeout cannot double-destroy.
        lateCancelReply!!.invoke()
        harness.drainMain()
        assertEquals(1, destroyCount)
    }

    @Test
    fun synchronousCancelExceptionStillDestroysOnce() {
        val harness = Harness()
        var destroyCount = 0

        assertTrue(
            harness.coordinator.attach(
                cancel = { throw IllegalStateException("channel closed") },
                destroy = { destroyCount++ },
            ),
        )

        harness.coordinator.requestCancellation()
        harness.coordinator.requestCleanup()
        harness.drainMain()

        assertEquals(1, harness.cancelFailures.size)
        assertTrue(harness.timers.single().cancelled)
        assertEquals(1, destroyCount)
    }

    @Test
    fun normalCompletionDestroysImmediatelyWithoutCancelOrTimeout() {
        val harness = Harness()
        var cancelCount = 0
        var destroyCount = 0

        assertTrue(
            harness.coordinator.attach(
                cancel = { onComplete ->
                    cancelCount++
                    onComplete()
                },
                destroy = { destroyCount++ },
            ),
        )

        harness.coordinator.requestCleanup()
        harness.drainMain()

        assertEquals(0, cancelCount)
        assertEquals(1, destroyCount)
        assertTrue(harness.timers.isEmpty())

        // Late onStopped after normal completion is a no-op.
        harness.coordinator.requestCancellation()
        harness.coordinator.requestCleanup()
        harness.drainMain()
        assertEquals(0, cancelCount)
        assertEquals(1, destroyCount)
    }

    @Test
    fun cancelReplyArrivingBeforeCleanupDefersDestroyUntilCleanup() {
        val harness = Harness()
        val events = mutableListOf<String>()

        assertTrue(
            harness.coordinator.attach(
                cancel = { onComplete ->
                    events.add("cancel")
                    onComplete()
                },
                destroy = { events.add("destroy") },
            ),
        )

        harness.coordinator.requestCancellation()
        harness.drainMain()
        assertEquals(listOf("cancel"), events)
        assertTrue(harness.timers.isEmpty())

        harness.coordinator.requestCleanup()
        harness.drainMain()
        assertEquals(listOf("cancel", "destroy"), events)
        assertTrue(harness.timers.isEmpty())
    }

    @Test
    fun stopBeforeAttachDestroysImmediatelyOnceAndSkipsCancel() {
        val harness = Harness()
        var cancelCount = 0
        var destroyCount = 0

        harness.coordinator.requestCancellation()
        harness.coordinator.requestCleanup()

        val attached = harness.coordinator.attach(
            cancel = { onComplete ->
                cancelCount++
                onComplete()
            },
            destroy = { destroyCount++ },
        )

        assertFalse(attached)
        assertEquals(0, cancelCount)
        assertEquals(1, destroyCount)

        harness.drainMain()
        assertEquals(0, cancelCount)
        assertEquals(1, destroyCount)
        assertEquals(0, harness.unattachedCleanupCount)
    }

    @Test
    fun abortAttachedStartupDestroysOnceAndSkipsQueuedCancel() {
        val harness = Harness()
        var cancelCount = 0
        var destroyCount = 0

        assertTrue(
            harness.coordinator.attach(
                cancel = { onComplete ->
                    cancelCount++
                    onComplete()
                },
                destroy = { destroyCount++ },
            ),
        )

        harness.coordinator.requestCancellation()
        harness.coordinator.requestCleanup()
        harness.coordinator.abortAttachedStartup()

        assertEquals(1, destroyCount)
        assertTrue(harness.timers.single().cancelled)

        harness.drainMain()
        assertEquals(0, cancelCount)
        assertEquals(1, destroyCount)
    }

    @Test
    fun cleanupWithoutEngineRunsUnattachedCleanupOnce() {
        val harness = Harness()

        harness.coordinator.requestCleanup()
        harness.coordinator.requestCleanup()
        harness.drainMain()

        assertEquals(1, harness.unattachedCleanupCount)
    }
}

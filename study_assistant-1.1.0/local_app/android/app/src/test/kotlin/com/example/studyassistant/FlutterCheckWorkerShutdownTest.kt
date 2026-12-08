package com.example.studyassistant

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger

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
            dispatch = { action ->
                synchronized(mainQueue) {
                    mainQueue.addLast(action)
                }
            },
            scheduleTimeout = { delayMs, action ->
                val timer = ScheduledTimer(delayMs, action)
                synchronized(timers) {
                    timers.add(timer)
                }
                val cancel: () -> Unit = { timer.cancel() }
                cancel
            },
            cancelTimeoutMs = cancelTimeoutMs,
            onUnattachedCleanup = { unattachedCleanupCount++ },
            onCancelFailure = { cancelFailures.add(it) },
        )

        fun drainMain() {
            while (true) {
                val next = synchronized(mainQueue) {
                    if (mainQueue.isEmpty()) null else mainQueue.removeFirst()
                } ?: break
                next.invoke()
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

        // Timeout MUST NOT be armed before cancel is actually attempted on main.
        assertTrue(harness.timers.isEmpty())

        harness.drainMain()
        assertEquals(listOf("cancel"), events)
        assertEquals(0, destroyCount)
        assertEquals(1, harness.timers.size)
        assertEquals(
            HeadlessWorkerShutdownCoordinator.DEFAULT_CANCEL_TIMEOUT_MS,
            harness.timers.single().delayMs,
        )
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
    fun stalledFirstCancelDispatchStillDeliversCancelBeforeTimeoutAndDestroy() {
        val mainQueue = ArrayDeque<() -> Unit>()
        val timers = mutableListOf<ScheduledTimer>()
        val events = mutableListOf<String>()
        val dispatchCalls = AtomicInteger(0)
        val firstDispatchEntered = CountDownLatch(1)
        val releaseFirstDispatch = CountDownLatch(1)
        var destroyCount = 0
        var cancelCount = 0

        val coordinator = HeadlessWorkerShutdownCoordinator(
            dispatch = { action ->
                if (dispatchCalls.incrementAndGet() == 1) {
                    // Stall Thread A after setting cancelRequested but BEFORE its
                    // runnable is enqueued on the main queue.
                    firstDispatchEntered.countDown()
                    assertTrue(releaseFirstDispatch.await(5, TimeUnit.SECONDS))
                }
                synchronized(mainQueue) {
                    mainQueue.addLast(action)
                }
            },
            scheduleTimeout = { delayMs, action ->
                val timer = ScheduledTimer(delayMs, action)
                synchronized(timers) {
                    timers.add(timer)
                }
                val cancel: () -> Unit = { timer.cancel() }
                cancel
            },
        )

        assertTrue(
            coordinator.attach(
                cancel = { onComplete ->
                    cancelCount++
                    events.add("cancel")
                    onComplete()
                },
                destroy = {
                    destroyCount++
                    events.add("destroy")
                },
            ),
        )

        val threadA = Thread {
            coordinator.requestCancellation()
        }
        threadA.start()
        assertTrue(firstDispatchEntered.await(5, TimeUnit.SECONDS))

        // While Thread A is paused before enqueueing its cancel dispatch,
        // Thread B requests cleanup. No fallback timer may be armed yet.
        coordinator.requestCleanup()
        assertTrue(synchronized(timers) { timers.isEmpty() })

        // Main drains Thread B's cleanup advance: it must send cancel FIRST,
        // and because cancel acknowledged synchronously, no fallback timer is
        // needed and destroy runs strictly once afterward.
        while (true) {
            val next = synchronized(mainQueue) {
                if (mainQueue.isEmpty()) null else mainQueue.removeFirst()
            } ?: break
            next.invoke()
        }
        assertEquals(listOf("cancel", "destroy"), events)
        assertEquals(1, cancelCount)
        assertEquals(1, destroyCount)
        assertTrue(synchronized(timers) { timers.isEmpty() })

        // Releasing Thread A after teardown cannot re-send cancel or re-destroy.
        releaseFirstDispatch.countDown()
        threadA.join(5_000)
        assertFalse(threadA.isAlive)
        while (true) {
            val next = synchronized(mainQueue) {
                if (mainQueue.isEmpty()) null else mainQueue.removeFirst()
            } ?: break
            next.invoke()
        }
        assertEquals(listOf("cancel", "destroy"), events)
        assertEquals(1, cancelCount)
        assertEquals(1, destroyCount)
    }

    @Test
    fun stalledFirstCancelDispatchWithUnresponsiveDartStillCancelsThenTimesOutOnce() {
        val mainQueue = ArrayDeque<() -> Unit>()
        val timers = mutableListOf<ScheduledTimer>()
        val events = mutableListOf<String>()
        val dispatchCalls = AtomicInteger(0)
        val firstDispatchEntered = CountDownLatch(1)
        val releaseFirstDispatch = CountDownLatch(1)
        var lateCancelReply: (() -> Unit)? = null
        var cancelCount = 0
        var destroyCount = 0

        val coordinator = HeadlessWorkerShutdownCoordinator(
            dispatch = { action ->
                if (dispatchCalls.incrementAndGet() == 1) {
                    firstDispatchEntered.countDown()
                    assertTrue(releaseFirstDispatch.await(5, TimeUnit.SECONDS))
                }
                synchronized(mainQueue) {
                    mainQueue.addLast(action)
                }
            },
            scheduleTimeout = { delayMs, action ->
                val timer = ScheduledTimer(delayMs, action)
                synchronized(timers) {
                    timers.add(timer)
                }
                val cancel: () -> Unit = { timer.cancel() }
                cancel
            },
        )

        assertTrue(
            coordinator.attach(
                cancel = { onComplete ->
                    cancelCount++
                    events.add("cancel")
                    lateCancelReply = onComplete
                },
                destroy = {
                    destroyCount++
                    events.add("destroy")
                },
            ),
        )

        val threadA = Thread {
            coordinator.requestCancellation()
        }
        threadA.start()
        assertTrue(firstDispatchEntered.await(5, TimeUnit.SECONDS))

        // Thread B calls cleanup while Thread A is still suspended before enqueue.
        coordinator.requestCleanup()
        assertTrue(synchronized(timers) { timers.isEmpty() })

        // Drain main: cancel is sent first, THEN bounded 1500ms timeout is armed.
        while (true) {
            val next = synchronized(mainQueue) {
                if (mainQueue.isEmpty()) null else mainQueue.removeFirst()
            } ?: break
            next.invoke()
        }
        assertEquals(listOf("cancel"), events)
        assertEquals(1, cancelCount)
        assertEquals(0, destroyCount)
        val timer = synchronized(timers) { timers.single() }
        assertEquals(HeadlessWorkerShutdownCoordinator.DEFAULT_CANCEL_TIMEOUT_MS, timer.delayMs)

        // Dart never responds; timer fires and destroys strictly once.
        timer.fire()
        while (true) {
            val next = synchronized(mainQueue) {
                if (mainQueue.isEmpty()) null else mainQueue.removeFirst()
            } ?: break
            next.invoke()
        }
        assertEquals(listOf("cancel", "destroy"), events)
        assertEquals(1, cancelCount)
        assertEquals(1, destroyCount)

        // Late reply and resumed Thread A remain strict no-ops.
        lateCancelReply!!.invoke()
        releaseFirstDispatch.countDown()
        threadA.join(5_000)
        assertFalse(threadA.isAlive)
        while (true) {
            val next = synchronized(mainQueue) {
                if (mainQueue.isEmpty()) null else mainQueue.removeFirst()
            } ?: break
            next.invoke()
        }
        assertEquals(listOf("cancel", "destroy"), events)
        assertEquals(1, cancelCount)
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
        assertTrue(harness.timers.isEmpty())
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
    fun cleanupArrivingAfterAsyncCancelSentArmsTimeoutAndDestroysOnce() {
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

        harness.coordinator.requestCancellation()
        harness.drainMain()
        assertEquals(listOf("cancel"), events)
        assertTrue(harness.timers.isEmpty())

        harness.coordinator.requestCleanup()
        harness.drainMain()
        assertEquals(0, destroyCount)
        assertEquals(1, harness.timers.size)

        cancelReply!!.invoke()
        assertTrue(harness.timers.single().cancelled)
        harness.drainMain()
        assertEquals(listOf("cancel", "destroy"), events)
        assertEquals(1, destroyCount)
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
        assertTrue(harness.timers.isEmpty())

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

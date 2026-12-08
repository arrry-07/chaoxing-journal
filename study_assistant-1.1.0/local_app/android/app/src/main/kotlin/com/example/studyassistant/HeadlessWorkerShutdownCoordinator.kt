package com.example.studyassistant

import java.util.concurrent.atomic.AtomicBoolean

/**
 * Coordinates cancellation and teardown for a single headless [FlutterCheckWorker]
 * engine so a stop/timeout event always invokes `BackgroundWorkerFlutterApi.cancel`
 * on the main thread before any reply timeout or engine destruction can take effect,
 * while guaranteeing bounded single-execution teardown if Dart never responds.
 */
internal class HeadlessWorkerShutdownCoordinator(
    private val dispatch: (() -> Unit) -> Unit,
    private val scheduleTimeout: (Long, () -> Unit) -> (() -> Unit),
    private val cancelTimeoutMs: Long = DEFAULT_CANCEL_TIMEOUT_MS,
    private val onUnattachedCleanup: () -> Unit = {},
    private val onCancelFailure: (RuntimeException) -> Unit = {},
) {
    private data class AttachedEngine(
        val cancel: (onComplete: () -> Unit) -> Unit,
        val destroy: () -> Unit,
    )

    private val monitor = Any()
    private var attached: AttachedEngine? = null
    private var cancelRequested = false
    private var cancelSent = false
    private var cancelCompleted = false
    private var cleanupRequested = false
    private var timeoutArmed = false
    private var cancelTimeoutHandle: (() -> Unit)? = null
    private var destroyed = false

    /**
     * Attaches a freshly configured headless engine on the main thread right before
     * starting the Dart entrypoint. Returns `false` (and tears down the engine once
     * immediately) if cancellation or cleanup was already requested.
     */
    fun attach(
        cancel: (onComplete: () -> Unit) -> Unit,
        destroy: () -> Unit,
    ): Boolean {
        var timeoutToCancel: (() -> Unit)? = null
        val rejected = synchronized(monitor) {
            if (attached != null) {
                true
            } else if (cancelRequested || cleanupRequested || destroyed) {
                destroyed = true
                cancelCompleted = true
                timeoutToCancel = cancelTimeoutHandle
                cancelTimeoutHandle = null
                true
            } else {
                attached = AttachedEngine(cancel = cancel, destroy = destroy)
                false
            }
        }
        timeoutToCancel?.invoke()
        if (rejected) {
            destroy()
            return false
        }
        return true
    }

    /**
     * Called on the main thread if `executeDartEntrypoint` throws after [attach] succeeded.
     * Tears down the engine immediately once and suppresses any queued cancellation.
     */
    fun abortAttachedStartup() {
        var timeoutToCancel: (() -> Unit)? = null
        val engineToDestroy = synchronized(monitor) {
            cleanupRequested = true
            cancelCompleted = true
            timeoutToCancel = cancelTimeoutHandle
            cancelTimeoutHandle = null
            if (destroyed) {
                null
            } else {
                destroyed = true
                attached.also { attached = null }
            }
        }
        timeoutToCancel?.invoke()
        engineToDestroy?.destroy?.invoke()
    }

    /**
     * Requests cancellation of a running Dart background isolate. Safe to call from
     * any thread and safe to call repeatedly.
     */
    fun requestCancellation() {
        val shouldSchedule = synchronized(monitor) {
            if (destroyed) {
                false
            } else {
                cancelRequested = true
                attached != null && !cancelSent && !cancelCompleted
            }
        }
        if (shouldSchedule) {
            dispatch { advanceOnMain() }
        }
    }

    /**
     * Requests teardown of the headless engine. Main-thread execution drives any
     * unsent cancellation first and only arms the bounded [cancelTimeoutMs] fallback
     * after `cancel` has actually been attempted, so a stalled caller thread can
     * never let the timeout expire before cancellation is sent.
     */
    fun requestCleanup() {
        val shouldSchedule = synchronized(monitor) {
            cleanupRequested = true
            !destroyed
        }
        if (shouldSchedule) {
            dispatch { advanceOnMain() }
        }
    }

    private fun advanceOnMain() {
        var engineToCancel: AttachedEngine? = null
        var shouldArmTimeout = false
        var engineToDestroy: AttachedEngine? = null
        var runUnattached = false
        var timeoutToCancel: (() -> Unit)? = null

        synchronized(monitor) {
            if (destroyed) {
                return
            }
            val current = attached
            if (current == null) {
                if (cleanupRequested) {
                    destroyed = true
                    timeoutToCancel = cancelTimeoutHandle
                    cancelTimeoutHandle = null
                    runUnattached = true
                }
            } else if (cancelRequested && !cancelSent && !cancelCompleted) {
                cancelSent = true
                engineToCancel = current
                if (cleanupRequested && !timeoutArmed) {
                    timeoutArmed = true
                    shouldArmTimeout = true
                }
            } else if (cancelRequested && !cancelCompleted) {
                if (cleanupRequested && !timeoutArmed) {
                    timeoutArmed = true
                    shouldArmTimeout = true
                }
            } else if (cleanupRequested) {
                destroyed = true
                timeoutToCancel = cancelTimeoutHandle
                cancelTimeoutHandle = null
                engineToDestroy = current
                attached = null
            }
        }

        timeoutToCancel?.invoke()

        val cancelTarget = engineToCancel
        if (cancelTarget != null) {
            val settled = AtomicBoolean(false)
            val complete: () -> Unit = {
                if (settled.compareAndSet(false, true)) {
                    onCancelSettled()
                }
            }
            try {
                cancelTarget.cancel(complete)
            } catch (error: RuntimeException) {
                onCancelFailure(error)
                complete()
            }
            armCancelTimeoutIfNeeded(shouldArmTimeout)
            return
        }

        if (shouldArmTimeout) {
            armCancelTimeoutIfNeeded(true)
            return
        }

        val destroyTarget = engineToDestroy
        if (destroyTarget != null) {
            destroyTarget.destroy()
        } else if (runUnattached) {
            onUnattachedCleanup()
        }
    }

    private fun armCancelTimeoutIfNeeded(requested: Boolean) {
        if (!requested) {
            return
        }
        val stillNeeded = synchronized(monitor) {
            !destroyed && !cancelCompleted && cleanupRequested && cancelTimeoutHandle == null
        }
        if (!stillNeeded) {
            return
        }
        val handle = scheduleTimeout(cancelTimeoutMs) {
            onCancelSettled()
        }
        val cancelImmediately = synchronized(monitor) {
            if (destroyed || cancelCompleted || cancelTimeoutHandle != null) {
                true
            } else {
                cancelTimeoutHandle = handle
                false
            }
        }
        if (cancelImmediately) {
            handle.invoke()
        }
    }

    private fun onCancelSettled() {
        var timeoutToCancel: (() -> Unit)? = null
        val shouldSchedule = synchronized(monitor) {
            cancelCompleted = true
            timeoutToCancel = cancelTimeoutHandle
            cancelTimeoutHandle = null
            cleanupRequested && !destroyed
        }
        timeoutToCancel?.invoke()
        if (shouldSchedule) {
            dispatch { advanceOnMain() }
        }
    }

    companion object {
        const val DEFAULT_CANCEL_TIMEOUT_MS = 1_500L
    }
}

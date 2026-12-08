package com.example.studyassistant

import java.util.concurrent.atomic.AtomicBoolean

/**
 * Coordinates cancellation and teardown for a single headless [FlutterCheckWorker]
 * engine so a stop/timeout event always gets to deliver `BackgroundWorkerFlutterApi.cancel`
 * before the engine is destroyed, while still guaranteeing bounded single-execution
 * teardown if Dart never responds.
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
    private var cancelDispatched = false
    private var cancelCompleted = false
    private var cleanupRequested = false
    private var timeoutArmed = false
    private var cancelTimeoutHandle: (() -> Unit)? = null
    private var destroyDispatched = false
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
            } else if (cancelRequested || cleanupRequested || destroyed || destroyDispatched) {
                destroyed = true
                destroyDispatched = true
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
            if (destroyed || destroyDispatched) {
                null
            } else {
                destroyDispatched = true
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
        val shouldDispatchCancel = synchronized(monitor) {
            if (destroyed || destroyDispatched) {
                false
            } else {
                cancelRequested = true
                if (attached != null && !cancelDispatched && !cancelCompleted) {
                    cancelDispatched = true
                    true
                } else {
                    false
                }
            }
        }
        if (shouldDispatchCancel) {
            dispatch { executeCancelOnMain() }
        }
    }

    /**
     * Requests teardown of the headless engine. If a cancellation is already in flight
     * for an attached engine, teardown waits for either the cancellation reply or the
     * bounded [cancelTimeoutMs] fallback before destroying the engine strictly once.
     */
    fun requestCleanup() {
        var shouldDispatchDestroy = false
        var shouldArmTimeout = false
        synchronized(monitor) {
            cleanupRequested = true
            if (destroyed || destroyDispatched) {
                return
            }
            if (attached != null && cancelRequested && !cancelCompleted) {
                if (!timeoutArmed) {
                    timeoutArmed = true
                    shouldArmTimeout = true
                }
            } else {
                destroyDispatched = true
                shouldDispatchDestroy = true
            }
        }
        if (shouldArmTimeout) {
            armCancelTimeout()
        }
        if (shouldDispatchDestroy) {
            dispatch { executeDestroyOnMain() }
        }
    }

    private fun armCancelTimeout() {
        val handle = scheduleTimeout(cancelTimeoutMs) {
            onCancelSettled()
        }
        val cancelImmediately = synchronized(monitor) {
            if (destroyed || destroyDispatched || cancelCompleted || cancelTimeoutHandle != null) {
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

    private fun executeCancelOnMain() {
        val engine = synchronized(monitor) {
            if (destroyed || destroyDispatched || cancelCompleted) {
                return
            }
            attached ?: return
        }
        val settled = AtomicBoolean(false)
        val complete: () -> Unit = {
            if (settled.compareAndSet(false, true)) {
                onCancelSettled()
            }
        }
        try {
            engine.cancel(complete)
        } catch (error: RuntimeException) {
            onCancelFailure(error)
            complete()
        }
    }

    private fun onCancelSettled() {
        var timeoutToCancel: (() -> Unit)? = null
        var shouldDispatchDestroy = false
        synchronized(monitor) {
            cancelCompleted = true
            timeoutToCancel = cancelTimeoutHandle
            cancelTimeoutHandle = null
            if (cleanupRequested && !destroyed && !destroyDispatched) {
                destroyDispatched = true
                shouldDispatchDestroy = true
            }
        }
        timeoutToCancel?.invoke()
        if (shouldDispatchDestroy) {
            dispatch { executeDestroyOnMain() }
        }
    }

    private fun executeDestroyOnMain() {
        var timeoutToCancel: (() -> Unit)? = null
        var engineToDestroy: AttachedEngine? = null
        var runUnattached = false
        synchronized(monitor) {
            if (destroyed) {
                return
            }
            destroyed = true
            timeoutToCancel = cancelTimeoutHandle
            cancelTimeoutHandle = null
            engineToDestroy = attached
            attached = null
            if (engineToDestroy == null) {
                runUnattached = true
            }
        }
        timeoutToCancel?.invoke()
        val engine = engineToDestroy
        if (engine != null) {
            engine.destroy()
        } else if (runUnattached) {
            onUnattachedCleanup()
        }
    }

    companion object {
        const val DEFAULT_CANCEL_TIMEOUT_MS = 1_500L
    }
}

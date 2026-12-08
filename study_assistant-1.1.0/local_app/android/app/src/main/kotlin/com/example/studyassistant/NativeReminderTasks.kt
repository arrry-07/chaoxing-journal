package com.example.studyassistant

import android.content.BroadcastReceiver
import android.util.Log
import com.example.studyassistant.pigeon.FlutterError
import java.util.concurrent.Executor
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean

/** Serializes broadcast receivers and notification listener DB work off the main thread. */
internal object NativeReceiverExecutor {
    private val worker = Executors.newSingleThreadExecutor { runnable ->
        Thread(runnable, "study-reminder-receiver").apply { isDaemon = true }
    }

    fun dispatchReceiver(
        pendingResult: BroadcastReceiver.PendingResult?,
        action: () -> Unit,
    ) {
        if (pendingResult == null) {
            action()
            return
        }
        try {
            worker.execute {
                try {
                    action()
                } catch (error: Throwable) {
                    runCatching {
                        Log.w("NativeReceiverExecutor", "receiver_work_failed", error)
                    }
                } finally {
                    pendingResult.finish()
                }
            }
        } catch (error: Throwable) {
            runCatching {
                Log.w("NativeReceiverExecutor", "receiver_dispatch_failed", error)
            }
            pendingResult.finish()
        }
    }

    fun executeAsync(action: () -> Unit) {
        worker.execute {
            try {
                action()
            } catch (error: Throwable) {
                runCatching {
                    Log.w("NativeReceiverExecutor", "listener_work_failed", error)
                }
            }
        }
    }

    fun awaitIdle(timeoutSeconds: Long = 5L) {
        worker.submit {}.get(timeoutSeconds, TimeUnit.SECONDS)
    }
}

/** Ordered heavy work is separate from lease waits and urgent privacy controls. */
internal class NativeReminderTasks(
    private val worker: Executor,
    private val dispatch: (() -> Unit) -> Unit,
) {
    fun <T> executePigeon(
        callback: (Result<T>) -> Unit,
        operation: () -> T,
    ) {
        val completed = AtomicBoolean(false)
        fun deliver(result: Result<T>) {
            if (completed.compareAndSet(false, true)) {
                dispatch { callback(result) }
            }
        }
        try {
            worker.execute {
                try {
                    deliver(Result.success(operation()))
                } catch (error: ReminderHistoryException) {
                    deliver(Result.failure(FlutterError(error.code, error.message, null)))
                } catch (error: FlutterError) {
                    deliver(Result.failure(error))
                } catch (error: Exception) {
                    deliver(
                        Result.failure(
                            FlutterError("background_reminder_error", error.message, null),
                        ),
                    )
                }
            }
        } catch (error: Exception) {
            deliver(
                Result.failure(
                    FlutterError("background_reminder_error", error.message, null),
                ),
            )
        }
    }
}

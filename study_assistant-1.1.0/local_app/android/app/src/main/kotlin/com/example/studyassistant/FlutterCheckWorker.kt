package com.example.studyassistant

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.util.Log
import androidx.work.Worker
import androidx.work.WorkerParameters
import com.example.studyassistant.pigeon.BackgroundWorkPayloadDto
import com.example.studyassistant.pigeon.BackgroundWorkResultDto
import com.example.studyassistant.pigeon.BackgroundWorkerFlutterApi
import com.example.studyassistant.pigeon.BackgroundWorkerHostApi
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugins.GeneratedPluginRegistrant
import java.time.Instant
import java.time.ZoneId
import java.time.ZonedDateTime
import java.util.UUID
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicReference

class FlutterCheckWorker(
    appContext: Context,
    params: WorkerParameters,
) : Worker(appContext, params) {
    private val mainHandler = Handler(Looper.getMainLooper())
    private val owner = "worker:${UUID.randomUUID()}"
    private val shutdown = HeadlessWorkerShutdownCoordinator(
        dispatch = { action -> mainHandler.post(action) },
        scheduleTimeout = { delayMs, action ->
            val runnable = Runnable { action() }
            mainHandler.postDelayed(runnable, delayMs)
            val cancel: () -> Unit = { mainHandler.removeCallbacks(runnable) }
            cancel
        },
        onUnattachedCleanup = {
            BackgroundExecutionCoordinator.releaseAllForOwner(owner)
        },
        onCancelFailure = { error ->
            Log.w(TAG, "flutter_cancel_failed:${error.javaClass.simpleName}")
        },
    )
    @Volatile private var activeLatch: CountDownLatch? = null
    @Volatile private var stopped = false
    @Volatile private var runCancelled = false
    @Volatile private var activeClaim: NotificationSignalClaim? = null

    override fun doWork(): Result {
        val reason = inputData.getString(KEY_REASON) ?: return Result.success()
        val accountHash = inputData.getString(KEY_ACCOUNT_HASH) ?: return Result.success()
        val requestedAt = inputData.getLong(KEY_REQUESTED_AT, System.currentTimeMillis())
        val expectedSessionEpoch = inputData.getLong(KEY_SESSION_EPOCH, -1L)
        val database = ReminderDatabase.get(applicationContext)
        val account = database.readAccount(accountHash)
        if (account == null ||
            !account.active ||
            expectedSessionEpoch <= 0L ||
            account.sessionEpoch != expectedSessionEpoch ||
            (reason == BackgroundWorkScheduler.REASON_DAYTIME && !account.backgroundEnabled) ||
            (reason == BackgroundWorkScheduler.REASON_NOTIFICATION && !account.listenerEnabled)
        ) {
            if (reason == BackgroundWorkScheduler.REASON_DAYTIME) {
                BackgroundWorkScheduler.reconcileAfterSystemChange(
                    applicationContext,
                    database,
                )
            }
            return Result.success()
        }
        val intervalMinutes = NativeReminderPolicy.normalizeDaytimeIntervalMinutes(
            inputData.getInt(KEY_INTERVAL_MINUTES, account.intervalMinutes),
        )

        var signalVersion = inputData.getLong(KEY_SIGNAL_VERSION, 0L)
        var claim: NotificationSignalClaim? = null
        if (reason == BackgroundWorkScheduler.REASON_NOTIFICATION) {
            val now = Instant.now()
            if (!NotificationCheckSchedulerPolicy.canClaimNow(
                    now,
                    database.lastSignalCheckAt(accountHash),
                    ZoneId.systemDefault(),
                )
            ) {
                val existing = database.notificationAttempt(accountHash)
                    ?.takeIf {
                        it.ownerWorkId == id.toString() &&
                            it.sessionEpoch == expectedSessionEpoch
                    }
                val queued = BackgroundWorkScheduler.ensureDeferredNotificationSuccessor(
                    applicationContext,
                    database,
                    accountHash,
                    expectedSessionEpoch,
                    currentWorkId = id.toString(),
                    claimToPreserve = existing?.toClaim(account.pendingSignalVersion),
                )
                if (existing != null && queued.confirmed) {
                    database.releaseNotificationAttempt(
                        existing.toClaim(account.pendingSignalVersion),
                    )
                }
                if (!queued.confirmed && !queued.notNeeded) {
                    Log.w(
                        TAG,
                        "deferred_notification_successor_not_confirmed:${queued.reasonCode}",
                    )
                    return Result.retry()
                }
                return Result.success()
            }
            // Claim before creating a FlutterEngine. Duplicate or stale work
            // exits without networking once this signal was attempted.
            val claimed = database.claimNotificationAttempt(
                accountHash,
                expectedSessionEpoch,
                ownerWorkId = id.toString(),
            )
            if (claimed == null) {
                val existing = database.notificationAttempt(accountHash)
                if (existing?.ownerWorkId == id.toString() &&
                    existing.phase == NotificationAttemptPhase.REMOTE_AUTHORIZED
                ) {
                    database.settleNotificationAttempt(
                        accountHash,
                        expectedSessionEpoch,
                        existing.claimToken,
                        ownerWorkId = id.toString(),
                    )
                }
                val followUp =
                    BackgroundWorkScheduler.scheduleNotificationFollowUpIfNeeded(
                        applicationContext,
                        database,
                        accountHash,
                        currentWorkId = id.toString(),
                    )
                return if (followUp.state == NotificationEnqueueState.FAILED) {
                    Result.retry()
                } else {
                    Result.success()
                }
            }
            claim = claimed
            activeClaim = claimed
            signalVersion = claimed.version
        }
        val startSignalVersion = if (reason == BackgroundWorkScheduler.REASON_DAYTIME) {
            account.pendingSignalVersion
        } else {
            signalVersion
        }

        if (reason == BackgroundWorkScheduler.REASON_DAYTIME &&
            !NativeReminderPolicy.isInDaytimeWindow(Instant.now())
        ) {
            BackgroundWorkScheduler.scheduleDaytimeAfterRun(
                applicationContext,
                database,
                accountHash,
                BackgroundWorkScheduler.nextWindowStart(),
                expectedSessionEpoch,
            )
            return Result.success()
        }

        val latch = CountDownLatch(1)
        activeLatch = latch
        if (stopped) {
            latch.countDown()
        }
        val completed = AtomicBoolean(false)
        val workResult = AtomicReference<BackgroundWorkResultDto?>(null)
        val payload = BackgroundWorkPayloadDto(
            reason = reason,
            accountHash = accountHash,
            sessionEpoch = account.sessionEpoch,
            requestedAt = Instant.ofEpochMilli(requestedAt).toString(),
            intervalMinutes = intervalMinutes.toLong(),
            signalVersion = signalVersion,
            leaseOwner = owner,
            workerId = id.toString(),
            claimToken = claim?.token,
        )

        mainHandler.post {
            if (stopped) {
                latch.countDown()
                return@post
            }
            var createdEngine: FlutterEngine? = null
            var attachedToShutdown = false
            try {
                val loader = FlutterInjector.instance().flutterLoader()
                loader.startInitialization(applicationContext)
                loader.ensureInitializationComplete(applicationContext, null)
                if (stopped) {
                    latch.countDown()
                    return@post
                }
                val flutterEngine = FlutterEngine(applicationContext)
                createdEngine = flutterEngine
                if (stopped) {
                    flutterEngine.destroy()
                    createdEngine = null
                    latch.countDown()
                    return@post
                }
                GeneratedPluginRegistrant.registerWith(flutterEngine)
                val messenger = flutterEngine.dartExecutor.binaryMessenger
                CloudSyncKeyStore.attach(applicationContext, messenger)
                BackgroundReminderBridge.attach(flutterEngine, applicationContext)
                val workerFlutterApi = BackgroundWorkerFlutterApi(messenger)
                BackgroundWorkerHostApi.setUp(
                    messenger,
                    object : BackgroundWorkerHostApi {
                        override fun ready() {
                            if (!stopped && !runCancelled) {
                                workerFlutterApi.run(payload) { result ->
                                    result.exceptionOrNull()?.let { error ->
                                        Log.w(TAG, "flutter_run_failed:${error.javaClass.simpleName}")
                                    }
                                }
                            } else {
                                latch.countDown()
                            }
                        }

                        override fun finished(result: BackgroundWorkResultDto) {
                            if (completed.compareAndSet(false, true)) {
                                workResult.set(result)
                            }
                            latch.countDown()
                        }
                    },
                )
                val attached = shutdown.attach(
                    cancel = { onComplete ->
                        workerFlutterApi.cancel { result ->
                            result.exceptionOrNull()?.let { error ->
                                Log.w(TAG, "flutter_cancel_failed:${error.javaClass.simpleName}")
                            }
                            onComplete()
                        }
                    },
                    destroy = {
                        BackgroundExecutionCoordinator.releaseAllForOwner(owner)
                        BackgroundWorkerHostApi.setUp(messenger, null)
                        flutterEngine.destroy()
                    },
                )
                if (!attached) {
                    createdEngine = null
                    latch.countDown()
                    return@post
                }
                attachedToShutdown = true
                flutterEngine.dartExecutor.executeDartEntrypoint(
                    DartExecutor.DartEntrypoint(
                        loader.findAppBundlePath(),
                        "backgroundMain",
                    ),
                )
            } catch (error: Exception) {
                Log.w(TAG, "flutter_engine_start_failed:${error.javaClass.simpleName}")
                if (attachedToShutdown) {
                    shutdown.abortAttachedStartup()
                } else {
                    createdEngine?.let { engine ->
                        BackgroundExecutionCoordinator.releaseAllForOwner(owner)
                        BackgroundWorkerHostApi.setUp(engine.dartExecutor.binaryMessenger, null)
                        engine.destroy()
                    }
                }
                completed.set(false)
                latch.countDown()
            }
        }

        val finished = latch.await(8, TimeUnit.MINUTES)
        activeLatch = null
        val received = finished && completed.get()
        if (!received) {
            runCancelled = true
            requestDartCancellation()
            claim?.let { settleUnconfirmed(it) }
        }
        if (reason == BackgroundWorkScheduler.REASON_DAYTIME) {
            if (stopped) {
                cleanup()
                return Result.success()
            }
            val currentAccount = database.activeAccount()
            if (currentAccount != null && currentAccount.accountHash != accountHash) {
                val now = ZonedDateTime.now()
                val target = NativeReminderPolicy.moveToDaytime(now.toInstant(), now.zone)
                    .toEpochMilli()
                BackgroundWorkScheduler.scheduleDaytimeAfterRun(
                    applicationContext,
                    database,
                    currentAccount.accountHash,
                    target,
                    currentAccount.sessionEpoch,
                )
                cleanup()
                return Result.success()
            }
            val latest = database.readAccount(accountHash)
            val effectiveInterval = latest?.intervalMinutes ?: intervalMinutes
            val target = workResult.get()?.nextTargetAt ?: nextTarget(effectiveInterval)
            BackgroundWorkScheduler.scheduleDaytimeAfterRun(
                applicationContext,
                database,
                accountHash,
                target,
                expectedSessionEpoch,
            )
            if (workResult.get()?.success == true &&
                startSignalVersion > 0 &&
                latest?.sessionEpoch == expectedSessionEpoch
            ) {
                database.consumeSignal(
                    accountHash,
                    startSignalVersion,
                    expectedSessionEpoch,
                )
            }
            cleanup()
            return Result.success()
        }

        val result = workResult.get()
        val resultSuccess = result?.success == true
        val skipped = result?.skipped == true
        val skipReason = result?.skipReason
        val remoteReadInvoked = result?.remoteReadInvoked == true
        if (resultSuccess) {
            database.consumeSignal(
                accountHash,
                signalVersion,
                expectedSessionEpoch,
            )
            val followUp =
                BackgroundWorkScheduler.scheduleNotificationFollowUpIfNeeded(
                    applicationContext,
                    database,
                    accountHash,
                    currentWorkId = id.toString(),
                )
            cleanup()
            return if (followUp.state == NotificationEnqueueState.FAILED) {
                Result.retry()
            } else {
                Result.success()
            }
        }

        if (NotificationAttemptRollbackPolicy.shouldRollback(
                received = received,
                stopped = stopped,
                success = resultSuccess,
                skipped = skipped,
                skipReason = skipReason,
            )
        ) {
            val currentClaim = claim
            if (currentClaim == null ||
                currentClaim.sessionEpoch != expectedSessionEpoch
            ) {
                Log.w(TAG, "notification_claim_rollback_rejected")
            } else {
                if (!remoteReadInvoked) {
                    database.markNotificationAttemptPhase(
                        accountHash,
                        expectedSessionEpoch,
                        currentClaim.token,
                        NotificationAttemptPhase.WINDOW_DEFERRED,
                        ownerWorkId = id.toString(),
                        allowRemoteAuthorizedDowngrade = true,
                    )
                }
                val successor =
                    BackgroundWorkScheduler.ensureDeferredNotificationSuccessor(
                        applicationContext,
                        database,
                        accountHash,
                        expectedSessionEpoch,
                        currentWorkId = id.toString(),
                        claimToPreserve = currentClaim,
                    )
                val released = database.releaseNotificationAttempt(currentClaim)
                if (!released) {
                    val latest = database.readAccount(accountHash)
                    val lingering = database.notificationAttempt(accountHash)
                    val needsSuccessor = latest != null &&
                        latest.pendingSignalVersion >
                        maxOf(latest.consumedSignalVersion, latest.attemptedSignalVersion)
                    if (latest == null ||
                        !latest.active ||
                        lingering?.claimToken != currentClaim.token
                    ) {
                        cleanup()
                        return Result.success()
                    }
                    if (needsSuccessor &&
                        successor.state != NotificationEnqueueState.CONFIRMED
                    ) {
                        cleanup()
                        return Result.retry()
                    }
                    cleanup()
                    return Result.success()
                }
                cleanup()
                return if (successor.state == NotificationEnqueueState.FAILED) {
                    Result.retry()
                } else {
                    Result.success()
                }
            }
        }

        claim?.let { settleUnconfirmed(it) }
        val followUp =
            BackgroundWorkScheduler.scheduleNotificationFollowUpIfNeeded(
                applicationContext,
                database,
                accountHash,
                currentWorkId = id.toString(),
            )
        cleanup()
        return if (followUp.state == NotificationEnqueueState.FAILED) {
            Result.retry()
        } else {
            Result.success()
        }
    }

    override fun onStopped() {
        stopped = true
        runCancelled = true
        activeLatch?.countDown()
        activeClaim?.let { settleUnconfirmed(it) }
        requestDartCancellation()
        cleanup()
        super.onStopped()
    }

    private fun requestDartCancellation() {
        shutdown.requestCancellation()
    }

    private fun settleUnconfirmed(claim: NotificationSignalClaim) {
        try {
            ReminderDatabase.get(applicationContext).settleNotificationAttempt(
                claim.accountHash,
                claim.sessionEpoch,
                claim.token,
                ownerWorkId = id.toString(),
            )
        } catch (error: RuntimeException) {
            Log.w(TAG, "notification_claim_settle_failed:${error.javaClass.simpleName}")
        }
    }

    private fun NotificationAttempt.toClaim(pendingVersion: Long) =
        NotificationSignalClaim(
            accountHash = accountHash,
            sessionEpoch = sessionEpoch,
            version = claimedVersion,
            token = claimToken,
            claimedAt = claimedAt,
            priorAttemptedVersion = priorAttemptedVersion,
            priorLastSignalCheckAt = priorLastSignalCheckAt,
            priorPendingVersion = pendingVersion,
            priorConsumedVersion = priorConsumedVersion,
            ownerWorkId = ownerWorkId,
        )

    private fun cleanup() {
        activeLatch = null
        shutdown.requestCleanup()
    }

    private fun nextTarget(intervalMinutes: Int): Long {
        val now = ZonedDateTime.now()
        return NativeReminderPolicy.nextDaytimeTargetAfter(now.toInstant(), intervalMinutes, now.zone)
            .toEpochMilli()
    }

    companion object {
        private const val TAG = "FlutterCheckWorker"
        const val SKIP_REASON_OUTSIDE_WINDOW =
            NotificationAttemptRollbackPolicy.OUTSIDE_WINDOW
        const val KEY_REASON = "reason"
        const val KEY_ACCOUNT_HASH = "accountHash"
        const val KEY_REQUESTED_AT = "requestedAt"
        const val KEY_INTERVAL_MINUTES = "intervalMinutes"
        const val KEY_SIGNAL_VERSION = "signalVersion"
        const val KEY_SESSION_EPOCH = "sessionEpoch"
    }
}

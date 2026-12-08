package com.example.studyassistant

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.util.Log
import androidx.annotation.VisibleForTesting
import androidx.work.Data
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

    override fun doWork(): Result = executeWork(
        context = applicationContext,
        inputData = inputData,
        workId = id.toString(),
        leaseOwner = owner,
        database = ReminderDatabase.get(applicationContext),
        isStopped = { stopped },
        onClaimAcquired = { activeClaim = it },
        onNotReceived = {
            runCancelled = true
            requestDartCancellation()
        },
        onCleanup = { cleanup() },
        runEngine = { payload -> runHeadlessEngine(payload) },
    )

    private fun runHeadlessEngine(payload: BackgroundWorkPayloadDto): HeadlessEngineOutcome {
        val latch = CountDownLatch(1)
        activeLatch = latch
        if (stopped) {
            latch.countDown()
        }
        val completed = AtomicBoolean(false)
        val workResult = AtomicReference<BackgroundWorkResultDto?>(null)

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
        return HeadlessEngineOutcome(
            received = received,
            readResult = { workResult.get() },
        )
    }

    override fun onStopped() {
        stopped = true
        runCancelled = true
        activeLatch?.countDown()
        activeClaim?.let {
            settleUnconfirmed(ReminderDatabase.get(applicationContext), id.toString(), it)
        }
        requestDartCancellation()
        cleanup()
        super.onStopped()
    }

    private fun requestDartCancellation() {
        shutdown.requestCancellation()
    }

    private fun cleanup() {
        activeLatch = null
        shutdown.requestCleanup()
    }

    internal class HeadlessEngineOutcome(
        val received: Boolean,
        val readResult: () -> BackgroundWorkResultDto?,
    ) {
        constructor(
            received: Boolean,
            result: BackgroundWorkResultDto?,
        ) : this(received = received, readResult = { result })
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

        @VisibleForTesting
        internal fun executeWork(
            context: Context,
            inputData: Data,
            workId: String,
            leaseOwner: String,
            database: ReminderDatabase = ReminderDatabase.get(context),
            nowProvider: () -> Instant = { Instant.now() },
            zoneProvider: () -> ZoneId = { ZoneId.systemDefault() },
            isStopped: () -> Boolean = { false },
            onClaimAcquired: (NotificationSignalClaim) -> Unit = {},
            onNotReceived: () -> Unit = {},
            onBeforeReleaseOutsideWindow: (NotificationEnqueueResult) -> Unit = {},
            onCleanup: () -> Unit = {},
            runEngine: (BackgroundWorkPayloadDto) -> HeadlessEngineOutcome,
        ): Result {
            val reason = inputData.getString(KEY_REASON) ?: return Result.success()
            val accountHash = inputData.getString(KEY_ACCOUNT_HASH) ?: return Result.success()
            val requestedAt = inputData.getLong(KEY_REQUESTED_AT, System.currentTimeMillis())
            val expectedSessionEpoch = inputData.getLong(KEY_SESSION_EPOCH, -1L)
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
                        context,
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
                val now = nowProvider()
                if (!NotificationCheckSchedulerPolicy.canClaimNow(
                        now,
                        database.lastSignalCheckAt(accountHash),
                        zoneProvider(),
                    )
                ) {
                    val existing = database.notificationAttempt(accountHash)
                        ?.takeIf {
                            it.ownerWorkId == workId &&
                                it.sessionEpoch == expectedSessionEpoch
                        }
                    val queued = BackgroundWorkScheduler.ensureDeferredNotificationSuccessor(
                        context,
                        database,
                        accountHash,
                        expectedSessionEpoch,
                        currentWorkId = workId,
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
                    ownerWorkId = workId,
                )
                if (claimed == null) {
                    val existing = database.notificationAttempt(accountHash)
                    if (existing?.ownerWorkId == workId &&
                        existing.phase == NotificationAttemptPhase.REMOTE_AUTHORIZED
                    ) {
                        database.settleNotificationAttempt(
                            accountHash,
                            expectedSessionEpoch,
                            existing.claimToken,
                            ownerWorkId = workId,
                        )
                    }
                    val followUp =
                        BackgroundWorkScheduler.scheduleNotificationFollowUpIfNeeded(
                            context,
                            database,
                            accountHash,
                            currentWorkId = workId,
                        )
                    return if (followUp.state == NotificationEnqueueState.FAILED) {
                        Result.retry()
                    } else {
                        Result.success()
                    }
                }
                claim = claimed
                onClaimAcquired(claimed)
                signalVersion = claimed.version
            }
            val startSignalVersion = if (reason == BackgroundWorkScheduler.REASON_DAYTIME) {
                account.pendingSignalVersion
            } else {
                signalVersion
            }

            if (reason == BackgroundWorkScheduler.REASON_DAYTIME &&
                !NativeReminderPolicy.isInDaytimeWindow(nowProvider(), zoneProvider())
            ) {
                BackgroundWorkScheduler.scheduleDaytimeAfterRun(
                    context,
                    database,
                    accountHash,
                    BackgroundWorkScheduler.nextWindowStart(nowProvider().atZone(zoneProvider())),
                    expectedSessionEpoch,
                )
                return Result.success()
            }

            val payload = BackgroundWorkPayloadDto(
                reason = reason,
                accountHash = accountHash,
                sessionEpoch = account.sessionEpoch,
                requestedAt = Instant.ofEpochMilli(requestedAt).toString(),
                intervalMinutes = intervalMinutes.toLong(),
                signalVersion = signalVersion,
                leaseOwner = leaseOwner,
                workerId = workId,
                claimToken = claim?.token,
            )

            val outcome = runEngine(payload)
            val received = outcome.received
            if (!received) {
                onNotReceived()
                claim?.let { settleUnconfirmed(database, workId, it) }
            }
            if (reason == BackgroundWorkScheduler.REASON_DAYTIME) {
                if (isStopped()) {
                    onCleanup()
                    return Result.success()
                }
                val currentAccount = database.activeAccount()
                if (currentAccount != null && currentAccount.accountHash != accountHash) {
                    val now = nowProvider().atZone(zoneProvider())
                    val target = NativeReminderPolicy.moveToDaytime(now.toInstant(), now.zone)
                        .toEpochMilli()
                    BackgroundWorkScheduler.scheduleDaytimeAfterRun(
                        context,
                        database,
                        currentAccount.accountHash,
                        target,
                        currentAccount.sessionEpoch,
                    )
                    onCleanup()
                    return Result.success()
                }
                val latest = database.readAccount(accountHash)
                val effectiveInterval = latest?.intervalMinutes ?: intervalMinutes
                val target = outcome.readResult()?.nextTargetAt
                    ?: nextTarget(effectiveInterval, nowProvider(), zoneProvider())
                BackgroundWorkScheduler.scheduleDaytimeAfterRun(
                    context,
                    database,
                    accountHash,
                    target,
                    expectedSessionEpoch,
                )
                if (outcome.readResult()?.success == true &&
                    startSignalVersion > 0 &&
                    latest?.sessionEpoch == expectedSessionEpoch
                ) {
                    database.consumeSignal(
                        accountHash,
                        startSignalVersion,
                        expectedSessionEpoch,
                    )
                }
                onCleanup()
                return Result.success()
            }

            val result = outcome.readResult()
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
                        context,
                        database,
                        accountHash,
                        currentWorkId = workId,
                    )
                onCleanup()
                return if (followUp.state == NotificationEnqueueState.FAILED) {
                    Result.retry()
                } else {
                    Result.success()
                }
            }

            if (NotificationAttemptRollbackPolicy.shouldRollback(
                    received = received,
                    stopped = isStopped(),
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
                            ownerWorkId = workId,
                            allowRemoteAuthorizedDowngrade = true,
                        )
                    }
                    val successor =
                        BackgroundWorkScheduler.ensureDeferredNotificationSuccessor(
                            context,
                            database,
                            accountHash,
                            expectedSessionEpoch,
                            currentWorkId = workId,
                            claimToPreserve = currentClaim,
                        )
                    onBeforeReleaseOutsideWindow(successor)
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
                            onCleanup()
                            return Result.success()
                        }
                        if (needsSuccessor &&
                            successor.state != NotificationEnqueueState.CONFIRMED
                        ) {
                            onCleanup()
                            return Result.retry()
                        }
                        onCleanup()
                        return Result.success()
                    }
                    onCleanup()
                    return if (successor.state == NotificationEnqueueState.FAILED) {
                        Result.retry()
                    } else {
                        Result.success()
                    }
                }
            }

            claim?.let { settleUnconfirmed(database, workId, it) }
            val followUp =
                BackgroundWorkScheduler.scheduleNotificationFollowUpIfNeeded(
                    context,
                    database,
                    accountHash,
                    currentWorkId = workId,
                )
            onCleanup()
            return if (followUp.state == NotificationEnqueueState.FAILED) {
                Result.retry()
            } else {
                Result.success()
            }
        }

        private fun settleUnconfirmed(
            database: ReminderDatabase,
            workId: String,
            claim: NotificationSignalClaim,
        ) {
            try {
                database.settleNotificationAttempt(
                    claim.accountHash,
                    claim.sessionEpoch,
                    claim.token,
                    ownerWorkId = workId,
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

        private fun nextTarget(
            intervalMinutes: Int,
            nowInstant: Instant,
            zone: ZoneId,
        ): Long {
            val now = ZonedDateTime.ofInstant(nowInstant, zone)
            return NativeReminderPolicy.nextDaytimeTargetAfter(now.toInstant(), intervalMinutes, now.zone)
                .toEpochMilli()
        }
    }
}

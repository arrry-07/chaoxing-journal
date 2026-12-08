package com.example.studyassistant

import android.content.Context
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.work.Data
import androidx.work.ExistingWorkPolicy
import androidx.work.ListenableWorker
import androidx.work.NetworkType
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.WorkInfo
import androidx.work.WorkManager
import androidx.work.Worker
import androidx.work.WorkerParameters
import com.example.studyassistant.pigeon.BackgroundWorkResultDto
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import java.time.Instant
import java.time.ZoneOffset
import java.util.UUID
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicReference

class BlockingPredecessorWorker(
    appContext: Context,
    params: WorkerParameters,
) : Worker(appContext, params) {
    override fun doWork(): Result {
        startedLatch?.countDown()
        releaseLatch?.await(30, TimeUnit.SECONDS)
        return Result.success()
    }

    companion object {
        @Volatile var startedLatch: CountDownLatch? = null
        @Volatile var releaseLatch: CountDownLatch? = null
    }
}

@RunWith(AndroidJUnit4::class)
class FlutterCheckWorkerClaimLifecycleTest {
    private lateinit var context: Context
    private lateinit var database: ReminderDatabase
    private lateinit var workManager: WorkManager
    private lateinit var accountHash: String
    private var epoch = 0L

    private val daytimeNow = Instant.parse("2099-06-15T10:00:00Z")
    private val utc = ZoneOffset.UTC

    @Before
    fun setUp() {
        context = ApplicationProvider.getApplicationContext()
        database = ReminderDatabase.get(context)
        workManager = WorkManager.getInstance(context)
        workManager.cancelUniqueWork(BackgroundWorkScheduler.LEGACY_NOTIFICATION_WORK)
            .getResult()
            .get(5, TimeUnit.SECONDS)
        accountHash = "instrumentation-worker-claim-${System.nanoTime()}"
        epoch = database.ensureActiveAccount(accountHash).sessionEpoch
        database.updateSettings(
            accountHash = accountHash,
            sessionEpoch = epoch,
            backgroundEnabled = false,
            intervalMinutes = 240,
            listenerEnabled = true,
            newAssignmentEnabled = true,
            showDetails = false,
        )
    }

    @After
    fun tearDown() {
        BlockingPredecessorWorker.releaseLatch?.countDown()
        BlockingPredecessorWorker.startedLatch = null
        BlockingPredecessorWorker.releaseLatch = null
        workManager.cancelUniqueWork(notificationWorkName())
            .getResult()
            .get(5, TimeUnit.SECONDS)
        workManager.cancelUniqueWork(daytimeWorkName())
            .getResult()
            .get(5, TimeUnit.SECONDS)
        workManager.cancelUniqueWork(BackgroundWorkScheduler.LEGACY_NOTIFICATION_WORK)
            .getResult()
            .get(5, TimeUnit.SECONDS)
        runCatching { database.clearActiveAccount(accountHash) }
    }

    @Test
    fun state1_successConsumesClaimedVersionClearsAttemptAndSkipsFollowUp() {
        val signalVersion = database.recordSignal(
            accountHash,
            epoch,
            "worker-lifecycle-success",
            System.currentTimeMillis(),
        )
        val workId = UUID.randomUUID().toString()
        val cleanupCount = AtomicInteger(0)

        val result = FlutterCheckWorker.executeWork(
            context = context,
            inputData = notificationInputData(signalVersion),
            workId = workId,
            leaseOwner = "worker:$workId",
            database = database,
            nowProvider = { daytimeNow },
            zoneProvider = { utc },
            onCleanup = { cleanupCount.incrementAndGet() },
            runEngine = { payload ->
                // Claim MUST already be persisted before the headless engine starts.
                assertPreEngineClaimPersisted(signalVersion, workId, payload.claimToken)
                assertEquals(
                    NotificationRemoteAuthorization.GRANTED,
                    database.authorizeNotificationRemoteStart(
                        accountHash,
                        epoch,
                        payload.claimToken!!,
                        workId,
                        now = daytimeNow,
                        zone = utc,
                    ),
                )
                assertEquals(
                    NotificationAttemptPhase.REMOTE_AUTHORIZED,
                    database.notificationAttempt(accountHash)?.phase,
                )
                FlutterCheckWorker.HeadlessEngineOutcome(
                    received = true,
                    result = BackgroundWorkResultDto(
                        success = true,
                        skipped = false,
                        remoteReadInvoked = true,
                    ),
                )
            },
        )

        assertEquals(ListenableWorker.Result.success(), result)
        assertEquals(1, cleanupCount.get())
        val state = database.readAccount(accountHash)!!
        assertEquals(signalVersion, state.attemptedSignalVersion)
        assertEquals(signalVersion, state.consumedSignalVersion)
        assertEquals(signalVersion, state.pendingSignalVersion)
        assertNull(state.claimToken)
        assertNull(database.notificationAttempt(accountHash))
        assertTrue(liveNotificationWorks().isEmpty())
    }

    @Test
    fun state2_outsideWindowWithRunningPredecessorQueuesDistinctDeferredSuccessorAndRestoresWatermarks() {
        val signalVersion = database.recordSignal(
            accountHash,
            epoch,
            "worker-lifecycle-outside-window",
            System.currentTimeMillis(),
        )
        val before = database.readAccount(accountHash)!!
        val started = CountDownLatch(1)
        val release = CountDownLatch(1)
        BlockingPredecessorWorker.startedLatch = started
        BlockingPredecessorWorker.releaseLatch = release
        val predecessorRequest = OneTimeWorkRequestBuilder<BlockingPredecessorWorker>()
            .addTag(notificationWorkName())
            .build()
        workManager.enqueueUniqueWork(
            notificationWorkName(),
            ExistingWorkPolicy.REPLACE,
            predecessorRequest,
        ).getResult().get(5, TimeUnit.SECONDS)
        val predecessorId = predecessorRequest.id
        val workId = predecessorId.toString()
        val cleanupCount = AtomicInteger(0)
        val beforeReleaseObserved = AtomicBoolean(false)
        var confirmedSuccessorId: UUID? = null

        try {
            assertTrue(
                "Predecessor worker did not start running in WorkManager",
                started.await(10, TimeUnit.SECONDS),
            )
            assertTrue(
                "WorkManager did not report predecessor as RUNNING",
                waitUntil(timeoutMs = 5_000L) {
                    liveNotificationWorks().any {
                        it.id == predecessorId && it.state == WorkInfo.State.RUNNING
                    }
                },
            )

            val result = FlutterCheckWorker.executeWork(
                context = context,
                inputData = notificationInputData(signalVersion),
                workId = workId,
                leaseOwner = "worker:$workId",
                database = database,
                nowProvider = { daytimeNow },
                zoneProvider = { utc },
                onBeforeReleaseOutsideWindow = { successor ->
                    beforeReleaseObserved.set(true)
                    assertTrue(
                        "Deferred successor must be confirmed before claim release",
                        successor.confirmed,
                    )
                    val attemptAtConfirm = database.notificationAttempt(accountHash)
                    assertNotNull(attemptAtConfirm)
                    assertEquals(
                        NotificationAttemptPhase.WINDOW_DEFERRED,
                        attemptAtConfirm!!.phase,
                    )
                    val stateAtConfirm = database.readAccount(accountHash)!!
                    assertEquals(signalVersion, stateAtConfirm.attemptedSignalVersion)
                    assertNotNull(stateAtConfirm.lastSignalCheckAt)
                    val worksAtConfirm = liveNotificationWorks()
                    assertTrue(
                        "Predecessor must still be RUNNING while successor is queued",
                        worksAtConfirm.any {
                            it.id == predecessorId && it.state == WorkInfo.State.RUNNING
                        },
                    )
                    val successorsAtConfirm = worksAtConfirm.filter { it.id != predecessorId }
                    assertEquals(
                        "Must enqueue a distinct-ID deferred successor rather than reusing RUNNING predecessor",
                        1,
                        successorsAtConfirm.size,
                    )
                    val queuedSuccessor = successorsAtConfirm.single()
                    assertNotEquals(predecessorId, queuedSuccessor.id)
                    assertEquals(
                        NetworkType.CONNECTED,
                        queuedSuccessor.constraints.requiredNetworkType,
                    )
                    confirmedSuccessorId = queuedSuccessor.id
                },
                onCleanup = { cleanupCount.incrementAndGet() },
                runEngine = { payload ->
                    assertPreEngineClaimPersisted(signalVersion, workId, payload.claimToken)
                    FlutterCheckWorker.HeadlessEngineOutcome(
                        received = true,
                        result = BackgroundWorkResultDto(
                            success = false,
                            skipped = true,
                            skipReason = FlutterCheckWorker.SKIP_REASON_OUTSIDE_WINDOW,
                            remoteReadInvoked = false,
                        ),
                    )
                },
            )

            assertEquals(ListenableWorker.Result.success(), result)
            assertTrue(beforeReleaseObserved.get())
            assertNotNull(confirmedSuccessorId)
            assertEquals(1, cleanupCount.get())
            val state = database.readAccount(accountHash)!!
            assertEquals(before.attemptedSignalVersion, state.attemptedSignalVersion)
            assertEquals(before.lastSignalCheckAt, state.lastSignalCheckAt)
            assertEquals(0L, state.consumedSignalVersion)
            assertEquals(signalVersion, state.pendingSignalVersion)
            assertNull(state.claimToken)
            assertNull(database.notificationAttempt(accountHash))
        } finally {
            release.countDown()
        }

        assertTrue(
            "Predecessor worker did not exit RUNNING state after release",
            waitUntil(timeoutMs = 5_000L) {
                liveNotificationWorks().none { it.id == predecessorId }
            },
        )
        val remaining = liveNotificationWorks()
        assertEquals(1, remaining.size)
        assertEquals(confirmedSuccessorId, remaining.single().id)
        assertEquals(WorkInfo.State.ENQUEUED, remaining.single().state)
    }

    @Test
    fun state2b_outsideWindowAfterPreCheckAuthWithoutRemoteReadDowngradesAndReleases() {
        val signalVersion = database.recordSignal(
            accountHash,
            epoch,
            "worker-lifecycle-outside-downgrade",
            System.currentTimeMillis(),
        )
        val before = database.readAccount(accountHash)!!
        val workId = UUID.randomUUID().toString()
        val beforeReleaseObserved = AtomicBoolean(false)

        val result = FlutterCheckWorker.executeWork(
            context = context,
            inputData = notificationInputData(signalVersion),
            workId = workId,
            leaseOwner = "worker:$workId",
            database = database,
            nowProvider = { daytimeNow },
            zoneProvider = { utc },
            onBeforeReleaseOutsideWindow = { successor ->
                beforeReleaseObserved.set(true)
                assertTrue(successor.confirmed)
                assertEquals(
                    NotificationAttemptPhase.WINDOW_DEFERRED,
                    database.notificationAttempt(accountHash)?.phase,
                )
            },
            runEngine = { payload ->
                assertPreEngineClaimPersisted(signalVersion, workId, payload.claimToken)
                assertEquals(
                    NotificationRemoteAuthorization.GRANTED,
                    database.authorizeNotificationRemoteStart(
                        accountHash,
                        epoch,
                        payload.claimToken!!,
                        workId,
                        now = daytimeNow,
                        zone = utc,
                    ),
                )
                FlutterCheckWorker.HeadlessEngineOutcome(
                    received = true,
                    result = BackgroundWorkResultDto(
                        success = false,
                        skipped = true,
                        skipReason = FlutterCheckWorker.SKIP_REASON_OUTSIDE_WINDOW,
                        remoteReadInvoked = false,
                    ),
                )
            },
        )

        assertEquals(ListenableWorker.Result.success(), result)
        assertTrue(beforeReleaseObserved.get())
        val state = database.readAccount(accountHash)!!
        assertEquals(before.attemptedSignalVersion, state.attemptedSignalVersion)
        assertEquals(before.lastSignalCheckAt, state.lastSignalCheckAt)
        assertEquals(0L, state.consumedSignalVersion)
        assertNull(state.claimToken)
        assertNull(database.notificationAttempt(accountHash))
        assertEquals(1, liveNotificationWorks().size)
    }

    @Test
    fun state3_remoteAuthorizedFailureCannotRollbackAndSettlesWithoutFollowUp() {
        val signalVersion = database.recordSignal(
            accountHash,
            epoch,
            "worker-lifecycle-remote-failure",
            System.currentTimeMillis(),
        )
        val workId = UUID.randomUUID().toString()
        var capturedClaim: NotificationSignalClaim? = null

        val result = FlutterCheckWorker.executeWork(
            context = context,
            inputData = notificationInputData(signalVersion),
            workId = workId,
            leaseOwner = "worker:$workId",
            database = database,
            nowProvider = { daytimeNow },
            zoneProvider = { utc },
            onClaimAcquired = { capturedClaim = it },
            runEngine = { payload ->
                assertPreEngineClaimPersisted(signalVersion, workId, payload.claimToken)
                assertEquals(
                    NotificationRemoteAuthorization.GRANTED,
                    database.authorizeNotificationRemoteStart(
                        accountHash,
                        epoch,
                        payload.claimToken!!,
                        workId,
                        now = daytimeNow,
                        zone = utc,
                    ),
                )
                FlutterCheckWorker.HeadlessEngineOutcome(
                    received = true,
                    result = BackgroundWorkResultDto(
                        success = false,
                        skipped = false,
                        remoteReadInvoked = true,
                    ),
                )
            },
        )

        assertEquals(ListenableWorker.Result.success(), result)
        val state = database.readAccount(accountHash)!!
        assertEquals(signalVersion, state.attemptedSignalVersion)
        assertEquals(0L, state.consumedSignalVersion)
        assertEquals(signalVersion, state.pendingSignalVersion)
        val attempt = database.notificationAttempt(accountHash)
        assertNotNull(attempt)
        assertEquals(NotificationAttemptPhase.SETTLED, attempt!!.phase)
        assertEquals(capturedClaim!!.token, attempt.claimToken)
        assertFalse(database.releaseNotificationAttempt(capturedClaim!!))
        assertTrue(liveNotificationWorks().isEmpty())
    }

    @Test
    fun state3b_remoteAuthorizedWithRemoteReadInvokedCannotRollbackEvenIfOutsideWindow() {
        val signalVersion = database.recordSignal(
            accountHash,
            epoch,
            "worker-lifecycle-remote-outside",
            System.currentTimeMillis(),
        )
        val workId = UUID.randomUUID().toString()
        val engineRuns = AtomicInteger(0)

        val firstResult = FlutterCheckWorker.executeWork(
            context = context,
            inputData = notificationInputData(signalVersion),
            workId = workId,
            leaseOwner = "worker:$workId",
            database = database,
            nowProvider = { daytimeNow },
            zoneProvider = { utc },
            runEngine = { payload ->
                engineRuns.incrementAndGet()
                assertPreEngineClaimPersisted(signalVersion, workId, payload.claimToken)
                assertEquals(
                    NotificationRemoteAuthorization.GRANTED,
                    database.authorizeNotificationRemoteStart(
                        accountHash,
                        epoch,
                        payload.claimToken!!,
                        workId,
                        now = daytimeNow,
                        zone = utc,
                    ),
                )
                FlutterCheckWorker.HeadlessEngineOutcome(
                    received = true,
                    result = BackgroundWorkResultDto(
                        success = false,
                        skipped = true,
                        skipReason = FlutterCheckWorker.SKIP_REASON_OUTSIDE_WINDOW,
                        remoteReadInvoked = true,
                    ),
                )
            },
        )

        assertEquals(ListenableWorker.Result.success(), firstResult)
        assertEquals(1, engineRuns.get())
        val afterFirst = database.readAccount(accountHash)!!
        assertEquals(signalVersion, afterFirst.attemptedSignalVersion)
        assertEquals(0L, afterFirst.consumedSignalVersion)
        val attemptAfterFirst = database.notificationAttempt(accountHash)
        assertNotNull(attemptAfterFirst)
        assertEquals(NotificationAttemptPhase.REMOTE_AUTHORIZED, attemptAfterFirst!!.phase)

        // Re-running the same worker without a newer signal settles the remote-authorized
        // attempt instead of starting the engine or repeating a remote read.
        workManager.cancelUniqueWork(notificationWorkName())
            .getResult()
            .get(5, TimeUnit.SECONDS)
        val secondResult = FlutterCheckWorker.executeWork(
            context = context,
            inputData = notificationInputData(signalVersion),
            workId = workId,
            leaseOwner = "worker:$workId",
            database = database,
            nowProvider = { daytimeNow },
            zoneProvider = { utc },
            runEngine = {
                engineRuns.incrementAndGet()
                throw AssertionError("Engine must not start for already-attempted remote-authorized signal")
            },
        )

        assertEquals(ListenableWorker.Result.success(), secondResult)
        assertEquals(1, engineRuns.get())
        val afterSecond = database.readAccount(accountHash)!!
        assertEquals(signalVersion, afterSecond.attemptedSignalVersion)
        assertEquals(0L, afterSecond.consumedSignalVersion)
        assertEquals(
            NotificationAttemptPhase.SETTLED,
            database.notificationAttempt(accountHash)?.phase,
        )
        assertTrue(liveNotificationWorks().isEmpty())
    }

    @Test
    fun state4_noReplyOrStartupFailureCancelsSettlesAttemptAndSkipsFollowUpWhenUnchanged() {
        val signalVersion = database.recordSignal(
            accountHash,
            epoch,
            "worker-lifecycle-no-reply",
            System.currentTimeMillis(),
        )
        val workId = UUID.randomUUID().toString()
        val notReceivedCalled = AtomicBoolean(false)
        val cleanupCount = AtomicInteger(0)

        val result = FlutterCheckWorker.executeWork(
            context = context,
            inputData = notificationInputData(signalVersion),
            workId = workId,
            leaseOwner = "worker:$workId",
            database = database,
            nowProvider = { daytimeNow },
            zoneProvider = { utc },
            onNotReceived = { notReceivedCalled.set(true) },
            onCleanup = { cleanupCount.incrementAndGet() },
            runEngine = { payload ->
                assertPreEngineClaimPersisted(signalVersion, workId, payload.claimToken)
                FlutterCheckWorker.HeadlessEngineOutcome(received = false, result = null)
            },
        )

        assertEquals(ListenableWorker.Result.success(), result)
        assertTrue(notReceivedCalled.get())
        assertEquals(1, cleanupCount.get())
        val state = database.readAccount(accountHash)!!
        assertEquals(signalVersion, state.attemptedSignalVersion)
        assertEquals(0L, state.consumedSignalVersion)
        assertEquals(signalVersion, state.pendingSignalVersion)
        val attempt = database.notificationAttempt(accountHash)
        assertNotNull(attempt)
        assertEquals(NotificationAttemptPhase.SETTLED, attempt!!.phase)
        assertTrue(liveNotificationWorks().isEmpty())
    }

    @Test
    fun state4b_lateSuccessArrivingDuringNotReceivedCancellationStillConsumesSignal() {
        val signalVersion = database.recordSignal(
            accountHash,
            epoch,
            "worker-lifecycle-late-result",
            System.currentTimeMillis(),
        )
        val workId = UUID.randomUUID().toString()
        val notReceivedCalled = AtomicBoolean(false)
        val lateResult = AtomicReference<BackgroundWorkResultDto?>(null)

        val result = FlutterCheckWorker.executeWork(
            context = context,
            inputData = notificationInputData(signalVersion),
            workId = workId,
            leaseOwner = "worker:$workId",
            database = database,
            nowProvider = { daytimeNow },
            zoneProvider = { utc },
            onNotReceived = {
                notReceivedCalled.set(true)
                // Simulate Dart's finished(success=true) arriving after latch wait
                // ended while cancellation/settlement runs, matching baseline lazy read.
                lateResult.set(
                    BackgroundWorkResultDto(
                        success = true,
                        skipped = false,
                        remoteReadInvoked = true,
                    ),
                )
            },
            runEngine = { payload ->
                assertPreEngineClaimPersisted(signalVersion, workId, payload.claimToken)
                FlutterCheckWorker.HeadlessEngineOutcome(
                    received = false,
                    readResult = { lateResult.get() },
                )
            },
        )

        assertEquals(ListenableWorker.Result.success(), result)
        assertTrue(notReceivedCalled.get())
        val state = database.readAccount(accountHash)!!
        assertEquals(signalVersion, state.attemptedSignalVersion)
        assertEquals(signalVersion, state.consumedSignalVersion)
        assertNull(database.notificationAttempt(accountHash))
        assertTrue(liveNotificationWorks().isEmpty())
    }

    @Test
    fun state4c_daytimeLateSuccessArrivingDuringNotReceivedStillUsesTargetAndConsumesSignal() {
        database.updateSettings(
            accountHash = accountHash,
            sessionEpoch = epoch,
            backgroundEnabled = true,
            intervalMinutes = 240,
            listenerEnabled = true,
            newAssignmentEnabled = true,
            showDetails = false,
        )
        val signalVersion = database.recordSignal(
            accountHash,
            epoch,
            "worker-lifecycle-daytime-late-result",
            System.currentTimeMillis(),
        )
        val workId = UUID.randomUUID().toString()
        val lateResult = AtomicReference<BackgroundWorkResultDto?>(null)
        val explicitTargetAt = daytimeNow.plusSeconds(7_200).toEpochMilli()

        val result = FlutterCheckWorker.executeWork(
            context = context,
            inputData = Data.Builder()
                .putString(FlutterCheckWorker.KEY_REASON, BackgroundWorkScheduler.REASON_DAYTIME)
                .putString(FlutterCheckWorker.KEY_ACCOUNT_HASH, accountHash)
                .putLong(FlutterCheckWorker.KEY_SESSION_EPOCH, epoch)
                .putInt(FlutterCheckWorker.KEY_INTERVAL_MINUTES, 240)
                .putLong(FlutterCheckWorker.KEY_REQUESTED_AT, System.currentTimeMillis())
                .build(),
            workId = workId,
            leaseOwner = "worker:$workId",
            database = database,
            nowProvider = { daytimeNow },
            zoneProvider = { utc },
            onNotReceived = {
                lateResult.set(
                    BackgroundWorkResultDto(
                        success = true,
                        skipped = false,
                        nextTargetAt = explicitTargetAt,
                        remoteReadInvoked = true,
                    ),
                )
            },
            runEngine = {
                FlutterCheckWorker.HeadlessEngineOutcome(
                    received = false,
                    readResult = { lateResult.get() },
                )
            },
        )

        assertEquals(ListenableWorker.Result.success(), result)
        val state = database.readAccount(accountHash)!!
        assertEquals(signalVersion, state.consumedSignalVersion)
        assertEquals(explicitTargetAt, state.nextCheckAt)
    }

    @Test
    fun state5a_newerSignalDuringSuccessConsumesClaimedVersionAndSchedulesFollowUp() {
        val firstVersion = database.recordSignal(
            accountHash,
            epoch,
            "worker-lifecycle-newer-success-1",
            System.currentTimeMillis(),
        )
        val workId = UUID.randomUUID().toString()
        var secondVersion = 0L

        val result = FlutterCheckWorker.executeWork(
            context = context,
            inputData = notificationInputData(firstVersion),
            workId = workId,
            leaseOwner = "worker:$workId",
            database = database,
            nowProvider = { daytimeNow },
            zoneProvider = { utc },
            runEngine = { payload ->
                assertPreEngineClaimPersisted(firstVersion, workId, payload.claimToken)
                secondVersion = database.recordSignal(
                    accountHash,
                    epoch,
                    "worker-lifecycle-newer-success-2",
                    System.currentTimeMillis() + 1_000L,
                )
                assertTrue(secondVersion > firstVersion)
                FlutterCheckWorker.HeadlessEngineOutcome(
                    received = true,
                    result = BackgroundWorkResultDto(
                        success = true,
                        skipped = false,
                        remoteReadInvoked = true,
                    ),
                )
            },
        )

        assertEquals(ListenableWorker.Result.success(), result)
        val state = database.readAccount(accountHash)!!
        assertEquals(firstVersion, state.attemptedSignalVersion)
        assertEquals(firstVersion, state.consumedSignalVersion)
        assertEquals(secondVersion, state.pendingSignalVersion)
        assertNull(state.claimToken)
        assertNull(database.notificationAttempt(accountHash))
        assertEquals(1, liveNotificationWorks().size)
    }

    @Test
    fun state5b_newerSignalDuringNoReplySettlesAttemptAndSchedulesFollowUp() {
        val firstVersion = database.recordSignal(
            accountHash,
            epoch,
            "worker-lifecycle-newer-fail-1",
            System.currentTimeMillis(),
        )
        val workId = UUID.randomUUID().toString()
        var secondVersion = 0L

        val result = FlutterCheckWorker.executeWork(
            context = context,
            inputData = notificationInputData(firstVersion),
            workId = workId,
            leaseOwner = "worker:$workId",
            database = database,
            nowProvider = { daytimeNow },
            zoneProvider = { utc },
            runEngine = { payload ->
                assertPreEngineClaimPersisted(firstVersion, workId, payload.claimToken)
                secondVersion = database.recordSignal(
                    accountHash,
                    epoch,
                    "worker-lifecycle-newer-fail-2",
                    System.currentTimeMillis() + 1_000L,
                )
                assertTrue(secondVersion > firstVersion)
                FlutterCheckWorker.HeadlessEngineOutcome(received = false, result = null)
            },
        )

        assertEquals(ListenableWorker.Result.success(), result)
        val state = database.readAccount(accountHash)!!
        assertEquals(firstVersion, state.attemptedSignalVersion)
        assertEquals(0L, state.consumedSignalVersion)
        assertEquals(secondVersion, state.pendingSignalVersion)
        val attempt = database.notificationAttempt(accountHash)
        assertNotNull(attempt)
        assertEquals(NotificationAttemptPhase.SETTLED, attempt!!.phase)
        assertEquals(1, liveNotificationWorks().size)
    }

    private fun notificationInputData(signalVersion: Long): Data = Data.Builder()
        .putString(FlutterCheckWorker.KEY_REASON, BackgroundWorkScheduler.REASON_NOTIFICATION)
        .putString(FlutterCheckWorker.KEY_ACCOUNT_HASH, accountHash)
        .putLong(FlutterCheckWorker.KEY_SESSION_EPOCH, epoch)
        .putLong(FlutterCheckWorker.KEY_SIGNAL_VERSION, signalVersion)
        .putLong(FlutterCheckWorker.KEY_REQUESTED_AT, System.currentTimeMillis())
        .build()

    private fun assertPreEngineClaimPersisted(
        expectedVersion: Long,
        expectedWorkId: String,
        payloadClaimToken: String?,
    ) {
        assertNotNull("claimToken must be created before FlutterEngine starts", payloadClaimToken)
        val state = database.readAccount(accountHash)!!
        assertEquals(expectedVersion, state.attemptedSignalVersion)
        assertEquals(0L, state.consumedSignalVersion)
        assertEquals(payloadClaimToken, state.claimToken)
        assertNotNull(state.lastSignalCheckAt)
        val attempt = database.notificationAttempt(accountHash)
        assertNotNull("notificationAttempt row must exist before FlutterEngine starts", attempt)
        assertEquals(NotificationAttemptPhase.CLAIMED, attempt!!.phase)
        assertEquals(expectedVersion, attempt.claimedVersion)
        assertEquals(expectedWorkId, attempt.ownerWorkId)
        assertEquals(payloadClaimToken, attempt.claimToken)
    }

    private fun notificationWorkName(): String =
        BackgroundWorkScheduler.notificationWorkName(accountHash, epoch)

    private fun daytimeWorkName(): String =
        BackgroundWorkScheduler.daytimeWorkName(accountHash, epoch)

    private fun waitUntil(timeoutMs: Long, predicate: () -> Boolean): Boolean {
        val deadline = System.nanoTime() + TimeUnit.MILLISECONDS.toNanos(timeoutMs)
        while (System.nanoTime() < deadline) {
            if (predicate()) return true
            Thread.sleep(25L)
        }
        return predicate()
    }

    private fun liveNotificationWorks(): List<WorkInfo> =
        workManager.getWorkInfosForUniqueWork(notificationWorkName())
            .get(5, TimeUnit.SECONDS)
            .filter {
                it.state == WorkInfo.State.ENQUEUED ||
                    it.state == WorkInfo.State.RUNNING ||
                    it.state == WorkInfo.State.BLOCKED
            }
}

package com.example.studyassistant

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.util.Log
import androidx.core.app.NotificationManagerCompat
import com.example.studyassistant.pigeon.ApplyReminderPlanRequestDto
import com.example.studyassistant.pigeon.BackgroundReminderHealthDto
import com.example.studyassistant.pigeon.BackgroundRemindersHostApi
import com.example.studyassistant.pigeon.FlutterError
import com.example.studyassistant.pigeon.RecordReminderAttemptDto
import com.example.studyassistant.pigeon.ReminderEventDto
import com.example.studyassistant.pigeon.ReminderHistoryControlDto
import com.example.studyassistant.pigeon.ReminderHistoryItemDto
import com.example.studyassistant.pigeon.ReminderHistoryLogoutFinishDto
import com.example.studyassistant.pigeon.ReminderHistoryLogoutStartDto
import com.example.studyassistant.pigeon.ReminderHistoryPageDto
import com.example.studyassistant.pigeon.ReminderHistorySessionEnableDto
import com.example.studyassistant.pigeon.ReminderNativeSubjectEvidenceDto
import com.example.studyassistant.pigeon.ReminderObservationContextDto
import com.example.studyassistant.pigeon.ReminderObservationDto
import com.example.studyassistant.pigeon.ReminderPlanApplyResultDto
import com.example.studyassistant.pigeon.ReminderPlanStateDto
import com.example.studyassistant.pigeon.ReminderPluginSubjectEvidenceDto
import com.example.studyassistant.pigeon.ReminderScheduleOutcomeDto
import com.example.studyassistant.pigeon.ReminderScheduleOutcomeResultDto
import com.example.studyassistant.pigeon.ReminderSettingsUpdateDto
import com.example.studyassistant.pigeon.ReminderSnapshotDto
import com.example.studyassistant.pigeon.ReminderSubjectEvidenceDto
import com.example.studyassistant.pigeon.ReminderSubjectRefDto
import com.example.studyassistant.pigeon.SyncLeaseAcquisitionDto
import com.example.studyassistant.pigeon.TestDeadlineNotificationOutcomeDto
import io.flutter.embedding.engine.FlutterEngine
import java.time.Instant
import java.time.ZonedDateTime
import java.util.concurrent.Executors

object BackgroundReminderBridge {
    private const val TAG = "BackgroundReminderBridge"
    private const val CONFIRMATION_TIMEOUT_SECONDS = 10L
    private val leaseExecutor = Executors.newCachedThreadPool()
    // Database, alarm and notification publishing run here, never on the
    // platform main thread. Lease waits stay on their own executor so a busy
    // plan cannot block confirmation/release callbacks.
    private val reminderExecutor = Executors.newSingleThreadExecutor()
    private val confirmationExecutor =
        Executors.newSingleThreadScheduledExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())

    fun attach(engine: FlutterEngine, context: Context) {
        val appContext = context.applicationContext
        val database = ReminderDatabase.get(appContext)
        val messenger = engine.dartExecutor.binaryMessenger
        val leaseRequests = BackgroundLeaseRequests(
            waitExecutor = leaseExecutor,
            dispatch = { action -> mainHandler.post(action) },
            scheduleConfirmationTimeout = { action ->
                val future = confirmationExecutor.schedule(
                    action,
                    CONFIRMATION_TIMEOUT_SECONDS,
                    java.util.concurrent.TimeUnit.SECONDS,
                )
                val cancel: () -> Unit = { future.cancel(false) }
                cancel
            },
            onCleanupFailure = { error ->
                Log.w(TAG, "lease_cleanup_failed:${error.javaClass.simpleName}")
            },
        )
        engine.addEngineLifecycleListener(
            object : FlutterEngine.EngineLifecycleListener {
                override fun onPreEngineRestart() {
                    leaseRequests.destroy()
                }

                override fun onEngineWillDestroy() {
                    leaseRequests.destroy()
                    BackgroundRemindersHostApi.setUp(messenger, null)
                }
            },
        )
        LegacyAssignmentNotificationMigrator.attach(engine, appContext)
        val tasks = NativeReminderTasks(reminderExecutor) { action ->
            mainHandler.post(action)
        }
        BackgroundRemindersHostApi.setUp(
            messenger,
            object : BackgroundRemindersHostApi {
                override fun ping(): Boolean = true

                override fun ensureActiveAccount(
                    accountHash: String,
                    callback: (Result<Long>) -> Unit,
                ) {
                    tasks.executePigeon(callback) {
                        val validHash = requireNonBlank(accountHash, "accountHash")
                        BackgroundWorkScheduler.retireLegacyWork(appContext)
                        database.ensureActiveAccount(validHash).sessionEpoch
                    }
                }

                override fun switchAccount(
                    accountHash: String,
                    previousAccountHash: String?,
                    callback: (Result<Long>) -> Unit,
                ) {
                    tasks.executePigeon(callback) {
                        val target = requireNonBlank(accountHash, "accountHash")
                        val previous = database.activeAccount()?.accountHash
                            ?.takeIf { it != target }
                            ?: previousAccountHash
                        val switchingFrom = previous?.takeIf { it.isNotBlank() && it != target }
                        val targetBefore = switchingFrom?.let { database.readAccount(target) }
                        if (switchingFrom != null) {
                            database.readAccount(switchingFrom)?.let { previousState ->
                                BackgroundWorkScheduler.cancelAllForAccount(
                                    appContext,
                                    switchingFrom,
                                    previousState.sessionEpoch,
                                )
                            }
                            AssignmentNotificationPublisher.cancelForAccount(
                                appContext,
                                database,
                                switchingFrom,
                            )
                            // Cancel the target's old notifications while the DB still has their IDs.
                            AssignmentNotificationPublisher.cancelForAccount(
                                appContext,
                                database,
                                target,
                            )
                        }
                        val state = database.switchAccount(previous, target)
                        if (switchingFrom != null) {
                            AssignmentWidgetProvider.clearForUnauthenticated(appContext)
                            if (targetBefore != null &&
                                targetBefore.sessionEpoch != state.sessionEpoch
                            ) {
                                BackgroundWorkScheduler.cancelAllForAccount(
                                    appContext,
                                    target,
                                    targetBefore.sessionEpoch,
                                )
                            }
                            BackgroundWorkScheduler.cancelAllForAccount(
                                appContext,
                                target,
                                state.sessionEpoch,
                            )
                        }
                        state.sessionEpoch
                    }
                }

                override fun rotateSessionEpoch(
                    accountHash: String,
                    callback: (Result<Long>) -> Unit,
                ) {
                    tasks.executePigeon(callback) {
                        val validHash = requireNonBlank(accountHash, "accountHash")
                        database.readAccount(validHash)?.let { previous ->
                            BackgroundWorkScheduler.cancelAllForAccount(
                                appContext,
                                validHash,
                                previous.sessionEpoch,
                            )
                        }
                        AssignmentNotificationPublisher.cancelForAccount(
                            appContext,
                            database,
                            validHash,
                        )
                        val epoch = database.rotateSessionEpoch(validHash)
                        BackgroundWorkScheduler.cancelAllForAccount(
                            appContext,
                            validHash,
                            epoch,
                        )
                        epoch
                    }
                }

                override fun clearActiveAccount(
                    accountHash: String,
                    expectedSessionEpoch: Long,
                    callback: (Result<Long>) -> Unit,
                ) {
                    tasks.executePigeon(callback) {
                        val validHash = requireNonBlank(accountHash, "accountHash")
                        clearReminderAccountForSession(
                            appContext, database, validHash, expectedSessionEpoch,
                        )
                    }
                }

                override fun isSessionCurrent(
                    accountHash: String,
                    sessionEpoch: Long,
                    callback: (Result<Boolean>) -> Unit,
                ) {
                    tasks.executePigeon(callback) {
                        database.isSessionCurrent(
                            requireNonBlank(accountHash, "accountHash"),
                            sessionEpoch,
                        )
                    }
                }

                override fun updateSettings(
                    settings: ReminderSettingsUpdateDto,
                    callback: (Result<Unit>) -> Unit,
                ) {
                    tasks.executePigeon(callback) {
                        val accountHash = requireNonBlank(settings.accountHash, "accountHash")
                        val previousChannel = database.readAccount(accountHash)?.deadlineChannelId
                        val normalizedRequested =
                            DeadlineChannelPolicy.normalizeChannelId(settings.deadlineChannelId)
                        val state = database.updateSettings(
                            accountHash = accountHash,
                            sessionEpoch = settings.sessionEpoch,
                            backgroundEnabled = settings.enabled,
                            intervalMinutes = NativeReminderPolicy.normalizeDaytimeIntervalMinutes(
                                settings.intervalMinutes.toInt(),
                            ),
                            listenerEnabled = settings.notificationListenerEnabled,
                            newAssignmentEnabled = settings.newAssignmentReminderEnabled,
                            showDetails = settings.showDetails,
                            allowUrgentNightBreakthrough = settings.allowUrgentNightBreakthrough,
                            deadlineChannelId = normalizedRequested,
                        )
                        AssignmentNotificationPublisher.ensureChannels(
                            appContext,
                            state.deadlineChannelId,
                        )
                        if (normalizedRequested != null &&
                            previousChannel != null &&
                            previousChannel != state.deadlineChannelId
                        ) {
                            AssignmentNotificationPublisher.cancelDeadlineReminders(
                                appContext,
                                database,
                                accountHash,
                            )
                        }
                        if (settings.reconcileSchedules) {
                            BackgroundWorkScheduler.reconcileDaytime(
                                appContext,
                                database,
                                state.nextCheckAt,
                                state.backgroundEnabled,
                                state.intervalMinutes,
                                state.accountHash,
                                state.sessionEpoch,
                            )
                            BackgroundWorkScheduler.reconcileNotification(
                                appContext,
                                database,
                                accountHash = state.accountHash,
                                expectedSessionEpoch = state.sessionEpoch,
                            )
                        } else {
                            // A restored background engine only mirrors
                            // settings. Disabled features still retire
                            // work that is no longer permitted.
                            if (!state.backgroundEnabled) {
                                BackgroundWorkScheduler.reconcileDaytime(
                                    appContext,
                                    database,
                                    state.nextCheckAt,
                                    false,
                                    state.intervalMinutes,
                                    state.accountHash,
                                    state.sessionEpoch,
                                )
                            }
                            if (!state.listenerEnabled) {
                                BackgroundWorkScheduler.reconcileNotification(
                                    appContext,
                                    database,
                                    accountHash = state.accountHash,
                                    expectedSessionEpoch = state.sessionEpoch,
                                )
                            }
                        }
                    }
                }

                override fun reconcileDaytimeSchedule(
                    targetAt: String?,
                    enabled: Boolean,
                    intervalMinutes: Long,
                    callback: (Result<Unit>) -> Unit,
                ) {
                    tasks.executePigeon(callback) {
                        val target = ReminderDatabase.parseInstant(targetAt)
                        BackgroundWorkScheduler.reconcileDaytime(
                            appContext,
                            database,
                            target,
                            enabled,
                            NativeReminderPolicy.normalizeDaytimeIntervalMinutes(
                                intervalMinutes.toInt(),
                            ),
                        )
                    }
                }

                override fun acquireSyncLease(
                    accountHash: String,
                    requestId: String,
                    requestedAt: String,
                    callback: (Result<SyncLeaseAcquisitionDto>) -> Unit,
                ) {
                    try {
                        val validHash = requireNonBlank(accountHash, "accountHash")
                        val validRequestId = requireNonBlank(requestId, "requestId")
                        leaseRequests.acquireSync(
                            validHash,
                            validRequestId,
                            {
                                val state = database.readAccount(validHash)
                                mapOf(
                                    "lastAttemptAt" to state?.lastAttemptAt?.toIsoUtc(),
                                    "lastFullSuccessAt" to state?.lastFullSuccessAt?.toIsoUtc(),
                                )
                            },
                            syncLeaseReply(callback),
                        )
                    } catch (error: Exception) {
                        callback(
                            Result.failure(
                                FlutterError("background_reminder_error", error.message, null),
                            ),
                        )
                    }
                }

                override fun confirmSyncLease(
                    accountHash: String,
                    requestId: String,
                ): Boolean = syncCall {
                    leaseRequests.confirmSync(
                        requireNonBlank(accountHash, "accountHash"),
                        requireNonBlank(requestId, "requestId"),
                    )
                }

                override fun cancelSyncLeaseAcquisition(
                    accountHash: String,
                    requestId: String,
                ) {
                    syncCall {
                        leaseRequests.cancelSync(
                            requireNonBlank(accountHash, "accountHash"),
                            requireNonBlank(requestId, "requestId"),
                        )
                    }
                }

                override fun releaseSyncLease(
                    accountHash: String,
                    requestId: String,
                ) {
                    syncCall {
                        leaseRequests.releaseSync(
                            requireNonBlank(accountHash, "accountHash"),
                            requireNonBlank(requestId, "requestId"),
                        )
                    }
                }

                override fun acquireWriteLease(
                    owner: String,
                    requestId: String,
                    callback: (Result<Boolean>) -> Unit,
                ) {
                    try {
                        leaseRequests.acquireWrite(
                            requireNonBlank(owner, "owner"),
                            requireNonBlank(requestId, "requestId"),
                            writeLeaseReply(callback),
                        )
                    } catch (error: Exception) {
                        callback(
                            Result.failure(
                                FlutterError("background_reminder_error", error.message, null),
                            ),
                        )
                    }
                }

                override fun confirmWriteLease(
                    owner: String,
                    requestId: String,
                ): Boolean = syncCall {
                    leaseRequests.confirmWrite(
                        requireNonBlank(owner, "owner"),
                        requireNonBlank(requestId, "requestId"),
                    )
                }

                override fun cancelWriteLeaseAcquisition(
                    owner: String,
                    requestId: String,
                ) {
                    syncCall {
                        leaseRequests.cancelWrite(
                            requireNonBlank(owner, "owner"),
                            requireNonBlank(requestId, "requestId"),
                        )
                    }
                }

                override fun releaseWriteLease(
                    owner: String,
                    requestId: String,
                ) {
                    syncCall {
                        leaseRequests.releaseWrite(
                            requireNonBlank(owner, "owner"),
                            requireNonBlank(requestId, "requestId"),
                        )
                    }
                }

                override fun markPendingUpdate(
                    accountHash: String,
                    sessionEpoch: Long,
                    callback: (Result<Unit>) -> Unit,
                ) {
                    tasks.executePigeon(callback) {
                        database.markPendingUpdate(
                            requireNonBlank(accountHash, "accountHash"),
                            sessionEpoch,
                        )
                    }
                }

                override fun authorizeNotificationRemoteStart(
                    accountHash: String,
                    sessionEpoch: Long,
                    claimToken: String,
                    workerId: String,
                    callback: (Result<String>) -> Unit,
                ) {
                    tasks.executePigeon(callback) {
                        val authorization = database.authorizeNotificationRemoteStart(
                            accountHash = requireNonBlank(accountHash, "accountHash"),
                            sessionEpoch = sessionEpoch,
                            claimToken = requireNonBlank(claimToken, "claimToken"),
                            ownerWorkId = requireNonBlank(workerId, "workerId"),
                        )
                        when (authorization) {
                            NotificationRemoteAuthorization.GRANTED -> "granted"
                            NotificationRemoteAuthorization.OUTSIDE_WINDOW -> "outsideWindow"
                            NotificationRemoteAuthorization.STALE -> "stale"
                        }
                    }
                }

                override fun loadPlanState(
                    accountHash: String,
                    sessionEpoch: Long,
                    callback: (Result<ReminderPlanStateDto>) -> Unit,
                ) {
                    tasks.executePigeon(callback) {
                        val state = database.loadPlanState(
                            requireNonBlank(accountHash, "accountHash"),
                            sessionEpoch,
                        )
                        ReminderPlanStateDto(
                            baselineCompleted = state.baselineCompleted,
                            baselinedSources = state.baselinedSources.toList(),
                            knownAssignmentIds = state.knownAssignmentIds.toList(),
                            sentNewAssignmentIds = state.sentNewAssignmentIds.toList(),
                            lastAttemptAt = state.lastAttemptAt?.toIsoUtc(),
                            lastFullSuccessAt = state.lastFullSuccessAt?.toIsoUtc(),
                            pendingUpdate = state.pendingUpdate,
                            mutationVersion = state.mutationVersion,
                        )
                    }
                }

                override fun applyPlan(
                    request: ApplyReminderPlanRequestDto,
                    callback: (Result<ReminderPlanApplyResultDto>) -> Unit,
                ) {
                    tasks.executePigeon(callback) {
                        val accountHash = requireNonBlank(request.accountHash, "accountHash")
                        val snapshots = request.snapshots.map { dto ->
                            dto.toStoredSnapshot(accountHash, request.sessionEpoch)
                        }
                        val events = request.events.map { dto ->
                            dto.toStoredEvent(accountHash, request.sessionEpoch)
                        }
                        val resultMap = applyPlanAndRecord(
                            appContext = appContext,
                            database = database,
                            accountHash = accountHash,
                            sessionEpoch = request.sessionEpoch,
                            baselineCompleted = request.baselineCompleted,
                            knownIds = request.knownAssignmentIds.toSet(),
                            snapshots = snapshots,
                            events = events,
                            completedAt = ReminderDatabase.parseInstant(request.completedAt)
                                ?: System.currentTimeMillis(),
                            failure = request.failure,
                            syncCompleted = request.syncCompleted,
                            expectedMutationVersion = request.expectedMutationVersion,
                            baselinedSources = request.baselinedSources?.toSet(),
                        )
                        ReminderPlanApplyResultDto(
                            scheduledDeadlineCount =
                                (resultMap["scheduledDeadlineCount"] as Number).toLong(),
                            pendingNewCount = (resultMap["pendingNewCount"] as Number).toLong(),
                            warning = resultMap["warning"] as String?,
                        )
                    }
                }

                override fun recordAttempt(
                    request: RecordReminderAttemptDto,
                    callback: (Result<Unit>) -> Unit,
                ) {
                    tasks.executePigeon(callback) {
                        database.recordAttempt(
                            accountHash = requireNonBlank(request.accountHash, "accountHash"),
                            sessionEpoch = request.sessionEpoch,
                            attemptedAt = ReminderDatabase.parseInstant(request.attemptedAt)
                                ?: System.currentTimeMillis(),
                            dataSucceeded = request.dataSucceeded,
                            fullSucceeded = request.fullSucceeded,
                            failure = request.failure,
                        )
                    }
                }

                override fun inspectHealth(
                    accountHash: String,
                    sessionEpoch: Long,
                    callback: (Result<BackgroundReminderHealthDto>) -> Unit,
                ) {
                    tasks.executePigeon(callback) {
                        val state = database.loadPlanState(
                            requireNonBlank(accountHash, "accountHash"),
                            sessionEpoch,
                        )
                        val counts = database.counts(state.accountHash)
                        val queryErrors = mutableListOf<String>()
                        val listenerGranted = try {
                            NotificationManagerCompat.getEnabledListenerPackages(appContext)
                                .contains(appContext.packageName)
                        } catch (error: RuntimeException) {
                            Log.w(
                                TAG,
                                "listener_permission_read_failed:${error.javaClass.simpleName}",
                            )
                            queryErrors.add("通知使用权状态读取失败")
                            false
                        }
                        BackgroundReminderHealthDto(
                            backgroundEnabled = state.backgroundEnabled,
                            intervalMinutes = state.intervalMinutes.toLong(),
                            newAssignmentReminderEnabled = state.newAssignmentEnabled,
                            notificationListenerEnabled = state.listenerEnabled,
                            notificationListenerGranted = listenerGranted,
                            nextCheckAt = state.nextCheckAt?.toIsoUtc(),
                            pendingNewCount = counts.first.toLong(),
                            pendingDeadlineCount = counts.second.toLong(),
                            baselineCompleted = state.baselineCompleted,
                            pendingSignalCount = counts.third.toLong(),
                            migrationPending =
                                (state.migrationState != "native_active" || state.pendingUpdate),
                            lastFailure = state.lastFailure,
                            queryErrors = queryErrors,
                        )
                    }
                }

                override fun cancelAssignmentReminders(
                    accountHash: String,
                    callback: (Result<Unit>) -> Unit,
                ) {
                    tasks.executePigeon(callback) {
                        AssignmentNotificationPublisher.cancelForAccount(
                            appContext,
                            database,
                            requireNonBlank(accountHash, "accountHash"),
                        )
                    }
                }

                override fun cancelAssignmentDeliveryKeepEvents(
                    targetHash: String?,
                    expectedActiveHash: String?,
                    expectedActiveEpoch: Long,
                    clearOldAccount: Boolean,
                    callback: (Result<Unit>) -> Unit,
                ) {
                    tasks.executePigeon(callback) {
                        reconcilePrivacyDeliveryForSession(
                            appContext, database,
                            targetHash?.let { requireNonBlank(it, "targetHash") },
                            expectedActiveHash, expectedActiveEpoch, clearOldAccount,
                        )
                    }
                }

                override fun getReminderHistoryControl(
                    accountHash: String?,
                    sessionEpoch: Long?,
                    callback: (Result<ReminderHistoryControlDto>) -> Unit,
                ) {
                    tasks.executePigeon(callback) {
                        val snapshot = ReminderHistoryStore.controlSnapshot(
                            appContext,
                            accountHash,
                            sessionEpoch,
                        )
                        ReminderHistoryControlDto(
                            historyGeneration = snapshot.historyGeneration,
                            recordingEnabled = snapshot.recordingEnabled,
                            ownerMatches = snapshot.ownerMatches,
                            purgePending = snapshot.purgePending,
                            purgeToken = snapshot.purgeToken,
                        )
                    }
                }

                override fun acquireReminderObservationContext(
                    accountHash: String,
                    sessionEpoch: Long,
                    callback: (Result<ReminderObservationContextDto>) -> Unit,
                ) {
                    tasks.executePigeon(callback) {
                        val ctx = ReminderHistoryStore.acquireObservationContext(
                            appContext,
                            database,
                            requireNonBlank(accountHash, "accountHash"),
                            sessionEpoch,
                        )
                        ReminderObservationContextDto(
                            accountHash = ctx.accountHash,
                            sessionEpoch = ctx.sessionEpoch,
                            historyGeneration = ctx.historyGeneration,
                            operationSequence = ctx.operationSequence,
                        )
                    }
                }

                override fun appendReminderObservation(
                    context: ReminderObservationContextDto,
                    observation: ReminderObservationDto,
                    callback: (Result<String>) -> Unit,
                ) {
                    tasks.executePigeon(callback) {
                        ReminderHistoryStore.appendObservation(
                            appContext,
                            database,
                            context.toNativeContext(),
                            observation.toNativeInput(),
                        )
                    }
                }

                override fun recordReminderScheduleOutcome(
                    context: ReminderObservationContextDto,
                    outcomes: List<ReminderScheduleOutcomeDto>,
                    callback: (Result<ReminderScheduleOutcomeResultDto>) -> Unit,
                ) {
                    tasks.executePigeon(callback) {
                        val mapped = outcomes.map { item ->
                            ReminderScheduleOutcomeInput(
                                subjectKind = item.subjectKind,
                                subjectId = item.subjectId?.takeIf { it.isNotBlank() },
                                logicalKey = item.logicalKey,
                                category = item.category,
                                stage = item.stage,
                                reasonCode = item.reasonCode?.takeIf { it.isNotBlank() },
                                observedAt = ReminderDatabase.parseInstant(item.observedAt),
                                scheduledAt = ReminderDatabase.parseInstant(item.scheduledAt),
                                notificationId = item.notificationId?.toInt(),
                                expectedPayload = item.expectedPayload?.takeIf { it.isNotBlank() },
                                evidenceState = item.evidenceState?.takeIf { it.isNotBlank() },
                                batchKey = item.batchKey?.takeIf { it.isNotBlank() },
                            )
                        }
                        val result = ReminderHistoryStore.recordScheduleOutcome(
                            appContext,
                            database,
                            context.toNativeContext(),
                            mapped,
                        )
                        ReminderScheduleOutcomeResultDto(
                            evidenceUpdated = (result["evidenceUpdated"] as Number).toLong(),
                            evidenceIgnored = (result["evidenceIgnored"] as Number).toLong(),
                            inserted = (result["inserted"] as Number).toLong(),
                            duplicate = (result["duplicate"] as Number).toLong(),
                            expired = (result["expired"] as Number).toLong(),
                            warning = result["warning"] as String?,
                        )
                    }
                }

                override fun listReminderHistory(
                    context: ReminderObservationContextDto,
                    snapshotMaxId: Long?,
                    beforeId: Long?,
                    category: String?,
                    subjectRefs: List<ReminderSubjectRefDto>,
                    callback: (Result<ReminderHistoryPageDto>) -> Unit,
                ) {
                    tasks.executePigeon(callback) {
                        val result = ReminderHistoryStore.listHistory(
                            appContext,
                            database,
                            context.toNativeContext(),
                            snapshotMaxId = snapshotMaxId,
                            beforeId = beforeId,
                            category = category,
                            subjectRefs = subjectRefs.toRefPairs(),
                        )
                        val rawItems = (result["items"] as? List<*>)
                            ?.filterIsInstance<Map<*, *>>()
                            .orEmpty()
                        ReminderHistoryPageDto(
                            items = rawItems.map { item ->
                                ReminderHistoryItemDto(
                                    id = (item["id"] as Number).toLong(),
                                    observationId = item["observationId"] as String,
                                    operationSequence = (item["operationSequence"] as Number)
                                        .toLong(),
                                    subjectKind = item["subjectKind"] as String,
                                    subjectId = item["subjectId"] as String?,
                                    logicalKey = item["logicalKey"] as String,
                                    category = item["category"] as String,
                                    stage = item["stage"] as String,
                                    reasonCode = item["reasonCode"] as String?,
                                    observedAt = (item["observedAt"] as Number).toLong(),
                                    scheduledAt = (item["scheduledAt"] as? Number)?.toLong(),
                                    notificationId = (item["notificationId"] as? Number)?.toLong(),
                                    batchKey = item["batchKey"] as String?,
                                )
                            },
                            snapshotMaxId = (result["snapshotMaxId"] as Number).toLong(),
                            nextBeforeId = (result["nextBeforeId"] as? Number)?.toLong(),
                            checkedAt = (result["checkedAt"] as Number).toLong(),
                            historyGeneration = (result["historyGeneration"] as Number).toLong(),
                        )
                    }
                }

                override fun inspectReminderSubjects(
                    context: ReminderObservationContextDto,
                    subjectRefs: List<ReminderSubjectRefDto>,
                    callback: (Result<ReminderSubjectEvidenceDto>) -> Unit,
                ) {
                    tasks.executePigeon(callback) {
                        val result = ReminderHistoryStore.inspectSubjects(
                            appContext,
                            database,
                            context.toNativeContext(),
                            subjectRefs.toRefPairs(),
                        )
                        val nativeEvents = (result["nativeEvents"] as? List<*>)
                            ?.filterIsInstance<Map<*, *>>()
                            .orEmpty()
                            .map { item ->
                                ReminderNativeSubjectEvidenceDto(
                                    subjectKind = item["subjectKind"] as String,
                                    subjectId = item["subjectId"] as String?,
                                    eventId = item["eventId"] as String,
                                    category = item["category"] as String,
                                    logicalKey = item["logicalKey"] as String,
                                    state = item["state"] as String,
                                    scheduledAt = (item["scheduledAt"] as? Number)?.toLong(),
                                    notificationId = (item["notificationId"] as? Number)?.toLong(),
                                    evidenceAt = (item["evidenceAt"] as? Number)?.toLong(),
                                    alarmScheduled = item["alarmScheduled"] as? Boolean,
                                )
                            }
                        val pluginEvidence = (result["pluginEvidence"] as? List<*>)
                            ?.filterIsInstance<Map<*, *>>()
                            .orEmpty()
                            .map { item ->
                                ReminderPluginSubjectEvidenceDto(
                                    subjectKind = item["subjectKind"] as String,
                                    subjectId = item["subjectId"] as String?,
                                    logicalKey = item["logicalKey"] as String,
                                    category = item["category"] as String,
                                    state = item["state"] as String,
                                    scheduledAt = (item["scheduledAt"] as? Number)?.toLong(),
                                    notificationId = (item["notificationId"] as? Number)?.toLong(),
                                    expectedPayload = item["expectedPayload"] as String?,
                                    evidenceAt = (item["evidenceAt"] as? Number)?.toLong(),
                                )
                            }
                        val warnings = (result["queryWarnings"] as? List<*>)
                            ?.filterIsInstance<String>()
                            .orEmpty()
                        ReminderSubjectEvidenceDto(
                            checkedAt = (result["checkedAt"] as Number).toLong(),
                            nativeEvents = nativeEvents,
                            pluginEvidence = pluginEvidence,
                            queryWarnings = warnings,
                            historyGeneration = (result["historyGeneration"] as Number).toLong(),
                        )
                    }
                }

                override fun beginReminderHistoryLogout(
                    expectedHistoryGeneration: Long,
                    requestId: String,
                    accountHash: String,
                    sessionEpoch: Long,
                    callback: (Result<ReminderHistoryLogoutStartDto>) -> Unit,
                ) {
                    tasks.executePigeon(callback) {
                        val result = ReminderHistoryStore.beginLogout(
                            appContext,
                            expectedHistoryGeneration,
                            requireNonBlank(requestId, "requestId"),
                        )
                        ReminderHistoryLogoutStartDto(
                            state = result["state"] as String,
                            historyGeneration = (result["historyGeneration"] as Number).toLong(),
                            purgeToken = result["purgeToken"] as String?,
                        )
                    }
                }

                override fun finishReminderHistoryLogout(
                    purgeToken: String,
                    callback: (Result<ReminderHistoryLogoutFinishDto>) -> Unit,
                ) {
                    tasks.executePigeon(callback) {
                        val result = ReminderHistoryStore.finishLogout(
                            appContext,
                            database,
                            requireNonBlank(purgeToken, "purgeToken"),
                        )
                        ReminderHistoryLogoutFinishDto(
                            cleared = result["cleared"] == true,
                            historyGeneration = (result["historyGeneration"] as Number).toLong(),
                        )
                    }
                }

                override fun enableReminderHistorySession(
                    accountHash: String,
                    sessionEpoch: Long,
                    expectedHistoryGeneration: Long,
                    callback: (Result<ReminderHistorySessionEnableDto>) -> Unit,
                ) {
                    tasks.executePigeon(callback) {
                        val result = ReminderHistoryStore.enableSession(
                            appContext,
                            database,
                            requireNonBlank(accountHash, "accountHash"),
                            sessionEpoch,
                            expectedHistoryGeneration,
                        )
                        ReminderHistorySessionEnableDto(
                            historyGeneration = (result["historyGeneration"] as Number).toLong(),
                            recordingEnabled = result["recordingEnabled"] == true,
                        )
                    }
                }

                override fun sendTestDeadlineNotification(
                    accountHash: String?,
                    channelId: String?,
                    delayMillis: Long,
                    callback: (Result<TestDeadlineNotificationOutcomeDto>) -> Unit,
                ) {
                    tasks.executePigeon(callback) {
                        val result = AssignmentNotificationPublisher.publishTestDeadlineNotification(
                            context = appContext,
                            database = database,
                            accountHash = accountHash,
                            requestedChannelId = channelId,
                            delayMillis = delayMillis.coerceIn(0L, 10_000L),
                        )
                        TestDeadlineNotificationOutcomeDto(
                            status = result.status,
                            channelId = result.channelId,
                            warning = result.warning,
                            retryAfterAt = result.retryAfterAt,
                        )
                    }
                }
            },
        )
    }

    // Identity mutations and both privacy actions use the same reminder
    // executor. This check must run inside the task, before system effects.
    private fun requireCleanupIdentity(
        database: ReminderDatabase,
        activeHash: String?,
        epoch: Long,
    ) {
        val matches = if (activeHash == null) {
            epoch == 0L && database.activeAccount() == null
        } else {
            epoch > 0 && database.isSessionCurrent(activeHash, epoch)
        }
        if (!matches) {
            throw FlutterError("stale_session", "原生提醒身份已变化，旧清理未执行", null)
        }
    }

    internal fun clearReminderAccountForSession(
        context: Context,
        database: ReminderDatabase,
        accountHash: String,
        epoch: Long,
    ): Long {
        requireCleanupIdentity(database, accountHash, epoch)
        return clearReminderAccount(context, database, accountHash)
    }

    internal fun reconcilePrivacyDeliveryForSession(
        context: Context,
        database: ReminderDatabase,
        targetHash: String?,
        activeHash: String?,
        epoch: Long,
        clearOldAccount: Boolean,
    ) {
        val anonymousOldCleanup = activeHash == null && epoch == 0L &&
            targetHash != null && clearOldAccount
        if (!anonymousOldCleanup) requireCleanupIdentity(database, activeHash, epoch)
        if (targetHash == null && activeHash == null && !clearOldAccount) return
        if (targetHash == null) {
            throw FlutterError("stale_session", "原生提醒清理目标未确认", null)
        }
        if ((targetHash != activeHash) != clearOldAccount) {
            throw FlutterError("stale_session", "原生提醒清理目标未确认", null)
        }
        if (clearOldAccount) {
            clearReminderAccount(context, database, targetHash)
        }
        AssignmentNotificationPublisher.cancelDeliveryForPrivacy(context, database, targetHash)
    }

    private fun clearReminderAccount(
        context: Context,
        database: ReminderDatabase,
        accountHash: String,
    ): Long {
        database.readAccount(accountHash)?.let { previous ->
            BackgroundWorkScheduler.cancelAllForAccount(context, accountHash, previous.sessionEpoch)
        } ?: BackgroundWorkScheduler.retireLegacyWork(context)
        AssignmentNotificationPublisher.cancelForAccount(context, database, accountHash)
        val epoch = database.clearActiveAccount(accountHash)
        if (database.activeAccount() == null) {
            AssignmentWidgetProvider.clearForUnauthenticated(context)
        }
        return epoch
    }

    internal fun applyPlanAndRecord(
        appContext: Context,
        database: ReminderDatabase,
        accountHash: String,
        sessionEpoch: Long,
        baselineCompleted: Boolean,
        knownIds: Set<String>,
        snapshots: List<StoredReminderSnapshot>,
        events: List<StoredReminderEvent>,
        completedAt: Long,
        failure: String?,
        syncCompleted: Boolean,
        expectedMutationVersion: Long,
        baselinedSources: Set<String>?,
        now: ZonedDateTime = ZonedDateTime.now(),
    ): Map<String, Any?> {
        val application = database.applyPlan(
            accountHash = accountHash,
            sessionEpoch = sessionEpoch,
            baselineCompleted = baselineCompleted,
            knownIds = knownIds,
            snapshots = snapshots,
            events = events,
            completedAt = completedAt,
            failure = failure,
            syncCompleted = syncCompleted,
            expectedMutationVersion = expectedMutationVersion,
            baselinedSources = baselinedSources,
        )
        val warnings = mutableListOf<String>()
        AssignmentNotificationPublisher.reconcileInvalidatedEvents(
            appContext,
            database,
            application.invalidatedEvents,
            now.toInstant(),
        )?.let(warnings::add)
        val missingAlarmEvents = application.desiredDeadlineEvents.filter { event ->
            !AssignmentAlarmScheduler.hasDeadlineAlarm(appContext, event)
        }
        application.desiredDeadlineEvents.forEach {
            AssignmentAlarmScheduler.scheduleDeadline(appContext, it)
        }
        val scheduledEvents = (application.scheduledDeadlineEvents + missingAlarmEvents)
            .distinctBy { it.eventId }
        val observedAtMillis = now.toInstant().toEpochMilli()
        if (scheduledEvents.isNotEmpty()) {
            AssignmentNotificationPublisher.recordEventObservations(
                context = appContext,
                database = database,
                events = scheduledEvents,
                stage = "scheduled",
                reasonCode = null,
                notificationId = null,
                observedAt = observedAtMillis,
                useEventNotificationId = true,
            )?.let(warnings::add)
        }
        if (application.pendingNewCount == 0) {
            AssignmentAlarmScheduler.cancelNewAssignmentWindow(appContext, accountHash)
        }
        if (DeadlineQuietHoursPolicy.isInAudibleNewWindow(now.toInstant(), now.zone)) {
            val published = AssignmentNotificationPublisher.publishPendingNewAssignments(
                appContext,
                database,
                accountHash,
                now.toInstant(),
            )
            published.warning?.let(warnings::add)
            published.historyWarning?.let(warnings::add)
        } else if (application.pendingNewCount > 0) {
            AssignmentAlarmScheduler.scheduleNewAssignmentWindow(
                appContext,
                accountHash,
                now.toInstant(),
                now.zone,
            )
            if (application.newEvents.isNotEmpty()) {
                val windowStart = DeadlineQuietHoursPolicy
                    .nextAudibleNewWindowStart(now.toInstant(), now.zone)
                    .toEpochMilli()
                AssignmentNotificationPublisher.recordEventObservations(
                    context = appContext,
                    database = database,
                    events = application.newEvents,
                    stage = "deferred",
                    reasonCode = "outsideWindow",
                    notificationId = null,
                    observedAt = observedAtMillis,
                    scheduledAtOverride = windowStart,
                )?.let(warnings::add)
            }
        }
        val warning = warnings.distinct().takeIf { it.isNotEmpty() }?.joinToString("；")
        return mapOf(
            "scheduledDeadlineCount" to application.desiredDeadlineEvents.size,
            "pendingNewCount" to application.pendingNewCount,
            "warning" to warning,
        )
    }

    private inline fun <T> syncCall(action: () -> T): T {
        try {
            return action()
        } catch (error: ReminderHistoryException) {
            throw FlutterError(error.code, error.message, null)
        } catch (error: FlutterError) {
            throw error
        } catch (error: Exception) {
            throw FlutterError("background_reminder_error", error.message, null)
        }
    }

    private fun requireNonBlank(value: String, key: String): String =
        value.takeIf { it.isNotBlank() } ?: throw IllegalArgumentException("缺少参数 $key")

    private fun syncLeaseReply(
        callback: (Result<SyncLeaseAcquisitionDto>) -> Unit,
    ): BackgroundLeaseRequests.Reply = object : BackgroundLeaseRequests.Reply {
        override fun success(value: Any?) {
            val map = value as? Map<*, *>
            callback(
                Result.success(
                    SyncLeaseAcquisitionDto(
                        acquired = map?.get("acquired") == true,
                        waited = map?.get("waited") == true,
                        lastAttemptAt = map?.get("lastAttemptAt") as? String,
                        lastFullSuccessAt = map?.get("lastFullSuccessAt") as? String,
                    ),
                ),
            )
        }

        override fun error(error: Exception) {
            callback(
                Result.failure(
                    FlutterError(
                        "background_reminder_error",
                        error.message ?: error.javaClass.simpleName,
                        null,
                    ),
                ),
            )
        }
    }

    private fun writeLeaseReply(
        callback: (Result<Boolean>) -> Unit,
    ): BackgroundLeaseRequests.Reply = object : BackgroundLeaseRequests.Reply {
        override fun success(value: Any?) {
            callback(Result.success(value == true))
        }

        override fun error(error: Exception) {
            callback(
                Result.failure(
                    FlutterError(
                        "background_reminder_error",
                        error.message ?: error.javaClass.simpleName,
                        null,
                    ),
                ),
            )
        }
    }

    private fun ReminderSnapshotDto.toStoredSnapshot(
        accountHash: String,
        sessionEpoch: Long,
    ): StoredReminderSnapshot = StoredReminderSnapshot(
        accountHash = accountHash,
        assignmentId = assignmentId,
        sessionEpoch = sessionEpoch,
        courseName = courseName,
        title = title,
        deadlineAt = ReminderDatabase.parseInstant(deadlineAt),
        deadlineTrusted = deadlineTrusted,
        deadlineReadFailed = deadlineReadFailed,
        status = status,
        completed = completed,
        hidden = hidden,
        followed = followed,
        formal = formal,
        inAssignmentScope = inAssignmentScope,
        eventKind = eventKind,
        deadlineSource = deadlineSource.ifBlank { "unknown" },
    )

    private fun ReminderEventDto.toStoredEvent(
        accountHash: String,
        sessionEpoch: Long,
    ): StoredReminderEvent = StoredReminderEvent(
        eventId = eventId,
        accountHash = accountHash,
        sessionEpoch = sessionEpoch,
        type = type,
        eventKind = eventKind,
        deadlineSource = deadlineSource.ifBlank { "unknown" },
        assignmentId = assignmentId,
        courseName = courseName,
        title = title,
        notifyAt = ReminderDatabase.parseInstant(notifyAt) ?: 0L,
        deadlineAt = ReminderDatabase.parseInstant(deadlineAt),
        offsets = offsets.map { it.toInt() },
        slotKind = slotKind.ifBlank { "offset" },
        batchId = batchId?.takeIf { it.isNotBlank() },
        status = ReminderDatabase.STATUS_PENDING,
        notificationId = ReminderDatabase.stableNotificationId(eventId),
    )

    private fun ReminderObservationContextDto.toNativeContext(): ReminderObservationContext =
        ReminderObservationContext(
            accountHash = requireNonBlank(accountHash, "context.accountHash"),
            sessionEpoch = sessionEpoch,
            historyGeneration = historyGeneration,
            operationSequence = operationSequence,
        )

    private fun ReminderObservationDto.toNativeInput(): ReminderHistoryObservationInput =
        ReminderHistoryObservationInput(
            observationId = observationId?.takeIf { it.isNotBlank() },
            ordinal = ordinal.toInt(),
            subjectKind = requireNonBlank(subjectKind, "observation.subjectKind"),
            subjectId = subjectId?.takeIf { it.isNotBlank() },
            logicalKey = requireNonBlank(logicalKey, "observation.logicalKey"),
            category = requireNonBlank(category, "observation.category"),
            stage = requireNonBlank(stage, "observation.stage"),
            reasonCode = reasonCode?.takeIf { it.isNotBlank() },
            observedAt = ReminderDatabase.parseInstant(observedAt),
            scheduledAt = ReminderDatabase.parseInstant(scheduledAt),
            notificationId = notificationId?.toInt(),
            batchKey = batchKey?.takeIf { it.isNotBlank() },
        )

    private fun List<ReminderSubjectRefDto>.toRefPairs(): List<Pair<String, String?>> = map {
        it.kind to it.id?.takeIf { value -> value.isNotBlank() }
    }

    private fun Long.toIsoUtc(): String = Instant.ofEpochMilli(this).toString()
}

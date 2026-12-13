package com.example.studyassistant

import android.content.Context
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteException
import android.database.sqlite.SQLiteOpenHelper
import android.util.Log
import androidx.annotation.VisibleForTesting
import org.json.JSONObject
import java.time.Instant
import java.time.ZoneId

class ReminderDatabase private constructor(
    context: Context,
    databaseName: String = DATABASE_NAME,
    private val upgradeZone: ZoneId? = null,
) : SQLiteOpenHelper(context.applicationContext, databaseName, null, DATABASE_VERSION) {
    private val appContext = context.applicationContext

    internal val accountsTable = ReminderAccountsTable(this)
    internal val snapshotsAndEventsTable = ReminderSnapshotsAndEventsTable(this)
    internal val signalsAndAttemptsTable = ReminderSignalsAndAttemptsTable(this)
    internal val historyAndEvidenceTable = ReminderHistoryAndEvidenceTable(this)

    data class PlanApplication(
        val desiredDeadlineEvents: List<StoredReminderEvent>,
        val invalidatedEvents: List<StoredReminderEvent>,
        val newEvents: List<StoredReminderEvent>,
        val pendingNewCount: Int,
        val pendingDeadlineCount: Int,
        val scheduledDeadlineEvents: List<StoredReminderEvent> = emptyList(),
    )

    override fun onCreate(db: SQLiteDatabase) = logSchemaFailure("onCreate") {
        createReminderSchema(db)
    }

    override fun onUpgrade(
        db: SQLiteDatabase,
        oldVersion: Int,
        newVersion: Int,
    ) = logSchemaFailure("onUpgrade") {
        upgradeReminderSchema(appContext, upgradeZone, db, oldVersion, newVersion)
    }

    private inline fun logSchemaFailure(stage: String, changeSchema: () -> Unit) {
        try {
            changeSchema()
        } catch (error: SQLiteException) {
            Log.w(TAG, "$stage ${error.javaClass.simpleName}")
            throw error
        }
    }

    @Synchronized
    fun ensureActiveAccount(accountHash: String): ReminderAccountState =
        accountsTable.ensureActiveAccount(accountHash)

    @Synchronized
    fun switchAccount(previousHash: String?, targetHash: String): ReminderAccountState =
        accountsTable.switchAccount(previousHash, targetHash)

    @Synchronized
    fun rotateSessionEpoch(accountHash: String): Long =
        accountsTable.rotateSessionEpoch(accountHash)

    @Synchronized
    fun clearActiveAccount(accountHash: String): Long =
        accountsTable.clearActiveAccount(accountHash)

    @Synchronized
    fun isSessionCurrent(accountHash: String, sessionEpoch: Long): Boolean =
        accountsTable.isSessionCurrent(accountHash, sessionEpoch)

    @Synchronized
    fun readAccount(accountHash: String): ReminderAccountState? =
        accountsTable.readAccount(accountHash)

    @Synchronized
    fun activeAccount(): ReminderAccountState? =
        accountsTable.activeAccount()

    @Synchronized
    fun updateSettings(
        accountHash: String,
        sessionEpoch: Long,
        backgroundEnabled: Boolean,
        intervalMinutes: Int,
        listenerEnabled: Boolean,
        newAssignmentEnabled: Boolean,
        showDetails: Boolean,
        allowUrgentNightBreakthrough: Boolean? = null,
        deadlineChannelId: String? = null,
    ): ReminderAccountState = accountsTable.updateSettings(
        accountHash = accountHash,
        sessionEpoch = sessionEpoch,
        backgroundEnabled = backgroundEnabled,
        intervalMinutes = intervalMinutes,
        listenerEnabled = listenerEnabled,
        newAssignmentEnabled = newAssignmentEnabled,
        showDetails = showDetails,
        allowUrgentNightBreakthrough = allowUrgentNightBreakthrough,
        deadlineChannelId = deadlineChannelId,
    )

    @Synchronized
    fun loadPlanState(accountHash: String, sessionEpoch: Long): ReminderAccountState =
        accountsTable.loadPlanState(accountHash, sessionEpoch)

    @Synchronized
    fun markPendingUpdate(accountHash: String, sessionEpoch: Long) =
        accountsTable.markPendingUpdate(accountHash, sessionEpoch)

    @Synchronized
    fun recordAttempt(
        accountHash: String,
        sessionEpoch: Long,
        attemptedAt: Long,
        dataSucceeded: Boolean,
        fullSucceeded: Boolean,
        failure: String?,
    ) = accountsTable.recordAttempt(
        accountHash = accountHash,
        sessionEpoch = sessionEpoch,
        attemptedAt = attemptedAt,
        dataSucceeded = dataSucceeded,
        fullSucceeded = fullSucceeded,
        failure = failure,
    )

    @Synchronized
    fun setNextCheckAt(accountHash: String, nextCheckAt: Long?) =
        accountsTable.setNextCheckAt(accountHash, nextCheckAt)

    @Synchronized
    fun applyPlan(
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
        baselinedSources: Set<String>? = null,
    ): PlanApplication = snapshotsAndEventsTable.applyPlan(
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

    /**
     * Notification ids owned by the native reminder database, across accounts.
     * Legacy plugin notifications can share the same numeric id range, so an id
     * alone is never ownership evidence; this set only protects rows the native
     * publisher may still be showing.
     */
    @Synchronized
    fun notificationIds(): Set<Int> = snapshotsAndEventsTable.notificationIds()

    @Synchronized
    fun eventsForAccount(accountHash: String): List<StoredReminderEvent> =
        snapshotsAndEventsTable.eventsForAccount(accountHash)

    @Synchronized
    fun eventsForNotification(notificationId: Int): List<StoredReminderEvent> =
        snapshotsAndEventsTable.eventsForNotification(notificationId)

    @Synchronized
    fun submittedNotificationMembers(notificationId: Int, now: Long): List<StoredReminderEvent> =
        snapshotsAndEventsTable.submittedNotificationMembers(notificationId, now)

    @Synchronized
    fun event(eventId: String): StoredReminderEvent? =
        snapshotsAndEventsTable.event(eventId)

    @Synchronized
    fun pendingNewEvents(accountHash: String): List<StoredReminderEvent> =
        snapshotsAndEventsTable.pendingNewEvents(accountHash)

    @Synchronized
    fun pendingDeadlineEvents(accountHash: String): List<StoredReminderEvent> =
        snapshotsAndEventsTable.pendingDeadlineEvents(accountHash)

    @Synchronized
    fun markEventSubmitted(
        eventId: String,
        notificationId: Int,
        accountHash: String,
        assignmentId: String,
        type: String,
    ) = snapshotsAndEventsTable.markEventSubmitted(
        eventId = eventId,
        notificationId = notificationId,
        accountHash = accountHash,
        assignmentId = assignmentId,
        type = type,
    )

    @Synchronized
    fun updateEventNotifyAt(eventId: String, notifyAt: Long, slotKind: String? = null) =
        snapshotsAndEventsTable.updateEventNotifyAt(eventId, notifyAt, slotKind)

    @Synchronized
    fun cancelEvent(eventId: String): ReminderAccountState? =
        snapshotsAndEventsTable.cancelEvent(eventId)

    @Synchronized
    fun cancelAssignmentReminders(accountHash: String): List<StoredReminderEvent> =
        snapshotsAndEventsTable.cancelAssignmentReminders(accountHash)

    @Synchronized
    fun cancelDeadlineReminders(accountHash: String): List<StoredReminderEvent> =
        snapshotsAndEventsTable.cancelDeadlineReminders(accountHash)

    @Synchronized
    fun snapshot(accountHash: String, assignmentId: String): StoredReminderSnapshot? =
        snapshotsAndEventsTable.snapshot(accountHash, assignmentId)

    @Synchronized
    fun recordSignal(
        accountHash: String,
        sessionEpoch: Long,
        signalKey: String,
        receivedAt: Long,
    ): Long = signalsAndAttemptsTable.recordSignal(
        accountHash = accountHash,
        sessionEpoch = sessionEpoch,
        signalKey = signalKey,
        receivedAt = receivedAt,
    )

    @Synchronized
    fun pruneStaleData(now: Long = System.currentTimeMillis()) {
        transaction { pruneStaleDataLocked(now) }
    }

    @Synchronized
    fun consumeSignal(accountHash: String, version: Long, sessionEpoch: Long?) =
        signalsAndAttemptsTable.consumeSignal(accountHash, version, sessionEpoch)

    /**
     * Claims the latest signal that has not already been consumed or attempted.
     *
     * The attempted version is persisted before the Flutter engine starts, so
     * failures, timeouts and process death cannot re-create a chain for the
     * same signal. The unconsumed signal remains available to a normal daytime
     * or manual check.
     */
    @Synchronized
    fun claimNotificationSignal(
        accountHash: String,
        sessionEpoch: Long,
        attemptedAt: Long = System.currentTimeMillis(),
    ): Long? = signalsAndAttemptsTable.claimNotificationSignal(
        accountHash = accountHash,
        sessionEpoch = sessionEpoch,
        attemptedAt = attemptedAt,
    )

    @Synchronized
    fun claimNotificationAttempt(
        accountHash: String,
        sessionEpoch: Long,
        attemptedAt: Long = System.currentTimeMillis(),
        ownerWorkId: String? = null,
    ): NotificationSignalClaim? = signalsAndAttemptsTable.claimNotificationAttempt(
        accountHash = accountHash,
        sessionEpoch = sessionEpoch,
        attemptedAt = attemptedAt,
        ownerWorkId = ownerWorkId,
    )

    @Synchronized
    fun rollbackUnstartedNotificationAttempt(claim: NotificationSignalClaim): Boolean =
        signalsAndAttemptsTable.rollbackUnstartedNotificationAttempt(claim)

    /**
     * Releases a still-unconsumed claim even when another valid sync moved the
     * consumed watermark inside the claimed range. The token, owner, attempt
     * phase and the real consumption boundary are checked together.
     */
    @Synchronized
    fun releaseNotificationAttempt(claim: NotificationSignalClaim): Boolean =
        signalsAndAttemptsTable.releaseNotificationAttempt(claim)

    @Synchronized
    fun notificationAttempt(accountHash: String): NotificationAttempt? =
        signalsAndAttemptsTable.notificationAttempt(accountHash)

    @Synchronized
    fun markNotificationAttemptPhase(
        accountHash: String,
        sessionEpoch: Long,
        claimToken: String,
        phase: NotificationAttemptPhase,
        ownerWorkId: String? = null,
        allowRemoteAuthorizedDowngrade: Boolean = false,
    ): Boolean = signalsAndAttemptsTable.markNotificationAttemptPhase(
        accountHash = accountHash,
        sessionEpoch = sessionEpoch,
        claimToken = claimToken,
        phase = phase,
        ownerWorkId = ownerWorkId,
        allowRemoteAuthorizedDowngrade = allowRemoteAuthorizedDowngrade,
    )

    @Synchronized
    fun settleNotificationAttempt(
        accountHash: String,
        sessionEpoch: Long,
        claimToken: String,
        ownerWorkId: String? = null,
    ): Boolean = signalsAndAttemptsTable.settleNotificationAttempt(
        accountHash = accountHash,
        sessionEpoch = sessionEpoch,
        claimToken = claimToken,
        ownerWorkId = ownerWorkId,
    )

    @Synchronized
    fun authorizeNotificationRemoteStart(
        accountHash: String,
        sessionEpoch: Long,
        claimToken: String,
        ownerWorkId: String,
        now: Instant = Instant.now(),
        zone: ZoneId = ZoneId.systemDefault(),
    ): NotificationRemoteAuthorization = signalsAndAttemptsTable.authorizeNotificationRemoteStart(
        accountHash = accountHash,
        sessionEpoch = sessionEpoch,
        claimToken = claimToken,
        ownerWorkId = ownerWorkId,
        now = now,
        zone = zone,
    )

    @Synchronized
    fun lastSignalCheckAt(accountHash: String): Long? =
        accountsTable.lastSignalCheckAt(accountHash)

    @Synchronized
    fun counts(accountHash: String): Triple<Int, Int, Int> =
        accountsTable.counts(accountHash)

    @Synchronized
    fun insertReminderHistory(
        accountHash: String,
        sessionEpoch: Long,
        historyGeneration: Long,
        observationId: String,
        operationSequence: Long,
        subjectKind: String,
        subjectId: String?,
        logicalKey: String,
        category: String,
        stage: String,
        reasonCode: String?,
        observedAt: Long,
        scheduledAt: Long?,
        notificationId: Int?,
        batchKey: String?,
        retentionCutoff: Long,
        maxRows: Int,
        currentPrunedThrough: () -> Long,
        persistPrunedThrough: (Long) -> Unit,
    ): ReminderHistoryInsertResult = transaction {
        historyAndEvidenceTable.insertReminderHistoryLocked(
            accountHash = accountHash,
            sessionEpoch = sessionEpoch,
            historyGeneration = historyGeneration,
            observationId = observationId,
            operationSequence = operationSequence,
            subjectKind = subjectKind,
            subjectId = subjectId,
            logicalKey = logicalKey,
            category = category,
            stage = stage,
            reasonCode = reasonCode,
            observedAt = observedAt,
            scheduledAt = scheduledAt,
            notificationId = notificationId,
            batchKey = batchKey,
            retentionCutoff = retentionCutoff,
            maxRows = maxRows,
            currentPrunedThrough = currentPrunedThrough,
            persistPrunedThrough = persistPrunedThrough,
        )
    }

    @Synchronized
    internal fun insertReminderHistoryBatch(
        observationContext: ReminderObservationContext,
        observations: List<ReminderHistoryObservationInput>,
        readLegacyPrunedThrough: () -> Long,
    ): ReminderHistoryWriteResult {
        if (!accountsTable.isSessionCurrent(
                observationContext.accountHash, observationContext.sessionEpoch,
            )
        ) {
            throw ReminderHistoryException("stale_session", "提醒历史所属会话已变化")
        }
        return historyAndEvidenceTable.insertReminderHistoryBatch(
            observationContext, observations, readLegacyPrunedThrough(),
        )
    }

    @Synchronized
    fun maxReminderHistoryId(
        accountHash: String,
        historyGeneration: Long,
    ): Long = historyAndEvidenceTable.maxReminderHistoryId(accountHash, historyGeneration)

    @Synchronized
    fun listReminderHistory(
        accountHash: String,
        historyGeneration: Long,
        snapshotMaxId: Long?,
        beforeId: Long?,
        category: String?,
        subjectRefs: List<Pair<String, String?>>,
        limit: Int = 50,
    ): List<ReminderHistoryRow> = historyAndEvidenceTable.listReminderHistory(
        accountHash = accountHash,
        historyGeneration = historyGeneration,
        snapshotMaxId = snapshotMaxId,
        beforeId = beforeId,
        category = category,
        subjectRefs = subjectRefs,
        limit = limit,
    )

    @Synchronized
    fun recordReminderScheduleEvidence(
        row: ReminderScheduleEvidenceRow,
    ): Boolean = historyAndEvidenceTable.recordReminderScheduleEvidence(row)

    @Synchronized
    fun removeReminderScheduleEvidence(
        accountHash: String,
        historyGeneration: Long,
        logicalKey: String,
        operationSequence: Long,
    ): Boolean = historyAndEvidenceTable.removeReminderScheduleEvidence(
        accountHash = accountHash,
        historyGeneration = historyGeneration,
        logicalKey = logicalKey,
        operationSequence = operationSequence,
    )

    @Synchronized
    fun scheduleEvidenceForSubject(
        accountHash: String,
        historyGeneration: Long,
        subjectKind: String,
        subjectId: String?,
    ): List<ReminderScheduleEvidenceRow> = historyAndEvidenceTable.scheduleEvidenceForSubject(
        accountHash = accountHash,
        historyGeneration = historyGeneration,
        subjectKind = subjectKind,
        subjectId = subjectId,
    )

    @Synchronized
    fun eventsForSubject(
        accountHash: String,
        subjectId: String?,
        sessionEpoch: Long? = null,
    ): List<StoredReminderEvent> = snapshotsAndEventsTable.eventsForSubject(
        accountHash = accountHash,
        subjectId = subjectId,
        sessionEpoch = sessionEpoch,
    )

    @Synchronized
    fun deleteAllReminderHistory() = historyAndEvidenceTable.deleteAllReminderHistory()

    internal fun assertMonitorHeld() {
        check(Thread.holdsLock(this)) {
            "ReminderDatabase monitor lock must be held for table operations"
        }
    }

    internal fun pruneStaleDataLocked(now: Long) {
        assertMonitorHeld()
        signalsAndAttemptsTable.pruneStaleSignalsLocked(now)
        snapshotsAndEventsTable.pruneStaleEventsLocked(now)
        historyAndEvidenceTable.pruneStaleScheduleEvidenceLocked(now)
    }

    internal fun <T> transaction(block: () -> T): T {
        assertMonitorHeld()
        writableDatabase.beginTransaction()
        return try {
            val value = block()
            writableDatabase.setTransactionSuccessful()
            value
        } finally {
            writableDatabase.endTransaction()
        }
    }

    companion object {
        const val EVENT_NEW = "newAssignment"
        const val EVENT_DEADLINE = "deadline"
        const val STATUS_PENDING = "pending"
        const val STATUS_SUBMITTED = "submitted"
        const val STATUS_CANCELLED = "cancelled"
        const val STATUS_INVALID = "invalid"

        internal const val DATABASE_NAME = "assignment_reminders_v1.db"
        internal const val DATABASE_VERSION = 12
        internal const val DAY_MILLIS = 86_400_000L
        internal const val TAG = "ReminderDatabase"

        @Volatile
        private var instance: ReminderDatabase? = null

        fun get(context: Context): ReminderDatabase =
            instance ?: synchronized(this) {
                instance ?: ReminderDatabase(context.applicationContext)
                    .also { instance = it }
            }

        @VisibleForTesting
        fun openForTest(
            context: Context,
            databaseName: String,
            upgradeZone: ZoneId? = null,
        ): ReminderDatabase =
            ReminderDatabase(context.applicationContext, databaseName, upgradeZone)

        fun parseInstant(value: Any?): Long? = parseReminderInstant(value)

        fun stringSet(raw: String?): Set<String> = parseReminderStringSet(raw)

        fun eventFromJson(
            accountHash: String,
            sessionEpoch: Long,
            json: JSONObject,
        ): StoredReminderEvent = reminderEventFromJson(accountHash, sessionEpoch, json)

        fun snapshotFromJson(
            accountHash: String,
            sessionEpoch: Long,
            json: JSONObject,
        ): StoredReminderSnapshot = reminderSnapshotFromJson(accountHash, sessionEpoch, json)

        fun stableNotificationId(eventId: String): Int =
            NativeReminderPolicy.notificationId(eventId)
    }
}

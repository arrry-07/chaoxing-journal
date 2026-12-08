package com.example.studyassistant

import android.database.Cursor
import android.util.Log
import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject
import java.time.Instant
import java.time.format.DateTimeParseException

data class ReminderAccountState(
    val accountHash: String,
    val sessionEpoch: Long,
    val active: Boolean,
    val backgroundEnabled: Boolean,
    val intervalMinutes: Int,
    val listenerEnabled: Boolean,
    val newAssignmentEnabled: Boolean,
    val showDetails: Boolean,
    val baselineCompleted: Boolean,
    val knownAssignmentIds: Set<String>,
    val sentNewAssignmentIds: Set<String>,
    val pendingUpdate: Boolean,
    val mutationVersion: Long,
    val pendingSignalVersion: Long,
    val consumedSignalVersion: Long,
    val attemptedSignalVersion: Long,
    val lastSignalCheckAt: Long?,
    val lastAttemptAt: Long?,
    val lastDataSuccessAt: Long?,
    val lastFullSuccessAt: Long?,
    val lastFailure: String?,
    val nextCheckAt: Long?,
    val migrationState: String,
    val baselinedSources: Set<String> =
        if (baselineCompleted) setOf("courseWork") else emptySet(),
    val claimToken: String? = null,
    val allowUrgentNightBreakthrough: Boolean = false,
    val deadlineChannelId: String = AssignmentNotificationPublisher.CHANNEL_DEADLINES_V3,
)

data class NotificationSignalClaim(
    val accountHash: String,
    val sessionEpoch: Long,
    val version: Long,
    val token: String,
    val claimedAt: Long,
    val priorAttemptedVersion: Long,
    val priorLastSignalCheckAt: Long?,
    val priorPendingVersion: Long,
    val priorConsumedVersion: Long,
    val ownerWorkId: String? = null,
)

enum class NotificationAttemptPhase(val value: String) {
    CLAIMED("claimed"),
    REMOTE_AUTHORIZED("remoteAuthorized"),
    WINDOW_DEFERRED("windowDeferred"),
    SETTLED("settled");

    companion object {
        fun from(value: String?): NotificationAttemptPhase? =
            entries.firstOrNull { it.value == value }
    }
}

data class NotificationAttempt(
    val accountHash: String,
    val sessionEpoch: Long,
    val claimToken: String,
    val ownerWorkId: String?,
    val claimedVersion: Long,
    val claimedAt: Long,
    val priorAttemptedVersion: Long,
    val priorLastSignalCheckAt: Long?,
    val priorConsumedVersion: Long,
    val phase: NotificationAttemptPhase,
)

enum class NotificationRemoteAuthorization {
    GRANTED,
    OUTSIDE_WINDOW,
    STALE,
}

data class StoredReminderSnapshot(
    val accountHash: String,
    val assignmentId: String,
    val sessionEpoch: Long,
    val courseName: String,
    val title: String,
    val deadlineAt: Long?,
    val deadlineTrusted: Boolean,
    val deadlineReadFailed: Boolean,
    val status: String,
    val completed: Boolean,
    val hidden: Boolean,
    val followed: Boolean,
    val formal: Boolean,
    val inAssignmentScope: Boolean = formal,
    val eventKind: String = "deadline",
    val deadlineSource: String = "official",
) {
    fun eligibleAt(now: Long): Boolean =
        inAssignmentScope && followed && !completed && !hidden &&
            (status == "pending" || status == "returned") &&
            deadlineTrusted && !deadlineReadFailed &&
            (eventKind == "deadline" || eventKind == "examStart") &&
            (eventKind != "examStart" || deadlineAt != null) &&
            (deadlineAt == null || deadlineAt > now)

    fun matchesEvent(event: StoredReminderEvent, now: Long): Boolean =
        eligibleAt(now) && accountHash == event.accountHash &&
            sessionEpoch == event.sessionEpoch && assignmentId == event.assignmentId &&
            eventKind == event.eventKind && deadlineAt == event.deadlineAt &&
            (event.type == ReminderDatabase.EVENT_NEW ||
                (event.type == ReminderDatabase.EVENT_DEADLINE &&
                    DeadlineQuietHoursPolicy.isTrustedSource(deadlineSource) &&
                    deadlineSource == event.deadlineSource &&
                    deadlineAt != null && event.notifyAt < deadlineAt))
}

data class StoredReminderEvent(
    val eventId: String,
    val accountHash: String,
    val sessionEpoch: Long,
    val type: String,
    val assignmentId: String,
    val courseName: String,
    val title: String,
    val notifyAt: Long,
    val deadlineAt: Long?,
    val offsets: List<Int>,
    val batchId: String?,
    val status: String,
    val notificationId: Int,
    val eventKind: String = "deadline",
    val updatedAt: Long = 0L,
    val deadlineSource: String = "official",
    val slotKind: String = "offset",
)

data class ReminderHistoryRow(
    val id: Long,
    val accountHash: String,
    val sessionEpoch: Long,
    val historyGeneration: Long,
    val observationId: String,
    val operationSequence: Long,
    val subjectKind: String,
    val subjectId: String?,
    val logicalKey: String,
    val category: String,
    val stage: String,
    val reasonCode: String?,
    val observedAt: Long,
    val scheduledAt: Long?,
    val notificationId: Int?,
    val batchKey: String?,
)

data class ReminderScheduleEvidenceRow(
    val accountHash: String,
    val historyGeneration: Long,
    val logicalKey: String,
    val sessionEpoch: Long,
    val operationSequence: Long,
    val subjectKind: String,
    val subjectId: String?,
    val category: String,
    val scheduledAt: Long?,
    val notificationId: Int?,
    val expectedPayload: String?,
    val state: String,
    val confirmedAt: Long,
)

enum class ReminderHistoryInsertResult {
    INSERTED,
    DUPLICATE,
    EXPIRED,
}

internal fun Cursor.toAccount() = ReminderAccountState(
    accountHash = getString(getColumnIndexOrThrow("account_hash")),
    sessionEpoch = getLong(getColumnIndexOrThrow("session_epoch")),
    active = getInt(getColumnIndexOrThrow("active")) == 1,
    backgroundEnabled = getInt(getColumnIndexOrThrow("background_enabled")) == 1,
    intervalMinutes = NativeReminderPolicy.normalizeDaytimeIntervalMinutes(
        getInt(getColumnIndexOrThrow("interval_minutes")),
    ),
    listenerEnabled = getInt(getColumnIndexOrThrow("listener_enabled")) == 1,
    newAssignmentEnabled = getInt(getColumnIndexOrThrow("new_assignment_enabled")) == 1,
    showDetails = getInt(getColumnIndexOrThrow("show_details")) == 1,
    baselineCompleted = getInt(getColumnIndexOrThrow("baseline_completed")) == 1,
    baselinedSources = parseReminderStringSet(getString(getColumnIndexOrThrow("baselined_sources"))),
    knownAssignmentIds = parseReminderStringSet(getString(getColumnIndexOrThrow("known_ids"))),
    sentNewAssignmentIds = parseReminderStringSet(getString(getColumnIndexOrThrow("sent_new_ids"))),
    pendingUpdate = getInt(getColumnIndexOrThrow("pending_update")) == 1,
    mutationVersion = getLong(getColumnIndexOrThrow("mutation_version")),
    pendingSignalVersion = getLong(getColumnIndexOrThrow("pending_signal_version")),
    consumedSignalVersion = getLong(getColumnIndexOrThrow("consumed_signal_version")),
    attemptedSignalVersion = getLong(getColumnIndexOrThrow("attempted_signal_version")),
    lastSignalCheckAt = nullableLong("last_signal_check_at"),
    lastAttemptAt = nullableLong("last_attempt_at"),
    lastDataSuccessAt = nullableLong("last_data_success_at"),
    lastFullSuccessAt = nullableLong("last_full_success_at"),
    lastFailure = nullableString("last_failure"),
    nextCheckAt = nullableLong("next_check_at"),
    migrationState = getString(getColumnIndexOrThrow("migration_state")),
    claimToken = nullableString("claim_token"),
    allowUrgentNightBreakthrough = getInt(getColumnIndexOrThrow("allow_urgent_night_breakthrough")) == 1,
    deadlineChannelId = getString(getColumnIndexOrThrow("deadline_channel_id")),
)

internal fun Cursor.toNotificationAttempt(): NotificationAttempt {
    val phase = NotificationAttemptPhase.from(
        getString(getColumnIndexOrThrow("phase")),
    ) ?: throw IllegalStateException("未知提醒尝试阶段")
    return NotificationAttempt(
        accountHash = getString(getColumnIndexOrThrow("account_hash")),
        sessionEpoch = getLong(getColumnIndexOrThrow("session_epoch")),
        claimToken = getString(getColumnIndexOrThrow("claim_token")),
        ownerWorkId = nullableString("owner_work_id"),
        claimedVersion = getLong(getColumnIndexOrThrow("claimed_version")),
        claimedAt = getLong(getColumnIndexOrThrow("claimed_at")),
        priorAttemptedVersion =
            getLong(getColumnIndexOrThrow("prior_attempted_version")),
        priorLastSignalCheckAt = nullableLong("prior_last_signal_check_at"),
        priorConsumedVersion =
            getLong(getColumnIndexOrThrow("prior_consumed_version")),
        phase = phase,
    )
}

internal fun NotificationAttempt.toClaim(pendingVersion: Long) =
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

internal fun Cursor.toSnapshot() = StoredReminderSnapshot(
    accountHash = getString(getColumnIndexOrThrow("account_hash")),
    assignmentId = getString(getColumnIndexOrThrow("assignment_id")),
    sessionEpoch = getLong(getColumnIndexOrThrow("session_epoch")),
    courseName = getString(getColumnIndexOrThrow("course_name")),
    title = getString(getColumnIndexOrThrow("title")),
    deadlineAt = nullableLong("deadline_at"),
    deadlineTrusted = getInt(getColumnIndexOrThrow("deadline_trusted")) == 1,
    deadlineReadFailed = getInt(getColumnIndexOrThrow("deadline_read_failed")) == 1,
    status = getString(getColumnIndexOrThrow("status")),
    completed = getInt(getColumnIndexOrThrow("completed")) == 1,
    hidden = getInt(getColumnIndexOrThrow("hidden")) == 1,
    followed = getInt(getColumnIndexOrThrow("followed")) == 1,
    formal = getInt(getColumnIndexOrThrow("formal")) == 1,
    inAssignmentScope = getInt(getColumnIndexOrThrow("in_assignment_scope")) == 1,
    eventKind = getString(getColumnIndexOrThrow("event_kind")),
    deadlineSource = getString(getColumnIndexOrThrow("deadline_source")),
)

internal fun Cursor.toEvent() = StoredReminderEvent(
    eventId = getString(getColumnIndexOrThrow("event_id")),
    accountHash = getString(getColumnIndexOrThrow("account_hash")),
    sessionEpoch = getLong(getColumnIndexOrThrow("session_epoch")),
    type = getString(getColumnIndexOrThrow("type")),
    assignmentId = getString(getColumnIndexOrThrow("assignment_id")),
    courseName = getString(getColumnIndexOrThrow("course_name")),
    title = getString(getColumnIndexOrThrow("title")),
    notifyAt = getLong(getColumnIndexOrThrow("notify_at")),
    deadlineAt = nullableLong("deadline_at"),
    offsets = parseReminderIntList(getString(getColumnIndexOrThrow("offsets"))),
    slotKind = getString(getColumnIndexOrThrow("slot_kind")),
    batchId = nullableString("batch_id"),
    status = getString(getColumnIndexOrThrow("status")),
    notificationId = getInt(getColumnIndexOrThrow("notification_id")),
    eventKind = getString(getColumnIndexOrThrow("event_kind")),
    updatedAt = getLong(getColumnIndexOrThrow("updated_at")),
    deadlineSource = getString(getColumnIndexOrThrow("deadline_source")),
)

internal fun Cursor.toReminderHistory() = ReminderHistoryRow(
    id = getLong(getColumnIndexOrThrow("id")),
    accountHash = getString(getColumnIndexOrThrow("account_hash")),
    sessionEpoch = getLong(getColumnIndexOrThrow("session_epoch")),
    historyGeneration = getLong(getColumnIndexOrThrow("history_generation")),
    observationId = getString(getColumnIndexOrThrow("observation_id")),
    operationSequence = getLong(getColumnIndexOrThrow("operation_sequence")),
    subjectKind = getString(getColumnIndexOrThrow("subject_kind")),
    subjectId = nullableString("subject_id"),
    logicalKey = getString(getColumnIndexOrThrow("logical_key")),
    category = getString(getColumnIndexOrThrow("category")),
    stage = getString(getColumnIndexOrThrow("stage")),
    reasonCode = nullableString("reason_code"),
    observedAt = getLong(getColumnIndexOrThrow("observed_at")),
    scheduledAt = nullableLong("scheduled_at"),
    notificationId = nullableLong("notification_id")?.toInt(),
    batchKey = nullableString("batch_key"),
)

internal fun Cursor.toScheduleEvidence() = ReminderScheduleEvidenceRow(
    accountHash = getString(getColumnIndexOrThrow("account_hash")),
    historyGeneration = getLong(getColumnIndexOrThrow("history_generation")),
    logicalKey = getString(getColumnIndexOrThrow("logical_key")),
    sessionEpoch = getLong(getColumnIndexOrThrow("session_epoch")),
    operationSequence = getLong(getColumnIndexOrThrow("operation_sequence")),
    subjectKind = getString(getColumnIndexOrThrow("subject_kind")),
    subjectId = nullableString("subject_id"),
    category = getString(getColumnIndexOrThrow("category")),
    scheduledAt = nullableLong("scheduled_at"),
    notificationId = nullableLong("notification_id")?.toInt(),
    expectedPayload = nullableString("expected_payload"),
    state = getString(getColumnIndexOrThrow("state")),
    confirmedAt = getLong(getColumnIndexOrThrow("confirmed_at")),
)

internal fun Cursor.nullableLong(column: String): Long? {
    val index = getColumnIndexOrThrow(column)
    return if (isNull(index)) null else getLong(index)
}

internal fun Cursor.nullableString(column: String): String? {
    val index = getColumnIndexOrThrow(column)
    return if (isNull(index)) null else getString(index)
}

internal fun parseReminderInstant(value: Any?): Long? {
    val text = value as? String ?: return null
    if (text.isBlank()) return null
    return try {
        Instant.parse(text).toEpochMilli()
    } catch (error: DateTimeParseException) {
        Log.w(ReminderDatabase.TAG, "parseInstant ${error.javaClass.simpleName}")
        null
    } catch (error: ArithmeticException) {
        // A valid Instant can still be outside the range of epoch milliseconds.
        Log.w(ReminderDatabase.TAG, "parseInstant ${error.javaClass.simpleName}")
        null
    }
}

internal fun parseReminderStringSet(raw: String?): Set<String> = try {
    val array = JSONArray(raw ?: "[]")
    buildSet {
        for (index in 0 until array.length()) {
            array.optString(index).takeIf { it.isNotBlank() }?.let(::add)
        }
    }
} catch (error: JSONException) {
    Log.w(ReminderDatabase.TAG, "stringSet ${error.javaClass.simpleName}")
    emptySet()
}

internal fun parseReminderIntList(raw: String?): List<Int> = try {
    val array = JSONArray(raw ?: "[]")
    buildList {
        for (index in 0 until array.length()) add(array.optInt(index))
    }
} catch (error: JSONException) {
    Log.w(ReminderDatabase.TAG, "intList ${error.javaClass.simpleName}")
    emptyList()
}

internal fun reminderEventFromJson(
    accountHash: String,
    sessionEpoch: Long,
    json: JSONObject,
): StoredReminderEvent {
    val eventId = json.getString("eventId")
    val offsets = json.optJSONArray("offsets")?.let { array ->
        buildList {
            for (index in 0 until array.length()) add(array.optInt(index))
        }
    }.orEmpty()
    val slotKind = json.optString("slotKind").takeIf { it.isNotBlank() } ?: "offset"
    return StoredReminderEvent(
        eventId = eventId,
        accountHash = accountHash,
        sessionEpoch = sessionEpoch,
        type = json.getString("type"),
        eventKind = json.optString("eventKind", "deadline"),
        deadlineSource = json.optString("deadlineSource", "unknown")
            .ifBlank { "unknown" },
        assignmentId = json.getString("assignmentId"),
        courseName = json.optString("courseName"),
        title = json.optString("title"),
        notifyAt = parseReminderInstant(json.optString("notifyAt")) ?: 0L,
        deadlineAt = parseReminderInstant(json.opt("deadlineAt")),
        offsets = offsets,
        slotKind = slotKind,
        batchId = json.optString("batchId").takeIf { it.isNotBlank() },
        status = ReminderDatabase.STATUS_PENDING,
        notificationId = ReminderDatabase.stableNotificationId(eventId),
    )
}

internal fun reminderSnapshotFromJson(
    accountHash: String,
    sessionEpoch: Long,
    json: JSONObject,
) = StoredReminderSnapshot(
    accountHash = accountHash,
    assignmentId = json.getString("assignmentId"),
    sessionEpoch = sessionEpoch,
    courseName = json.optString("courseName"),
    title = json.optString("title"),
    deadlineAt = parseReminderInstant(json.opt("deadlineAt")),
    deadlineTrusted = json.optBoolean("deadlineTrusted"),
    deadlineReadFailed = json.optBoolean("deadlineReadFailed"),
    status = json.optString("status", "unknown"),
    completed = json.optBoolean("completed"),
    hidden = json.optBoolean("hidden"),
    followed = json.optBoolean("followed", true),
    formal = json.optBoolean("formal"),
    eventKind = json.optString("eventKind", "deadline"),
    deadlineSource = json.optString("deadlineSource", "unknown")
        .ifBlank { "unknown" },
    inAssignmentScope = json.optBoolean("inAssignmentScope", json.optBoolean("formal")),
)

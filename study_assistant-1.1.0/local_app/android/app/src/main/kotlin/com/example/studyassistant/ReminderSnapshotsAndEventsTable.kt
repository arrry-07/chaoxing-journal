package com.example.studyassistant

import android.content.ContentValues
import org.json.JSONArray

/**
 * Operations on the `snapshots` and `events` tables. Every method MUST execute
 * strictly under the owning [ReminderDatabase] singleton monitor lock.
 */
internal class ReminderSnapshotsAndEventsTable(
    private val db: ReminderDatabase,
) {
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
    ): ReminderDatabase.PlanApplication = db.transaction {
        db.accountsTable.validateSession(accountHash, sessionEpoch)
        val currentAccount = db.accountsTable.readAccount(accountHash)!!
        if (currentAccount.mutationVersion != expectedMutationVersion) {
            throw IllegalStateException("本机提醒状态已变化，请重新生成计划")
        }
        val now = System.currentTimeMillis()
        db.writableDatabase.delete(
            "snapshots",
            "account_hash = ?",
            arrayOf(accountHash),
        )
        snapshots.forEach { snapshot ->
            db.writableDatabase.insertOrThrow(
                "snapshots",
                null,
                ContentValues().apply {
                    put("account_hash", accountHash)
                    put("assignment_id", snapshot.assignmentId)
                    put("session_epoch", sessionEpoch)
                    put("course_name", snapshot.courseName)
                    put("title", snapshot.title)
                    put("event_kind", snapshot.eventKind)
                    put("deadline_source", snapshot.deadlineSource)
                    snapshot.deadlineAt?.let { put("deadline_at", it) }
                        ?: putNull("deadline_at")
                    put("deadline_trusted", if (snapshot.deadlineTrusted) 1 else 0)
                    put("deadline_read_failed", if (snapshot.deadlineReadFailed) 1 else 0)
                    put("completed", if (snapshot.completed) 1 else 0)
                    put("hidden", if (snapshot.hidden) 1 else 0)
                    put("followed", if (snapshot.followed) 1 else 0)
                    put("formal", if (snapshot.formal) 1 else 0)
                    put("in_assignment_scope", if (snapshot.inAssignmentScope) 1 else 0)
                    put("status", snapshot.status)
                },
            )
        }

        val snapshotsById = snapshots.associateBy { it.assignmentId }
        val validEvents = events.filter {
            it.accountHash == accountHash && it.sessionEpoch == sessionEpoch &&
                snapshotsById[it.assignmentId]?.matchesEvent(it, now) == true
        }
        val desiredDeadline = validEvents.filter { it.type == ReminderDatabase.EVENT_DEADLINE }
        val desiredIds = desiredDeadline.map { it.eventId }.toSet()
        val invalidatedEvents = mutableListOf<StoredReminderEvent>()
        val existing = eventsForAccount(accountHash)
        val existingById = existing.associateBy { it.eventId }
        val existingIds = existingById.keys.toMutableSet()
        existing.filter {
            (it.status == ReminderDatabase.STATUS_PENDING || it.status == ReminderDatabase.STATUS_SUBMITTED) &&
                (snapshotsById[it.assignmentId]?.matchesEvent(it, now) != true ||
                    (it.type == ReminderDatabase.EVENT_DEADLINE &&
                        it.status == ReminderDatabase.STATUS_PENDING &&
                        it.eventId !in desiredIds))
        }.forEach {
            invalidatedEvents.add(it)
            db.writableDatabase.update(
                "events",
                ContentValues().apply {
                    put("status", ReminderDatabase.STATUS_CANCELLED)
                    put("updated_at", now)
                },
                "event_id = ?",
                arrayOf(it.eventId),
            )
        }
        val scheduledDeadlineEvents = mutableListOf<StoredReminderEvent>()
        desiredDeadline.forEach { event ->
            val current = existingById[event.eventId]
            when {
                current == null -> {
                    insertEvent(event, now)
                    existingIds.add(event.eventId)
                    scheduledDeadlineEvents.add(event)
                }
                current.status == ReminderDatabase.STATUS_PENDING -> {
                    val scheduleChanged =
                        current.notifyAt != event.notifyAt ||
                            current.deadlineAt != event.deadlineAt ||
                            current.deadlineSource != event.deadlineSource ||
                            current.sessionEpoch != sessionEpoch
                    updateEvent(event, sessionEpoch, now)
                    if (scheduleChanged) {
                        scheduledDeadlineEvents.add(event)
                    }
                }
                current.status == ReminderDatabase.STATUS_CANCELLED -> {
                    // Hiding an assignment cancels its deadline events. When it
                    // becomes eligible again the planner emits the same stable
                    // event id; reactivate it instead of silently dropping the
                    // reminder forever.
                    updateEvent(event, sessionEpoch, now, status = ReminderDatabase.STATUS_PENDING)
                    scheduledDeadlineEvents.add(event)
                }
            }
        }

        val newEvents = mutableListOf<StoredReminderEvent>()
        validEvents.filter { it.type == ReminderDatabase.EVENT_NEW }.forEach { event ->
            if (existingIds.add(event.eventId)) {
                insertEvent(event, now)
                newEvents.add(event)
            }
        }

        val nextSources = baselinedSources ?: if (baselineCompleted) {
            currentAccount.baselinedSources + "courseWork"
        } else {
            currentAccount.baselinedSources - "courseWork"
        }
        db.writableDatabase.update(
            "accounts",
            ContentValues().apply {
                put("baseline_completed", if ("courseWork" in nextSources) 1 else 0)
                put("baselined_sources", JSONArray(nextSources.toList()).toString())
                put("known_ids", JSONArray(knownIds.toList()).toString())
                put("pending_update", 0)
                if (syncCompleted) {
                    put("last_attempt_at", completedAt)
                    put("last_data_success_at", completedAt)
                    if (failure == null) put("last_full_success_at", completedAt)
                    put("last_failure", failure)
                }
                put("migration_state", "native_active")
                put("updated_at", now)
            },
            "account_hash = ?",
            arrayOf(accountHash),
        )

        db.pruneStaleDataLocked(now)
        val pendingEvents = eventsForAccount(accountHash)
            .filter { it.status == ReminderDatabase.STATUS_PENDING }
        ReminderDatabase.PlanApplication(
            desiredDeadlineEvents = desiredDeadline,
            invalidatedEvents = invalidatedEvents,
            newEvents = newEvents,
            pendingNewCount = pendingEvents.count { it.type == ReminderDatabase.EVENT_NEW },
            pendingDeadlineCount = pendingEvents.count { it.type == ReminderDatabase.EVENT_DEADLINE },
            scheduledDeadlineEvents = scheduledDeadlineEvents,
        )
    }

    fun notificationIds(): Set<Int> {
        db.assertMonitorHeld()
        db.readableDatabase.query(
            "events",
            arrayOf("notification_id"),
            null,
            null,
            null,
            null,
            null,
        ).use { cursor ->
            val ids = mutableSetOf<Int>()
            while (cursor.moveToNext()) {
                if (!cursor.isNull(0)) ids.add(cursor.getInt(0))
            }
            return ids
        }
    }

    fun eventsForAccount(accountHash: String): List<StoredReminderEvent> {
        db.assertMonitorHeld()
        db.readableDatabase.query(
            "events",
            null,
            "account_hash = ?",
            arrayOf(accountHash),
            null,
            null,
            "notify_at ASC",
        ).use { cursor ->
            val rows = mutableListOf<StoredReminderEvent>()
            while (cursor.moveToNext()) rows.add(cursor.toEvent())
            return rows
        }
    }

    fun eventsForNotification(notificationId: Int): List<StoredReminderEvent> {
        db.assertMonitorHeld()
        db.readableDatabase.query(
            "events",
            null,
            "notification_id = ?",
            arrayOf(notificationId.toString()),
            null,
            null,
            "notify_at ASC",
        ).use { cursor ->
            val rows = mutableListOf<StoredReminderEvent>()
            while (cursor.moveToNext()) rows.add(cursor.toEvent())
            return rows
        }
    }

    fun submittedNotificationMembers(notificationId: Int, now: Long): List<StoredReminderEvent> {
        db.assertMonitorHeld()
        return eventsForNotification(notificationId).mapNotNull { event ->
            if (event.status != ReminderDatabase.STATUS_SUBMITTED) return@mapNotNull null
            val account = db.accountsTable.readAccount(event.accountHash) ?: return@mapNotNull null
            if (!account.active || account.sessionEpoch != event.sessionEpoch ||
                (event.type == ReminderDatabase.EVENT_NEW && !account.newAssignmentEnabled)
            ) return@mapNotNull null
            val snapshot = snapshot(event.accountHash, event.assignmentId) ?: return@mapNotNull null
            if (!snapshot.matchesEvent(event, now)) return@mapNotNull null
            event.copy(courseName = snapshot.courseName, title = snapshot.title)
        }
    }

    fun event(eventId: String): StoredReminderEvent? {
        db.assertMonitorHeld()
        db.readableDatabase.query(
            "events",
            null,
            "event_id = ?",
            arrayOf(eventId),
            null,
            null,
            null,
        ).use { cursor ->
            return if (cursor.moveToFirst()) cursor.toEvent() else null
        }
    }

    fun pendingNewEvents(accountHash: String): List<StoredReminderEvent> =
        eventsForAccount(accountHash)
            .filter {
                it.type == ReminderDatabase.EVENT_NEW && it.status == ReminderDatabase.STATUS_PENDING
            }

    fun pendingDeadlineEvents(accountHash: String): List<StoredReminderEvent> =
        eventsForAccount(accountHash)
            .filter {
                it.type == ReminderDatabase.EVENT_DEADLINE && it.status == ReminderDatabase.STATUS_PENDING
            }

    fun markEventSubmitted(
        eventId: String,
        notificationId: Int,
        accountHash: String,
        assignmentId: String,
        type: String,
    ) {
        db.transaction {
            db.writableDatabase.update(
                "events",
                ContentValues().apply {
                    put("status", ReminderDatabase.STATUS_SUBMITTED)
                    put("notification_id", notificationId)
                    put("updated_at", System.currentTimeMillis())
                },
                "event_id = ? AND status = ?",
                arrayOf(eventId, ReminderDatabase.STATUS_PENDING),
            )
            if (type == ReminderDatabase.EVENT_NEW) {
                val account = db.accountsTable.readAccount(accountHash)
                val sent = account?.sentNewAssignmentIds.orEmpty().toMutableSet()
                sent.add(assignmentId)
                db.writableDatabase.update(
                    "accounts",
                    ContentValues().apply {
                        put("sent_new_ids", JSONArray(sent.toList()).toString())
                        put("updated_at", System.currentTimeMillis())
                    },
                    "account_hash = ?",
                    arrayOf(accountHash),
                )
            }
        }
    }

    fun updateEventNotifyAt(eventId: String, notifyAt: Long, slotKind: String? = null) {
        db.assertMonitorHeld()
        db.writableDatabase.update(
            "events",
            ContentValues().apply {
                put("notify_at", notifyAt)
                if (slotKind != null) {
                    put("slot_kind", slotKind)
                }
                put("updated_at", System.currentTimeMillis())
            },
            "event_id = ? AND status = ?",
            arrayOf(eventId, ReminderDatabase.STATUS_PENDING),
        )
    }

    fun cancelEvent(eventId: String): ReminderAccountState? {
        db.assertMonitorHeld()
        val event = event(eventId) ?: return null
        db.writableDatabase.update(
            "events",
            ContentValues().apply {
                put("status", ReminderDatabase.STATUS_CANCELLED)
                put("updated_at", System.currentTimeMillis())
            },
            "event_id = ?",
            arrayOf(eventId),
        )
        return db.accountsTable.readAccount(event.accountHash)
    }

    fun cancelAssignmentReminders(accountHash: String): List<StoredReminderEvent> =
        db.transaction {
            val cancelled = eventsForAccount(accountHash).filter {
                it.status == ReminderDatabase.STATUS_PENDING ||
                    it.status == ReminderDatabase.STATUS_SUBMITTED
            }
            val now = System.currentTimeMillis()
            db.writableDatabase.update(
                "events",
                ContentValues().apply {
                    put("status", ReminderDatabase.STATUS_CANCELLED)
                    put("updated_at", now)
                },
                "account_hash = ? AND status IN (?, ?)",
                arrayOf(
                    accountHash,
                    ReminderDatabase.STATUS_PENDING,
                    ReminderDatabase.STATUS_SUBMITTED,
                ),
            )
            cancelled
        }

    fun cancelDeadlineReminders(accountHash: String): List<StoredReminderEvent> =
        db.transaction {
            val cancelled = eventsForAccount(accountHash).filter {
                it.type == ReminderDatabase.EVENT_DEADLINE &&
                    (it.status == ReminderDatabase.STATUS_PENDING ||
                        it.status == ReminderDatabase.STATUS_SUBMITTED)
            }
            val now = System.currentTimeMillis()
            db.writableDatabase.update(
                "events",
                ContentValues().apply {
                    put("status", ReminderDatabase.STATUS_CANCELLED)
                    put("updated_at", now)
                },
                "account_hash = ? AND type = ? AND status IN (?, ?)",
                arrayOf(
                    accountHash,
                    ReminderDatabase.EVENT_DEADLINE,
                    ReminderDatabase.STATUS_PENDING,
                    ReminderDatabase.STATUS_SUBMITTED,
                ),
            )
            cancelled
        }

    fun snapshot(accountHash: String, assignmentId: String): StoredReminderSnapshot? {
        db.assertMonitorHeld()
        db.readableDatabase.query(
            "snapshots",
            null,
            "account_hash = ? AND assignment_id = ?",
            arrayOf(accountHash, assignmentId),
            null,
            null,
            null,
        ).use { cursor ->
            return if (cursor.moveToFirst()) cursor.toSnapshot() else null
        }
    }

    fun eventsForSubject(
        accountHash: String,
        subjectId: String?,
        sessionEpoch: Long? = null,
    ): List<StoredReminderEvent> {
        db.assertMonitorHeld()
        val selection = buildString {
            append("account_hash = ?")
            if (sessionEpoch != null) append(" AND session_epoch = ?")
            append(
                if (subjectId == null) {
                    " AND assignment_id IS NULL"
                } else {
                    " AND assignment_id = ?"
                },
            )
        }
        val arguments = buildList<String> {
            add(accountHash)
            if (sessionEpoch != null) add(sessionEpoch.toString())
            if (subjectId != null) add(subjectId)
        }.toTypedArray()
        return db.readableDatabase.query(
            "events",
            null,
            selection,
            arguments,
            null,
            null,
            "updated_at DESC",
            "50",
        ).use { cursor ->
            buildList {
                while (cursor.moveToNext()) add(cursor.toEvent())
            }
        }
    }

    internal fun cancelEventsLocked(accountHash: String, now: Long) {
        db.assertMonitorHeld()
        db.writableDatabase.update(
            "events",
            ContentValues().apply {
                put("status", ReminderDatabase.STATUS_CANCELLED)
                put("updated_at", now)
            },
            "account_hash = ? AND status IN (?, ?)",
            arrayOf(
                accountHash,
                ReminderDatabase.STATUS_PENDING,
                ReminderDatabase.STATUS_SUBMITTED,
            ),
        )
    }

    internal fun pruneStaleEventsLocked(now: Long) {
        db.assertMonitorHeld()
        val cutoff = (now - 30 * ReminderDatabase.DAY_MILLIS).toString()
        db.writableDatabase.delete(
            "events",
            "status IN (?, ?, ?) AND updated_at < ? " +
                "AND (type != ? OR deadline_at IS NULL OR deadline_at < ?)",
            arrayOf(
                ReminderDatabase.STATUS_CANCELLED,
                ReminderDatabase.STATUS_SUBMITTED,
                ReminderDatabase.STATUS_INVALID,
                cutoff,
                ReminderDatabase.EVENT_DEADLINE,
                now.toString(),
            ),
        )
    }

    private fun updateEvent(
        event: StoredReminderEvent,
        sessionEpoch: Long,
        now: Long,
        status: String = ReminderDatabase.STATUS_PENDING,
    ) {
        db.writableDatabase.update(
            "events",
            ContentValues().apply {
                // A restored or renamed assignment keeps its stable event id,
                // so the display text must follow the latest snapshot instead
                // of the row that was created before it was hidden/renamed.
                put("course_name", event.courseName)
                put("title", event.title)
                put("session_epoch", sessionEpoch)
                put("notify_at", event.notifyAt)
                put("deadline_at", event.deadlineAt)
                put("event_kind", event.eventKind)
                put("deadline_source", event.deadlineSource)
                put("offsets", JSONArray(event.offsets).toString())
                put("slot_kind", event.slotKind)
                put("status", status)
                put("updated_at", now)
            },
            "event_id = ?",
            arrayOf(event.eventId),
        )
    }

    private fun insertEvent(event: StoredReminderEvent, now: Long) {
        db.writableDatabase.insertOrThrow(
            "events",
            null,
            ContentValues().apply {
                put("event_id", event.eventId)
                put("account_hash", event.accountHash)
                put("session_epoch", event.sessionEpoch)
                put("type", event.type)
                put("assignment_id", event.assignmentId)
                put("course_name", event.courseName)
                put("title", event.title)
                put("notify_at", event.notifyAt)
                put("event_kind", event.eventKind)
                put("deadline_source", event.deadlineSource)
                event.deadlineAt?.let { put("deadline_at", it) } ?: putNull("deadline_at")
                put("offsets", JSONArray(event.offsets).toString())
                put("slot_kind", event.slotKind)
                event.batchId?.let { put("batch_id", it) } ?: putNull("batch_id")
                put("status", ReminderDatabase.STATUS_PENDING)
                put("notification_id", event.notificationId)
                put("created_at", now)
                put("updated_at", now)
            },
        )
    }
}

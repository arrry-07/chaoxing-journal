package com.example.studyassistant

import android.content.ContentValues
import android.database.sqlite.SQLiteDatabase

internal data class ReminderHistoryWriteResult(
    val outcomes: List<ReminderHistoryInsertResult>,
    val prunedThrough: Long,
    val legacyPrunedThrough: Long,
)

/**
 * Operations on reminder history, watermarks and schedule evidence.
 * Every method MUST execute strictly under the owning [ReminderDatabase]
 * singleton monitor lock.
 */
internal class ReminderHistoryAndEvidenceTable(
    private val db: ReminderDatabase,
) {
    fun insertReminderHistoryBatch(
        observationContext: ReminderObservationContext,
        observations: List<ReminderHistoryObservationInput>,
        legacyPrunedThrough: Long,
    ): ReminderHistoryWriteResult = db.transaction {
        val (accountHash, sessionEpoch, historyGeneration, operationSequence) = observationContext
        val storedPrunedThrough = db.readableDatabase.rawQuery(
            "SELECT pruned_through FROM reminder_history_watermarks " +
                "WHERE account_hash = ? AND history_generation = ?",
            arrayOf(accountHash, historyGeneration.toString()),
        ).use { if (it.moveToFirst()) it.getLong(0) else 0L }
        var prunedThrough = maxOf(storedPrunedThrough, legacyPrunedThrough)
        val outcomes = observations.map { observation ->
            ReminderHistoryStore.validateObservation(
                observation.subjectKind, observation.category, observation.stage, observation.logicalKey,
            )
            val now = System.currentTimeMillis()
            insertReminderHistoryLocked(
                accountHash = accountHash,
                sessionEpoch = sessionEpoch,
                historyGeneration = historyGeneration,
                observationId = observation.observationId
                    ?: "$historyGeneration:$operationSequence:${observation.ordinal}",
                operationSequence = operationSequence,
                subjectKind = observation.subjectKind,
                subjectId = observation.subjectId,
                logicalKey = observation.logicalKey,
                category = observation.category,
                stage = observation.stage,
                reasonCode = observation.reasonCode,
                observedAt = observation.observedAt ?: now,
                scheduledAt = observation.scheduledAt,
                notificationId = observation.notificationId,
                batchKey = observation.batchKey,
                retentionCutoff = now - ReminderHistoryStore.RETENTION_DAYS * ReminderDatabase.DAY_MILLIS,
                maxRows = ReminderHistoryStore.MAX_ROWS_PER_ACCOUNT,
                currentPrunedThrough = { prunedThrough },
                persistPrunedThrough = { watermark ->
                    db.writableDatabase.execSQL(
                        "INSERT OR REPLACE INTO reminder_history_watermarks " +
                            "(account_hash, history_generation, pruned_through) VALUES (?, ?, ?)",
                        arrayOf<Any?>(accountHash, historyGeneration, watermark),
                    )
                    prunedThrough = watermark
                },
            )
        }
        ReminderHistoryWriteResult(outcomes, prunedThrough, legacyPrunedThrough)
    }

    fun insertReminderHistoryLocked(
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
    ): ReminderHistoryInsertResult {
        val duplicate = db.readableDatabase.rawQuery(
            "SELECT 1 FROM reminder_history " +
                "WHERE account_hash = ? AND history_generation = ? " +
                "AND observation_id = ? LIMIT 1",
            arrayOf(
                accountHash,
                historyGeneration.toString(),
                observationId,
            ),
        ).use { it.moveToFirst() }
        if (duplicate) return ReminderHistoryInsertResult.DUPLICATE
        if (operationSequence <= currentPrunedThrough()) {
            return ReminderHistoryInsertResult.EXPIRED
        }

        pruneHistoryBeforeLocked(
            accountHash,
            historyGeneration,
            retentionCutoff,
            currentPrunedThrough,
            persistPrunedThrough,
        )
        db.writableDatabase.insertOrThrow(
            "reminder_history",
            null,
            ContentValues().apply {
                put("account_hash", accountHash)
                put("session_epoch", sessionEpoch)
                put("history_generation", historyGeneration)
                put("observation_id", observationId)
                put("operation_sequence", operationSequence)
                put("subject_kind", subjectKind)
                if (subjectId == null) putNull("subject_id") else put("subject_id", subjectId)
                put("logical_key", logicalKey)
                put("category", category)
                put("stage", stage)
                if (reasonCode == null) putNull("reason_code") else put("reason_code", reasonCode)
                put("observed_at", observedAt)
                if (scheduledAt == null) putNull("scheduled_at") else put("scheduled_at", scheduledAt)
                if (notificationId == null) {
                    putNull("notification_id")
                } else {
                    put("notification_id", notificationId)
                }
                if (batchKey == null) putNull("batch_key") else put("batch_key", batchKey)
            },
        )
        trimHistoryCountLocked(
            accountHash,
            historyGeneration,
            maxRows,
            currentPrunedThrough,
            persistPrunedThrough,
        )
        return ReminderHistoryInsertResult.INSERTED
    }

    fun maxReminderHistoryId(
        accountHash: String,
        historyGeneration: Long,
    ): Long {
        db.assertMonitorHeld()
        return db.readableDatabase.rawQuery(
            "SELECT MAX(id) FROM reminder_history " +
                "WHERE account_hash = ? AND history_generation = ?",
            arrayOf(accountHash, historyGeneration.toString()),
        ).use { cursor ->
            if (cursor.moveToFirst() && !cursor.isNull(0)) cursor.getLong(0) else 0L
        }
    }

    fun listReminderHistory(
        accountHash: String,
        historyGeneration: Long,
        snapshotMaxId: Long?,
        beforeId: Long?,
        category: String?,
        subjectRefs: List<Pair<String, String?>>,
        limit: Int = 50,
    ): List<ReminderHistoryRow> {
        db.assertMonitorHeld()
        val selection = StringBuilder(
            "account_hash = ? AND history_generation = ?",
        )
        val arguments = mutableListOf<Any?>(
            accountHash,
            historyGeneration.toString(),
        )
        if (snapshotMaxId != null) {
            selection.append(" AND id <= ?")
            arguments.add(snapshotMaxId.toString())
        }
        if (beforeId != null) {
            selection.append(" AND id < ?")
            arguments.add(beforeId.toString())
        }
        if (category != null) {
            selection.append(" AND category = ?")
            arguments.add(category)
        }
        if (subjectRefs.isNotEmpty()) {
            selection.append(" AND (")
            subjectRefs.forEachIndexed { index, ref ->
                if (index > 0) selection.append(" OR ")
                if (ref.second == null) {
                    selection.append("(subject_kind = ? AND subject_id IS NULL)")
                    arguments.add(ref.first)
                } else {
                    selection.append("(subject_kind = ? AND subject_id = ?)")
                    arguments.add(ref.first)
                    arguments.add(ref.second)
                }
            }
            selection.append(")")
        }
        db.readableDatabase.query(
            "reminder_history",
            null,
            selection.toString(),
            arguments.map { it?.toString() }.toTypedArray(),
            null,
            null,
            "id DESC",
            limit.toString(),
        ).use { cursor ->
            return buildList {
                while (cursor.moveToNext()) add(cursor.toReminderHistory())
            }
        }
    }

    fun recordReminderScheduleEvidence(
        row: ReminderScheduleEvidenceRow,
    ): Boolean = db.transaction {
        val existing = db.readableDatabase.rawQuery(
            "SELECT operation_sequence FROM reminder_schedule_evidence " +
                "WHERE account_hash = ? AND history_generation = ? AND logical_key = ?",
            arrayOf(
                row.accountHash,
                row.historyGeneration.toString(),
                row.logicalKey,
            ),
        ).use { cursor ->
            if (cursor.moveToFirst()) cursor.getLong(0) else null
        }
        if (existing != null && existing > row.operationSequence) {
            return@transaction false
        }
        db.writableDatabase.insertWithOnConflict(
            "reminder_schedule_evidence",
            null,
            ContentValues().apply {
                put("account_hash", row.accountHash)
                put("history_generation", row.historyGeneration)
                put("logical_key", row.logicalKey)
                put("session_epoch", row.sessionEpoch)
                put("operation_sequence", row.operationSequence)
                put("subject_kind", row.subjectKind)
                if (row.subjectId == null) putNull("subject_id")
                else put("subject_id", row.subjectId)
                put("category", row.category)
                if (row.scheduledAt == null) putNull("scheduled_at")
                else put("scheduled_at", row.scheduledAt)
                if (row.notificationId == null) putNull("notification_id")
                else put("notification_id", row.notificationId)
                if (row.expectedPayload == null) putNull("expected_payload")
                else put("expected_payload", row.expectedPayload)
                put("state", row.state)
                put("confirmed_at", row.confirmedAt)
            },
            SQLiteDatabase.CONFLICT_REPLACE,
        )
        true
    }

    fun removeReminderScheduleEvidence(
        accountHash: String,
        historyGeneration: Long,
        logicalKey: String,
        operationSequence: Long,
    ): Boolean {
        db.assertMonitorHeld()
        val existing = db.readableDatabase.rawQuery(
            "SELECT operation_sequence FROM reminder_schedule_evidence " +
                "WHERE account_hash = ? AND history_generation = ? AND logical_key = ?",
            arrayOf(accountHash, historyGeneration.toString(), logicalKey),
        ).use { cursor ->
            if (cursor.moveToFirst()) cursor.getLong(0) else null
        } ?: return true
        if (existing > operationSequence) return false
        db.writableDatabase.delete(
            "reminder_schedule_evidence",
            "account_hash = ? AND history_generation = ? AND logical_key = ?",
            arrayOf(accountHash, historyGeneration.toString(), logicalKey),
        )
        return true
    }

    fun scheduleEvidenceForSubject(
        accountHash: String,
        historyGeneration: Long,
        subjectKind: String,
        subjectId: String?,
    ): List<ReminderScheduleEvidenceRow> {
        db.assertMonitorHeld()
        val selection = "account_hash = ? AND history_generation = ? " +
            "AND subject_kind = ? AND " +
            if (subjectId == null) "subject_id IS NULL" else "subject_id = ?"
        val arguments = mutableListOf<Any?>(
            accountHash,
            historyGeneration.toString(),
            subjectKind,
        )
        if (subjectId != null) arguments.add(subjectId)
        return db.readableDatabase.query(
            "reminder_schedule_evidence",
            null,
            selection,
            arguments.map { it?.toString() }.toTypedArray(),
            null,
            null,
            "confirmed_at DESC",
        ).use { cursor ->
            buildList {
                while (cursor.moveToNext()) add(cursor.toScheduleEvidence())
            }
        }
    }

    fun deleteAllReminderHistory() {
        db.transaction {
            db.writableDatabase.delete("reminder_history", null, null)
            db.writableDatabase.delete("reminder_schedule_evidence", null, null)
            db.writableDatabase.delete("reminder_history_watermarks", null, null)
        }
    }

    internal fun pruneStaleScheduleEvidenceLocked(now: Long) {
        db.assertMonitorHeld()
        val cutoff = (now - 30 * ReminderDatabase.DAY_MILLIS).toString()
        db.writableDatabase.delete(
            "reminder_schedule_evidence",
            "state != ? AND confirmed_at < ? AND (scheduled_at IS NULL OR scheduled_at < ?)",
            arrayOf("recoveryPending", cutoff, cutoff),
        )
    }

    private fun pruneHistoryBeforeLocked(
        accountHash: String,
        historyGeneration: Long,
        retentionCutoff: Long,
        currentPrunedThrough: () -> Long,
        persistPrunedThrough: (Long) -> Unit,
    ) {
        val removedMax = db.readableDatabase.rawQuery(
            "SELECT MAX(operation_sequence) FROM reminder_history " +
                "WHERE account_hash = ? AND history_generation = ? " +
                "AND observed_at < ?",
            arrayOf(
                accountHash,
                historyGeneration.toString(),
                retentionCutoff.toString(),
            ),
        ).use { cursor ->
            if (cursor.moveToFirst() && !cursor.isNull(0)) cursor.getLong(0) else null
        } ?: return
        if (removedMax > currentPrunedThrough()) persistPrunedThrough(removedMax)
        db.writableDatabase.delete(
            "reminder_history",
            "account_hash = ? AND history_generation = ? AND observed_at < ?",
            arrayOf(
                accountHash,
                historyGeneration.toString(),
                retentionCutoff.toString(),
            ),
        )
    }

    private fun trimHistoryCountLocked(
        accountHash: String,
        historyGeneration: Long,
        maxRows: Int,
        currentPrunedThrough: () -> Long,
        persistPrunedThrough: (Long) -> Unit,
    ) {
        val removedMax = db.readableDatabase.rawQuery(
            "SELECT MAX(operation_sequence) FROM reminder_history " +
                "WHERE account_hash = ? AND history_generation = ? AND id NOT IN (" +
                "SELECT id FROM reminder_history WHERE account_hash = ? " +
                "AND history_generation = ? ORDER BY id DESC LIMIT ?)",
            arrayOf(
                accountHash,
                historyGeneration.toString(),
                accountHash,
                historyGeneration.toString(),
                maxRows.toString(),
            ),
        ).use { cursor ->
            if (cursor.moveToFirst() && !cursor.isNull(0)) cursor.getLong(0) else null
        } ?: return
        if (removedMax > currentPrunedThrough()) persistPrunedThrough(removedMax)
        db.writableDatabase.execSQL(
            "DELETE FROM reminder_history WHERE account_hash = ? " +
                "AND history_generation = ? AND id NOT IN (" +
                "SELECT id FROM reminder_history WHERE account_hash = ? " +
                "AND history_generation = ? ORDER BY id DESC LIMIT ?)",
            arrayOf<Any?>(
                accountHash,
                historyGeneration,
                accountHash,
                historyGeneration,
                maxRows,
            ),
        )
    }
}

package com.example.studyassistant

import android.content.Context
import android.database.sqlite.SQLiteDatabase
import io.flutter.plugins.sharedpreferences.JSON_LIST_PREFIX
import io.flutter.plugins.sharedpreferences.LIST_PREFIX
import io.flutter.plugins.sharedpreferences.ListEncoder
import org.json.JSONArray
import java.time.Instant
import java.time.ZoneId

internal fun createReminderSchema(db: SQLiteDatabase) {
    db.execSQL(
        """
        CREATE TABLE accounts (
            account_hash TEXT PRIMARY KEY,
            session_epoch INTEGER NOT NULL DEFAULT 0,
            active INTEGER NOT NULL DEFAULT 0,
            background_enabled INTEGER NOT NULL DEFAULT 1,
            interval_minutes INTEGER NOT NULL DEFAULT 240,
            listener_enabled INTEGER NOT NULL DEFAULT 0,
            new_assignment_enabled INTEGER NOT NULL DEFAULT 1,
            show_details INTEGER NOT NULL DEFAULT 0,
            baseline_completed INTEGER NOT NULL DEFAULT 0,
            baselined_sources TEXT NOT NULL DEFAULT '[]',
            known_ids TEXT NOT NULL DEFAULT '[]',
            sent_new_ids TEXT NOT NULL DEFAULT '[]',
            pending_update INTEGER NOT NULL DEFAULT 0,
            mutation_version INTEGER NOT NULL DEFAULT 0,
            pending_signal_version INTEGER NOT NULL DEFAULT 0,
            consumed_signal_version INTEGER NOT NULL DEFAULT 0,
            last_signal_at INTEGER,
            attempted_signal_version INTEGER NOT NULL DEFAULT 0,
            last_signal_check_at INTEGER,
            claim_token TEXT,
            last_attempt_at INTEGER,
            last_data_success_at INTEGER,
            last_full_success_at INTEGER,
            last_failure TEXT,
            next_check_at INTEGER,
            migration_state TEXT NOT NULL DEFAULT 'legacy_pending',
            allow_urgent_night_breakthrough INTEGER NOT NULL DEFAULT 0,
            deadline_channel_id TEXT NOT NULL DEFAULT 'assignment_deadlines_v3',
            updated_at INTEGER NOT NULL
        )
        """.trimIndent(),
    )
    db.execSQL(
        """
        CREATE TABLE snapshots (
            account_hash TEXT NOT NULL,
            assignment_id TEXT NOT NULL,
            session_epoch INTEGER NOT NULL,
            course_name TEXT NOT NULL,
            title TEXT NOT NULL,
            deadline_at INTEGER,
            event_kind TEXT NOT NULL DEFAULT 'deadline',
            deadline_source TEXT NOT NULL DEFAULT 'unknown',
            deadline_trusted INTEGER NOT NULL,
            deadline_read_failed INTEGER NOT NULL,
            completed INTEGER NOT NULL,
            hidden INTEGER NOT NULL,
            followed INTEGER NOT NULL,
            formal INTEGER NOT NULL,
            in_assignment_scope INTEGER NOT NULL,
            status TEXT NOT NULL DEFAULT 'unknown',
            PRIMARY KEY (account_hash, assignment_id)
        )
        """.trimIndent(),
    )
    db.execSQL(
        """
        CREATE TABLE events (
            event_id TEXT PRIMARY KEY,
            account_hash TEXT NOT NULL,
            session_epoch INTEGER NOT NULL,
            type TEXT NOT NULL,
            assignment_id TEXT NOT NULL,
            course_name TEXT NOT NULL,
            title TEXT NOT NULL,
            notify_at INTEGER NOT NULL,
            deadline_at INTEGER,
            event_kind TEXT NOT NULL DEFAULT 'deadline',
            deadline_source TEXT NOT NULL DEFAULT 'unknown',
            offsets TEXT NOT NULL DEFAULT '[]',
            slot_kind TEXT NOT NULL DEFAULT 'offset',
            batch_id TEXT,
            status TEXT NOT NULL,
            notification_id INTEGER NOT NULL,
            created_at INTEGER NOT NULL,
            updated_at INTEGER NOT NULL
        )
        """.trimIndent(),
    )
    db.execSQL(
        "CREATE INDEX events_account_status ON events(account_hash, status, notify_at)",
    )
    db.execSQL(
        """
        CREATE TABLE notification_signals (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            account_hash TEXT NOT NULL,
            session_epoch INTEGER NOT NULL,
            signal_key TEXT NOT NULL,
            received_at INTEGER NOT NULL,
            consumed_version INTEGER,
            UNIQUE(account_hash, signal_key, received_at)
        )
        """.trimIndent(),
    )
    createNotificationAttempts(db)
    createReminderHistory(db)
    createReminderScheduleEvidence(db)
    createReminderHistoryWatermarks(db)
    ensureV7Indices(db)
}

internal fun upgradeReminderSchema(
    appContext: Context,
    upgradeZone: ZoneId?,
    db: SQLiteDatabase,
    oldVersion: Int,
    newVersion: Int,
) {
    if (oldVersion < 2 && newVersion >= 2) {
        db.execSQL("ALTER TABLE accounts ADD COLUMN baselined_sources TEXT NOT NULL DEFAULT '[]'")
        db.execSQL("ALTER TABLE snapshots ADD COLUMN in_assignment_scope INTEGER NOT NULL DEFAULT 0")
        db.execSQL("ALTER TABLE snapshots ADD COLUMN status TEXT NOT NULL DEFAULT 'unknown'")
        db.execSQL("UPDATE snapshots SET in_assignment_scope = formal")
        db.execSQL(
            "UPDATE accounts SET baselined_sources = '[\"courseWork\"]' " +
                "WHERE baseline_completed = 1",
        )
        // v1 never persisted personal status. Wait for Dart to rebuild the
        // snapshot before allowing any restored event to be delivered.
        db.execSQL("UPDATE accounts SET pending_update = 1, mutation_version = mutation_version + 1")
    }
    if (oldVersion < 3 && newVersion >= 3) {
        db.execSQL("ALTER TABLE snapshots ADD COLUMN event_kind TEXT NOT NULL DEFAULT 'deadline'")
        db.execSQL("ALTER TABLE events ADD COLUMN event_kind TEXT NOT NULL DEFAULT 'deadline'")
    }
    if (oldVersion < 4 && newVersion >= 4) {
        db.execSQL(
            "ALTER TABLE accounts ADD COLUMN attempted_signal_version " +
                "INTEGER NOT NULL DEFAULT 0",
        )
        db.execSQL("ALTER TABLE accounts ADD COLUMN last_signal_check_at INTEGER")
    }
    if (oldVersion < 5 && newVersion >= 5) {
        db.execSQL("ALTER TABLE accounts ADD COLUMN claim_token TEXT")
    }
    if (oldVersion < 6 && newVersion >= 6) {
        createNotificationAttempts(db)
        createReminderHistory(db)
        createReminderScheduleEvidence(db)
    }
    if (oldVersion < 7 && newVersion >= 7) {
        ensureV7Indices(db)
    }
    if (oldVersion < 8 && newVersion >= 8) {
        db.execSQL(
            "ALTER TABLE accounts ADD COLUMN allow_urgent_night_breakthrough " +
                "INTEGER NOT NULL DEFAULT 0",
        )
        db.execSQL(
            "ALTER TABLE accounts ADD COLUMN deadline_channel_id " +
                "TEXT NOT NULL DEFAULT 'assignment_deadlines'",
        )
        db.execSQL(
            "ALTER TABLE snapshots ADD COLUMN deadline_source " +
                "TEXT NOT NULL DEFAULT 'unknown'",
        )
        db.execSQL(
            "ALTER TABLE events ADD COLUMN deadline_source " +
                "TEXT NOT NULL DEFAULT 'unknown'",
        )
    }
    if (oldVersion < 9 && newVersion >= 9) {
        db.execSQL(
            "UPDATE accounts SET deadline_channel_id = 'assignment_deadlines_v2' " +
                "WHERE deadline_channel_id = 'assignment_deadlines'",
        )
    }
    if (oldVersion < 10 && newVersion >= 10) {
        db.execSQL(
            "UPDATE accounts SET deadline_channel_id = 'assignment_deadlines_v3' " +
                "WHERE deadline_channel_id IN ('assignment_deadlines', 'assignment_deadlines_v2')",
        )
    }
    if (oldVersion < 11 && newVersion >= 11) {
        db.execSQL(
            "ALTER TABLE events ADD COLUMN slot_kind " +
                "TEXT NOT NULL DEFAULT 'offset'",
        )
        data class LegacyDeadlineRow(
            val eventId: String,
            val accountHash: String,
            val assignmentId: String,
            val eventKind: String,
            val notifyAt: Instant,
            val deadlineAt: Instant,
            val offsets: List<Int>,
        )
        val zone = upgradeZone ?: ZoneId.systemDefault()
        val rows = buildList {
            db.rawQuery(
                "SELECT event_id, account_hash, assignment_id, event_kind, notify_at, deadline_at, offsets " +
                    "FROM events WHERE status = ? AND event_kind = ? AND deadline_at IS NOT NULL",
                arrayOf(ReminderDatabase.STATUS_PENDING, "deadline"),
            ).use { cursor ->
                while (cursor.moveToNext()) {
                    add(
                        LegacyDeadlineRow(
                            eventId = cursor.getString(0),
                            accountHash = cursor.getString(1),
                            assignmentId = cursor.getString(2),
                            eventKind = cursor.getString(3),
                            notifyAt = Instant.ofEpochMilli(cursor.getLong(4)),
                            deadlineAt = Instant.ofEpochMilli(cursor.getLong(5)),
                            offsets = parseReminderIntList(cursor.getString(6)),
                        ),
                    )
                }
            }
        }
        val configuredOffsets = readConfiguredReminderOffsets(appContext)
        val groups = rows.groupBy { row ->
            Triple(row.accountHash, row.assignmentId, row.deadlineAt to row.eventKind)
        }
        for ((_, groupRows) in groups) {
            val exactOwners = groupRows.filter { row ->
                val preNightAtUpgrade = DeadlineQuietHoursPolicy.preNightWarningAt(
                    deadlineAt = row.deadlineAt,
                    now = row.deadlineAt.minusSeconds(86_400L),
                    eventKind = row.eventKind,
                    zone = zone,
                )
                preNightAtUpgrade != null && preNightAtUpgrade == row.notifyAt
            }
            val quietCandidateCount = groupRows.count { row ->
                DeadlineQuietHoursPolicy.isQuietPreNightCandidate(
                    eventKind = row.eventKind,
                    notifyAt = row.notifyAt,
                    deadlineAt = row.deadlineAt,
                    offsets = row.offsets,
                    zone = zone,
                )
            }
            for (row in groupRows) {
                val hasExactSibling = exactOwners.any { it.eventId != row.eventId }
                val slotKind = DeadlineQuietHoursPolicy.inferLegacySlotKind(
                    eventKind = row.eventKind,
                    notifyAt = row.notifyAt,
                    deadlineAt = row.deadlineAt,
                    offsets = row.offsets,
                    zone = zone,
                    hasExactPreNightSibling = hasExactSibling,
                    configuredOffsets = configuredOffsets,
                    hasMultipleQuietCandidatesInGroup = quietCandidateCount > 1,
                )
                if (slotKind != "offset") {
                    db.execSQL(
                        "UPDATE events SET slot_kind = ? WHERE event_id = ?",
                        arrayOf(slotKind, row.eventId),
                    )
                }
            }
        }
    }
    if (oldVersion < 12 && newVersion >= 12) {
        createReminderHistoryWatermarks(db)
    }
}

private fun readConfiguredReminderOffsets(appContext: Context): Set<Int> = runCatching {
    val prefs = appContext.getSharedPreferences(
        "FlutterSharedPreferences",
        Context.MODE_PRIVATE,
    )
    val rawValue = prefs.all["flutter.reminder_offsets_minutes"] ?: return@runCatching emptySet()
    val rawItems = when (rawValue) {
        is String -> when {
            rawValue.startsWith(JSON_LIST_PREFIX) -> {
                val array = JSONArray(rawValue.substring(JSON_LIST_PREFIX.length))
                buildList {
                    for (i in 0 until array.length()) add(array.optString(i))
                }
            }
            rawValue.startsWith(LIST_PREFIX) ->
                ListEncoder().decode(rawValue.substring(LIST_PREFIX.length))
            else -> emptyList()
        }
        is Set<*> -> rawValue.filterIsInstance<String>()
        else -> emptyList()
    }
    rawItems.mapNotNull { it.toIntOrNull() }.filter { it > 0 }.toSet()
}.getOrDefault(emptySet())

private fun ensureV7Indices(db: SQLiteDatabase) {
    db.execSQL("CREATE INDEX IF NOT EXISTS events_notification_id ON events(notification_id)")
    db.execSQL(
        "CREATE INDEX IF NOT EXISTS events_account_assignment " +
            "ON events(account_hash, assignment_id, updated_at)",
    )
    db.execSQL(
        "CREATE INDEX IF NOT EXISTS notification_signals_received_at " +
            "ON notification_signals(account_hash, received_at)",
    )
    db.execSQL(
        "CREATE INDEX IF NOT EXISTS reminder_schedule_evidence_subject " +
            "ON reminder_schedule_evidence(" +
            "account_hash, history_generation, subject_kind, subject_id, confirmed_at)",
    )
}

private fun createNotificationAttempts(db: SQLiteDatabase) {
    db.execSQL(
        """
        CREATE TABLE IF NOT EXISTS notification_attempts (
            account_hash TEXT PRIMARY KEY,
            session_epoch INTEGER NOT NULL,
            claim_token TEXT NOT NULL,
            owner_work_id TEXT,
            claimed_version INTEGER NOT NULL,
            claimed_at INTEGER NOT NULL,
            prior_attempted_version INTEGER NOT NULL,
            prior_last_signal_check_at INTEGER,
            prior_consumed_version INTEGER NOT NULL,
            phase TEXT NOT NULL
        )
        """.trimIndent(),
    )
}

private fun createReminderHistory(db: SQLiteDatabase) {
    db.execSQL(
        """
        CREATE TABLE IF NOT EXISTS reminder_history (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            account_hash TEXT NOT NULL,
            session_epoch INTEGER NOT NULL,
            history_generation INTEGER NOT NULL,
            observation_id TEXT NOT NULL,
            operation_sequence INTEGER NOT NULL,
            subject_kind TEXT NOT NULL,
            subject_id TEXT,
            logical_key TEXT NOT NULL,
            category TEXT NOT NULL,
            stage TEXT NOT NULL,
            reason_code TEXT,
            observed_at INTEGER NOT NULL,
            scheduled_at INTEGER,
            notification_id INTEGER,
            batch_key TEXT
        )
        """.trimIndent(),
    )
    db.execSQL(
        "CREATE INDEX IF NOT EXISTS reminder_history_account_id " +
            "ON reminder_history(account_hash, history_generation, id)",
    )
    db.execSQL(
        "CREATE INDEX IF NOT EXISTS reminder_history_account_key " +
            "ON reminder_history(account_hash, history_generation, logical_key, id)",
    )
    db.execSQL(
        "CREATE UNIQUE INDEX IF NOT EXISTS reminder_history_observation " +
            "ON reminder_history(account_hash, history_generation, observation_id)",
    )
}

private fun createReminderHistoryWatermarks(db: SQLiteDatabase) {
    db.execSQL(
        """
        CREATE TABLE IF NOT EXISTS reminder_history_watermarks (
            account_hash TEXT NOT NULL,
            history_generation INTEGER NOT NULL,
            pruned_through INTEGER NOT NULL,
            PRIMARY KEY(account_hash, history_generation)
        )
        """.trimIndent(),
    )
}

private fun createReminderScheduleEvidence(db: SQLiteDatabase) {
    db.execSQL(
        """
        CREATE TABLE IF NOT EXISTS reminder_schedule_evidence (
            account_hash TEXT NOT NULL,
            history_generation INTEGER NOT NULL,
            logical_key TEXT NOT NULL,
            session_epoch INTEGER NOT NULL,
            operation_sequence INTEGER NOT NULL,
            subject_kind TEXT NOT NULL,
            subject_id TEXT,
            category TEXT NOT NULL,
            scheduled_at INTEGER,
            notification_id INTEGER,
            expected_payload TEXT,
            state TEXT NOT NULL,
            confirmed_at INTEGER NOT NULL,
            PRIMARY KEY(account_hash, history_generation, logical_key)
        )
        """.trimIndent(),
    )
}

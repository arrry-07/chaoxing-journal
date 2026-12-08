package com.example.studyassistant

import android.content.ContentValues

/**
 * Operations on the `accounts` table. Every method MUST execute strictly under
 * the owning [ReminderDatabase] singleton monitor lock.
 */
internal class ReminderAccountsTable(
    private val db: ReminderDatabase,
) {
    fun ensureActiveAccount(accountHash: String): ReminderAccountState =
        db.transaction {
            requireAccount(accountHash)
            db.writableDatabase.execSQL("UPDATE accounts SET active = 0")
            db.writableDatabase.execSQL(
                "UPDATE accounts SET active = 1, updated_at = ? WHERE account_hash = ?",
                arrayOf<Any?>(System.currentTimeMillis(), accountHash),
            )
            readAccount(accountHash)!!
        }

    fun switchAccount(previousHash: String?, targetHash: String): ReminderAccountState =
        db.transaction {
            val now = System.currentTimeMillis()
            val switchingAccount = previousHash?.takeIf {
                it.isNotBlank() && it != targetHash
            }
            requireAccount(targetHash)
            purgeReminderStateLocked(keepAccountHash = targetHash.takeIf { switchingAccount == null })
            clearAccountPlaintextLocked(keepAccountHash = targetHash)
            if (switchingAccount != null) {
                db.writableDatabase.execSQL(
                    "UPDATE accounts SET session_epoch = session_epoch + 1, updated_at = ? " +
                        "WHERE account_hash IN (?, ?)",
                    arrayOf<Any?>(now, switchingAccount, targetHash),
                )
            } else {
                db.signalsAndAttemptsTable.deleteNotificationAttemptLocked(targetHash)
            }
            db.writableDatabase.execSQL(
                "UPDATE accounts SET active = 1, updated_at = ? WHERE account_hash = ?",
                arrayOf<Any?>(now, targetHash),
            )
            readAccount(targetHash)!!
        }

    fun rotateSessionEpoch(accountHash: String): Long =
        db.transaction {
            val now = System.currentTimeMillis()
            requireAccount(accountHash)
            db.writableDatabase.execSQL(
                "UPDATE accounts SET session_epoch = session_epoch + 1, claim_token = NULL, " +
                    "updated_at = ? " +
                    "WHERE account_hash = ?",
                arrayOf<Any?>(now, accountHash),
            )
            db.signalsAndAttemptsTable.deleteNotificationAttemptLocked(accountHash)
            db.snapshotsAndEventsTable.cancelEventsLocked(accountHash, now)
            readAccount(accountHash)!!.sessionEpoch
        }

    fun clearActiveAccount(accountHash: String): Long =
        db.transaction {
            val now = System.currentTimeMillis()
            // A retry of an earlier logout may arrive after a different login.
            val keepActiveHash = activeAccount()?.accountHash?.takeIf { it != accountHash }
            requireAccount(accountHash)
            purgeReminderStateLocked(keepAccountHash = keepActiveHash)
            clearAccountPlaintextLocked(keepAccountHash = keepActiveHash)
            db.writableDatabase.execSQL(
                "UPDATE accounts SET session_epoch = session_epoch + 1, " +
                    "last_attempt_at = NULL, last_data_success_at = NULL, " +
                    "last_full_success_at = NULL, " +
                    "next_check_at = NULL, migration_state = 'legacy_pending', " +
                    "mutation_version = mutation_version + 1, updated_at = ? " +
                    "WHERE account_hash = ?",
                arrayOf<Any?>(now, accountHash),
            )
            readAccount(accountHash)!!.sessionEpoch
        }

    fun isSessionCurrent(accountHash: String, sessionEpoch: Long): Boolean {
        db.assertMonitorHeld()
        val account = readAccount(accountHash) ?: return false
        return account.active && account.sessionEpoch == sessionEpoch
    }

    fun readAccount(accountHash: String): ReminderAccountState? {
        db.assertMonitorHeld()
        db.readableDatabase.query(
            "accounts",
            null,
            "account_hash = ?",
            arrayOf(accountHash),
            null,
            null,
            null,
        ).use { cursor ->
            return if (cursor.moveToFirst()) cursor.toAccount() else null
        }
    }

    fun activeAccount(): ReminderAccountState? {
        db.assertMonitorHeld()
        db.readableDatabase.query(
            "accounts",
            null,
            "active = 1",
            null,
            null,
            null,
            "updated_at DESC",
            "1",
        ).use { cursor ->
            return if (cursor.moveToFirst()) cursor.toAccount() else null
        }
    }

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
    ): ReminderAccountState {
        db.assertMonitorHeld()
        validateSession(accountHash, sessionEpoch)
        val currentAccount = readAccount(accountHash)!!
        val mutationVersion = currentAccount.mutationVersion + 1
        db.writableDatabase.update(
            "accounts",
            ContentValues().apply {
                put("background_enabled", if (backgroundEnabled) 1 else 0)
                put("interval_minutes", NativeReminderPolicy.normalizeDaytimeIntervalMinutes(intervalMinutes))
                put("listener_enabled", if (listenerEnabled) 1 else 0)
                put("new_assignment_enabled", if (newAssignmentEnabled) 1 else 0)
                put("show_details", if (showDetails) 1 else 0)
                if (allowUrgentNightBreakthrough != null) {
                    put(
                        "allow_urgent_night_breakthrough",
                        if (allowUrgentNightBreakthrough) 1 else 0,
                    )
                }
                if (!deadlineChannelId.isNullOrBlank()) {
                    put("deadline_channel_id", deadlineChannelId)
                }
                put("mutation_version", mutationVersion)
                put("updated_at", System.currentTimeMillis())
            },
            "account_hash = ?",
            arrayOf(accountHash),
        )
        if (!listenerEnabled) {
            db.signalsAndAttemptsTable.deleteNotificationAttemptLocked(accountHash)
            db.writableDatabase.execSQL(
                "UPDATE accounts SET claim_token = NULL WHERE account_hash = ?",
                arrayOf(accountHash),
            )
        }
        return readAccount(accountHash)!!
    }

    fun loadPlanState(accountHash: String, sessionEpoch: Long): ReminderAccountState {
        db.assertMonitorHeld()
        validateSession(accountHash, sessionEpoch)
        return readAccount(accountHash)!!
    }

    fun markPendingUpdate(accountHash: String, sessionEpoch: Long) {
        db.assertMonitorHeld()
        validateSession(accountHash, sessionEpoch)
        db.writableDatabase.update(
            "accounts",
            ContentValues().apply {
                put("pending_update", 1)
                put("mutation_version", readAccount(accountHash)!!.mutationVersion + 1)
                put("updated_at", System.currentTimeMillis())
            },
            "account_hash = ?",
            arrayOf(accountHash),
        )
    }

    fun recordAttempt(
        accountHash: String,
        sessionEpoch: Long,
        attemptedAt: Long,
        dataSucceeded: Boolean,
        fullSucceeded: Boolean,
        failure: String?,
    ) {
        db.assertMonitorHeld()
        validateSession(accountHash, sessionEpoch)
        db.writableDatabase.update(
            "accounts",
            ContentValues().apply {
                put("last_attempt_at", attemptedAt)
                if (dataSucceeded) put("last_data_success_at", attemptedAt)
                if (fullSucceeded) put("last_full_success_at", attemptedAt)
                put("last_failure", failure)
                put("updated_at", System.currentTimeMillis())
            },
            "account_hash = ?",
            arrayOf(accountHash),
        )
    }

    fun setNextCheckAt(accountHash: String, nextCheckAt: Long?) {
        db.assertMonitorHeld()
        db.writableDatabase.update(
            "accounts",
            ContentValues().apply {
                put("next_check_at", nextCheckAt)
                put("updated_at", System.currentTimeMillis())
            },
            "account_hash = ?",
            arrayOf(accountHash),
        )
    }

    fun lastSignalCheckAt(accountHash: String): Long? {
        db.assertMonitorHeld()
        return readAccount(accountHash)?.lastSignalCheckAt
    }

    fun counts(accountHash: String): Triple<Int, Int, Int> {
        db.assertMonitorHeld()
        val events = db.snapshotsAndEventsTable.eventsForAccount(accountHash)
        val pendingNew = events.count {
            it.type == ReminderDatabase.EVENT_NEW && it.status == ReminderDatabase.STATUS_PENDING
        }
        val pendingDeadline = events.count {
            it.type == ReminderDatabase.EVENT_DEADLINE && it.status == ReminderDatabase.STATUS_PENDING
        }
        val pendingSignals = readAccount(accountHash)?.let {
            (it.pendingSignalVersion - it.consumedSignalVersion).coerceAtLeast(0).toInt()
        } ?: 0
        return Triple(pendingNew, pendingDeadline, pendingSignals)
    }

    internal fun validateSession(accountHash: String, sessionEpoch: Long) {
        db.assertMonitorHeld()
        val account = readAccount(accountHash)
            ?: throw IllegalStateException("账号提醒状态不存在")
        if (!account.active || account.sessionEpoch != sessionEpoch) {
            throw IllegalStateException("账号会话已变化，旧提醒状态已拒绝")
        }
    }

    private fun requireAccount(accountHash: String) {
        val exists = db.readableDatabase.rawQuery(
            "SELECT 1 FROM accounts WHERE account_hash = ? LIMIT 1",
            arrayOf(accountHash),
        ).use { it.moveToFirst() }
        if (exists) return
        db.writableDatabase.insertOrThrow(
            "accounts",
            null,
            ContentValues().apply {
                put("account_hash", accountHash)
                put("session_epoch", 1)
                put("active", 0)
                put("updated_at", System.currentTimeMillis())
            },
        )
    }

    private fun purgeReminderStateLocked(keepAccountHash: String?) {
        val selection = keepAccountHash?.let { "account_hash != ?" }
        val args = keepAccountHash?.let { arrayOf(it) }
        db.writableDatabase.delete("snapshots", selection, args)
        db.writableDatabase.delete("events", selection, args)
        db.writableDatabase.delete("notification_signals", selection, args)
        db.writableDatabase.delete("notification_attempts", selection, args)
        // Reset the watermarks together with their signals and claims.
        db.writableDatabase.update(
            "accounts",
            ContentValues().apply {
                put("pending_signal_version", 0)
                put("consumed_signal_version", 0)
                put("attempted_signal_version", 0)
                putNull("last_signal_at")
                putNull("last_signal_check_at")
                putNull("claim_token")
            },
            selection,
            args,
        )
    }

    private fun clearAccountPlaintextLocked(keepAccountHash: String?) {
        db.writableDatabase.update(
            "accounts",
            ContentValues().apply {
                put("active", 0)
                put("baseline_completed", 0)
                put("baselined_sources", "[]")
                put("known_ids", "[]")
                put("sent_new_ids", "[]")
                putNull("last_failure")
                put("pending_update", 0)
                put("allow_urgent_night_breakthrough", 0)
                put("deadline_channel_id", AssignmentNotificationPublisher.CHANNEL_DEADLINES_V3)
            },
            keepAccountHash?.let { "account_hash != ?" },
            keepAccountHash?.let { arrayOf(it) },
        )
    }
}

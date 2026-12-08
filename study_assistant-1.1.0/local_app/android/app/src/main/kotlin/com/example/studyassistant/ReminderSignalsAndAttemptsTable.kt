package com.example.studyassistant

import android.content.ContentValues
import android.database.sqlite.SQLiteDatabase
import java.time.Instant
import java.time.ZoneId
import java.util.UUID

/**
 * Operations on the `notification_signals` and `notification_attempts` tables.
 * Every method MUST execute strictly under the owning [ReminderDatabase]
 * singleton monitor lock.
 */
internal class ReminderSignalsAndAttemptsTable(
    private val db: ReminderDatabase,
) {
    fun recordSignal(
        accountHash: String,
        sessionEpoch: Long,
        signalKey: String,
        receivedAt: Long,
    ): Long {
        db.assertMonitorHeld()
        db.accountsTable.validateSession(accountHash, sessionEpoch)
        val account = db.accountsTable.readAccount(accountHash)!!
        if (!account.listenerEnabled) return account.pendingSignalVersion
        val duplicateWindow = receivedAt - 60_000L
        db.readableDatabase.query(
            "notification_signals",
            arrayOf("id"),
            "account_hash = ? AND signal_key = ? AND received_at >= ?",
            arrayOf(accountHash, signalKey, duplicateWindow.toString()),
            null,
            null,
            null,
            "1",
        ).use { cursor ->
            if (cursor.moveToFirst()) return account.pendingSignalVersion
        }
        val version = account.pendingSignalVersion + 1
        db.transaction {
            pruneStaleSignalsLocked(receivedAt)
            db.writableDatabase.insertOrThrow(
                "notification_signals",
                null,
                ContentValues().apply {
                    put("account_hash", accountHash)
                    put("session_epoch", sessionEpoch)
                    put("signal_key", signalKey)
                    put("received_at", receivedAt)
                },
            )
            db.writableDatabase.update(
                "accounts",
                ContentValues().apply {
                    put("pending_signal_version", version)
                    put("last_signal_at", receivedAt)
                    put("updated_at", System.currentTimeMillis())
                },
                "account_hash = ?",
                arrayOf(accountHash),
            )
        }
        return version
    }

    fun consumeSignal(accountHash: String, version: Long, sessionEpoch: Long?) {
        db.transaction {
            val account = db.accountsTable.readAccount(accountHash) ?: return@transaction
            if (sessionEpoch != null && account.sessionEpoch != sessionEpoch) {
                return@transaction
            }
            val consumed = maxOf(account.consumedSignalVersion, version)
            db.writableDatabase.update(
                "accounts",
                ContentValues().apply {
                    put("consumed_signal_version", consumed)
                    put("updated_at", System.currentTimeMillis())
                },
                "account_hash = ?",
                arrayOf(accountHash),
            )
            val attempt = readNotificationAttemptLocked(accountHash)
            if (attempt != null && consumed >= attempt.claimedVersion) {
                deleteNotificationAttemptLocked(accountHash)
                if (account.claimToken == attempt.claimToken) {
                    db.writableDatabase.execSQL(
                        "UPDATE accounts SET claim_token = NULL WHERE account_hash = ?",
                        arrayOf(accountHash),
                    )
                }
            } else if (attempt == null &&
                account.claimToken != null &&
                consumed >= account.attemptedSignalVersion
            ) {
                db.writableDatabase.execSQL(
                    "UPDATE accounts SET claim_token = NULL WHERE account_hash = ?",
                    arrayOf(accountHash),
                )
            }
        }
    }

    fun claimNotificationSignal(
        accountHash: String,
        sessionEpoch: Long,
        attemptedAt: Long = System.currentTimeMillis(),
    ): Long? = claimNotificationAttempt(
        accountHash,
        sessionEpoch,
        attemptedAt,
    )?.version

    fun claimNotificationAttempt(
        accountHash: String,
        sessionEpoch: Long,
        attemptedAt: Long = System.currentTimeMillis(),
        ownerWorkId: String? = null,
    ): NotificationSignalClaim? = db.transaction {
        val account = db.accountsTable.readAccount(accountHash) ?: return@transaction null
        if (!account.active ||
            !account.listenerEnabled ||
            account.sessionEpoch != sessionEpoch
        ) {
            return@transaction null
        }
        val existing = readNotificationAttemptLocked(accountHash)
        if (existing != null &&
            ownerWorkId != null &&
            existing.ownerWorkId == ownerWorkId &&
            existing.sessionEpoch == sessionEpoch &&
            (existing.phase == NotificationAttemptPhase.CLAIMED ||
                existing.phase == NotificationAttemptPhase.WINDOW_DEFERRED) &&
            account.attemptedSignalVersion == existing.claimedVersion &&
            account.claimToken == existing.claimToken &&
            account.consumedSignalVersion < existing.claimedVersion
        ) {
            return@transaction existing.toClaim(account.pendingSignalVersion)
        }
        val claimed = NotificationCheckSchedulerPolicy.claimableVersion(
            account.pendingSignalVersion,
            account.consumedSignalVersion,
            account.attemptedSignalVersion,
        ) ?: return@transaction null
        val token = UUID.randomUUID().toString()
        val updated = db.writableDatabase.update(
            "accounts",
            ContentValues().apply {
                put("attempted_signal_version", claimed)
                put("last_signal_check_at", attemptedAt)
                put("claim_token", token)
                put("updated_at", System.currentTimeMillis())
            },
            "account_hash = ? AND session_epoch = ? AND attempted_signal_version = ? " +
                "AND pending_signal_version = ? AND consumed_signal_version = ?",
            arrayOf(
                accountHash,
                sessionEpoch.toString(),
                account.attemptedSignalVersion.toString(),
                account.pendingSignalVersion.toString(),
                account.consumedSignalVersion.toString(),
            ),
        )
        if (updated != 1) return@transaction null
        db.writableDatabase.insertWithOnConflict(
            "notification_attempts",
            null,
            ContentValues().apply {
                put("account_hash", accountHash)
                put("session_epoch", sessionEpoch)
                put("claim_token", token)
                if (ownerWorkId == null) putNull("owner_work_id")
                else put("owner_work_id", ownerWorkId)
                put("claimed_version", claimed)
                put("claimed_at", attemptedAt)
                put("prior_attempted_version", account.attemptedSignalVersion)
                if (account.lastSignalCheckAt == null) {
                    putNull("prior_last_signal_check_at")
                } else {
                    put("prior_last_signal_check_at", account.lastSignalCheckAt)
                }
                put("prior_consumed_version", account.consumedSignalVersion)
                put("phase", NotificationAttemptPhase.CLAIMED.value)
            },
            SQLiteDatabase.CONFLICT_REPLACE,
        )
        NotificationSignalClaim(
            accountHash = accountHash,
            sessionEpoch = sessionEpoch,
            version = claimed,
            token = token,
            claimedAt = attemptedAt,
            priorAttemptedVersion = account.attemptedSignalVersion,
            priorLastSignalCheckAt = account.lastSignalCheckAt,
            priorPendingVersion = account.pendingSignalVersion,
            priorConsumedVersion = account.consumedSignalVersion,
            ownerWorkId = ownerWorkId,
        )
    }

    fun rollbackUnstartedNotificationAttempt(claim: NotificationSignalClaim): Boolean =
        releaseNotificationAttempt(claim)

    fun releaseNotificationAttempt(claim: NotificationSignalClaim): Boolean =
        db.transaction {
            val attempt = readNotificationAttemptLocked(claim.accountHash)
                ?: return@transaction false
            if (attempt.sessionEpoch != claim.sessionEpoch ||
                attempt.claimToken != claim.token ||
                attempt.claimedVersion != claim.version ||
                attempt.claimedAt != claim.claimedAt ||
                (attempt.phase != NotificationAttemptPhase.CLAIMED &&
                    attempt.phase != NotificationAttemptPhase.WINDOW_DEFERRED) ||
                (claim.ownerWorkId != null &&
                    attempt.ownerWorkId != claim.ownerWorkId)
            ) {
                return@transaction false
            }
            val account = db.accountsTable.readAccount(claim.accountHash)
                ?: return@transaction false
            if (!account.active ||
                !account.listenerEnabled ||
                account.sessionEpoch != claim.sessionEpoch ||
                account.claimToken != claim.token ||
                account.attemptedSignalVersion != claim.version ||
                account.lastSignalCheckAt != claim.claimedAt ||
                account.pendingSignalVersion < claim.version ||
                account.consumedSignalVersion < claim.priorConsumedVersion ||
                account.consumedSignalVersion >= claim.version
            ) {
                return@transaction false
            }
            val values = ContentValues().apply {
                put("attempted_signal_version", claim.priorAttemptedVersion)
                if (claim.priorLastSignalCheckAt == null) {
                    putNull("last_signal_check_at")
                } else {
                    put("last_signal_check_at", claim.priorLastSignalCheckAt)
                }
                putNull("claim_token")
                put("updated_at", System.currentTimeMillis())
            }
            val updated = db.writableDatabase.update(
                "accounts",
                values,
                "account_hash = ? AND active = 1 AND listener_enabled = 1 " +
                    "AND session_epoch = ? AND claim_token = ? " +
                    "AND attempted_signal_version = ? AND last_signal_check_at = ? " +
                    "AND pending_signal_version >= ? " +
                    "AND consumed_signal_version >= ? " +
                    "AND consumed_signal_version < ?",
                arrayOf(
                    claim.accountHash,
                    claim.sessionEpoch.toString(),
                    claim.token,
                    claim.version.toString(),
                    claim.claimedAt.toString(),
                    claim.version.toString(),
                    claim.priorConsumedVersion.toString(),
                    claim.version.toString(),
                ),
            )
            if (updated != 1) return@transaction false
            deleteNotificationAttemptLocked(claim.accountHash)
            true
        }

    fun notificationAttempt(accountHash: String): NotificationAttempt? {
        db.assertMonitorHeld()
        return readNotificationAttemptLocked(accountHash)
    }

    fun markNotificationAttemptPhase(
        accountHash: String,
        sessionEpoch: Long,
        claimToken: String,
        phase: NotificationAttemptPhase,
        ownerWorkId: String? = null,
        allowRemoteAuthorizedDowngrade: Boolean = false,
    ): Boolean = db.transaction {
        val attempt = readNotificationAttemptLocked(accountHash)
            ?: return@transaction false
        if (attempt.sessionEpoch != sessionEpoch ||
            attempt.claimToken != claimToken ||
            (ownerWorkId != null && attempt.ownerWorkId != ownerWorkId)
        ) {
            return@transaction false
        }
        if (attempt.phase == phase) return@transaction true
        val allowed = when (attempt.phase) {
            NotificationAttemptPhase.CLAIMED ->
                phase == NotificationAttemptPhase.REMOTE_AUTHORIZED ||
                    phase == NotificationAttemptPhase.WINDOW_DEFERRED ||
                    phase == NotificationAttemptPhase.SETTLED
            NotificationAttemptPhase.WINDOW_DEFERRED ->
                phase == NotificationAttemptPhase.SETTLED
            NotificationAttemptPhase.REMOTE_AUTHORIZED ->
                phase == NotificationAttemptPhase.SETTLED ||
                    (allowRemoteAuthorizedDowngrade &&
                        phase == NotificationAttemptPhase.WINDOW_DEFERRED)
            NotificationAttemptPhase.SETTLED -> false
        }
        if (!allowed) return@transaction false
        val updated = db.writableDatabase.update(
            "notification_attempts",
            ContentValues().apply { put("phase", phase.value) },
            "account_hash = ? AND session_epoch = ? AND claim_token = ?",
            arrayOf(accountHash, sessionEpoch.toString(), claimToken),
        )
        updated == 1
    }

    fun settleNotificationAttempt(
        accountHash: String,
        sessionEpoch: Long,
        claimToken: String,
        ownerWorkId: String? = null,
    ): Boolean = markNotificationAttemptPhase(
        accountHash = accountHash,
        sessionEpoch = sessionEpoch,
        claimToken = claimToken,
        phase = NotificationAttemptPhase.SETTLED,
        ownerWorkId = ownerWorkId,
    )

    fun authorizeNotificationRemoteStart(
        accountHash: String,
        sessionEpoch: Long,
        claimToken: String,
        ownerWorkId: String,
        now: Instant = Instant.now(),
        zone: ZoneId = ZoneId.systemDefault(),
    ): NotificationRemoteAuthorization = db.transaction {
        val account = db.accountsTable.readAccount(accountHash)
            ?: return@transaction NotificationRemoteAuthorization.STALE
        val attempt = readNotificationAttemptLocked(accountHash)
            ?: return@transaction NotificationRemoteAuthorization.STALE
        if (!account.active ||
            !account.listenerEnabled ||
            account.sessionEpoch != sessionEpoch ||
            attempt.sessionEpoch != sessionEpoch ||
            attempt.claimToken != claimToken ||
            attempt.ownerWorkId != ownerWorkId ||
            account.claimToken != claimToken ||
            account.attemptedSignalVersion != attempt.claimedVersion
        ) {
            return@transaction NotificationRemoteAuthorization.STALE
        }
        when (attempt.phase) {
            NotificationAttemptPhase.REMOTE_AUTHORIZED ->
                return@transaction NotificationRemoteAuthorization.GRANTED
            NotificationAttemptPhase.CLAIMED,
            NotificationAttemptPhase.WINDOW_DEFERRED -> Unit
            NotificationAttemptPhase.SETTLED ->
                return@transaction NotificationRemoteAuthorization.STALE
        }
        if (!NativeReminderPolicy.isInDaytimeWindow(now, zone)) {
            db.writableDatabase.update(
                "notification_attempts",
                ContentValues().apply {
                    put("phase", NotificationAttemptPhase.WINDOW_DEFERRED.value)
                },
                "account_hash = ? AND claim_token = ?",
                arrayOf(accountHash, claimToken),
            )
            return@transaction NotificationRemoteAuthorization.OUTSIDE_WINDOW
        }
        db.writableDatabase.update(
            "notification_attempts",
            ContentValues().apply {
                put("phase", NotificationAttemptPhase.REMOTE_AUTHORIZED.value)
            },
            "account_hash = ? AND claim_token = ?",
            arrayOf(accountHash, claimToken),
        )
        NotificationRemoteAuthorization.GRANTED
    }

    internal fun pruneStaleSignalsLocked(now: Long) {
        db.assertMonitorHeld()
        db.writableDatabase.delete(
            "notification_signals",
            "received_at < ?",
            arrayOf((now - 7 * ReminderDatabase.DAY_MILLIS).toString()),
        )
    }

    internal fun deleteNotificationAttemptLocked(accountHash: String) {
        db.assertMonitorHeld()
        db.writableDatabase.delete(
            "notification_attempts",
            "account_hash = ?",
            arrayOf(accountHash),
        )
    }

    private fun readNotificationAttemptLocked(
        accountHash: String,
    ): NotificationAttempt? = db.readableDatabase.query(
        "notification_attempts",
        null,
        "account_hash = ?",
        arrayOf(accountHash),
        null,
        null,
        null,
    ).use { cursor ->
        if (cursor.moveToFirst()) cursor.toNotificationAttempt() else null
    }
}

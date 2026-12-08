package com.example.studyassistant

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.lang.reflect.Modifier
import java.time.Instant
import java.util.concurrent.Semaphore
import java.util.concurrent.locks.Lock
import java.util.concurrent.locks.ReadWriteLock

class ReminderDatabaseSplitContractTest {
    @Test
    fun databaseIdentityAndStatusConstantsRemainLocked() {
        assertEquals("assignment_reminders_v1.db", ReminderDatabase.DATABASE_NAME)
        assertEquals(11, ReminderDatabase.DATABASE_VERSION)
        assertEquals("newAssignment", ReminderDatabase.EVENT_NEW)
        assertEquals("deadline", ReminderDatabase.EVENT_DEADLINE)
        assertEquals("pending", ReminderDatabase.STATUS_PENDING)
        assertEquals("submitted", ReminderDatabase.STATUS_SUBMITTED)
        assertEquals("cancelled", ReminderDatabase.STATUS_CANCELLED)
        assertEquals("invalid", ReminderDatabase.STATUS_INVALID)
    }

    @Test
    fun allPublicBusinessFacadeMethodsAreSynchronizedOnSingleMonitor() {
        val excludedLifecycleOverrides = setOf("onCreate", "onUpgrade")
        val publicBusinessMethods = ReminderDatabase::class.java.declaredMethods
            .filter { method ->
                Modifier.isPublic(method.modifiers) &&
                    !Modifier.isStatic(method.modifiers) &&
                    !method.isSynthetic &&
                    !method.isBridge &&
                    !method.name.contains('$') &&
                    method.name !in excludedLifecycleOverrides
            }

        val actualNames = publicBusinessMethods.map { it.name }.toSet()
        assertEquals(EXPECTED_PUBLIC_FACADE_METHODS, actualNames)

        val unsynchronized = publicBusinessMethods
            .filterNot { Modifier.isSynchronized(it.modifiers) }
            .map { it.name }
        assertTrue(
            "Every public ReminderDatabase facade method must be @Synchronized on the " +
                "singleton monitor, but found unsynchronized: $unsynchronized",
            unsynchronized.isEmpty(),
        )
    }

    @Test
    fun internalTableHelpersHoldOnlyOwningDatabaseAndNoSeparateLocks() {
        val tableClasses = listOf(
            ReminderAccountsTable::class.java,
            ReminderSnapshotsAndEventsTable::class.java,
            ReminderSignalsAndAttemptsTable::class.java,
            ReminderHistoryAndEvidenceTable::class.java,
        )
        for (tableClass in tableClasses) {
            val synchronizedMethods = tableClass.declaredMethods
                .filter { !it.isSynthetic && Modifier.isSynchronized(it.modifiers) }
                .map { it.name }
            assertTrue(
                "${tableClass.simpleName} must not declare its own @Synchronized methods: $synchronizedMethods",
                synchronizedMethods.isEmpty(),
            )

            val instanceFields = tableClass.declaredFields
                .filter { !it.isSynthetic && !Modifier.isStatic(it.modifiers) }
            assertEquals(
                "${tableClass.simpleName} must hold only the owning ReminderDatabase reference",
                listOf("db"),
                instanceFields.map { it.name },
            )
            assertEquals(ReminderDatabase::class.java, instanceFields.single().type)
            for (field in instanceFields) {
                assertFalse(Lock::class.java.isAssignableFrom(field.type))
                assertFalse(ReadWriteLock::class.java.isAssignableFrom(field.type))
                assertFalse(Semaphore::class.java.isAssignableFrom(field.type))
            }
        }
    }

    @Test
    fun modelAndPureHelperContractsRemainIntact() {
        assertEquals(NotificationAttemptPhase.CLAIMED, NotificationAttemptPhase.from("claimed"))
        assertEquals(
            NotificationAttemptPhase.REMOTE_AUTHORIZED,
            NotificationAttemptPhase.from("remoteAuthorized"),
        )
        assertEquals(
            NotificationAttemptPhase.WINDOW_DEFERRED,
            NotificationAttemptPhase.from("windowDeferred"),
        )
        assertEquals(NotificationAttemptPhase.SETTLED, NotificationAttemptPhase.from("settled"))
        assertNull(NotificationAttemptPhase.from("unknown"))
        assertNull(NotificationAttemptPhase.from(null))

        val now = Instant.parse("2026-11-18T10:00:00Z").toEpochMilli()
        val deadline = Instant.parse("2026-11-18T18:00:00Z").toEpochMilli()
        val notifyAt = Instant.parse("2026-11-18T16:00:00Z").toEpochMilli()
        val snapshot = StoredReminderSnapshot(
            accountHash = "acct-1",
            assignmentId = "cx:work:1:2:3",
            sessionEpoch = 2L,
            courseName = "数据结构",
            title = "实验四",
            deadlineAt = deadline,
            deadlineTrusted = true,
            deadlineReadFailed = false,
            status = "pending",
            completed = false,
            hidden = false,
            followed = true,
            formal = true,
            deadlineSource = "official",
        )
        val deadlineEvent = StoredReminderEvent(
            eventId = "ev-1",
            accountHash = "acct-1",
            sessionEpoch = 2L,
            type = ReminderDatabase.EVENT_DEADLINE,
            assignmentId = "cx:work:1:2:3",
            courseName = "数据结构",
            title = "实验四",
            notifyAt = notifyAt,
            deadlineAt = deadline,
            offsets = listOf(120),
            batchId = null,
            status = ReminderDatabase.STATUS_PENDING,
            notificationId = ReminderDatabase.stableNotificationId("ev-1"),
            deadlineSource = "official",
        )
        assertTrue(snapshot.eligibleAt(now))
        assertTrue(snapshot.matchesEvent(deadlineEvent, now))
        assertFalse(snapshot.copy(deadlineSource = "unknown").matchesEvent(deadlineEvent, now))
        assertFalse(snapshot.eligibleAt(deadline))

        assertEquals(
            Instant.parse("2026-11-18T10:00:00Z").toEpochMilli(),
            ReminderDatabase.parseInstant("2026-11-18T10:00:00Z"),
        )
        assertNull(ReminderDatabase.parseInstant(""))
        assertNull(ReminderDatabase.parseInstant(null))
        assertNull(ReminderDatabase.parseInstant(12345))
        assertTrue(ReminderDatabase.stableNotificationId("ev-1") >= 1_100_000_000)
    }

    companion object {
        private val EXPECTED_PUBLIC_FACADE_METHODS = setOf(
            "ensureActiveAccount",
            "switchAccount",
            "rotateSessionEpoch",
            "clearActiveAccount",
            "isSessionCurrent",
            "readAccount",
            "activeAccount",
            "updateSettings",
            "loadPlanState",
            "markPendingUpdate",
            "recordAttempt",
            "setNextCheckAt",
            "applyPlan",
            "notificationIds",
            "eventsForAccount",
            "eventsForNotification",
            "submittedNotificationMembers",
            "event",
            "pendingNewEvents",
            "pendingDeadlineEvents",
            "markEventSubmitted",
            "updateEventNotifyAt",
            "cancelEvent",
            "cancelAssignmentReminders",
            "cancelDeadlineReminders",
            "snapshot",
            "recordSignal",
            "pruneStaleData",
            "consumeSignal",
            "claimNotificationSignal",
            "claimNotificationAttempt",
            "rollbackUnstartedNotificationAttempt",
            "releaseNotificationAttempt",
            "notificationAttempt",
            "markNotificationAttemptPhase",
            "settleNotificationAttempt",
            "authorizeNotificationRemoteStart",
            "lastSignalCheckAt",
            "counts",
            "insertReminderHistory",
            "maxReminderHistoryId",
            "listReminderHistory",
            "recordReminderScheduleEvidence",
            "removeReminderScheduleEvidence",
            "scheduleEvidenceForSubject",
            "eventsForSubject",
            "deleteAllReminderHistory",
        )
    }
}

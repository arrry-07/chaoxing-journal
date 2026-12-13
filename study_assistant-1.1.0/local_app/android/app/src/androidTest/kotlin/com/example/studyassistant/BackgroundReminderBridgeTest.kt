package com.example.studyassistant

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.Context
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import androidx.work.WorkManager
import com.example.studyassistant.pigeon.BackgroundRemindersHostApi
import com.example.studyassistant.pigeon.FlutterError
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.FlutterJNI
import io.flutter.embedding.engine.dart.PlatformMessageHandler
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import java.nio.ByteBuffer
import java.time.ZoneId
import java.util.concurrent.CompletableFuture
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.CountDownLatch
import java.util.concurrent.ExecutionException
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger

@RunWith(AndroidJUnit4::class)
class BackgroundReminderBridgeTest {
    private val main = Handler(Looper.getMainLooper())
    private val transport = BridgeTestTransport()
    private lateinit var context: Context
    private lateinit var database: ReminderDatabase
    private lateinit var engine: FlutterEngine
    private lateinit var accountHash: String
    private lateinit var targetHash: String
    private var epoch = 0L
    private var testEvent: StoredReminderEvent? = null

    @Before
    fun setUp() {
        context = ApplicationProvider.getApplicationContext()
        database = ReminderDatabase.get(context)
        accountHash = "instrumentation-bridge-${System.nanoTime()}"
        targetHash = "$accountHash-target"
        epoch = database.ensureActiveAccount(accountHash).sessionEpoch
        InstrumentationRegistry.getInstrumentation().runOnMainSync {
            engine = FlutterEngine(context, null, transport, null, false)
            BackgroundReminderBridge.attach(engine, context)
        }
    }

    @After
    fun tearDown() {
        testEvent?.let {
            AssignmentAlarmScheduler.cancelDeadline(context, it)
            context.getSystemService(NotificationManager::class.java).cancel(it.notificationId)
        }
        if (::engine.isInitialized) {
            InstrumentationRegistry.getInstrumentation().runOnMainSync { engine.destroy() }
        }
        database.activeAccount()?.takeIf { it.accountHash in setOf(accountHash, targetHash) }
            ?.let { database.clearActiveAccount(it.accountHash) }
        widgetPrefs().edit()
            .remove("assignment_snapshot")
            .remove("assignment_authenticated")
            .remove("assignment_total_count")
            .remove("assignment_snapshot_at")
            .remove("batch2b_test_unrelated")
            .commit()
    }

    @Test
    fun sessionCheckLeavesMainLooperResponsiveWhileDatabaseIsBusy() {
        val mainMarker = CountDownLatch(1)
        lateinit var reply: CompletableFuture<Any?>
        val mainRemainedResponsive = synchronized(database) {
            reply = callBridge("isSessionCurrent", listOf(accountHash, epoch), mainMarker)
            mainMarker.await(2, TimeUnit.SECONDS)
        }

        assertEquals(true, reply.get(5, TimeUnit.SECONDS))
        assertTrue(
            "the DB monitor blocked the Pigeon channel's main looper",
            mainRemainedResponsive,
        )
    }

    @Test
    fun realAccountSwitchClearsWidgetSnapshotBeforeReply() {
        seedWidgetSnapshot()
        val sameAccountEpoch = switchAccount(accountHash)
        assertEquals(epoch, sameAccountEpoch)
        assertTrue(widgetPrefs().getBoolean("assignment_authenticated", false))
        assertTrue(widgetPrefs().contains("assignment_snapshot_at"))

        switchAccount(targetHash)

        assertEquals(targetHash, database.activeAccount()?.accountHash)
        assertWidgetSnapshotCleared()
    }

    @Test
    fun logoutClearsWidgetSnapshotBeforeReply() {
        seedWidgetSnapshot()

        assertEquals(
            epoch + 1,
            callBridge("clearActiveAccount", listOf(accountHash, epoch)).get(5, TimeUnit.SECONDS),
        )
        assertWidgetSnapshotCleared()
    }

    @Test
    fun retryingOldLogoutKeepsTheCurrentlyActiveAccountAndWidget() {
        val activeEpoch = switchAccount(targetHash)
        seedWidgetSnapshot()
        callBridge("cancelAssignmentDeliveryKeepEvents", listOf(accountHash, targetHash, activeEpoch, true))
            .get(5, TimeUnit.SECONDS)

        assertEquals(targetHash, database.activeAccount()?.accountHash)
        assertTrue(database.isSessionCurrent(targetHash, activeEpoch))
        assertTrue(widgetPrefs().getBoolean("assignment_authenticated", false))
        assertTrue(widgetPrefs().contains("assignment_snapshot_at"))
        assertEquals(1, widgetPrefs().getInt("assignment_total_count", 0))
    }

    @Test
    fun queuedCurrentCleanupCannotClearOrRevokeTheNextEpoch() {
        val sent = CountDownLatch(1)
        val replies = synchronized(database) {
            val clear = callBridge("clearActiveAccount", listOf(accountHash, epoch))
            val revoke = callBridge(
                "cancelAssignmentDeliveryKeepEvents", listOf(accountHash, accountHash, epoch, false), sent,
            )
            assertTrue("both channel calls must be queued", sent.await(5, TimeUnit.SECONDS))
            val nextEpoch = database.rotateSessionEpoch(accountHash)
            listOf(clear, revoke) to seedPrivacyState(accountHash, nextEpoch)
        }
        replies.first.forEach(::assertStaleCleanup)
        assertPrivacyStateUnchanged(replies.second)
    }

    @Test
    fun queuedOldTargetCleanupCannotClearTheNowActiveTarget() {
        val result = synchronized(database) {
            val sent = CountDownLatch(1)
            val reply = callBridge(
                "cancelAssignmentDeliveryKeepEvents", listOf(targetHash, accountHash, epoch, true), sent,
            )
            assertTrue(sent.await(5, TimeUnit.SECONDS))
            val target = database.switchAccount(accountHash, targetHash)
            reply to seedPrivacyState(targetHash, target.sessionEpoch)
        }
        assertStaleCleanup(result.first)
        assertPrivacyStateUnchanged(result.second)
    }

    @Test
    fun anonymousOldCleanupAfterFirstClearFailsStillClearsResidualNativeAccount() {
        val workName = seedDaytimeWork(accountHash, epoch)
        val before = seedPrivacyState(accountHash, epoch)
        seedWidgetSnapshot()
        assertTrue(hasLiveWork(workName))
        // A real bridge rejection before side effects models an unexecuted
        // first account clear. The Dart test injects loss with the correct epoch.
        assertStaleCleanup(callBridge("clearActiveAccount", listOf(accountHash, epoch + 1)))
        assertPrivacyStateUnchanged(before)
        assertTrue(hasLiveWork(workName))
        assertTrue(widgetPrefs().getBoolean("assignment_authenticated", false))

        val cleanup = listOf(accountHash, null, 0L, true)
        callBridge("cancelAssignmentDeliveryKeepEvents", cleanup).get(5, TimeUnit.SECONDS)
        assertAnonymousOldTargetCleared(before.event)
        assertEquals(epoch + 1, database.readAccount(accountHash)?.sessionEpoch)
        awaitWorkCancelled(workName)
        assertWidgetSnapshotCleared()
        callBridge("cancelAssignmentDeliveryKeepEvents", cleanup).get(5, TimeUnit.SECONDS)
        callBridge("cancelAssignmentDeliveryKeepEvents", listOf(null, null, 0L, false))
            .get(5, TimeUnit.SECONDS)
        assertAnonymousOldTargetCleared(before.event)
    }

    @Test
    fun queuedExplicitAnonymousOldTargetCanClearSameHashAfterReactivationAsAtBaseline() {
        database.clearActiveAccount(accountHash)
        val result = synchronized(database) {
            val sent = CountDownLatch(1)
            val reply = callBridge(
                "cancelAssignmentDeliveryKeepEvents", listOf(accountHash, null, 0L, true), sent,
            )
            assertTrue(sent.await(5, TimeUnit.SECONDS))
            val active = database.ensureActiveAccount(accountHash)
            val adopted = database.switchAccount(null, accountHash)
            assertEquals(active.sessionEpoch, adopted.sessionEpoch)
            reply to seedPrivacyState(accountHash, adopted.sessionEpoch)
        }

        result.first.get(5, TimeUnit.SECONDS)
        assertAnonymousOldTargetCleared(result.second.event)
        assertEquals(result.second.event.sessionEpoch + 1, database.readAccount(accountHash)?.sessionEpoch)
    }

    @Test
    fun anonymousVerificationAndMalformedRequestsNeverClearAnActiveAccount() {
        for (hash in listOf(accountHash, targetHash)) {
            val state = seedPrivacyState(hash, database.ensureActiveAccount(hash).sessionEpoch)
            try {
                val invalidRequests = listOf(
                    listOf(null, null, 0L, false),
                    listOf(null, null, 0L, true),
                    listOf(hash, null, 0L, false),
                    listOf(hash, null, 1L, true),
                    listOf(null, hash, state.event.sessionEpoch, false),
                    listOf(hash, hash, state.event.sessionEpoch, true),
                    listOf(" ", null, 0L, true),
                )
                for (args in invalidRequests.dropLast(1)) {
                    assertStaleCleanup(callBridge("cancelAssignmentDeliveryKeepEvents", args))
                    assertPrivacyStateUnchanged(state)
                }
                val blankError = runCatching {
                    callBridge("cancelAssignmentDeliveryKeepEvents", invalidRequests.last()).get(5, TimeUnit.SECONDS)
                }.exceptionOrNull()
                assertTrue((blankError as? ExecutionException)?.cause is FlutterError)
                assertPrivacyStateUnchanged(state)
            } finally {
                clearFixtureDelivery(state.event)
            }
        }
    }

    @Test
    fun anonymousCleanupOfMultipleOldTargetsKeepsOrderAndPreservesDifferentActiveAccount() {
        for (activeFirst in listOf(false, true)) {
            val active = database.ensureActiveAccount(accountHash)
            val state = seedPrivacyState(accountHash, active.sessionEpoch)
            val targets = if (activeFirst) listOf(accountHash, targetHash) else listOf(targetHash, accountHash)
            for (target in targets) {
                callBridge("cancelAssignmentDeliveryKeepEvents", listOf(target, null, 0L, true))
                    .get(5, TimeUnit.SECONDS)
                if (target != accountHash && !activeFirst) assertPrivacyStateUnchanged(state)
            }
            assertAnonymousOldTargetCleared(state.event)
        }

        val active = database.ensureActiveAccount(targetHash)
        val work = seedDaytimeWork(targetHash, active.sessionEpoch)
        val kept = seedPrivacyState(targetHash, active.sessionEpoch)
        seedWidgetSnapshot()
        try {
            callBridge("cancelAssignmentDeliveryKeepEvents", listOf(accountHash, null, 0L, true))
                .get(5, TimeUnit.SECONDS)
            assertPrivacyStateUnchanged(kept)
            assertTrue(hasLiveWork(work))
            assertTrue(widgetPrefs().getBoolean("assignment_authenticated", false))
            assertStaleCleanup(callBridge("cancelAssignmentDeliveryKeepEvents", listOf(null, null, 0L, false)))
            assertPrivacyStateUnchanged(kept)
        } finally {
            BackgroundWorkScheduler.cancelAllForAccount(context, targetHash, active.sessionEpoch)
        }
    }

    private fun assertAnonymousOldTargetCleared(event: StoredReminderEvent) {
        assertEquals(null, database.activeAccount())
        assertFalse(database.readAccount(event.accountHash)!!.active)
        assertEquals(null, database.snapshot(event.accountHash, event.assignmentId))
        assertTrue(database.eventsForAccount(event.accountHash).isEmpty())
        assertFalse(AssignmentAlarmScheduler.hasDeadlineAlarm(context, event))
        val manager = context.getSystemService(NotificationManager::class.java)
        val deadline = SystemClock.elapsedRealtime() + 3_000L
        while (manager.activeNotifications.any { it.id == event.notificationId } &&
            SystemClock.elapsedRealtime() < deadline
        ) {
            SystemClock.sleep(20L)
        }
        assertFalse(manager.activeNotifications.any { it.id == event.notificationId })
    }

    private fun clearFixtureDelivery(event: StoredReminderEvent) {
        AssignmentAlarmScheduler.cancelDeadline(context, event)
        context.getSystemService(NotificationManager::class.java).cancel(event.notificationId)
    }

    private fun seedDaytimeWork(hash: String, sessionEpoch: Long): String {
        BackgroundWorkScheduler.reconcileDaytime(
            context, database, targetAt = System.currentTimeMillis() + TimeUnit.MINUTES.toMillis(20),
            enabled = true, intervalMinutes = 240, accountHash = hash, sessionEpoch = sessionEpoch,
        )
        val name = BackgroundWorkScheduler.daytimeWorkName(hash, sessionEpoch)
        val deadline = SystemClock.elapsedRealtime() + 3_000L
        while (!hasLiveWork(name) && SystemClock.elapsedRealtime() < deadline) SystemClock.sleep(20L)
        assertTrue(hasLiveWork(name))
        return name
    }

    private fun hasLiveWork(name: String): Boolean =
        WorkManager.getInstance(context).getWorkInfosForUniqueWork(name).get(5, TimeUnit.SECONDS)
            .any { !it.state.isFinished }

    private fun awaitWorkCancelled(name: String) {
        val deadline = SystemClock.elapsedRealtime() + 3_000L
        while (hasLiveWork(name) && SystemClock.elapsedRealtime() < deadline) SystemClock.sleep(20L)
        assertFalse(hasLiveWork(name))
    }

    private fun assertStaleCleanup(reply: CompletableFuture<Any?>) {
        val result = runCatching { reply.get(5, TimeUnit.SECONDS) }.exceptionOrNull()
        assertEquals("stale_session", ((result as? ExecutionException)?.cause as? FlutterError)?.code)
    }

    private data class PrivacyState(
        val event: StoredReminderEvent,
        val snapshot: StoredReminderSnapshot,
        val account: ReminderAccountState,
        val generation: Long,
        val historyId: Long,
    )

    private fun seedPrivacyState(hash: String, activeEpoch: Long): PrivacyState {
        val due = futureReminderTestNoon(ZoneId.of("Asia/Shanghai")).toInstant().toEpochMilli()
        val assignmentId = "cx:work:bridge:class:$activeEpoch"
        val eventId = "$hash|$assignmentId|deadline:$due|1"
        val event = StoredReminderEvent(
            eventId, hash, activeEpoch, ReminderDatabase.EVENT_DEADLINE, assignmentId,
            "合成课程", "合成提醒", due - 60_000L, due, listOf(1), null,
            ReminderDatabase.STATUS_PENDING, ReminderDatabase.stableNotificationId(eventId),
        )
        testEvent = event
        val snapshot = StoredReminderSnapshot(
            hash, assignmentId, activeEpoch, event.courseName, event.title, due,
            deadlineTrusted = true, deadlineReadFailed = false, status = "pending",
            completed = false, hidden = false, followed = true, formal = true,
        )
        val generation = ReminderHistoryStore.controlSnapshot(context, hash, activeEpoch).historyGeneration
        ReminderHistoryStore.enableSession(context, database, hash, activeEpoch, generation)
        val before = database.loadPlanState(hash, activeEpoch)
        BackgroundReminderBridge.applyPlanAndRecord(
            appContext = context,
            database = database,
            accountHash = hash,
            sessionEpoch = activeEpoch,
            baselineCompleted = true,
            knownIds = setOf(assignmentId),
            snapshots = listOf(snapshot),
            events = listOf(event),
            completedAt = due - 3_600_000L,
            failure = null,
            syncCompleted = true,
            expectedMutationVersion = before.mutationVersion,
            baselinedSources = setOf("courseWork"),
        )
        val historyId = database.maxReminderHistoryId(hash, generation)
        assertTrue(historyId > 0)
        assertTrue(AssignmentAlarmScheduler.hasDeadlineAlarm(context, event))
        val manager = context.getSystemService(NotificationManager::class.java)
        if (Build.VERSION.SDK_INT >= 33) {
            InstrumentationRegistry.getInstrumentation().uiAutomation.grantRuntimePermission(
                context.packageName, Manifest.permission.POST_NOTIFICATIONS,
            )
        }
        val channel = "synthetic-privacy-bridge"
        val builder = if (Build.VERSION.SDK_INT >= 26) {
            manager.createNotificationChannel(NotificationChannel(channel, "合成提醒", NotificationManager.IMPORTANCE_LOW))
            Notification.Builder(context, channel)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(context)
        }
        manager.notify(event.notificationId, builder.setSmallIcon(android.R.drawable.ic_dialog_info).build())
        val waitUntil = SystemClock.elapsedRealtime() + 3_000L
        while (manager.activeNotifications.none { it.id == event.notificationId } &&
            SystemClock.elapsedRealtime() < waitUntil
        ) {
            SystemClock.sleep(20L)
        }
        assertTrue(manager.activeNotifications.any { it.id == event.notificationId })
        return PrivacyState(
            database.eventsForAccount(hash).single(),
            requireNotNull(database.snapshot(hash, assignmentId)),
            requireNotNull(database.activeAccount()),
            generation,
            historyId,
        )
    }

    private fun assertPrivacyStateUnchanged(expected: PrivacyState) {
        val event = expected.event
        assertEquals(expected.account, database.activeAccount())
        assertEquals(expected.snapshot, database.snapshot(event.accountHash, event.assignmentId))
        assertEquals(listOf(event), database.eventsForAccount(event.accountHash))
        assertTrue(AssignmentAlarmScheduler.hasDeadlineAlarm(context, event))
        assertTrue(context.getSystemService(NotificationManager::class.java)
            .activeNotifications.any { it.id == event.notificationId })
        assertEquals(expected.historyId, database.maxReminderHistoryId(event.accountHash, expected.generation))
    }

    private fun switchAccount(target: String): Long =
        (callBridge("switchAccount", listOf(target, accountHash))
            .get(5, TimeUnit.SECONDS) as Number).toLong()

    private fun widgetPrefs() =
        context.getSharedPreferences("HomeWidgetPreferences", Context.MODE_PRIVATE)

    private fun seedWidgetSnapshot() {
        assertTrue(
            widgetPrefs().edit()
                .putString("assignment_snapshot", """[{"title":"Synthetic assignment"}]""")
                .putBoolean("assignment_authenticated", true)
                .putInt("assignment_total_count", 1)
                .putString("assignment_snapshot_at", "2026-11-22T08:00:00Z")
                .putString("batch2b_test_unrelated", "keep")
                .commit(),
        )
    }

    private fun assertWidgetSnapshotCleared() {
        val prefs = widgetPrefs()
        assertEquals("[]", prefs.getString("assignment_snapshot", null))
        assertFalse(prefs.getBoolean("assignment_authenticated", true))
        assertEquals(0, prefs.getInt("assignment_total_count", -1))
        assertFalse(prefs.contains("assignment_snapshot_at"))
        assertEquals("keep", prefs.getString("batch2b_test_unrelated", null))
    }

    private fun callBridge(
        method: String,
        args: List<Any?>?,
        mainMarker: CountDownLatch? = null,
    ): CompletableFuture<Any?> {
        val replyId = transport.nextReplyId.incrementAndGet()
        val reply = CompletableFuture<Any?>()
        transport.replies[replyId] = reply
        main.post {
            try {
                transport.send(method, args, replyId)
                if (mainMarker != null) main.post { mainMarker.countDown() }
            } catch (error: Exception) {
                reply.completeExceptionally(error)
            }
        }
        return reply
    }

    // Deliver Dart-format Pigeon BasicMessageChannel bytes through Flutter's
    // real messenger without starting a Dart isolate or making a remote check.
    private class BridgeTestTransport : FlutterJNI() {
        private val codec = BackgroundRemindersHostApi.codec
        private var handler: PlatformMessageHandler? = null
        val nextReplyId = AtomicInteger()
        val replies = ConcurrentHashMap<Int, CompletableFuture<Any?>>()

        override fun setPlatformMessageHandler(platformMessageHandler: PlatformMessageHandler?) {
            super.setPlatformMessageHandler(platformMessageHandler)
            handler = platformMessageHandler
        }

        fun send(method: String, args: List<Any?>?, replyId: Int) {
            val channelName =
                "dev.flutter.pigeon.study_assistant_mobile.BackgroundRemindersHostApi.$method"
            val message = codec.encodeMessage(args)?.apply { flip() }
            checkNotNull(handler).handleMessageFromDart(channelName, message, replyId, 0L)
        }

        override fun cleanupMessageData(messageData: Long) {
            if (messageData != 0L) super.cleanupMessageData(messageData)
        }

        override fun invokePlatformMessageResponseCallback(
            replyId: Int,
            message: ByteBuffer,
            position: Int,
        ) {
            val reply = replies.remove(replyId) ?: return
            try {
                val envelope = message.duplicate().apply {
                    position(0)
                    limit(position)
                }
                val decoded = codec.decodeMessage(envelope) as? List<Any?>
                    ?: throw AssertionError("unexpected null Pigeon reply")
                if (decoded.size == 1) {
                    reply.complete(decoded[0])
                } else {
                    reply.completeExceptionally(
                        FlutterError(
                            decoded.getOrNull(0) as? String ?: "unknown_error",
                            decoded.getOrNull(1) as? String,
                            decoded.getOrNull(2),
                        ),
                    )
                }
            } catch (error: Exception) {
                reply.completeExceptionally(error)
            }
        }

        override fun invokePlatformMessageEmptyResponseCallback(replyId: Int) {
            replies.remove(replyId)
                ?.completeExceptionally(AssertionError("method not implemented"))
        }
    }
}

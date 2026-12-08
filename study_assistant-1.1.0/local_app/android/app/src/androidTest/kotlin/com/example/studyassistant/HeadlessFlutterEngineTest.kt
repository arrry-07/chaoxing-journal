package com.example.studyassistant

import android.content.Context
import android.os.Handler
import android.os.Looper
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.example.studyassistant.pigeon.BackgroundWorkPayloadDto
import com.example.studyassistant.pigeon.BackgroundWorkResultDto
import com.example.studyassistant.pigeon.BackgroundWorkerFlutterApi
import com.example.studyassistant.pigeon.BackgroundWorkerHostApi
import com.example.studyassistant.pigeon.CampusCredentialsHostApi
import com.example.studyassistant.pigeon.CloudSyncKeysHostApi
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.FlutterJNI
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.embedding.engine.dart.PlatformMessageHandler
import io.flutter.plugins.GeneratedPluginRegistrant
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import java.nio.ByteBuffer
import java.time.Instant
import java.util.concurrent.CompletableFuture
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicReference

@RunWith(AndroidJUnit4::class)
class HeadlessFlutterEngineTest {
    @Test
    fun backgroundEntryReadsPluginsWithoutAnActivity() {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val setup = CountDownLatch(1)
        val ready = CountDownLatch(1)
        val finished = CountDownLatch(1)
        val result = AtomicReference<BackgroundWorkResultDto?>()
        val setupError = AtomicReference<Throwable?>()
        val engineRef = AtomicReference<FlutterEngine?>()
        val handler = Handler(Looper.getMainLooper())
        handler.post {
            try {
                val loader = FlutterInjector.instance().flutterLoader()
                loader.startInitialization(context)
                loader.ensureInitializationComplete(context, null)
                val engine = FlutterEngine(context)
                engineRef.set(engine)
                GeneratedPluginRegistrant.registerWith(engine)
                val messenger = engine.dartExecutor.binaryMessenger
                CloudSyncKeyStore.attach(context, messenger)
                BackgroundReminderBridge.attach(engine, context)
                val flutterApi = BackgroundWorkerFlutterApi(messenger)
                BackgroundWorkerHostApi.setUp(
                    messenger,
                    object : BackgroundWorkerHostApi {
                        override fun ready() {
                            ready.countDown()
                            flutterApi.run(
                                BackgroundWorkPayloadDto(
                                    reason = BackgroundWorkScheduler.REASON_DAYTIME,
                                    accountHash = "instrumentation-missing-account",
                                    sessionEpoch = 1L,
                                    requestedAt = Instant.now().toString(),
                                    intervalMinutes = 240L,
                                    signalVersion = 0L,
                                    leaseOwner = "instrumentation-headless",
                                ),
                            ) {}
                        }

                        override fun finished(resultDto: BackgroundWorkResultDto) {
                            result.set(resultDto)
                            finished.countDown()
                        }
                    },
                )
                engine.dartExecutor.executeDartEntrypoint(
                    DartExecutor.DartEntrypoint(
                        loader.findAppBundlePath(),
                        "backgroundMain",
                    ),
                )
            } catch (error: Throwable) {
                setupError.set(error)
            }
            setup.countDown()
        }
        try {
            assertTrue("headless setup did not start", setup.await(30, TimeUnit.SECONDS))
            setupError.get()?.let { throw AssertionError("headless setup failed", it) }
            assertTrue("backgroundMain did not become ready", ready.await(30, TimeUnit.SECONDS))
            assertTrue("backgroundMain did not finish", finished.await(30, TimeUnit.SECONDS))
            assertNotNull(result.get())
        } finally {
            handler.post {
                engineRef.get()?.let { engine ->
                    BackgroundWorkerHostApi.setUp(engine.dartExecutor.binaryMessenger, null)
                    engine.destroy()
                }
            }
        }
    }

    @Test
    fun headlessBackgroundEngineLeavesCampusCredentialsUnregistered() {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val transport = HeadlessChannelProbeTransport()
        lateinit var engine: FlutterEngine
        InstrumentationRegistry.getInstrumentation().runOnMainSync {
            engine = FlutterEngine(context, null, transport, null, false)
            val messenger = engine.dartExecutor.binaryMessenger
            // Mirror FlutterCheckWorker's exact headless attachment boundary:
            // CloudSyncKeyStore + BackgroundReminderBridge, NEVER CampusCredentialVault.
            CloudSyncKeyStore.attach(context, messenger)
            BackgroundReminderBridge.attach(engine, context)
        }
        try {
            val campusReplied = transport.probeChannel(
                "dev.flutter.pigeon.study_assistant_mobile.CampusCredentialsHostApi.read",
                CampusCredentialsHostApi.codec.encodeMessage(null),
            ).get(5, TimeUnit.SECONDS)
            assertFalse(
                "CampusCredentialsHostApi must NEVER be attached to the headless background engine",
                campusReplied,
            )

            val cloudKeysReplied = transport.probeChannel(
                "dev.flutter.pigeon.study_assistant_mobile.CloudSyncKeysHostApi.read",
                CloudSyncKeysHostApi.codec.encodeMessage(
                    listOf("cloudSyncMasterKey_${"0".repeat(64)}"),
                ),
            ).get(5, TimeUnit.SECONDS)
            assertTrue(
                "CloudSyncKeysHostApi must be registered on the headless background engine",
                cloudKeysReplied,
            )
        } finally {
            InstrumentationRegistry.getInstrumentation().runOnMainSync { engine.destroy() }
        }
    }

    private class HeadlessChannelProbeTransport : FlutterJNI() {
        private val main = Handler(Looper.getMainLooper())
        private var handler: PlatformMessageHandler? = null
        private val nextReplyId = AtomicInteger()
        private val replies = ConcurrentHashMap<Int, CompletableFuture<Boolean>>()

        override fun setPlatformMessageHandler(platformMessageHandler: PlatformMessageHandler?) {
            super.setPlatformMessageHandler(platformMessageHandler)
            handler = platformMessageHandler
        }

        fun probeChannel(channelName: String, encoded: ByteBuffer?): CompletableFuture<Boolean> {
            val replyId = nextReplyId.incrementAndGet()
            val future = CompletableFuture<Boolean>()
            replies[replyId] = future
            main.post {
                try {
                    val message = encoded?.apply { flip() }
                    checkNotNull(handler).handleMessageFromDart(channelName, message, replyId, 0L)
                } catch (error: Throwable) {
                    future.completeExceptionally(error)
                }
            }
            return future
        }

        override fun cleanupMessageData(messageData: Long) {
            if (messageData != 0L) super.cleanupMessageData(messageData)
        }

        override fun invokePlatformMessageResponseCallback(
            replyId: Int,
            message: ByteBuffer,
            position: Int,
        ) {
            replies.remove(replyId)?.complete(true)
        }

        override fun invokePlatformMessageEmptyResponseCallback(replyId: Int) {
            replies.remove(replyId)?.complete(false)
        }
    }
}

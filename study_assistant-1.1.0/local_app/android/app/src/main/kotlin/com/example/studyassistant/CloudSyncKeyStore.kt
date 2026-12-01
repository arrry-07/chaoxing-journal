package com.example.studyassistant

import android.content.Context
import android.system.Os
import android.system.OsConstants
import com.google.crypto.tink.Aead
import com.google.crypto.tink.integration.android.AndroidKeystoreKmsClient
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMethodCodec
import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.nio.file.Files
import java.nio.file.NoSuchFileException
import java.nio.file.StandardCopyOption.ATOMIC_MOVE
import java.nio.file.StandardCopyOption.REPLACE_EXISTING

internal class CloudSyncKeyStore(
    private val directory: File,
    private val aead: (forWrite: Boolean) -> Aead,
    private val syncDirectory: (File) -> Unit,
) {
    fun read(slot: String): ByteArray? {
        val file = slotFile(slot)
        val encrypted = try {
            Files.readAllBytes(file.toPath())
        } catch (_: NoSuchFileException) {
            return null
        }
        // A failed write may have completed the rename but failed to sync it.
        // Confirm the directory entry before returning any such ciphertext.
        syncDirectory(directory)
        return aead(false).decrypt(encrypted, slot.encodeToByteArray())
    }

    fun write(slot: String, key: ByteArray) {
        val file = slotFile(slot)
        require(key.size == 32)
        val encrypted = aead(true).encrypt(key, slot.encodeToByteArray())
        val pending = File(directory, "$slot.tmp")
        try {
            // noBackupFilesDir can be created lazily on the first use.
            syncDirectory(checkNotNull(directory.parentFile))
            FileOutputStream(pending).use { stream ->
                stream.write(encrypted)
                stream.fd.sync()
            }
            Files.move(pending.toPath(), file.toPath(), ATOMIC_MOVE, REPLACE_EXISTING)
            syncDirectory(directory)
        } finally {
            Files.deleteIfExists(pending.toPath())
        }
    }

    fun delete(slot: String) {
        Files.deleteIfExists(slotFile(slot).toPath())
        Files.deleteIfExists(File(directory, "$slot.tmp").toPath())
        syncDirectory(directory)
    }

    fun clear() {
        val files = directory.listFiles() ?: throw IOException("Cannot list cloud key storage")
        for (file in files) {
            if (slotName.matches(file.name.removeSuffix(".tmp"))) {
                Files.deleteIfExists(file.toPath())
            }
        }
        syncDirectory(directory)
    }

    private fun slotFile(slot: String): File {
        require(slotName.matches(slot))
        return File(directory, slot)
    }

    companion object {
        private const val KEY_URI = "android-keystore://study_assistant_cloud_sync_v1"
        private val slotName = Regex("cloudSyncMasterKey_[0-9a-f]{64}(_alternate)?")
        private val storeLock = Any()

        fun attach(context: Context, messenger: BinaryMessenger) {
            val store by lazy {
                CloudSyncKeyStore(
                    context.noBackupFilesDir,
                    { forWrite ->
                        if (forWrite) AndroidKeystoreKmsClient.getOrGenerateNewAeadKey(KEY_URI)
                        else AndroidKeystoreKmsClient().getAead(KEY_URI)
                    },
                    { directory ->
                        val fd = Os.open(directory.path, OsConstants.O_RDONLY, 0)
                        try {
                            Os.fsync(fd)
                        } finally {
                            Os.close(fd)
                        }
                    },
                )
            }
            val channel = MethodChannel(
                messenger,
                "study_assistant/cloud_sync_keys",
                StandardMethodCodec.INSTANCE,
                messenger.makeBackgroundTaskQueue(),
            )
            channel.setMethodCallHandler { call, result ->
                try {
                    // The foreground and reminder engines share this store in one process.
                    val response = synchronized(storeLock) {
                        when (call.method) {
                            "read" -> store.read(requireNotNull(call.argument<String>("slot")))
                            "write" -> {
                                store.write(
                                    requireNotNull(call.argument<String>("slot")),
                                    requireNotNull(call.argument<ByteArray>("key")),
                                )
                                true
                            }
                            "delete" -> {
                                store.delete(requireNotNull(call.argument<String>("slot")))
                                true
                            }
                            "clear" -> {
                                store.clear()
                                true
                            }
                            else -> {
                                result.notImplemented()
                                return@setMethodCallHandler
                            }
                        }
                    }
                    result.success(response)
                } catch (_: Exception) {
                    result.error("cloud_sync_key_storage_failed", null, null)
                }
            }
        }
    }
}

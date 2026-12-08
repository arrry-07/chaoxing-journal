package com.example.studyassistant

import android.app.Activity
import android.content.Intent
import android.os.Handler
import android.os.Looper
import com.example.studyassistant.pigeon.BackupHostApi
import com.example.studyassistant.pigeon.FlutterError
import io.flutter.plugin.common.BinaryMessenger
import java.util.concurrent.Executors

/** Owns a single native operation, including its picker and background I/O lifetime. */
class BackupBridge(
    private val activity: Activity,
    private val messenger: BinaryMessenger,
) : BackupHostApi {
    private class Operation(
        val kind: String,
        val onSuccess: (Any?) -> Unit,
        val onFailure: (FlutterError) -> Unit,
    ) {
        var content: ByteArray? = null
    }

    private val worker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private var pending: Operation? = null
    private var destroyed = false

    init {
        BackupHostApi.setUp(messenger, this)
    }

    override fun encrypt(
        plaintext: String,
        password: String,
        callback: (Result<String>) -> Unit,
    ) = startCrypto("encrypt", plaintext, password, callback)

    override fun encryptRecovery(
        plaintext: String,
        password: String,
        callback: (Result<String>) -> Unit,
    ) = startCrypto("encryptRecovery", plaintext, password, callback)

    override fun decrypt(
        envelope: String,
        password: String,
        callback: (Result<String>) -> Unit,
    ) = startCrypto("decrypt", envelope, password, callback)

    override fun pick(callback: (Result<String?>) -> Unit) {
        val operation = beginOperation(
            kind = "pick",
            onSuccess = { callback(Result.success(it as String?)) },
            onFailure = { callback(Result.failure(it)) },
        ) ?: return
        try {
            launchPicker(
                operation,
                Intent(Intent.ACTION_OPEN_DOCUMENT)
                    .addCategory(Intent.CATEGORY_OPENABLE)
                    .setType("*/*"),
                PICK_REQUEST,
            )
        } catch (_: Exception) {
            fail(operation)
        }
    }

    override fun save(
        content: String,
        suggestedName: String,
        callback: (Result<Boolean>) -> Unit,
    ) {
        val operation = beginOperation(
            kind = "save",
            onSuccess = { callback(Result.success(it as Boolean)) },
            onFailure = { callback(Result.failure(it)) },
        ) ?: return
        try {
            require(content.length in 1..BackupCrypto.MAX_ENVELOPE_BYTES)
            val safeName = suggestedName
                .substringAfterLast('/')
                .substringAfterLast('\\')
                .take(120)
                .ifBlank { "学习通备份.xxtbackup" }
            background(operation) {
                val bytes = content.toByteArray(Charsets.UTF_8)
                require(bytes.size <= BackupCrypto.MAX_ENVELOPE_BYTES)
                main.post {
                    if (pending === operation && !destroyed) {
                        operation.content = bytes
                        launchPicker(
                            operation,
                            Intent(Intent.ACTION_CREATE_DOCUMENT)
                                .addCategory(Intent.CATEGORY_OPENABLE)
                                .setType("application/octet-stream")
                                .putExtra(Intent.EXTRA_TITLE, safeName),
                            SAVE_REQUEST,
                        )
                    }
                }
            }
        } catch (_: Exception) {
            fail(operation)
        }
    }

    private fun startCrypto(
        kind: String,
        content: String,
        passwordText: String,
        callback: (Result<String>) -> Unit,
    ) {
        val operation = beginOperation(
            kind = kind,
            onSuccess = { callback(Result.success(it as String)) },
            onFailure = { callback(Result.failure(it)) },
        ) ?: return
        try {
            require(passwordText.length in 1..1024)
            val password = passwordText.toCharArray()
            background(operation) {
                // BackupCrypto clears this mutable copy even if validation or authentication fails.
                val output = when (operation.kind) {
                    "encrypt" -> BackupCrypto.encrypt(content, password)
                    "encryptRecovery" -> BackupCrypto.encryptRecovery(content, password)
                    else -> BackupCrypto.decrypt(content, password)
                }
                succeed(operation, output)
            }
        } catch (_: Exception) {
            fail(operation)
        }
    }

    private fun beginOperation(
        kind: String,
        onSuccess: (Any?) -> Unit,
        onFailure: (FlutterError) -> Unit,
    ): Operation? {
        if (destroyed) {
            onFailure(FlutterError("backup_closed", "备份页面已关闭，请重试", null))
            return null
        }
        if (pending != null) {
            onFailure(FlutterError("backup_busy", "另一个备份操作正在进行", null))
            return null
        }
        return Operation(kind, onSuccess, onFailure).also { pending = it }
    }

    @Suppress("DEPRECATION")
    private fun launchPicker(operation: Operation, intent: Intent, request: Int) {
        try {
            activity.startActivityForResult(intent, request)
        } catch (_: Exception) {
            fail(operation)
        }
    }

    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode != SAVE_REQUEST && requestCode != PICK_REQUEST) return false
        val operation = pending ?: return true
        if ((requestCode == SAVE_REQUEST && operation.kind != "save") ||
            (requestCode == PICK_REQUEST && operation.kind != "pick")) return true
        if (resultCode != Activity.RESULT_OK) {
            succeed(operation, if (operation.kind == "save") false else null)
            return true
        }
        val uri = data?.data
        if (uri == null) {
            fail(operation)
            return true
        }
        background(operation) {
            if (operation.kind == "save") {
                val bytes = operation.content ?: throw IllegalStateException("Missing content")
                // Use "wt" so overwriting a shorter backup on Android 10+ truncates trailing bytes.
                val output = activity.contentResolver.openOutputStream(uri, "wt")
                    ?: throw java.io.IOException("Cannot open document")
                // A successful result requires write, flush AND close to succeed.
                output.use { it.write(bytes); it.flush() }
                succeed(operation, true)
            } else {
                val input = activity.contentResolver.openInputStream(uri)
                    ?: throw java.io.IOException("Cannot open document")
                val bytes = input.use { BackupCrypto.readBounded(it) }
                succeed(operation, BackupCrypto.decodeUtf8(bytes))
            }
        }
        return true
    }

    private fun background(operation: Operation, action: () -> Unit) {
        worker.execute {
            try {
                action()
            } catch (_: Exception) {
                fail(operation)
            }
        }
    }

    private fun succeed(operation: Operation, value: Any?) {
        main.post {
            if (pending === operation && !destroyed) {
                pending = null
                operation.content = null
                operation.onSuccess(value)
            }
        }
    }

    private fun fail(operation: Operation) {
        main.post {
            if (pending === operation && !destroyed) {
                pending = null
                operation.content = null
                // Never return provider exceptions, passwords, paths or backup data to logs/UI.
                operation.onFailure(
                    FlutterError("backup_error", "备份操作失败，请检查文件、口令或存储位置后重试", null),
                )
            }
        }
    }

    fun close() {
        destroyed = true
        BackupHostApi.setUp(messenger, null)
        val operation = pending
        pending = null
        operation?.content = null
        operation?.onFailure?.invoke(FlutterError("backup_closed", "备份操作已中止，请重试", null))
        // Let the one running task finish its finally block and clear its password copy.
        worker.shutdown()
    }

    private companion object {
        const val SAVE_REQUEST = 48210
        const val PICK_REQUEST = 48211
    }
}

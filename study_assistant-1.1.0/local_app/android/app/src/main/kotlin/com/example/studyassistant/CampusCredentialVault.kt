package com.example.studyassistant

import android.content.Context
import android.util.Base64
import com.example.studyassistant.pigeon.CampusCredentialsHostApi
import com.example.studyassistant.pigeon.FlutterError
import com.google.crypto.tink.integration.android.AndroidKeystoreKmsClient
import io.flutter.plugin.common.BinaryMessenger

/** One atomic encrypted binding, isolated from FlutterSecureStorage and cloud keys. */
internal object CampusCredentialVault {
    private const val PREFS = "csust_campus_secure_prefs_v1"
    private const val RECORD = "binding_v1"
    private const val KEY_URI = "android-keystore://study_assistant_csust_binding_v1"
    private const val MAX_BYTES = 8 * 1024
    private val bindingAad = "$PREFS/$RECORD".encodeToByteArray()
    private val lock = Any()

    fun attach(context: Context, messenger: BinaryMessenger) {
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        CampusCredentialsHostApi.setUp(
            messenger,
            object : CampusCredentialsHostApi {
                override fun read(): String? = executeLocked {
                    prefs.getString(RECORD, null)?.let { encoded ->
                        require(encoded.length <= 2 * MAX_BYTES)
                        val encrypted = Base64.decode(encoded, Base64.NO_WRAP)
                        val bytes = AndroidKeystoreKmsClient().getAead(KEY_URI)
                            .decrypt(encrypted, bindingAad)
                        try {
                            require(bytes.size <= MAX_BYTES)
                            bytes.decodeToString(throwOnInvalidSequence = true)
                        } finally {
                            bytes.fill(0)
                        }
                    }
                }

                override fun write(payload: String): Boolean = executeLocked {
                    require(payload.length <= MAX_BYTES)
                    val bytes = payload.encodeToByteArray()
                    try {
                        require(bytes.size <= MAX_BYTES)
                        val key = AndroidKeystoreKmsClient.getOrGenerateNewAeadKey(KEY_URI)
                        val encoded = Base64.encodeToString(
                            key.encrypt(bytes, bindingAad),
                            Base64.NO_WRAP,
                        )
                        check(prefs.edit().putString(RECORD, encoded).commit())
                    } finally {
                        bytes.fill(0)
                    }
                    true
                }

                override fun clear(): Boolean = executeLocked {
                    check(prefs.edit().remove(RECORD).commit())
                    true
                }
            },
        )
    }

    private inline fun <T> executeLocked(block: () -> T): T =
        try {
            synchronized(lock, block)
        } catch (_: Exception) {
            throw FlutterError("campus_credential_storage_failed", null, null)
        }
}

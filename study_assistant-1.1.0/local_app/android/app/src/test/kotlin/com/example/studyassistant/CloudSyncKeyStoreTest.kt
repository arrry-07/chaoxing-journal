package com.example.studyassistant

import com.google.crypto.tink.subtle.AesGcmJce
import java.io.File
import java.io.IOException
import java.nio.file.Files
import java.security.GeneralSecurityException
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class CloudSyncKeyStoreTest {
    @get:Rule val temp = TemporaryFolder()

    private val primary = "cloudSyncMasterKey_" + "a".repeat(64)
    private val alternate = "${primary}_alternate"
    private val otherAccount = "cloudSyncMasterKey_" + "b".repeat(64)
    private val key = ByteArray(32) { 1 }
    private val replacement = ByteArray(32) { 2 }
    private val cipher = AesGcmJce(ByteArray(32) { 3 })

    @Test
    fun reopensEncryptedSlotsAndAuthenticatesTheirNames() {
        val dir = temp.newFolder()
        val writer = CloudSyncKeyStore(dir, { cipher }, {})
        writer.write(primary, key)
        writer.write(alternate, replacement)

        val reader = CloudSyncKeyStore(dir, { cipher }, {})
        assertArrayEquals(key, reader.read(primary))
        assertArrayEquals(replacement, reader.read(alternate))
        assertNull(reader.read(otherAccount))
        val encrypted = File(dir, primary).readBytes()
        assertFalse(encrypted.contentEquals(key))
        File(dir, otherAccount).writeBytes(encrypted)
        assertThrows(GeneralSecurityException::class.java) { reader.read(otherAccount) }
    }

    @Test
    fun failedRenameKeepsPreviousSlotAndRetryCanCommit() {
        val dir = temp.newFolder()
        val store = CloudSyncKeyStore(dir, { cipher }, {})
        store.write(primary, key)
        val blocked = File(dir, alternate)
        check(blocked.mkdir())
        File(blocked, "obstruction").createNewFile()

        assertThrows(IOException::class.java) { store.write(alternate, replacement) }
        assertArrayEquals(key, store.read(primary))
        assertFalse(File(dir, "$alternate.tmp").exists())
        Files.delete(File(blocked, "obstruction").toPath())
        Files.delete(blocked.toPath())
        store.write(alternate, replacement)
        assertArrayEquals(replacement, store.read(alternate))
    }

    @Test
    fun failedDirectorySyncCannotBeConfirmedByReadOrRetryWhileItStillFails() {
        val dir = temp.newFolder()
        var ioFailure = true
        val store = CloudSyncKeyStore(dir, { cipher }) {
            if (it == dir && ioFailure) throw IOException("injected directory sync failure")
        }

        assertThrows(IOException::class.java) { store.write(primary, key) }
        assertThrows(IOException::class.java) { store.read(primary) }
        assertThrows(IOException::class.java) { store.write(primary, key) }
        ioFailure = false
        store.write(primary, key)
        assertArrayEquals(key, store.read(primary))
    }

    @Test
    fun deleteAndLogoutClearTheRightSlotsAndLeaveOtherFiles() {
        val dir = temp.newFolder()
        val store = CloudSyncKeyStore(dir, { cipher }, {})
        val unrelated = File(dir, "unrelated")
        unrelated.createNewFile()
        store.write(primary, key)
        store.write(alternate, replacement)
        store.write(otherAccount, key)

        store.delete(primary)
        assertNull(store.read(primary))
        assertArrayEquals(replacement, store.read(alternate))
        assertArrayEquals(key, store.read(otherAccount))
        val pending = File(dir, "$primary.tmp")
        pending.createNewFile()
        store.clear()
        assertNull(store.read(alternate))
        assertNull(store.read(otherAccount))
        assertFalse(pending.exists())
        assertArrayEquals(arrayOf("unrelated"), dir.list())
    }
}

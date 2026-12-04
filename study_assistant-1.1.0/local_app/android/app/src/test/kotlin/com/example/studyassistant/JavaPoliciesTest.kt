package com.example.studyassistant

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.ByteArrayInputStream
import java.io.IOException
import java.nio.charset.CharacterCodingException

class JavaPoliciesTest {
    @Test
    fun browserPolicyEnforcesStrictHttpsAndChaoxingAllowlist() {
        assertTrue(BrowserPolicy.isAllowed("https://mooc1.chaoxing.com/work/doHomeWorkNew?id=1"))
        assertTrue(BrowserPolicy.isAllowed("https://github.com:443/arrry-07/chaoxing-journal"))
        assertFalse(BrowserPolicy.isAllowed("http://mooc1.chaoxing.com/work"))
        assertFalse(BrowserPolicy.isAllowed("https://user:pass@mooc1.chaoxing.com/work"))
        assertFalse(BrowserPolicy.isAllowed("https://127.0.0.1/work"))
        assertFalse(BrowserPolicy.isAllowed("https://mooc1.chaoxing.com:8443/work"))
        assertFalse(BrowserPolicy.isAllowed("https://evil.com\\@chaoxing.com/"))

        assertTrue(BrowserPolicy.isTrustedChaoxingUrl("https://i.chaoxing.com/base"))
        assertFalse(BrowserPolicy.isTrustedChaoxingUrl("https://fakechaoxing.com/base"))
        assertEquals(
            "https://mooc1.chaoxing.com/",
            BrowserPolicy.trustedChaoxingOrigin("https://MOOC1.chaoxing.com/visit/courses?a=1#frag"),
        )
        assertEquals(
            "https://mooc1.chaoxing.com/visit/courses",
            BrowserPolicy.trustedChaoxingPageOrigin("https://MOOC1.chaoxing.com/visit/courses?a=1#frag"),
        )
        assertEquals(
            "https://mooc1.chaoxing.com/work?a=1",
            BrowserPolicy.upgradeChaoxingNavigationUrl("http://mooc1.chaoxing.com/work?a=1", true, "GET"),
        )
        assertNull(
            BrowserPolicy.upgradeChaoxingNavigationUrl("http://mooc1.chaoxing.com/work", false, "GET"),
        )
        assertNull(
            BrowserPolicy.upgradeChaoxingNavigationUrl("http://mooc1.chaoxing.com/work", true, "POST"),
        )
        assertEquals(
            setOf("org.mozilla.firefox"),
            BrowserPolicy.browserPackages(
                listOf("org.mozilla.firefox", "com.unrelated"),
                listOf("com.chaoxing.mobile", "org.mozilla.firefox"),
            ),
        )
    }

    @Test
    fun chaoxingAssignmentLinkBuildsVerifiedShareBackTargetsOnly() {
        val formal = ChaoxingAssignmentLink.build(
            "https://mooc1.chaoxing.com/mooc2/work/dowork?courseId=1&classId=2&enc=abc",
        )
        assertNotNull(formal)
        assertTrue(formal!!.startsWith("chaoxingshareback://xuexitong.com?sharebacktype=1&url="))

        val classroom = ChaoxingAssignmentLink.build(
            "https://mobilelearn.chaoxing.com/page/quiz/stu/answerQuestion2?courseId=1&classId=2&activeId=99",
        )
        assertNotNull(classroom)

        val ai = ChaoxingAssignmentLink.build(
            "https://mooc2-ans.chaoxing.com/ai-evaluate/v2/redirect/active/stu" +
                "?courseId=1&clazzId=2&publishUuid=123e4567-e89b-12d3-a456-426614174000",
        )
        assertNotNull(ai)

        val exam = ChaoxingAssignmentLink.build(
            "https://mooc1-api.chaoxing.com/phone/moocAnalysis/examList?courseId=10&classId=20",
        )
        assertNotNull(exam)

        val notice = ChaoxingAssignmentLink.build("https://notice.chaoxing.com/pc/notice/myNotice")
        assertNotNull(notice)

        assertNull(ChaoxingAssignmentLink.build("https://mooc1.chaoxing.com/mooc2/work/dowork#frag"))
        assertNull(ChaoxingAssignmentLink.build("https://evil.example/mooc2/work/dowork"))
        assertNull(ChaoxingAssignmentLink.build("https://notice.chaoxing.com/pc/notice/myNotice?extra=1"))
    }

    @Test
    fun updateApkPolicyRequiresMatchingFlutterEnginePerDeclaredAbi() {
        assertTrue(
            UpdateApkPolicy.hasSupportedFlutterEngine(
                listOf(
                    "lib/arm64-v8a/libflutter.so",
                    "lib/arm64-v8a/libapp.so",
                    "lib/x86_64/libflutter.so",
                ),
                listOf("arm64-v8a"),
            ),
        )
        assertFalse(
            UpdateApkPolicy.hasSupportedFlutterEngine(
                listOf(
                    "lib/arm64-v8a/libflutter.so",
                    "lib/armeabi-v7a/libplugin.so",
                ),
                listOf("arm64-v8a", "armeabi-v7a"),
            ),
        )
        assertFalse(
            UpdateApkPolicy.hasSupportedFlutterEngine(
                listOf("lib/x86_64/libflutter.so"),
                listOf("arm64-v8a"),
            ),
        )
    }

    @Test
    fun backupCryptoValidatesPasswordBoundsNestedJsonAndStrictUtf8() {
        assertThrows(IllegalArgumentException::class.java) {
            BackupCrypto.encrypt("hello", charArrayOf())
        }
        val pw = "valid-pass".toCharArray()
        assertThrows(IllegalArgumentException::class.java) {
            BackupCrypto.decrypt("{\"nested\":{\"a\":1}}", pw)
        }
        assertArrayEquals(CharArray(pw.size) { '\u0000' }, pw)

        val data = "课业备份🙂".toByteArray(Charsets.UTF_8)
        assertEquals("课业备份🙂", BackupCrypto.decodeUtf8(data))
        val read = BackupCrypto.readBounded(ByteArrayInputStream(data))
        assertArrayEquals(data, read)

        assertThrows(CharacterCodingException::class.java) {
            BackupCrypto.decodeUtf8(byteArrayOf(0xFF.toByte(), 0xFE.toByte()))
        }
        val oversized = object : java.io.InputStream() {
            private var remaining = BackupCrypto.MAX_ENVELOPE_BYTES + 1
            override fun read(): Int = if (remaining-- > 0) 'a'.code else -1
            override fun read(b: ByteArray, off: Int, len: Int): Int {
                if (remaining <= 0) return -1
                val n = minOf(len, remaining)
                b.fill('a'.code.toByte(), off, off + n)
                remaining -= n
                return n
            }
        }
        assertThrows(IOException::class.java) {
            BackupCrypto.readBounded(oversized)
        }
    }
}

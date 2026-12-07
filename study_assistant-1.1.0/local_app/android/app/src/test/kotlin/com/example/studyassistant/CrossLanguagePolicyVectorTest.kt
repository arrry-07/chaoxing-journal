package com.example.studyassistant

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.time.Instant
import java.time.LocalDateTime
import java.time.ZoneId

/**
 * Verifies Android Kotlin policy parity against the shared JSON test vectors in
 * `packages/journal_core/test_vectors/`, read directly from both the workspace
 * and the ASCII mirror created by `scripts/run_android_tests.py`.
 */
class CrossLanguagePolicyVectorTest {

    @Test
    fun deadlineQuietHoursVectorsMatchKotlinPolicy() {
        val root = loadVectorObject("deadline_quiet_hours_vectors.json")
        val quietWindowCases = root.objList("quietWindowCases")
        val breakthroughCases = root.objList("breakthroughCases")
        val preNightCases = root.objList("preNightCases")
        val slotPlanningCases = root.objList("slotPlanningCases")

        val total = quietWindowCases.size +
            breakthroughCases.size +
            preNightCases.size +
            slotPlanningCases.size
        assertTrue("Expected >= 30 quiet-hours vectors, got $total", total >= 30)

        for (vector in quietWindowCases) {
            val id = vector.str("id")
            val zone = ZoneId.of(vector.str("zone"))
            val instant = Instant.parse(vector.str("instantUtc"))
            val expectedQuiet = vector.bool("expectedIsQuiet")
            val expectedNextEnd = Instant.parse(vector.str("expectedNextQuietEndUtc"))

            assertEquals(
                "$id: isQuiet",
                expectedQuiet,
                DeadlineQuietHoursPolicy.isQuiet(instant, zone),
            )
            assertEquals(
                "$id: nextQuietEnd",
                expectedNextEnd,
                DeadlineQuietHoursPolicy.nextQuietEnd(instant, zone),
            )
        }

        for (vector in breakthroughCases) {
            val id = vector.str("id")
            val notifyAt = Instant.parse(vector.str("notifyAtUtc"))
            val deadlineAt = Instant.parse(vector.str("deadlineAtUtc"))
            val source = vector.str("source")
            val allow = vector.bool("allowUrgentNightBreakthrough")
            val expected = vector.bool("expectedCanBreakThrough")

            assertEquals(
                "$id: canBreakThroughQuiet",
                expected,
                DeadlineQuietHoursPolicy.canBreakThroughQuiet(
                    notifyAt = notifyAt,
                    deadlineAt = deadlineAt,
                    deadlineSource = source,
                    allowUrgentNightBreakthrough = allow,
                ),
            )
        }

        for (vector in preNightCases) {
            val id = vector.str("id")
            val zone = ZoneId.of(vector.str("zone"))
            val deadlineAt = Instant.parse(vector.str("deadlineAtUtc"))
            val now = Instant.parse(vector.str("nowUtc"))
            val eventKind = vector.str("eventKind")
            val expectedMorningCritical = vector.bool("expectedMorningCritical")
            val expectedPreNight = vector.strOrNull("expectedPreNightUtc")?.let(Instant::parse)
            val expectedPreNightActive = vector.bool("expectedPreNightActive")

            assertEquals(
                "$id: isMorningCritical",
                expectedMorningCritical,
                DeadlineQuietHoursPolicy.isMorningCritical(deadlineAt, zone),
            )
            assertEquals(
                "$id: preNightWarningAt",
                expectedPreNight,
                DeadlineQuietHoursPolicy.preNightWarningAt(
                    deadlineAt = deadlineAt,
                    now = now,
                    eventKind = eventKind,
                    zone = zone,
                ),
            )
            assertEquals(
                "$id: isPreNightMorningCriticalActive",
                expectedPreNightActive,
                DeadlineQuietHoursPolicy.isPreNightMorningCriticalActive(
                    deadlineAt = deadlineAt,
                    now = now,
                    eventKind = eventKind,
                    zone = zone,
                ),
            )
        }

        for (vector in slotPlanningCases) {
            val id = vector.str("id")
            val zone = ZoneId.of(vector.str("zone"))
            val deadlineAt = Instant.parse(vector.str("deadlineAtUtc"))
            val now = Instant.parse(vector.str("nowUtc"))
            val offsets = vector.intList("offsetsMinutes")
            val source = vector.str("source")
            val eventKind = vector.str("eventKind")
            val allow = vector.bool("allowUrgentNightBreakthrough")
            val expectedEarliest = vector.strOrNull("expectedEarliestSlotUtc")?.let(Instant::parse)

            assertEquals(
                "$id: recomputeEarliestSlot",
                expectedEarliest,
                DeadlineQuietHoursPolicy.recomputeEarliestSlot(
                    deadlineAt = deadlineAt,
                    now = now,
                    offsets = offsets,
                    deadlineSource = source,
                    eventKind = eventKind,
                    allowUrgentNightBreakthrough = allow,
                    zone = zone,
                ),
            )
        }
    }

    @Test
    fun daytimeCheckWindowVectorsMatchNativeReminderPolicyAcrossZones() {
        val root = loadVectorObject("daytime_check_window_vectors.json")
        val normalizationCases = root.objList("intervalNormalizationCases")
        val windowCases = root.objList("windowBoundaryCases")
        val nextAfterCases = root.objList("nextAfterExecutionCases")

        val total = normalizationCases.size + windowCases.size + nextAfterCases.size
        assertTrue("Expected >= 30 daytime vectors, got $total", total >= 30)

        for (vector in normalizationCases) {
            val id = vector.str("id")
            val input = vector.int("inputMinutes")
            val expected = vector.int("expectedMinutes")
            assertEquals(
                "$id: normalizeDaytimeIntervalMinutes",
                expected,
                NativeReminderPolicy.normalizeDaytimeIntervalMinutes(input),
            )
        }

        val zones = listOf("UTC", "Asia/Shanghai", "America/Los_Angeles").map(ZoneId::of)
        for (zone in zones) {
            for (vector in windowCases) {
                val id = "${vector.str("id")}@${zone.id}"
                val instant = LocalDateTime.parse(vector.str("localTime")).atZone(zone).toInstant()
                val expectedInWindow = vector.bool("expectedInWindow")
                val expectedNextStart = LocalDateTime
                    .parse(vector.str("expectedNextWindowStartLocal"))
                    .atZone(zone)
                    .toInstant()

                assertEquals(
                    "$id: isInDaytimeWindow",
                    expectedInWindow,
                    NativeReminderPolicy.isInDaytimeWindow(instant, zone),
                )
                assertEquals(
                    "$id: nextWindowStart",
                    expectedNextStart,
                    NativeReminderPolicy.nextWindowStart(instant, zone),
                )
            }

            for (vector in nextAfterCases) {
                val id = "${vector.str("id")}@${zone.id}"
                val actualStart = LocalDateTime
                    .parse(vector.str("actualStartLocal"))
                    .atZone(zone)
                    .toInstant()
                val interval = vector.int("intervalMinutes")
                val expectedNext = LocalDateTime
                    .parse(vector.str("expectedNextLocal"))
                    .atZone(zone)
                    .toInstant()

                assertEquals(
                    "$id: nextDaytimeTargetAfter",
                    expectedNext,
                    NativeReminderPolicy.nextDaytimeTargetAfter(actualStart, interval, zone),
                )
            }
        }
    }

    private fun loadVectorObject(filename: String): Map<String, Any?> {
        val file = locateVectorFile(filename)
        val parsed = MinimalJsonParser(file.readText(Charsets.UTF_8)).parse()
        @Suppress("UNCHECKED_CAST")
        return parsed as Map<String, Any?>
    }

    private fun locateVectorFile(filename: String): File {
        var dir: File? = File(System.getProperty("user.dir") ?: ".").canonicalFile
        repeat(8) {
            val current = dir ?: return@repeat
            val candidates = listOf(
                File(current, "packages/journal_core/test_vectors/$filename"),
                File(current, "study_assistant-1.1.0/packages/journal_core/test_vectors/$filename"),
                File(current, "test_vectors/$filename"),
            )
            for (candidate in candidates) {
                if (candidate.isFile) {
                    return candidate
                }
            }
            dir = current.parentFile
        }
        throw AssertionError(
            "Unable to locate packages/journal_core/test_vectors/$filename " +
                "from user.dir=${System.getProperty("user.dir")}",
        )
    }

    @Suppress("UNCHECKED_CAST")
    private fun Map<String, Any?>.objList(key: String): List<Map<String, Any?>> =
        (this[key] as List<Any?>).map { it as Map<String, Any?> }

    @Suppress("UNCHECKED_CAST")
    private fun Map<String, Any?>.intList(key: String): List<Int> =
        (this[key] as List<Any?>).map { (it as Number).toInt() }

    private fun Map<String, Any?>.str(key: String): String =
        this[key] as String

    private fun Map<String, Any?>.strOrNull(key: String): String? =
        this[key] as String?

    private fun Map<String, Any?>.bool(key: String): Boolean =
        this[key] as Boolean

    private fun Map<String, Any?>.int(key: String): Int =
        (this[key] as Number).toInt()

    /**
     * Dependency-free RFC 8259 JSON parser for pure-JVM Gradle unit tests
     * (avoids Android SDK stubbed org.json and adds zero external dependencies).
     */
    private class MinimalJsonParser(private val text: String) {
        private var pos = 0

        fun parse(): Any? {
            skipWhitespace()
            val value = parseValue()
            skipWhitespace()
            if (pos != text.length) {
                error("Unexpected trailing JSON content at index $pos")
            }
            return value
        }

        private fun parseValue(): Any? {
            skipWhitespace()
            if (pos >= text.length) error("Unexpected end of JSON input")
            return when (text[pos]) {
                '{' -> parseObject()
                '[' -> parseArray()
                '"' -> parseString()
                't' -> consumeLiteral("true", true)
                'f' -> consumeLiteral("false", false)
                'n' -> consumeLiteral("null", null)
                '-', in '0'..'9' -> parseNumber()
                else -> error("Unexpected JSON character '${text[pos]}' at index $pos")
            }
        }

        private fun parseObject(): Map<String, Any?> {
            pos++ // '{'
            skipWhitespace()
            val result = LinkedHashMap<String, Any?>()
            if (pos < text.length && text[pos] == '}') {
                pos++
                return result
            }
            while (true) {
                skipWhitespace()
                val key = parseString()
                skipWhitespace()
                expectChar(':')
                val value = parseValue()
                result[key] = value
                skipWhitespace()
                when (text.getOrNull(pos)) {
                    ',' -> pos++
                    '}' -> {
                        pos++
                        return result
                    }
                    else -> error("Expected ',' or '}' at index $pos")
                }
            }
        }

        private fun parseArray(): List<Any?> {
            pos++ // '['
            skipWhitespace()
            val result = ArrayList<Any?>()
            if (pos < text.length && text[pos] == ']') {
                pos++
                return result
            }
            while (true) {
                result.add(parseValue())
                skipWhitespace()
                when (text.getOrNull(pos)) {
                    ',' -> pos++
                    ']' -> {
                        pos++
                        return result
                    }
                    else -> error("Expected ',' or ']' at index $pos")
                }
            }
        }

        private fun parseString(): String {
            expectChar('"')
            val sb = StringBuilder()
            while (pos < text.length) {
                val ch = text[pos++]
                when (ch) {
                    '"' -> return sb.toString()
                    '\\' -> {
                        if (pos >= text.length) error("Unterminated escape at index $pos")
                        when (val esc = text[pos++]) {
                            '"', '\\', '/' -> sb.append(esc)
                            'b' -> sb.append('\b')
                            'f' -> sb.append('\u000C')
                            'n' -> sb.append('\n')
                            'r' -> sb.append('\r')
                            't' -> sb.append('\t')
                            'u' -> {
                                val hex = text.substring(pos, pos + 4)
                                sb.append(hex.toInt(16).toChar())
                                pos += 4
                            }
                            else -> error("Invalid escape '\\$esc' at index $pos")
                        }
                    }
                    else -> sb.append(ch)
                }
            }
            error("Unterminated JSON string")
        }

        private fun parseNumber(): Number {
            val start = pos
            if (text[pos] == '-') pos++
            while (pos < text.length && text[pos].isDigit()) pos++
            var isFloat = false
            if (pos < text.length && text[pos] == '.') {
                isFloat = true
                pos++
                while (pos < text.length && text[pos].isDigit()) pos++
            }
            if (pos < text.length && (text[pos] == 'e' || text[pos] == 'E')) {
                isFloat = true
                pos++
                if (pos < text.length && (text[pos] == '+' || text[pos] == '-')) pos++
                while (pos < text.length && text[pos].isDigit()) pos++
            }
            val raw = text.substring(start, pos)
            return if (isFloat) raw.toDouble() else raw.toLong()
        }

        private fun consumeLiteral(literal: String, value: Any?): Any? {
            if (!text.startsWith(literal, pos)) {
                error("Expected '$literal' at index $pos")
            }
            pos += literal.length
            return value
        }

        private fun expectChar(expected: Char) {
            if (pos >= text.length || text[pos] != expected) {
                error("Expected '$expected' at index $pos")
            }
            pos++
        }

        private fun skipWhitespace() {
            while (pos < text.length && text[pos] in " \t\r\n") {
                pos++
            }
        }
    }
}

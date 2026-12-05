package com.example.studyassistant

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.abs

class InteractionSoundPolicyTest {
    @Test
    fun presetPcmGeneratesExpectedSampleCountsZeroEdgesAndBoundedPeaks() {
        val expectedCounts = mapOf(
            "tap" to 1_824,
            "pin" to 6_480,
            "unpin" to 6_480,
            "syncDone" to 12_000,
            "complete" to 8_640,
            "clawdJump" to 3_600,
            "clawdCombo2" to 5_280,
            "clawdCombo3" to 7_440,
            "clawdPet" to 7_200,
            "clawdGrab" to 4_080,
            "clawdLand" to 3_360,
            "clawdCheer" to 10_080,
            "clawdSyncTick" to 1_344,
        )
        assertEquals(expectedCounts.keys.toList(), InteractionSoundPolicy.PRESET_KINDS)

        for ((kind, count) in expectedCounts) {
            val pcm = InteractionSoundPolicy.presetPcm(kind)!!
            assertEquals("sample count for $kind", count, pcm.size)
            assertEquals("zero-cross start for $kind", 0, pcm.first().toInt())
            assertEquals("zero-cross end for $kind", 0, pcm.last().toInt())
            val maxAmplitude = pcm.maxOf { abs(it.toInt()) }
            if (kind == "clawdSyncTick") {
                assertTrue("soft audible signal for $kind", maxAmplitude in 2_500..5_000)
            } else {
                assertTrue("audible signal for $kind", maxAmplitude > 5_000)
                assertTrue("bounded peak for $kind", maxAmplitude <= 9_200)
            }
        }

        assertNull(InteractionSoundPolicy.presetPcm("unknown"))
        assertEquals(0, InteractionSoundPolicy.tone(0, 440.0, 440.0, 10.0, 0.25).size)
        assertEquals(0, InteractionSoundPolicy.tone(-5, 440.0, 440.0, 10.0, 0.25).size)
        assertEquals(0, InteractionSoundPolicy.chipNote(0, 440.0, 880.0, 0.24).size)
        assertEquals(0, InteractionSoundPolicy.chipNote(-5, 440.0, 880.0, 0.24).size)
    }

    @Test
    fun wavEncodesValidLittleEndian48kMono16BitPcmHeaderAndPayload() {
        val pcm = shortArrayOf(0, 1234, -5678, 32767, -32768)
        val wav = InteractionSoundPolicy.wav(pcm)

        assertEquals(44 + pcm.size * 2, wav.size)
        assertEquals("RIFF", String(wav.copyOfRange(0, 4), Charsets.US_ASCII))
        assertEquals("WAVEfmt ", String(wav.copyOfRange(8, 16), Charsets.US_ASCII))
        assertEquals("data", String(wav.copyOfRange(36, 40), Charsets.US_ASCII))

        val buf = ByteBuffer.wrap(wav).order(ByteOrder.LITTLE_ENDIAN)
        assertEquals(36 + pcm.size * 2, buf.getInt(4))
        assertEquals(16, buf.getInt(16)) // PCM subchunk size
        assertEquals(1.toShort(), buf.getShort(20)) // PCM format
        assertEquals(1.toShort(), buf.getShort(22)) // Mono
        assertEquals(48_000, buf.getInt(24))
        assertEquals(96_000, buf.getInt(28)) // Byte rate
        assertEquals(2.toShort(), buf.getShort(32)) // Block align
        assertEquals(16.toShort(), buf.getShort(34)) // Bits per sample
        assertEquals(pcm.size * 2, buf.getInt(40))

        val decoded = ShortArray(pcm.size) { buf.getShort(44 + it * 2) }
        assertArrayEquals(pcm, decoded)
    }

    @Test
    fun shouldPlayRequiresUnmutedPositiveStreamVolumeAndLoadedSoundId() {
        assertFalse(InteractionSoundPolicy.shouldPlay(false, 10, false, 1, setOf(1)))
        assertFalse(InteractionSoundPolicy.shouldPlay(true, 0, false, 1, setOf(1)))
        assertFalse(InteractionSoundPolicy.shouldPlay(true, -1, false, 1, setOf(1)))
        assertFalse(InteractionSoundPolicy.shouldPlay(true, 5, true, 1, setOf(1)))
        assertFalse(InteractionSoundPolicy.shouldPlay(true, 5, false, null, setOf(1)))
        assertFalse(InteractionSoundPolicy.shouldPlay(true, 5, false, 2, setOf(1)))
        assertTrue(InteractionSoundPolicy.shouldPlay(true, 5, false, 1, setOf(1)))
        // Silent/vibrate ringer modes and call/ringtone audio modes must suppress sound.
        assertFalse(InteractionSoundPolicy.shouldPlay(true, 5, false, 1, setOf(1), ringerMode = 0))
        assertFalse(InteractionSoundPolicy.shouldPlay(true, 5, false, 1, setOf(1), ringerMode = 1))
        assertFalse(
            InteractionSoundPolicy.shouldPlay(
                true, 5, false, 1, setOf(1),
                audioMode = InteractionSoundPolicy.AUDIO_MODE_RINGTONE,
            ),
        )
        assertFalse(
            InteractionSoundPolicy.shouldPlay(
                true, 5, false, 1, setOf(1),
                audioMode = InteractionSoundPolicy.AUDIO_MODE_IN_CALL,
            ),
        )
        assertFalse(
            InteractionSoundPolicy.shouldPlay(
                true, 5, false, 1, setOf(1),
                audioMode = InteractionSoundPolicy.AUDIO_MODE_IN_COMMUNICATION,
            ),
        )
        // Do Not Disturb (priority / none / alarms) must suppress interaction sound.
        assertFalse(
            InteractionSoundPolicy.shouldPlay(
                true, 5, false, 1, setOf(1),
                interruptionFilter = InteractionSoundPolicy.INTERRUPTION_FILTER_PRIORITY,
            ),
        )
        assertFalse(
            InteractionSoundPolicy.shouldPlay(
                true, 5, false, 1, setOf(1),
                interruptionFilter = InteractionSoundPolicy.INTERRUPTION_FILTER_NONE,
            ),
        )
        assertFalse(
            InteractionSoundPolicy.shouldPlay(
                true, 5, false, 1, setOf(1),
                interruptionFilter = InteractionSoundPolicy.INTERRUPTION_FILTER_ALARMS,
            ),
        )
        assertTrue(
            InteractionSoundPolicy.shouldPlay(
                true, 5, false, 1, setOf(1),
                interruptionFilter = InteractionSoundPolicy.INTERRUPTION_FILTER_UNKNOWN,
            ),
        )
    }

    @Test
    fun vibrationSpecAndAmplitudeControlMatchAllSupportedKinds() {
        assertTrue(InteractionSoundPolicy.shouldVibrate(hasVibrator = true, systemHapticEnabled = true))
        assertFalse(InteractionSoundPolicy.shouldVibrate(hasVibrator = false, systemHapticEnabled = true))
        assertFalse(InteractionSoundPolicy.shouldVibrate(hasVibrator = true, systemHapticEnabled = false))

        assertEquals(InteractionSoundPolicy.HapticPreset.TICK, InteractionSoundPolicy.predefinedHapticPreset("tap"))
        assertEquals(InteractionSoundPolicy.HapticPreset.CLICK, InteractionSoundPolicy.predefinedHapticPreset("swipeThreshold"))
        assertEquals(InteractionSoundPolicy.HapticPreset.CLICK, InteractionSoundPolicy.predefinedHapticPreset("pin"))
        assertEquals(InteractionSoundPolicy.HapticPreset.HEAVY_CLICK, InteractionSoundPolicy.predefinedHapticPreset("complete"))
        assertEquals(InteractionSoundPolicy.HapticPreset.DOUBLE_CLICK, InteractionSoundPolicy.predefinedHapticPreset("syncDone"))
        assertNull(InteractionSoundPolicy.predefinedHapticPreset("clawdSyncTick"))

        assertEquals(
            InteractionSoundPolicy.VibrationSpec.OneShot(12L, 72),
            InteractionSoundPolicy.vibrationSpec("tap"),
        )
        assertEquals(
            InteractionSoundPolicy.VibrationSpec.OneShot(20L, 135),
            InteractionSoundPolicy.vibrationSpec("swipeThreshold"),
        )
        assertEquals(
            InteractionSoundPolicy.VibrationSpec.OneShot(20L, 135),
            InteractionSoundPolicy.vibrationSpec("pin"),
        )
        assertEquals(
            InteractionSoundPolicy.VibrationSpec.OneShot(20L, 135),
            InteractionSoundPolicy.vibrationSpec("unpin"),
        )
        assertEquals(
            InteractionSoundPolicy.VibrationSpec.OneShot(28L, 165),
            InteractionSoundPolicy.vibrationSpec("complete"),
        )
        assertEquals(
            InteractionSoundPolicy.VibrationSpec.Waveform(longArrayOf(0, 18, 45, 22), -1),
            InteractionSoundPolicy.vibrationSpec("syncDone"),
        )
        assertEquals(
            InteractionSoundPolicy.VibrationSpec.OneShot(14L, 90),
            InteractionSoundPolicy.vibrationSpec("clawdJump"),
        )
        assertEquals(
            InteractionSoundPolicy.VibrationSpec.OneShot(18L, 120),
            InteractionSoundPolicy.vibrationSpec("clawdCombo2"),
        )
        assertEquals(
            InteractionSoundPolicy.VibrationSpec.Waveform(longArrayOf(0, 16, 35, 20), -1),
            InteractionSoundPolicy.vibrationSpec("clawdCombo3"),
        )
        assertEquals(
            InteractionSoundPolicy.VibrationSpec.OneShot(16L, 84),
            InteractionSoundPolicy.vibrationSpec("clawdPet"),
        )
        assertEquals(
            InteractionSoundPolicy.VibrationSpec.OneShot(20L, 130),
            InteractionSoundPolicy.vibrationSpec("clawdGrab"),
        )
        assertEquals(
            InteractionSoundPolicy.VibrationSpec.OneShot(22L, 140),
            InteractionSoundPolicy.vibrationSpec("clawdLand"),
        )
        assertEquals(
            InteractionSoundPolicy.VibrationSpec.OneShot(26L, 155),
            InteractionSoundPolicy.vibrationSpec("clawdCheer"),
        )
        assertNull(InteractionSoundPolicy.vibrationSpec("clawdSyncTick"))
        assertNull(InteractionSoundPolicy.vibrationSpec("unknown"))
        assertNull(InteractionSoundPolicy.vibrationSpec(null))

        assertEquals(0.36f, InteractionSoundPolicy.playVolume("tap"), 0.0001f)
        assertEquals(0.44f, InteractionSoundPolicy.playVolume("clawdJump"), 0.0001f)
        assertEquals(0.44f, InteractionSoundPolicy.playVolume("clawdCheer"), 0.0001f)
        assertEquals(0.22f, InteractionSoundPolicy.playVolume("clawdSyncTick"), 0.0001f)
        assertEquals(0.50f, InteractionSoundPolicy.playVolume("complete"), 0.0001f)

        assertEquals(72, InteractionSoundPolicy.effectiveAmplitude(72, true, -1))
        assertEquals(-1, InteractionSoundPolicy.effectiveAmplitude(72, false, -1))
    }
}

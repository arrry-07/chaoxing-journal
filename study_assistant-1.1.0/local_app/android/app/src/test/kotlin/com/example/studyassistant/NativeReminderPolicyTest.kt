package com.example.studyassistant

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.time.Instant
import java.time.ZoneId
import java.time.ZonedDateTime

class NativeReminderPolicyTest {
    @Test
    fun daytimePollIntervalsNormalizeOldAndInvalidValues() {
        val intervals = mapOf(60 to 60, 120 to 60, 240 to 240, 360 to 240, 0 to 240, -1 to 240)
        intervals.forEach { (saved, expected) ->
            assertEquals(expected, NativeReminderPolicy.normalizeDaytimeIntervalMinutes(saved))
        }
    }

    @Test
    fun daytimePollJitterIsStablePerMinuteAndSpreadsAccounts() {
        val target = Instant.parse("2026-11-29T04:00:00Z").toEpochMilli()
        val delays = (1..24).map { number ->
            val account = "account-$number"
            val delay = daytimeJitterMillis(account, target)
            assertTrue(delay in 0L..300_000L)
            assertEquals(delay, daytimeJitterMillis(account, target + 59_999L))
            delay
        }
        assertTrue(delays.distinct().size > 1)
        assertTrue((0..12).map { minute ->
            daytimeJitterMillis("account-1", target + minute * 60_000L)
        }.distinct().size > 1)
    }

    @Test
    fun daytimePollSchedulingKeepsJitterInsideTheLocalWindow() {
        val zone = ZoneId.of("Asia/Shanghai")
        val noon = Instant.parse("2026-11-29T04:00:00Z").toEpochMilli()
        val midnight = Instant.parse("2026-11-29T16:00:00Z").toEpochMilli()
        assertEquals(
            noon + daytimeJitterMillis("account-1", noon),
            daytimeScheduledAt("account-1", noon, zone),
        )
        assertEquals(midnight - 1, daytimeScheduledAt("account-1", midnight - 1, zone))
        val nextMorning = Instant.parse("2026-11-30T00:00:00Z").toEpochMilli()
        assertEquals(
            nextMorning + daytimeJitterMillis("account-1", nextMorning),
            daytimeScheduledAt("account-1", midnight, zone),
        )
    }

    private val zone = ZoneId.of("Asia/Shanghai")

    @Test
    fun windowUsesInclusiveEightAndExclusiveMidnight() {
        assertFalse(NativeReminderPolicy.isInDaytimeWindow(
            ZonedDateTime.of(2026, 11, 11, 7, 59, 59, 0, zone).toInstant(),
            zone,
        ))
        assertTrue(NativeReminderPolicy.isInDaytimeWindow(
            ZonedDateTime.of(2026, 11, 11, 8, 0, 0, 0, zone).toInstant(),
            zone,
        ))
        assertTrue(NativeReminderPolicy.isInDaytimeWindow(
            ZonedDateTime.of(2026, 11, 11, 23, 59, 59, 0, zone).toInstant(),
            zone,
        ))
        assertFalse(NativeReminderPolicy.isInDaytimeWindow(
            ZonedDateTime.of(2026, 11, 12, 0, 0, 0, 0, zone).toInstant(),
            zone,
        ))
    }

    @Test
    fun zoneDeterminesWhetherTheSameInstantIsInTheDaytimeWindow() {
        val utc = ZoneId.of("UTC")
        val beforeEight = Instant.parse("2026-11-10T23:59:00Z")
        val atEight = Instant.parse("2026-11-11T00:00:00Z")
        val lateEvening = Instant.parse("2026-11-11T15:59:00Z")

        assertFalse(NativeReminderPolicy.isInDaytimeWindow(beforeEight, zone))
        assertTrue(NativeReminderPolicy.isInDaytimeWindow(beforeEight, utc))
        assertTrue(NativeReminderPolicy.isInDaytimeWindow(atEight, zone))
        assertFalse(NativeReminderPolicy.isInDaytimeWindow(atEight, utc))
        assertTrue(NativeReminderPolicy.isInDaytimeWindow(lateEvening, zone))
    }

    @Test
    fun earlyAlarmMovesToEightOnTheSameLocalDate() {
        val input = ZonedDateTime.of(2026, 11, 12, 3, 15, 0, 0, zone).toInstant()
        val result = NativeReminderPolicy.moveToDaytime(input, zone)
        assertEquals(
            ZonedDateTime.of(2026, 11, 12, 8, 0, 0, 0, zone).toInstant(),
            result,
        )
    }

    @Test
    fun daytimeAlarmIsUnchanged() {
        val input = ZonedDateTime.of(2026, 11, 12, 8, 30, 0, 0, zone).toInstant()
        assertEquals(input, NativeReminderPolicy.moveToDaytime(input, zone))
    }

    @Test
    fun nextWindowStartHandlesBeforeAndAfterEight() {
        assertEquals(
            ZonedDateTime.of(2026, 11, 11, 8, 0, 0, 0, zone).toInstant(),
            NativeReminderPolicy.nextWindowStart(
                ZonedDateTime.of(2026, 11, 11, 3, 0, 0, 0, zone).toInstant(),
                zone,
            ),
        )
        assertEquals(
            ZonedDateTime.of(2026, 11, 12, 8, 0, 0, 0, zone).toInstant(),
            NativeReminderPolicy.nextWindowStart(
                Instant.parse("2026-11-11T15:00:00Z"),
                zone,
            ),
        )
    }

    @Test
    fun notificationSignalAtNightWaitsForNextDaytimeWindow() {
        val now = ZonedDateTime.of(2026, 11, 12, 3, 0, 0, 0, zone).toInstant()
        val cooldown = now.plusSeconds(5 * 60)

        assertEquals(
            ZonedDateTime.of(2026, 11, 12, 8, 0, 0, 0, zone).toInstant(),
            NativeReminderPolicy.notificationTargetAt(now, cooldown, zone),
        )
    }

    @Test
    fun notificationSignalPastMidnightWaitsForFollowingWindow() {
        val now = ZonedDateTime.of(2026, 11, 11, 23, 59, 0, 0, zone).toInstant()
        val cooldown = now.plusSeconds(2 * 60)

        assertEquals(
            ZonedDateTime.of(2026, 11, 12, 8, 0, 0, 0, zone).toInstant(),
            NativeReminderPolicy.notificationTargetAt(now, cooldown, zone),
        )
    }

    @Test
    fun daytimeNotificationSignalKeepsMergeDelay() {
        val now = ZonedDateTime.of(2026, 11, 12, 14, 0, 0, 0, zone).toInstant()
        val cooldown = now.plusSeconds(60)

        assertEquals(
            now.plusSeconds(60),
            NativeReminderPolicy.notificationTargetAt(now, cooldown, zone),
        )
    }

    @Test
    fun notificationIdentityIsStableAndAppScoped() {
        assertEquals(
            NativeReminderPolicy.notificationId("account|assignment|new"),
            NativeReminderPolicy.notificationId("account|assignment|new"),
        )
        assertTrue(
            NativeReminderPolicy.notificationId("account|assignment|new") >=
                1_100_000_000,
        )
    }

    @Test
    fun quietHoursExactBoundariesAcrossUtcShanghaiAndLosAngelesDst() {
        for (zoneId in listOf("UTC", "Asia/Shanghai", "America/Los_Angeles")) {
            val z = ZoneId.of(zoneId)
            for (date in listOf(
                java.time.LocalDate.of(2026, 3, 8),
                java.time.LocalDate.of(2026, 11, 1),
            )) {
                assertFalse(
                    DeadlineQuietHoursPolicy.isQuiet(
                        ZonedDateTime.of(date.year, date.monthValue, date.dayOfMonth, 23, 29, 0, 0, z).toInstant(),
                        z,
                    ),
                )
                assertTrue(
                    DeadlineQuietHoursPolicy.isQuiet(
                        ZonedDateTime.of(date.year, date.monthValue, date.dayOfMonth, 23, 30, 0, 0, z).toInstant(),
                        z,
                    ),
                )
                assertTrue(
                    DeadlineQuietHoursPolicy.isQuiet(
                        ZonedDateTime.of(date.year, date.monthValue, date.dayOfMonth, 7, 29, 0, 0, z).toInstant(),
                        z,
                    ),
                )
                assertFalse(
                    DeadlineQuietHoursPolicy.isQuiet(
                        ZonedDateTime.of(date.year, date.monthValue, date.dayOfMonth, 7, 30, 0, 0, z).toInstant(),
                        z,
                    ),
                )
                assertEquals(
                    ZonedDateTime.of(date.plusDays(1), java.time.LocalTime.of(7, 30), z).toInstant(),
                    DeadlineQuietHoursPolicy.nextQuietEnd(
                        ZonedDateTime.of(date, java.time.LocalTime.of(23, 30), z).toInstant(),
                        z,
                    ),
                )
                assertEquals(
                    ZonedDateTime.of(date, java.time.LocalTime.of(7, 30), z).toInstant(),
                    DeadlineQuietHoursPolicy.nextQuietEnd(
                        ZonedDateTime.of(date, java.time.LocalTime.of(7, 29), z).toInstant(),
                        z,
                    ),
                )
            }
        }
    }

    @Test
    fun deadlineDeliveryReCheckSuppressesLateQuietBlocksUnknownAndHonorsBreakthrough() {
        val shanghai = ZoneId.of("Asia/Shanghai")
        val deadline = ZonedDateTime.of(2026, 11, 21, 0, 30, 0, 0, shanghai).toInstant()
        val quietNow = ZonedDateTime.of(2026, 11, 21, 0, 0, 0, 0, shanghai).toInstant()
        val lateScheduledDaytime = ZonedDateTime.of(2026, 11, 20, 22, 30, 0, 0, shanghai).toInstant()

        assertEquals(
            DeadlineQuietHoursPolicy.DeliveryDecision.BLOCK_MISSING_SOURCE,
            DeadlineQuietHoursPolicy.evaluateDeadlineDelivery(
                now = quietNow,
                scheduledNotifyAt = quietNow,
                deadlineAt = deadline,
                deadlineSource = "unknown",
                allowUrgentNightBreakthrough = true,
                zone = shanghai,
            ).decision,
        )

        assertEquals(
            DeadlineQuietHoursPolicy.DeliveryDecision.SUPPRESS_LATE_QUIET,
            DeadlineQuietHoursPolicy.evaluateDeadlineDelivery(
                now = quietNow,
                scheduledNotifyAt = lateScheduledDaytime,
                deadlineAt = deadline,
                deadlineSource = "official",
                allowUrgentNightBreakthrough = false,
                zone = shanghai,
            ).decision,
        )

        assertEquals(
            DeadlineQuietHoursPolicy.DeliveryDecision.DELIVER,
            DeadlineQuietHoursPolicy.evaluateDeadlineDelivery(
                now = quietNow,
                scheduledNotifyAt = lateScheduledDaytime,
                deadlineAt = deadline,
                deadlineSource = "manual",
                allowUrgentNightBreakthrough = true,
                zone = shanghai,
            ).decision,
        )

        val quietNotify = ZonedDateTime.of(2026, 11, 20, 23, 34, 0, 0, shanghai)
        assertTrue(
            DeadlineQuietHoursPolicy.canBreakThroughQuiet(
                notifyAt = quietNotify.toInstant(),
                deadlineAt = quietNotify.plusMinutes(60).toInstant(),
                deadlineSource = "official",
                allowUrgentNightBreakthrough = true,
            ),
        )
        assertFalse(
            DeadlineQuietHoursPolicy.canBreakThroughQuiet(
                notifyAt = quietNotify.toInstant(),
                deadlineAt = quietNotify.plusMinutes(61).toInstant(),
                deadlineSource = "official",
                allowUrgentNightBreakthrough = true,
            ),
        )

        val quietScheduled = ZonedDateTime.of(2026, 11, 21, 2, 0, 0, 0, shanghai).toInstant()
        val noonDeadline = ZonedDateTime.of(2026, 11, 21, 12, 0, 0, 0, shanghai).toInstant()
        val deferred = DeadlineQuietHoursPolicy.evaluateDeadlineDelivery(
            now = quietScheduled,
            scheduledNotifyAt = quietScheduled,
            deadlineAt = noonDeadline,
            deadlineSource = "official",
            allowUrgentNightBreakthrough = false,
            zone = shanghai,
        )
        assertEquals(DeadlineQuietHoursPolicy.DeliveryDecision.DEFER_TO_QUIET_END, deferred.decision)
        assertEquals(
            ZonedDateTime.of(2026, 11, 21, 7, 30, 0, 0, shanghai).toInstant(),
            deferred.deferredAt,
        )
    }

    @Test
    fun recomputeForTimezoneChangeAppliesQuietShiftAndPreNight() {
        val la = ZoneId.of("America/Los_Angeles")
        val now = ZonedDateTime.of(2026, 11, 1, 18, 0, 0, 0, la).toInstant()
        val earlyNextDay = ZonedDateTime.of(2026, 11, 2, 1, 0, 0, 0, la).toInstant()

        val earliest = DeadlineQuietHoursPolicy.recomputeEarliestSlot(
            deadlineAt = earlyNextDay,
            now = now,
            offsets = listOf(30),
            deadlineSource = "official",
            eventKind = "deadline",
            allowUrgentNightBreakthrough = false,
            zone = la,
        )
        assertEquals(
            ZonedDateTime.of(2026, 11, 1, 22, 30, 0, 0, la).toInstant(),
            earliest,
        )
    }

    @Test
    fun morningCriticalWindowTriggersSinglePreNightAndFormatsText() {
        val shanghai = ZoneId.of("Asia/Shanghai")
        val la = ZoneId.of("America/Los_Angeles")
        val now = ZonedDateTime.of(2026, 11, 1, 18, 0, 0, 0, la).toInstant()

        for ((hour, minute) in listOf(0 to 0, 7 to 30, 8 to 30, 9 to 59)) {
            val deadline = ZonedDateTime.of(2026, 11, 2, hour, minute, 0, 0, la).toInstant()
            assertTrue(DeadlineQuietHoursPolicy.isMorningCritical(deadline, la))
            assertEquals(
                ZonedDateTime.of(2026, 11, 1, 22, 30, 0, 0, la).toInstant(),
                DeadlineQuietHoursPolicy.preNightWarningAt(deadline, now, "deadline", la),
            )
            assertEquals(
                ZonedDateTime.of(2026, 11, 1, 22, 30, 0, 0, la).toInstant(),
                DeadlineQuietHoursPolicy.recomputeEarliestSlot(
                    deadlineAt = deadline,
                    now = now,
                    offsets = listOf(30),
                    deadlineSource = "official",
                    eventKind = "deadline",
                    allowUrgentNightBreakthrough = false,
                    zone = la,
                ),
            )
        }

        val tenAm = ZonedDateTime.of(2026, 11, 2, 10, 0, 0, 0, la).toInstant()
        assertFalse(DeadlineQuietHoursPolicy.isMorningCritical(tenAm, la))
        assertNull(DeadlineQuietHoursPolicy.preNightWarningAt(tenAm, now, "deadline", la))
        assertNull(
            DeadlineQuietHoursPolicy.preNightWarningAt(
                ZonedDateTime.of(2026, 11, 2, 8, 30, 0, 0, la).toInstant(),
                now,
                "examStart",
                la,
            ),
        )

        val preNightNow = ZonedDateTime.of(2026, 11, 20, 22, 30, 0, 0, shanghai).toInstant()
        val due0830 = ZonedDateTime.of(2026, 11, 21, 8, 30, 0, 0, shanghai).toInstant()
        val due0015 = ZonedDateTime.of(2026, 11, 21, 0, 15, 0, 0, shanghai).toInstant()
        assertEquals(
            "明早 08:30 截止",
            AssignmentNotificationPublisher.formatDeadlineStatusText(due0830, preNightNow, "deadline", shanghai),
        )
        assertEquals(
            "明早 00:15 截止",
            AssignmentNotificationPublisher.formatDeadlineStatusText(due0015, preNightNow, "deadline", shanghai),
        )
        assertEquals(
            "还剩 10 小时开考",
            AssignmentNotificationPublisher.formatDeadlineStatusText(due0830, preNightNow, "examStart", shanghai),
        )
        assertEquals(
            "还剩 10 小时 1 分钟截止",
            AssignmentNotificationPublisher.formatDeadlineStatusText(
                due0830,
                ZonedDateTime.of(2026, 11, 20, 22, 30, 0, 0, shanghai).minusMinutes(1).toInstant(),
                "deadline",
                shanghai,
            ),
        )
    }

    @Test
    fun timezoneRecomputePreservesNormalTierAndDeduplicatesPreNightForMorningCritical() {
        val shanghai = ZoneId.of("Asia/Shanghai")
        val tokyo = ZoneId.of("Asia/Tokyo")
        val now = ZonedDateTime.of(2026, 11, 20, 18, 0, 0, 0, shanghai).toInstant()
        val deadline = ZonedDateTime.of(2026, 11, 21, 8, 30, 0, 0, shanghai).toInstant()
        val preNightShanghai = ZonedDateTime.of(2026, 11, 20, 22, 30, 0, 0, shanghai).toInstant()
        val sixtyBefore = ZonedDateTime.of(2026, 11, 21, 7, 30, 0, 0, shanghai).toInstant()

        val persistedGroup = listOf(
            DeadlineQuietHoursPolicy.ReschedulableEvent(
                eventId = "acc|w1|deadline:${deadline.toEpochMilli()}|600",
                notifyAt = preNightShanghai,
                deadlineAt = deadline,
                offsets = listOf(600),
                deadlineSource = "official",
                eventKind = "deadline",
                slotKind = "offsetAndPreNight",
            ),
            DeadlineQuietHoursPolicy.ReschedulableEvent(
                eventId = "acc|w1|deadline:${deadline.toEpochMilli()}|60",
                notifyAt = sixtyBefore,
                deadlineAt = deadline,
                offsets = listOf(60),
                deadlineSource = "official",
                eventKind = "deadline",
                slotKind = "offset",
            ),
        )

        val sameZoneActions = DeadlineQuietHoursPolicy.recomputeGroupSlots(
            events = persistedGroup,
            now = now,
            allowUrgentNightBreakthrough = false,
            zone = shanghai,
        ).associateBy { it.eventId }

        assertEquals(preNightShanghai, sameZoneActions["acc|w1|deadline:${deadline.toEpochMilli()}|600"]?.notifyAt)
        assertEquals(sixtyBefore, sameZoneActions["acc|w1|deadline:${deadline.toEpochMilli()}|60"]?.notifyAt)
        assertEquals(2, sameZoneActions.values.mapNotNull { it.notifyAt }.distinct().size)

        val tokyoActions = DeadlineQuietHoursPolicy.recomputeGroupSlots(
            events = persistedGroup,
            now = now,
            allowUrgentNightBreakthrough = false,
            zone = tokyo,
        ).associateBy { it.eventId }

        val preNightTokyo = ZonedDateTime.of(2026, 11, 20, 22, 30, 0, 0, tokyo).toInstant()
        assertEquals(preNightTokyo, tokyoActions["acc|w1|deadline:${deadline.toEpochMilli()}|600"]?.notifyAt)
        assertEquals(sixtyBefore, tokyoActions["acc|w1|deadline:${deadline.toEpochMilli()}|60"]?.notifyAt)
        assertEquals(2, tokyoActions.values.mapNotNull { it.notifyAt }.distinct().size)

        // Second consecutive switch Tokyo -> UTC must preserve preNight identity
        // instead of falling back to the stored 600-minute offset (14:30 UTC).
        val utc = ZoneId.of("UTC")
        val afterFirstShift = listOf(
            DeadlineQuietHoursPolicy.ReschedulableEvent(
                eventId = "acc|w1|deadline:${deadline.toEpochMilli()}|600",
                notifyAt = preNightTokyo,
                deadlineAt = deadline,
                offsets = listOf(600),
                deadlineSource = "official",
                eventKind = "deadline",
                slotKind = "preNight",
            ),
            DeadlineQuietHoursPolicy.ReschedulableEvent(
                eventId = "acc|w1|deadline:${deadline.toEpochMilli()}|60",
                notifyAt = sixtyBefore,
                deadlineAt = deadline,
                offsets = listOf(60),
                deadlineSource = "official",
                eventKind = "deadline",
                slotKind = "offset",
            ),
        )
        val utcActions = DeadlineQuietHoursPolicy.recomputeGroupSlots(
            events = afterFirstShift,
            now = now,
            allowUrgentNightBreakthrough = false,
            zone = utc,
        ).associateBy { it.eventId }

        val preNightUtc = ZonedDateTime.of(2026, 11, 20, 22, 30, 0, 0, utc).toInstant()
        assertEquals(preNightUtc, utcActions["acc|w1|deadline:${deadline.toEpochMilli()}|600"]?.notifyAt)
        assertNull(utcActions["acc|w1|deadline:${deadline.toEpochMilli()}|60"]?.notifyAt)
    }

    @Test
    fun timezoneRecomputeDeduplicatesCollidingRegularOffsetsAndPreservesSingleQuietShift() {
        val shanghai = ZoneId.of("Asia/Shanghai")
        val la = ZoneId.of("America/Los_Angeles")
        val now = ZonedDateTime.of(2026, 11, 20, 18, 0, 0, 0, shanghai).toInstant()
        val deadline = ZonedDateTime.of(2026, 11, 21, 9, 0, 0, 0, shanghai).toInstant()
        val quietEnd = ZonedDateTime.of(2026, 11, 21, 7, 30, 0, 0, shanghai).toInstant()

        // Single regular offset [180] in quiet hours shifts to 07:30 instead of being swallowed by 22:30.
        val singleShift = DeadlineQuietHoursPolicy.recomputeGroupSlots(
            events = listOf(
                DeadlineQuietHoursPolicy.ReschedulableEvent(
                    eventId = "acc|w2|deadline:${deadline.toEpochMilli()}|180",
                    notifyAt = deadline.minusSeconds(180 * 60L),
                    deadlineAt = deadline,
                    offsets = listOf(180),
                    deadlineSource = "official",
                    eventKind = "deadline",
                ),
            ),
            now = now,
            allowUrgentNightBreakthrough = false,
            zone = shanghai,
        )
        assertEquals(listOf(quietEnd), singleShift.map { it.notifyAt })

        // Two regular events from LA collapsing onto 07:30 in Shanghai keep only one 07:30 alarm.
        val deadline0830 = ZonedDateTime.of(2026, 11, 21, 8, 30, 0, 0, shanghai).toInstant()
        val collapsed = DeadlineQuietHoursPolicy.recomputeGroupSlots(
            events = listOf(
                DeadlineQuietHoursPolicy.ReschedulableEvent(
                    eventId = "acc|w3|deadline:${deadline0830.toEpochMilli()}|180",
                    notifyAt = deadline0830.minusSeconds(180 * 60L).atZone(la).toInstant(),
                    deadlineAt = deadline0830,
                    offsets = listOf(180),
                    deadlineSource = "official",
                    eventKind = "deadline",
                ),
                DeadlineQuietHoursPolicy.ReschedulableEvent(
                    eventId = "acc|w3|deadline:${deadline0830.toEpochMilli()}|60",
                    notifyAt = quietEnd,
                    deadlineAt = deadline0830,
                    offsets = listOf(60),
                    deadlineSource = "official",
                    eventKind = "deadline",
                ),
            ),
            now = now,
            allowUrgentNightBreakthrough = false,
            zone = shanghai,
        )
        assertEquals(listOf(quietEnd), collapsed.mapNotNull { it.notifyAt })
        assertEquals(1, collapsed.count { it.notifyAt == null })
    }

    @Test
    fun syntheticAndCollidingPreNightSlotsRetainIdentityAcrossConsecutiveTimezoneShifts() {
        val shanghai = ZoneId.of("Asia/Shanghai")
        val tokyo = ZoneId.of("Asia/Tokyo")
        val bangkok = ZoneId.of("Asia/Bangkok")
        val now = ZonedDateTime.of(2026, 11, 20, 18, 0, 0, 0, shanghai).toInstant()

        // 1. Legacy v10 synthetic 06:15 [465] inferred at upgrade -> shifts Shanghai -> Tokyo -> Bangkok.
        val due0615 = ZonedDateTime.of(2026, 11, 21, 6, 15, 0, 0, shanghai).toInstant()
        val preNight0615 = ZonedDateTime.of(2026, 11, 20, 22, 30, 0, 0, shanghai).toInstant()
        val upgraded0615SlotKind = DeadlineQuietHoursPolicy.inferLegacySlotKind(
            eventKind = "deadline",
            notifyAt = preNight0615,
            deadlineAt = due0615,
            offsets = listOf(465),
            zone = tokyo,
        )
        assertEquals("preNight", upgraded0615SlotKind)
        val tokyoAction = DeadlineQuietHoursPolicy.recomputeGroupSlots(
            events = listOf(
                DeadlineQuietHoursPolicy.ReschedulableEvent(
                    eventId = "acc|w4|deadline:${due0615.toEpochMilli()}|465",
                    notifyAt = preNight0615,
                    deadlineAt = due0615,
                    offsets = listOf(465),
                    deadlineSource = "official",
                    eventKind = "deadline",
                    slotKind = upgraded0615SlotKind,
                ),
            ),
            now = now,
            allowUrgentNightBreakthrough = false,
            zone = tokyo,
        ).single()
        val expectedTokyo = ZonedDateTime.of(2026, 11, 20, 22, 30, 0, 0, tokyo).toInstant()
        assertEquals(expectedTokyo, tokyoAction.notifyAt)
        assertEquals("preNight", tokyoAction.slotKind)

        val bangkokAction = DeadlineQuietHoursPolicy.recomputeGroupSlots(
            events = listOf(
                DeadlineQuietHoursPolicy.ReschedulableEvent(
                    eventId = tokyoAction.eventId,
                    notifyAt = tokyoAction.notifyAt!!,
                    deadlineAt = due0615,
                    offsets = listOf(465),
                    deadlineSource = "official",
                    eventKind = "deadline",
                    slotKind = tokyoAction.slotKind,
                ),
            ),
            now = now,
            allowUrgentNightBreakthrough = false,
            zone = bangkok,
        ).single()
        val expectedBangkok = ZonedDateTime.of(2026, 11, 20, 22, 30, 0, 0, bangkok).toInstant()
        assertEquals(expectedBangkok, bangkokAction.notifyAt)
        assertEquals("preNight", bangkokAction.slotKind)

        // 2. Coinciding [600, 30] row saved with slotKind='offsetAndPreNight'
        // keeps 22:30 in Bangkok AND falls back to regular 600m (07:30) in Sydney.
        val due0830 = ZonedDateTime.of(2026, 11, 21, 8, 30, 0, 0, shanghai).toInstant()
        val coincidingGroup = listOf(
            DeadlineQuietHoursPolicy.ReschedulableEvent(
                eventId = "acc|w5|deadline:${due0830.toEpochMilli()}|600",
                notifyAt = ZonedDateTime.of(2026, 11, 20, 22, 30, 0, 0, shanghai).toInstant(),
                deadlineAt = due0830,
                offsets = listOf(600),
                deadlineSource = "official",
                eventKind = "deadline",
                slotKind = "offsetAndPreNight",
            ),
            DeadlineQuietHoursPolicy.ReschedulableEvent(
                eventId = "acc|w5|deadline:${due0830.toEpochMilli()}|30",
                notifyAt = due0830.minusSeconds(30 * 60L),
                deadlineAt = due0830,
                offsets = listOf(30),
                deadlineSource = "official",
                eventKind = "deadline",
                slotKind = "offset",
            ),
        )
        val coincidingActions = DeadlineQuietHoursPolicy.recomputeGroupSlots(
            events = coincidingGroup,
            now = now,
            allowUrgentNightBreakthrough = false,
            zone = bangkok,
        ).associateBy { it.eventId }
        assertEquals(
            expectedBangkok,
            coincidingActions["acc|w5|deadline:${due0830.toEpochMilli()}|600"]?.notifyAt,
        )
        assertEquals(
            "offsetAndPreNight",
            coincidingActions["acc|w5|deadline:${due0830.toEpochMilli()}|600"]?.slotKind,
        )
        // 08:30 Shanghai is 07:30 Bangkok, so 30m before falls inside quiet hours and cancels.
        assertNull(
            coincidingActions["acc|w5|deadline:${due0830.toEpochMilli()}|30"]?.notifyAt,
        )

        val sydney = ZoneId.of("Australia/Sydney") // AEDT UTC+11 in Nov -> 11:30 Sydney (not morning-critical)
        val sydneyActions = DeadlineQuietHoursPolicy.recomputeGroupSlots(
            events = coincidingGroup,
            now = now,
            allowUrgentNightBreakthrough = false,
            zone = sydney,
        ).associateBy { it.eventId }
        assertEquals(
            ZonedDateTime.of(2026, 11, 21, 7, 30, 0, 0, sydney).toInstant(),
            sydneyActions["acc|w5|deadline:${due0830.toEpochMilli()}|600"]?.notifyAt,
        )
        assertEquals(
            "offsetAndPreNight",
            sydneyActions["acc|w5|deadline:${due0830.toEpochMilli()}|600"]?.slotKind,
        )
        assertEquals(
            due0830.minusSeconds(30 * 60L),
            sydneyActions["acc|w5|deadline:${due0830.toEpochMilli()}|30"]?.notifyAt,
        )

        // 3. Regular 09:30 Tokyo [90] explicitly marked 'offset' shifting to London
        // at 07:45 Tokyo (22:45 London) must keep 23:00 London instead of guessing preNight.
        val london = ZoneId.of("Europe/London")
        val due0930Tokyo = ZonedDateTime.of(2026, 11, 21, 9, 30, 0, 0, tokyo).toInstant()
        val shiftAt0745Tokyo = ZonedDateTime.of(2026, 11, 21, 7, 45, 0, 0, tokyo).toInstant()
        val london90Action = DeadlineQuietHoursPolicy.recomputeGroupSlots(
            events = listOf(
                DeadlineQuietHoursPolicy.ReschedulableEvent(
                    eventId = "acc|w6|deadline:${due0930Tokyo.toEpochMilli()}|90",
                    notifyAt = due0930Tokyo.minusSeconds(90 * 60L),
                    deadlineAt = due0930Tokyo,
                    offsets = listOf(90),
                    deadlineSource = "official",
                    eventKind = "deadline",
                    slotKind = "offset",
                ),
            ),
            now = shiftAt0745Tokyo,
            allowUrgentNightBreakthrough = false,
            zone = london,
        ).single()
        assertEquals(due0930Tokyo.minusSeconds(90 * 60L), london90Action.notifyAt)
        assertEquals("offset", london90Action.slotKind)

        // 4. Legacy v10 custom 07:00 [510] inferred as 'offsetAndPreNight' when
        // configured -> shifts Shanghai -> Sydney (10:00) cleanly to 07:30 instead of cancelling.
        val due0700 = ZonedDateTime.of(2026, 11, 21, 7, 0, 0, 0, shanghai).toInstant()
        val preNight0700 = ZonedDateTime.of(2026, 11, 20, 22, 30, 0, 0, shanghai).toInstant()
        val inferred510 = DeadlineQuietHoursPolicy.inferLegacySlotKind(
            eventKind = "deadline",
            notifyAt = preNight0700,
            deadlineAt = due0700,
            offsets = listOf(510),
            zone = shanghai,
            configuredOffsets = setOf(510),
        )
        assertEquals("offsetAndPreNight", inferred510)
        val sydney510 = DeadlineQuietHoursPolicy.recomputeGroupSlots(
            events = listOf(
                DeadlineQuietHoursPolicy.ReschedulableEvent(
                    eventId = "acc|w7|deadline:${due0700.toEpochMilli()}|510",
                    notifyAt = preNight0700,
                    deadlineAt = due0700,
                    offsets = listOf(510),
                    deadlineSource = "official",
                    eventKind = "deadline",
                    slotKind = inferred510,
                ),
            ),
            now = now,
            allowUrgentNightBreakthrough = false,
            zone = sydney,
        ).single()
        assertEquals(ZonedDateTime.of(2026, 11, 21, 7, 30, 0, 0, sydney).toInstant(), sydney510.notifyAt)
        assertEquals("offsetAndPreNight", sydney510.slotKind)

        // 5. Fallback promotion of regular 13:00 Shanghai [30] in London (05:00)
        // must preserve offset identity as offsetAndPreNight so switching back to
        // Shanghai before 22:30 recovers 12:30 Shanghai instead of cancelling.
        val due1300 = ZonedDateTime.of(2026, 11, 21, 13, 0, 0, 0, shanghai).toInstant()
        val beforeLondonPreNight = ZonedDateTime.of(2026, 11, 20, 21, 0, 0, 0, london).toInstant()
        val promotedLondon = DeadlineQuietHoursPolicy.recomputeGroupSlots(
            events = listOf(
                DeadlineQuietHoursPolicy.ReschedulableEvent(
                    eventId = "acc|w8|deadline:${due1300.toEpochMilli()}|30",
                    notifyAt = due1300.minusSeconds(30 * 60L),
                    deadlineAt = due1300,
                    offsets = listOf(30),
                    deadlineSource = "official",
                    eventKind = "deadline",
                    slotKind = "offset",
                ),
            ),
            now = beforeLondonPreNight,
            allowUrgentNightBreakthrough = false,
            zone = london,
        ).single()
        assertEquals(
            ZonedDateTime.of(2026, 11, 20, 22, 30, 0, 0, london).toInstant(),
            promotedLondon.notifyAt,
        )
        assertEquals("offsetAndPreNight", promotedLondon.slotKind)

        val restoredShanghai = DeadlineQuietHoursPolicy.recomputeGroupSlots(
            events = listOf(
                DeadlineQuietHoursPolicy.ReschedulableEvent(
                    eventId = promotedLondon.eventId,
                    notifyAt = promotedLondon.notifyAt!!,
                    deadlineAt = due1300,
                    offsets = listOf(30),
                    deadlineSource = "official",
                    eventKind = "deadline",
                    slotKind = promotedLondon.slotKind,
                ),
            ),
            now = beforeLondonPreNight,
            allowUrgentNightBreakthrough = false,
            zone = shanghai,
        ).single()
        assertEquals(due1300.minusSeconds(30 * 60L), restoredShanghai.notifyAt)
        assertEquals("offsetAndPreNight", restoredShanghai.slotKind)

        // 6. NY 18:00 [360]/[180] opened in Sydney (10:00) stay regular 'offset'
        // and fire at 19:00 / 22:00 when shifted to Johannesburg.
        val ny = ZoneId.of("America/New_York")
        val joburg = ZoneId.of("Africa/Johannesburg")
        val dueNy = ZonedDateTime.of(2026, 11, 20, 18, 0, 0, 0, ny).toInstant()
        val ny360 = dueNy.minusSeconds(360 * 60L)
        val ny180 = dueNy.minusSeconds(180 * 60L)
        assertEquals(
            "offset",
            DeadlineQuietHoursPolicy.inferLegacySlotKind(
                eventKind = "deadline",
                notifyAt = ny360,
                deadlineAt = dueNy,
                offsets = listOf(360),
                zone = sydney,
                configuredOffsets = setOf(360, 180),
                hasMultipleQuietCandidatesInGroup = true,
            ),
        )
        assertEquals(
            "offset",
            DeadlineQuietHoursPolicy.inferLegacySlotKind(
                eventKind = "deadline",
                notifyAt = ny180,
                deadlineAt = dueNy,
                offsets = listOf(180),
                zone = sydney,
                configuredOffsets = setOf(360, 180),
                hasMultipleQuietCandidatesInGroup = false,
            ),
        )
        val joburgActions = DeadlineQuietHoursPolicy.recomputeGroupSlots(
            events = listOf(
                DeadlineQuietHoursPolicy.ReschedulableEvent(
                    eventId = "acc|w9|deadline:${dueNy.toEpochMilli()}|360",
                    notifyAt = ny360,
                    deadlineAt = dueNy,
                    offsets = listOf(360),
                    deadlineSource = "official",
                    eventKind = "deadline",
                    slotKind = "offset",
                ),
                DeadlineQuietHoursPolicy.ReschedulableEvent(
                    eventId = "acc|w9|deadline:${dueNy.toEpochMilli()}|180",
                    notifyAt = ny180,
                    deadlineAt = dueNy,
                    offsets = listOf(180),
                    deadlineSource = "official",
                    eventKind = "deadline",
                    slotKind = "offset",
                ),
            ),
            now = ZonedDateTime.of(2026, 11, 20, 18, 0, 0, 0, joburg).toInstant(),
            allowUrgentNightBreakthrough = false,
            zone = joburg,
        ).associateBy { it.eventId }
        assertEquals(ny360, joburgActions["acc|w9|deadline:${dueNy.toEpochMilli()}|360"]?.notifyAt)
        assertEquals(ny180, joburgActions["acc|w9|deadline:${dueNy.toEpochMilli()}|180"]?.notifyAt)
    }
}

package com.example.studyassistant

import java.time.Duration
import java.time.Instant
import java.time.LocalTime
import java.time.ZoneId

object DeadlineQuietHoursPolicy {
    private const val QUIET_START_MINUTE = 23 * 60 + 30
    private const val QUIET_END_MINUTE = 7 * 60 + 30
    private const val MORNING_CRITICAL_END_HOUR = 10
    private const val PRE_NIGHT_HOUR = 22
    private const val PRE_NIGHT_MINUTE = 30
    const val URGENT_BREAKTHROUGH_MAX_MINUTES = 60L

    enum class DeliveryDecision {
        DELIVER,
        DEFER_TO_QUIET_END,
        SUPPRESS_LATE_QUIET,
        CANCEL_DEADLINE_PASSED,
        BLOCK_MISSING_SOURCE,
    }

    data class DeliveryEvaluation(
        val decision: DeliveryDecision,
        val deferredAt: Instant? = null,
    )

    data class ReschedulableEvent(
        val eventId: String,
        val notifyAt: Instant,
        val deadlineAt: Instant,
        val offsets: List<Int>,
        val deadlineSource: String?,
        val eventKind: String,
        val slotKind: String = "offset",
    )

    data class RescheduledEventAction(
        val eventId: String,
        val notifyAt: Instant?,
        val slotKind: String = "offset",
    )

    private val STANDARD_REGULAR_OFFSETS = setOf(30, 60, 120, 180, 360, 720, 1440, 2880)
    private const val PRE_NIGHT_MIN_OFFSET_MINUTES = 60
    private const val PRE_NIGHT_MAX_OFFSET_MINUTES = 689

    fun isQuietPreNightCandidate(
        eventKind: String,
        notifyAt: Instant,
        deadlineAt: Instant,
        offsets: List<Int>,
        zone: ZoneId = ZoneId.systemDefault(),
    ): Boolean {
        if (eventKind != "deadline") return false
        val singleOffset = offsets.singleOrNull() ?: return false
        val remaining = Duration.between(notifyAt, deadlineAt)
            .toMinutes()
            .coerceIn(1L, 525_600L)
            .toInt()
        return singleOffset in (PRE_NIGHT_MIN_OFFSET_MINUTES + 1)..PRE_NIGHT_MAX_OFFSET_MINUTES &&
            singleOffset !in STANDARD_REGULAR_OFFSETS &&
            singleOffset == remaining &&
            isQuiet(notifyAt, zone)
    }

    fun inferLegacySlotKind(
        eventKind: String,
        notifyAt: Instant,
        deadlineAt: Instant,
        offsets: List<Int>,
        zone: ZoneId = ZoneId.systemDefault(),
        hasExactPreNightSibling: Boolean = false,
        configuredOffsets: Set<Int> = emptySet(),
        hasMultipleQuietCandidatesInGroup: Boolean = false,
    ): String {
        if (eventKind != "deadline") return "offset"
        val singleOffset = offsets.singleOrNull()
        val remaining = Duration.between(notifyAt, deadlineAt)
            .toMinutes()
            .coerceIn(1L, 525_600L)
            .toInt()
        val isRegularConfigured = singleOffset != null &&
            (singleOffset in STANDARD_REGULAR_OFFSETS || singleOffset in configuredOffsets)
        val preNightInZone = preNightWarningAt(
            deadlineAt = deadlineAt,
            now = deadlineAt.minusSeconds(86_400L),
            eventKind = eventKind,
            zone = zone,
        )
        if (preNightInZone == null) {
            // Only non-standard single offsets > 60m sitting solo inside quiet
            // hours can uniquely identify a shifted v10 pre-night slot (such as
            // 07:00 Shanghai [510] opened in Sydney), avoiding NY [360]/[180] rows.
            val isQuietPreNightRemainder = !hasMultipleQuietCandidatesInGroup &&
                isQuietPreNightCandidate(
                    eventKind = eventKind,
                    notifyAt = notifyAt,
                    deadlineAt = deadlineAt,
                    offsets = offsets,
                    zone = zone,
                )
            if (!isQuietPreNightRemainder) return "offset"
            return if (singleOffset != null && singleOffset in configuredOffsets) {
                "offsetAndPreNight"
            } else {
                "preNight"
            }
        }
        val isExactPreNight = notifyAt == preNightInZone
        val localNotify = notifyAt.atZone(zone)
        val localMinutes = localNotify.hour * 60 + localNotify.minute
        // Allow ±3h around 22:30 only for legacy v10 rows shifted prior to v11
        // upgrade when no sibling already occupies the local 22:30 slot.
        val nearNight = localMinutes >= 20 * 60 + 30 || localMinutes <= 1 * 60 + 30
        val isShiftedPreNight = !hasExactPreNightSibling &&
            nearNight &&
            singleOffset != null &&
            singleOffset in PRE_NIGHT_MIN_OFFSET_MINUTES..PRE_NIGHT_MAX_OFFSET_MINUTES &&
            singleOffset == remaining
        if (!isExactPreNight && !isShiftedPreNight) return "offset"
        return if (isRegularConfigured) "offsetAndPreNight" else "preNight"
    }

    fun isTrustedSource(source: String?): Boolean =
        source == "official" || source == "manual"

    fun isQuiet(instant: Instant, zone: ZoneId = ZoneId.systemDefault()): Boolean {
        val local = instant.atZone(zone)
        val minuteOfDay = local.hour * 60 + local.minute
        return minuteOfDay >= QUIET_START_MINUTE || minuteOfDay < QUIET_END_MINUTE
    }

    fun isInAudibleNewWindow(instant: Instant, zone: ZoneId = ZoneId.systemDefault()): Boolean =
        NativeReminderPolicy.isInDaytimeWindow(instant, zone) && !isQuiet(instant, zone)

    fun nextAudibleNewWindowStart(now: Instant, zone: ZoneId = ZoneId.systemDefault()): Instant =
        maxOf(NativeReminderPolicy.nextWindowStart(now, zone), nextQuietEnd(now, zone))

    fun nextQuietEnd(instant: Instant, zone: ZoneId = ZoneId.systemDefault()): Instant {
        val local = instant.atZone(zone)
        val minuteOfDay = local.hour * 60 + local.minute
        val awakeTime = LocalTime.of(7, 30)
        return when {
            minuteOfDay >= QUIET_START_MINUTE ->
                local.toLocalDate().plusDays(1).atTime(awakeTime).atZone(zone).toInstant()
            minuteOfDay < QUIET_END_MINUTE ->
                local.toLocalDate().atTime(awakeTime).atZone(zone).toInstant()
            else -> instant
        }
    }

    fun canBreakThroughQuiet(
        notifyAt: Instant,
        deadlineAt: Instant,
        deadlineSource: String?,
        allowUrgentNightBreakthrough: Boolean,
    ): Boolean {
        if (!allowUrgentNightBreakthrough || !isTrustedSource(deadlineSource)) {
            return false
        }
        val remaining = Duration.between(notifyAt, deadlineAt)
        return !remaining.isNegative &&
            !remaining.isZero &&
            remaining <= Duration.ofMinutes(URGENT_BREAKTHROUGH_MAX_MINUTES)
    }

    fun isMorningCritical(instant: Instant, zone: ZoneId = ZoneId.systemDefault()): Boolean {
        val hour = instant.atZone(zone).hour
        return hour in 0 until MORNING_CRITICAL_END_HOUR
    }

    fun isPreNightMorningCriticalActive(
        deadlineAt: Instant,
        now: Instant,
        eventKind: String,
        zone: ZoneId = ZoneId.systemDefault(),
    ): Boolean {
        if (eventKind != "deadline" || !isMorningCritical(deadlineAt, zone)) {
            return false
        }
        val zonedDeadline = deadlineAt.atZone(zone)
        val zonedNow = now.atZone(zone)
        if (zonedNow.toLocalDate().plusDays(1) != zonedDeadline.toLocalDate()) {
            return false
        }
        val nowMinuteOfDay = zonedNow.hour * 60 + zonedNow.minute
        if (nowMinuteOfDay < PRE_NIGHT_HOUR * 60 + PRE_NIGHT_MINUTE) {
            return false
        }
        return Duration.between(now, deadlineAt) > Duration.ofMinutes(URGENT_BREAKTHROUGH_MAX_MINUTES)
    }

    fun preNightWarningAt(
        deadlineAt: Instant,
        now: Instant,
        eventKind: String,
        zone: ZoneId = ZoneId.systemDefault(),
    ): Instant? {
        if (eventKind != "deadline") {
            return null
        }
        val local = deadlineAt.atZone(zone)
        val minuteOfDay = local.hour * 60 + local.minute
        val targetDate = when {
            isMorningCritical(deadlineAt, zone) -> local.toLocalDate().minusDays(1)
            minuteOfDay >= QUIET_START_MINUTE -> local.toLocalDate()
            else -> return null
        }
        val preNight = targetDate
            .atTime(LocalTime.of(PRE_NIGHT_HOUR, PRE_NIGHT_MINUTE))
            .atZone(zone)
            .toInstant()
        return if (preNight.isAfter(now) && preNight.isBefore(deadlineAt)) {
            preNight
        } else {
            null
        }
    }

    fun evaluateDeadlineDelivery(
        now: Instant,
        scheduledNotifyAt: Instant,
        deadlineAt: Instant?,
        deadlineSource: String?,
        allowUrgentNightBreakthrough: Boolean,
        zone: ZoneId = ZoneId.systemDefault(),
    ): DeliveryEvaluation {
        if (deadlineAt == null || !deadlineAt.isAfter(now)) {
            return DeliveryEvaluation(DeliveryDecision.CANCEL_DEADLINE_PASSED)
        }
        if (!isTrustedSource(deadlineSource)) {
            return DeliveryEvaluation(DeliveryDecision.BLOCK_MISSING_SOURCE)
        }
        if (!isQuiet(now, zone)) {
            return DeliveryEvaluation(DeliveryDecision.DELIVER)
        }
        if (canBreakThroughQuiet(now, deadlineAt, deadlineSource, allowUrgentNightBreakthrough)) {
            return DeliveryEvaluation(DeliveryDecision.DELIVER)
        }
        if (!isQuiet(scheduledNotifyAt, zone)) {
            return DeliveryEvaluation(DeliveryDecision.SUPPRESS_LATE_QUIET)
        }
        val nextAwake = nextQuietEnd(now, zone)
        return if (nextAwake.isBefore(deadlineAt)) {
            DeliveryEvaluation(DeliveryDecision.DEFER_TO_QUIET_END, deferredAt = nextAwake)
        } else {
            DeliveryEvaluation(DeliveryDecision.CANCEL_DEADLINE_PASSED)
        }
    }

    fun recomputeOffsetSlot(
        deadlineAt: Instant,
        now: Instant,
        offsets: List<Int>,
        deadlineSource: String?,
        allowUrgentNightBreakthrough: Boolean,
        zone: ZoneId = ZoneId.systemDefault(),
    ): Instant? {
        if (!isTrustedSource(deadlineSource) || !deadlineAt.isAfter(now)) {
            return null
        }
        val candidates = mutableListOf<Instant>()
        for (offset in offsets) {
            if (offset <= 0) continue
            val raw = deadlineAt.minusSeconds(offset.toLong() * 60L)
            val shifted = if (isQuiet(raw, zone) &&
                !canBreakThroughQuiet(raw, deadlineAt, deadlineSource, allowUrgentNightBreakthrough)
            ) {
                nextQuietEnd(raw, zone)
            } else {
                raw
            }
            if (shifted.isAfter(now) && shifted.isBefore(deadlineAt)) {
                candidates.add(shifted)
            }
        }
        return candidates.minOrNull()
    }

    fun recomputeEarliestSlot(
        deadlineAt: Instant,
        now: Instant,
        offsets: List<Int>,
        deadlineSource: String?,
        eventKind: String,
        allowUrgentNightBreakthrough: Boolean,
        zone: ZoneId = ZoneId.systemDefault(),
    ): Instant? {
        if (!isTrustedSource(deadlineSource) || !deadlineAt.isAfter(now)) {
            return null
        }
        val candidates = mutableListOf<Instant>()
        recomputeOffsetSlot(
            deadlineAt = deadlineAt,
            now = now,
            offsets = offsets,
            deadlineSource = deadlineSource,
            allowUrgentNightBreakthrough = allowUrgentNightBreakthrough,
            zone = zone,
        )?.let(candidates::add)
        preNightWarningAt(deadlineAt, now, eventKind, zone)?.let(candidates::add)
        return candidates.minOrNull()
    }

    fun recomputeGroupSlots(
        events: List<ReschedulableEvent>,
        now: Instant,
        allowUrgentNightBreakthrough: Boolean,
        zone: ZoneId = ZoneId.systemDefault(),
    ): List<RescheduledEventAction> {
        if (events.isEmpty()) return emptyList()
        data class Computed(
            val event: ReschedulableEvent,
            val target: Instant?,
            val isPreNight: Boolean,
            val effectiveSlotKind: String,
            val isExactMatch: Boolean,
        )

        val preliminary = events.map { event ->
            if (!isTrustedSource(event.deadlineSource) || !event.deadlineAt.isAfter(now)) {
                Computed(
                    event = event,
                    target = null,
                    isPreNight = false,
                    effectiveSlotKind = event.slotKind,
                    isExactMatch = false,
                )
            } else {
                val preNight = preNightWarningAt(event.deadlineAt, now, event.eventKind, zone)
                val offsetTarget = recomputeOffsetSlot(
                    deadlineAt = event.deadlineAt,
                    now = now,
                    offsets = event.offsets,
                    deadlineSource = event.deadlineSource,
                    allowUrgentNightBreakthrough = allowUrgentNightBreakthrough,
                    zone = zone,
                )
                // Respect the persisted v11 slotKind strictly; never re-guess
                // explicit 'offset' events during timezone rescheduling.
                val effectiveSlotKind = event.slotKind
                val isPreNight = effectiveSlotKind == "preNight" ||
                    (effectiveSlotKind == "offsetAndPreNight" && preNight != null)
                val target = when (effectiveSlotKind) {
                    "preNight" -> preNight
                    "offsetAndPreNight" -> preNight ?: offsetTarget
                    else -> offsetTarget
                }
                Computed(
                    event = event,
                    target = target,
                    isPreNight = isPreNight,
                    effectiveSlotKind = effectiveSlotKind,
                    isExactMatch = target != null && target == event.notifyAt,
                )
            }
        }

        val claimedPreNightDeadlines = preliminary
            .filter {
                it.target != null &&
                    it.target == preNightWarningAt(it.event.deadlineAt, now, it.event.eventKind, zone)
            }
            .map { it.event.deadlineAt to it.event.eventKind }
            .toMutableSet()

        val withFallback = preliminary.map { item ->
            if (item.target != null ||
                item.effectiveSlotKind != "offset" ||
                !isTrustedSource(item.event.deadlineSource) ||
                !item.event.deadlineAt.isAfter(now)
            ) {
                item
            } else {
                val preNight = preNightWarningAt(item.event.deadlineAt, now, item.event.eventKind, zone)
                val key = item.event.deadlineAt to item.event.eventKind
                if (preNight != null && claimedPreNightDeadlines.add(key)) {
                    item.copy(
                        target = preNight,
                        isPreNight = true,
                        effectiveSlotKind = "offsetAndPreNight",
                        isExactMatch = preNight == item.event.notifyAt,
                    )
                } else {
                    item
                }
            }
        }

        val winnerByTarget = mutableMapOf<Instant, String>()
        val prioritized = withFallback
            .filter { it.target != null }
            .sortedWith(
                compareByDescending<Computed> { it.isExactMatch }
                    .thenByDescending { it.isPreNight }
                    .thenBy { it.event.eventId },
            )
        for (item in prioritized) {
            winnerByTarget.putIfAbsent(item.target!!, item.event.eventId)
        }

        return withFallback.map { item ->
            val target = item.target
            val keep = target != null && winnerByTarget[target] == item.event.eventId
            RescheduledEventAction(
                eventId = item.event.eventId,
                notifyAt = if (keep) target else null,
                slotKind = item.effectiveSlotKind,
            )
        }
    }
}

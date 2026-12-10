package com.example.studyassistant

import java.time.LocalDate
import java.time.ZoneId
import java.time.ZonedDateTime

// applyPlan checks deadlines against the device clock before the publisher sees its test clock.
internal fun futureReminderTestNoon(zone: ZoneId = ZoneId.systemDefault()): ZonedDateTime =
    LocalDate.now(zone).plusDays(2).atTime(12, 0).atZone(zone)

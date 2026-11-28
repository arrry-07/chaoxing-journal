import 'package:timezone/timezone.dart' as tz;

import '../models/display_preferences.dart';

/// Visual & reminder urgency tier for upcoming trusted deadlines.
enum DeadlineUrgencyTier {
  none,
  withinThreeDays,
  withinTwoWeeks,
}

/// Single source of truth for deadline urgency tiering (home entry left bars)
/// and morning-critical (`[00:00, 10:00)`) pre-night warning triggers.
class DeadlineUrgencyPolicy {
  const DeadlineUrgencyPolicy._();

  static const int withinThreeDaysMaxDays = 3;
  static const int withinTwoWeeksMaxDays = 14;
  static const int morningCriticalEndHour = 10;
  static const int preNightWarningHour = 22;
  static const int preNightWarningMinute = 30;

  static DateTime _inZone(DateTime instant, tz.Location? location) =>
      location == null
          ? instant.toLocal()
          : tz.TZDateTime.from(instant.toUtc(), location);

  static DateTime _atLocalWallTime(
    DateTime zoneRef,
    int dayDelta,
    int hour,
    int minute,
    tz.Location? location,
  ) {
    final targetDate =
        DateTime.utc(zoneRef.year, zoneRef.month, zoneRef.day + dayDelta);
    if (location == null) {
      return DateTime(
        targetDate.year,
        targetDate.month,
        targetDate.day,
        hour,
        minute,
      );
    }
    return tz.TZDateTime(
      location,
      targetDate.year,
      targetDate.month,
      targetDate.day,
      hour,
      minute,
    );
  }

  /// Classifies a coursework/exam/manual deadline relative to [now].
  ///
  /// Completed, untrusted, undated, or overdue items always resolve to [none].
  static DeadlineUrgencyTier tierFor({
    required DateTime? deadlineAt,
    required DateTime now,
    required bool isCompleted,
    required bool isTrusted,
    bool isOverdue = false,
  }) {
    if (isCompleted ||
        !isTrusted ||
        isOverdue ||
        deadlineAt == null ||
        !deadlineAt.toUtc().isAfter(now.toUtc())) {
      return DeadlineUrgencyTier.none;
    }
    final dayDiff = DisplayPreferences.beijingDayDiff(deadlineAt, now);
    if (dayDiff < 0) return DeadlineUrgencyTier.none;
    if (dayDiff <= withinThreeDaysMaxDays) {
      return DeadlineUrgencyTier.withinThreeDays;
    }
    if (dayDiff <= withinTwoWeeksMaxDays) {
      return DeadlineUrgencyTier.withinTwoWeeks;
    }
    return DeadlineUrgencyTier.none;
  }

  /// Whether [deadlineAt] falls inside `[00:00, 10:00)` in [location]
  /// (defaults to device local timezone).
  static bool isMorningCritical(
    DateTime deadlineAt, {
    tz.Location? location,
  }) {
    final zoned = _inZone(deadlineAt, location);
    return zoned.hour >= 0 && zoned.hour < morningCriticalEndHour;
  }

  /// Returns `22:30` of the evening before [deadlineAt] when [eventKind] is
  /// `'deadline'` and [deadlineAt] falls inside `[00:00, 10:00)` in [location].
  ///
  /// Returns `null` for `examStart`, non-morning-critical deadlines, or when the
  /// computed warning instant is `<= now` or `>= deadlineAt`.
  static DateTime? morningCriticalWarningAt({
    required DateTime deadlineAt,
    required DateTime now,
    required String eventKind,
    tz.Location? location,
  }) {
    if (eventKind != 'deadline' ||
        !isMorningCritical(deadlineAt, location: location)) {
      return null;
    }
    final zonedDeadline = _inZone(deadlineAt, location);
    final warningAt = _atLocalWallTime(
      zonedDeadline,
      -1,
      preNightWarningHour,
      preNightWarningMinute,
      location,
    );
    if (!warningAt.toUtc().isAfter(now.toUtc()) ||
        !warningAt.toUtc().isBefore(deadlineAt.toUtc())) {
      return null;
    }
    return warningAt;
  }

  /// Whether [now] is the pre-night warning window (`>= 22:30` on the day
  /// before a morning-critical `'deadline'`, with > 60 minutes remaining).
  static bool isPreNightMorningCriticalActive({
    required DateTime deadlineAt,
    required DateTime now,
    required String eventKind,
    tz.Location? location,
  }) {
    if (eventKind != 'deadline' ||
        !isMorningCritical(deadlineAt, location: location)) {
      return false;
    }
    final zonedDeadline = _inZone(deadlineAt, location);
    final zonedNow = _inZone(now, location);
    final prevDay = DateTime.utc(
      zonedDeadline.year,
      zonedDeadline.month,
      zonedDeadline.day - 1,
    );
    if (zonedNow.year != prevDay.year ||
        zonedNow.month != prevDay.month ||
        zonedNow.day != prevDay.day) {
      return false;
    }
    final nowMinuteOfDay = zonedNow.hour * 60 + zonedNow.minute;
    if (nowMinuteOfDay < preNightWarningHour * 60 + preNightWarningMinute) {
      return false;
    }
    final remaining = deadlineAt.toUtc().difference(now.toUtc());
    return remaining > const Duration(minutes: 60);
  }

  /// Formats the morning-critical pre-night warning text (`明早 HH:mm 截止`).
  static String formatMorningCriticalWarning(
    DateTime deadlineAt, {
    tz.Location? location,
  }) {
    final zoned = _inZone(deadlineAt, location);
    final hh = zoned.hour.toString().padLeft(2, '0');
    final mm = zoned.minute.toString().padLeft(2, '0');
    return '明早 $hh:$mm 截止';
  }
}

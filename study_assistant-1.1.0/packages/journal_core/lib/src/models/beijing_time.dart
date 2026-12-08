/// Canonical Beijing (UTC+8) wall-clock helpers shared across pure models and services.
abstract final class BeijingTime {
  static const Duration offset = Duration(hours: 8);

  /// Projects [instant] onto Beijing wall-clock components (expressed in UTC fields).
  static DateTime wallClock(DateTime instant) => instant.toUtc().add(offset);

  /// Calendar day difference `(deadline - now)` on the Beijing calendar.
  static int dayDiff(DateTime deadline, DateTime now) {
    final today = wallClock(now);
    final due = wallClock(deadline);
    return DateTime.utc(
      due.year,
      due.month,
      due.day,
    ).difference(DateTime.utc(today.year, today.month, today.day)).inDays;
  }

  /// Formats [instant] as `YYYY-MM-DD` on the Beijing calendar.
  static String dayKey(DateTime instant) {
    final d = wallClock(instant);
    return '${d.year.toString().padLeft(4, '0')}-'
        '${d.month.toString().padLeft(2, '0')}-'
        '${d.day.toString().padLeft(2, '0')}';
  }
}

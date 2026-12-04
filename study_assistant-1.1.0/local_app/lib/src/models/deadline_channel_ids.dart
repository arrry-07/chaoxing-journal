/// Canonical notification channel wire IDs shared across persistence,
/// notification scheduling, and Android system channel inspection.
abstract final class DeadlineChannelIds {
  static const assignment = 'assignment_deadlines';
  static const assignmentV2 = 'assignment_deadlines_v2';
  static const assignmentV3 = 'assignment_deadlines_v3';
  static const assignmentSilent = 'assignment_silent';
  static const assignmentUpdates = 'assignment_updates';
  static const assignmentUpdatesV2 = 'assignment_updates_v2';
  static const assignmentUpdatesV3 = 'assignment_updates_v3';
  static const summary = 'daily_summary';
  static const summaryV2 = 'daily_summary_v2';
  static const summaryV3 = 'daily_summary_v3';
  static const manual = 'personal_schedule';
  static const manualV2 = 'personal_schedule_v2';
  static const manualV3 = 'personal_schedule_v3';

  static String? normalizeDeadlineChannelId(String? raw) =>
      switch (raw?.trim()) {
        assignment => assignment,
        assignmentV2 => assignmentV2,
        assignmentV3 => assignmentV3,
        _ => null,
      };
}

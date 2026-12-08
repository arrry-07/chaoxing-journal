import 'package:flutter/foundation.dart';
import 'package:journal_core/journal_core.dart';

import 'reminder_error.dart';

/// Immutable read-only projection of reminder, deadline-channel, background
/// check, and notification-privacy settings owned by `ReminderController`.
@immutable
class ReminderSettingsView {
  ReminderSettingsView({
    List<int> reminderOffsetsMinutes = ReminderRulePolicy.defaultOffsetsMinutes,
    this.allowUrgentDeadlineNightBreakthrough = false,
    this.activeDeadlineChannelId = DeadlineChannelIds.assignmentV3,
    this.backgroundCheckSettings = defaultBackgroundCheckSettings,
    this.notificationDetails = true,
    this.notificationPrivacyPending = false,
    this.campusPrivacyCleanupRevision = 0,
    this.nextBackgroundCheckAt,
    this.error,
  }) : reminderOffsetsMinutes = List<int>.unmodifiable(reminderOffsetsMinutes);

  const ReminderSettingsView._()
    : reminderOffsetsMinutes = ReminderRulePolicy.defaultOffsetsMinutes,
      allowUrgentDeadlineNightBreakthrough = false,
      activeDeadlineChannelId = DeadlineChannelIds.assignmentV3,
      backgroundCheckSettings = defaultBackgroundCheckSettings,
      notificationDetails = true,
      notificationPrivacyPending = false,
      campusPrivacyCleanupRevision = 0,
      nextBackgroundCheckAt = null,
      error = null;

  static const BackgroundCheckSettings defaultBackgroundCheckSettings =
      BackgroundCheckSettings(
        enabled: true,
        intervalMinutes: DaytimeCheckPolicy.defaultIntervalMinutes,
        notificationListenerEnabled: false,
        newAssignmentReminderEnabled: true,
        migratedFromLegacy: false,
      );

  static const ReminderSettingsView empty = ReminderSettingsView._();

  final List<int> reminderOffsetsMinutes;
  final bool allowUrgentDeadlineNightBreakthrough;
  final String activeDeadlineChannelId;
  final BackgroundCheckSettings backgroundCheckSettings;
  final bool notificationDetails;
  final bool notificationPrivacyPending;
  final int campusPrivacyCleanupRevision;
  final DateTime? nextBackgroundCheckAt;
  final ReminderError? error;

  bool get isUsingV3DeadlineChannel =>
      activeDeadlineChannelId == DeadlineChannelIds.assignmentV3;

  bool get isUsingV2DeadlineChannel =>
      activeDeadlineChannelId == DeadlineChannelIds.assignmentV2;

  bool get backgroundCheckEnabled => backgroundCheckSettings.enabled;

  int get backgroundCheckIntervalMinutes =>
      backgroundCheckSettings.intervalMinutes;

  int get autoSyncIntervalMinutes => backgroundCheckSettings.enabled
      ? backgroundCheckSettings.intervalMinutes
      : 0;

  bool get notificationListenerEnabled =>
      backgroundCheckSettings.notificationListenerEnabled;

  bool get newAssignmentReminderEnabled =>
      backgroundCheckSettings.newAssignmentReminderEnabled;

  String? get errorMessage =>
      error == null ? null : DomainErrorMessages.describe(error!);

  @override
  bool operator ==(Object other) =>
      other is ReminderSettingsView &&
      listEquals(other.reminderOffsetsMinutes, reminderOffsetsMinutes) &&
      other.allowUrgentDeadlineNightBreakthrough ==
          allowUrgentDeadlineNightBreakthrough &&
      other.activeDeadlineChannelId == activeDeadlineChannelId &&
      other.backgroundCheckSettings.enabled ==
          backgroundCheckSettings.enabled &&
      other.backgroundCheckSettings.intervalMinutes ==
          backgroundCheckSettings.intervalMinutes &&
      other.backgroundCheckSettings.notificationListenerEnabled ==
          backgroundCheckSettings.notificationListenerEnabled &&
      other.backgroundCheckSettings.newAssignmentReminderEnabled ==
          backgroundCheckSettings.newAssignmentReminderEnabled &&
      other.backgroundCheckSettings.migratedFromLegacy ==
          backgroundCheckSettings.migratedFromLegacy &&
      other.notificationDetails == notificationDetails &&
      other.notificationPrivacyPending == notificationPrivacyPending &&
      other.campusPrivacyCleanupRevision == campusPrivacyCleanupRevision &&
      other.nextBackgroundCheckAt == nextBackgroundCheckAt &&
      other.error == error;

  @override
  int get hashCode => Object.hashAll(<Object?>[
    Object.hashAll(reminderOffsetsMinutes),
    allowUrgentDeadlineNightBreakthrough,
    activeDeadlineChannelId,
    backgroundCheckSettings.enabled,
    backgroundCheckSettings.intervalMinutes,
    backgroundCheckSettings.notificationListenerEnabled,
    backgroundCheckSettings.newAssignmentReminderEnabled,
    backgroundCheckSettings.migratedFromLegacy,
    notificationDetails,
    notificationPrivacyPending,
    campusPrivacyCleanupRevision,
    nextBackgroundCheckAt,
    error,
  ]);
}

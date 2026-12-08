import 'package:flutter/foundation.dart';
import 'package:journal_core/journal_core.dart';

import '../personal/personal_state_view.dart';
import '../reminders/reminder_health_view.dart';
import '../reminders/reminder_settings_view.dart';
import 'journal_platform_contracts.dart';

export '../reminders/reminder_error.dart';
export '../reminders/reminder_health_view.dart';
export '../reminders/reminder_settings_view.dart';

/// Immutable projection of reminder configuration, health, daily summary
/// schedule, and session generation consumed by reminder screens (`C3.5`).
@immutable
class ReminderScopeSnapshot {
  ReminderScopeSnapshot({
    this.settings = ReminderSettingsView.empty,
    this.health = ReminderHealthView.empty,
    this.accountEpoch = 0,
    this.accountHash,
    this.nativeSessionEpoch = 0,
    this.isAuthenticated = false,
    this.isLoading = false,
    this.lastSyncAt,
    PersonalWorkspace? personal,
    this.recoveryWarning,
    this.operationError,
    this.error,
  }) : personal = PersonalStateView.freezeWorkspace(
         personal ?? PersonalWorkspace(),
       );

  static final ReminderScopeSnapshot empty = ReminderScopeSnapshot();

  final ReminderSettingsView settings;
  final ReminderHealthView health;
  final int accountEpoch;
  final String? accountHash;
  final int nativeSessionEpoch;
  final bool isAuthenticated;
  final bool isLoading;
  final DateTime? lastSyncAt;
  final PersonalWorkspace personal;
  final String? recoveryWarning;
  final String? operationError;
  final String? error;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ReminderScopeSnapshot &&
          other.settings == settings &&
          other.health == health &&
          other.accountEpoch == accountEpoch &&
          other.accountHash == accountHash &&
          other.nativeSessionEpoch == nativeSessionEpoch &&
          other.isAuthenticated == isAuthenticated &&
          other.isLoading == isLoading &&
          other.lastSyncAt == lastSyncAt &&
          other.personal.summaryEnabled == personal.summaryEnabled &&
          other.personal.summaryHour == personal.summaryHour &&
          other.personal.summaryMinute == personal.summaryMinute &&
          other.recoveryWarning == recoveryWarning &&
          other.operationError == operationError &&
          other.error == error;

  @override
  int get hashCode => Object.hash(
    settings,
    health,
    accountEpoch,
    accountHash,
    nativeSessionEpoch,
    isAuthenticated,
    isLoading,
    lastSyncAt,
    personal.summaryEnabled,
    personal.summaryHour,
    personal.summaryMinute,
    recoveryWarning,
    operationError,
    error,
  );
}

/// Narrow domain contract consumed by reminder settings, reminder history,
/// reminder status, and background-check controls (`C3.5`).
abstract interface class ReminderSettingsActions {
  ValueListenable<ReminderScopeSnapshot> get listenable;

  ValueListenable<ReminderSettingsView> get settingsListenable;

  ValueListenable<ReminderHealthView> get healthListenable;

  ReminderScopeSnapshot get snapshot;

  int get accountEpoch;

  String? get accountHash;

  int get nativeSessionEpoch;

  bool get isAuthenticated;

  bool get isLoading;

  int get reminderHistoryGeneration;

  List<int> get reminderOffsetsMinutes;

  bool get allowUrgentDeadlineNightBreakthrough;

  String get activeDeadlineChannelId;

  bool get isUsingV3DeadlineChannel;

  bool get isUsingV2DeadlineChannel;

  bool get notificationDetails;

  bool get notificationPrivacyPending;

  int get campusPrivacyCleanupRevision;

  bool get backgroundCheckEnabled;

  int get backgroundCheckIntervalMinutes;

  int get autoSyncIntervalMinutes;

  bool get notificationListenerEnabled;

  bool get newAssignmentReminderEnabled;

  String? get backgroundWarning;

  DateTime? get nextBackgroundCheckAt;

  DateTime? get lastSyncAt;

  List<String> get serviceWarnings;

  String? get recoveryWarning;

  String? get operationError;

  String? get error;

  PersonalWorkspace get personal;

  CourseworkGroup? courseworkGroupFor(String assignmentId);

  StudyNotebook get notebook;

  Future<bool> saveReminderRule(List<int> offsetsMinutes);

  Future<void> saveNotificationDetails(bool value);

  Future<bool> saveBackgroundCheckEnabled(bool enabled);

  Future<bool> saveBackgroundCheckIntervalMinutes(int minutes);

  Future<bool> saveNotificationListenerEnabled(bool enabled);

  Future<bool> saveNewAssignmentReminderEnabled(bool enabled);

  Future<bool> saveAllowUrgentDeadlineNightBreakthrough(bool enabled);

  Future<bool> saveDeadlineChannelId(String channelId);

  Future<bool> savePersonal(
    PersonalWorkspace Function(PersonalWorkspace) update,
    int expectedEpoch,
  );

  Future<TestDeadlineNotificationOutcome> sendTestDeadlineNotification({
    int delayMillis = 3000,
  });

  Future<bool> showTestManualNotification({Duration delay = Duration.zero});

  Future<NotificationChimePreviewResult> previewNotificationChime();

  Future<ReminderHealth> inspectNotificationHealth();

  Future<BackgroundReminderHealth?> inspectBackgroundReminderHealth();

  Future<bool> requestNotificationsPermission();

  Future<ReminderHistoryPage> loadReminderHistory({
    int? snapshotMaxId,
    int? beforeId,
    String? category,
    List<ReminderSubjectRef> subjectRefs = const <ReminderSubjectRef>[],
  });

  Future<ReminderExplanation> explainReminder({
    required String kind,
    required String id,
  });

  Future<void> retryReminderRecovery();

  String saveFeedback(
    bool saved, {
    required String successMessage,
    required String failureMessage,
    Iterable<String>? warnings,
  });
}

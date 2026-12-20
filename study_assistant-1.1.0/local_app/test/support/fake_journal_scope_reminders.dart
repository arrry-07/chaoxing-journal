part of 'fake_journal_scope.dart';

class DelegatingReminderSettingsActions implements ReminderSettingsActions {
  DelegatingReminderSettingsActions(this.base, {this.pulse});
  final ReminderSettingsActions base;
  final Listenable? pulse;

  late final ValueListenable<ReminderScopeSnapshot> _listenable =
      PulseValueListenable<ReminderScopeSnapshot>(base.listenable, pulse);
  late final ValueListenable<ReminderSettingsView> _settingsListenable =
      PulseValueListenable<ReminderSettingsView>(
        base.settingsListenable,
        pulse,
      );
  late final ValueListenable<ReminderHealthView> _healthListenable =
      PulseValueListenable<ReminderHealthView>(base.healthListenable, pulse);

  @override
  ValueListenable<ReminderScopeSnapshot> get listenable => _listenable;
  @override
  ValueListenable<ReminderSettingsView> get settingsListenable =>
      _settingsListenable;
  @override
  ValueListenable<ReminderHealthView> get healthListenable => _healthListenable;
  @override
  ReminderScopeSnapshot get snapshot => base.snapshot;
  @override
  int get accountEpoch => base.accountEpoch;
  @override
  String? get accountHash => base.accountHash;
  @override
  int get nativeSessionEpoch => base.nativeSessionEpoch;
  @override
  bool get isAuthenticated => base.isAuthenticated;
  @override
  bool get isLoading => base.isLoading;
  @override
  int get reminderHistoryGeneration => base.reminderHistoryGeneration;
  @override
  List<int> get reminderOffsetsMinutes => base.reminderOffsetsMinutes;
  @override
  bool get allowUrgentDeadlineNightBreakthrough =>
      base.allowUrgentDeadlineNightBreakthrough;
  @override
  String get activeDeadlineChannelId => base.activeDeadlineChannelId;
  @override
  bool get isUsingV3DeadlineChannel => base.isUsingV3DeadlineChannel;
  @override
  bool get isUsingV2DeadlineChannel => base.isUsingV2DeadlineChannel;
  @override
  bool get notificationDetails => base.notificationDetails;
  @override
  bool get notificationPrivacyPending => base.notificationPrivacyPending;
  @override
  int get campusPrivacyCleanupRevision => base.campusPrivacyCleanupRevision;
  @override
  bool get backgroundCheckEnabled => base.backgroundCheckEnabled;
  @override
  int get backgroundCheckIntervalMinutes => base.backgroundCheckIntervalMinutes;
  @override
  int get autoSyncIntervalMinutes => base.autoSyncIntervalMinutes;
  @override
  bool get notificationListenerEnabled => base.notificationListenerEnabled;
  @override
  bool get newAssignmentReminderEnabled => base.newAssignmentReminderEnabled;
  @override
  String? get backgroundWarning => base.backgroundWarning;
  @override
  DateTime? get nextBackgroundCheckAt => base.nextBackgroundCheckAt;
  @override
  DateTime? get lastSyncAt => base.lastSyncAt;
  @override
  List<String> get serviceWarnings => base.serviceWarnings;
  @override
  String? get recoveryWarning => base.recoveryWarning;
  @override
  String? get operationError => base.operationError;
  @override
  String? get error => base.error;
  @override
  PersonalWorkspace get personal => base.personal;
  @override
  CourseworkGroup? courseworkGroupFor(String assignmentId) =>
      base.courseworkGroupFor(assignmentId);
  @override
  StudyNotebook get notebook => base.notebook;
  @override
  Future<bool> saveReminderRule(List<int> offsetsMinutes) =>
      base.saveReminderRule(offsetsMinutes);
  @override
  Future<void> saveNotificationDetails(bool value) =>
      base.saveNotificationDetails(value);
  @override
  Future<bool> saveBackgroundCheckEnabled(bool enabled) =>
      base.saveBackgroundCheckEnabled(enabled);
  @override
  Future<bool> saveBackgroundCheckIntervalMinutes(int minutes) =>
      base.saveBackgroundCheckIntervalMinutes(minutes);
  @override
  Future<bool> saveNotificationListenerEnabled(bool enabled) =>
      base.saveNotificationListenerEnabled(enabled);
  @override
  Future<bool> saveNewAssignmentReminderEnabled(bool enabled) =>
      base.saveNewAssignmentReminderEnabled(enabled);
  @override
  Future<bool> saveAllowUrgentDeadlineNightBreakthrough(bool enabled) =>
      base.saveAllowUrgentDeadlineNightBreakthrough(enabled);
  @override
  Future<bool> saveDeadlineChannelId(String channelId) =>
      base.saveDeadlineChannelId(channelId);
  @override
  Future<bool> savePersonal(
    PersonalWorkspace Function(PersonalWorkspace) update,
    int expectedEpoch,
  ) => base.savePersonal(update, expectedEpoch);
  @override
  Future<TestDeadlineNotificationOutcome> sendTestDeadlineNotification({
    int delayMillis = 3000,
  }) => base.sendTestDeadlineNotification(delayMillis: delayMillis);
  @override
  Future<bool> showTestManualNotification({Duration delay = Duration.zero}) =>
      base.showTestManualNotification(delay: delay);
  @override
  Future<NotificationChimePreviewResult> previewNotificationChime() =>
      base.previewNotificationChime();
  @override
  Future<ReminderHealth> inspectNotificationHealth() =>
      base.inspectNotificationHealth();
  @override
  Future<BackgroundReminderHealth?> inspectBackgroundReminderHealth() =>
      base.inspectBackgroundReminderHealth();
  @override
  Future<bool> requestNotificationsPermission() =>
      base.requestNotificationsPermission();
  @override
  Future<ReminderHistoryPage> loadReminderHistory({
    int? snapshotMaxId,
    int? beforeId,
    String? category,
    List<ReminderSubjectRef> subjectRefs = const <ReminderSubjectRef>[],
  }) => base.loadReminderHistory(
    snapshotMaxId: snapshotMaxId,
    beforeId: beforeId,
    category: category,
    subjectRefs: subjectRefs,
  );
  @override
  Future<ReminderExplanation> explainReminder({
    required String kind,
    required String id,
  }) => base.explainReminder(kind: kind, id: id);
  @override
  Future<void> retryReminderRecovery() => base.retryReminderRecovery();
  @override
  String saveFeedback(
    bool saved, {
    required String successMessage,
    required String failureMessage,
    Iterable<String>? warnings,
  }) => base.saveFeedback(
    saved,
    successMessage: successMessage,
    failureMessage: failureMessage,
    warnings: warnings,
  );
}

class _StubReminderActions implements ReminderSettingsActions {
  const _StubReminderActions(this._root);
  final StubJournalScope _root;

  @override
  ValueListenable<ReminderScopeSnapshot> get listenable =>
      _root._reminderNotifier;
  @override
  ValueListenable<ReminderSettingsView> get settingsListenable =>
      _root._reminderSettingsNotifier;
  @override
  ValueListenable<ReminderHealthView> get healthListenable =>
      _root._reminderHealthNotifier;
  @override
  ReminderScopeSnapshot get snapshot => _root._reminderNotifier.value;
  @override
  int get accountEpoch => snapshot.accountEpoch;
  @override
  String? get accountHash => snapshot.accountHash;
  @override
  int get nativeSessionEpoch => snapshot.nativeSessionEpoch;
  @override
  bool get isAuthenticated => snapshot.isAuthenticated;
  @override
  bool get isLoading => snapshot.isLoading;
  @override
  int get reminderHistoryGeneration => 0;
  @override
  List<int> get reminderOffsetsMinutes =>
      snapshot.settings.reminderOffsetsMinutes;
  @override
  bool get allowUrgentDeadlineNightBreakthrough =>
      snapshot.settings.allowUrgentDeadlineNightBreakthrough;
  @override
  String get activeDeadlineChannelId =>
      snapshot.settings.activeDeadlineChannelId;
  @override
  bool get isUsingV3DeadlineChannel =>
      snapshot.settings.isUsingV3DeadlineChannel;
  @override
  bool get isUsingV2DeadlineChannel =>
      snapshot.settings.isUsingV2DeadlineChannel;
  @override
  bool get notificationDetails => snapshot.settings.notificationDetails;
  @override
  bool get notificationPrivacyPending => false;
  @override
  int get campusPrivacyCleanupRevision => 0;
  @override
  bool get backgroundCheckEnabled => snapshot.settings.backgroundCheckEnabled;
  @override
  int get backgroundCheckIntervalMinutes =>
      snapshot.settings.backgroundCheckIntervalMinutes;
  @override
  int get autoSyncIntervalMinutes => snapshot.settings.autoSyncIntervalMinutes;
  @override
  bool get notificationListenerEnabled =>
      snapshot.settings.notificationListenerEnabled;
  @override
  bool get newAssignmentReminderEnabled =>
      snapshot.settings.newAssignmentReminderEnabled;
  @override
  String? get backgroundWarning => null;
  @override
  DateTime? get nextBackgroundCheckAt => null;
  @override
  DateTime? get lastSyncAt => null;
  @override
  List<String> get serviceWarnings => const <String>[];
  @override
  String? get recoveryWarning => null;
  @override
  String? get operationError => null;
  @override
  String? get error => null;
  @override
  PersonalWorkspace get personal => PersonalWorkspace();
  @override
  CourseworkGroup? courseworkGroupFor(String assignmentId) => null;
  @override
  StudyNotebook get notebook => StudyNotebook();
  @override
  Future<bool> saveReminderRule(List<int> offsetsMinutes) async => true;
  @override
  Future<void> saveNotificationDetails(bool value) async {}
  @override
  Future<bool> saveBackgroundCheckEnabled(bool enabled) async => true;
  @override
  Future<bool> saveBackgroundCheckIntervalMinutes(int minutes) async => true;
  @override
  Future<bool> saveNotificationListenerEnabled(bool enabled) async => true;
  @override
  Future<bool> saveNewAssignmentReminderEnabled(bool enabled) async => true;
  @override
  Future<bool> saveAllowUrgentDeadlineNightBreakthrough(bool enabled) async =>
      true;
  @override
  Future<bool> saveDeadlineChannelId(String channelId) async => true;
  @override
  Future<bool> savePersonal(
    PersonalWorkspace Function(PersonalWorkspace) update,
    int expectedEpoch,
  ) async => true;
  @override
  Future<TestDeadlineNotificationOutcome> sendTestDeadlineNotification({
    int delayMillis = 3000,
  }) async => const TestDeadlineNotificationOutcome(
    status: TestDeadlineNotificationStatus.scheduled,
  );
  @override
  Future<bool> showTestManualNotification({
    Duration delay = Duration.zero,
  }) async => true;
  @override
  Future<NotificationChimePreviewResult> previewNotificationChime() async =>
      const NotificationChimePreviewResult(played: true);
  @override
  Future<ReminderHealth> inspectNotificationHealth() async =>
      const ReminderHealth(notifications: true, exact: true);
  @override
  Future<BackgroundReminderHealth?> inspectBackgroundReminderHealth() async =>
      null;
  @override
  Future<bool> requestNotificationsPermission() async => true;
  @override
  Future<ReminderHistoryPage> loadReminderHistory({
    int? snapshotMaxId,
    int? beforeId,
    String? category,
    List<ReminderSubjectRef> subjectRefs = const <ReminderSubjectRef>[],
  }) async => ReminderHistoryPage(
    snapshotMaxId: 0,
    items: const <ReminderHistoryItem>[],
    nextBeforeId: null,
    checkedAt: _root._clock(),
    historyGeneration: 0,
  );
  @override
  Future<ReminderExplanation> explainReminder({
    required String kind,
    required String id,
  }) async => ReminderExplanation(
    checkedAt: _root._clock(),
    subjectKind: kind,
    subjectId: id,
    displayName: '',
    categories: const <ReminderCategoryExplanation>[],
    queryWarnings: const <String>[],
  );
  @override
  Future<void> retryReminderRecovery() async {}
  @override
  String saveFeedback(
    bool saved, {
    required String successMessage,
    required String failureMessage,
    Iterable<String>? warnings,
  }) => saved ? successMessage : failureMessage;
}

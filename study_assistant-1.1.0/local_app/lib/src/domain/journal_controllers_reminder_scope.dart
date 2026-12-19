part of 'journal_controllers.dart';

class _ReminderScopeAdapter implements ReminderSettingsActions {
  const _ReminderScopeAdapter(this._root);
  final JournalControllers _root;

  @override
  ValueListenable<ReminderScopeSnapshot> get listenable =>
      _root._reminderFeedNotifier;
  @override
  ValueListenable<ReminderSettingsView> get settingsListenable =>
      _root.reminderController.settingsListenable;
  @override
  ValueListenable<ReminderHealthView> get healthListenable =>
      _root.reminderController.healthListenable;
  @override
  ReminderScopeSnapshot get snapshot => _root._reminderFeedNotifier.value;
  @override
  int get accountEpoch => _root.sessionController.epoch;
  @override
  String? get accountHash => _root.sessionController.accountHash;
  @override
  int get nativeSessionEpoch => _root.sessionController.nativeSessionEpoch;
  @override
  bool get isAuthenticated => _root.sessionController.isAuthenticated;
  @override
  bool get isLoading => _root.operationQueue.isBusy;
  @override
  int get reminderHistoryGeneration =>
      _root.reminderController.reminderHistoryGeneration;
  @override
  List<int> get reminderOffsetsMinutes =>
      _root.reminderController.reminderOffsetsMinutes;
  @override
  bool get allowUrgentDeadlineNightBreakthrough =>
      _root.reminderController.allowUrgentDeadlineNightBreakthrough;
  @override
  String get activeDeadlineChannelId =>
      _root.reminderController.activeDeadlineChannelId;
  @override
  bool get isUsingV3DeadlineChannel =>
      _root.reminderController.isUsingV3DeadlineChannel;
  @override
  bool get isUsingV2DeadlineChannel =>
      _root.reminderController.isUsingV2DeadlineChannel;
  @override
  bool get notificationDetails => _root.reminderController.notificationDetails;
  @override
  bool get notificationPrivacyPending =>
      _root.reminderController.notificationPrivacyPending;
  @override
  int get campusPrivacyCleanupRevision =>
      _root.reminderController.campusPrivacyCleanupRevision;
  @override
  bool get backgroundCheckEnabled =>
      _root.reminderController.backgroundCheckEnabled;
  @override
  int get backgroundCheckIntervalMinutes =>
      _root.reminderController.backgroundCheckIntervalMinutes;
  @override
  int get autoSyncIntervalMinutes =>
      _root.reminderController.autoSyncIntervalMinutes;
  @override
  bool get notificationListenerEnabled =>
      _root.reminderController.notificationListenerEnabled;
  @override
  bool get newAssignmentReminderEnabled =>
      _root.reminderController.newAssignmentReminderEnabled;
  @override
  String? get backgroundWarning => _root.reminderController.backgroundWarning;
  @override
  DateTime? get nextBackgroundCheckAt =>
      _root.reminderController.nextBackgroundCheckAt;
  @override
  DateTime? get lastSyncAt => _root.syncController.lastSyncAt;
  @override
  List<String> get serviceWarnings => _root.reminderController.serviceWarnings;
  @override
  String? get recoveryWarning => _root.accountSessionRepository.recoveryWarning;
  @override
  String? get operationError => _root._operationError;
  @override
  String? get error => _root._combinedError;
  @override
  PersonalWorkspace get personal => _root.personalController.personal;
  @override
  CourseworkGroup? courseworkGroupFor(String assignmentId) =>
      _root.personalController.courseworkGroupFor(assignmentId);
  @override
  StudyNotebook get notebook => _root.personalController.notebook;

  @override
  Future<bool> saveReminderRule(List<int> offsetsMinutes) =>
      _root.reminderController.saveReminderRule(offsetsMinutes);
  @override
  Future<void> saveNotificationDetails(bool value) =>
      _root.reminderController.saveNotificationDetails(value);
  @override
  Future<bool> saveBackgroundCheckEnabled(bool enabled) =>
      _root.reminderController.saveBackgroundCheckEnabled(enabled);
  @override
  Future<bool> saveBackgroundCheckIntervalMinutes(int minutes) =>
      _root.reminderController.saveBackgroundCheckIntervalMinutes(minutes);
  @override
  Future<bool> saveNotificationListenerEnabled(bool enabled) =>
      _root.reminderController.saveNotificationListenerEnabled(enabled);
  @override
  Future<bool> saveNewAssignmentReminderEnabled(bool enabled) =>
      _root.reminderController.saveNewAssignmentReminderEnabled(enabled);
  @override
  Future<bool> saveAllowUrgentDeadlineNightBreakthrough(bool enabled) => _root
      .reminderController
      .saveAllowUrgentDeadlineNightBreakthrough(enabled);
  @override
  Future<bool> saveDeadlineChannelId(String channelId) =>
      _root.reminderController.saveDeadlineChannelId(channelId);
  @override
  Future<bool> savePersonal(
    PersonalWorkspace Function(PersonalWorkspace) update,
    int expectedEpoch,
  ) => _root.personalController.savePersonal(update, expectedEpoch);
  @override
  Future<TestDeadlineNotificationOutcome> sendTestDeadlineNotification({
    int delayMillis = 3000,
  }) => _root.reminderController.sendTestDeadlineNotification(
    delayMillis: delayMillis,
  );
  @override
  Future<bool> showTestManualNotification({Duration delay = Duration.zero}) =>
      _root.reminderController.showTestManualNotification(delay: delay);
  @override
  Future<NotificationChimePreviewResult> previewNotificationChime() =>
      _root.reminderController.previewNotificationChime();
  @override
  Future<ReminderHealth> inspectNotificationHealth() =>
      _root.reminderController.inspectNotificationHealth();
  @override
  Future<BackgroundReminderHealth?> inspectBackgroundReminderHealth() =>
      _root.reminderController.inspectBackgroundReminderHealth();
  @override
  Future<bool> requestNotificationsPermission() =>
      _root.reminderController.requestNotificationsPermission();
  @override
  Future<ReminderHistoryPage> loadReminderHistory({
    int? snapshotMaxId,
    int? beforeId,
    String? category,
    List<ReminderSubjectRef> subjectRefs = const <ReminderSubjectRef>[],
  }) => _root.reminderController.loadReminderHistory(
    snapshotMaxId: snapshotMaxId,
    beforeId: beforeId,
    category: category,
    subjectRefs: subjectRefs,
  );
  @override
  Future<ReminderExplanation> explainReminder({
    required String kind,
    required String id,
  }) => _root.reminderController.explainReminder(kind: kind, id: id);
  @override
  Future<void> retryReminderRecovery() =>
      _root.reminderController.retryReminderRecovery();
  @override
  String saveFeedback(
    bool saved, {
    required String successMessage,
    required String failureMessage,
    Iterable<String>? warnings,
  }) => _root._formatSaveFeedback(
    saved,
    successMessage: successMessage,
    failureMessage: failureMessage,
    warnings: warnings,
  );
}

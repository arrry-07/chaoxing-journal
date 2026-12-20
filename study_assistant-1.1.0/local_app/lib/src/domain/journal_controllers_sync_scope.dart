part of 'journal_controllers.dart';

class _SyncScopeAdapter implements SyncStatusFeed {
  const _SyncScopeAdapter(this._root);
  final JournalControllers _root;

  @override
  ValueListenable<SyncStatusSnapshot> get listenable => _root._syncFeedNotifier;
  @override
  SyncStatusSnapshot get snapshot => _root._syncFeedNotifier.value;
  @override
  int get accountEpoch => _root.sessionController.epoch;
  @override
  String? get accountHash => _root.sessionController.accountHash;
  @override
  bool get isAuthenticated => _root.sessionController.isAuthenticated;
  @override
  bool get isLoading => _root.operationQueue.isBusy;
  @override
  SyncReport get syncReport => _root.syncController.syncReport;
  @override
  String get syncSummary => _root.syncController.syncSummary;
  @override
  DateTime? get lastSyncAt => _root.syncController.lastSyncAt;
  @override
  bool get hadCacheBeforeLastSync =>
      _root.syncController.hadCacheBeforeLastSync;
  @override
  bool get isChapterSyncing => _root.syncController.isChapterSyncing;
  @override
  String? get chapterSyncProgressText =>
      _root.syncController.chapterSyncProgressText;
  @override
  List<AssignmentChange> get changes => _root.syncController.changes;
  @override
  QuickRefreshDiscovery? get lastQuickRefreshDiscovery =>
      _root.syncController.lastQuickRefreshDiscovery;
  @override
  String? get returnCheckMessage => _root.syncController.returnCheckMessage;
  @override
  ReturnCheckConfirmation? get pendingReturnConfirmation =>
      _root.syncController.pendingReturnConfirmation;
  @override
  bool get hasNonQuietServiceWarning => _root._hasNonQuietServiceWarning;
  @override
  bool get hasWidgetWarningOnly => _root._hasWidgetWarningOnly;
  @override
  List<String> get serviceWarnings => _root.reminderController.serviceWarnings;
  @override
  String? get recoveryWarning => _root.accountSessionRepository.recoveryWarning;
  @override
  String? get operationError => _root._operationError;
  @override
  String? get error => _root._combinedError;
  @override
  SyncDiagnostics get syncDiagnostics => _root.syncController.syncDiagnostics;
  @override
  Map<String, ({int count, int elapsedMs, int httpFailures})>
  get syncRequestTimings => _root.syncController.syncRequestTimings;
  @override
  Map<String, String> get knownCourseNamesByKey => _root._knownCourseNamesByKey;
  @override
  String exportSanitizedSyncDiagnostics() =>
      _root.syncController.exportSanitizedSyncDiagnostics();
  @override
  ReturnCheckConfirmation? consumeReturnCheckConfirmation() =>
      _root.syncController.consumeReturnCheckConfirmation();
  @override
  void beginAssignmentVisit(String id) =>
      _root.syncController.beginAssignmentVisit(id);
  @override
  void cancelAssignmentVisit(String id) =>
      _root.syncController.cancelAssignmentVisit(id);
  @override
  void markAssignmentVisitLeftApp() =>
      _root.syncController.markAssignmentVisitLeftApp();
  @override
  void dismissReturnCheck() => _root.syncController.dismissReturnCheck();
  @override
  Future<void> checkReturnedAssignment() =>
      _root.syncController.checkReturnedAssignment();
  @override
  Future<bool> runDueAutoSync({DateTime? now}) =>
      _root.syncController.runDueAutoSync(now: now);
  @override
  void cancelSynchronization() => _root.syncController.cancelSynchronization();
  @override
  Future<void> syncAssignments() => _root.syncController.syncAssignments();
  @override
  Future<void> syncDeepCheck() => _root.syncController.syncDeepCheck();
  @override
  Future<void> syncAllTerms() => _root.syncController.syncAllTerms();
  @override
  Future<void> refreshSingleCourse(String courseKey) =>
      _root.syncController.refreshSingleCourse(courseKey);
  @override
  Future<void> syncTargetedCourses(Set<String> courseKeys) =>
      _root.syncController.syncTargetedCourses(courseKeys);
  @override
  Future<void> retryLastSyncAfterVerification() =>
      _root.syncController.retryLastSyncAfterVerification();
  @override
  Future<bool> verifySessionInBrowser({bool courseInspection = false}) => _root
      .syncController
      .verifySessionInBrowser(courseInspection: courseInspection);
  @override
  Future<bool> syncCourseChapters({String? courseKey}) =>
      _root.syncController.syncCourseChapters(courseKey: courseKey);
  @override
  Assignment? findAssignment(String assignmentId) =>
      _root.personalController.findAssignment(assignmentId);
  @override
  Assignment? findAnyAssignment(String assignmentId) =>
      _root.personalController.findAnyAssignment(assignmentId);
}

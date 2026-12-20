part of 'fake_journal_scope.dart';

class DelegatingSyncStatusFeed implements SyncStatusFeed {
  DelegatingSyncStatusFeed(this.base, {this.pulse});
  final SyncStatusFeed base;
  final Listenable? pulse;

  late final ValueListenable<SyncStatusSnapshot> _listenable =
      PulseValueListenable<SyncStatusSnapshot>(
        base.listenable,
        pulse,
        () => snapshot,
      );

  @override
  ValueListenable<SyncStatusSnapshot> get listenable => _listenable;
  @override
  SyncStatusSnapshot get snapshot {
    final s = base.snapshot.syncState;
    return SyncStatusSnapshot(
      syncState: SyncStateSnapshot(
        isSyncing: isLoading,
        isAutoSyncRunning: s.isAutoSyncRunning,
        isChapterSyncing: isChapterSyncing,
        chapterSyncProgressText: chapterSyncProgressText,
        syncReport: syncReport,
        syncSummary: syncSummary,
        lastSyncAt: lastSyncAt,
        effectiveLastSyncAt: lastSyncAt,
        lastSyncAttemptAt: s.lastSyncAttemptAt,
        serverBackoffUntil: s.serverBackoffUntil,
        pendingVersionUpgradeRefresh: s.pendingVersionUpgradeRefresh,
        hadCacheBeforeLastSync: hadCacheBeforeLastSync,
        homeSyncProgress: s.homeSyncProgress,
        homePreviewAssignments: s.homePreviewAssignments,
        homePendingDeadlineIds: s.homePendingDeadlineIds,
        changes: changes,
        lastQuickRefreshDiscovery: lastQuickRefreshDiscovery,
        returnCheck: ReturnCheckState(
          message: returnCheckMessage,
          pendingConfirmation: pendingReturnConfirmation,
        ),
        error: s.error,
      ),
      accountEpoch: accountEpoch,
      accountHash: accountHash,
      isAuthenticated: isAuthenticated,
      isLoading: isLoading,
      hasNonQuietServiceWarning: hasNonQuietServiceWarning,
      hasWidgetWarningOnly: hasWidgetWarningOnly,
      serviceWarnings: serviceWarnings,
      recoveryWarning: recoveryWarning,
      operationError: operationError,
      error: error,
    );
  }

  @override
  int get accountEpoch => base.accountEpoch;
  @override
  String? get accountHash => base.accountHash;
  @override
  bool get isAuthenticated => base.isAuthenticated;
  @override
  bool get isLoading => base.isLoading;
  @override
  SyncReport get syncReport => base.syncReport;
  @override
  String get syncSummary => base.syncSummary;
  @override
  DateTime? get lastSyncAt => base.lastSyncAt;
  @override
  bool get hadCacheBeforeLastSync => base.hadCacheBeforeLastSync;
  @override
  bool get isChapterSyncing => base.isChapterSyncing;
  @override
  String? get chapterSyncProgressText => base.chapterSyncProgressText;
  @override
  List<AssignmentChange> get changes => base.changes;
  @override
  QuickRefreshDiscovery? get lastQuickRefreshDiscovery =>
      base.lastQuickRefreshDiscovery;
  @override
  String? get returnCheckMessage => base.returnCheckMessage;
  @override
  ReturnCheckConfirmation? get pendingReturnConfirmation =>
      base.pendingReturnConfirmation;
  @override
  bool get hasNonQuietServiceWarning => base.hasNonQuietServiceWarning;
  @override
  bool get hasWidgetWarningOnly => base.hasWidgetWarningOnly;
  @override
  List<String> get serviceWarnings => base.serviceWarnings;
  @override
  String? get recoveryWarning => base.recoveryWarning;
  @override
  String? get operationError => base.operationError;
  @override
  String? get error => base.error;
  @override
  SyncDiagnostics get syncDiagnostics => base.syncDiagnostics;
  @override
  Map<String, ({int count, int elapsedMs, int httpFailures})>
  get syncRequestTimings => base.syncRequestTimings;
  @override
  Map<String, String> get knownCourseNamesByKey => base.knownCourseNamesByKey;
  @override
  String exportSanitizedSyncDiagnostics() =>
      base.exportSanitizedSyncDiagnostics();
  @override
  ReturnCheckConfirmation? consumeReturnCheckConfirmation() =>
      base.consumeReturnCheckConfirmation();
  @override
  void beginAssignmentVisit(String id) => base.beginAssignmentVisit(id);
  @override
  void cancelAssignmentVisit(String id) => base.cancelAssignmentVisit(id);
  @override
  void markAssignmentVisitLeftApp() => base.markAssignmentVisitLeftApp();
  @override
  void dismissReturnCheck() => base.dismissReturnCheck();
  @override
  Future<void> checkReturnedAssignment() => base.checkReturnedAssignment();
  @override
  Future<bool> runDueAutoSync({DateTime? now}) => base.runDueAutoSync(now: now);
  @override
  void cancelSynchronization() => base.cancelSynchronization();
  @override
  Future<void> syncAssignments() => base.syncAssignments();
  @override
  Future<void> syncDeepCheck() => base.syncDeepCheck();
  @override
  Future<void> syncAllTerms() => base.syncAllTerms();
  @override
  Future<void> refreshSingleCourse(String courseKey) =>
      base.refreshSingleCourse(courseKey);
  @override
  Future<void> syncTargetedCourses(Set<String> courseKeys) =>
      base.syncTargetedCourses(courseKeys);
  @override
  Future<void> retryLastSyncAfterVerification() =>
      base.retryLastSyncAfterVerification();
  @override
  Future<bool> verifySessionInBrowser({bool courseInspection = false}) =>
      base.verifySessionInBrowser(courseInspection: courseInspection);
  @override
  Future<bool> syncCourseChapters({String? courseKey}) =>
      base.syncCourseChapters(courseKey: courseKey);
  @override
  Assignment? findAssignment(String assignmentId) =>
      base.findAssignment(assignmentId);
  @override
  Assignment? findAnyAssignment(String assignmentId) =>
      base.findAnyAssignment(assignmentId);
}

class _StubSyncFeed implements SyncStatusFeed {
  const _StubSyncFeed(this._root);
  final StubJournalScope _root;

  @override
  ValueListenable<SyncStatusSnapshot> get listenable => _root._syncNotifier;
  @override
  SyncStatusSnapshot get snapshot => _root._syncNotifier.value;
  @override
  int get accountEpoch => snapshot.accountEpoch;
  @override
  String? get accountHash => snapshot.accountHash;
  @override
  bool get isAuthenticated => snapshot.isAuthenticated;
  @override
  bool get isLoading => snapshot.isLoading;
  @override
  SyncReport get syncReport => snapshot.syncReport;
  @override
  String get syncSummary => snapshot.syncSummary;
  @override
  DateTime? get lastSyncAt => snapshot.lastSyncAt;
  @override
  bool get hadCacheBeforeLastSync => false;
  @override
  bool get isChapterSyncing => false;
  @override
  String? get chapterSyncProgressText => null;
  @override
  List<AssignmentChange> get changes => const <AssignmentChange>[];
  @override
  QuickRefreshDiscovery? get lastQuickRefreshDiscovery => null;
  @override
  String? get returnCheckMessage => null;
  @override
  ReturnCheckConfirmation? get pendingReturnConfirmation => null;
  @override
  bool get hasNonQuietServiceWarning => false;
  @override
  bool get hasWidgetWarningOnly => false;
  @override
  List<String> get serviceWarnings => const <String>[];
  @override
  String? get recoveryWarning => null;
  @override
  String? get operationError => null;
  @override
  String? get error => null;
  @override
  SyncDiagnostics get syncDiagnostics => const SyncDiagnostics();
  @override
  Map<String, ({int count, int elapsedMs, int httpFailures})>
  get syncRequestTimings => const {};
  @override
  Map<String, String> get knownCourseNamesByKey => <String, String>{
    for (final item in _root._assignments)
      if (item.courseKey != null && item.courseName.trim().isNotEmpty)
        item.courseKey!: item.courseName.trim(),
    for (final course in _root._courses)
      if (course.name.trim().isNotEmpty) course.key: course.name.trim(),
  };
  @override
  String exportSanitizedSyncDiagnostics() => '';
  @override
  ReturnCheckConfirmation? consumeReturnCheckConfirmation() => null;
  @override
  void beginAssignmentVisit(String id) {}
  @override
  void cancelAssignmentVisit(String id) {}
  @override
  void markAssignmentVisitLeftApp() {}
  @override
  void dismissReturnCheck() {}
  @override
  Future<void> checkReturnedAssignment() async {}
  @override
  Future<bool> runDueAutoSync({DateTime? now}) async => false;
  @override
  void cancelSynchronization() {}
  @override
  Future<void> syncAssignments() async {}
  @override
  Future<void> syncDeepCheck() async {}
  @override
  Future<void> syncAllTerms() async {}
  @override
  Future<void> refreshSingleCourse(String courseKey) async {}
  @override
  Future<void> syncTargetedCourses(Set<String> courseKeys) async {}
  @override
  Future<void> retryLastSyncAfterVerification() async {}
  @override
  Future<bool> verifySessionInBrowser({bool courseInspection = false}) async =>
      false;
  @override
  Future<bool> syncCourseChapters({String? courseKey}) async => false;
  @override
  Assignment? findAssignment(String assignmentId) =>
      _root.home.findAssignment(assignmentId);
  @override
  Assignment? findAnyAssignment(String assignmentId) =>
      _root.home.findAnyAssignment(assignmentId);
}

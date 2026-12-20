part of 'journal_controllers.dart';

class _HomeScopeAdapter implements HomeCourseworkFeed {
  const _HomeScopeAdapter(this._root);
  final JournalControllers _root;

  @override
  ValueListenable<HomeCourseworkSnapshot> get listenable =>
      _root._homeFeedNotifier;
  @override
  HomeCourseworkSnapshot get snapshot => _root._homeFeedNotifier.value;
  @override
  int get accountEpoch => _root.sessionController.epoch;
  @override
  String? get account => _root.sessionController.account;
  @override
  String? get accountHash => _root.sessionController.accountHash;
  @override
  bool get isAuthenticated => _root.sessionController.isAuthenticated;
  @override
  bool get isLoading => _root.operationQueue.isBusy;
  @override
  bool get allowUrgentDeadlineNightBreakthrough =>
      _root.reminderController.allowUrgentDeadlineNightBreakthrough;
  @override
  String? get pinSaveError => _root.personalController.pinSaveErrorMessage;
  @override
  String? get operationError => _root._operationError;
  @override
  String? get error => _root._combinedError;
  @override
  String? get recoveryWarning => _root.accountSessionRepository.recoveryWarning;
  @override
  List<String> get serviceWarnings => _root.reminderController.serviceWarnings;
  @override
  List<String> get manualSaveWarnings =>
      _root.reminderController.manualSaveWarnings;

  @override
  List<Assignment> get assignments => _root.syncController.assignments;
  @override
  List<Assignment> get visibleAssignments =>
      _root.syncController.visibleAssignments;
  @override
  List<Assignment> get hiddenAssignments =>
      _root.syncController.hiddenAssignments;
  @override
  List<Assignment> get courseAssignments =>
      _root.personalController.courseAssignments;
  @override
  List<Assignment> get statsAssignments =>
      _root.personalController.statsAssignments;
  @override
  List<Assignment> get homeDisplayAssignments =>
      _root.syncController.homeDisplayAssignments;
  @override
  List<Assignment> get homeCatalogAssignments =>
      _root.syncController.homeCatalogAssignments;
  @override
  AssignmentDisplayIndex get homeDisplayIndex =>
      _root.syncController.homeDisplayIndex;
  @override
  AssignmentSyncProgress? get homeSyncProgress =>
      _root.syncController.homeSyncProgress;
  @override
  List<CourseworkGroup> get localRecordGroups =>
      _root.personalController.localRecordGroups;
  @override
  List<CourseworkGroup> get courseworkGroups =>
      _root.personalController.courseworkGroups;
  @override
  List<CourseworkGroup> get hiddenCourseworkGroups =>
      _root.personalController.hiddenCourseworkGroups;
  @override
  List<CourseworkGroup> get localCourseTaskGroups =>
      _root.personalController.localCourseTaskGroups;
  @override
  List<CourseRef> get courses => _root.syncController.courses;
  @override
  CourseTermCatalog get termCatalog => _root.personalController.termCatalog;
  @override
  CourseTermPreferences get courseTermPreferences =>
      _root.personalController.courseTermPreferences;
  @override
  HomeFilters get homeFilters => _root.personalController.homeFilters;
  @override
  PinnedAssignments get pinnedAssignments =>
      _root.personalController.pinnedAssignments;
  @override
  List<String> get pinnedKeys => _root.personalController.pinnedKeys;
  @override
  bool get hasManualPinOrder => _root.personalController.hasManualPinOrder;
  @override
  LocalCourseworkState get courseworkState =>
      _root.personalController.courseworkState;
  @override
  PersonalWorkspace get personal => _root.personalController.personal;
  @override
  StudyNotebook get notebook => _root.personalController.notebook;
  @override
  Map<String, Assignment> get dailyPlanAssignmentLookup =>
      _root.personalController.dailyPlanAssignmentLookup;

  @override
  bool follows(String courseKey) => _root.personalController.follows(courseKey);
  @override
  bool isCourseActive(String courseKey) =>
      _root.personalController.isCourseActive(courseKey);
  @override
  List<Assignment> statsAssignmentsForScope(
    CourseTermScope scope, {
    DateTime? now,
  }) => _root.personalController.statsAssignmentsForScope(scope, now: now);
  @override
  List<Assignment> homeCatalogAssignmentsWithSelectedCourse(
    String? selectedCourseKey,
  ) => _root.personalController.homeCatalogAssignmentsWithSelectedCourse(
    selectedCourseKey,
  );
  @override
  CourseworkGroup? courseworkGroupFor(String assignmentId) =>
      _root.personalController.courseworkGroupFor(assignmentId);
  @override
  Assignment? findAssignment(String assignmentId) =>
      _root.personalController.findAssignment(assignmentId);
  @override
  Assignment? findAnyAssignment(String assignmentId) =>
      _root.personalController.findAnyAssignment(assignmentId);
  @override
  Assignment? assignmentForDailyPlan(String assignmentId) =>
      _root.personalController.assignmentForDailyPlan(assignmentId);
  @override
  bool isHomeDeadlinePending(String assignmentId) =>
      _root.syncController.isHomeDeadlinePending(assignmentId);
  @override
  bool isHomeAssignmentPreviewOnly(String assignmentId) =>
      _root.syncController.isHomeAssignmentPreviewOnly(assignmentId);
  @override
  LocalCourseworkEntry? courseworkEntryFor(Assignment assignment) =>
      _root.personalController.courseworkEntryFor(assignment);
  @override
  CourseworkDeadline? effectiveDeadlineFor(Assignment assignment) =>
      _root.personalController.effectiveDeadlineFor(assignment);
  @override
  DateTime? manualDeadlineFor(Assignment assignment) =>
      _root.personalController.manualDeadlineFor(assignment);
  @override
  bool isLocallyCompleted(Assignment assignment) =>
      _root.personalController.isLocallyCompleted(assignment);
  @override
  bool isEffectivelyCompleted(Assignment assignment) =>
      _root.personalController.isEffectivelyCompleted(assignment);
  @override
  AssignmentChange? latestDeadlineChangeFor(Assignment assignment) =>
      _root.personalController.latestDeadlineChangeFor(assignment);
  @override
  AssignmentChange? activeDeadlineAlertFor(Assignment assignment) =>
      _root.personalController.activeDeadlineAlertFor(assignment);
  @override
  bool isPinned(Assignment assignment) =>
      _root.personalController.isPinned(assignment);
  @override
  bool canTogglePin(Assignment assignment) =>
      _root.personalController.canTogglePin(assignment);
  @override
  bool isManualPinned(ManualEntry entry) =>
      _root.personalController.isManualPinned(entry);
  @override
  bool canToggleManualPin(ManualEntry entry) =>
      _root.personalController.canToggleManualPin(entry);

  @override
  Future<bool> saveHomeFilters(HomeFilters next, int expectedEpoch) =>
      _root.personalController.saveHomeFilters(next, expectedEpoch);
  @override
  Future<bool> togglePin(Assignment assignment) =>
      _root.personalController.togglePin(assignment);
  @override
  Future<bool> toggleManualPin(ManualEntry entry) =>
      _root.personalController.toggleManualPin(entry);
  @override
  Future<bool> reorderPinned(List<String> visibleOrderedKeys) =>
      _root.personalController.reorderPinned(visibleOrderedKeys);
  @override
  Future<bool> setManualDeadline(Assignment assignment, DateTime? at) =>
      _root.personalController.setManualDeadline(assignment, at);
  @override
  Future<bool> setLocallyCompleted(Assignment assignment, bool completed) =>
      _root.personalController.setLocallyCompleted(assignment, completed);
  @override
  Future<bool> acknowledgeDeadlineAlert(String changeId) =>
      _root.personalController.acknowledgeDeadlineAlert(changeId);
  @override
  Future<void> updateCompletion(String assignmentId, bool completed) =>
      setAssignmentsHidden(<String>[assignmentId], completed);
  @override
  Future<bool> hideAssignment(String assignmentId) =>
      setAssignmentsHidden(<String>[assignmentId], true);
  @override
  Future<bool> setAssignmentsHidden(
    Iterable<String> assignmentIds,
    bool hidden,
  ) => _root.personalController.setAssignmentsHidden(assignmentIds, hidden);
  @override
  Future<bool> setCourseworkGroupHidden(CourseworkGroup group, bool hidden) =>
      setAssignmentsHidden(
        group.sources.map((assignment) => assignment.id),
        hidden,
      );
  @override
  Future<bool> savePersonal(
    PersonalWorkspace Function(PersonalWorkspace) update,
    int expectedEpoch,
  ) => _root.personalController.savePersonal(update, expectedEpoch);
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

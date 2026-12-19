part of 'fake_journal_scope.dart';

class DelegatingHomeCourseworkFeed implements HomeCourseworkFeed {
  DelegatingHomeCourseworkFeed(this.base, {this.pulse});
  final HomeCourseworkFeed base;
  final Listenable? pulse;

  late final ValueListenable<HomeCourseworkSnapshot> _listenable =
      PulseValueListenable<HomeCourseworkSnapshot>(base.listenable, pulse);

  @override
  ValueListenable<HomeCourseworkSnapshot> get listenable => _listenable;
  @override
  HomeCourseworkSnapshot get snapshot => base.snapshot;
  @override
  int get accountEpoch => base.accountEpoch;
  @override
  String? get account => base.account;
  @override
  String? get accountHash => base.accountHash;
  @override
  bool get isAuthenticated => base.isAuthenticated;
  @override
  bool get isLoading => base.isLoading;
  @override
  bool get allowUrgentDeadlineNightBreakthrough =>
      base.allowUrgentDeadlineNightBreakthrough;
  @override
  String? get pinSaveError => base.pinSaveError;
  @override
  String? get operationError => base.operationError;
  @override
  String? get error => base.error;
  @override
  String? get recoveryWarning => base.recoveryWarning;
  @override
  List<String> get serviceWarnings => base.serviceWarnings;
  @override
  List<String> get manualSaveWarnings => base.manualSaveWarnings;
  @override
  List<Assignment> get assignments => base.assignments;
  @override
  List<Assignment> get visibleAssignments {
    final ca = courseAssignments;
    if (!identical(ca, base.courseAssignments)) {
      return AssignmentQuery.currentDisplay(
        ca,
        DateTime.now(),
        coursework: isAuthenticated
            ? courseworkState
            : const LocalCourseworkState.empty(),
      );
    }
    return base.visibleAssignments;
  }

  @override
  List<Assignment> get hiddenAssignments => base.hiddenAssignments;
  @override
  List<Assignment> get courseAssignments {
    if (!identical(courses, base.courses)) {
      final visible = assignments;
      final hidden = hiddenAssignments;
      final hiddenIds = hidden.map((assignment) => assignment.id).toSet();
      final groups = AssignmentGrouping.group(
        AssignmentQuery.scope(<Assignment>[
              ...visible,
              ...hidden,
            ], const <String>{})
            .where(
              (assignment) =>
                  assignment.courseKey == null ||
                  isCourseActive(assignment.courseKey!),
            )
            .toList(),
        hiddenIds: hiddenIds,
      );
      return List<Assignment>.unmodifiable(<Assignment>[
        for (final group in groups)
          if (!group.hidden) ...group.sources,
      ]);
    }
    return base.courseAssignments;
  }

  @override
  List<Assignment> get statsAssignments => base.statsAssignments;
  @override
  List<Assignment> get homeDisplayAssignments {
    final cat = homeCatalogAssignments;
    if (!identical(cat, base.homeCatalogAssignments)) {
      return AssignmentQuery.currentDisplay(
        cat,
        DateTime.now(),
        index: homeDisplayIndex,
        coursework: isAuthenticated
            ? courseworkState
            : const LocalCourseworkState.empty(),
      );
    }
    return base.homeDisplayAssignments;
  }

  @override
  List<Assignment> get homeCatalogAssignments {
    final ca = courseAssignments;
    if (!identical(ca, base.courseAssignments)) {
      return List<Assignment>.unmodifiable(
        AssignmentQuery.scope(ca, const <String>{}),
      );
    }
    return base.homeCatalogAssignments;
  }

  @override
  AssignmentDisplayIndex get homeDisplayIndex {
    final cat = homeCatalogAssignments;
    if (!identical(cat, base.homeCatalogAssignments)) {
      return AssignmentDisplayIndex.from(cat);
    }
    return base.homeDisplayIndex;
  }

  @override
  AssignmentSyncProgress? get homeSyncProgress => base.homeSyncProgress;
  @override
  List<CourseworkGroup> get localRecordGroups => base.localRecordGroups;
  @override
  List<CourseworkGroup> get courseworkGroups {
    final ca = courseAssignments;
    if (!identical(ca, base.courseAssignments)) {
      return List<CourseworkGroup>.unmodifiable(AssignmentGrouping.group(ca));
    }
    return base.courseworkGroups;
  }

  @override
  List<CourseworkGroup> get hiddenCourseworkGroups =>
      base.hiddenCourseworkGroups;
  @override
  List<CourseworkGroup> get localCourseTaskGroups => base.localCourseTaskGroups;
  @override
  List<CourseRef> get courses => base.courses;
  @override
  CourseTermCatalog get termCatalog {
    final c = courses;
    if (!identical(c, base.courses)) {
      final visible = assignments;
      final hidden = hiddenAssignments;
      return CourseTermCatalog.build(
        courses: c,
        assignments: <Assignment>[...visible, ...hidden],
        notices: const <CourseNotice>[],
        preferences: courseTermPreferences,
        now: DateTime.now(),
        coursework: courseworkState,
        unfollowedCourseKeys: const <String>{},
        hiddenAssignmentIds: <String>{for (final a in hidden) a.id},
        changes: const <AssignmentChange>[],
      );
    }
    final ca = courseAssignments;
    if (!identical(ca, base.courseAssignments)) {
      return CourseTermCatalog.build(
        courses: c,
        assignments: ca,
        notices: const <CourseNotice>[],
        preferences: courseTermPreferences,
        now: DateTime.now(),
        coursework: courseworkState,
        unfollowedCourseKeys: const <String>{},
        hiddenAssignmentIds: const <String>{},
        changes: const <AssignmentChange>[],
      );
    }
    return base.termCatalog;
  }

  @override
  CourseTermPreferences get courseTermPreferences => base.courseTermPreferences;
  @override
  HomeFilters get homeFilters => base.homeFilters;
  @override
  PinnedAssignments get pinnedAssignments => base.pinnedAssignments;
  @override
  List<String> get pinnedKeys => base.pinnedKeys;
  @override
  bool get hasManualPinOrder => base.hasManualPinOrder;
  @override
  LocalCourseworkState get courseworkState => base.courseworkState;
  @override
  PersonalWorkspace get personal => base.personal;
  @override
  StudyNotebook get notebook => base.notebook;
  @override
  Map<String, Assignment> get dailyPlanAssignmentLookup {
    final baseLookup = base.dailyPlanAssignmentLookup;
    if (baseLookup.isNotEmpty) return baseLookup;
    final ca = courseAssignments;
    final cat = homeCatalogAssignments;
    if (ca.isEmpty && cat.isEmpty) return baseLookup;
    return Map<String, Assignment>.unmodifiable(<String, Assignment>{
      for (final a in ca) a.id: a,
      for (final a in cat) a.id: a,
    });
  }

  @override
  bool follows(String courseKey) => base.follows(courseKey);
  @override
  bool isCourseActive(String courseKey) {
    if (!identical(courses, base.courses)) {
      return follows(courseKey) && termCatalog.isActiveOrRecalled(courseKey);
    }
    return base.isCourseActive(courseKey);
  }

  @override
  List<Assignment> statsAssignmentsForScope(
    CourseTermScope scope, {
    DateTime? now,
  }) => base.statsAssignmentsForScope(scope, now: now);
  @override
  List<Assignment> homeCatalogAssignmentsWithSelectedCourse(
    String? selectedCourseKey,
  ) {
    final cat = homeCatalogAssignments;
    if (!identical(cat, base.homeCatalogAssignments) ||
        !identical(courses, base.courses)) {
      final catalog = termCatalog;
      if (selectedCourseKey == null ||
          !follows(selectedCourseKey) ||
          catalog.isBlocked(selectedCourseKey) ||
          catalog.isActiveOrRecalled(selectedCourseKey)) {
        return cat;
      }
      final activeIds = <String>{for (final a in cat) a.id};
      final extra = <Assignment>[];
      for (final group in localRecordGroups) {
        if (group.hidden) continue;
        if (group.primary.courseKey != selectedCourseKey) continue;
        for (final source in group.sources) {
          if (!activeIds.contains(source.id)) {
            extra.add(source);
          }
        }
      }
      if (extra.isEmpty) return cat;
      return List<Assignment>.unmodifiable(<Assignment>[...cat, ...extra]);
    }
    return base.homeCatalogAssignmentsWithSelectedCourse(selectedCourseKey);
  }

  @override
  CourseworkGroup? courseworkGroupFor(String assignmentId) {
    final fromBase = base.courseworkGroupFor(assignmentId);
    if (fromBase != null) return fromBase;
    final ca = courseAssignments;
    if (!identical(ca, base.courseAssignments)) {
      for (final group in AssignmentGrouping.group(ca)) {
        if (group.sources.any((a) => a.id == assignmentId)) return group;
      }
    }
    final single = findAssignment(assignmentId);
    if (single != null) {
      return AssignmentGrouping.group(<Assignment>[single]).firstOrNull;
    }
    return null;
  }

  @override
  Assignment? findAssignment(String assignmentId) =>
      base.findAssignment(assignmentId);
  @override
  Assignment? findAnyAssignment(String assignmentId) =>
      findAssignment(assignmentId) ?? base.findAnyAssignment(assignmentId);
  @override
  Assignment? assignmentForDailyPlan(String assignmentId) =>
      base.assignmentForDailyPlan(assignmentId) ??
      findAssignment(assignmentId) ??
      dailyPlanAssignmentLookup[assignmentId];
  @override
  bool isHomeDeadlinePending(String assignmentId) =>
      base.isHomeDeadlinePending(assignmentId);
  @override
  bool isHomeAssignmentPreviewOnly(String assignmentId) =>
      base.isHomeAssignmentPreviewOnly(assignmentId);
  @override
  LocalCourseworkEntry? courseworkEntryFor(Assignment assignment) =>
      base.courseworkEntryFor(assignment);
  @override
  CourseworkDeadline? effectiveDeadlineFor(Assignment assignment) =>
      base.effectiveDeadlineFor(assignment);
  @override
  DateTime? manualDeadlineFor(Assignment assignment) =>
      base.manualDeadlineFor(assignment);
  @override
  bool isLocallyCompleted(Assignment assignment) =>
      base.isLocallyCompleted(assignment);
  @override
  bool isEffectivelyCompleted(Assignment assignment) =>
      base.isEffectivelyCompleted(assignment);
  @override
  AssignmentChange? latestDeadlineChangeFor(Assignment assignment) =>
      base.latestDeadlineChangeFor(assignment);
  @override
  AssignmentChange? activeDeadlineAlertFor(Assignment assignment) =>
      base.activeDeadlineAlertFor(assignment);
  @override
  bool isPinned(Assignment assignment) => base.isPinned(assignment);
  @override
  bool canTogglePin(Assignment assignment) => base.canTogglePin(assignment);
  @override
  bool isManualPinned(ManualEntry entry) => base.isManualPinned(entry);
  @override
  bool canToggleManualPin(ManualEntry entry) => base.canToggleManualPin(entry);
  @override
  Future<bool> saveHomeFilters(HomeFilters next, int expectedEpoch) =>
      base.saveHomeFilters(next, expectedEpoch);
  @override
  Future<bool> togglePin(Assignment assignment) => base.togglePin(assignment);
  @override
  Future<bool> toggleManualPin(ManualEntry entry) =>
      base.toggleManualPin(entry);
  @override
  Future<bool> reorderPinned(List<String> visibleOrderedKeys) =>
      base.reorderPinned(visibleOrderedKeys);
  @override
  Future<bool> setManualDeadline(Assignment assignment, DateTime? at) =>
      base.setManualDeadline(assignment, at);
  @override
  Future<bool> setLocallyCompleted(Assignment assignment, bool completed) =>
      base.setLocallyCompleted(assignment, completed);
  @override
  Future<bool> acknowledgeDeadlineAlert(String changeId) =>
      base.acknowledgeDeadlineAlert(changeId);
  @override
  Future<void> updateCompletion(String assignmentId, bool completed) =>
      base.updateCompletion(assignmentId, completed);
  @override
  Future<bool> hideAssignment(String assignmentId) =>
      base.hideAssignment(assignmentId);
  @override
  Future<bool> setAssignmentsHidden(
    Iterable<String> assignmentIds,
    bool hidden,
  ) => base.setAssignmentsHidden(assignmentIds, hidden);
  @override
  Future<bool> setCourseworkGroupHidden(CourseworkGroup group, bool hidden) =>
      base.setCourseworkGroupHidden(group, hidden);
  @override
  Future<bool> savePersonal(
    PersonalWorkspace Function(PersonalWorkspace) update,
    int expectedEpoch,
  ) => base.savePersonal(update, expectedEpoch);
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

class _StubHomeFeed implements HomeCourseworkFeed {
  const _StubHomeFeed(this._root);
  final StubJournalScope _root;

  CourseTermCatalog get _catalog => CourseTermCatalog.build(
    courses: _root._courses,
    assignments: _root._assignments,
    notices: const <CourseNotice>[],
    preferences: const CourseTermPreferences.empty(),
    now: _root._clock(),
  );

  AssignmentDisplayIndex get _index =>
      AssignmentDisplayIndex.from(_root._assignments);

  @override
  ValueListenable<HomeCourseworkSnapshot> get listenable => _root._homeNotifier;
  @override
  HomeCourseworkSnapshot get snapshot => _root._homeNotifier.value;
  @override
  int get accountEpoch => snapshot.accountEpoch;
  @override
  String? get account => snapshot.account;
  @override
  String? get accountHash => snapshot.accountHash;
  @override
  bool get isAuthenticated => snapshot.isAuthenticated;
  @override
  bool get isLoading => false;
  @override
  bool get allowUrgentDeadlineNightBreakthrough => false;
  @override
  String? get pinSaveError => null;
  @override
  String? get operationError => null;
  @override
  String? get error => null;
  @override
  String? get recoveryWarning => null;
  @override
  List<String> get serviceWarnings => const <String>[];
  @override
  List<String> get manualSaveWarnings => const <String>[];
  @override
  List<Assignment> get assignments => _root._assignments;
  @override
  List<Assignment> get visibleAssignments => _root._assignments;
  @override
  List<Assignment> get hiddenAssignments => const <Assignment>[];
  @override
  List<Assignment> get courseAssignments => _root._assignments;
  @override
  List<Assignment> get statsAssignments => _root._assignments;
  @override
  List<Assignment> get homeDisplayAssignments => AssignmentQuery.currentDisplay(
    _root._assignments,
    _root._clock(),
    index: _index,
    coursework: const LocalCourseworkState.empty(),
  );
  @override
  List<Assignment> get homeCatalogAssignments => _root._assignments;
  @override
  AssignmentDisplayIndex get homeDisplayIndex => _index;
  @override
  AssignmentSyncProgress? get homeSyncProgress => null;
  List<CourseworkGroup> get _groups => List<CourseworkGroup>.unmodifiable(
    AssignmentGrouping.group(_root._assignments),
  );

  @override
  List<CourseworkGroup> get localRecordGroups => _groups;
  @override
  List<CourseworkGroup> get courseworkGroups => _groups;
  @override
  List<CourseworkGroup> get hiddenCourseworkGroups => const <CourseworkGroup>[];
  @override
  List<CourseworkGroup> get localCourseTaskGroups => const <CourseworkGroup>[];
  @override
  List<CourseRef> get courses => _root._courses;
  @override
  CourseTermCatalog get termCatalog => _catalog;
  @override
  CourseTermPreferences get courseTermPreferences =>
      const CourseTermPreferences.empty();
  @override
  HomeFilters get homeFilters => _root._filters;
  @override
  PinnedAssignments get pinnedAssignments => const PinnedAssignments.empty();
  @override
  List<String> get pinnedKeys => const <String>[];
  @override
  bool get hasManualPinOrder => false;
  @override
  LocalCourseworkState get courseworkState =>
      const LocalCourseworkState.empty();
  @override
  PersonalWorkspace get personal => PersonalWorkspace();
  @override
  StudyNotebook get notebook => StudyNotebook();
  @override
  Map<String, Assignment> get dailyPlanAssignmentLookup => <String, Assignment>{
    for (final item in _root._assignments) item.id: item,
  };
  @override
  bool follows(String courseKey) => true;
  @override
  bool isCourseActive(String courseKey) =>
      _catalog.isActiveOrRecalled(courseKey);
  @override
  List<Assignment> statsAssignmentsForScope(
    CourseTermScope scope, {
    DateTime? now,
  }) => _root._assignments;
  @override
  List<Assignment> homeCatalogAssignmentsWithSelectedCourse(
    String? selectedCourseKey,
  ) => _root._assignments;
  @override
  CourseworkGroup? courseworkGroupFor(String assignmentId) => null;
  @override
  Assignment? findAssignment(String assignmentId) {
    for (final item in _root._assignments) {
      if (item.id == assignmentId) return item;
    }
    return null;
  }

  @override
  Assignment? findAnyAssignment(String assignmentId) =>
      findAssignment(assignmentId);
  @override
  Assignment? assignmentForDailyPlan(String assignmentId) =>
      findAssignment(assignmentId);
  @override
  bool isHomeDeadlinePending(String assignmentId) => false;
  @override
  bool isHomeAssignmentPreviewOnly(String assignmentId) => false;
  @override
  LocalCourseworkEntry? courseworkEntryFor(Assignment assignment) => null;
  @override
  CourseworkDeadline? effectiveDeadlineFor(Assignment assignment) =>
      assignment.deadlineAt == null
      ? null
      : CourseworkDeadline(
          at: assignment.deadlineAt!,
          source: CourseworkDeadlineSource.official,
        );
  @override
  DateTime? manualDeadlineFor(Assignment assignment) => null;
  @override
  bool isLocallyCompleted(Assignment assignment) => false;
  @override
  bool isEffectivelyCompleted(Assignment assignment) => assignment.isCompleted;
  @override
  AssignmentChange? latestDeadlineChangeFor(Assignment assignment) => null;
  @override
  AssignmentChange? activeDeadlineAlertFor(Assignment assignment) => null;
  @override
  bool isPinned(Assignment assignment) => false;
  @override
  bool canTogglePin(Assignment assignment) => true;
  @override
  bool isManualPinned(ManualEntry entry) => false;
  @override
  bool canToggleManualPin(ManualEntry entry) => true;
  @override
  Future<bool> saveHomeFilters(HomeFilters next, int expectedEpoch) async {
    if (_root.onSaveHomeFilters != null) {
      return _root.onSaveHomeFilters!(next, expectedEpoch);
    }
    _root.setHomeFilters(next);
    return true;
  }

  @override
  Future<bool> togglePin(Assignment assignment) async => true;
  @override
  Future<bool> toggleManualPin(ManualEntry entry) async => true;
  @override
  Future<bool> reorderPinned(List<String> visibleOrderedKeys) async => true;
  @override
  Future<bool> setManualDeadline(Assignment assignment, DateTime? at) async =>
      true;
  @override
  Future<bool> setLocallyCompleted(
    Assignment assignment,
    bool completed,
  ) async {
    if (_root.onSetLocallyCompleted != null) {
      return _root.onSetLocallyCompleted!(assignment, completed);
    }
    return true;
  }

  @override
  Future<bool> acknowledgeDeadlineAlert(String changeId) async => true;
  @override
  Future<void> updateCompletion(String assignmentId, bool completed) async {}
  @override
  Future<bool> hideAssignment(String assignmentId) async => true;
  @override
  Future<bool> setAssignmentsHidden(
    Iterable<String> assignmentIds,
    bool hidden,
  ) async => true;
  @override
  Future<bool> setCourseworkGroupHidden(
    CourseworkGroup group,
    bool hidden,
  ) async => true;
  @override
  Future<bool> savePersonal(
    PersonalWorkspace Function(PersonalWorkspace) update,
    int expectedEpoch,
  ) async => true;
  @override
  String saveFeedback(
    bool saved, {
    required String successMessage,
    required String failureMessage,
    Iterable<String>? warnings,
  }) => saved ? successMessage : failureMessage;
}

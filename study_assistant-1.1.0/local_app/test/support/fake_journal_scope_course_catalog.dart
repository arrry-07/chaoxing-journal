part of 'fake_journal_scope.dart';

class DelegatingCourseCatalogActions implements CourseCatalogActions {
  DelegatingCourseCatalogActions(this.base, {this.pulse});
  final CourseCatalogActions base;
  final Listenable? pulse;

  late final ValueListenable<CourseCatalogSnapshot> _listenable =
      PulseValueListenable<CourseCatalogSnapshot>(base.listenable, pulse);

  @override
  ValueListenable<CourseCatalogSnapshot> get listenable => _listenable;
  @override
  CourseCatalogSnapshot get snapshot => base.snapshot;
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
  String? get operationError => base.operationError;
  @override
  String? get error => base.error;
  @override
  List<CourseRef> get courses => base.courses;
  @override
  CourseTermCatalog get termCatalog {
    final c = courses;
    final ca = courseAssignments;
    if (!identical(c, base.courses) || !identical(ca, base.courseAssignments)) {
      final allRecords =
          (!identical(c, base.courses) &&
              identical(ca, base.courseAssignments) &&
              localRecordGroups.isNotEmpty)
          ? <Assignment>[for (final g in localRecordGroups) ...g.sources]
          : ca;
      return CourseTermCatalog.build(
        courses: c,
        assignments: allRecords,
        notices: courseNotices.items,
        preferences: courseTermPreferences,
        now: DateTime.now(),
        coursework: const LocalCourseworkState.empty(),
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
  CourseNoticeCollection get courseNotices => base.courseNotices;
  @override
  int get unreadCourseNoticeCount => base.unreadCourseNoticeCount;
  @override
  CourseChapterCatalog get courseChapters => base.courseChapters;
  @override
  int get pendingChapterSectionCount => base.pendingChapterSectionCount;
  @override
  List<CourseworkGroup> get localRecordGroups => base.localRecordGroups;
  @override
  List<Assignment> get courseAssignments => base.courseAssignments;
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
  Future<void> followCourse(String courseKey, bool followed) =>
      base.followCourse(courseKey, followed);
  @override
  Future<bool> setCourseManualTerm(String courseKey, AcademicTerm? term) =>
      base.setCourseManualTerm(courseKey, term);
  @override
  Future<bool> setCourseArchiveMode(String courseKey, CourseArchiveMode mode) =>
      base.setCourseArchiveMode(courseKey, mode);
  @override
  Future<bool> setCourseBlockMode(String courseKey, CourseBlockMode mode) =>
      base.setCourseBlockMode(courseKey, mode);
  @override
  Future<bool> batchUpdateCourseTerms({
    required Iterable<String> courseKeys,
    AcademicTerm? manualTerm,
    bool updateManualTerm = false,
    CourseArchiveMode? archiveMode,
    CourseBlockMode? blockMode,
  }) => base.batchUpdateCourseTerms(
    courseKeys: courseKeys,
    manualTerm: manualTerm,
    updateManualTerm: updateManualTerm,
    archiveMode: archiveMode,
    blockMode: blockMode,
  );
  @override
  Future<bool> dismissCourseRecall(String courseKey) =>
      base.dismissCourseRecall(courseKey);
  @override
  Future<bool> archivePastCourses() => base.archivePastCourses();
  @override
  Future<bool> markNoticeLocalRead(
    String noticeId, {
    bool read = true,
    int expectedEpoch = -1,
  }) => base.markNoticeLocalRead(
    noticeId,
    read: read,
    expectedEpoch: expectedEpoch,
  );
  @override
  Future<bool> markAllNoticesLocalRead({Iterable<String>? noticeIds}) =>
      base.markAllNoticesLocalRead(noticeIds: noticeIds);
  @override
  Future<ManualEntry?> createReminderFromNotice(
    CourseNotice notice, {
    required DateTime remindAt,
    int expectedEpoch = -1,
  }) => base.createReminderFromNotice(
    notice,
    remindAt: remindAt,
    expectedEpoch: expectedEpoch,
  );
  @override
  Future<ManualEntry?> createTodoFromChapterNode(
    CourseChapterSnapshot snapshot,
    ChapterNode node, {
    DateTime? remindAt,
    int minutes = 30,
    int expectedEpoch = -1,
  }) => base.createTodoFromChapterNode(
    snapshot,
    node,
    remindAt: remindAt,
    minutes: minutes,
    expectedEpoch: expectedEpoch,
  );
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

class _StubCourseCatalogActions implements CourseCatalogActions {
  const _StubCourseCatalogActions(this._root);
  final StubJournalScope _root;

  @override
  ValueListenable<CourseCatalogSnapshot> get listenable =>
      _root._coursesNotifier;
  @override
  CourseCatalogSnapshot get snapshot => _root._coursesNotifier.value;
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
  String? get operationError => null;
  @override
  String? get error => null;
  @override
  List<CourseRef> get courses => _root._courses;
  @override
  CourseTermCatalog get termCatalog => _root.home.termCatalog;
  @override
  CourseTermPreferences get courseTermPreferences =>
      const CourseTermPreferences.empty();
  @override
  CourseNoticeCollection get courseNotices => CourseNoticeCollection();
  @override
  int get unreadCourseNoticeCount => 0;
  @override
  CourseChapterCatalog get courseChapters => CourseChapterCatalog();
  @override
  int get pendingChapterSectionCount => 0;
  @override
  List<CourseworkGroup> get localRecordGroups => const <CourseworkGroup>[];
  @override
  List<Assignment> get courseAssignments => _root._assignments;
  @override
  bool follows(String courseKey) => true;
  @override
  bool isCourseActive(String courseKey) => _root.home.isCourseActive(courseKey);
  @override
  Future<void> followCourse(String courseKey, bool followed) async {}
  @override
  Future<bool> setCourseManualTerm(
    String courseKey,
    AcademicTerm? term,
  ) async => true;
  @override
  Future<bool> setCourseArchiveMode(
    String courseKey,
    CourseArchiveMode mode,
  ) async => true;
  @override
  Future<bool> setCourseBlockMode(
    String courseKey,
    CourseBlockMode mode,
  ) async => true;
  @override
  Future<bool> batchUpdateCourseTerms({
    required Iterable<String> courseKeys,
    AcademicTerm? manualTerm,
    bool updateManualTerm = false,
    CourseArchiveMode? archiveMode,
    CourseBlockMode? blockMode,
  }) async => true;
  @override
  Future<bool> dismissCourseRecall(String courseKey) async => true;
  @override
  Future<bool> archivePastCourses() async => true;
  @override
  Future<bool> markNoticeLocalRead(
    String noticeId, {
    bool read = true,
    int expectedEpoch = -1,
  }) async => true;
  @override
  Future<bool> markAllNoticesLocalRead({Iterable<String>? noticeIds}) async =>
      true;
  @override
  Future<ManualEntry?> createReminderFromNotice(
    CourseNotice notice, {
    required DateTime remindAt,
    int expectedEpoch = -1,
  }) async => null;
  @override
  Future<ManualEntry?> createTodoFromChapterNode(
    CourseChapterSnapshot snapshot,
    ChapterNode node, {
    DateTime? remindAt,
    int minutes = 30,
    int expectedEpoch = -1,
  }) async => null;
  @override
  String saveFeedback(
    bool saved, {
    required String successMessage,
    required String failureMessage,
    Iterable<String>? warnings,
  }) => saved ? successMessage : failureMessage;
}

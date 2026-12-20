part of 'journal_controllers.dart';

class _CourseCatalogScopeAdapter implements CourseCatalogActions {
  const _CourseCatalogScopeAdapter(this._root);
  final JournalControllers _root;

  @override
  ValueListenable<CourseCatalogSnapshot> get listenable =>
      _root._coursesFeedNotifier;
  @override
  CourseCatalogSnapshot get snapshot => _root._coursesFeedNotifier.value;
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
  String? get operationError => _root._operationError;
  @override
  String? get error => _root._combinedError;
  @override
  List<CourseRef> get courses => _root.syncController.courses;
  @override
  CourseTermCatalog get termCatalog => _root.personalController.termCatalog;
  @override
  CourseTermPreferences get courseTermPreferences =>
      _root.personalController.courseTermPreferences;
  @override
  CourseNoticeCollection get courseNotices =>
      _root.personalController.courseNotices;
  @override
  int get unreadCourseNoticeCount =>
      _root.personalController.unreadCourseNoticeCount;
  @override
  CourseChapterCatalog get courseChapters =>
      _root.personalController.courseChapters;
  @override
  int get pendingChapterSectionCount =>
      _root.personalController.pendingChapterSectionCount;
  @override
  List<CourseworkGroup> get localRecordGroups =>
      _root.personalController.localRecordGroups;
  @override
  List<Assignment> get courseAssignments =>
      _root.personalController.courseAssignments;

  @override
  bool follows(String courseKey) => _root.personalController.follows(courseKey);
  @override
  bool isCourseActive(String courseKey) =>
      _root.personalController.isCourseActive(courseKey);
  @override
  Future<void> followCourse(String courseKey, bool followed) =>
      _root.personalController.followCourse(courseKey, followed);
  @override
  Future<bool> setCourseManualTerm(String courseKey, AcademicTerm? term) =>
      _root.personalController.setCourseManualTerm(courseKey, term);
  @override
  Future<bool> setCourseArchiveMode(String courseKey, CourseArchiveMode mode) =>
      _root.personalController.setCourseArchiveMode(courseKey, mode);
  @override
  Future<bool> setCourseBlockMode(String courseKey, CourseBlockMode mode) =>
      _root.personalController.setCourseBlockMode(courseKey, mode);
  @override
  Future<bool> batchUpdateCourseTerms({
    required Iterable<String> courseKeys,
    AcademicTerm? manualTerm,
    bool updateManualTerm = false,
    CourseArchiveMode? archiveMode,
    CourseBlockMode? blockMode,
  }) => _root.personalController.batchUpdateCourseTerms(
    courseKeys: courseKeys,
    manualTerm: manualTerm,
    updateManualTerm: updateManualTerm,
    archiveMode: archiveMode,
    blockMode: blockMode,
  );
  @override
  Future<bool> dismissCourseRecall(String courseKey) =>
      _root.personalController.dismissCourseRecall(courseKey);
  @override
  Future<bool> archivePastCourses() =>
      _root.personalController.archivePastCourses();
  @override
  Future<bool> markNoticeLocalRead(
    String noticeId, {
    bool read = true,
    int expectedEpoch = -1,
  }) => _root.personalController.markNoticeLocalRead(
    noticeId,
    read: read,
    expectedEpoch: expectedEpoch,
  );
  @override
  Future<bool> markAllNoticesLocalRead({Iterable<String>? noticeIds}) =>
      _root.personalController.markAllNoticesLocalRead(noticeIds: noticeIds);
  @override
  Future<ManualEntry?> createReminderFromNotice(
    CourseNotice notice, {
    required DateTime remindAt,
    int expectedEpoch = -1,
  }) => _root.personalController.createReminderFromNotice(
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
  }) => _root.personalController.createTodoFromChapterNode(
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
  }) => _root._formatSaveFeedback(
    saved,
    successMessage: successMessage,
    failureMessage: failureMessage,
    warnings: warnings,
  );
}

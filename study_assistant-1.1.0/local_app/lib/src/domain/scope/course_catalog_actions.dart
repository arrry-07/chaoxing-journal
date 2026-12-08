import 'package:flutter/foundation.dart';
import 'package:journal_core/journal_core.dart';

import '../personal/personal_state_view.dart';

/// Immutable snapshot emitted by [CourseCatalogActions.listenable] when course
/// follow state, term preferences, course notices, or chapter progress changes
/// (`C3.5`).
@immutable
class CourseCatalogSnapshot {
  CourseCatalogSnapshot({
    this.revision = 0,
    this.accountEpoch = 0,
    this.account,
    this.accountHash,
    this.isAuthenticated = false,
    this.isLoading = false,
    List<CourseRef> courses = const <CourseRef>[],
    Set<String> unfollowedCourseKeys = const <String>{},
    this.courseTermPreferences = const CourseTermPreferences.empty(),
    CourseNoticeCollection? courseNotices,
    CourseChapterCatalog? courseChapters,
    this.operationError,
    this.error,
  }) : courses = List<CourseRef>.unmodifiable(
         courses.map((course) => course.frozen()),
       ),
       unfollowedCourseKeys = Set<String>.unmodifiable(unfollowedCourseKeys),
       courseNotices = PersonalStateView.freezeCourseNotices(
         courseNotices ?? CourseNoticeCollection(),
       ),
       courseChapters = PersonalStateView.freezeCourseChapters(
         courseChapters ?? CourseChapterCatalog(),
       );

  static final CourseCatalogSnapshot empty = CourseCatalogSnapshot();

  final int revision;
  final int accountEpoch;
  final String? account;
  final String? accountHash;
  final bool isAuthenticated;
  final bool isLoading;
  final List<CourseRef> courses;
  final Set<String> unfollowedCourseKeys;
  final CourseTermPreferences courseTermPreferences;
  final CourseNoticeCollection courseNotices;
  final CourseChapterCatalog courseChapters;
  final String? operationError;
  final String? error;

  int get unreadCourseNoticeCount => courseNotices.primaryUnreadCount;

  int get pendingChapterSectionCount => courseChapters.totalPendingSections;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is CourseCatalogSnapshot &&
          other.revision == revision &&
          other.accountEpoch == accountEpoch &&
          other.account == account &&
          other.accountHash == accountHash &&
          other.isAuthenticated == isAuthenticated &&
          other.isLoading == isLoading &&
          listEquals(other.courses, courses) &&
          setEquals(other.unfollowedCourseKeys, unfollowedCourseKeys) &&
          other.courseTermPreferences == courseTermPreferences &&
          PersonalStateView.noticesEquals(other.courseNotices, courseNotices) &&
          PersonalStateView.chapterCatalogEquals(
            other.courseChapters,
            courseChapters,
          ) &&
          other.operationError == operationError &&
          other.error == error;

  @override
  int get hashCode => Object.hashAll(<Object?>[
    revision,
    accountEpoch,
    account,
    accountHash,
    isAuthenticated,
    isLoading,
    Object.hashAll(courses),
    Object.hashAllUnordered(unfollowedCourseKeys),
    courseTermPreferences,
    PersonalStateView.noticesHash(courseNotices),
    PersonalStateView.chapterCatalogHash(courseChapters),
    operationError,
    error,
  ]);
}

/// Narrow domain contract consumed by course management and course study hub
/// screens (`C3.5`).
abstract interface class CourseCatalogActions {
  ValueListenable<CourseCatalogSnapshot> get listenable;

  CourseCatalogSnapshot get snapshot;

  int get accountEpoch;

  String? get account;

  String? get accountHash;

  bool get isAuthenticated;

  bool get isLoading;

  String? get operationError;

  String? get error;

  List<CourseRef> get courses;

  CourseTermCatalog get termCatalog;

  CourseTermPreferences get courseTermPreferences;

  CourseNoticeCollection get courseNotices;

  int get unreadCourseNoticeCount;

  CourseChapterCatalog get courseChapters;

  int get pendingChapterSectionCount;

  List<CourseworkGroup> get localRecordGroups;

  List<Assignment> get courseAssignments;

  bool follows(String courseKey);

  bool isCourseActive(String courseKey);

  Future<void> followCourse(String courseKey, bool followed);

  Future<bool> setCourseManualTerm(String courseKey, AcademicTerm? term);

  Future<bool> setCourseArchiveMode(String courseKey, CourseArchiveMode mode);

  Future<bool> setCourseBlockMode(String courseKey, CourseBlockMode mode);

  Future<bool> batchUpdateCourseTerms({
    required Iterable<String> courseKeys,
    AcademicTerm? manualTerm,
    bool updateManualTerm = false,
    CourseArchiveMode? archiveMode,
    CourseBlockMode? blockMode,
  });

  Future<bool> dismissCourseRecall(String courseKey);

  Future<bool> archivePastCourses();

  Future<bool> markNoticeLocalRead(
    String noticeId, {
    bool read = true,
    int expectedEpoch = -1,
  });

  Future<bool> markAllNoticesLocalRead({Iterable<String>? noticeIds});

  Future<ManualEntry?> createReminderFromNotice(
    CourseNotice notice, {
    required DateTime remindAt,
    int expectedEpoch = -1,
  });

  Future<ManualEntry?> createTodoFromChapterNode(
    CourseChapterSnapshot snapshot,
    ChapterNode node, {
    DateTime? remindAt,
    int minutes = 30,
    int expectedEpoch = -1,
  });

  String saveFeedback(
    bool saved, {
    required String successMessage,
    required String failureMessage,
    Iterable<String>? warnings,
  });
}

import 'dart:async';

import 'package:chaoxing_client/chaoxing_client.dart';
import 'package:journal_core/journal_core.dart';

/// Configurable in-memory fake for [ChaoxingLocalClient] with call counters and
/// optional hooks for login, assignment fetching, course chapters, and
/// cancellation behavior.
class FakeChaoxingClient extends ChaoxingLocalClient {
  FakeChaoxingClient({
    super.clock,
    this.sessionInitialized = true,
    this.loginResult = const ChaoxingLoginResult(success: true),
    List<Assignment> assignments = const [],
    List<CourseNotice> notices = const [],
    this.onLogin,
    this.onFetchAssignments,
    this.onFetchAssignmentsForCourse,
    this.onFetchCourseChapters,
    this.onVerifyInBrowser,
  }) : assignmentsToReturn = List<Assignment>.from(assignments),
       noticesToReturn = List<CourseNotice>.from(notices);

  bool sessionInitialized;
  ChaoxingLoginResult loginResult;
  List<Assignment> assignmentsToReturn;
  List<CourseNotice> noticesToReturn;

  int loginCalls = 0;
  int fetchCalls = 0;
  int cancelCalls = 0;
  int clearSessionCalls = 0;
  String? lastLoginAccount;
  String? lastLoginPassword;

  FutureOr<ChaoxingLoginResult> Function(String account, String password)?
  onLogin;
  FutureOr<List<Assignment>> Function()? onFetchAssignments;
  FutureOr<List<Assignment>> Function(String courseId, String clazzId)?
  onFetchAssignmentsForCourse;
  FutureOr<CourseChapterSnapshot> Function(ChaoxingCourseRef course)?
  onFetchCourseChapters;
  FutureOr<bool> Function({bool courseInspection})? onVerifyInBrowser;

  @override
  bool get needsSessionInitialization => !sessionInitialized;

  @override
  List<CourseNotice> get lastFetchedNotices =>
      List<CourseNotice>.unmodifiable(noticesToReturn);

  @override
  void clearSession() {
    clearSessionCalls++;
    sessionInitialized = false;
    super.clearSession();
  }

  @override
  void cancelActiveRequests({bool reportCancelled = true}) {
    cancelCalls++;
    super.cancelActiveRequests(reportCancelled: reportCancelled);
  }

  @override
  Future<bool> verifyInBrowser({bool courseInspection = false}) async {
    if (onVerifyInBrowser != null) {
      return await onVerifyInBrowser!(courseInspection: courseInspection);
    }
    return false;
  }

  @override
  Future<ChaoxingLoginResult> login({
    required String account,
    required String password,
  }) async {
    loginCalls++;
    lastLoginAccount = account;
    lastLoginPassword = password;
    if (onLogin != null) {
      final result = await onLogin!(account, password);
      if (result.success) sessionInitialized = true;
      return result;
    }
    if (loginResult.success) {
      sessionInitialized = true;
    }
    return loginResult;
  }

  @override
  Future<List<Assignment>> fetchAssignments() async {
    fetchCalls++;
    if (onFetchAssignments != null) {
      return await onFetchAssignments!();
    }
    return List<Assignment>.from(assignmentsToReturn);
  }

  @override
  Future<List<Assignment>> fetchAssignmentsForCourse({
    required String courseId,
    required String clazzId,
    bool collectCourseNotices = false,
  }) async {
    if (onFetchAssignmentsForCourse != null) {
      return await onFetchAssignmentsForCourse!(courseId, clazzId);
    }
    return assignmentsToReturn
        .where((a) => a.courseId == courseId && a.clazzId == clazzId)
        .toList();
  }

  @override
  Future<CourseChapterSnapshot> fetchCourseChapters(
    ChaoxingCourseRef course,
  ) async {
    if (onFetchCourseChapters != null) {
      return await onFetchCourseChapters!(course);
    }
    return CourseChapterSnapshot(
      courseId: course.courseId,
      clazzId: course.clazzId,
      courseName: course.courseName,
      lastSyncedAt: DateTime.utc(2026, 10, 15),
    );
  }
}

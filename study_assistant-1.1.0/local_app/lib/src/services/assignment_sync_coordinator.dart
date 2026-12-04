import 'dart:math';

import '../local/chaoxing_local_client.dart';
import '../local/local_assignment_repository.dart';
import '../models/course.dart';
import '../models/sync_report.dart';
import '../models/sync_scope.dart';
import 'course_term_catalog.dart';

// AssignmentStore's scheduling part shares the store library's imports.
export 'app_log_recorder.dart' show AppLogRecorder;

/// Pure course selection, backoff, and reporting rules for a sync.
abstract final class AssignmentSyncCoordinator {
  static SyncCourseSelector buildSyncCourseSelector({
    required AssignmentSyncScope scope,
    required Set<String> targetedCourseKeys,
    DateTime? quickRefreshAt,
    Set<String> unfinishedCourseKeys = const {},
    required CourseTermCatalog Function(List<CourseRef>) buildTermCatalog,
  }) {
    return (catalog) {
      final liveCatalog = buildTermCatalog([
        for (final ref in catalog)
          CourseRef(
            courseId: ref.courseId,
            clazzId: ref.clazzId,
            name: ref.courseName,
            teacherNames: ref.teacherNames,
            folderName: ref.folderName,
            clazzName: ref.clazzName,
            courseStartAt: ref.courseStartAt,
            courseEndAt: ref.courseEndAt,
          ),
      ]);
      return SyncScopeSelection.select(
        catalog: catalog,
        scope: scope,
        termCatalog: liveCatalog,
        targetedCourseKeys: targetedCourseKeys,
        quickRefreshAt: quickRefreshAt,
        unfinishedCourseKeys: unfinishedCourseKeys,
      );
    };
  }

  /// A null result keeps the existing backoff. A record with null [until]
  /// clears a previous backoff after a successful sync.
  static ({DateTime? until})? serverBackoffUpdate({
    required Iterable<SyncIssue> issues,
    required SyncPhase phase,
    required DateTime Function() clock,
    bool automatic = false,
  }) {
    var seconds = 0;
    for (final issue in issues) {
      seconds = max(seconds, issue.retryAfterSeconds ?? 0);
      if (automatic &&
          (issue.kind == SyncIssueKind.rateLimited ||
              issue.kind == SyncIssueKind.verificationRequired)) {
        seconds = max(seconds, const Duration(hours: 4).inSeconds);
      }
    }
    if (seconds == 0 && phase != SyncPhase.success) return null;
    return (
      until: seconds == 0 ? null : clock().add(Duration(seconds: seconds))
    );
  }

  static SyncReport cancelledReport(
    SyncReport current, {
    required DateTime? lastFullSuccessAt,
    required int succeededCourses,
    required int failedCourses,
  }) =>
      SyncReport(
        phase: SyncPhase.cancelled,
        attemptedAt: current.attemptedAt,
        lastDataSuccessAt: current.lastDataSuccessAt,
        lastCurrentSuccessAt: current.lastCurrentSuccessAt,
        lastFullSuccessAt: lastFullSuccessAt ?? current.lastFullSuccessAt,
        syncScope: current.syncScope,
        plannedCourses: current.plannedCourses,
        skippedCourses: current.skippedCourses,
        skippedEndedCourses: current.skippedEndedCourses,
        courseListShape: current.courseListShape,
        reusedWorkDetails: current.reusedWorkDetails,
        reusedWorkLists: current.reusedWorkLists,
        succeededCourses: succeededCourses,
        failedCourses: failedCourses,
        issues: const [
          SyncIssue(SyncIssueKind.cancelled, cancelledMessage,
              stage: 'request'),
        ],
      );

  static const cancelledMessage = '本次同步已取消';

  static SyncReport failedReport(
    SyncReport current, {
    required DateTime? lastAttemptAt,
    required DateTime? lastFullSuccessAt,
    required List<SyncIssue> readIssues,
    required Object error,
    required String message,
  }) =>
      SyncReport(
        phase: SyncPhase.failed,
        attemptedAt: current.attemptedAt ?? lastAttemptAt,
        lastDataSuccessAt: current.lastDataSuccessAt,
        lastCurrentSuccessAt: current.lastCurrentSuccessAt,
        lastFullSuccessAt: lastFullSuccessAt ?? current.lastFullSuccessAt,
        syncScope: current.syncScope,
        plannedCourses: current.plannedCourses,
        skippedCourses: current.skippedCourses,
        skippedEndedCourses: current.skippedEndedCourses,
        courseListShape: current.courseListShape,
        reusedWorkDetails: current.reusedWorkDetails,
        reusedWorkLists: current.reusedWorkLists,
        issues: [
          ...readIssues,
          if (error is LocalStorageWriteException)
            SyncIssue(SyncIssueKind.storage, message, stage: 'persistence')
          else if (error is SyncReadException &&
              !readIssues.contains(error.issue))
            error.issue
          else if (readIssues.isEmpty)
            SyncIssue(
              error is ChaoxingAuthenticationException
                  ? SyncIssueKind.authExpired
                  : SyncIssueKind.network,
              message,
              httpStatus: error is ChaoxingAuthenticationException
                  ? error.httpStatus
                  : null,
            ),
        ],
      );
}

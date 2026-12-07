import 'package:flutter_test/flutter_test.dart';
import 'package:chaoxing_client/chaoxing_client.dart';
import 'package:study_assistant_mobile/src/local/local_assignment_repository.dart';
import 'package:journal_core/journal_core.dart';
import 'package:study_assistant_mobile/src/services/assignment_sync_coordinator.dart';

void main() {
  final daytime = DateTime(2026, 11, 27, 12);

  test('selection uses the fetched class keys and term evidence per scope', () {
    final refs = [
      const ChaoxingCourseRef(
        courseId: '1',
        clazzId: 'a',
        courseName: 'Current class',
        cpi: 'request-context',
      ),
      ChaoxingCourseRef(
        courseId: '1',
        clazzId: 'b',
        courseName: 'Past class of the same course',
        courseStartAt: DateTime(2025, 9, 15),
      ),
      const ChaoxingCourseRef(
        courseId: '2',
        clazzId: 'a',
        courseName: 'Blocked class',
      ),
    ];
    SyncScopeSelection select(AssignmentSyncScope scope) =>
        AssignmentSyncCoordinator.buildSyncCourseSelector(
          scope: scope,
          targetedCourseKeys: {'1:b'},
          buildTermCatalog: (courses) => _catalog(
            courses,
            now: daytime,
            preferences: CourseTermPreferences(
              entries: const {
                '1:a': CourseTermOverride(manualTermKey: '2026-fall'),
                '2:a': CourseTermOverride(blockMode: CourseBlockMode.blocked),
              },
            ),
          ),
        )([refs[1], refs[2], refs[0]]);

    final current = select(AssignmentSyncScope.current);
    expect(current.targetCourses, [same(refs.first)]);
    expect(current.skippedCourseKeys, {'1:b', '2:a'});
    expect(current.includeAccountExams, isTrue);

    final all = select(AssignmentSyncScope.all);
    expect(all.targetCourses, refs.take(2));
    expect(all.skippedCourseKeys, {'2:a'});
    expect(all.includeAccountExams, isTrue);

    final targeted = select(AssignmentSyncScope.targeted);
    expect(targeted.scope, AssignmentSyncScope.targeted);
    expect(targeted.targetCourses, [refs[1]]);
    expect(targeted.skippedCourseKeys, {'1:a', '2:a'});
    expect(targeted.includeAccountExams, isFalse);
  });

  test('quick scope skips ended courses unless recalled or unfinished', () {
    final refs = [
      for (var id = 1; id <= 5; id++)
        ChaoxingCourseRef(
          courseId: '$id',
          clazzId: 'a',
          courseName: 'Course $id',
          courseEndAt: id == 5
              ? null
              : daytime.subtract(const Duration(days: 1)),
        ),
    ];
    final selected = AssignmentSyncCoordinator.buildSyncCourseSelector(
      scope: AssignmentSyncScope.current,
      targetedCourseKeys: const {},
      quickRefreshAt: daytime,
      unfinishedCourseKeys: const {'2:a', '4:a'},
      buildTermCatalog: (courses) => _catalog(
        courses,
        now: daytime,
        preferences: CourseTermPreferences(
          entries: const {
            '1:a': CourseTermOverride(manualTermKey: '2026-fall'),
            '2:a': CourseTermOverride(manualTermKey: '2026-fall'),
            '3:a': CourseTermOverride(archiveMode: CourseArchiveMode.restored),
            '4:a': CourseTermOverride(archiveMode: CourseArchiveMode.archived),
          },
        ),
      ),
    )(refs);

    expect(selected.targetCourses, refs.skip(1));
    expect(selected.skippedCourseKeys, {'1:a'});
    expect(selected.skippedEndedCourses, 1);
  });

  test(
    'backoff honors the longest positive delay and clears only on success',
    () {
      const issues = [
        SyncIssue(SyncIssueKind.network, 'no delay'),
        SyncIssue(SyncIssueKind.serverError, 'expired', retryAfterSeconds: -1),
        SyncIssue(SyncIssueKind.rateLimited, 'short', retryAfterSeconds: 10),
        SyncIssue(SyncIssueKind.rateLimited, 'long', retryAfterSeconds: 40),
      ];
      final backoff = AssignmentSyncCoordinator.serverBackoffUpdate;
      expect(
        backoff(
          issues: issues,
          phase: SyncPhase.failed,
          clock: () => daytime,
        )?.until,
        daytime.add(const Duration(seconds: 40)),
      );
      expect(
        backoff(
          issues: issues.take(2),
          phase: SyncPhase.partial,
          clock: () => fail('keeping backoff must not need a clock'),
        ),
        isNull,
      );
      expect(
        backoff(
          issues: const [],
          phase: SyncPhase.success,
          clock: () => fail('clearing backoff must not need a clock'),
        ),
        (until: null),
      );
    },
  );

  test('automatic backoff applies a four-hour floor to 429 and 9010', () {
    for (final (kind, retryAfter, expectedSeconds) in [
      (SyncIssueKind.verificationRequired, null, 14400),
      (SyncIssueKind.verificationRequired, 18000, 18000),
      (SyncIssueKind.rateLimited, 30, 14400),
      (SyncIssueKind.rateLimited, 18000, 18000),
    ]) {
      final update = AssignmentSyncCoordinator.serverBackoffUpdate(
        issues: [SyncIssue(kind, 'retry later', retryAfterSeconds: retryAfter)],
        phase: SyncPhase.failed,
        clock: () => daytime,
        automatic: true,
      );
      expect(update?.until, daytime.add(Duration(seconds: expectedSeconds)));
    }
  });

  test(
    'cancelled report keeps prior success times and uses current counters',
    () {
      final dataAt = daytime.subtract(const Duration(hours: 1));
      final fullAt = daytime.subtract(const Duration(days: 1));
      final current = SyncReport(
        phase: SyncPhase.running,
        attemptedAt: daytime,
        lastDataSuccessAt: dataAt,
        lastCurrentSuccessAt: dataAt,
        syncScope: AssignmentSyncScope.targeted,
        plannedCourses: 4,
        skippedCourses: 1,
        issues: const [SyncIssue(SyncIssueKind.network, 'old issue')],
      );
      final result = AssignmentSyncCoordinator.cancelledReport(
        current,
        lastFullSuccessAt: fullAt,
        succeededCourses: 2,
        failedCourses: 1,
      );
      expect(result.phase, SyncPhase.cancelled);
      expect(result.attemptedAt, daytime);
      expect(result.lastDataSuccessAt, dataAt);
      expect(result.lastCurrentSuccessAt, dataAt);
      expect(result.lastFullSuccessAt, fullAt);
      expect(result.syncScope, AssignmentSyncScope.targeted);
      expect(result.plannedCourses, 4);
      expect(result.skippedCourses, 1);
      expect(result.succeededCourses, 2);
      expect(result.failedCourses, 1);
      expect(result.issues.single.kind, SyncIssueKind.cancelled);
      expect(result.issues.single.stage, 'request');
    },
  );

  test(
    'failed report keeps collected issues and attributes storage separately',
    () {
      const readIssue = SyncIssue(SyncIssueKind.rateLimited, 'retry later');
      final previousFullAt = daytime.subtract(const Duration(days: 1));
      SyncReport report(Object error, {List<SyncIssue> issues = const []}) =>
          AssignmentSyncCoordinator.failedReport(
            SyncReport(
              phase: SyncPhase.running,
              lastFullSuccessAt: previousFullAt,
            ),
            lastAttemptAt: daytime,
            lastFullSuccessAt: null,
            readIssues: issues,
            error: error,
            message: 'friendly message',
          );

      final storage = report(
        const LocalStorageWriteException('storage timeout'),
        issues: const [readIssue],
      );
      expect(storage.phase, SyncPhase.failed);
      expect(storage.attemptedAt, daytime);
      expect(storage.lastFullSuccessAt, previousFullAt);
      expect(storage.issues.first, same(readIssue));
      expect(storage.issues.last.kind, SyncIssueKind.storage);
      expect(storage.issues.last.stage, 'persistence');
      expect(storage.issues.last.message, 'friendly message');

      expect(report(StateError('network'), issues: const [readIssue]).issues, [
        readIssue,
      ]);
      expect(
        report(const SyncReadException(readIssue)).issues.single,
        readIssue,
      );
      expect(
        report(const ChaoxingAuthenticationException()).issues.single.kind,
        SyncIssueKind.authExpired,
      );
      expect(
        report(StateError('network')).issues.single.kind,
        SyncIssueKind.network,
      );
    },
  );
}

CourseTermCatalog _catalog(
  Iterable<CourseRef> courses, {
  required DateTime now,
  required CourseTermPreferences preferences,
}) => CourseTermCatalog.build(
  courses: courses,
  assignments: const [],
  notices: const [],
  preferences: preferences,
  now: now,
  unfollowedCourseKeys: const {},
);

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:chaoxing_client/chaoxing_client.dart';
import 'package:study_assistant_mobile/src/local/local_assignment_repository.dart';
import 'package:journal_core/journal_core.dart';

import '../support/chaoxing_sync_fixtures.dart';

void main() {
  for (final type in [35, 42, 77]) {
    test(
      'type $type malformed list row leaves its valid sibling readable',
      () async {
        final f = AiFixture()
          ..mixed = true
          ..extraActivities.addAll([
            {'id': '100', 'activeType': type},
            {'activeType': type, 'nameOne': '身份缺失'},
            {'id': '101', 'activeType': type, 'nameOne': '缺少匹配详情'},
          ]);
        final c = ChaoxingLocalClient(enableExams: false, dio: f.dio);
        final rows = await c.fetchAssignments();
        for (final siblingType in [35, 42, 77]) {
          final task = rows.singleWhere((a) => a.activityId == '$siblingType');
          expect(task.status, 'pending');
          final source = c.sourceResults.singleWhere(
            (s) => s.source == 'classroomActivity:$siblingType',
          );
          expect(
            source.phase,
            siblingType == type
                ? SyncSourcePhase.partial
                : SyncSourcePhase.success,
          );
        }
        final unnamed = rows.singleWhere((a) => a.activityId == '100');
        expect(unnamed.status, 'unknown');
        expect(unnamed.deadlineTrusted, isFalse);
        expect(
          rows.singleWhere((a) => a.activityId == '101').status,
          'unknown',
        );
        expect(
          c.sourceResults.singleWhere((s) => s.source == 'groupHistory').phase,
          SyncSourcePhase.notEnabled,
        );
      },
    );

    test(
      'type $type missing title preserves the archived cached observation',
      () async {
        final fixture = AiFixture()
          ..mixed = true
          ..extraActivities.add({'id': '100', 'activeType': type});
        final old = Assignment(
          id: 'cx:activity:7:11:100',
          source: AssignmentSource.classroomActivity,
          activityType: type,
          courseName: '合成课程',
          title: '历史活动',
          deadlineAt: DateTime.utc(2026, 7, 1),
          deadlineTrusted: true,
          requirementsText: '',
          status: 'pending',
          lastSyncedAt: DateTime.utc(2026, 7, 1),
        );
        final client = ChaoxingLocalClient(enableExams: false, dio: fixture.dio)
          ..previousAssignments = {old.id: old};
        final rows = await client.fetchAssignments();
        expect(
          rows.singleWhere((a) => a.activityId == '$type').status,
          'pending',
        );
        final merged = LocalAssignmentRepository.mergeAssignments([old], rows);
        final cached = merged.singleWhere((a) => a.activityId == '100');
        expect(cached.title, old.title);
        expect(cached.deadlineTrusted, isTrue);
        expect(
          AssignmentQuery.isArchivedPastTerm(
            cached,
            DateTime.utc(2026, 11, 28),
          ),
          isTrue,
        );
        expect(
          client.sourceResults
              .singleWhere((s) => s.source == 'classroomActivity:$type')
              .phase,
          SyncSourcePhase.partial,
        );
      },
    );
  }

  test(
    '9010 in a classroom detail keeps the remaining observations untouched',
    () async {
      final f = AiFixture()
        ..mixed = true
        ..verifyClassroomDetail = true;
      final client = ChaoxingLocalClient(dio: f.dio);
      final rows = await client.fetchAssignmentsWithOptions(
        collectCourseNotices: true,
        enableTaskEngineProbe: true,
      );
      expect(rows.map((a) => a.activityType), everyElement(isNull));
      expect(f.paths, isNot(contains('/v2/apis/quiz/quizDetail2')));
      expect(f.paths, isNot(contains(studentPath)));
      expect(f.paths, isNot(contains('/phone/moocAnalysis/examList')));
      for (final source in [
        'classroomActivity:35',
        'classroomActivity:42',
        'classroomActivity:77',
        'exam',
      ]) {
        final paused = client.sourceResults.singleWhere(
          (s) => s.source == source,
        );
        expect(paused.phase, SyncSourcePhase.failed);
        expect(paused.reasonCodes, contains('verificationPaused'));
      }
    },
  );

  for (final code in [200, 429]) {
    test(
      'AI personal failure $code preserves formal, task and quiz sources',
      () async {
        final f = AiFixture()
          ..mixed = true
          ..failPersonal = true
          ..personalHttp = code;
        final c = ChaoxingLocalClient(enableExams: false, dio: f.dio);
        final rows = await c.fetchAssignments();
        expect(rows.where((a) => a.isFormal).length, 1);
        expect(
          rows.where((a) => a.activityType == 35).single.status,
          'pending',
        );
        expect(
          rows.where((a) => a.activityType == 42).single.status,
          'pending',
        );
        expect(
          rows.where((a) => a.activityType == 77).single.status,
          'unknown',
        );
        for (final key in [
          'courseWork',
          'classroomActivity:35',
          'classroomActivity:42',
        ]) {
          expect(
            c.sourceResults.singleWhere((s) => s.source == key).phase,
            SyncSourcePhase.success,
          );
        }
        expect(
          c.sourceResults
              .singleWhere((s) => s.source == 'classroomActivity:77')
              .phase,
          SyncSourcePhase.partial,
        );
      },
    );
  }

  for (final cancel in [false, true]) {
    test(
      'AI late response after ${cancel ? 'cancellation' : 'session replacement'} is discarded',
      () async {
        final f = AiFixture()..gate = Completer<void>();
        final c = ChaoxingLocalClient(enableExams: false, dio: f.dio);
        final future = c.fetchAssignments();
        await f.started.future;
        if (cancel) {
          c.cancelActiveRequests();
        } else {
          c.clearSession();
        }
        f.gate!.complete();
        if (cancel) {
          await expectLater(
            future,
            throwsA(
              isA<SyncReadException>().having(
                (e) => e.issue.kind,
                'kind',
                SyncIssueKind.cancelled,
              ),
            ),
          );
        } else {
          expect(await future, isEmpty);
          expect(c.sourceResults, isEmpty);
        }
      },
    );
  }

  for (final completed in [false, true]) {
    test(
      'AI practice uses its own personal API and enters assignment scope: $completed',
      () async {
        final f = AiFixture()..completed = completed;
        final c = ChaoxingLocalClient(enableExams: false, dio: f.dio);
        final rows = await c.fetchAssignments();
        expect(rows, hasLength(1));
        final a = rows.single;
        expect(a.activityType, 77);
        expect(a.activityId, '77');
        expect(a.courseTaskKey, 'cx:activity:7:11:77');
        expect(a.status, completed ? 'submitted' : 'pending');
        expect(a.deadlineAt!.toUtc(), DateTime.utc(2030, 1, 1, 16));
        expect(a.deadlineTrusted, isTrue);
        expect(AssignmentQuery.scope(rows, {}), rows);
        expect(AssignmentWebLink.validatedUrl(a), studentUrl);
        expect(f.paths, contains('$answerPath/load-data'));
        expect(f.paths.any((p) => p.contains('/quiz/')), isFalse);
        final source = c.sourceResults.singleWhere(
          (s) => s.source == 'classroomActivity:77',
        );
        expect(source.phase, SyncSourcePhase.success);
        expect(source.unconfirmedCount, 0);
      },
    );
  }
  for (final failure in ['user', 'person', 'relation', 'personal', 'entry']) {
    test(
      'AI $failure failure retains a scoped unknown record and partial source',
      () async {
        final f = AiFixture()
          ..completed = true
          ..wrongUser = failure == 'user'
          ..wrongPerson = failure == 'person'
          ..wrongRelation = failure == 'relation'
          ..failPersonal = failure == 'personal'
          ..missingEntry = failure == 'entry';
        final c = ChaoxingLocalClient(enableExams: false, dio: f.dio);
        final a = (await c.fetchAssignments()).single;
        expect(a.isInAssignmentScope, isTrue);
        expect(a.status, 'unknown');
        expect(a.isPendingConfirmed, isFalse);
        expect(
          c.sourceResults
              .singleWhere((s) => s.source == 'classroomActivity:77')
              .phase,
          SyncSourcePhase.partial,
        );
      },
    );
  }
}

import 'package:flutter_test/flutter_test.dart';
import 'package:study_assistant_mobile/src/models/assignment.dart';
import 'package:study_assistant_mobile/src/models/local_coursework_state.dart';
import 'package:study_assistant_mobile/src/models/personal_workspace.dart';
import 'package:study_assistant_mobile/src/services/coursework_deadline.dart';
import 'package:study_assistant_mobile/src/services/daily_summary.dart';

void main() {
  test('summary disabled by default, seven bounded stable IDs when enabled',
      () {
    final now = DateTime.utc(2026, 11, 6, 13);
    expect(DailySummary.build([], PersonalWorkspace(), now, null), isEmpty);
    final p = PersonalWorkspace(summaryEnabled: true, summaryHour: 20);
    final rows = DailySummary.build([], p, now, null);
    expect(rows.length, 7);
    expect(rows.first.at, DateTime.utc(2026, 11, 7, 12).toLocal());
    expect(rows.map((r) => r.id).toSet().length, 7);
    expect(
        rows.map((r) => r.id),
        DailySummary.build([], p, now.add(const Duration(minutes: 1)), null)
            .map((r) => r.id));
  });
  test('snapshot counts do not confuse personal completion with submission',
      () {
    final at = DateTime.utc(2026, 11, 6, 12);
    final a = Assignment(
        id: 'x',
        title: 'private-title',
        courseName: 'private-course',
        status: 'pending',
        requirementsText: '',
        deadlineAt: at,
        deadlineTrusted: true,
        lastSyncedAt: at);
    final p = PersonalWorkspace(
        summaryEnabled: true,
        plans: [const DailyPlanItem('x', '2026-11-06', 30, done: true)]);
    final r =
        DailySummary.build([a], p, at.subtract(const Duration(hours: 2)), at)
            .first;
    expect(r.body, contains('今日截止 1 项'));
    expect(r.body, contains('个人计划 0 项'));
    expect(r.body, isNot(contains('private')));
  });

  test('summary excludes status-conflict dates from trusted due counts', () {
    final now = DateTime.utc(2026, 11, 6, 13);
    final due = DateTime.utc(2026, 11, 7, 12);
    final p = PersonalWorkspace(summaryEnabled: true, summaryHour: 20);
    Assignment row(String id, String status) => Assignment(
          id: 'cx:work:1:2:$id',
          title: id,
          courseName: '课程',
          status: status,
          requirementsText: '',
          deadlineAt: due,
          deadlineTrusted: true,
          lastSyncedAt: now,
        );

    final summary = DailySummary.build(
            [row('unknown', 'unknown'), row('overdue', 'overdue')], p, now, now)
        .first;

    expect(summary.body, contains('今日截止 0 项'));
  });

  test(
      'summary excludes plan items whose assignments are completed on Chaoxing or locally',
      () {
    final at = DateTime.utc(2026, 11, 6, 12);
    final now = at.subtract(const Duration(hours: 2));
    final cloudDone = Assignment(
      id: 'cx:work:1:2:cloud',
      title: 'cloud',
      courseName: 'c',
      status: 'submitted',
      requirementsText: '',
      deadlineAt: at,
      deadlineTrusted: true,
      lastSyncedAt: now,
    );
    final localDone = Assignment(
      id: 'cx:work:1:2:local',
      title: 'local',
      courseName: 'c',
      status: 'pending',
      requirementsText: '',
      deadlineAt: at,
      deadlineTrusted: true,
      lastSyncedAt: now,
    );
    final stillPending = Assignment(
      id: 'cx:work:1:2:pending',
      title: 'pending',
      courseName: 'c',
      status: 'pending',
      requirementsText: '',
      deadlineAt: at,
      deadlineTrusted: true,
      lastSyncedAt: now,
    );
    final coursework = const LocalCourseworkState.empty().withLocallyCompleted(
      CourseworkDeadline.keyFor(localDone),
      CourseworkDeadline.aliasesFor(localDone),
      true,
    );
    final workspace = PersonalWorkspace(
      summaryEnabled: true,
      plans: [
        DailyPlanItem(cloudDone.id, '2026-11-06', 20, done: false),
        DailyPlanItem(localDone.id, '2026-11-06', 30, done: false),
        DailyPlanItem(stillPending.id, '2026-11-06', 40, done: false),
      ],
    );

    final summary = DailySummary.build(
      [cloudDone, localDone, stillPending],
      workspace,
      now,
      now,
      coursework: coursework,
    ).first;

    expect(summary.body, contains('今日截止 1 项'));
    expect(summary.body, contains('个人计划 1 项'));

    // Hidden completed assignments stay excluded from due/exam counts, while
    // planAssignmentsById keeps daily-plan completion aligned with Home/DailyPlan.
    final hiddenSummary = DailySummary.build(
      [stillPending],
      workspace,
      now,
      now,
      coursework: coursework,
      planAssignmentsById: {
        cloudDone.id: cloudDone,
        localDone.id: localDone,
        stillPending.id: stillPending,
      },
    ).first;
    expect(hiddenSummary.body, contains('今日截止 1 项'));
    expect(hiddenSummary.body, contains('个人计划 1 项'));
  });
}

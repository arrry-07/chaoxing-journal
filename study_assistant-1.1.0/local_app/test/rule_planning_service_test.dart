import 'package:flutter_test/flutter_test.dart';
import 'package:journal_core/journal_core.dart';

final now = DateTime.utc(2026, 11, 6, 16); // Beijing November 7 midnight.
Assignment work(String id, {DateTime? due, String status = 'pending'}) =>
    Assignment(
      id: 'cx:work:1:2:$id',
      title: '合成$id',
      courseName: '合成课程',
      deadlineAt: due ?? now.add(const Duration(days: 1)),
      requirementsText: '',
      status: status,
      lastSyncedAt: now,
    );

Assignment _exam(
  String id, {
  required DateTime start,
  DateTime? end,
  bool startTrusted = true,
  String lifecycle = 'scheduled',
}) => work(id).copyWith(
  id: 'cx:exam:1:2:$id',
  source: AssignmentSource.exam,
  deadlineAt: end,
  clearDeadlineAt: end == null,
  deadlineTrusted: end != null,
  exam: ExamInfo(
    examId: id,
    courseId: '1',
    clazzId: '2',
    startAt: start,
    endAt: end,
    startTrusted: startTrusted,
    endTrusted: end != null,
    lifecycle: lifecycle,
  ),
);

PlanningPreview preview(
  List<Assignment> rows, {
  int budget = 60,
  Map<String, int>? minutes,
  List<DailyPlanItem> plans = const [],
  String day = '2026-11-07',
  Set<String> hidden = const {},
  Set<String> unfollowed = const {},
}) => RulePlanningService.preview(
  assignments: rows,
  selectedIds: rows.map((a) => a.id).toSet(),
  estimates: minutes ?? {for (final a in rows) a.id: 20},
  existingPlans: plans,
  day: day,
  budgetMinutes: budget,
  now: now,
  accountEpoch: 7,
  hiddenIds: hidden,
  unfollowedCourseKeys: unfollowed,
);
void main() {
  test(
    'exact current deadline is overdue and future day midnight is in its date range',
    () {
      expect(
        preview([work('now', due: now)]).manual.single.reason,
        PlanningReason.overdue,
      );
      final nextMidnight = DateTime.utc(2026, 11, 7, 16);
      final r = preview([
        work('midnight', due: nextMidnight),
      ], day: '2026-11-08');
      expect(r.suggested.single.assignment.deadlineAt, nextMidnight);
    },
  );
  test('stable deadline then ID ordering and deterministic budget packing', () {
    final a = work('a'),
        b = work('b'),
        c = work('c', due: now.add(const Duration(days: 2)));
    final r = preview(
      [c, b, a],
      budget: 30,
      minutes: {a.id: 40, b.id: 20, c.id: 10},
    );
    expect(r.suggested.map((e) => e.assignment.id), [b.id, c.id]);
    expect(r.manual.single.reason, PlanningReason.insufficientBudget);
    expect(r.remainingMinutes, 0);
    expect(() => r.suggested.clear(), throwsUnsupportedError);
  });

  test(
    'upcoming exams compete for budget by start time alongside homework',
    () {
      final early = _exam(
        'early',
        start: now.add(const Duration(hours: 1)),
        end: now.add(const Duration(hours: 5)),
      );
      final homework = work('homework', due: now.add(const Duration(hours: 2)));
      final late = _exam(
        'late',
        start: now.add(const Duration(hours: 3)),
        end: now.add(const Duration(hours: 4)),
      );

      final result = preview([late, homework, early], budget: 40);

      expect(result.suggested.map((item) => item.assignment.id), [
        early.id,
        homework.id,
      ]);
      expect(result.manual.single.assignment.id, late.id);
      expect(result.manual.single.reason, PlanningReason.insufficientBudget);
    },
  );

  test('ended and cancelled exams are excluded from both preview sections', () {
    final elapsed = _exam(
      'elapsed',
      start: now.subtract(const Duration(hours: 1)),
      end: now,
    );
    final ended = _exam(
      'ended',
      start: now.subtract(const Duration(hours: 1)),
      end: now.add(const Duration(hours: 1)),
      lifecycle: 'ended',
    );
    final cancelled = _exam(
      'cancelled',
      start: now.add(const Duration(hours: 1)),
      end: now.add(const Duration(hours: 2)),
      lifecycle: 'cancelled',
    );

    final result = preview([elapsed, ended, cancelled]);

    expect([
      ...result.suggested.map((item) => item.assignment.id),
      ...result.manual.map((item) => item.assignment.id),
    ], isEmpty);
  });

  test('trusted exam start is usable when the end could not be read', () {
    final exam = _exam(
      'start-only',
      start: now.add(const Duration(hours: 1)),
    ).copyWith(deadlineReadFailed: true);

    final result = preview([exam]);

    expect(result.suggested.map((item) => item.assignment.id), [exam.id]);
    expect(result.manual, isEmpty);
  });

  test('trusted exam end does not make an uncertain start eligible', () {
    final exam = _exam(
      'uncertain-start',
      start: now.add(const Duration(hours: 1)),
      end: now.add(const Duration(hours: 3)),
      startTrusted: false,
    );

    final result = preview([exam]);

    expect(result.suggested, isEmpty);
    expect(result.manual.single.assignment.id, exam.id);
    expect(result.manual.single.reason, PlanningReason.deadlineUntrusted);
  });

  test('exam opening before the target day stays out of suggestions', () {
    final exam = _exam(
      'overnight',
      start: DateTime.utc(2026, 11, 7, 15, 59),
      end: DateTime.utc(2026, 11, 7, 18),
    );

    final result = preview([exam], day: '2026-11-08');

    expect(result.suggested, isEmpty);
    expect(result.manual.single.reason, PlanningReason.deadlineBeforeTarget);
  });

  test(
    'unfinished existing plans consume total budget and same-day rows are not duplicated',
    () {
      final a = work('a'), b = work('b');
      final r = preview(
        [a, b],
        budget: 30,
        plans: [
          DailyPlanItem(a.id, '2026-11-07', 20),
          const DailyPlanItem('other', '2026-11-07', 100, done: true),
          const DailyPlanItem('tomorrow', '2026-11-08', 100),
        ],
      );
      expect(r.existingMinutes, 20);
      expect(r.suggested, isEmpty);
      expect(r.manual.single.assignment.id, b.id);
      expect(r.manual.single.reason, PlanningReason.insufficientBudget);
    },
  );
  test(
    'unknown existing estimate blocks suggestions instead of assuming zero',
    () {
      final r = preview(
        [work('a')],
        plans: [const DailyPlanItem('existing', '2026-11-07', 0)],
      );
      expect(r.remainingMinutes, isNull);
      expect(r.manual.single.reason, PlanningReason.existingBudgetUnknown);
    },
  );
  test('existing overbudget preserves plans and prevents additions', () {
    final r = preview(
      [work('a')],
      plans: [const DailyPlanItem('existing', '2026-11-07', 100)],
    );
    expect(r.remainingMinutes, 0);
    expect(r.manual.single.reason, PlanningReason.existingBudgetExceeded);
  });
  test(
    'uncertainty, old deadlines and missing estimates are never auto planned',
    () {
      final rows = [
        work('unknown', status: 'unknown'),
        work('failed').copyWith(deadlineReadFailed: true),
        work('untrusted').copyWith(deadlineTrusted: false),
        work('none').copyWith(clearDeadlineAt: true),
        work('old', due: now.subtract(const Duration(seconds: 1))),
        work('missing'),
      ];
      final r = preview(rows, minutes: {});
      expect(r.suggested, isEmpty);
      expect(r.manual.map((e) => e.reason).toSet(), {
        PlanningReason.statusUnknown,
        PlanningReason.deadlineReadFailed,
        PlanningReason.deadlineUntrusted,
        PlanningReason.noDeadline,
        PlanningReason.overdue,
        PlanningReason.missingEstimate,
      });
    },
  );
  test('exclude hidden, unfollowed, completed, nonformal and unselected', () {
    final a = work('a');
    final rows = [
      a,
      work('done', status: 'submitted'),
      work('activity').copyWith(id: 'cx:activity:1:2:3'),
    ];
    expect(preview(rows, hidden: {a.id}).suggested, isEmpty);
    expect(preview([a], unfollowed: {'1:2'}).suggested, isEmpty);
    final r = RulePlanningService.preview(
      assignments: [a],
      selectedIds: {},
      estimates: {a.id: 20},
      existingPlans: [],
      day: '2026-11-07',
      budgetMinutes: 30,
      now: now,
      accountEpoch: 7,
    );
    expect(r.suggested, isEmpty);
  });
  test('future target excludes deadlines before its Beijing midnight', () {
    final a = work('a', due: DateTime.utc(2026, 11, 7, 15, 59));
    final r = preview([a], day: '2026-11-08');
    expect(r.manual.single.reason, PlanningReason.deadlineBeforeTarget);
  });
  test(
    'invalid budget, date, estimates and duplicate inputs fail explicitly',
    () {
      final a = work('a');
      for (final budget in [0, -1, 1441]) {
        expect(() => preview([a], budget: budget), throwsArgumentError);
      }
      for (final day in ['2026-02-30', '2026-11-06', 'bad']) {
        expect(() => preview([a], day: day), throwsArgumentError);
      }
      expect(() => preview([a], minutes: {a.id: -1}), throwsArgumentError);
      expect(() => preview([a, a]), throwsArgumentError);
    },
  );
  test(
    'permutations preserve decisions and preview never mutates caller data',
    () {
      final a = work('a'), b = work('b'), c = work('c');
      final rows = [c, b, a];
      final estimates = {a.id: 20, b.id: 20, c.id: 20};
      final plans = [const DailyPlanItem('existing', '2026-11-07', 10)];
      final baseline = preview(
        rows,
        budget: 50,
        minutes: estimates,
        plans: plans,
      );
      for (final order in [
        [a, b, c],
        [b, c, a],
        [c, a, b],
      ]) {
        final next = preview(
          order,
          budget: 50,
          minutes: estimates,
          plans: plans,
        );
        expect(
          next.suggested.map((e) => e.assignment.id).toList(),
          baseline.suggested.map((e) => e.assignment.id).toList(),
        );
        expect(
          next.existingMinutes +
              next.suggested.fold<int>(0, (v, e) => v + e.minutes),
          lessThanOrEqualTo(50),
        );
      }
      expect(rows.map((a) => a.id), [c.id, b.id, a.id]);
      expect(estimates, {a.id: 20, b.id: 20, c.id: 20});
      expect(plans.single.minutes, 10);
      expect(() => baseline.manual.clear(), throwsUnsupportedError);
      rows.clear();
      estimates.clear();
      plans.clear();
      expect(baseline.suggested.length, 2);
    },
  );
  test(
    'zero estimate is not zero-cost work and unknown selection is explicit',
    () {
      final a = work('a');
      expect(
        preview([a], minutes: {a.id: 0}).manual.single.reason,
        PlanningReason.missingEstimate,
      );
      final r = RulePlanningService.preview(
        assignments: [a],
        selectedIds: {'missing'},
        estimates: {},
        existingPlans: [],
        day: '2026-11-07',
        budgetMinutes: 30,
        now: now,
        accountEpoch: 7,
      );
      expect(r.unavailableIds, ['missing']);
      expect(() => r.unavailableIds.clear(), throwsUnsupportedError);
      expect(r.suggested, isEmpty);
      expect(() => preview([a], minutes: {a.id: 1441}), throwsArgumentError);
      expect(
        () => preview(
          [a],
          plans: [
            DailyPlanItem(a.id, '2026-11-07', 20),
            DailyPlanItem(a.id, '2026-11-07', 20),
          ],
        ),
        throwsArgumentError,
      );
    },
  );
  test(
    'preview carries epoch and rejects stale confirmation without writing anything',
    () {
      final r = preview([work('a')]);
      expect(() => r.ensureCurrentEpoch(8), throwsStateError);
      r.ensureCurrentEpoch(7);
    },
  );

  test('completed plan items do not consume remaining planning budget', () {
    final completed = work('done', status: 'submitted');
    final pending = work('todo');
    final r = RulePlanningService.preview(
      assignments: [pending],
      selectedIds: {pending.id},
      estimates: {pending.id: 30},
      existingPlans: [
        DailyPlanItem(completed.id, '2026-11-07', 40, done: false),
      ],
      day: '2026-11-07',
      budgetMinutes: 60,
      now: now,
      accountEpoch: 7,
      planAssignmentsById: {completed.id: completed, pending.id: pending},
      isEffectivelyCompleted: (a) => a.isCompleted,
    );
    expect(r.existingMinutes, 0);
    expect(r.remainingMinutes, 30);
    expect(r.suggested.map((item) => item.assignment.id), [pending.id]);
  });
}

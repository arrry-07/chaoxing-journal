import 'package:test/test.dart';
import 'package:journal_core/journal_core.dart';

Assignment _assignment(
  String id, {
  String course = '高等数学',
  String title = '作业',
  DateTime? due,
  bool trusted = true,
  bool readFailed = false,
  String status = 'pending',
  String? availableFromText,
  String? availableFrom,
}) => Assignment(
  id: 'cx:work:1:2:$id',
  courseName: course,
  title: title,
  deadlineAt: due,
  deadlineTrusted: trusted,
  deadlineReadFailed: readFailed,
  requirementsText: '',
  status: status,
  lastSyncedAt: DateTime(2026, 11, 23, 9),
  availableFromText: availableFromText,
  availableFromAt: availableFrom == null ? null : DateTime.parse(availableFrom),
);

ManualEntry _entry(
  String id, {
  String title = '待办',
  String kind = 'todo',
  String course = '',
  String location = '',
  DateTime? at,
  bool done = false,
  bool remind = false,
}) => ManualEntry(
  id: id,
  title: title,
  kind: kind,
  course: course,
  location: location,
  at: at,
  done: done,
  remind: remind,
);

void main() {
  final now = DateTime(2026, 11, 23, 10);

  test(
    'manual bucket distinguishes completed, undated, future and overdue',
    () {
      expect(
        HomeManualTimeline.manualBucketAt(
          _entry('done', at: now.add(const Duration(hours: 1)), done: true),
          now,
        ),
        AssignmentDeadlineBucket.completed,
      );
      expect(
        HomeManualTimeline.manualBucketAt(_entry('none'), now),
        AssignmentDeadlineBucket.confirmedNoDeadline,
      );
      expect(
        HomeManualTimeline.manualBucketAt(
          _entry('future', at: now.add(const Duration(hours: 1))),
          now,
        ),
        AssignmentDeadlineBucket.notExpiredWithDeadline,
      );
      expect(
        HomeManualTimeline.manualBucketAt(
          _entry('past', at: now.subtract(const Duration(minutes: 1))),
          now,
        ),
        AssignmentDeadlineBucket.overdue,
      );
    },
  );

  test(
    'manual filters cover done, type, course, query and deadline choices',
    () {
      final entries = [
        _entry(
          'todo',
          title: '复习极限',
          course: '高等数学',
          location: 'A101',
          at: now.add(const Duration(hours: 2)),
        ),
        _entry(
          'exam',
          title: '英语听力',
          kind: 'exam',
          course: '大学英语',
          at: now.add(const Duration(days: 2)),
        ),
        _entry(
          'overdue',
          title: '交实验报告',
          course: '大学物理',
          at: now.subtract(const Duration(hours: 1)),
        ),
        _entry('none', title: '无日期待办', course: '高等数学'),
        _entry(
          'done',
          title: '已完成',
          course: '高等数学',
          at: now.add(const Duration(hours: 3)),
          done: true,
        ),
      ];

      List<String> ids({
        String query = '',
        String? course,
        AssignmentDeadlineFilter deadline = AssignmentDeadlineFilter.all,
        AssignmentTypeFilter type = AssignmentTypeFilter.all,
      }) => [
        for (final entry in HomeManualTimeline.filterManualEntries(
          entries,
          query: query,
          selectedCourseName: course,
          deadline: deadline,
          type: type,
          now: now,
        ))
          entry.id,
      ];

      expect(ids(), ['todo', 'exam', 'overdue', 'none']);
      expect(ids(type: AssignmentTypeFilter.homework), isEmpty);
      expect(ids(type: AssignmentTypeFilter.task), isEmpty);
      expect(ids(type: AssignmentTypeFilter.todo), ['todo', 'overdue', 'none']);
      expect(ids(type: AssignmentTypeFilter.exam), ['exam']);
      expect(ids(type: AssignmentTypeFilter.examNotice), ['exam']);
      expect(ids(course: ' 高等数学 '), ['todo', 'none']);
      expect(ids(query: 'A101'), ['todo']);
      expect(ids(query: '英语'), ['exam']);
      expect(ids(deadline: AssignmentDeadlineFilter.next7Days), [
        'todo',
        'exam',
      ]);
      expect(ids(deadline: AssignmentDeadlineFilter.next30Days), [
        'todo',
        'exam',
      ]);
      expect(ids(deadline: AssignmentDeadlineFilter.overdue), ['overdue']);
      expect(ids(deadline: AssignmentDeadlineFilter.noDeadline), ['none']);
      expect(ids(deadline: AssignmentDeadlineFilter.notExpired), [
        'todo',
        'exam',
        'none',
      ]);
      expect(ids(deadline: AssignmentDeadlineFilter.uncertain), isEmpty);
    },
  );

  test(
    'FB-005 mixed timeline keeps overdue last in both directions and layers dates',
    () {
      final assignments = [
        _assignment(
          'a-overdue',
          title: '学习通逾期',
          due: now.subtract(const Duration(hours: 1)),
        ),
        _assignment(
          'a-today',
          title: '学习通今日',
          due: now.add(const Duration(hours: 2)),
        ),
        _assignment(
          'a-far',
          title: '学习通远期',
          due: now.add(const Duration(days: 10)),
        ),
        _assignment('a-none', title: '学习通无截止'),
        _assignment(
          'a-uncertain',
          title: '学习通待确认',
          trusted: false,
          readFailed: true,
        ),
        _assignment(
          'a-start',
          title: '学习通有开始锚点',
          trusted: false,
          readFailed: true,
          availableFromText: '进行中',
          availableFrom: '2026-11-20T09:00:00+08:00',
        ),
      ];
      final manual = [
        _entry(
          'm-overdue',
          title: '手动逾期',
          at: now.subtract(const Duration(days: 1)),
        ),
        _entry('m-today', title: '手动今日', at: now.add(const Duration(hours: 1))),
        _entry('m-far', title: '手动远期', at: now.add(const Duration(days: 8))),
        _entry('m-none', title: '手动无截止'),
        _entry(
          'm-done',
          title: '手动完成',
          at: now.add(const Duration(hours: 4)),
          done: true,
        ),
      ];

      List<String> titles(HomeSortOrder order) => [
        for (final item in HomeManualTimeline.mergeAndSort(
          assignments: assignments,
          manualEntries: manual
              .where((entry) => !entry.done)
              .toList(growable: false),
          order: order,
          now: now,
        ))
          item.title,
      ];

      final asc = titles(HomeSortOrder.deadlineAsc);
      expect(asc.take(2), ['手动今日', '学习通今日']);
      expect(asc.sublist(asc.length - 2), ['学习通逾期', '手动逾期']);
      // A confirmed-no-deadline record has no start anchor, so it stays in the
      // undated tier after every dated tier.
      expect(asc.indexOf('学习通远期'), lessThan(asc.indexOf('学习通无截止')));
      expect(asc.indexOf('学习通有开始锚点'), lessThan(asc.indexOf('学习通远期')));
      expect(asc.indexOf('学习通远期'), lessThan(asc.indexOf('学习通待确认')));
      expect(asc.indexOf('学习通远期'), lessThan(asc.indexOf('手动无截止')));

      final desc = titles(HomeSortOrder.deadlineDesc);
      expect(desc.sublist(desc.length - 2), ['手动逾期', '学习通逾期']);
      expect(desc.first, '学习通远期');
      expect(desc.indexOf('学习通远期'), lessThan(desc.indexOf('学习通无截止')));
    },
  );

  test('untrusted deadlines never join tiers or expose a display time', () {
    final untrusted = _assignment(
      'a-untrusted',
      title: '学习通待确认',
      due: now.add(const Duration(hours: 1)),
      trusted: false,
    );
    final trusted = _assignment(
      'a-trusted',
      title: '学习通可信',
      due: now.add(const Duration(days: 2)),
    );
    final items = HomeManualTimeline.mergeAndSort(
      assignments: [untrusted, trusted],
      manualEntries: const [],
      order: HomeSortOrder.deadlineAsc,
      now: now,
    );
    final untrustedItem = items.firstWhere(
      (item) => item.assignment?.id == untrusted.id,
    );
    expect(untrustedItem.displayAt, isNull);
    expect(items.map((item) => item.title), ['学习通可信', '学习通待确认']);
  });

  test('title ordering keeps bucket ranks before natural title order', () {
    final future = _assignment(
      'a-future',
      title: 'B 近期',
      due: now.add(const Duration(hours: 2)),
    );
    final overdue = _assignment(
      'a-overdue',
      title: 'A 逾期',
      due: now.subtract(const Duration(hours: 1)),
    );
    final untrusted = _assignment(
      'a-untrusted',
      title: 'C 待确认',
      trusted: false,
      readFailed: true,
    );
    final items = HomeManualTimeline.mergeAndSort(
      assignments: [overdue, untrusted, future],
      manualEntries: const [],
      order: HomeSortOrder.title,
      now: now,
    );
    expect(items.map((item) => item.title), ['B 近期', 'C 待确认', 'A 逾期']);
  });

  test('course ordering applies natural course name then time', () {
    final items = HomeManualTimeline.mergeAndSort(
      assignments: [
        _assignment(
          'english',
          course: '英语',
          title: '英语作业一',
          due: now.add(const Duration(hours: 3)),
        ),
        _assignment(
          'math',
          course: '高数',
          title: '高数作业一',
          due: now.add(const Duration(hours: 5)),
        ),
      ],
      manualEntries: [
        _entry(
          'manual-english',
          title: '英语手动待办',
          course: '英语',
          at: now.add(const Duration(hours: 1)),
        ),
      ],
      order: HomeSortOrder.courseName,
      now: now,
    );
    expect([for (final item in items) item.displayCourse], ['高数', '英语', '英语']);
    expect(items[1].title, '英语手动待办');
    expect(items[2].title, '英语作业一');
  });

  test(
    'empty coursework course stays blank while manual entries fall back',
    () {
      final items = HomeManualTimeline.mergeAndSort(
        assignments: [_assignment('blank', course: '', title: '无课程作业')],
        manualEntries: [
          _entry('todo', title: '无课程待办'),
          _entry('exam', title: '无课程考试', kind: 'exam'),
        ],
        order: HomeSortOrder.grouped,
        now: now,
      );
      expect([for (final item in items) item.displayCourse], ['', '待办', '考试']);
    },
  );

  test('home due summary counts manual todos without touching completion', () {
    final summary = HomeDueSummary.from(
      const [],
      now: now,
      manualEntries: [
        _entry('today', at: now.add(const Duration(hours: 2))),
        _entry('two-days', at: now.add(const Duration(days: 2))),
        _entry('three-days', at: now.add(const Duration(days: 3))),
        _entry('overdue', at: now.subtract(const Duration(hours: 1))),
        _entry('exam', kind: 'exam', at: now.add(const Duration(hours: 4))),
        _entry('done', at: now.add(const Duration(hours: 5)), done: true),
      ],
    );
    expect(summary.dueToday, 1);
    expect(summary.dueIn3Days, 2);
    expect(summary.completedToday, 0);
  });

  group('FB-005 multi-source overdue audit and home filtering', () {
    // 2026-12-12 12:00 Beijing time (UTC+8).
    final fixedNow = DateTime.utc(2026, 12, 12, 4);
    final sepStart = DateTime.utc(2026, 8, 31, 16);

    test(
      'manual source audit verifies overdue manual exam and todo enter ordinary home',
      () {
        final manualExamAt11 = _entry(
          'manual-exam-11',
          title: '手动定时考试(仅开考)',
          kind: ManualEntry.kindExam,
          at: DateTime.utc(2026, 12, 12, 3), // 11:00 CST
        );
        final manualOldTodo = _entry(
          'manual-old-todo',
          title: '往期手动待办',
          kind: ManualEntry.kindTodo,
          at: DateTime.utc(2026, 8, 15, 4), // Aug 15 12:00 CST
        );
        final manualFuture = _entry(
          'manual-future',
          title: '未来手动待办',
          at: fixedNow.add(const Duration(hours: 2)),
        );
        final manualDone = _entry(
          'manual-done',
          title: '已完成手动待办',
          at: fixedNow.subtract(const Duration(hours: 3)),
          done: true,
        );
        final manualUndated = _entry('manual-undated', title: '无时间手动待办');

        final entries = [
          manualExamAt11,
          manualOldTodo,
          manualFuture,
          manualDone,
          manualUndated,
        ];
        final filtered = HomeManualTimeline.filterManualEntries(
          entries,
          now: fixedNow,
        );
        expect(
          filtered.map((e) => e.id),
          unorderedEquals([
            manualExamAt11.id,
            manualOldTodo.id,
            manualFuture.id,
            manualUndated.id,
          ]),
        );
        final overdueFiltered = HomeManualTimeline.filterManualEntries(
          entries,
          deadline: AssignmentDeadlineFilter.overdue,
          now: fixedNow,
        );
        expect(
          overdueFiltered.map((e) => e.id),
          unorderedEquals([manualExamAt11.id, manualOldTodo.id]),
        );
        final timeline = HomeManualTimeline.mergeAndSort(
          assignments: const [],
          manualEntries: filtered,
          order: HomeSortOrder.deadlineAsc,
          now: fixedNow,
        );
        final byId = {for (final item in timeline) item.itemId: item};
        expect(
          byId[manualExamAt11.pinKey]!.bucketAt(fixedNow),
          AssignmentDeadlineBucket.overdue,
        );
        expect(
          byId[manualOldTodo.pinKey]!.bucketAt(fixedNow),
          AssignmentDeadlineBucket.overdue,
        );
      },
    );

    test(
      'FB-005 campus ended exam and quiz are excluded from ordinary home',
      () {
        final endedExam = CampusEntry(
          id: 'exam-ended',
          title: '教务已结束考试',
          subtitle: '一教101',
          startAt: fixedNow.subtract(const Duration(hours: 2)), // 10:00 CST
          endAt: fixedNow.subtract(const Duration(hours: 1)), // 11:00 CST
          eventKind: CampusEventKind.exam,
        );
        final endEqNowExam = CampusEntry(
          id: 'exam-end-eq-now',
          title: '教务恰好到点考试',
          startAt: fixedNow.subtract(const Duration(hours: 2)),
          endAt: fixedNow,
          eventKind: CampusEventKind.exam,
        );
        final inProgressExam = CampusEntry(
          id: 'exam-in-progress',
          title: '教务进行中考试',
          startAt: fixedNow.subtract(const Duration(minutes: 30)),
          endAt: fixedNow.add(const Duration(minutes: 30)),
          eventKind: CampusEventKind.exam,
        );
        final futureExam = CampusEntry(
          id: 'exam-future',
          title: '教务未开考考试',
          startAt: fixedNow.add(const Duration(hours: 1)),
          endAt: fixedNow.add(const Duration(hours: 3)),
          eventKind: CampusEventKind.exam,
        );
        final startOnlyExam = CampusEntry(
          id: 'exam-start-only',
          title: '教务仅开考时间考试',
          startAt: fixedNow.subtract(const Duration(hours: 1)),
          eventKind: CampusEventKind.exam,
        );
        final endedQuiz = CampusEntry(
          id: 'quiz-ended',
          title: '慕课已结束测验',
          subtitle: '大学物理',
          details: const {'类别': '测验'},
          startAt: fixedNow.subtract(const Duration(hours: 2)),
          endAt: fixedNow.subtract(const Duration(hours: 1)),
          eventKind: CampusEventKind.mooc,
        );
        final endedPhy = CampusEntry(
          id: 'phy-ended',
          title: '已结束大物实验',
          startAt: fixedNow.subtract(const Duration(hours: 2)),
          endAt: fixedNow.subtract(const Duration(hours: 1)),
          eventKind: CampusEventKind.phy,
        );
        final inProgressPhy = CampusEntry(
          id: 'phy-in-progress',
          title: '进行中大物实验',
          startAt: fixedNow.subtract(const Duration(minutes: 20)),
          endAt: fixedNow.add(const Duration(minutes: 40)),
          eventKind: CampusEventKind.phy,
        );

        final allEvents = [
          endedExam,
          endEqNowExam,
          inProgressExam,
          futureExam,
          startOnlyExam,
          endedQuiz,
          endedPhy,
          inProgressPhy,
        ];

        final visibleAll = HomeManualTimeline.filterCampusEvents(
          allEvents,
          now: fixedNow,
          query: '',
          deadline: AssignmentDeadlineFilter.all,
          type: AssignmentTypeFilter.all,
        );
        expect(
          visibleAll.map((e) => e.id),
          unorderedEquals([
            inProgressExam.id,
            futureExam.id,
            startOnlyExam.id,
            endedPhy.id,
            inProgressPhy.id,
          ]),
        );

        final visibleOverdue = HomeManualTimeline.filterCampusEvents(
          allEvents,
          now: fixedNow,
          query: '',
          deadline: AssignmentDeadlineFilter.overdue,
          type: AssignmentTypeFilter.all,
        );
        expect(
          visibleOverdue.map((e) => e.id),
          unorderedEquals([startOnlyExam.id, endedPhy.id]),
        );
      },
    );

    test(
      'FB-005 past-term MOOC homework is excluded across semester boundaries',
      () {
        final pastAutumnHw = CampusEntry(
          id: 'mooc-past-1ms',
          title: '往期慕课作业(-1ms)',
          subtitle: '操作系统',
          details: const {'类别': '作业'},
          endAt: sepStart.subtract(const Duration(milliseconds: 1)),
          eventKind: CampusEventKind.mooc,
        );
        final exactAutumnHw = CampusEntry(
          id: 'mooc-exact-term',
          title: '学期起点慕课作业',
          subtitle: '操作系统',
          details: const {'类别': '作业'},
          endAt: sepStart,
          eventKind: CampusEventKind.mooc,
        );
        final currentOverdueHw = CampusEntry(
          id: 'mooc-cur-overdue',
          title: '本学期逾期慕课作业',
          subtitle: '操作系统',
          details: const {'类别': '作业'},
          endAt: fixedNow.subtract(const Duration(days: 1)),
          eventKind: CampusEventKind.mooc,
        );
        final undatedHw = CampusEntry(
          id: 'mooc-undated',
          title: '无日期慕课作业',
          subtitle: '操作系统',
          details: const {'类别': '作业'},
          eventKind: CampusEventKind.mooc,
        );
        final unknownCat = CampusEntry(
          id: 'mooc-unknown-cat',
          title: '未知类别慕课项',
          subtitle: '操作系统',
          endAt: sepStart.subtract(const Duration(days: 10)),
          eventKind: CampusEventKind.mooc,
        );

        final autumnFiltered = HomeManualTimeline.filterCampusEvents(
          [
            pastAutumnHw,
            exactAutumnHw,
            currentOverdueHw,
            undatedHw,
            unknownCat,
          ],
          now: fixedNow,
          query: '',
          deadline: AssignmentDeadlineFilter.all,
          type: AssignmentTypeFilter.all,
        );
        expect(
          autumnFiltered.map((e) => e.id),
          unorderedEquals([
            exactAutumnHw.id,
            currentOverdueHw.id,
            undatedHw.id,
            unknownCat.id,
          ]),
        );

        // Spring term check: 2026-05-01 12:00 CST, semester start = Mar 1 00:00 CST.
        final springNow = DateTime.utc(2026, 5, 1, 4);
        final marStart = DateTime.utc(2026, 2, 28, 16);
        final pastSpringHw = CampusEntry(
          id: 'mooc-spring-past-1ms',
          title: '寒假前慕课作业(-1ms)',
          details: const {'类别': '作业'},
          endAt: marStart.subtract(const Duration(milliseconds: 1)),
          eventKind: CampusEventKind.mooc,
        );
        final exactSpringHw = CampusEntry(
          id: 'mooc-spring-exact',
          title: '春季起点慕课作业',
          details: const {'类别': '作业'},
          endAt: marStart,
          eventKind: CampusEventKind.mooc,
        );
        final springFiltered = HomeManualTimeline.filterCampusEvents(
          [pastSpringHw, exactSpringHw],
          now: springNow,
          query: '',
          deadline: AssignmentDeadlineFilter.all,
          type: AssignmentTypeFilter.all,
        );
        expect(springFiltered.map((e) => e.id), [exactSpringHw.id]);

        // Exam/quiz exact 1ms boundaries around fixedNow.
        final examBefore1ms = CampusEntry(
          id: 'exam-before-1ms',
          title: '教务结束前1ms考试',
          endAt: fixedNow.subtract(const Duration(milliseconds: 1)),
          eventKind: CampusEventKind.exam,
        );
        final examAfter1ms = CampusEntry(
          id: 'exam-after-1ms',
          title: '教务结束后1ms考试',
          endAt: fixedNow.add(const Duration(milliseconds: 1)),
          eventKind: CampusEventKind.exam,
        );
        final quizEqNow = CampusEntry(
          id: 'quiz-eq-now',
          title: '慕课到点测验',
          details: const {'类别': '测验'},
          endAt: fixedNow,
          eventKind: CampusEventKind.mooc,
        );
        final quizAfter1ms = CampusEntry(
          id: 'quiz-after-1ms',
          title: '慕课未结束测验(+1ms)',
          details: const {'类别': '测验'},
          endAt: fixedNow.add(const Duration(milliseconds: 1)),
          eventKind: CampusEventKind.mooc,
        );
        final quizUndated = CampusEntry(
          id: 'quiz-undated',
          title: '无结束时间测验',
          details: const {'类别': '测验'},
          eventKind: CampusEventKind.mooc,
        );
        final examAndQuizBoundary = HomeManualTimeline.filterCampusEvents(
          [examBefore1ms, examAfter1ms, quizEqNow, quizAfter1ms, quizUndated],
          now: fixedNow,
          query: '',
          deadline: AssignmentDeadlineFilter.all,
          type: AssignmentTypeFilter.exam,
        );
        expect(
          examAndQuizBoundary.map((e) => e.id),
          unorderedEquals([examAfter1ms.id, quizAfter1ms.id, quizUndated.id]),
        );

        // January looks back to previous year September 1 (00:00 CST = 2025-08-31 16:00 UTC).
        final janNow = DateTime.utc(2026, 1, 15, 4);
        final prevAutumnStart = DateTime.utc(2025, 8, 31, 16);
        final janPastHw = CampusEntry(
          id: 'mooc-jan-past-1ms',
          title: '上学年春季作业',
          details: const {'类别': '作业'},
          endAt: prevAutumnStart.subtract(const Duration(milliseconds: 1)),
          eventKind: CampusEventKind.mooc,
        );
        final janExactHw = CampusEntry(
          id: 'mooc-jan-exact',
          title: '秋季起点作业',
          details: const {'类别': '作业'},
          endAt: prevAutumnStart,
          eventKind: CampusEventKind.mooc,
        );
        final janAfter1msHw = CampusEntry(
          id: 'mooc-jan-after-1ms',
          title: '秋季起点后1ms作业',
          details: const {'类别': '作业'},
          endAt: prevAutumnStart.add(const Duration(milliseconds: 1)),
          eventKind: CampusEventKind.mooc,
        );
        expect(
          HomeManualTimeline.filterCampusEvents(
            [janPastHw, janExactHw, janAfter1msHw],
            now: janNow,
            query: '作业',
            deadline: AssignmentDeadlineFilter.overdue,
            type: AssignmentTypeFilter.homework,
          ).map((e) => e.id),
          unorderedEquals([janExactHw.id, janAfter1msHw.id]),
        );
      },
    );

    test(
      'FB-005 keeps current-term overdue items bottom-aligned in both asc and desc sorts',
      () {
        final fixedNow = DateTime.utc(2026, 12, 12, 4);
        final activeCampus = CampusEntry(
          id: 'c-active',
          title: '未开考教务考试',
          startAt: fixedNow.add(const Duration(hours: 2)),
          endAt: fixedNow.add(const Duration(hours: 4)),
          eventKind: CampusEventKind.exam,
        );
        final overdueCampusHw = CampusEntry(
          id: 'c-overdue-hw',
          title: '本学期逾期慕课作业',
          details: const {'类别': '作业'},
          endAt: fixedNow.subtract(const Duration(days: 1)),
          eventKind: CampusEventKind.mooc,
        );
        final filtered = HomeManualTimeline.filterCampusEvents(
          [activeCampus, overdueCampusHw],
          now: fixedNow,
          query: '',
          deadline: AssignmentDeadlineFilter.all,
          type: AssignmentTypeFilter.all,
        );
        for (final order in [
          HomeSortOrder.deadlineAsc,
          HomeSortOrder.deadlineDesc,
        ]) {
          final merged = HomeManualTimeline.mergeAndSort(
            assignments: const [],
            manualEntries: const [],
            campusEvents: filtered,
            order: order,
            now: fixedNow,
          );
          expect(merged.map((e) => e.campus!.id).toList(), [
            activeCampus.id,
            overdueCampusHw.id,
          ]);
        }
      },
    );
  });
}

import 'dart:ui' show Tristate;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:study_assistant_mobile/src/app/app_shell.dart';
import 'package:study_assistant_mobile/src/app/journal.dart';
import 'package:study_assistant_mobile/src/features/assignment_list_screen.dart';
import 'package:study_assistant_mobile/src/features/widgets/assignment_card.dart';
import 'package:study_assistant_mobile/src/features/widgets/home_action_bar.dart';
import 'package:journal_core/journal_core.dart';
import 'package:study_assistant_mobile/src/services/local_notification_service.dart';
import 'package:study_assistant_mobile/src/services/secure_session_store.dart';
import 'package:study_assistant_mobile/src/services/widget_snapshot_service.dart';

import '../support/test_assembler.dart';

final _now = DateTime.utc(2026, 11, 16, 2);

DateTime _bj(int year, int month, int day, int hour, int minute) =>
    DateTime.utc(year, month, day, hour - 8, minute);

Assignment _work(
  String id, {
  required String course,
  required String title,
  DateTime? due,
  String status = 'pending',
  bool trusted = true,
  bool failed = false,
  String courseId = '1',
  String classId = '2',
}) => Assignment(
  id: 'cx:work:$courseId:$classId:$id',
  courseName: course,
  title: title,
  deadlineAt: due,
  deadlineTrusted: trusted,
  deadlineReadFailed: failed,
  requirementsText: '',
  status: status,
  lastSyncedAt: _now,
);

Assignment _activity(
  String id, {
  required int type,
  required String course,
  required String title,
  DateTime? due,
  String status = 'pending',
  bool trusted = true,
  String courseId = '1',
  String classId = '2',
}) => Assignment(
  id: 'cx:activity:$courseId:$classId:$id',
  source: AssignmentSource.classroomActivity,
  courseName: course,
  title: title,
  deadlineAt: due,
  deadlineTrusted: trusted,
  requirementsText: '',
  status: status,
  lastSyncedAt: _now,
  activityType: type,
  persistedCourseTaskKey: type == 77
      ? 'cx:activity:$courseId:$classId:$id'
      : null,
);

Assignment _exam(
  String id, {
  String course = '大学英语',
  String title = '考试',
  DateTime? start,
  DateTime? end,
  String lifecycle = 'unknown',
  String status = 'unknown',
  String? courseId = '4',
  String? classId = '5',
  bool notice = false,
  String? related,
  int? duration,
  String requirements = '',
  String location = '',
}) => Assignment(
  id: notice
      ? 'cx:examNotice:inbox:$id'
      : 'cx:exam:${courseId ?? 'account'}:${classId ?? 'account'}:$id',
  source: AssignmentSource.exam,
  courseName: course,
  title: title,
  deadlineAt: null,
  requirementsText: requirements,
  status: status,
  lastSyncedAt: _now,
  exam: ExamInfo(
    examId: id,
    relatedExamId: related,
    courseId: courseId,
    clazzId: classId,
    startAt: start,
    endAt: end,
    startTrusted: start != null,
    endTrusted: end != null,
    lifecycle: lifecycle,
    noticeOnly: notice,
    location: location,
    durationMinutes: duration,
  ),
);

List<Assignment> _catalog() => AssignmentQuery.scope([
  _work(
    'pending',
    course: '高等数学',
    title: '待提交作业',
    due: _bj(2026, 12, 2, 23, 55),
  ),
  _work(
    'submitted',
    course: '高等数学',
    title: '已提交作业',
    due: _bj(2026, 9, 21, 11, 5),
    status: 'submitted',
  ),
  _work(
    'unknown',
    course: '高等数学',
    title: '状态未知作业',
    due: _bj(2027, 1, 30, 8, 0),
    status: 'unknown',
  ),
  _work(
    'untrusted',
    course: '高等数学',
    title: '时间待确认作业',
    due: _bj(2026, 12, 5, 8, 0),
    trusted: false,
  ),
  _activity(
    'a35',
    type: 35,
    course: '高等数学',
    title: '随堂任务',
    due: _bj(2026, 12, 3, 10, 0),
  ),
  _activity(
    'a42',
    type: 42,
    course: '高等数学',
    title: '过期随堂练习',
    due: _bj(2026, 11, 1, 10, 0),
    status: 'unknown',
  ),
  _activity(
    'a77',
    type: 77,
    course: '人工智能',
    title: 'AI实践',
    due: _bj(2026, 12, 4, 10, 0),
    courseId: '3',
    classId: '4',
  ),
  _exam(
    'future',
    title: '未来考试',
    start: _bj(2027, 1, 10, 9, 0),
    lifecycle: 'scheduled',
  ),
  _exam(
    'ended',
    title: '已结束考试',
    start: _bj(2026, 11, 16, 7, 6),
    end: _bj(2026, 11, 16, 9, 6),
    lifecycle: 'ended',
  ),
  _exam('open', title: '开考未知结束考试', start: _bj(2026, 11, 15, 9, 0)),
  _exam(
    'account',
    title: '账号考试',
    course: '账号考试',
    start: _bj(2026, 12, 20, 9, 0),
    courseId: null,
    classId: null,
    lifecycle: 'scheduled',
  ),
  _exam(
    'n9',
    course: '线性代数',
    title: '线性代数期中考试',
    notice: true,
    related: '9',
    courseId: '6',
    classId: '7',
    duration: 60,
    requirements: '考试时间：12-01 09:00 至 12-01 11:00',
  ),
  _exam('9', course: '线性代数', title: '线性代数期中考试', courseId: '6', classId: '7'),
  _exam(
    '9',
    course: '概率论',
    title: '线性代数期中考试',
    courseId: '8',
    classId: '9',
    start: _bj(2026, 12, 8, 9, 0),
    lifecycle: 'scheduled',
  ),
  _work(
    'history',
    course: '历史课程',
    title: '历史-only作业',
    due: _bj(2026, 8, 1, 8, 0),
    status: 'submitted',
    courseId: '5',
    classId: '5',
  ),
], {});

Set<String> _ids(
  List<Assignment> catalog, {
  AssignmentTypeFilter type = AssignmentTypeFilter.all,
  AssignmentDeadlineFilter deadline = AssignmentDeadlineFilter.all,
  String query = '',
  String? courseKey,
  Set<String> followed = const {},
}) => AssignmentQuery.filterHome(
  catalog,
  type: type,
  deadline: deadline,
  query: query,
  courseKey: courseKey,
  followed: followed,
  includeHistorical: false,
  now: _now,
).map((assignment) => assignment.id).toSet();

class _ScreenStore extends TestJournalScope {
  _ScreenStore({DateTime Function()? clock})
    : super.create(
        sessionStore: SecureSessionStore(),
        notificationService: LocalNotificationService(
          clock: clock ?? (() => _now),
        ),
        widgetSnapshotService: WidgetSnapshotService(
          clock: clock ?? (() => _now),
        ),
        clock: clock ?? (() => _now),
      ) {
    bindOverrides(
      home: _ScopeSortHomeView(controllers!.home, this),
      sync: _ScopeSortSyncView(controllers!.sync, this),
    );
  }
  int syncCalls = 0;
}

class _ScopeSortHomeView extends DelegatingHomeCourseworkFeed {
  _ScopeSortHomeView(super.base, this._owner) : super(pulse: _owner.pulse);
  final _ScreenStore _owner;
  @override
  Future<bool> saveHomeFilters(HomeFilters next, int expectedEpoch) async {
    _owner.replaceHomeFiltersForTest(next);
    return true;
  }
}

class _ScopeSortSyncView extends DelegatingSyncStatusFeed {
  _ScopeSortSyncView(super.base, this._owner) : super(pulse: _owner.pulse);
  final _ScreenStore _owner;
  @override
  Future<void> syncAssignments() async {
    _owner.syncCalls++;
  }
}

Future<void> _pumpScreen(
  WidgetTester tester,
  JournalScopeData store, {
  Size size = const Size(900, 2600),
  double scale = 1,
  ThemeData? theme,
  DateTime Function()? clock,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    JournalScope(
      data: store,
      child: MaterialApp(
        theme: theme ?? StudyAssistantTheme.light,
        home: MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(scale)),
          child: Scaffold(
            body: AssignmentListScreen(clock: clock ?? (() => _now)),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

List<String> _cardIds(WidgetTester tester) => tester
    .widgetList<AssignmentCard>(find.byType(AssignmentCard))
    .map((card) => card.assignment.id)
    .toList();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    TestStorageSeeder.empty();
    TestStorageSeeder.seedSecureStorage();
    AssignmentQuery.debugResetDisplayCaches();
    ExamSchedulePresentation.debugResetCache();
  });

  testWidgets('home verification without a target guides refresh', (
    tester,
  ) async {
    final store = _ScreenStore()
      ..replaceSyncReportForTest(
        const SyncReport(
          phase: SyncPhase.partial,
          issues: [SyncIssue(SyncIssueKind.verificationRequired, '需要验证')],
        ),
      );
    addTearDown(store.dispose);
    await _pumpScreen(tester, store);
    await tester.tap(find.byTooltip('刷新作业'));
    await tester.pump();
    expect(find.text('请先刷新作业数据，再完成安全验证'), findsOneWidget);
    expect(store.syncCalls, 0);
  });

  group('query scope union', () {
    test(
      'all equals homework union exam across deadline search and course',
      () {
        final catalog = _catalog();
        final snapshot = List<Assignment>.of(catalog);
        for (final deadline in homeDeadlineFilterChoices) {
          for (final query in ['', '考试', '高等数学', '不存在']) {
            for (final courseKey in [null, '1:2', '4:5', '5:5', '6:7']) {
              final all = _ids(
                catalog,
                deadline: deadline,
                query: query,
                courseKey: courseKey,
              );
              final homework = _ids(
                catalog,
                type: AssignmentTypeFilter.homework,
                deadline: deadline,
                query: query,
                courseKey: courseKey,
              );
              final exam = _ids(
                catalog,
                type: AssignmentTypeFilter.exam,
                deadline: deadline,
                query: query,
                courseKey: courseKey,
              );
              expect(
                all,
                homework.union(exam),
                reason: 'deadline=$deadline query=$query course=$courseKey',
              );
              expect(all, containsAll(homework));
              expect(all, containsAll(exam));
            }
          }
        }
        final followedAll = _ids(catalog, followed: {'1:2'});
        expect(
          followedAll,
          _ids(
            catalog,
            type: AssignmentTypeFilter.homework,
            followed: {'1:2'},
          ).union(
            _ids(catalog, type: AssignmentTypeFilter.exam, followed: {'1:2'}),
          ),
        );
        expect(catalog, snapshot);
      },
    );

    test('account exams stay without a course filter and leave with one', () {
      final catalog = _catalog();
      const accountId = 'cx:exam:account:account:account';
      expect(_ids(catalog), contains(accountId));
      expect(
        _ids(catalog, type: AssignmentTypeFilter.exam),
        contains(accountId),
      );
      expect(_ids(catalog, courseKey: '1:2'), isNot(contains(accountId)));
      expect(
        _ids(catalog, deadline: AssignmentDeadlineFilter.notExpired),
        contains(accountId),
      );
    });

    test('formal exams merge with notices by identity not by title', () {
      final catalog = _catalog();
      final examIds = _ids(catalog, type: AssignmentTypeFilter.exam);
      expect(examIds, contains('cx:exam:6:7:9'));
      expect(examIds, isNot(contains('cx:examNotice:inbox:n9')));
      expect(examIds, contains('cx:exam:8:9:9'));
      expect(
        examIds.where((id) => id.contains(':9')).length,
        greaterThanOrEqualTo(2),
      );
    });

    test(
      'rescheduled formal exam keeps its timeline and labels the old venue',
      () {
        final start = _bj(2026, 12, 5, 9, 0), end = _bj(2026, 12, 5, 11, 0);
        final formal = _exam(
          '84',
          start: start,
          end: end,
          duration: 120,
          lifecycle: 'scheduled',
        );
        final notice = _exam(
          'notice84',
          notice: true,
          related: '84',
          location: '合成机房A301',
          duration: 60,
          requirements: '考试时间：12-04 09:00 至 12-04 10:00',
        );
        final records = [formal, notice];
        final projected = AssignmentQuery.projectDisplay(records).single;
        expect(
          AssignmentQuery.displaySources(projected, records),
          hasLength(2),
        );
        expect(projected.exam!.startAt, start);
        expect(projected.exam!.endAt, end);
        expect(projected.exam!.durationMinutes, 120);
        expect(projected.exam!.lifecycle, 'scheduled');
        expect(projected.timelineTrusted, isTrue);
        expect(projected.exam!.location, '通知原地点：合成机房A301（已改期，请核对）');
        expect(formal.exam!.location, isEmpty);
        final display = ExamSchedulePresentation.build(
          projected,
          records: records,
        );
        expect(display.cardTimeLines, [
          '开考 2026年12月5日 09:00',
          '结束 2026年12月5日 11:00',
        ]);
        expect(
          display.detailTimeLines,
          contains('考试时间：12-04 09:00 至 12-04 10:00'),
        );
        expect(display.verificationNote, '官方考试时间与原通知不一致，请以最新安排为准');
      },
    );

    test(
      'archived classroom practice stays local history for every filter',
      () {
        final catalog = _catalog();
        const archived = 'cx:activity:1:2:a42';
        for (final type in homeTypeFilterChoices) {
          for (final deadline in homeDeadlineFilterChoices) {
            expect(
              _ids(catalog, type: type, deadline: deadline),
              isNot(contains(archived)),
            );
          }
        }
        expect(_ids(catalog), contains('cx:work:1:2:unknown'));
        expect(_ids(catalog), contains('cx:activity:1:2:a35'));
        expect(_ids(catalog), contains('cx:activity:3:4:a77'));
        expect(catalog.map((assignment) => assignment.id), contains(archived));
      },
    );
  });

  group('real time ordering', () {
    List<Assignment> sample() => [
      _work(
        'a',
        course: 'Zulu课程',
        title: 'A九月已提交作业',
        due: _bj(2026, 9, 21, 11, 5),
        status: 'submitted',
      ),
      _exam(
        'b',
        course: 'Yankee课程',
        title: 'B十一月已结束考试',
        start: _bj(2026, 11, 16, 7, 6),
        end: _bj(2026, 11, 16, 9, 6),
        lifecycle: 'ended',
      ),
      _work(
        'c',
        course: 'Xray课程',
        title: 'C十二月待提交作业',
        due: _bj(2026, 12, 2, 23, 55),
      ),
      _work(
        'd',
        course: 'Whiskey课程',
        title: 'D次年一月状态未知作业',
        due: _bj(2027, 1, 30, 8, 0),
        status: 'unknown',
      ),
      _work('e', course: 'Alpha课程', title: 'E无时间作业'),
      _work(
        'f',
        course: 'Bravo课程',
        title: 'F早逾期作业',
        due: _bj(2026, 11, 10, 12, 0),
      ),
      _work(
        'g',
        course: 'Charlie课程',
        title: 'G晚逾期作业',
        due: _bj(2026, 11, 14, 12, 0),
      ),
    ];

    test(
      'FB-005 1.8.06 history sorts by real time and overdue stays bottom',
      () {
        final records = sample();
        final original = List<Assignment>.of(records);
        List<String> titles(HomeSortOrder order) => AssignmentQuery.sortHome(
          records,
          order,
          now: _now,
        ).map((assignment) => assignment.title).toList();
        expect(titles(HomeSortOrder.deadlineAsc), [
          'A九月已提交作业',
          'B十一月已结束考试',
          'C十二月待提交作业',
          'D次年一月状态未知作业',
          'E无时间作业',
          'G晚逾期作业',
          'F早逾期作业',
        ]);
        expect(titles(HomeSortOrder.deadlineDesc), [
          'D次年一月状态未知作业',
          'C十二月待提交作业',
          'B十一月已结束考试',
          'A九月已提交作业',
          'E无时间作业',
          'F早逾期作业',
          'G晚逾期作业',
        ]);
        expect(records, original);
      },
    );

    test('start-only work remains visible next to imminent deadlines', () {
      final boundary = _now.add(const Duration(days: 7));
      final near = _work('near', course: '课程', title: '七天内', due: boundary);
      final far = _work(
        'far',
        course: '课程',
        title: '七天后',
        due: boundary.add(const Duration(minutes: 1)),
      );
      final start = _work(
        'start',
        course: '课程',
        title: '第二次讨论作业',
        trusted: false,
        failed: true,
      ).copyWith(availableFromAt: _now);
      final textStart = _work(
        'text',
        course: '课程',
        title: '有开始时间原文',
        trusted: false,
        failed: true,
      ).copyWith(availableFromText: '11月17日 00:00');
      final undated = _work(
        'undated',
        course: '课程',
        title: '完全无时间',
        trusted: false,
      );
      final overdue = _work(
        'overdue',
        course: '课程',
        title: '已逾期',
        due: _now.subtract(const Duration(days: 1)),
      );
      final noEvidence = _work(
        'failed',
        course: '课程',
        title: '无开始且读取失败',
        trusted: false,
        failed: true,
      );
      final staleDeadline = _work(
        'stale',
        course: '课程',
        title: '有历史截止',
        due: boundary,
        failed: true,
        trusted: false,
      ).copyWith(availableFromAt: _now);
      final overdueWithoutTime = _work(
        'past',
        course: '课程',
        title: '来源报告已逾期',
        status: 'overdue',
        trusted: false,
      ).copyWith(availableFromAt: _now);
      final records = [far, overdue, undated, textStart, start, near];
      expect(
        AssignmentQuery.filterHome(
          [...records, noEvidence, staleDeadline, overdueWithoutTime],
          deadline: AssignmentDeadlineFilter.notExpired,
          now: _now,
        ),
        unorderedEquals([near, far, start, textStart, undated]),
      );
      expect(
        AssignmentQuery.filterHome(
          records,
          deadline: AssignmentDeadlineFilter.next7Days,
          now: _now,
        ),
        [near],
      );
      expect(
        AssignmentQuery.sortHome(records, HomeSortOrder.deadlineAsc, now: _now),
        [near, start, textStart, far, undated, overdue],
      );
      expect(
        AssignmentQuery.sortHome(
          records,
          HomeSortOrder.deadlineDesc,
          now: _now,
        ),
        [far, near, start, textStart, undated, overdue],
      );
    });

    test('FB-005 middle tier keeps course name identity order both ways', () {
      final dated = _work(
        'dated',
        course: '数学',
        title: '有时间作业',
        due: _now.add(const Duration(days: 1)),
      );
      final completedUntrusted = _work(
        'cu',
        course: '英语',
        title: '已完成但时间不可信',
        due: _now.subtract(const Duration(days: 2)),
        status: 'submitted',
        trusted: false,
      );
      final noDeadline = _work('nd', course: '语文', title: '无截止作业');
      final unknown = _work(
        'uk',
        course: '物理',
        title: '状态未知作业',
        due: _now.add(const Duration(days: 2)),
        status: 'unknown',
      );
      final overdueEarly = _work(
        'oe',
        course: '化学',
        title: '早逾期',
        due: _now.subtract(const Duration(days: 5)),
      );
      final overdueLate = _work(
        'ol',
        course: '生物',
        title: '晚逾期',
        due: _now.subtract(const Duration(days: 1)),
      );
      final records = [
        overdueLate,
        noDeadline,
        dated,
        overdueEarly,
        completedUntrusted,
        unknown,
      ];
      List<String> titles(HomeSortOrder order) => AssignmentQuery.sortHome(
        records,
        order,
        now: _now,
      ).map((assignment) => assignment.title).toList();
      expect(titles(HomeSortOrder.deadlineAsc), [
        '有时间作业',
        '状态未知作业',
        '已完成但时间不可信',
        '无截止作业',
        '晚逾期',
        '早逾期',
      ]);
      expect(titles(HomeSortOrder.deadlineDesc), [
        '状态未知作业',
        '有时间作业',
        '已完成但时间不可信',
        '无截止作业',
        '早逾期',
        '晚逾期',
      ]);
    });

    test('time ties fall back to course title class and record identity', () {
      final due = _now.add(const Duration(days: 1));
      final records = [
        _work('2', course: '数学', title: '同名作业', due: due, classId: '3'),
        _work('1', course: '数学', title: '同名作业', due: due, classId: '2'),
        _work('b', course: '数学', title: 'Beta', due: due),
        _work('a', course: '数学', title: 'Alpha', due: due),
        _work('w', course: '物理', title: 'Alpha', due: due),
      ];
      expect(
        AssignmentQuery.sortHome(
          records,
          HomeSortOrder.deadlineAsc,
          now: _now,
        ).map((assignment) => assignment.id),
        [
          'cx:work:1:2:a',
          'cx:work:1:2:b',
          'cx:work:1:2:1',
          'cx:work:1:3:2',
          'cx:work:1:2:w',
        ],
      );
    });

    test('beijing midnight exact due and cross year boundaries', () {
      final midnight = _bj(2026, 11, 17, 0, 0);
      final records = [
        _work('exact', course: '课程', title: '恰好到期', due: _now),
        _work(
          'micro',
          course: '课程',
          title: '微秒之后',
          due: _now.add(const Duration(microseconds: 1)),
        ),
        _work('midnight', course: '课程', title: '北京零点', due: midnight),
        _work(
          'nextYear',
          course: '课程',
          title: '跨年',
          due: _bj(2027, 1, 1, 0, 0),
        ),
      ];
      expect(
        AssignmentQuery.sortHome(
          records,
          HomeSortOrder.deadlineAsc,
          now: _now,
        ).map((assignment) => assignment.title),
        ['微秒之后', '北京零点', '跨年', '恰好到期'],
      );
      expect(
        AssignmentQuery.filterHome(
          records,
          deadline: AssignmentDeadlineFilter.overdue,
          includeHistorical: true,
          now: _now,
        ),
        [records.first],
      );
      expect(AssignmentQuery.dayKey(midnight), DateTime(2026, 11, 17));
    });

    test('elapsed projected notice sorts last without becoming trusted', () {
      final elapsed = _exam(
        'elapsed',
        notice: true,
        requirements: '考试时间：11-16 07:00 至 11-16 10:00',
      );
      final future = _exam(
        'future-notice',
        notice: true,
        requirements: '考试时间：11-16 07:00 至 11-16 10:01',
      );
      final work = _work(
        'due',
        course: '高等数学',
        title: '待交作业',
        due: _now.add(const Duration(days: 1)),
      );
      final records = [elapsed, work, future];
      expect(
        AssignmentQuery.sortHome(records, HomeSortOrder.deadlineAsc, now: _now),
        [future, work, elapsed],
      );
      expect(
        AssignmentQuery.sortHome(
          records,
          HomeSortOrder.deadlineDesc,
          now: _now,
        ),
        [work, future, elapsed],
      );
      expect(
        AssignmentQuery.timelineBucketAt(elapsed, _now),
        AssignmentDeadlineBucket.unconfirmed,
      );
      expect(AssignmentQuery.isArchivedPastTerm(elapsed, _now), isFalse);
      expect(elapsed.exam!.endTrusted, isFalse);
    });

    test('an end-only projection stays in the middle tier', () {
      final endOnly = _exam(
        'end-only',
        notice: true,
        requirements: '考试结束时间：11-16 09:00',
      );
      final overdue = _work(
        'overdue',
        course: '高等数学',
        title: '逾期作业',
        due: _now.subtract(const Duration(hours: 2)),
      );
      expect(AssignmentQuery.displayTimelineAt(endOnly, now: _now), isNull);
      expect(
        AssignmentQuery.displayTimelineEndAt(endOnly, now: _now),
        _now.subtract(const Duration(hours: 1)).toLocal(),
      );
      for (final order in [
        HomeSortOrder.deadlineAsc,
        HomeSortOrder.deadlineDesc,
      ]) {
        expect(AssignmentQuery.sortHome([overdue, endOnly], order, now: _now), [
          endOnly,
          overdue,
        ]);
      }
    });

    test('untrusted and conflicting times never join the time tiers', () {
      final formal = _exam(
        '9',
        course: '线性代数',
        title: '冲突考试',
        courseId: '6',
        classId: '7',
      );
      final noticeA = _exam(
        'n1',
        course: '线性代数',
        title: '冲突考试',
        notice: true,
        related: '9',
        courseId: '6',
        classId: '7',
        duration: 60,
      );
      final noticeB = _exam(
        'n2',
        course: '线性代数',
        title: '冲突考试',
        notice: true,
        related: '9',
        courseId: '6',
        classId: '7',
        duration: 90,
      );
      final untrusted = _work(
        'u',
        course: '语文',
        title: '不可信作业',
        due: _now.add(const Duration(days: 1)),
        trusted: false,
      );
      final failed = _work(
        'f',
        course: '英语',
        title: '读取失败作业',
        due: _now.add(const Duration(days: 1)),
        failed: true,
      );
      final dated = _work(
        'd',
        course: '数学',
        title: '有时间作业',
        due: _now.add(const Duration(days: 2)),
      );
      final records = [formal, noticeA, noticeB, untrusted, failed, dated];
      final projected = AssignmentQuery.projectDisplay(records);
      expect(
        projected.map((assignment) => assignment.id),
        contains('cx:exam:6:7:9'),
      );
      expect(
        AssignmentQuery.sortHome(
          projected,
          HomeSortOrder.deadlineAsc,
          now: _now,
          sourceRecords: records,
        ).map((assignment) => assignment.title),
        ['有时间作业', '冲突考试', '读取失败作业', '不可信作业'],
      );
      expect(
        AssignmentQuery.sortHome(
          projected,
          HomeSortOrder.deadlineDesc,
          now: _now,
          sourceRecords: records,
        ).map((assignment) => assignment.title),
        ['有时间作业', '冲突考试', '读取失败作业', '不可信作业'],
      );
    });
  });

  group('exam not expired', () {
    test('not expired needs a future opening or a future end', () {
      final futureStart = _exam(
        'future',
        title: '未来开考',
        start: _now.add(const Duration(hours: 1)),
        lifecycle: 'scheduled',
      );
      final pastNoEnd = _exam(
        'past',
        title: '开考已过结束未知',
        start: _now.subtract(const Duration(hours: 1)),
      );
      final inProgress = _exam(
        'progress',
        title: '进行中',
        start: _now.subtract(const Duration(hours: 1)),
        end: _now.add(const Duration(hours: 1)),
      );
      final pastDuration = _exam(
        'duration',
        title: '时长已结束',
        start: _now.subtract(const Duration(hours: 2)),
        duration: 60,
      );
      final ended = _exam(
        'ended',
        title: '官方已结束',
        start: _now.subtract(const Duration(hours: 1)),
        end: _now.add(const Duration(hours: 1)),
        lifecycle: 'ended',
      );
      final cancelled = _exam(
        'cancelled',
        title: '官方已取消',
        start: _now.add(const Duration(hours: 1)),
        lifecycle: 'cancelled',
      );
      final submitted = _exam(
        'submitted',
        title: '已提交考试',
        start: _now.add(const Duration(hours: 1)),
        status: 'submitted',
      );
      final openNotice = _exam(
        'nopen',
        title: '无年份开放通知',
        notice: true,
        duration: 60,
        requirements: '考试时间：11-16 07:06 至 11-30 07:06',
      );
      final pastNotice = _exam(
        'npast',
        title: '无年份过期通知',
        notice: true,
        duration: 60,
        requirements: '考试时间：11-01 07:06 至 11-02 07:06',
      );
      final rows = [
        futureStart,
        pastNoEnd,
        inProgress,
        pastDuration,
        ended,
        cancelled,
        submitted,
        openNotice,
        pastNotice,
      ];
      final notExpired = AssignmentQuery.filterHome(
        rows,
        deadline: AssignmentDeadlineFilter.notExpired,
        includeHistorical: true,
        now: _now,
      ).map((assignment) => assignment.title).toSet();
      expect(notExpired, {'未来开考', '进行中'});
      final all = AssignmentQuery.filterHome(
        rows,
        includeHistorical: true,
        now: _now,
      ).map((assignment) => assignment.title).toSet();
      expect(
        all,
        containsAll([
          '开考已过结束未知',
          '时长已结束',
          '无年份过期通知',
          '官方已结束',
          '官方已取消',
          '已提交考试',
        ]),
      );
      expect(
        AssignmentQuery.filterHome(
          rows,
          deadline: AssignmentDeadlineFilter.overdue,
          includeHistorical: true,
          now: _now,
        ),
        isEmpty,
      );
      expect(openNotice.exam!.startTrusted, isFalse);
      expect(openNotice.exam!.startAt, isNull);
    });
  });

  group('home screen', () {
    testWidgets(
      'default home shows the unfinished catalog and type switches keep the union',
      (tester) async {
        final now = _now;
        final store = _ScreenStore()
          ..replaceAssignmentsForTest([
            _work(
              'submitted',
              course: '高等数学',
              title: '已提交作业',
              due: now.subtract(const Duration(days: 60)),
              status: 'submitted',
            ),
            _work(
              'pending',
              course: '高等数学',
              title: '待提交作业',
              due: now.add(const Duration(days: 10)),
            ),
            _exam(
              'ended',
              title: '已结束考试',
              start: now.subtract(const Duration(days: 1)),
              end: now.subtract(const Duration(hours: 1)),
              lifecycle: 'ended',
            ),
            _exam(
              'future',
              title: '未来考试',
              start: now.add(const Duration(days: 60)),
              lifecycle: 'scheduled',
            ),
          ]);
        addTearDown(store.dispose);
        await _pumpScreen(tester, store);

        final all = _cardIds(tester).toSet();
        expect(all, {'cx:work:1:2:pending', 'cx:exam:4:5:future'});

        store.replaceHomeFiltersForTest(
          const HomeFilters(type: AssignmentTypeFilter.homework),
        );
        store.publishForTest();
        await tester.pumpAndSettle();
        final homework = _cardIds(tester).toSet();
        expect(homework, {'cx:work:1:2:pending'});

        store.replaceHomeFiltersForTest(
          const HomeFilters(type: AssignmentTypeFilter.exam),
        );
        store.publishForTest();
        await tester.pumpAndSettle();
        final exam = _cardIds(tester).toSet();
        expect(exam, {'cx:exam:4:5:future'});
        expect(all, homework.union(exam));

        store.replaceHomeFiltersForTest(const HomeFilters());
        store.publishForTest();
        await tester.pumpAndSettle();
        expect(_cardIds(tester).toSet(), all);
        expect(store.syncCalls, 0);
      },
    );

    testWidgets('filter entry opens the shared panel and only apply saves', (
      tester,
    ) async {
      final store = _ScreenStore()
        ..replaceAssignmentsForTest([
          _work(
            'w',
            course: '课程',
            title: '作业',
            due: _now.add(const Duration(days: 1)),
          ),
        ]);
      addTearDown(store.dispose);
      await _pumpScreen(tester, store);

      await tester.tap(find.text('搜索与筛选'));
      await tester.pumpAndSettle();
      expect(find.text('搜索、筛选与排序'), findsOneWidget);
      expect(
        tester
            .widget<RadioGroup<HomeSortOrder>>(
              find.byType(RadioGroup<HomeSortOrder>),
            )
            .groupValue,
        HomeSortOrder.deadlineAsc,
      );
      await tester.tap(find.byKey(const ValueKey('sort-deadlineDesc')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(store.home.homeFilters.sortOrder, HomeSortOrder.deadlineAsc);
      expect(find.text('时间近到远'), findsOneWidget);

      await tester.tap(find.text('搜索与筛选'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('sort-deadlineDesc')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('应用'));
      await tester.pumpAndSettle();
      expect(store.home.homeFilters.sortOrder, HomeSortOrder.deadlineDesc);
      expect(find.text('时间远到近'), findsOneWidget);
      expect(store.syncCalls, 0);
    });

    testWidgets(
      'sort pill opens inline context menu with selected state and switches in one tap',
      (tester) async {
        final semantics = tester.ensureSemantics();
        try {
          final store = _ScreenStore()
            ..replaceHomeFiltersForTest(
              const HomeFilters(
                query: '数学',
                type: AssignmentTypeFilter.homework,
                deadline: AssignmentDeadlineFilter.notExpired,
              ),
            )
            ..replaceAssignmentsForTest([
              _work(
                'w',
                course: '课程',
                title: '数学作业',
                due: _now.add(const Duration(days: 1)),
              ),
            ]);
          addTearDown(store.dispose);
          await _pumpScreen(tester, store);

          await tester.tap(find.byKey(const ValueKey('current-home-sort')));
          await tester.pumpAndSettle();

          expect(find.text('搜索、筛选与排序'), findsNothing);
          expect(find.text('时间：近到远'), findsOneWidget);
          expect(find.text('时间：远到近'), findsOneWidget);
          expect(find.text('按课程'), findsOneWidget);

          final light = StudyAssistantTheme.light.extension<JournalPalette>()!;
          final activeText = tester.widget<Text>(find.text('时间：近到远'));
          expect(activeText.style?.color, light.accent);
          expect(find.byIcon(Icons.check_rounded), findsOneWidget);
          expect(
            tester
                .getSemantics(find.text('时间：近到远'))
                .getSemanticsData()
                .flagsCollection
                .isSelected,
            Tristate.isTrue,
          );

          await tester.tap(find.text('时间：远到近'));
          await tester.pumpAndSettle();
          expect(store.home.homeFilters.sortOrder, HomeSortOrder.deadlineDesc);
          expect(store.home.homeFilters.query, '数学');
          expect(store.home.homeFilters.type, AssignmentTypeFilter.homework);
          expect(
            store.home.homeFilters.deadline,
            AssignmentDeadlineFilter.notExpired,
          );
          expect(find.text('时间远到近'), findsOneWidget);
          expect(store.syncCalls, 0);

          await tester.tap(find.byKey(const ValueKey('current-home-sort')));
          await tester.pumpAndSettle();
          expect(
            tester.widget<Text>(find.text('时间：远到近')).style?.color,
            light.accent,
          );
          await tester.tap(find.text('按课程'));
          await tester.pumpAndSettle();
          expect(store.home.homeFilters.sortOrder, HomeSortOrder.courseName);
          expect(find.text('按课程'), findsOneWidget);
          expect(store.syncCalls, 0);
        } finally {
          semantics.dispose();
        }
      },
    );

    testWidgets('status owns its row and actions keep 48dp targets', (
      tester,
    ) async {
      final store = _ScreenStore()
        ..replaceSyncReportForTest(
          const SyncReport(
            phase: SyncPhase.partial,
            issues: [
              SyncIssue(SyncIssueKind.network, '课程读取失败', stage: 'course'),
            ],
          ),
        )
        ..replaceAssignmentsForTest([
          _work(
            'w',
            course: '课程',
            title: '作业',
            due: _now.add(const Duration(days: 1)),
          ),
        ]);
      addTearDown(store.dispose);
      await _pumpScreen(tester, store);

      const statusText = '部分课程作业未更新';
      expect(find.text(statusText), findsOneWidget);
      expect(find.text('上次记录'), findsNothing);
      final statusSemantics = tester.widget<Semantics>(
        find.byWidgetPredicate(
          (widget) =>
              widget is Semantics &&
              widget.properties.label == statusText &&
              widget.properties.liveRegion == true,
        ),
      );
      expect(statusSemantics, isNotNull);

      final filterInk = find
          .ancestor(of: find.text('搜索与筛选'), matching: find.byType(InkWell))
          .first;
      final sortInk = find
          .ancestor(
            of: find.byKey(const ValueKey('current-home-sort')),
            matching: find.byType(InkWell),
          )
          .first;
      expect(tester.getSize(filterInk).height, greaterThanOrEqualTo(48));
      expect(tester.getSize(sortInk).height, greaterThanOrEqualTo(48));
      final filterTop = tester.getTopLeft(filterInk).dy;
      final sortTop = tester.getTopLeft(sortInk).dy;
      expect((filterTop - sortTop).abs(), lessThan(1));
      expect(tester.getTopLeft(find.text(statusText)).dy, lessThan(filterTop));
      expect(
        tester
            .widget<Semantics>(
              find.byWidgetPredicate(
                (widget) =>
                    widget is Semantics &&
                    widget.properties.label == '当前排序：时间近到远，切换排序方式',
              ),
            )
            .properties
            .button,
        isTrue,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'narrow width and large text stack actions without truncating status',
      (tester) async {
        final store = _ScreenStore()
          ..replaceSyncReportForTest(const SyncReport(phase: SyncPhase.failed))
          ..replaceAssignmentsForTest([
            _work(
              'w',
              course: '课程',
              title: '作业',
              due: _now.add(const Duration(days: 1)),
            ),
          ]);
        addTearDown(store.dispose);
        const statusText = '更新失败 · 显示上次记录';
        for (final scenario in [
          (const Size(320, 800), 1.0),
          (const Size(320, 800), 2.0),
          (const Size(375, 812), 1.5),
          (const Size(800, 360), 1.0),
        ]) {
          await _pumpScreen(
            tester,
            store,
            size: scenario.$1,
            scale: scenario.$2,
          );
          expect(
            find.text(statusText),
            findsOneWidget,
            reason: '${scenario.$1} @${scenario.$2}',
          );
          final statusWidget = tester.widget<Text>(find.text(statusText));
          expect(statusWidget.overflow, isNot(TextOverflow.ellipsis));
          expect(statusWidget.softWrap, isNot(false));
          // The action row never wraps: filter, sort and add share one row,
          // and the sort button collapses to its icon when space is short.
          final filterCenter = tester.getCenter(
            find.byKey(const ValueKey('home-filter-pill-label')),
          );
          final sortCenter = tester.getCenter(
            find.byKey(const ValueKey('home-add-fab')),
          );
          expect(
            tester.getSize(find.byKey(const ValueKey('home-add-fab'))).height,
            greaterThanOrEqualTo(48),
          );
          expect(
            find.byWidgetPredicate(
              (w) =>
                  w is Icon &&
                  (w.icon == Icons.arrow_upward_rounded ||
                      w.icon == Icons.arrow_downward_rounded ||
                      w.icon == Icons.menu_book_rounded),
            ),
            findsWidgets,
          );
          expect(
            (filterCenter.dy - tester.getCenter(find.byType(HomeActionBar)).dy)
                .abs(),
            lessThan(1),
            reason: '${scenario.$1} @${scenario.$2}',
          );
          expect(sortCenter.dy, greaterThan(filterCenter.dy));
          expect(
            tester.takeException(),
            isNull,
            reason: '${scenario.$1} @${scenario.$2}',
          );
          await tester.pumpWidget(const SizedBox.shrink());
        }
      },
    );

    testWidgets('recovery scope keeps its header without home actions', (
      tester,
    ) async {
      final store = _ScreenStore()
        ..replaceAssignmentsForTest([
          _work('nd', course: '课程', title: '无截止作业'),
        ]);
      addTearDown(store.dispose);
      tester.view.physicalSize = const Size(420, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final router = GoRouter(
        initialLocation: '/assignments?scope=noDeadline',
        routes: [
          GoRoute(
            path: '/assignments',
            builder: (context, state) =>
                AssignmentListScreen(clock: () => _now),
          ),
        ],
      );
      await tester.pumpWidget(
        JournalScope(
          data: store,
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('assignment-recovery-scope')),
        findsOneWidget,
      );
      expect(find.text('无截止作业'), findsWidgets);
      expect(find.textContaining('共 1 项'), findsOneWidget);
      expect(find.text('搜索与筛选'), findsNothing);
      expect(find.text('已筛选'), findsNothing);
      expect(find.text('时间近到远'), findsNothing);
      expect(find.text('尚未读取作业'), findsOneWidget);
      expect(store.home.homeFilters, const HomeFilters());
    });

    testWidgets(
      'filter and sort changes neither sync nor invalidate the index',
      (tester) async {
        final store = _ScreenStore()
          ..replaceAssignmentsForTest([
            _work(
              'w',
              course: '课程',
              title: '作业',
              due: _now.add(const Duration(days: 1)),
            ),
            _exam(
              'e',
              title: '考试',
              start: _now.add(const Duration(days: 2)),
              lifecycle: 'scheduled',
            ),
          ]);
        addTearDown(store.dispose);
        await _pumpScreen(tester, store);
        final index = store.home.homeDisplayIndex;

        await tester.tap(find.text('搜索与筛选'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('type-exam')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('sort-deadlineDesc')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('应用'));
        await tester.pumpAndSettle();

        expect(store.home.homeFilters.type, AssignmentTypeFilter.exam);
        expect(store.home.homeFilters.sortOrder, HomeSortOrder.deadlineDesc);
        expect(identical(store.home.homeDisplayIndex, index), isTrue);
        expect(store.syncCalls, 0);
        expect(_cardIds(tester), ['cx:exam:4:5:e']);
      },
    );

    testWidgets('minute rebuild does not reparse notice ranges', (
      tester,
    ) async {
      final store = _ScreenStore()
        ..replaceAssignmentsForTest([
          _exam(
            'n',
            title: '无年份考试通知',
            notice: true,
            duration: 60,
            requirements: '考试时间：12-01 09:00 至 12-01 11:00',
          ),
        ]);
      addTearDown(store.dispose);
      await _pumpScreen(tester, store);
      final index = store.home.homeDisplayIndex;
      final reads = AssignmentQuery.debugNoticeRangeReadCount;
      final indexReads = index.noticeRangeReadCount;

      await tester.pump(const Duration(minutes: 1));
      await tester.pumpAndSettle();

      expect(identical(store.home.homeDisplayIndex, index), isTrue);
      expect(AssignmentQuery.debugNoticeRangeReadCount, reads);
      expect(index.noticeRangeReadCount, indexReads);
      expect(find.text('无年份考试通知'), findsOneWidget);
    });

    testWidgets('dark theme keeps status and actions readable', (tester) async {
      final store = _ScreenStore()
        ..replaceAssignmentsForTest([
          _work(
            'w',
            course: '课程',
            title: '作业',
            due: _now.add(const Duration(days: 1)),
          ),
        ]);
      addTearDown(store.dispose);
      await _pumpScreen(tester, store, theme: ThemeData.dark());
      expect(find.text('搜索与筛选'), findsOneWidget);
      expect(find.byKey(const ValueKey('current-home-sort')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'home filter/sort toolbar action activates via SemanticsAction.tap',
      (tester) async {
        final semanticsHandle = tester.ensureSemantics();
        try {
          final store = _ScreenStore()
            ..replaceAssignmentsForTest([
              _work(
                'w',
                course: '课程',
                title: '作业',
                due: _now.add(const Duration(days: 1)),
              ),
            ]);
          addTearDown(store.dispose);
          await _pumpScreen(tester, store);

          tester.semantics.tap(find.semantics.byLabel('搜索与筛选'));
          await tester.pumpAndSettle();

          expect(find.text('应用'), findsOneWidget);
        } finally {
          semanticsHandle.dispose();
        }
      },
    );

    testWidgets(
      'phase 1C status row pairs day-level freshness and due summary with independent taps',
      (tester) async {
        await (FontLoader(
          Journal.bodyFamily,
        )..addFont(rootBundle.load('assets/type/LXGWWenKaiScreen.ttf'))).load();
        await (FontLoader(
          'MaterialIcons',
        )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
        final now = DateTime.utc(2026, 11, 16, 2); // Beijing 10:00
        final store = _ScreenStore()
          ..replaceSyncReportForTest(
            SyncReport(
              phase: SyncPhase.success,
              lastDataSuccessAt: now.subtract(const Duration(hours: 26)),
            ),
          )
          ..replaceAssignmentsForTest([
            _work(
              'today-1',
              course: '高等数学',
              title: '今日作业',
              due: _bj(2026, 11, 16, 22, 0),
            ),
            _work(
              'day3-a',
              course: '大学物理',
              title: '明日作业',
              due: _bj(2026, 11, 17, 18, 0),
            ),
            _work(
              'day3-b',
              course: '大学英语',
              title: '后日作业',
              due: _bj(2026, 11, 18, 20, 0),
            ),
            _work(
              'day4',
              course: '程序设计',
              title: '第四天作业',
              due: _bj(2026, 11, 19, 10, 0),
            ),
          ]);
        addTearDown(store.dispose);

        for (final scale in [1.0, 1.5]) {
          await _pumpScreen(
            tester,
            store,
            size: const Size(360, 800),
            scale: scale,
            clock: () => now,
          );
          expect(find.text('1天前更新'), findsOneWidget);
          expect(find.text('今日 1 · 3日 3'), findsOneWidget);
          final statusRect = tester.getRect(
            find.byKey(const ValueKey('home-sync-status')),
          );
          final summaryRect = tester.getRect(
            find.byKey(const ValueKey('home-due-summary')),
          );
          expect(
            (statusRect.center.dy - summaryRect.center.dy).abs(),
            lessThanOrEqualTo(4.0),
            reason: 'status and due summary must sit on the same row @$scale',
          );
          expect(statusRect.right, lessThanOrEqualTo(summaryRect.left));
          if (scale == 1.0) {
            final actionBarRect = tester.getRect(find.byType(HomeActionBar));
            expect(
              (summaryRect.right - actionBarRect.right).abs(),
              lessThanOrEqualTo(4.0),
              reason: 'due summary aligns with the trailing action bar edge',
            );
          }
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox.shrink());
        }

        // Tap summary -> applies 7-day near-due filter; tap again -> clears it.
        await _pumpScreen(
          tester,
          store,
          size: const Size(360, 800),
          scale: 1.0,
          clock: () => now,
        );
        await tester.tap(find.byKey(const ValueKey('home-due-summary')));
        await tester.pumpAndSettle();
        expect(
          store.home.homeFilters.deadline,
          AssignmentDeadlineFilter.next7Days,
        );
        expect(find.text('期限：7天内'), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('home-due-summary')));
        await tester.pumpAndSettle();
        expect(store.home.homeFilters.deadline, AssignmentDeadlineFilter.all);
        expect(find.text('期限：7天内'), findsNothing);

        // Pure cached network error -> gentle retry directly calls syncAssignments.
        store.replaceSyncReportForTest(
          const SyncReport(
            phase: SyncPhase.failed,
            issues: [SyncIssue(SyncIssueKind.network, 'timeout')],
          ),
        );
        store.publishForTest();
        await tester.pumpAndSettle();
        expect(find.text('网络暂不可用 · 重试'), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('home-sync-status')));
        await tester.pumpAndSettle();
        expect(store.syncCalls, 1);

        // Hard verification/auth issue still opens sync issues screen on tap.
        final router = GoRouter(
          initialLocation: '/assignments',
          routes: [
            GoRoute(
              path: '/assignments',
              builder: (_, __) => AssignmentListScreen(clock: () => now),
            ),
            GoRoute(
              path: '/sync',
              builder: (_, s) => Text('同步页:${s.uri.queryParameters['expand']}'),
            ),
          ],
        );
        addTearDown(router.dispose);
        store.replaceSyncReportForTest(
          const SyncReport(
            phase: SyncPhase.failed,
            issues: [SyncIssue(SyncIssueKind.authExpired, 'expired')],
          ),
        );
        await tester.pumpWidget(
          JournalScope(
            data: store,
            child: MaterialApp.router(routerConfig: router),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('home-sync-status')));
        await tester.pumpAndSettle();
        expect(find.text('同步页:issues'), findsOneWidget);

        // Recovery scope hides home-due-summary.
        router.go('/assignments?scope=noDeadline');
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('home-due-summary')), findsNothing);
      },
    );

    test(
      'M4 natural sort matches rune-by-rune order across surrogate pairs, fullwidth, digits, polyphones, and FB-005 overdue bottom',
      () {
        final now = DateTime(2026, 5, 10, 12, 0);
        final dueSoon = DateTime(2026, 5, 11, 18, 0);
        final dueLater = DateTime(2026, 5, 13, 18, 0);
        final overdue = DateTime(2026, 5, 9, 18, 0);

        Assignment makeItem({
          required String id,
          required String course,
          required String title,
          required DateTime deadline,
        }) => Assignment(
          id: id,
          courseName: course,
          title: title,
          deadlineAt: deadline,
          requirementsText: '',
          status: 'pending',
          lastSyncedAt: now,
          deadlineTrusted: true,
        );

        final items = <Assignment>[
          makeItem(
            id: 'n10',
            course: '高等数学',
            title: '第10章作业',
            deadline: dueSoon,
          ),
          makeItem(id: 'n2', course: '高等数学', title: '第2章作业', deadline: dueSoon),
          makeItem(
            id: 'n002',
            course: '高等数学',
            title: '第002章作业',
            deadline: dueSoon,
          ),
          makeItem(
            id: 'emoji',
            course: '高等数学',
            title: '😀 实验报告',
            deadline: dueSoon,
          ),
          makeItem(
            id: 'fullwidth',
            course: '高等数学',
            title: '！实验报告',
            deadline: dueSoon,
          ),
          makeItem(
            id: 'poly-a',
            course: '重庆历史',
            title: '重修说明',
            deadline: dueLater,
          ),
          makeItem(
            id: 'poly-b',
            course: '音乐鉴赏',
            title: '乐理练习',
            deadline: dueLater,
          ),
          makeItem(
            id: 'over',
            course: '大学物理',
            title: '已逾期作业',
            deadline: overdue,
          ),
        ];

        // 1) Title sort: fullwidth '！' (U+FF01) MUST sort BEFORE Emoji '😀' (U+1F600)
        //    just like `.runes` code point comparison (UTF-16 surrogate pair 0xD83D < 0xFF01 would invert this!).
        final byTitle = AssignmentQuery.sortHome(
          items,
          HomeSortOrder.title,
          now: now,
        );
        expect(byTitle.last.id, 'over', reason: 'FB-005 overdue stays bottom');
        final fullwidthIdx = byTitle.indexWhere((a) => a.id == 'fullwidth');
        final emojiIdx = byTitle.indexWhere((a) => a.id == 'emoji');
        expect(fullwidthIdx, lessThan(emojiIdx));

        // Natural numeric segments: 第2章 < 第002章 (tie broken by raw length/string) < 第10章
        final n2Idx = byTitle.indexWhere((a) => a.id == 'n2');
        final n002Idx = byTitle.indexWhere((a) => a.id == 'n002');
        final n10Idx = byTitle.indexWhere((a) => a.id == 'n10');
        expect(n2Idx, lessThan(n10Idx));
        expect(n002Idx, lessThan(n10Idx));

        // 2) Deadline asc & desc both keep overdue at the very bottom (FB-005).
        final byAsc = AssignmentQuery.sortHome(
          items,
          HomeSortOrder.deadlineAsc,
          now: now,
        );
        final byDesc = AssignmentQuery.sortHome(
          items,
          HomeSortOrder.deadlineDesc,
          now: now,
        );
        expect(byAsc.last.id, 'over');
        expect(byDesc.last.id, 'over');
        expect(byAsc.first.deadlineAt, dueSoon);
        expect(byDesc.first.deadlineAt, dueLater);

        // 3) Course sort orders courses deterministically by natural pinyin
        //    ('重庆历史' < '大学物理' < '高等数学' < '音乐鉴赏') and preserves all items.
        final byCourse = AssignmentQuery.sortHome(
          items,
          HomeSortOrder.courseName,
          now: now,
        );
        expect(byCourse, hasLength(items.length));
        expect(byCourse.first.courseName, '重庆历史');
        final mathItems = byCourse
            .where((a) => a.courseName == '高等数学')
            .toList();
        expect(
          mathItems.indexWhere((a) => a.id == 'fullwidth'),
          lessThan(mathItems.indexWhere((a) => a.id == 'emoji')),
        );
        expect(
          mathItems.indexWhere((a) => a.id == 'n2'),
          lessThan(mathItems.indexWhere((a) => a.id == 'n10')),
        );
      },
    );
  });
}

import 'package:test/test.dart';
import 'package:journal_core/journal_core.dart';

Assignment _sortRecord(
  String workId, {
  required String courseName,
  required String title,
  DateTime? deadlineAt,
  bool trusted = true,
  bool failed = false,
  String? rawDeadline,
  String status = 'pending',
  String courseId = '1',
  String classId = '2',
}) => Assignment(
  id: 'cx:work:$courseId:$classId:$workId',
  courseName: courseName,
  title: title,
  deadlineAt: deadlineAt,
  deadlineTrusted: trusted,
  deadlineReadFailed: failed,
  deadlineRawText: rawDeadline,
  requirementsText: '',
  status: status,
  lastSyncedAt: DateTime.utc(2026, 11, 12),
);

void main() {
  test(
    'ASTRA trusted official deadline takeover survives two delayed aliases',
    () {
      const key = 'cx:activity:1:2:45',
          first = 'legacy-first',
          second = 'legacy-second';
      final manual = DateTime.utc(2030, 1, 1),
          official = DateTime.utc(2030, 2, 1);
      final record = Assignment(
        id: first,
        source: AssignmentSource.classroomActivity,
        activityType: 42,
        persistedCourseTaskKey: key,
        courseName: 'fixture',
        title: 'activity',
        deadlineAt: official,
        deadlineTrusted: true,
        requirementsText: '',
        status: 'pending',
        lastSyncedAt: DateTime.utc(2029),
      );
      final local = LocalCourseworkState()
          .withManualDeadline(key, const [], manual)
          .withManualDeadline(first, const [], DateTime.utc(2030, 1, 2))
          .withManualDeadline(second, const [], DateTime.utc(2030, 1, 3));
      final seen = CourseworkDeadline.reconcileWithAssignments(
        local,
        [record, record.copyWith(id: second)],
        syncedCanonicalKeys: {key},
      );
      expect(CourseworkDeadline.resolveFor(record, seen)?.at, official);
      final degraded = record.copyWith(deadlineReadFailed: true);
      final after = CourseworkDeadline.resolveFor(degraded, seen);
      expect(after, isNull);
      expect(seen.entries[key]?.officialTakenOver, isTrue);
      expect(seen.entries.keys, [key]);
    },
  );
  test(
    'reconcile keeps conflicting alias fields, and preserves canonical clears',
    () {
      const work = 'cx:activity:1:2:45';
      const first = 'legacy-first-45';
      const second = 'legacy-second-45';
      final item = Assignment(
        id: first,
        source: AssignmentSource.classroomActivity,
        activityType: 42,
        persistedCourseTaskKey: work,
        courseName: 'Fixture',
        title: 'Activity',
        deadlineAt: null,
        deadlineTrusted: false,
        requirementsText: '',
        status: 'pending',
        lastSyncedAt: DateTime.utc(2026),
      );
      final deadline = DateTime.utc(2026, 12, 20);
      final cleared = LocalCourseworkState()
          .withManualDeadline(work, const [], deadline)
          .withManualDeadline(work, const [], null);
      final withAlias = cleared.withManualDeadline(first, const [], deadline);
      final conflicting = withAlias.withManualDeadline(
        second,
        const [],
        deadline.add(const Duration(days: 1)),
      );
      var reported = 0;
      expect(
        CourseworkDeadline.reconcileWithAssignments(conflicting, [
          item,
          item.copyWith(id: second),
        ], onAliasConflict: (_) => reported++),
        conflicting,
      );
      expect(reported, 1);
      expect(
        CourseworkDeadline.reconcileWithAssignments(withAlias, [item]),
        cleared,
      );
    },
  );

  test('a legacy record cannot use an exam key as its primary state key', () {
    const examKey = 'exam:1:2:3';
    final legacy = Assignment(
      id: examKey,
      source: AssignmentSource.legacyUnknown,
      courseName: 'Fixture',
      title: 'Legacy imported record',
      deadlineAt: null,
      requirementsText: '',
      status: 'unknown',
      lastSyncedAt: DateTime.utc(2026),
    );
    final local = LocalCourseworkState().withLocallyCompleted(
      examKey,
      const [],
      true,
    );
    expect(CourseworkDeadline.entryFor(legacy, local), isNull);
    expect(
      AssignmentPersonalStateCoordinator.computeLocallyCompletedState(
        currentState: local,
        target: legacy,
        completed: false,
      ),
      local,
    );
  });

  test(
    'an alternate coursework key cannot replace or erase another sync key',
    () {
      const activity = 'cx:activity:1:2:3';
      const work = 'cx:work:1:2:4';
      final item = Assignment(
        id: work,
        courseName: 'Fixture',
        title: 'Activity with a retained identity',
        deadlineAt: null,
        deadlineTrusted: false,
        requirementsText: '',
        status: 'pending',
        lastSyncedAt: DateTime.utc(2026),
        source: AssignmentSource.classroomActivity,
        persistedCourseTaskKey: activity,
        activityType: 42,
      );
      expect(CourseworkDeadline.keyFor(item), activity);
      final state = LocalCourseworkState().withLocallyCompleted(
        work,
        const [],
        true,
      );
      expect(CourseworkDeadline.entryFor(item, state), isNull);
      expect(CourseworkDeadline.reconcileWithAssignments(state, [item]), state);
      final edited = state.withLocallyCompleted(activity, [work], true);
      expect(edited.entries.keys, unorderedEquals([activity, work]));
      expect(
        edited.withLocallyCompleted(activity, [work], false).entries[work],
        state.entries[work],
      );
    },
  );

  test(
    'exam aliases stay independent of homework and activity state changes',
    () {
      const activity = 'cx:activity:1:2:3';
      const examAliases = [
        'exam:1:2:4',
        'cx:exam:1:2:4',
        'cx:examNotice:inbox:4',
      ];
      final state = LocalCourseworkState(
        entries: {
          for (final alias in examAliases)
            alias: const LocalCourseworkEntry(locallyCompleted: true),
        },
      );
      expect(state.entryForAliases([activity, ...examAliases]), isNull);
      final edited = state.withLocallyCompleted(activity, examAliases, true);
      expect(edited.entries.keys, unorderedEquals([activity, ...examAliases]));
      for (final alias in examAliases) {
        final item = Assignment(
          id: alias,
          courseName: 'Fixture',
          title: 'Activity with an unrelated cached key',
          deadlineAt: null,
          deadlineTrusted: false,
          requirementsText: '',
          status: 'pending',
          lastSyncedAt: DateTime.utc(2026),
          source: AssignmentSource.classroomActivity,
          persistedCourseTaskKey: activity,
          activityType: 42,
        );
        expect(CourseworkDeadline.entryFor(item, state), isNull);
        expect(
          CourseworkDeadline.reconcileWithAssignments(state, [item]),
          state,
        );
        expect(edited.entries[alias], state.entries[alias]);
      }
    },
  );

  test(
    'a synced canonical key discards later aliases while unknown lineage preserves them',
    () {
      const alias = 'retained-local-activity';
      const canonical = 'cx:activity:1:2:5';
      final item = Assignment(
        id: alias,
        courseName: 'Fixture',
        title: 'Cached activity',
        deadlineAt: null,
        deadlineTrusted: false,
        requirementsText: '',
        status: 'pending',
        lastSyncedAt: DateTime.utc(2026),
        source: AssignmentSource.classroomActivity,
        persistedCourseTaskKey: canonical,
        activityType: 42,
      );
      expect(CourseworkDeadline.keyFor(item), canonical);
      final old = LocalCourseworkState().withLocallyCompleted(
        alias,
        const [],
        true,
      );
      expect(
        CourseworkDeadline.reconcileWithAssignments(old, [
          item,
        ], syncedCanonicalKeys: null),
        old,
      );
      expect(
        CourseworkDeadline.reconcileWithAssignments(
          old,
          [item],
          syncedCanonicalKeys: {canonical},
        ).entries,
        isEmpty,
      );
      final fresh = CourseworkDeadline.reconcileWithAssignments(old, [item]);
      expect(fresh.entries[canonical]?.locallyCompleted, isTrue);
      expect(fresh.entries.containsKey(alias), isFalse);
    },
  );

  test(
    'next recommendation selects trusted future pending independently of sorting',
    () {
      final now = DateTime.utc(2026, 11, 16);
      final expired = _sortRecord(
        'old',
        courseName: 'A',
        title: 'old',
        deadlineAt: now.subtract(const Duration(days: 1)),
      );
      final unknown = _sortRecord(
        'unknown',
        courseName: 'A',
        title: 'unknown',
        status: 'unknown',
        deadlineAt: now.add(const Duration(minutes: 1)),
      );
      final failed = _sortRecord(
        'failed',
        courseName: 'A',
        title: 'failed',
        failed: true,
        deadlineAt: now.add(const Duration(minutes: 2)),
      );
      final next = _sortRecord(
        'next',
        courseName: 'A',
        title: 'next',
        deadlineAt: now.add(const Duration(hours: 1)),
      );
      final records = [expired, unknown, failed, next];
      expect(
        AssignmentQuery.sortHome(
          records,
          HomeSortOrder.deadlineAsc,
          now: now,
        ).first,
        unknown,
      );
      expect(AssignmentQuery.nextActionable(records, now: now), next);
      expect(
        AssignmentQuery.nextActionable([expired, unknown, failed], now: now),
        isNull,
      );
    },
  );

  test('sortHome supports all orders without mutating the source list', () {
    final now = DateTime.utc(2026, 11, 12, 2);
    final alpha = _sortRecord(
      'a',
      courseName: ' course b ',
      title: 'alpha',
      deadlineAt: now.add(const Duration(days: 5)),
    );
    final bravo = _sortRecord(
      'b',
      courseName: 'course A',
      title: 'Bravo',
      deadlineAt: now.add(const Duration(days: 1)),
    );
    final cachedFailure = _sortRecord(
      'c',
      courseName: 'course C',
      title: 'charlie',
      deadlineAt: now.subtract(const Duration(days: 1)),
      failed: true,
    );
    final unknownYear = _sortRecord(
      'd',
      courseName: 'course D',
      title: 'delta',
      trusted: false,
      rawDeadline: '11月20日（年份待确认）',
    );
    final noDeadline = _sortRecord('e', courseName: 'course E', title: 'echo');
    final records = [noDeadline, cachedFailure, bravo, unknownYear, alpha];
    final originalOrder = records.toList();

    List<String> ids(HomeSortOrder order) => AssignmentQuery.sortHome(
      records,
      order,
      now: now,
    ).map((assignment) => assignment.title).toList();

    expect(ids(HomeSortOrder.grouped), [
      'echo',
      'charlie',
      'Bravo',
      'delta',
      'alpha',
    ]);
    expect(records, originalOrder);
    expect(
      identical(
        AssignmentQuery.sortHome(records, HomeSortOrder.grouped, now: now),
        records,
      ),
      isFalse,
    );
    expect(ids(HomeSortOrder.deadlineAsc), [
      'Bravo',
      'alpha',
      'charlie',
      'delta',
      'echo',
    ]);
    expect(ids(HomeSortOrder.deadlineDesc), [
      'alpha',
      'Bravo',
      'charlie',
      'delta',
      'echo',
    ]);
    expect(ids(HomeSortOrder.courseName), [
      'Bravo',
      'alpha',
      'charlie',
      'delta',
      'echo',
    ]);
    expect(ids(HomeSortOrder.title), [
      'alpha',
      'Bravo',
      'echo',
      'charlie',
      'delta',
    ]);
  });

  test('sort ties preserve same-title classes with deterministic identity', () {
    final now = DateTime.utc(2026, 11, 12, 2);
    final sameDeadline = now.add(const Duration(days: 2));
    final classNine = _sortRecord(
      'same',
      courseName: '同名课程',
      title: '同名作业',
      deadlineAt: sameDeadline,
      courseId: '1',
      classId: '9',
    );
    final classThree = _sortRecord(
      'same',
      courseName: '同名课程',
      title: '同名作业',
      deadlineAt: sameDeadline,
      courseId: '1',
      classId: '3',
    );
    final earlierTitle = _sortRecord(
      'same',
      courseName: '同名课程',
      title: 'A 作业',
      deadlineAt: sameDeadline,
      courseId: '1',
      classId: '1',
    );
    final idZulu = _sortRecord(
      'id-z',
      courseName: '同名课程',
      title: '同名作业',
      deadlineAt: sameDeadline,
      courseId: '1',
      classId: '2',
    );
    final idAlpha = _sortRecord(
      'id-a',
      courseName: '同名课程',
      title: '同名作业',
      deadlineAt: sameDeadline,
      courseId: '1',
      classId: '2',
    );
    final records = [classNine, idZulu, earlierTitle, classThree, idAlpha];

    final sorted = AssignmentQuery.sortHome(
      records,
      HomeSortOrder.deadlineAsc,
      now: now,
    );
    expect(sorted.map((assignment) => assignment.courseKey), [
      '1:1',
      '1:2',
      '1:2',
      '1:3',
      '1:9',
    ]);
    expect(sorted[1].id, endsWith(':id-a'));
    expect(sorted[2].id, endsWith(':id-z'));

    final grouped = AssignmentQuery.home(records, now, {}).near;
    expect(grouped.map((assignment) => assignment.courseKey), [
      '1:1',
      '1:2',
      '1:2',
      '1:3',
      '1:9',
    ]);
    expect(grouped[1].id, endsWith(':id-a'));
    expect(grouped[2].id, endsWith(':id-z'));
  });

  test('FB-005 overdue stays after actionable and undated rows both ways', () {
    final now = DateTime.utc(2026, 11, 12, 2);
    final near = _sortRecord(
      'near',
      courseName: '课程',
      title: '近期',
      deadlineAt: now.add(const Duration(days: 1)),
    );
    final far = _sortRecord(
      'far',
      courseName: '课程',
      title: '较远',
      deadlineAt: now.add(const Duration(days: 20)),
    );
    final noDeadline = _sortRecord('none', courseName: '课程', title: '无截止');
    final pending = _sortRecord(
      'pending',
      courseName: '课程',
      title: '待确认',
      deadlineAt: now.subtract(const Duration(days: 5)),
      trusted: false,
    );
    final overdueOld = _sortRecord(
      'overdue-old',
      courseName: '课程',
      title: '早逾期',
      deadlineAt: now.subtract(const Duration(days: 4)),
    );
    final overdueNew = _sortRecord(
      'overdue-new',
      courseName: '课程',
      title: '晚逾期',
      deadlineAt: now.subtract(const Duration(days: 1)),
    );
    final records = [overdueOld, pending, far, noDeadline, overdueNew, near];

    List<String> titles(HomeSortOrder order) => AssignmentQuery.sortHome(
      records,
      order,
      now: now,
    ).map((assignment) => assignment.title).toList();

    expect(titles(HomeSortOrder.deadlineAsc), [
      '近期',
      '较远',
      '待确认',
      '无截止',
      '晚逾期',
      '早逾期',
    ]);
    expect(titles(HomeSortOrder.deadlineDesc), [
      '较远',
      '近期',
      '待确认',
      '无截止',
      '早逾期',
      '晚逾期',
    ]);
    expect(AssignmentQuery.home(records, now, {}).overdue, [
      overdueNew,
      overdueOld,
    ]);
  });

  test('overdue equal deadlines retain identity and input tie order', () {
    final now = DateTime.utc(2026, 11, 12, 2);
    final due = now.subtract(const Duration(days: 1));
    final z = _sortRecord('z', courseName: '课程', title: '同名', deadlineAt: due);
    final a = _sortRecord('a', courseName: '课程', title: '同名', deadlineAt: due);
    final duplicate = _sortRecord(
      'a',
      courseName: '课程',
      title: '同名',
      deadlineAt: due,
    );
    final records = [z, duplicate, a];
    for (final order in [
      HomeSortOrder.deadlineAsc,
      HomeSortOrder.deadlineDesc,
    ]) {
      final sorted = AssignmentQuery.sortHome(records, order, now: now);
      expect(sorted.map((record) => record.id), [a.id, a.id, z.id]);
      expect(identical(sorted[0], duplicate), isTrue);
      expect(identical(sorted[1], a), isTrue);
    }
  });

  test(
    'course order groups alphabetically while legacy title order retains buckets',
    () {
      final now = DateTime.utc(2026, 11, 12, 2);
      final actionable = _sortRecord(
        'actionable',
        courseName: 'Zulu',
        title: 'Zulu',
        deadlineAt: now.add(const Duration(days: 1)),
      );
      final noDeadline = _sortRecord(
        'none',
        courseName: 'Albatross',
        title: 'Albatross',
      );
      final pending = _sortRecord(
        'pending',
        courseName: 'Alpha',
        title: 'Alpha',
        trusted: false,
      );
      final overdue = _sortRecord(
        'overdue',
        courseName: 'Beta',
        title: 'Beta',
        deadlineAt: now.subtract(const Duration(days: 1)),
      );
      final records = [overdue, pending, actionable, noDeadline];

      List<String> titles(HomeSortOrder order) => AssignmentQuery.sortHome(
        records,
        order,
        now: now,
      ).map((assignment) => assignment.title).toList();

      expect(titles(HomeSortOrder.courseName), [
        'Albatross',
        'Alpha',
        'Beta',
        'Zulu',
      ]);
      expect(titles(HomeSortOrder.title), [
        'Albatross',
        'Zulu',
        'Alpha',
        'Beta',
      ]);
    },
  );

  test(
    'name order uses pinyin, case-insensitive English and natural numbers',
    () {
      final now = DateTime.utc(2026, 11, 12, 2);
      final due = now.add(const Duration(days: 1));
      final courseRecords = [
        _sortRecord('1', courseName: '数学', title: '一', deadlineAt: due),
        _sortRecord('2', courseName: 'beta', title: '二', deadlineAt: due),
        _sortRecord('3', courseName: '北京', title: '三', deadlineAt: due),
        _sortRecord('4', courseName: '重庆', title: '四', deadlineAt: due),
        _sortRecord('5', courseName: 'Alpha', title: '五', deadlineAt: due),
      ];
      final titleRecords = [
        _sortRecord('6', courseName: '课程', title: '作业10', deadlineAt: due),
        _sortRecord('7', courseName: '课程', title: '作业2', deadlineAt: due),
        _sortRecord('8', courseName: '课程', title: '英语', deadlineAt: due),
        _sortRecord('9', courseName: '课程', title: 'alpha', deadlineAt: due),
      ];

      expect(
        AssignmentQuery.sortHome(
          courseRecords,
          HomeSortOrder.courseName,
          now: now,
        ).map((assignment) => assignment.courseName),
        ['Alpha', '北京', 'beta', '重庆', '数学'],
      );
      expect(
        AssignmentQuery.sortHome(
          titleRecords,
          HomeSortOrder.title,
          now: now,
        ).map((assignment) => assignment.title),
        ['alpha', '英语', '作业2', '作业10'],
      );
    },
  );

  test('name ties use raw text, course identity and input order', () {
    final now = DateTime.utc(2026, 11, 12, 2);
    final due = now.add(const Duration(days: 1));
    final li = _sortRecord('li', courseName: '课程', title: '李', deadlineAt: due);
    final liHomophone = _sortRecord(
      'homophone',
      courseName: '课程',
      title: '里',
      deadlineAt: due,
    );
    final duplicateA = _sortRecord(
      'duplicate',
      courseName: '课程',
      title: '同名',
      deadlineAt: due,
    );
    final duplicateB = duplicateA.copyWith(requirementsText: 'different');

    expect(
      AssignmentQuery.sortHome(
        [liHomophone, duplicateB, li, duplicateA],
        HomeSortOrder.title,
        now: now,
      ).map((assignment) => assignment.title),
      ['李', '里', '同名', '同名'],
    );
    final stable = AssignmentQuery.sortHome(
      [duplicateB, duplicateA],
      HomeSortOrder.title,
      now: now,
    );
    expect(stable[0].requirementsText, 'different');
    expect(stable[1].requirementsText, '');
  });

  test(
    'formal scope and horizon keep unknown discoverable and history folded',
    () {
      final now = DateTime.utc(2026, 11, 4, 2);
      Assignment a(String id, int days, String status) => Assignment(
        id: id,
        courseName: '同名课',
        title: id,
        deadlineAt: now.add(Duration(days: days)),
        requirementsText: '',
        status: status,
        lastSyncedAt: now,
      );
      final records = [
        a('cx:work:1:2:1', 1, 'pending'),
        a('cx:work:1:3:1', 45, 'returned'),
        a('cx:work:1:2:2', -20, 'pending'),
        a('cx:work:1:2:3', 2, 'unknown'),
        a('cx:activity:1:2:4', 1, 'pending'),
        a('cx:work:1:2:5', 1, 'submitted'),
      ];
      final g = AssignmentQuery.home(records, now, {});
      expect(g.near.map((a) => a.id), ['cx:work:1:2:1']);
      expect(g.far.length, 1);
      expect(g.overdue.length, 1);
      expect(g.uncertain.length, 1);
      expect(AssignmentQuery.scope(records, {'1:3'}).length, 1);
      expect(
        Assignment.fromJson(records[4].toJson()).source,
        AssignmentSource.classroomActivity,
      );
    },
  );
  test('calendar business day is Beijing even with UTC input', () {
    final a = Assignment(
      id: 'cx:work:1:2:3',
      courseName: '课',
      title: '题',
      deadlineAt: DateTime.utc(2026, 11, 4, 17),
      requirementsText: '',
      status: 'pending',
      lastSyncedAt: DateTime.utc(2026),
    );
    expect(
      AssignmentQuery.forDay(
        [a],
        DateTime(2026, 11, 5),
        {},
        now: DateTime.utc(2026, 11, 4, 2),
      ).length,
      1,
    );
  });
  test('calendar excludes retained historical deadline after read failure', () {
    final now = DateTime.utc(2026, 11, 4, 2);
    final failedRead = Assignment(
      id: 'cx:work:1:2:3',
      courseName: '课',
      title: '题',
      deadlineAt: DateTime.utc(2026, 11, 5, 2),
      requirementsText: '',
      status: 'pending',
      deadlineTrusted: true,
      deadlineReadFailed: true,
      lastSyncedAt: now,
    );

    expect(
      AssignmentQuery.forDay([failedRead], DateTime(2026, 11, 5), {}, now: now),
      isEmpty,
    );
    expect(AssignmentQuery.home([failedRead], now, {}).uncertain, [failedRead]);
    expect(AssignmentQuery.home([failedRead], now, {}).near, isEmpty);
  });

  test(
    'queryClassificationDistinguishesNoDeadlineFromRetainedUntrustedDates',
    () {
      final now = DateTime.utc(2026, 11, 4, 2);
      final retained = _sortRecord(
        'retained',
        courseName: '课程',
        title: '保留但不可信',
        deadlineAt: now.add(const Duration(days: 1)),
        trusted: false,
      );
      final readFailed = _sortRecord(
        'read-failed',
        courseName: '课程',
        title: '读取失败保留日期',
        deadlineAt: now.add(const Duration(days: 1)),
        failed: true,
      );
      final trusted = _sortRecord(
        'trusted',
        courseName: '课程',
        title: '可信日期',
        deadlineAt: now.add(const Duration(days: 1)),
      );
      final clear = _sortRecord('clear', courseName: '课程', title: '明确无截止');
      final failedWithoutDate = _sortRecord(
        'failed-no-date',
        courseName: '课程',
        title: '读取失败且无日期',
        failed: true,
      );
      final rows = [retained, readFailed, trusted, clear, failedWithoutDate];

      List<String> titles(AssignmentDeadlineFilter filter) =>
          AssignmentQuery.filterHome(
            rows,
            deadline: filter,
            now: now,
          ).map((assignment) => assignment.title).toList();

      expect(titles(AssignmentDeadlineFilter.noDeadline), ['明确无截止']);
      expect(titles(AssignmentDeadlineFilter.uncertain), [
        '保留但不可信',
        '读取失败保留日期',
        '读取失败且无日期',
      ]);
      expect(
        AssignmentQuery.forDay(
          rows,
          DateTime(2026, 11, 5),
          {},
          now: now,
        ).map((assignment) => assignment.title),
        ['可信日期'],
      );

      final groups = AssignmentQuery.home(rows, now, {});
      expect(groups.uncertain.map((assignment) => assignment.title), [
        '保留但不可信',
        '读取失败保留日期',
        '读取失败且无日期',
      ]);
      expect(groups.noDeadline.map((assignment) => assignment.title), [
        '明确无截止',
      ]);
      expect(groups.near.map((assignment) => assignment.title), ['可信日期']);
    },
  );

  test('search matches title and course without changing source scope', () {
    final now = DateTime.utc(2026, 11, 4, 2);
    Assignment work(
      String id, {
      required String title,
      required String course,
      String status = 'pending',
      DateTime? due,
    }) => Assignment(
      id: id,
      courseName: course,
      title: title,
      deadlineAt: due ?? now.add(const Duration(days: 1)),
      requirementsText: '',
      status: status,
      lastSyncedAt: now,
    );
    final rows = [
      work('cx:work:1:2:a', title: '高数练习', course: '高等数学'),
      work('cx:work:1:2:b', title: 'English Essay', course: '大学英语'),
      work('cx:activity:1:2:c', title: '高数课堂活动', course: '高等数学'),
      work(
        'cx:work:1:2:d',
        title: '高数已提交',
        course: '高等数学',
        status: 'submitted',
      ),
    ];

    expect(
      AssignmentQuery.filterHome(
        rows,
        query: '英语',
        deadline: AssignmentDeadlineFilter.all,
        now: now,
      ).map((a) => a.id),
      ['cx:work:1:2:b'],
    );
    expect(
      AssignmentQuery.filterHome(
        rows,
        query: '高数',
        deadline: AssignmentDeadlineFilter.all,
        now: now,
      ).map((a) => a.id),
      ['cx:work:1:2:a'],
    );
  });

  test('not expired includes future deadlines and confirmed no deadline', () {
    final now = DateTime.utc(2026, 11, 1, 9);
    Assignment row(
      String id, {
      DateTime? due,
      String status = 'pending',
      bool trusted = true,
      bool failed = false,
      String courseId = '1',
    }) => _sortRecord(
      id,
      courseName: '课程',
      title: id,
      deadlineAt: due,
      status: status,
      trusted: trusted,
      failed: failed,
      courseId: courseId,
    );
    final future = now.add(const Duration(microseconds: 1));
    final rows = [
      row('future', due: future),
      row('other', due: future, courseId: '2'),
      row('past', due: now.subtract(const Duration(microseconds: 1))),
      row('exact', due: now),
      row('none'),
      row('failed', due: future, failed: true),
      row('untrusted', due: future, trusted: false),
      row('unknown', due: future, status: 'unknown'),
      row('done', due: future, status: 'submitted'),
    ];
    List<String> ids(AssignmentDeadlineFilter filter) =>
        AssignmentQuery.filterHome(
          rows,
          deadline: filter,
          now: now.toLocal(),
        ).map((a) => a.title).toList();
    expect(ids(AssignmentDeadlineFilter.notExpired), [
      'future',
      'other',
      'none',
    ]);
    expect(ids(AssignmentDeadlineFilter.overdue), ['past', 'exact']);
    expect(ids(AssignmentDeadlineFilter.noDeadline), ['none']);
    expect(ids(AssignmentDeadlineFilter.uncertain), [
      'failed',
      'untrusted',
      'unknown',
    ]);
    expect(
      AssignmentQuery.filterHome(
        rows,
        deadline: AssignmentDeadlineFilter.notExpired,
        query: 'future',
        courseKey: '1:2',
        now: now,
      ).map((a) => a.title),
      ['future'],
    );
  });
  test('deadline filters distinguish horizons overdue unknown and undated', () {
    final now = DateTime.utc(2026, 11, 4, 2);
    Assignment work(
      String id, {
      DateTime? due,
      String status = 'pending',
      bool trusted = true,
      bool failed = false,
    }) => Assignment(
      id: 'cx:work:1:2:$id',
      courseName: '课程',
      title: id,
      deadlineAt: due,
      requirementsText: '',
      status: status,
      deadlineTrusted: trusted,
      deadlineReadFailed: failed,
      lastSyncedAt: now,
    );
    final rows = [
      work('today', due: now.add(const Duration(hours: 1))),
      work('week', due: now.add(const Duration(days: 7))),
      work('month', due: now.add(const Duration(days: 30))),
      work('late', due: now.subtract(const Duration(minutes: 1))),
      work('unknown', status: 'unknown', due: now.add(const Duration(days: 1))),
      work(
        'failed',
        due: now.add(const Duration(days: 1)),
        trusted: false,
        failed: true,
      ),
      work('none'),
    ];
    List<String> ids(AssignmentDeadlineFilter filter) =>
        AssignmentQuery.filterHome(
          rows,
          deadline: filter,
          now: now,
        ).map((a) => a.id.split(':').last).toList();

    expect(ids(AssignmentDeadlineFilter.next7Days), ['today', 'week']);
    expect(ids(AssignmentDeadlineFilter.next30Days), [
      'today',
      'week',
      'month',
    ]);
    expect(ids(AssignmentDeadlineFilter.overdue), ['late']);
    expect(ids(AssignmentDeadlineFilter.uncertain), ['unknown', 'failed']);
    expect(ids(AssignmentDeadlineFilter.noDeadline), ['none']);
  });

  test(
    'yearless exam display time participates in both chronological sorts',
    () {
      final now = DateTime.utc(2026, 11, 16);
      final formalExam = Assignment(
        id: 'cx:exam:1:2:3',
        source: AssignmentSource.exam,
        courseName: '大学英语',
        title: '开放性期中考试',
        deadlineAt: null,
        requirementsText: '以官方考试列表为准',
        status: 'unknown',
        lastSyncedAt: now,
        exam: const ExamInfo(examId: '3', courseId: '1', clazzId: '2'),
      );
      final notice = Assignment(
        id: 'cx:examNotice:inbox:n',
        source: AssignmentSource.exam,
        courseName: '大学英语',
        title: '开放性期中考试',
        deadlineAt: null,
        requirementsText: '考试时间：11-16 07:06:00 至 11-30 07:06:31',
        status: 'unknown',
        lastSyncedAt: now,
        exam: const ExamInfo(
          examId: 'n',
          relatedExamId: '3',
          courseId: '1',
          clazzId: '2',
          noticeOnly: true,
          durationMinutes: 60,
        ),
      );
      final december = _sortRecord(
        'dec',
        courseName: 'A',
        title: '十二月作业',
        deadlineAt: DateTime.utc(2026, 12, 2),
      );
      final january = _sortRecord(
        'jan',
        courseName: 'B',
        title: '一月作业',
        deadlineAt: DateTime.utc(2027, 1, 30),
      );
      final sources = [january, notice, december, formalExam];

      final futureNotice = notice.copyWith(
        requirementsText: '考试时间：11-20 07:06 至 11-20 09:06',
      );
      for (final rows in [
        <Assignment>[futureNotice],
        <Assignment>[formalExam, futureNotice],
      ]) {
        for (final filter in [
          AssignmentDeadlineFilter.next7Days,
          AssignmentDeadlineFilter.next30Days,
          AssignmentDeadlineFilter.notExpired,
        ]) {
          expect(
            AssignmentQuery.filterHome(rows, deadline: filter, now: now),
            isEmpty,
            reason: 'yearless evidence must not prove $filter',
          );
        }
        expect(AssignmentQuery.filterHome(rows, now: now), isNotEmpty);
      }

      expect(
        AssignmentQuery.sortHome(
          [january, formalExam, december],
          HomeSortOrder.deadlineAsc,
          now: now,
          sourceRecords: sources,
        ).map((assignment) => assignment.title),
        ['开放性期中考试', '十二月作业', '一月作业'],
      );
      expect(
        AssignmentQuery.sortHome(
          [january, formalExam, december],
          HomeSortOrder.deadlineDesc,
          now: now,
          sourceRecords: sources,
        ).map((assignment) => assignment.title),
        ['一月作业', '十二月作业', '开放性期中考试'],
      );
      expect(formalExam.exam!.startAt, isNull);
      expect(formalExam.exam!.startTrusted, isFalse);
    },
  );

  test('course sort uses display time inside the same course', () {
    final now = DateTime.utc(2026, 11, 16);
    final notice = Assignment(
      id: 'cx:examNotice:inbox:course-sort',
      source: AssignmentSource.exam,
      courseName: '大学英语',
      title: '英语考试',
      deadlineAt: null,
      requirementsText: '考试时间：11-16 07:06 至 11-30 07:06',
      status: 'unknown',
      lastSyncedAt: now,
      exam: const ExamInfo(examId: 'course-sort', noticeOnly: true),
    );
    final laterSameCourse = _sortRecord(
      'later-same',
      courseName: '大学英语',
      title: '英语十二月作业',
      deadlineAt: DateTime.utc(2026, 12, 2),
    );
    final otherCourse = _sortRecord(
      'other',
      courseName: '高等数学',
      title: '数学作业',
      deadlineAt: DateTime.utc(2026, 11, 18),
    );

    expect(
      AssignmentQuery.sortHome(
        [otherCourse, laterSameCourse, notice],
        HomeSortOrder.courseName,
        now: now,
      ).map((assignment) => assignment.title),
      ['英语考试', '英语十二月作业', '数学作业'],
    );
  });

  test('explicit notice year is preserved when display order is projected', () {
    final now = DateTime.utc(2026, 11, 16);
    final notice = Assignment(
      id: 'cx:examNotice:inbox:future-year',
      source: AssignmentSource.exam,
      courseName: '合成课程',
      title: '明年考试',
      deadlineAt: null,
      requirementsText: '考试时间：2027-01-05 07:06 至 2027-01-05 08:06',
      status: 'unknown',
      lastSyncedAt: now,
      exam: const ExamInfo(examId: 'future-year', noticeOnly: true),
    );

    expect(
      AssignmentQuery.displayTimelineAt(notice, records: [notice], now: now),
      DateTime.utc(2027, 1, 4, 23, 6).toLocal(),
    );
    expect(notice.exam!.startAt, isNull);
    expect(notice.exam!.startTrusted, isFalse);
  });

  test('home unfinished scope matches current-todo callers for every type', () {
    final now = DateTime.utc(2026, 11, 16);
    Assignment homework(String id, String status, DateTime due) => Assignment(
      id: 'cx:work:1:2:$id',
      courseName: '高等数学',
      title: '作业$id',
      deadlineAt: due,
      requirementsText: '',
      status: status,
      lastSyncedAt: now,
    );
    final first = homework('1', 'submitted', DateTime.utc(2026, 11, 1));
    final second = homework('2', 'submitted', DateTime.utc(2026, 11, 2));
    final pending = homework('3', 'pending', DateTime.utc(2026, 11, 20));

    expect(
      AssignmentQuery.filterHome(
        [first, second, pending],
        includeHistorical: false,
        now: now,
      ),
      [pending],
    );
    expect(
      AssignmentQuery.filterHome(
        [first, second, pending],
        type: AssignmentTypeFilter.homework,
        includeHistorical: false,
        now: now,
      ),
      [pending],
    );
    expect(
      AssignmentQuery.filterHome(
        [first, second, pending],
        type: AssignmentTypeFilter.exam,
        includeHistorical: false,
        now: now,
      ).map((assignment) => assignment.id).toSet(),
      isEmpty,
    );
    expect(AssignmentQuery.currentDisplay([first, second, pending], now), [
      pending,
    ]);
  });

  test('yearless exam stays visible but is not confirmed unexpired', () {
    final now = DateTime.utc(2026, 11, 16);
    final notice = Assignment(
      id: 'cx:examNotice:inbox:active',
      source: AssignmentSource.exam,
      courseName: '大学英语',
      title: '开放性期中考试',
      deadlineAt: null,
      requirementsText: '考试时间：11-16 07:06:00 至 11-30 07:06:31',
      status: 'unknown',
      lastSyncedAt: now,
      exam: const ExamInfo(
        examId: 'active',
        noticeOnly: true,
        durationMinutes: 60,
      ),
    );
    final pendingHomework = _sortRecord(
      'pending',
      courseName: '课程',
      title: '未截止作业',
      deadlineAt: DateTime.utc(2026, 12, 5),
    );
    final completedHomework = _sortRecord(
      'done',
      courseName: '课程',
      title: '已完成作业',
      deadlineAt: DateTime.utc(2026, 11, 21),
      status: 'submitted',
    );
    final rows = [notice, completedHomework, pendingHomework];

    expect(
      AssignmentQuery.filterHome(
        rows,
        deadline: AssignmentDeadlineFilter.notExpired,
        includeHistorical: true,
        now: now,
      ).map((assignment) => assignment.title),
      ['未截止作业'],
    );
    expect(
      AssignmentQuery.filterHome(
        rows,
        deadline: AssignmentDeadlineFilter.notExpired,
        includeHistorical: true,
        now: DateTime.utc(2026, 12, 1),
      ).map((assignment) => assignment.title),
      ['未截止作业'],
    );
  });

  test(
    'yearless leap day cannot be projected into a non-leap current year',
    () {
      final now = DateTime.utc(2026, 2, 1);
      final notice = Assignment(
        id: 'cx:examNotice:inbox:leap',
        source: AssignmentSource.exam,
        courseName: '合成课程',
        title: '闰日考试',
        deadlineAt: null,
        requirementsText: '考试时间：2-29 08:00 至 3-01 09:00',
        status: 'unknown',
        lastSyncedAt: now,
        exam: const ExamInfo(examId: 'leap', noticeOnly: true),
      );

      expect(
        AssignmentQuery.displayTimelineAt(notice, records: [notice], now: now),
        isNull,
      );
      expect(
        AssignmentQuery.filterHome(
          [notice],
          deadline: AssignmentDeadlineFilter.notExpired,
          includeHistorical: true,
          now: now,
        ),
        isEmpty,
      );
      expect(notice.exam!.startAt, isNull);
      expect(notice.exam!.startTrusted, isFalse);
    },
  );

  test('conflicting notice durations cannot create a display timeline', () {
    final now = DateTime.utc(2026, 11, 16);
    final formal = Assignment(
      id: 'cx:exam:1:2:3',
      source: AssignmentSource.exam,
      courseName: '合成课程',
      title: '时长冲突考试',
      deadlineAt: null,
      requirementsText: '以官方列表为准',
      status: 'unknown',
      lastSyncedAt: now,
      exam: const ExamInfo(examId: '3', courseId: '1', clazzId: '2'),
    );
    Assignment notice(String id, int duration) => Assignment(
      id: 'cx:examNotice:inbox:$id',
      source: AssignmentSource.exam,
      courseName: '合成课程',
      title: '时长冲突考试',
      deadlineAt: null,
      requirementsText: '考试时间：11-20 07:06 至 11-20 08:06',
      status: 'unknown',
      lastSyncedAt: now,
      exam: ExamInfo(
        examId: id,
        relatedExamId: '3',
        courseId: '1',
        clazzId: '2',
        noticeOnly: true,
        durationMinutes: duration,
      ),
    );
    final later = _sortRecord(
      'later',
      courseName: '课程',
      title: '后续作业',
      deadlineAt: DateTime.utc(2026, 12, 1),
    );
    final sources = [later, formal, notice('n1', 60), notice('n2', 90)];

    expect(
      AssignmentQuery.displayTimelineAt(formal, records: sources, now: now),
      isNull,
    );
    expect(
      AssignmentQuery.sortHome(
        [formal, later],
        HomeSortOrder.deadlineAsc,
        now: now,
        sourceRecords: sources,
      ),
      [later, formal],
    );
    expect(
      AssignmentQuery.filterHome(
        sources,
        deadline: AssignmentDeadlineFilter.notExpired,
        includeHistorical: true,
        now: now,
      ),
      [later],
    );
  });

  test('conflicting notice ranges cannot create a display timeline', () {
    final now = DateTime.utc(2026, 11, 16);
    final formal = Assignment(
      id: 'cx:exam:1:2:4',
      source: AssignmentSource.exam,
      courseName: '合成课程',
      title: '时间冲突考试',
      deadlineAt: null,
      requirementsText: '以官方列表为准',
      status: 'unknown',
      lastSyncedAt: now,
      exam: const ExamInfo(examId: '4', courseId: '1', clazzId: '2'),
    );
    Assignment notice(String id, String range) => Assignment(
      id: 'cx:examNotice:inbox:$id',
      source: AssignmentSource.exam,
      courseName: '合成课程',
      title: '时间冲突考试',
      deadlineAt: null,
      requirementsText: '考试时间：$range',
      status: 'unknown',
      lastSyncedAt: now,
      exam: ExamInfo(
        examId: id,
        relatedExamId: '4',
        courseId: '1',
        clazzId: '2',
        noticeOnly: true,
      ),
    );
    final later = _sortRecord(
      'later',
      courseName: '课程',
      title: '后续作业',
      deadlineAt: DateTime.utc(2026, 12, 1),
    );
    final sources = [
      later,
      formal,
      notice('n1', '11-20 07:06 至 11-20 08:06'),
      notice('n2', '11-21 07:06 至 11-21 08:06'),
    ];

    expect(
      AssignmentQuery.displayTimelineAt(formal, records: sources, now: now),
      isNull,
    );
    expect(
      AssignmentQuery.sortHome(
        [formal, later],
        HomeSortOrder.deadlineAsc,
        now: now,
        sourceRecords: sources,
      ),
      [later, formal],
    );
  });

  test(
    'Phase 2B CourseworkDeadline projection and FB-005 manual overdue order',
    () {
      final now = DateTime.utc(2026, 11, 20, 4);
      final untrustedWork = _sortRecord(
        'm1',
        courseName: '计算机网络',
        title: '实验一',
        deadlineAt: null,
        trusted: false,
      );
      final confirmedNoLimit = _sortRecord(
        'nolimit',
        courseName: '计算机网络',
        title: '长期练习',
        deadlineAt: null,
        trusted: true,
      );
      final trustedOfficial = _sortRecord(
        'official',
        courseName: '计算机网络',
        title: '正式截止',
        deadlineAt: now.add(const Duration(days: 5)),
        trusted: true,
      );
      final exam = Assignment(
        id: 'cx:exam:1:2:9',
        source: AssignmentSource.exam,
        courseName: '计算机网络',
        title: '期中考试',
        deadlineAt: null,
        requirementsText: '',
        status: 'pending',
        lastSyncedAt: now,
        exam: const ExamInfo(examId: '9', courseId: '1', clazzId: '2'),
      );

      expect(CourseworkDeadline.canSetManualDeadline(untrustedWork), isTrue);
      expect(
        CourseworkDeadline.canSetManualDeadline(confirmedNoLimit),
        isFalse,
      );
      expect(CourseworkDeadline.canSetManualDeadline(trustedOfficial), isFalse);
      expect(CourseworkDeadline.canSetManualDeadline(exam), isFalse);

      final manualFuture = now.add(const Duration(days: 2));
      final manualPast = now.subtract(const Duration(hours: 2));
      expect(
        CourseworkDeadline.resolve(untrustedWork, manualFuture),
        CourseworkDeadline(
          at: manualFuture,
          source: CourseworkDeadlineSource.manual,
        ),
      );
      expect(
        CourseworkDeadline.resolve(confirmedNoLimit, manualFuture),
        isNull,
      );
      expect(
        CourseworkDeadline.resolve(trustedOfficial, manualFuture),
        CourseworkDeadline(
          at: trustedOfficial.deadlineAt!,
          source: CourseworkDeadlineSource.official,
        ),
      );
      // Once taken over, subsequent transient read failure cannot resurrect stale manual value.
      expect(
        CourseworkDeadline.resolve(
          untrustedWork.copyWith(deadlineReadFailed: true),
          manualFuture,
          officialTakenOver: true,
        ),
        isNull,
      );

      // Same UTC minute equality independent of timezone offset / seconds.
      expect(
        CourseworkDeadline.sameUtcMinute(
          DateTime.utc(2026, 11, 25, 15, 59, 0),
          DateTime.utc(2026, 11, 25, 15, 59, 42),
        ),
        isTrue,
      );

      // Filter + FB-005 bidirectional overdue placement with manual past deadline.
      final pastWork = _sortRecord(
        'past-manual',
        courseName: '高等数学',
        title: '手动已过作业',
        deadlineAt: null,
        trusted: false,
      );
      final state = LocalCourseworkState()
          .withManualDeadline(
            CourseworkDeadline.keyFor(untrustedWork),
            const [],
            manualFuture,
          )
          .withManualDeadline(
            CourseworkDeadline.keyFor(pastWork),
            const [],
            manualPast,
          );
      final items = [pastWork, trustedOfficial, untrustedWork];
      expect(
        AssignmentQuery.filterHome(
          items,
          deadline: AssignmentDeadlineFilter.next7Days,
          now: now,
          coursework: state,
        ).map((a) => a.title),
        unorderedEquals(['实验一', '正式截止']),
      );
      expect(
        AssignmentQuery.filterHome(
          items,
          deadline: AssignmentDeadlineFilter.overdue,
          now: now,
          coursework: state,
        ).single.title,
        '手动已过作业',
      );
      expect(
        AssignmentQuery.sortHome(
          items,
          HomeSortOrder.deadlineAsc,
          now: now,
          coursework: state,
        ).map((a) => a.title),
        ['实验一', '正式截止', '手动已过作业'],
      );
      expect(
        AssignmentQuery.sortHome(
          items,
          HomeSortOrder.deadlineDesc,
          now: now,
          coursework: state,
        ).map((a) => a.title),
        ['正式截止', '实验一', '手动已过作业'],
      );
    },
  );

  test(
    'FB-005 Chaoxing source boundary audit keeps historical and ended items out while preserving 30-day exemption',
    () {
      // 2026-12-12 12:00 Beijing time (UTC+8).
      final now = DateTime.utc(2026, 12, 12, 4);
      // Sep 1 00:00 Beijing time = 2026-08-31 16:00 UTC.
      final sepStart = DateTime.utc(2026, 8, 31, 16);
      final beforeTerm = sepStart.subtract(const Duration(milliseconds: 1));
      final exact30d = now.subtract(const Duration(days: 30));
      final beyond30d = exact30d.subtract(const Duration(milliseconds: 1));

      final pastNoRecentPublish = Assignment(
        id: 'cx:work:1:2:past-old',
        courseName: '高等数学',
        title: '往期无近期发布作业',
        deadlineAt: beforeTerm,
        publishedAt: beforeTerm.subtract(const Duration(days: 1)),
        deadlineTrusted: true,
        requirementsText: '',
        status: 'pending',
        lastSyncedAt: now,
      );
      final pastExact30dPublish = Assignment(
        id: 'cx:work:1:2:past-30d',
        courseName: '高等数学',
        title: '往期截止但30天内发布',
        deadlineAt: beforeTerm,
        publishedAt: exact30d,
        deadlineTrusted: true,
        requirementsText: '',
        status: 'pending',
        lastSyncedAt: now,
      );
      final pastBeyond30dPublish = Assignment(
        id: 'cx:work:1:2:past-30d-1ms',
        courseName: '高等数学',
        title: '往期截止且超出30天1ms发布',
        deadlineAt: beforeTerm,
        publishedAt: beyond30d,
        deadlineTrusted: true,
        requirementsText: '',
        status: 'pending',
        lastSyncedAt: now,
      );
      final currentOverdue = Assignment(
        id: 'cx:work:1:2:cur-over',
        courseName: '高等数学',
        title: '本学期真逾期作业',
        deadlineAt: now.subtract(const Duration(days: 1)),
        deadlineTrusted: true,
        requirementsText: '',
        status: 'pending',
        lastSyncedAt: now,
      );
      final manualOldUntrusted = Assignment(
        id: 'cx:work:1:2:manual-old',
        courseName: '高等数学',
        title: '官方不可信但手填旧截止',
        deadlineAt: null,
        deadlineTrusted: false,
        requirementsText: '',
        status: 'pending',
        lastSyncedAt: now,
      );
      final coursework = LocalCourseworkState().withManualDeadline(
        CourseworkDeadline.keyFor(manualOldUntrusted),
        const [],
        beforeTerm,
      );
      final classroomUnknownElapsed = Assignment(
        id: 'cx:activity:1:2:act-unk',
        courseName: '高等数学',
        title: '历史未知课堂练习',
        deadlineAt: now.subtract(const Duration(hours: 2)),
        deadlineTrusted: true,
        requirementsText: '',
        status: 'unknown',
        activityType: 42,
        lastSyncedAt: now,
      );
      final classroomPendingPast = Assignment(
        id: 'cx:activity:1:2:act-past',
        courseName: '高等数学',
        title: '往期未交课堂任务',
        deadlineAt: beforeTerm,
        deadlineTrusted: true,
        requirementsText: '',
        status: 'pending',
        activityType: 35,
        lastSyncedAt: now,
      );
      final classroomPendingCurrent = Assignment(
        id: 'cx:activity:1:2:act-cur',
        courseName: '高等数学',
        title: '本学期未交课堂任务',
        deadlineAt: now.subtract(const Duration(hours: 2)),
        deadlineTrusted: true,
        requirementsText: '',
        status: 'pending',
        activityType: 35,
        lastSyncedAt: now,
      );
      final examEndedLifecycle = Assignment(
        id: 'cx:exam:1:2:ex-ended',
        courseName: '高等数学',
        title: '已结束学习通考试',
        deadlineAt: null,
        requirementsText: '',
        status: 'pending',
        lastSyncedAt: now,
        exam: ExamInfo(
          examId: 'ex-ended',
          courseId: '1',
          clazzId: '2',
          startAt: now.subtract(const Duration(hours: 3)),
          endAt: now.subtract(const Duration(hours: 1)),
          startTrusted: true,
          endTrusted: true,
          lifecycle: 'ended',
        ),
      );
      final examCancelled = Assignment(
        id: 'cx:exam:1:2:ex-cancel',
        courseName: '高等数学',
        title: '已取消学习通考试',
        deadlineAt: null,
        requirementsText: '',
        status: 'pending',
        lastSyncedAt: now,
        exam: ExamInfo(
          examId: 'ex-cancel',
          courseId: '1',
          clazzId: '2',
          startAt: now.subtract(const Duration(hours: 3)),
          endAt: now.add(const Duration(hours: 1)),
          startTrusted: true,
          endTrusted: true,
          lifecycle: 'cancelled',
        ),
      );
      final examEndEqNow = Assignment(
        id: 'cx:exam:1:2:ex-eq-now',
        courseName: '高等数学',
        title: '恰在now结束考试',
        deadlineAt: null,
        requirementsText: '',
        status: 'pending',
        lastSyncedAt: now,
        exam: ExamInfo(
          examId: 'ex-eq-now',
          courseId: '1',
          clazzId: '2',
          startAt: now.subtract(const Duration(hours: 2)),
          endAt: now,
          startTrusted: true,
          endTrusted: true,
          lifecycle: 'inProgress',
        ),
      );
      final examStartOnly = Assignment(
        id: 'cx:exam:1:2:ex-start-only',
        courseName: '高等数学',
        title: '仅开考时间学习通考试',
        deadlineAt: null,
        requirementsText: '',
        status: 'pending',
        lastSyncedAt: now,
        exam: ExamInfo(
          examId: 'ex-start-only',
          courseId: '1',
          clazzId: '2',
          startAt: now.subtract(const Duration(hours: 1)),
          startTrusted: true,
          endTrusted: false,
          lifecycle: 'inProgress',
        ),
      );

      final all = [
        pastNoRecentPublish,
        pastExact30dPublish,
        pastBeyond30dPublish,
        currentOverdue,
        manualOldUntrusted,
        classroomUnknownElapsed,
        classroomPendingPast,
        classroomPendingCurrent,
        examEndedLifecycle,
        examCancelled,
        examEndEqNow,
        examStartOnly,
      ];

      final homeAll = AssignmentQuery.filterHome(
        all,
        now: now,
        coursework: coursework,
      );
      expect(
        homeAll.map((a) => a.id),
        unorderedEquals([
          pastExact30dPublish.id,
          currentOverdue.id,
          manualOldUntrusted.id,
          classroomPendingCurrent.id,
          examStartOnly.id,
        ]),
      );

      final homeOverdue = AssignmentQuery.filterHome(
        all,
        deadline: AssignmentDeadlineFilter.overdue,
        now: now,
        coursework: coursework,
      );
      expect(
        homeOverdue.map((a) => a.id),
        unorderedEquals([
          pastExact30dPublish.id,
          currentOverdue.id,
          manualOldUntrusted.id,
          classroomPendingCurrent.id,
        ]),
      );
      // Chaoxing exams never enter overdue even with startOnly.
      expect(
        AssignmentQuery.timelineBucketAt(examStartOnly, now),
        AssignmentDeadlineBucket.notExpiredWithDeadline,
      );
      expect(
        AssignmentQuery.timelineBucketAt(examEndEqNow, now),
        AssignmentDeadlineBucket.unconfirmed,
      );
      // Past-term excluded items remain queryable in LocalRecordQuery (allTerms).
      final groups = AssignmentGrouping.group(all);
      final recordResult = LocalRecordQuery.query(
        LocalRecordQuerySnapshot(
          assignments: all,
          localCourseTaskGroups: groups,
          localRecordGroups: groups,
          courseworkState: coursework,
        ),
        const LocalRecordFilterSpec(termScope: CourseTermScope.allTerms),
        now,
      );
      expect(
        recordResult.groups.map((g) => g.primary.id),
        containsAll([
          pastNoRecentPublish.id,
          pastBeyond30dPublish.id,
          classroomUnknownElapsed.id,
          classroomPendingPast.id,
          examEndedLifecycle.id,
          examCancelled.id,
          examEndEqNow.id,
        ]),
      );
    },
  );
}

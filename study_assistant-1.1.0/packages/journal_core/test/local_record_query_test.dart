import 'package:journal_core/journal_core.dart';
import 'package:test/test.dart';

Assignment _work({
  required String id,
  String courseId = '1',
  String clazzId = '2',
  String courseName = '高等数学',
  required String title,
  required String status,
  DateTime? deadlineAt,
  bool deadlineTrusted = true,
  bool deadlineReadFailed = false,
  DateTime? lastSyncedAt,
}) => Assignment(
  id: 'cx:work:$courseId:$clazzId:$id',
  courseName: courseName,
  title: title,
  deadlineAt: deadlineAt,
  deadlineTrusted: deadlineTrusted,
  deadlineReadFailed: deadlineReadFailed,
  requirementsText: '',
  status: status,
  lastSyncedAt: lastSyncedAt ?? DateTime.utc(2026, 11, 17, 0),
);

void main() {
  test(
    'pure LocalRecordQuery filters Beijing calendar ranges and pure data sources without Flutter',
    () {
      final now = DateTime.utc(2026, 11, 1, 0, 0);
      final inside7 = _work(
        id: 'inside-7',
        title: '第7天内已完成',
        status: 'submitted',
        deadlineAt: DateTime.utc(2026, 11, 7, 15, 59),
      );
      final outside7 = _work(
        id: 'outside-7',
        title: '第8天边界外',
        status: 'pending',
        deadlineAt: DateTime.utc(2026, 11, 7, 16, 0),
      );
      final untrusted = _work(
        id: 'untrusted',
        title: '年份待确认',
        status: 'pending',
        deadlineAt: DateTime.utc(2026, 11, 3, 4, 0),
        deadlineTrusted: false,
      );

      final seven = LocalRecordQuery.filterStatsRecords(
        [inside7, outside7, untrusted],
        StatsTimeRange.next7Days,
        now,
      );
      expect(seven.records.map((a) => a.id), [inside7.id]);
      expect(seven.excludedUnscheduledCount, 1);

      final groups = AssignmentGrouping.group([inside7, outside7]);
      final dataSource = LocalRecordQuerySnapshot(
        assignments: [inside7, outside7],
        localCourseTaskGroups: groups,
        localRecordGroups: groups,
      );
      final result = LocalRecordQuery.query(
        dataSource,
        const LocalRecordFilterSpec(status: LocalRecordStatusFilter.unfinished),
        now,
      );
      expect(result.groups.map((g) => g.primary.id), [outside7.id]);
    },
  );
}

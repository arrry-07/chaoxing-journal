import 'package:meta/meta.dart';

import '../models/assignment.dart';
import '../models/campus/campus_data.dart';
import '../models/local_coursework_state.dart';
import '../models/study_notebook.dart';
import 'assignment_query.dart';
import 'assignment_grouping.dart';

/// One home row projected from coursework, personal entries, or campus data.
@immutable
class HomeTimelineItem {
  const HomeTimelineItem._({
    this.assignment,
    this.manual,
    this.campus,
    this.preparedDisplayAt,
    this.preparedEndAt,
    this.sortIndex = 0,
    this.treatAsActiveForSorting = false,
  });

  factory HomeTimelineItem.assignment(Assignment assignment) =>
      HomeTimelineItem._(assignment: assignment);

  factory HomeTimelineItem.manual(ManualEntry entry) =>
      HomeTimelineItem._(manual: entry);

  final Assignment? assignment;
  final ManualEntry? manual;
  final CampusEntry? campus;
  final DateTime? preparedDisplayAt;
  final DateTime? preparedEndAt;
  final int sortIndex;
  final bool treatAsActiveForSorting;

  bool get isManual => manual != null;
  bool get isExam =>
      assignment?.isExam ??
      (manual != null
          ? manual?.kind == ManualEntry.kindExam
          : campus?.isExam ?? false);
  String get itemId => assignment?.id ?? manual?.pinKey ?? campus!.deepLinkId!;
  String get pinKey {
    final row = assignment;
    return row == null
        ? itemId
        : AssignmentGrouping.examKey(row) ?? row.courseTaskKey ?? row.id;
  }

  String get title => assignment?.title ?? manual?.title ?? campus!.title;
  String get courseKey =>
      assignment?.courseKey ?? campus?.eventKind?.name ?? '';
  String get displayCourse {
    final raw =
        assignment?.courseName ??
        manual?.course ??
        campus?.eventKind?.label ??
        '';
    final trimmed = raw.trim();
    if (trimmed.isNotEmpty || !isManual) return trimmed;
    if (!isExam) return '待办';
    return '考试';
  }

  /// Manual entries use their stored instant; Chaoxing records only use the
  /// trusted display projection, never the raw untrusted deadline.
  DateTime? get displayAt => isManual ? manual!.at : preparedDisplayAt;

  AssignmentDeadlineBucket bucketAt(
    DateTime now, {
    LocalCourseworkState coursework = const LocalCourseworkState.empty(),
  }) {
    if (assignment case final row?) {
      return AssignmentQuery.timelineBucketAt(row, now, coursework: coursework);
    }
    if (manual case final row?) {
      return HomeManualTimeline.manualBucketAt(
        treatAsActiveForSorting && row.done ? row.completed(false) : row,
        now,
      );
    }
    final event = campus!;
    if (event.completed) return AssignmentDeadlineBucket.completed;
    final end = event.endAt ?? event.alertAt;
    if (end == null) return AssignmentDeadlineBucket.confirmedNoDeadline;
    return end.isAfter(now)
        ? AssignmentDeadlineBucket.notExpiredWithDeadline
        : AssignmentDeadlineBucket.overdue;
  }
}

class HomeManualTimeline {
  const HomeManualTimeline._();

  static AssignmentDeadlineBucket manualBucketAt(
    ManualEntry entry,
    DateTime now,
  ) {
    if (entry.done) return AssignmentDeadlineBucket.completed;
    final at = entry.at;
    if (at == null) return AssignmentDeadlineBucket.confirmedNoDeadline;
    return at.isAfter(now)
        ? AssignmentDeadlineBucket.notExpiredWithDeadline
        : AssignmentDeadlineBucket.overdue;
  }

  static List<ManualEntry> filterManualEntries(
    List<ManualEntry> entries, {
    String query = '',
    String? selectedCourseName,
    AssignmentDeadlineFilter deadline = AssignmentDeadlineFilter.all,
    AssignmentTypeFilter type = AssignmentTypeFilter.all,
    Set<String> keepVisibleIds = const {},
    required DateTime now,
  }) {
    final needle = query.trim().toLowerCase();
    final course = selectedCourseName?.trim().toLowerCase();
    return [
      for (final entry in entries)
        if ((!entry.done || keepVisibleIds.contains(entry.id)) &&
            _matchesType(entry, type) &&
            (course == null ||
                course.isEmpty ||
                entry.course.trim().toLowerCase() == course) &&
            (needle.isEmpty ||
                entry.title.toLowerCase().contains(needle) ||
                entry.course.toLowerCase().contains(needle) ||
                entry.location.toLowerCase().contains(needle)) &&
            _matchesDeadline(
              entry.done && keepVisibleIds.contains(entry.id)
                  ? entry.completed(false)
                  : entry,
              deadline,
              now,
            ))
          entry,
    ];
  }

  static List<HomeTimelineItem> mergeAndSort({
    required List<Assignment> assignments,
    required List<ManualEntry> manualEntries,
    required HomeSortOrder order,
    required DateTime now,
    List<Assignment> sourceRecords = const [],
    AssignmentDisplayIndex? displayIndex,
    bool prioritizeStartOnly = true,
    LocalCourseworkState coursework = const LocalCourseworkState.empty(),
    Set<String> keepVisibleIds = const {},
    List<CampusEntry> campusEvents = const [],
  }) {
    final sources = sourceRecords.isEmpty ? assignments : sourceRecords;
    final items = <HomeTimelineItem>[
      for (var index = 0; index < assignments.length; index++)
        HomeTimelineItem._(
          assignment: assignments[index],
          sortIndex: index,
          preparedDisplayAt: AssignmentQuery.displayTimelineAt(
            assignments[index],
            records: sources,
            index: displayIndex,
            now: now,
            coursework: coursework,
          ),
          preparedEndAt:
              assignments[index].exam?.startTrusted == false &&
                  assignments[index].exam?.endTrusted == false
              ? AssignmentQuery.displayTimelineEndAt(
                  assignments[index],
                  records: sources,
                  index: displayIndex,
                  now: now,
                )
              : null,
        ),
      for (var index = 0; index < manualEntries.length; index++)
        HomeTimelineItem._(
          manual: manualEntries[index],
          sortIndex: assignments.length + index,
          preparedDisplayAt: manualEntries[index].at,
          treatAsActiveForSorting: keepVisibleIds.contains(
            manualEntries[index].id,
          ),
        ),
      for (var index = 0; index < campusEvents.length; index++)
        HomeTimelineItem._(
          campus: campusEvents[index],
          preparedDisplayAt: campusEvents[index].alertAt,
          sortIndex: assignments.length + manualEntries.length + index,
        ),
    ];
    if (order == HomeSortOrder.grouped || items.length <= 1) return items;
    final nearLimit = now.add(const Duration(days: 7));
    final prepared = [
      for (final item in items)
        _PreparedTimelineItem(
          item,
          order: order,
          now: now,
          nearLimit: nearLimit,
          prioritizeStartOnly: prioritizeStartOnly,
          coursework: coursework,
        ),
    ];
    prepared.sort((left, right) => _comparePrepared(left, right, order));
    return [for (final entry in prepared) entry.item];
  }

  static List<CampusEntry> filterCampusEvents(
    Iterable<CampusEntry> events, {
    required DateTime now,
    required String query,
    required AssignmentDeadlineFilter deadline,
    required AssignmentTypeFilter type,
  }) {
    final needle = query.trim().toLowerCase();
    final termStart = AssignmentQuery.semesterStartAt(now);
    return events.where((event) {
      final at = event.alertAt;
      if (event.completed || event.deepLinkId == null) {
        return false;
      }
      final end = event.endAt;
      if (end != null) {
        if (event.isExam && !end.isAfter(now)) return false;
        if (event.eventKind == CampusEventKind.mooc &&
            event.details['类别'] == '作业' &&
            end.isBefore(termStart)) {
          return false;
        }
      }
      final matchesType = switch (type) {
        AssignmentTypeFilter.all => true,
        AssignmentTypeFilter.homework || AssignmentTypeFilter.task =>
          event.eventKind == CampusEventKind.mooc &&
              event.details['类别'] != '测验',
        AssignmentTypeFilter.exam ||
        AssignmentTypeFilter.examNotice => event.isExam,
        AssignmentTypeFilter.todo => false,
      };
      if (!matchesType ||
          (needle.isNotEmpty &&
              !'${event.title} ${event.subtitle} ${event.eventKind?.label}'
                  .toLowerCase()
                  .contains(needle))) {
        return false;
      }
      if (at == null) {
        return deadline == AssignmentDeadlineFilter.all ||
            deadline == AssignmentDeadlineFilter.noDeadline;
      }
      final overdue = !(event.endAt ?? at).isAfter(now);
      return switch (deadline) {
        AssignmentDeadlineFilter.all => true,
        AssignmentDeadlineFilter.next7Days =>
          !overdue && !at.isAfter(now.add(const Duration(days: 7))),
        AssignmentDeadlineFilter.next30Days =>
          !overdue && !at.isAfter(now.add(const Duration(days: 30))),
        AssignmentDeadlineFilter.overdue => overdue,
        AssignmentDeadlineFilter.notExpired => !overdue,
        _ => false,
      };
    }).toList();
  }

  static bool _matchesType(ManualEntry entry, AssignmentTypeFilter type) =>
      switch (type) {
        AssignmentTypeFilter.all => true,
        AssignmentTypeFilter.homework || AssignmentTypeFilter.task => false,
        AssignmentTypeFilter.exam ||
        AssignmentTypeFilter.examNotice => entry.kind == ManualEntry.kindExam,
        AssignmentTypeFilter.todo => entry.kind == ManualEntry.kindTodo,
      };

  static bool _matchesDeadline(
    ManualEntry entry,
    AssignmentDeadlineFilter filter,
    DateTime now,
  ) {
    final at = entry.at;
    final bucket = manualBucketAt(entry, now);
    return switch (filter) {
      AssignmentDeadlineFilter.all => true,
      AssignmentDeadlineFilter.next7Days =>
        at != null &&
            at.isAfter(now) &&
            !at.isAfter(now.add(const Duration(days: 7))),
      AssignmentDeadlineFilter.next30Days =>
        at != null &&
            at.isAfter(now) &&
            !at.isAfter(now.add(const Duration(days: 30))),
      AssignmentDeadlineFilter.overdue =>
        bucket == AssignmentDeadlineBucket.overdue,
      AssignmentDeadlineFilter.uncertain => false,
      AssignmentDeadlineFilter.noDeadline =>
        bucket == AssignmentDeadlineBucket.confirmedNoDeadline,
      AssignmentDeadlineFilter.notExpired =>
        bucket == AssignmentDeadlineBucket.notExpiredWithDeadline ||
            bucket == AssignmentDeadlineBucket.confirmedNoDeadline,
    };
  }

  static int _comparePrepared(
    _PreparedTimelineItem left,
    _PreparedTimelineItem right,
    HomeSortOrder order,
  ) {
    if (order == HomeSortOrder.title) {
      // Name-only ordering still keeps untrusted and overdue records in their
      // bucket rank, matching AssignmentQuery.sortHome.
      final group = AssignmentQuery.nameGroupRank(
        left.bucket,
      ).compareTo(AssignmentQuery.nameGroupRank(right.bucket));
      if (group != 0) return group;
      return _comparePreparedNameKeys(left, right, courseFirst: false);
    }
    if (order == HomeSortOrder.courseName) {
      final course = left.courseNameKey.compareTo(right.courseNameKey);
      if (course != 0) return course;
      // Keep overdue rows at the bottom within each course (`UI-065`).
      final leftOverdue = left.bucket == AssignmentDeadlineBucket.overdue
          ? 1
          : 0;
      final rightOverdue = right.bucket == AssignmentDeadlineBucket.overdue
          ? 1
          : 0;
      if (leftOverdue != rightOverdue) {
        return leftOverdue.compareTo(rightOverdue);
      }
      final time = _compareAscending(left.item.displayAt, right.item.displayAt);
      if (time != 0) return time;
      return _comparePreparedNameKeys(left, right, courseFirst: true);
    }

    final tier = left.homeTier.compareTo(right.homeTier);
    if (tier != 0) return tier;
    final leftTime = left.homeTier == 1
        ? left.item.assignment?.availableFromAt
        : left.item.displayAt;
    final rightTime = right.homeTier == 1
        ? right.item.assignment?.availableFromAt
        : right.item.displayAt;
    if (leftTime == null && rightTime != null) return 1;
    if (rightTime == null && leftTime != null) return -1;
    if (leftTime != null && rightTime != null) {
      final time = leftTime.compareTo(rightTime);
      if (time != 0) {
        final reverse = left.homeTier == 4
            ? order == HomeSortOrder.deadlineAsc
            : order == HomeSortOrder.deadlineDesc;
        return reverse ? -time : time;
      }
    }
    return _comparePreparedNameKeys(left, right, courseFirst: true);
  }

  static int _homeTier(
    HomeTimelineItem item,
    AssignmentDeadlineBucket bucket,
    HomeSortOrder order,
    DateTime now,
    DateTime nearLimit,
    bool prioritizeStartOnly,
  ) {
    if (bucket == AssignmentDeadlineBucket.overdue ||
        _isElapsedNotice(item, now)) {
      return 4;
    }
    final time = item.displayAt;
    if (time != null) {
      return prioritizeStartOnly &&
              order == HomeSortOrder.deadlineAsc &&
              time.isAfter(nearLimit)
          ? 2
          : 0;
    }
    final assignment = item.assignment;
    if (prioritizeStartOnly &&
        assignment != null &&
        _isUndatedActiveWork(assignment) &&
        _hasStartAnchor(assignment)) {
      return 1;
    }
    return 3;
  }

  static bool _isElapsedNotice(HomeTimelineItem item, DateTime now) {
    final assignment = item.assignment;
    final exam = assignment?.exam;
    if (assignment == null || exam == null) return false;
    final end = item.preparedEndAt ?? item.displayAt;
    return exam.startTrusted == false &&
        exam.endTrusted == false &&
        !assignment.isCompleted &&
        item.displayAt != null &&
        end != null &&
        !end.isAfter(now);
  }

  static bool _isUndatedActiveWork(Assignment assignment) =>
      !assignment.isExam &&
      assignment.isPendingConfirmed &&
      assignment.status != 'overdue' &&
      assignment.deadlineAt == null &&
      (!assignment.deadlineReadFailed || _hasStartAnchor(assignment));

  static bool _hasStartAnchor(Assignment assignment) =>
      assignment.availableFromAt != null ||
      (assignment.availableFromText?.trim().isNotEmpty ?? false);

  static int _comparePreparedNameKeys(
    _PreparedTimelineItem left,
    _PreparedTimelineItem right, {
    required bool courseFirst,
  }) {
    final first = courseFirst
        ? left.courseNameKey.compareTo(right.courseNameKey)
        : left.titleKey.compareTo(right.titleKey);
    if (first != 0) return first;
    final second = courseFirst
        ? left.titleKey.compareTo(right.titleKey)
        : left.courseNameKey.compareTo(right.courseNameKey);
    if (second != 0) return second;
    final courseKey = left.courseIdKey.compareTo(right.courseIdKey);
    if (courseKey != 0) return courseKey;
    final itemId = left.itemIdKey.compareTo(right.itemIdKey);
    if (itemId != 0) return itemId;
    return left.item.sortIndex.compareTo(right.item.sortIndex);
  }

  static int _compareAscending(DateTime? left, DateTime? right) {
    if (left == null && right != null) return 1;
    if (right == null && left != null) return -1;
    if (left == null && right == null) return 0;
    return left!.compareTo(right!);
  }
}

class _PreparedTimelineItem {
  _PreparedTimelineItem(
    this.item, {
    required HomeSortOrder order,
    required DateTime now,
    required DateTime nearLimit,
    required bool prioritizeStartOnly,
    required LocalCourseworkState coursework,
  }) : bucket = item.bucketAt(now, coursework: coursework) {
    homeTier = HomeManualTimeline._homeTier(
      item,
      bucket,
      order,
      now,
      nearLimit,
      prioritizeStartOnly,
    );
  }

  final HomeTimelineItem item;
  final AssignmentDeadlineBucket bucket;
  late final int homeTier;
  late final NaturalSortKey courseNameKey = NaturalSortKey(item.displayCourse);
  late final NaturalSortKey titleKey = NaturalSortKey(item.title);
  late final NaturalSortKey courseIdKey = NaturalSortKey(item.courseKey);
  late final NaturalSortKey itemIdKey = NaturalSortKey(item.itemId);
}

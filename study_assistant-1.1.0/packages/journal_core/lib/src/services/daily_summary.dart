export 'reminder_health.dart';

import '../models/assignment.dart';
import '../models/local_coursework_state.dart';
import '../models/personal_workspace.dart';
import 'assignment_personal_state_coordinator.dart';
import 'assignment_reminder_planner.dart';
import 'coursework_deadline.dart';

class SummaryNotice {
  const SummaryNotice(this.id, this.at, this.body);
  final int id;
  final DateTime at;
  final String body;
}

class DailySummary {
  static const baseId = 1900000000;
  static List<SummaryNotice> build(
    List<Assignment> rows,
    PersonalWorkspace personal,
    DateTime now,
    DateTime? synced, {
    LocalCourseworkState coursework = const LocalCourseworkState.empty(),
    Map<String, Assignment>? planAssignmentsById,
    bool Function(Assignment assignment)? isEffectivelyCompleted,
  }) {
    if (!personal.summaryEnabled) return [];
    final assignmentsById =
        planAssignmentsById ??
        <String, Assignment>{
          for (final assignment in rows) assignment.id: assignment,
        };
    final effectiveDone =
        isEffectivelyCompleted ??
        (Assignment assignment) =>
            CourseworkDeadline.isEffectivelyCompleted(assignment, coursework);
    final beijing = now.toUtc().add(const Duration(hours: 8));
    final result = <SummaryNotice>[];
    for (var i = 0; result.length < 7; i++) {
      final local = DateTime.utc(
        beijing.year,
        beijing.month,
        beijing.day + i,
        personal.summaryHour,
        personal.summaryMinute,
      );
      final at = local.subtract(const Duration(hours: 8)).toLocal();
      if (!at.isAfter(now)) continue;
      final day = PersonalWorkspace.dayKey(at);
      final due = rows.where((a) {
        if (a.isExam) return false;
        final entry = CourseworkDeadline.entryFor(a, coursework);
        final bucket = CourseworkDeadline.bucketAt(a, now, entry: entry);
        final resolved = CourseworkDeadline.resolveEntry(a, entry);
        return bucket == AssignmentDeadlineBucket.notExpiredWithDeadline &&
            resolved != null &&
            PersonalWorkspace.dayKey(resolved.at) == day;
      }).length;
      final exams = rows
          .where(
            (a) =>
                a.isExam &&
                AssignmentReminderSnapshot(
                  assignment: a,
                  hidden: false,
                  followed: true,
                ).eligibleAt(at) &&
                PersonalWorkspace.dayKey(a.reminderAnchorAt!) == day,
          )
          .length;
      final examText = exams == 0 ? '' : ' · 今日开考 $exams 项';
      final plans = personal.plans
          .where(
            (p) =>
                p.day == day &&
                !AssignmentPersonalStateCoordinator.isDailyPlanEffectivelyDone(
                  p,
                  assignment: assignmentsById[p.assignmentId],
                  isEffectivelyCompleted: effectiveDone,
                ),
          )
          .length;
      final stamp = synced == null ? '尚未同步' : PersonalWorkspace.dayKey(synced);
      result.add(
        SummaryNotice(
          baseId + result.length,
          at,
          '今日截止 $due 项$examText · 个人计划 $plans 项。基于 $stamp 本机快照，请打开应用刷新核对。',
        ),
      );
    }
    return result;
  }
}

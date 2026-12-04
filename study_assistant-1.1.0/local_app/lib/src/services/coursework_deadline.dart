import 'package:flutter/foundation.dart';

import '../models/assignment.dart';
import '../models/local_coursework_state.dart';
import 'assignment_grouping.dart';

enum CourseworkDeadlineSource { official, manual }

@immutable
class CourseworkDeadline {
  const CourseworkDeadline({
    required this.at,
    required this.source,
  });

  final DateTime at;
  final CourseworkDeadlineSource source;

  bool get isManual => source == CourseworkDeadlineSource.manual;
  bool get isOfficial => source == CourseworkDeadlineSource.official;

  static String keyFor(Assignment assignment) {
    final canonical =
        AssignmentGrouping.examKey(assignment) ?? assignment.courseTaskKey;
    if (canonical != null) return canonical;
    final id = assignment.id;
    if (!assignment.isExam &&
        (LocalCourseworkState.isExamAlias(id) ||
            LocalCourseworkState.isSyncedKey(id))) {
      return '';
    }
    return id;
  }

  static Set<String> aliasesFor(Assignment assignment) {
    final canonical = keyFor(assignment);
    if (canonical.isEmpty) return const {};
    return {
      canonical,
      if (assignment.isExam || !LocalCourseworkState.isExamAlias(assignment.id))
        assignment.id,
      if (assignment.courseTaskKey case final key?
          when assignment.isExam || !LocalCourseworkState.isExamAlias(key))
        key,
    };
  }

  static bool sameUtcMinute(DateTime left, DateTime right) {
    final a = left.toUtc();
    final b = right.toUtc();
    return a.year == b.year &&
        a.month == b.month &&
        a.day == b.day &&
        a.hour == b.hour &&
        a.minute == b.minute;
  }

  static bool isLocallyCompletedEntry(
    Assignment assignment,
    LocalCourseworkEntry? entry,
  ) =>
      !assignment.isCompleted && (entry?.locallyCompleted == true);

  static bool isEffectivelyCompletedEntry(
    Assignment assignment,
    LocalCourseworkEntry? entry,
  ) =>
      assignment.isCompleted || (entry?.locallyCompleted == true);

  static bool isLocallyCompleted(
    Assignment assignment,
    LocalCourseworkState state,
  ) =>
      isLocallyCompletedEntry(assignment, entryFor(assignment, state));

  static bool isEffectivelyCompleted(
    Assignment assignment,
    LocalCourseworkState state,
  ) =>
      isEffectivelyCompletedEntry(assignment, entryFor(assignment, state));

  static bool canSetManualDeadline(
    Assignment assignment, {
    LocalCourseworkEntry? entry,
  }) =>
      !assignment.isExam &&
      !isEffectivelyCompletedEntry(assignment, entry) &&
      assignment.isInAssignmentScope &&
      (!assignment.deadlineTrusted || assignment.deadlineReadFailed);

  /// Read-only deadline projection keeping official trusted decisions primary
  /// and preventing overtaken stale manual deadlines from resurrecting.
  static CourseworkDeadline? resolve(
    Assignment assignment,
    DateTime? manualDeadlineAt, {
    bool officialTakenOver = false,
  }) {
    if (assignment.isExam) {
      final startAt = assignment.exam?.startAt;
      if (assignment.exam?.startTrusted == true && startAt != null) {
        return CourseworkDeadline(
          at: startAt,
          source: CourseworkDeadlineSource.official,
        );
      }
      return null;
    }
    if (assignment.deadlineTrusted && !assignment.deadlineReadFailed) {
      final officialAt = assignment.deadlineAt;
      if (officialAt == null) return null;
      return CourseworkDeadline(
        at: officialAt,
        source: CourseworkDeadlineSource.official,
      );
    }
    if (officialTakenOver || manualDeadlineAt == null) return null;
    return CourseworkDeadline(
      at: manualDeadlineAt,
      source: CourseworkDeadlineSource.manual,
    );
  }

  static LocalCourseworkEntry? entryFor(
    Assignment assignment,
    LocalCourseworkState state,
  ) {
    if (state.isEmpty) return null;
    return state.entryForAliases(aliasesFor(assignment));
  }

  static CourseworkDeadline? resolveEntry(
    Assignment assignment,
    LocalCourseworkEntry? entry,
  ) =>
      resolve(
        assignment,
        entry?.manualDeadlineAt,
        officialTakenOver: entry?.officialTakenOver == true,
      );

  static CourseworkDeadline? resolveFor(
    Assignment assignment,
    LocalCourseworkState state,
  ) =>
      resolveEntry(assignment, entryFor(assignment, state));

  /// Projects the unified deadline bucket without mutating or promoting
  /// official server trust flags.
  static AssignmentDeadlineBucket bucketAt(
    Assignment assignment,
    DateTime now, {
    LocalCourseworkEntry? entry,
    LocalCourseworkState? state,
  }) {
    final resolvedEntry =
        entry ?? (state == null ? null : entryFor(assignment, state));
    if (isEffectivelyCompletedEntry(assignment, resolvedEntry)) {
      return AssignmentDeadlineBucket.completed;
    }
    if (assignment.isExam) {
      if (!assignment.timelineTrusted ||
          assignment.timelineAt == null ||
          !assignment.isPendingConfirmed ||
          assignment.exam?.lifecycle == 'ended' ||
          assignment.exam?.lifecycle == 'cancelled' ||
          (assignment.exam?.endTrusted == true &&
              assignment.exam?.endAt != null &&
              !assignment.exam!.endAt!.isAfter(now))) {
        return AssignmentDeadlineBucket.unconfirmed;
      }
      return AssignmentDeadlineBucket.notExpiredWithDeadline;
    }
    final resolved = resolveEntry(assignment, resolvedEntry);
    if (resolved == null || resolved.isOfficial) {
      return assignment.deadlineBucketAt(now);
    }
    if (assignment.status == 'overdue') {
      return !resolved.at.isAfter(now)
          ? AssignmentDeadlineBucket.overdue
          : AssignmentDeadlineBucket.unconfirmed;
    }
    if (!assignment.isPendingConfirmed) {
      return AssignmentDeadlineBucket.unconfirmed;
    }
    return resolved.at.isAfter(now)
        ? AssignmentDeadlineBucket.notExpiredWithDeadline
        : AssignmentDeadlineBucket.overdue;
  }

  /// Retains manual values for sync while trusted official observations take
  /// over locally. An unverified cloud lineage leaves aliases alone.
  static LocalCourseworkState reconcileWithAssignments(
    LocalCourseworkState state,
    Iterable<Assignment> records, {
    Set<String>? syncedCanonicalKeys = const {},
    void Function()? onAliasConflict,
  }) {
    if (state.isEmpty) return state;
    final byCanonical = <String, List<Assignment>>{};
    for (final assignment in records) {
      final key = keyFor(assignment);
      if (key.isNotEmpty) {
        byCanonical.putIfAbsent(key, () => []).add(assignment);
      }
    }
    var next = state;
    for (final group in byCanonical.entries) {
      final canonicalKey = group.key;
      final syncedKey = LocalCourseworkState.isSyncedKey(canonicalKey);
      final aliases = {
        for (final key in group.value.expand(aliasesFor))
          if (key != canonicalKey &&
              !byCanonical.containsKey(key) &&
              LocalCourseworkState.canMergeAlias(canonicalKey, key) &&
              (!syncedKey || syncedCanonicalKeys != null))
            key,
      };
      final existing = next.entries[canonicalKey];
      LocalCourseworkEntry? resolved = existing;
      if (aliases.isNotEmpty) {
        final completion = <bool>{};
        final deadlines = <DateTime?>{};
        var takenOver = false;
        for (final alias in aliases) {
          final value = next.entries[alias];
          if (value == null) continue;
          if (value.locallyCompleted || value.completionCleared) {
            completion.add(value.locallyCompleted);
          }
          if (value.manualDeadlineAt != null || value.manualDeadlineCleared) {
            deadlines.add(value.manualDeadlineAt?.toUtc());
            takenOver |= value.officialTakenOver;
          }
        }
        if (completion.length > 1 || deadlines.length > 1) {
          onAliasConflict?.call();
          continue;
        }
        if (!(syncedCanonicalKeys?.contains(canonicalKey) ?? false)) {
          final own = existing ?? const LocalCourseworkEntry();
          final completed = own.locallyCompleted || own.completionCleared
              ? own.locallyCompleted
              : completion.firstOrNull;
          final hasOwnDeadline =
              own.manualDeadlineAt != null || own.manualDeadlineCleared;
          final deadline =
              hasOwnDeadline ? own.manualDeadlineAt : deadlines.firstOrNull;
          final combined = LocalCourseworkEntry(
            locallyCompleted: completed == true,
            completionCleared: completed == false,
            manualDeadlineAt: deadline,
            manualDeadlineCleared: hasOwnDeadline
                ? own.manualDeadlineCleared
                : deadlines.contains(null),
            officialTakenOver: deadline != null &&
                (hasOwnDeadline ? own.officialTakenOver : takenOver),
          );
          resolved = combined.isEmpty ? null : combined;
        }
      }
      final replacement = resolved?.manualDeadlineAt != null &&
              group.value.any((assignment) =>
                  !assignment.isExam &&
                  assignment.deadlineTrusted &&
                  !assignment.deadlineReadFailed)
          ? resolved!.copyWith(officialTakenOver: true)
          : resolved;
      if (replacement != existing || aliases.any(next.entries.containsKey)) {
        next = next.withEntry(canonicalKey, aliases, replacement);
      }
    }
    return next;
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is CourseworkDeadline &&
        at.toUtc() == other.at.toUtc() &&
        source == other.source;
  }

  @override
  int get hashCode => Object.hash(at.toUtc(), source);
}

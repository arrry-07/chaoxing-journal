import 'package:journal_core/journal_core.dart';

/// Narrow class-B contract for personal-state writes that currently take a
/// raw `SharedPreferences` handle or live as direct Store calls (planned to
/// merge into `PersonalStateRepository` in P2 part 2).
///
/// Invariants:
/// 1. Account-scoped write guard (master plan #3): writes run inside the
///    active account scope and respect [canCommit].
/// 2. Side-effect ordering (exec plan 2.5): callers keep
///    `_markReminderMutationPending` before [saveUnfollowedCourses] and
///    widget refresh after persistence completes.
abstract interface class PersonalStateDirectWritesRepository {
  Future<Set<String>> acknowledgeDeadlineChange({
    required String normalizedChangeId,
    required Set<String> inMemoryAcknowledgedIds,
    required Iterable<String> currentChangeIds,
    required String account,
    Future<bool> Function()? canCommit,
    void Function(Set<String> committedSet)? onCommittedInLease,
  });

  Future<Set<String>> loadUnfollowedCourses([String? account]);

  Future<void> saveUnfollowedCourses(
    Set<String> courseKeys,
    String? account, {
    Future<bool> Function()? canCommit,
  });

  Future<void> saveCourseTermPreferences(
    CourseTermPreferences value,
    String account, {
    Future<bool> Function()? canCommit,
  });
}

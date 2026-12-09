import 'package:journal_core/journal_core.dart';
import 'package:journal_data/journal_data.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'local_assignment_repository.dart';

/// [SharedPreferences]-backed implementation of
/// [PersonalStateDirectWritesRepository] sharing the single
/// [LocalAssignmentRepository] write queue and cross-engine lease.
class SharedPrefsPersonalStateDirectWritesRepository
    implements PersonalStateDirectWritesRepository {
  const SharedPrefsPersonalStateDirectWritesRepository({
    required LocalAssignmentRepository repository,
  }) : _repository = repository;

  final LocalAssignmentRepository _repository;

  static const String _unfollowedCoursesPref =
      StorageKeyRegistry.unfollowedCourses;

  @override
  Future<Set<String>> acknowledgeDeadlineChange({
    required String normalizedChangeId,
    required Set<String> inMemoryAcknowledgedIds,
    required Iterable<String> currentChangeIds,
    required String account,
    Future<bool> Function()? canCommit,
    void Function(Set<String> committedSet)? onCommittedInLease,
  }) => _repository.runScopedWrite(
    (prefs) async {
      final durable = await _repository
          .readAcknowledgedDeadlineChangeIdsInPrefs(prefs);
      final merged = <String>{...inMemoryAcknowledgedIds, ...durable};
      final nextOrdered = <String>[
        normalizedChangeId,
        for (final changeId in currentChangeIds)
          if (merged.contains(changeId) && changeId != normalizedChangeId)
            changeId,
        for (final id in merged)
          if (id != normalizedChangeId) id,
      ];
      final nextSet = nextOrdered.take(300).toSet();
      await _repository.writeAcknowledgedDeadlineChangeIdsInPrefs(
        prefs,
        nextOrdered,
      );
      onCommittedInLease?.call(nextSet);
      return nextSet;
    },
    account: account,
    canCommit: canCommit,
  );

  @override
  Future<Set<String>> loadUnfollowedCourses([String? account]) =>
      _repository.runScopedRead(
        (prefs) async =>
            (prefs.getStringList(_unfollowedCoursesPref) ?? const <String>[])
                .toSet(),
        account: account,
      );

  @override
  Future<void> saveUnfollowedCourses(
    Set<String> courseKeys,
    String? account, {
    Future<bool> Function()? canCommit,
  }) => _repository.runScopedWrite(
    (prefs) async {
      if (!await prefs.setStringList(
        _unfollowedCoursesPref,
        courseKeys.toList(),
      )) {
        throw StateError('课程关注设置未能保存，请重试');
      }
    },
    account: account,
    canCommit: canCommit,
  );

  @override
  Future<void> saveCourseTermPreferences(
    CourseTermPreferences value,
    String account, {
    Future<bool> Function()? canCommit,
  }) => _repository.runScopedWrite(
    (prefs) => _repository.writeCourseTermPreferencesInPrefs(prefs, value),
    account: account,
    canCommit: canCommit,
  );
}

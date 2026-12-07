import 'course.dart';

enum AssignmentSyncScope {
  current('本学期优先'),
  all('全部学期'),
  targeted('定向课程');

  const AssignmentSyncScope(this.label);

  final String label;

  static AssignmentSyncScope? tryParse(String? raw) {
    if (raw == null) return null;
    final trimmed = raw.trim();
    for (final value in AssignmentSyncScope.values) {
      if (value.name == trimmed) return value;
    }
    // Retired scopes are unknown to callers; stored reports fall back to all.
    return null;
  }
}

abstract interface class CourseTermScopeLookup {
  bool isBlocked(String courseKey);
  bool isRecalled(String courseKey);
  bool isRestoredOverride(String courseKey);
  bool isActive(String courseKey);
  bool isActiveOrRecalled(String courseKey);
}

typedef SyncCourseSelector =
    SyncScopeSelection Function(List<ChaoxingCourseRef> catalog);

/// Result of projecting the full Chaoxing course catalog against a requested
/// [AssignmentSyncScope].
class SyncScopeSelection {
  SyncScopeSelection({
    required this.scope,
    required List<ChaoxingCourseRef> targetCourses,
    required Set<String> skippedCourseKeys,
    required this.includeAccountExams,
    this.skippedEndedCourses = 0,
  }) : targetCourses = List.unmodifiable(targetCourses),
       skippedCourseKeys = Set.unmodifiable(skippedCourseKeys);

  final AssignmentSyncScope scope;
  final List<ChaoxingCourseRef> targetCourses;
  final Set<String> skippedCourseKeys;
  final bool includeAccountExams;
  final int skippedEndedCourses;

  static String courseKeyOf(ChaoxingCourseRef ref) =>
      '${ref.courseId}:${ref.clazzId}';

  factory SyncScopeSelection.all(List<ChaoxingCourseRef> catalog) =>
      SyncScopeSelection(
        scope: AssignmentSyncScope.all,
        targetCourses: catalog,
        skippedCourseKeys: const {},
        includeAccountExams: true,
      );

  /// Filters the full fetched catalog according to [scope] without mutating
  /// the underlying catalog list.
  static SyncScopeSelection select({
    required List<ChaoxingCourseRef> catalog,
    required AssignmentSyncScope scope,
    required CourseTermScopeLookup termCatalog,
    Set<String> targetedCourseKeys = const {},
    DateTime? quickRefreshAt,
    Set<String> unfinishedCourseKeys = const {},
  }) {
    final targets = <ChaoxingCourseRef>[];
    final pastTargets = <ChaoxingCourseRef>[];
    final skipped = <String>{};
    var skippedEndedCourses = 0;
    for (final ref in catalog) {
      final key = courseKeyOf(ref);
      final ended =
          quickRefreshAt != null &&
          scope == AssignmentSyncScope.current &&
          !termCatalog.isBlocked(key) &&
          !termCatalog.isRecalled(key) &&
          !termCatalog.isRestoredOverride(key) &&
          !unfinishedCourseKeys.contains(key) &&
          (ref.courseEndAt?.isBefore(quickRefreshAt) ?? false);
      if (ended) skippedEndedCourses++;
      final include =
          !ended &&
          switch (scope) {
            AssignmentSyncScope.all => !termCatalog.isBlocked(key),
            AssignmentSyncScope.current =>
              termCatalog.isActiveOrRecalled(key) ||
                  (quickRefreshAt != null &&
                      !termCatalog.isBlocked(key) &&
                      unfinishedCourseKeys.contains(key)),
            AssignmentSyncScope.targeted => targetedCourseKeys.contains(key),
          };
      if (include) {
        final prioritized =
            scope != AssignmentSyncScope.all || termCatalog.isActive(key);
        (prioritized ? targets : pastTargets).add(ref);
      } else {
        skipped.add(key);
      }
    }

    return SyncScopeSelection(
      scope: scope,
      targetCourses: [...targets, ...pastTargets],
      skippedCourseKeys: skipped,
      skippedEndedCourses: skippedEndedCourses,
      includeAccountExams:
          scope == AssignmentSyncScope.current ||
          scope == AssignmentSyncScope.all,
    );
  }
}

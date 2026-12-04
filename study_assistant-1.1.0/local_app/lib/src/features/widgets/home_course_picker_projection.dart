import '../../models/study_notebook.dart';
import '../../services/assignment_query.dart';
import '../../services/assignment_store.dart';
import '../../services/home_course_filter.dart';
import '../../services/home_manual_timeline.dart';

typedef HomeCoursePickerProjection = ({
  List<HomeCourseFilterOption> options,
  Map<String, int> Function(
    String query,
    AssignmentTypeFilter type,
    AssignmentDeadlineFilter deadline,
  ) countsFor,
});

/// Shared projection for followed courses and live item counts across home and
/// the filter sheet's course picker.
HomeCoursePickerProjection computeHomeCoursePickerProjection({
  required AssignmentStore store,
  required DateTime now,
  required String? selectedCourseKey,
  AssignmentDisplayIndex? fallbackDisplayIndex,
}) {
  final coursework = store.courseworkState;
  final termCatalog = store.termCatalog;
  final allFollowedSources = [
    for (final group in store.localRecordGroups)
      if (!group.hidden &&
          (group.primary.courseKey == null ||
              (store.follows(group.primary.courseKey!) &&
                  !termCatalog.isBlocked(group.primary.courseKey!))))
        ...group.sources,
  ];
  final pickerIndex = allFollowedSources.isEmpty && fallbackDisplayIndex != null
      ? fallbackDisplayIndex
      : AssignmentDisplayIndex.from(allFollowedSources);
  final pickerAssignments = AssignmentQuery.currentDisplay(
    AssignmentQuery.scope(allFollowedSources, {}),
    now,
    index: pickerIndex,
    coursework: coursework,
  );
  final options = buildHomeCourseFilterOptions(
    assignments: pickerAssignments,
    catalog: [
      for (final course in store.courses)
        if (store.follows(course.key) && !termCatalog.isBlocked(course.key))
          course,
    ],
    records: allFollowedSources,
    selectedCourseKey: selectedCourseKey,
    termCatalog: termCatalog,
    includeIdleCourses: true,
  );
  return (
    options: options,
    countsFor: (query, type, deadline) => countHomeCourseItems(
          options: options,
          filteredAssignments: AssignmentQuery.filterHome(
            allFollowedSources,
            query: query,
            deadline: deadline,
            type: type,
            includeHistorical: false,
            index: pickerIndex,
            now: now,
            coursework: coursework,
          ),
          filteredManualEntries: HomeManualTimeline.filterManualEntries(
            store.isAuthenticated
                ? store.notebook.entries
                : const <ManualEntry>[],
            query: query,
            deadline: deadline,
            type: type,
            now: now,
          ),
        ),
  );
}

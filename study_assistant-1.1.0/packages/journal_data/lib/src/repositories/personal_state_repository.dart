import 'package:journal_core/journal_core.dart';

import '../storage_exceptions.dart';

/// Account-scoped personal state repository contract covering home filters,
/// pins, coursework local state, course term preferences, study notebook,
/// personal workspace, course notices, course chapters, and acknowledged
/// deadline changes.
///
/// Invariants:
/// 1. Damaged-value protection (master plan #10, R1-A2): corrupted primary
///    values are backed up before fallback and must never be silently
///    overwritten when backup preservation fails or recovery is pending.
/// 2. Authority-before-mirror ordering: [savePinnedAssignments] writes the
///    authoritative v2 pins before the legacy v1 mirror and signals mirror
///    write failure via [LocalPinMirrorWriteException] without losing v2 pins.
/// 3. Cross-domain transaction ownership (13.1 #1): [saveTrackedNotebook]
///    owns the atomic notebook + cloud-sync dirty-tracking transaction when
///    cloud sync is enabled; callers must not split it across repositories.
abstract interface class PersonalStateRepository {
  Future<HomeFilters> loadHomeFilters();

  Future<void> saveHomeFilters(HomeFilters filters, String account);

  Future<PinnedAssignments> loadPinnedAssignments(String account);

  Future<void> savePinnedAssignments(
    PinnedAssignments pins,
    String account, {
    Future<bool> Function()? canCommit,
  });

  Future<Set<String>> loadPinnedIds(String account);

  Future<void> savePinnedIds(Set<String> ids, String account);

  Future<LocalCourseworkState> loadCourseworkState(
    String account, {
    Future<bool> Function()? canCommit,
  });

  Future<void> saveCourseworkState(LocalCourseworkState state, String account);

  Future<LocalCourseworkState> mutateCourseworkState(
    String account, {
    required Future<bool> Function() canCommit,
    required Future<LocalCourseworkState> Function(
      LocalCourseworkState current,
      Object? settingsMetadata,
    )
    transform,
  });

  Future<CourseTermPreferences> loadCourseTermPreferences(String account);

  Future<void> saveCourseTermPreferences(
    CourseTermPreferences value,
    String account, {
    Future<bool> Function()? canCommit,
  });

  Future<StudyNotebook> loadNotebook();

  Future<void> saveNotebook(StudyNotebook value, String account);

  Future<(StudyNotebook, CloudSyncSettings)> saveTrackedNotebook(
    String account,
    StudyNotebook Function(StudyNotebook) update, {
    required DateTime now,
    required Future<bool> Function() canCommit,
  });

  Future<PersonalWorkspace> loadPersonalWorkspace();

  Future<void> savePersonalWorkspace(PersonalWorkspace value, String account);

  Future<({PersonalWorkspace previous, PersonalWorkspace next})>
  updatePersonalWorkspace(
    String account,
    PersonalWorkspace Function(PersonalWorkspace) update, {
    required Future<bool> Function() canCommit,
  });

  Future<CourseNoticeCollection> loadCourseNotices();

  Future<void> saveCourseNotices(CourseNoticeCollection value, String account);

  Future<CourseChapterCatalog> loadCourseChapters();

  Future<void> saveCourseChapters(CourseChapterCatalog value, String account);

  Future<Set<String>> loadAcknowledgedDeadlineChangeIds(String account);
}

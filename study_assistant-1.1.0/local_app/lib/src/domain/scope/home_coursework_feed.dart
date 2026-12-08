import 'package:flutter/foundation.dart';
import 'package:journal_core/journal_core.dart';

/// Immutable snapshot emitted by [HomeCourseworkFeed.listenable] whenever
/// coursework, filter, pin, personal-override, or session-identity state
/// mutates (`C3.5`).
@immutable
class HomeCourseworkSnapshot {
  HomeCourseworkSnapshot({
    this.revision = 0,
    this.accountEpoch = 0,
    this.account,
    this.accountHash,
    this.isAuthenticated = false,
    this.isLoading = false,
    this.homeFilters = const HomeFilters(),
    this.pinnedAssignments = const PinnedAssignments.empty(),
    this.courseworkState = const LocalCourseworkState.empty(),
    this.courseTermPreferences = const CourseTermPreferences.empty(),
    this.allowUrgentDeadlineNightBreakthrough = false,
    this.homeSyncProgress,
    this.pinSaveError,
    this.operationError,
    this.error,
    this.recoveryWarning,
    List<String> serviceWarnings = const <String>[],
    List<String> manualSaveWarnings = const <String>[],
  }) : serviceWarnings = List<String>.unmodifiable(serviceWarnings),
       manualSaveWarnings = List<String>.unmodifiable(manualSaveWarnings);

  const HomeCourseworkSnapshot._()
    : revision = 0,
      accountEpoch = 0,
      account = null,
      accountHash = null,
      isAuthenticated = false,
      isLoading = false,
      homeFilters = const HomeFilters(),
      pinnedAssignments = const PinnedAssignments.empty(),
      courseworkState = const LocalCourseworkState.empty(),
      courseTermPreferences = const CourseTermPreferences.empty(),
      allowUrgentDeadlineNightBreakthrough = false,
      homeSyncProgress = null,
      pinSaveError = null,
      operationError = null,
      error = null,
      recoveryWarning = null,
      serviceWarnings = const <String>[],
      manualSaveWarnings = const <String>[];

  static const HomeCourseworkSnapshot empty = HomeCourseworkSnapshot._();

  final int revision;
  final int accountEpoch;
  final String? account;
  final String? accountHash;
  final bool isAuthenticated;
  final bool isLoading;
  final HomeFilters homeFilters;
  final PinnedAssignments pinnedAssignments;
  final LocalCourseworkState courseworkState;
  final CourseTermPreferences courseTermPreferences;
  final bool allowUrgentDeadlineNightBreakthrough;
  final AssignmentSyncProgress? homeSyncProgress;
  final String? pinSaveError;
  final String? operationError;
  final String? error;
  final String? recoveryWarning;
  final List<String> serviceWarnings;
  final List<String> manualSaveWarnings;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is HomeCourseworkSnapshot &&
          other.revision == revision &&
          other.accountEpoch == accountEpoch &&
          other.account == account &&
          other.accountHash == accountHash &&
          other.isAuthenticated == isAuthenticated &&
          other.isLoading == isLoading &&
          other.homeFilters == homeFilters &&
          other.pinnedAssignments == pinnedAssignments &&
          other.courseworkState == courseworkState &&
          other.courseTermPreferences == courseTermPreferences &&
          other.allowUrgentDeadlineNightBreakthrough ==
              allowUrgentDeadlineNightBreakthrough &&
          identical(other.homeSyncProgress, homeSyncProgress) &&
          other.pinSaveError == pinSaveError &&
          other.operationError == operationError &&
          other.error == error &&
          other.recoveryWarning == recoveryWarning &&
          listEquals(other.serviceWarnings, serviceWarnings) &&
          listEquals(other.manualSaveWarnings, manualSaveWarnings);

  @override
  int get hashCode => Object.hashAll(<Object?>[
    revision,
    accountEpoch,
    account,
    accountHash,
    isAuthenticated,
    isLoading,
    homeFilters,
    pinnedAssignments,
    courseworkState,
    courseTermPreferences,
    allowUrgentDeadlineNightBreakthrough,
    homeSyncProgress,
    pinSaveError,
    operationError,
    error,
    recoveryWarning,
    Object.hashAll(serviceWarnings),
    Object.hashAll(manualSaveWarnings),
  ]);
}

/// Narrow domain feed & action contract consumed by home coursework timeline,
/// assignment details, calendar, stats, local records, daily plan, and personal
/// coursework workspace screens (`C3.5`).
abstract interface class HomeCourseworkFeed
    implements LocalRecordQueryDataSource {
  static String pinKeyOf(Assignment assignment) =>
      AssignmentPersonalStateCoordinator.pinKeyOf(assignment);

  static String manualPinKeyOf(ManualEntry entry) => entry.pinKey;

  ValueListenable<HomeCourseworkSnapshot> get listenable;

  HomeCourseworkSnapshot get snapshot;

  int get accountEpoch;

  String? get account;

  String? get accountHash;

  bool get isAuthenticated;

  bool get isLoading;

  bool get allowUrgentDeadlineNightBreakthrough;

  String? get pinSaveError;

  String? get operationError;

  String? get error;

  String? get recoveryWarning;

  List<String> get serviceWarnings;

  List<String> get manualSaveWarnings;

  @override
  List<Assignment> get assignments;

  List<Assignment> get visibleAssignments;

  List<Assignment> get hiddenAssignments;

  List<Assignment> get courseAssignments;

  List<Assignment> get statsAssignments;

  List<Assignment> get homeDisplayAssignments;

  List<Assignment> get homeCatalogAssignments;

  AssignmentDisplayIndex get homeDisplayIndex;

  AssignmentSyncProgress? get homeSyncProgress;

  @override
  List<CourseworkGroup> get localRecordGroups;

  List<CourseworkGroup> get courseworkGroups;

  @override
  List<CourseworkGroup> get hiddenCourseworkGroups;

  @override
  List<CourseworkGroup> get localCourseTaskGroups;

  List<CourseRef> get courses;

  CourseTermCatalog get termCatalog;

  CourseTermPreferences get courseTermPreferences;

  HomeFilters get homeFilters;

  PinnedAssignments get pinnedAssignments;

  List<String> get pinnedKeys;

  bool get hasManualPinOrder;

  @override
  LocalCourseworkState get courseworkState;

  PersonalWorkspace get personal;

  StudyNotebook get notebook;

  Map<String, Assignment> get dailyPlanAssignmentLookup;

  bool follows(String courseKey);

  bool isCourseActive(String courseKey);

  @override
  List<Assignment> statsAssignmentsForScope(
    CourseTermScope scope, {
    DateTime? now,
  });

  List<Assignment> homeCatalogAssignmentsWithSelectedCourse(
    String? selectedCourseKey,
  );

  CourseworkGroup? courseworkGroupFor(String assignmentId);

  Assignment? findAssignment(String assignmentId);

  Assignment? findAnyAssignment(String assignmentId);

  Assignment? assignmentForDailyPlan(String assignmentId);

  bool isHomeDeadlinePending(String assignmentId);

  bool isHomeAssignmentPreviewOnly(String assignmentId);

  LocalCourseworkEntry? courseworkEntryFor(Assignment assignment);

  CourseworkDeadline? effectiveDeadlineFor(Assignment assignment);

  DateTime? manualDeadlineFor(Assignment assignment);

  bool isLocallyCompleted(Assignment assignment);

  bool isEffectivelyCompleted(Assignment assignment);

  AssignmentChange? latestDeadlineChangeFor(Assignment assignment);

  AssignmentChange? activeDeadlineAlertFor(Assignment assignment);

  bool isPinned(Assignment assignment);

  bool canTogglePin(Assignment assignment);

  bool isManualPinned(ManualEntry entry);

  bool canToggleManualPin(ManualEntry entry);

  Future<bool> saveHomeFilters(HomeFilters next, int expectedEpoch);

  Future<bool> togglePin(Assignment assignment);

  Future<bool> toggleManualPin(ManualEntry entry);

  Future<bool> reorderPinned(List<String> visibleOrderedKeys);

  Future<bool> setManualDeadline(Assignment assignment, DateTime? at);

  Future<bool> setLocallyCompleted(Assignment assignment, bool completed);

  Future<bool> acknowledgeDeadlineAlert(String changeId);

  Future<void> updateCompletion(String assignmentId, bool completed);

  Future<bool> hideAssignment(String assignmentId);

  Future<bool> setAssignmentsHidden(
    Iterable<String> assignmentIds,
    bool hidden,
  );

  Future<bool> setCourseworkGroupHidden(CourseworkGroup group, bool hidden);

  Future<bool> savePersonal(
    PersonalWorkspace Function(PersonalWorkspace) update,
    int expectedEpoch,
  );

  String saveFeedback(
    bool saved, {
    required String successMessage,
    required String failureMessage,
    Iterable<String>? warnings,
  });
}

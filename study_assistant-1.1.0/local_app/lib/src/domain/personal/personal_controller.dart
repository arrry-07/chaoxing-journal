// 个人待办、置顶排序、课程设置与本机课业偏好领域控制器。
//
// 调用方必须遵守的不变量：
// 1. 串行队列与独立筛选队列：涉及待办、置顶、手动截止、课程通知/章节与本机课业状态的写入
//    须走共享 `SerialOperationQueue` 并逐路径校验 `SessionReadPort.isSessionCurrent`；
//    首页筛选持久化保留独立轻量队列，避免阻塞主操作队列。
// 2. 不可变视图投影：页面仅消费 `PersonalStateView` 不可变快照，不得直接持有可变集合引用。
// 3. 密封错误与损坏检查点保护：错误统一归口 `PersonalError`；检查点损坏时保留恢复副本并禁止静默覆盖。

import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:journal_core/journal_core.dart';
import 'package:journal_data/journal_data.dart';

import '../../services/background_reminder_gateway.dart';
import '../../services/manual_attachment_service.dart';
import '../serial_operation_queue.dart';
import '../session/session_context.dart';
import '../session/session_controller.dart' show LoginInterruptedException;
import '../session/session_read_port.dart';
import '../sync/sync_controller.dart' show PreviewAssignmentsMerger;
import 'personal_error.dart';
import 'personal_state_view.dart';

export 'display_preferences_controller.dart';
export 'personal_error.dart';
export 'personal_state_view.dart';

typedef PersonalWarningLogger =
    void Function(
      String tag,
      String code,
      String message,
      StackTrace? stackTrace,
    );

class _PersonalDomainFailure implements Exception {
  const _PersonalDomainFailure(this.error);

  final PersonalError error;
}

List<Assignment> _defaultDailyPlanPreviewMerger(
  List<Assignment> existing,
  List<Assignment> incoming, {
  Set<String> hiddenCompletedIds = const <String>{},
  bool includeCompleted = false,
}) {
  final byId = <String, Assignment>{
    for (final row in existing) row.id: row,
    for (final row in incoming) row.id: row,
  };
  return <Assignment>[
    for (final row in byId.values)
      if (includeCompleted ||
          (!row.isCompleted && !hiddenCompletedIds.contains(row.id)))
        row,
  ];
}

/// Cross-domain collaboration callbacks bridging [PersonalController] with
/// `SessionController`, `SyncController`, `ReminderController`, and
/// `CloudSyncController`.
///
/// Every callback is optional with a safe standalone default so unit tests for
/// [PersonalController] construct only personal-domain dependencies without
/// instantiating `AssignmentStore` or unrelated controllers.
@immutable
class PersonalCollaborationHooks {
  const PersonalCollaborationHooks({
    this.readIsAuthenticated,
    this.readAccount,
    this.readAccountEpoch,
    this.readCourses,
    this.readVisibleRawAssignments,
    this.readHiddenRawAssignments,
    this.readHomePreviewAssignments,
    this.readVisibleAssignments,
    this.readHomeCatalogAssignments,
    this.readChanges,
    this.followsCourse,
    this.isCourseActive,
    this.readTermCatalog,
    this.readLocalRecordGroups,
    this.readCourseworkGroups,
    this.readStatsAssignments,
    this.readHiddenCourseworkGroups,
    this.courseworkEntryFor,
    this.isLocallyCompleted,
    this.isEffectivelyCompleted,
    this.latestDeadlineChangeFor,
    this.canTogglePin,
    this.canToggleManualPin,
    this.findAssignment,
    this.findAnyAssignment,
    this.newManualEntryId,
    this.invokeSaveHomeFilters,
    this.invalidateHomeDisplayIndex,
    this.reloadJournal,
    this.republishCloudStateIfPending,
    this.completePendingPinUnhideIntent,
    this.readCloudSettings,
    this.onTrackedNotebookCloudSettingsUpdated,
    this.scheduleCloudEdit,
    this.syncedCourseworkKeys,
    this.courseworkAliasConflictsForSession,
    this.addRecoveryWarning,
    this.markReminderMutationPending,
    this.afterAssignmentsChanged,
    this.recordManualCancellationOutcomes,
    this.onPersonalErrorUpdated,
    this.onPinSaveErrorUpdated,
    this.onQueuedOperationStart,
    this.onQueuedOperationFinally,
    this.onPublish,
    this.onHomeFiltersPublished,
  });

  final bool Function()? readIsAuthenticated;
  final String? Function()? readAccount;
  final int Function()? readAccountEpoch;
  final List<CourseRef> Function()? readCourses;
  final List<Assignment> Function()? readVisibleRawAssignments;
  final List<Assignment> Function()? readHiddenRawAssignments;
  final List<Assignment> Function()? readHomePreviewAssignments;
  final List<Assignment> Function()? readVisibleAssignments;
  final List<Assignment> Function()? readHomeCatalogAssignments;
  final List<AssignmentChange> Function()? readChanges;

  final bool Function(String key)? followsCourse;
  final bool Function(String key)? isCourseActive;
  final CourseTermCatalog Function()? readTermCatalog;
  final List<CourseworkGroup> Function()? readLocalRecordGroups;
  final List<CourseworkGroup> Function()? readCourseworkGroups;
  final List<Assignment> Function()? readStatsAssignments;
  final List<CourseworkGroup> Function()? readHiddenCourseworkGroups;
  final LocalCourseworkEntry? Function(Assignment assignment)?
  courseworkEntryFor;
  final bool Function(Assignment assignment)? isLocallyCompleted;
  final bool Function(Assignment assignment)? isEffectivelyCompleted;
  final AssignmentChange? Function(Assignment assignment)?
  latestDeadlineChangeFor;
  final bool Function(Assignment assignment)? canTogglePin;
  final bool Function(ManualEntry entry)? canToggleManualPin;
  final Assignment? Function(String assignmentId)? findAssignment;
  final Assignment? Function(String assignmentId)? findAnyAssignment;
  final String Function()? newManualEntryId;
  final Future<bool> Function(HomeFilters next, int expectedEpoch)?
  invokeSaveHomeFilters;

  final VoidCallback? invalidateHomeDisplayIndex;
  final Future<void> Function()? reloadJournal;
  final Future<bool> Function()? republishCloudStateIfPending;
  final Future<void> Function(
    SessionSnapshot session, {
    required Future<bool> Function() canCommit,
    bool refreshDependents,
  })?
  completePendingPinUnhideIntent;
  final CloudSyncSettings Function()? readCloudSettings;
  final void Function(
    CloudSyncSettings next, {
    required CloudSyncMetadata? previousMetadata,
  })?
  onTrackedNotebookCloudSettingsUpdated;
  final void Function({bool settings})? scheduleCloudEdit;
  final Future<Set<String>?> Function(SessionSnapshot session, Object? raw)?
  syncedCourseworkKeys;
  final Set<String> Function()? courseworkAliasConflictsForSession;
  final void Function(String warning)? addRecoveryWarning;
  final Future<void> Function()? markReminderMutationPending;
  final Future<bool> Function({
    bool updateAssignmentReminders,
    bool updateSummary,
    bool updateManual,
    bool updateWidget,
  })?
  afterAssignmentsChanged;
  final Future<void> Function(
    StudyNotebook previous,
    StudyNotebook current, {
    required bool rescheduleSucceeded,
  })?
  recordManualCancellationOutcomes;

  final void Function(PersonalError? error)? onPersonalErrorUpdated;
  final void Function(PersonalPinSaveError? error)? onPinSaveErrorUpdated;
  final VoidCallback? onQueuedOperationStart;
  final VoidCallback? onQueuedOperationFinally;
  final VoidCallback? onPublish;
  final VoidCallback? onHomeFiltersPublished;
}

/// Domain controller owning personal workspace, manual study notebook, home
/// filters (with independent `_filterWrites` queue), optimistic pin queue &
/// isolated `pinSaveError`, course notices & chapter progress, unfollowed
/// courses, local coursework overrides, course term preferences, and the 6
/// derived coursework/term projection caches (`C3.4`).
class PersonalController extends ChangeNotifier {
  PersonalController({
    required SessionReadPort session,
    required this.personalStateRepository,
    required this.personalStateDirectWrites,
    required this.courseworkRepository,
    required this.accountSessionRepository,
    ManualAttachmentService? manualAttachmentService,
    this.backgroundReminderGateway = const BackgroundReminderGateway(),
    this.manageBackgroundSchedule = true,
    DateTime Function()? clock,
    SerialOperationQueue? operationQueue,
    PreviewAssignmentsMerger? mergePreviewAssignments,
    PersonalWarningLogger? warningLogger,
    PersonalCollaborationHooks hooks = const PersonalCollaborationHooks(),
  }) : _session = session,
       manualAttachmentService =
           manualAttachmentService ?? ManualAttachmentService(),
       _clock = clock ?? DateTime.now,
       _operationQueue = operationQueue ?? SerialOperationQueue(),
       _ownsOperationQueue = operationQueue == null,
       _mergePreviewAssignments =
           mergePreviewAssignments ?? _defaultDailyPlanPreviewMerger,
       _warningLogger = warningLogger,
       _hooks = hooks,
       _lastObservedEpoch = session.epoch,
       _lastObservedAccountHash = session.accountHash {
    _session.contextListenable.addListener(_onSessionContextChanged);
    syncNotifiersOnly();
  }

  final SessionReadPort _session;
  final PersonalStateRepository personalStateRepository;
  final PersonalStateDirectWritesRepository personalStateDirectWrites;
  final CourseworkRepository courseworkRepository;
  final AccountSessionRepository accountSessionRepository;
  final ManualAttachmentService manualAttachmentService;
  final BackgroundReminderGateway backgroundReminderGateway;
  final bool manageBackgroundSchedule;
  final DateTime Function() _clock;
  final SerialOperationQueue _operationQueue;
  final bool _ownsOperationQueue;
  final PreviewAssignmentsMerger _mergePreviewAssignments;
  final PersonalWarningLogger? _warningLogger;
  PersonalCollaborationHooks _hooks;

  late final ValueNotifier<PersonalStateView> _stateNotifier =
      ValueNotifier<PersonalStateView>(_buildStateView());

  int _lastObservedEpoch;
  String? _lastObservedAccountHash;

  PersonalWorkspace _personal = PersonalStateView.freezeWorkspace(
    PersonalWorkspace(),
  );
  StudyNotebook _notebook = PersonalStateView.freezeNotebook(StudyNotebook());
  HomeFilters _homeFilters = const HomeFilters();
  CourseNoticeCollection _courseNotices = CourseNoticeCollection();
  CourseChapterCatalog _courseChapters = CourseChapterCatalog();
  Set<String> _acknowledgedDeadlineChangeIds = <String>{};
  final Set<String> _unfollowed = <String>{};
  PinnedAssignments _pinned = const PinnedAssignments.empty();
  bool _pinsNeedSave = false;
  final List<
    ({int epoch, PinnedAssignments? Function(PinnedAssignments) apply})
  >
  _pendingPinChanges =
      <({int epoch, PinnedAssignments? Function(PinnedAssignments) apply})>[];
  LocalCourseworkState _courseworkState = const LocalCourseworkState.empty();
  CourseTermPreferences _courseTermPreferences =
      const CourseTermPreferences.empty();

  // 6 derived projection caches:
  CourseTermCatalog? _termCatalogCache;
  List<CourseworkGroup>? _courseworkGroupsCache;
  List<CourseworkGroup>? _localRecordGroupsCache;
  List<Assignment>? _courseworkSourcesCache;
  List<Assignment>? _statsAssignmentsCache;
  Set<String>? _pinnableKeysCache;
  int? _pinnableKeysCacheMinute;

  // Independent lightweight home-filter write queue (ruling P3-1):
  Future<void>? _filterWrites;

  final Set<String> _fallbackAliasConflicts = <String>{};
  PersonalError? _error;
  PersonalPinSaveError? _pinSaveError;
  bool _disposed = false;

  static String pinKeyOf(Assignment assignment) =>
      AssignmentPersonalStateCoordinator.pinKeyOf(assignment);

  static String manualPinKeyOf(ManualEntry entry) => entry.pinKey;

  void bindHooks(PersonalCollaborationHooks hooks) {
    _hooks = hooks;
    syncNotifiersOnly();
  }

  ValueListenable<PersonalStateView> get stateListenable => _stateNotifier;

  PersonalStateView get state => _stateNotifier.value;

  bool get isDisposed => _disposed || _session.isDisposed;

  PersonalWorkspace get personal => _personal;
  set personal(PersonalWorkspace next) {
    _personal = PersonalStateView.freezeWorkspace(next);
    syncNotifiersOnly();
  }

  StudyNotebook get notebook => _notebook;
  set notebook(StudyNotebook next) {
    _notebook = PersonalStateView.freezeNotebook(next);
    invalidatePinnableKeys();
    syncNotifiersOnly();
  }

  HomeFilters get homeFilters => _homeFilters;
  set homeFilters(HomeFilters next) {
    _homeFilters = next;
    syncNotifiersOnly();
  }

  CourseNoticeCollection get courseNotices => _courseNotices;
  void setCourseNoticesFromSync(CourseNoticeCollection next) {
    _courseNotices = PersonalStateView.freezeCourseNotices(next);
    clearDerivedCaches();
    syncNotifiersOnly();
  }

  int get unreadCourseNoticeCount => _courseNotices.primaryUnreadCount;

  CourseChapterCatalog get courseChapters => _courseChapters;
  void setCourseChaptersFromSync(CourseChapterCatalog next) {
    _courseChapters = PersonalStateView.freezeCourseChapters(next);
    syncNotifiersOnly();
  }

  int get pendingChapterSectionCount => _courseChapters.totalPendingSections;

  Set<String> get acknowledgedDeadlineChangeIds =>
      Set<String>.unmodifiable(_acknowledgedDeadlineChangeIds);

  Set<String> get unfollowedCourseKeys => Set<String>.unmodifiable(_unfollowed);

  PinnedAssignments get committedPins => _pinned;

  bool get pinsNeedSave => _pinsNeedSave;

  PinnedAssignments get pinnedAssignments {
    var pins = _pinned;
    final currentEpoch = _resolveAccountEpoch();
    for (final change in _pendingPinChanges) {
      if (change.epoch == currentEpoch) pins = change.apply(pins) ?? pins;
    }
    return pins;
  }

  List<String> get pinnedKeys => pinnedAssignments.keys;

  bool get hasManualPinOrder => pinnedAssignments.manuallyOrdered;

  LocalCourseworkState get courseworkState => _courseworkState;
  void setCourseworkStateFromSync(LocalCourseworkState next) {
    _courseworkState = next;
    clearDerivedCaches();
    syncNotifiersOnly();
  }

  CourseTermPreferences get courseTermPreferences => _courseTermPreferences;

  void replaceCourseTermPreferencesForTest(CourseTermPreferences next) {
    _courseTermPreferences = next;
    clearDerivedCaches();
    syncNotifiersOnly();
  }

  void replacePinnedAssignmentsForTest(PinnedAssignments next) {
    _pinned = next;
    clearDerivedCaches();
    syncNotifiersOnly();
  }

  void replaceUnfollowedCoursesForTest(Set<String> next) {
    _unfollowed
      ..clear()
      ..addAll(next);
    clearDerivedCaches();
    syncNotifiersOnly();
  }

  PersonalError? get error => _error;

  String? get errorMessage =>
      _error == null ? null : DomainErrorMessages.describe(_error!);

  PersonalPinSaveError? get pinSaveError => _pinSaveError;

  String? get pinSaveErrorMessage => _pinSaveError == null
      ? null
      : DomainErrorMessages.describe(_pinSaveError!);

  void setError(PersonalError? next) {
    _error = next;
    syncNotifiersOnly();
    _hooks.onPersonalErrorUpdated?.call(next);
  }

  void clearError() {
    _error = null;
    syncNotifiersOnly();
    _hooks.onPersonalErrorUpdated?.call(null);
  }

  void setPinSaveError(PersonalPinSaveError? next) {
    _pinSaveError = next;
    syncNotifiersOnly();
    _hooks.onPinSaveErrorUpdated?.call(next);
  }

  void clearPinSaveError() => setPinSaveError(null);

  bool isPreScopedCourseAssignments(List<Assignment> sources) =>
      identical(sources, _courseworkSourcesCache);

  void clearDerivedCaches() {
    _termCatalogCache = null;
    _courseworkGroupsCache = null;
    _localRecordGroupsCache = null;
    _courseworkSourcesCache = null;
    _statsAssignmentsCache = null;
    _pinnableKeysCache = null;
    _pinnableKeysCacheMinute = null;
  }

  void invalidatePinnableKeys() {
    _pinnableKeysCache = null;
    _pinnableKeysCacheMinute = null;
  }

  void _invalidateHomeAndDerived() {
    clearDerivedCaches();
    _hooks.invalidateHomeDisplayIndex?.call();
  }

  // --- Virtual-dispatch-safe resolvers ---
  bool _resolveIsAuthenticated() =>
      _hooks.readIsAuthenticated?.call() ?? _session.isAuthenticated;

  String? _resolveAccount() => _hooks.readAccount?.call() ?? _session.account;

  int _resolveAccountEpoch() =>
      _hooks.readAccountEpoch?.call() ?? _session.epoch;

  List<CourseRef> _resolveCourses() =>
      _hooks.readCourses?.call() ?? const <CourseRef>[];

  List<Assignment> _resolveVisibleRawAssignments() =>
      _hooks.readVisibleRawAssignments?.call() ?? const <Assignment>[];

  List<Assignment> _resolveHiddenRawAssignments() =>
      _hooks.readHiddenRawAssignments?.call() ?? const <Assignment>[];

  List<Assignment> _resolveHomePreviewAssignments() =>
      _hooks.readHomePreviewAssignments?.call() ?? const <Assignment>[];

  List<AssignmentChange> _resolveChanges() =>
      _hooks.readChanges?.call() ?? const <AssignmentChange>[];

  bool _resolveFollows(String key) =>
      _hooks.followsCourse?.call(key) ?? follows(key);

  CourseTermCatalog _resolveTermCatalog() =>
      _hooks.readTermCatalog?.call() ?? termCatalog;

  bool _resolveIsCourseActive(String key) =>
      _hooks.isCourseActive?.call(key) ?? isCourseActive(key);

  List<CourseworkGroup> _resolveLocalRecordGroups() =>
      _hooks.readLocalRecordGroups?.call() ?? localRecordGroups;

  List<CourseworkGroup> _resolveCourseworkGroups() =>
      _hooks.readCourseworkGroups?.call() ?? courseworkGroups;

  List<Assignment> _resolveStatsAssignments() =>
      _hooks.readStatsAssignments?.call() ?? statsAssignments;

  List<CourseworkGroup> _resolveHiddenCourseworkGroups() =>
      _hooks.readHiddenCourseworkGroups?.call() ?? hiddenCourseworkGroups;

  LocalCourseworkEntry? _resolveCourseworkEntryFor(Assignment assignment) =>
      _hooks.courseworkEntryFor?.call(assignment) ??
      courseworkEntryFor(assignment);

  bool _resolveIsLocallyCompleted(Assignment assignment) =>
      _hooks.isLocallyCompleted?.call(assignment) ??
      isLocallyCompleted(assignment);

  bool _resolveIsEffectivelyCompleted(Assignment assignment) =>
      _hooks.isEffectivelyCompleted?.call(assignment) ??
      isEffectivelyCompleted(assignment);

  AssignmentChange? _resolveLatestDeadlineChangeFor(Assignment assignment) =>
      _hooks.latestDeadlineChangeFor?.call(assignment) ??
      latestDeadlineChangeFor(assignment);

  bool _resolveCanTogglePin(Assignment assignment) =>
      _hooks.canTogglePin?.call(assignment) ?? canTogglePin(assignment);

  bool _resolveCanToggleManualPin(ManualEntry entry) =>
      _hooks.canToggleManualPin?.call(entry) ?? canToggleManualPin(entry);

  Assignment? _resolveFindAssignment(String assignmentId) =>
      _hooks.findAssignment?.call(assignmentId) ?? findAssignment(assignmentId);

  Assignment? _resolveFindAnyAssignment(String assignmentId) =>
      _hooks.findAnyAssignment?.call(assignmentId) ??
      findAnyAssignment(assignmentId);

  String _resolveNewManualEntryId() =>
      _hooks.newManualEntryId?.call() ?? newManualEntryId();

  Future<bool> _resolveSaveHomeFilters(HomeFilters next, int expectedEpoch) =>
      _hooks.invokeSaveHomeFilters?.call(next, expectedEpoch) ??
      saveHomeFilters(next, expectedEpoch);

  Future<bool> _republishCloudIfPending() =>
      _hooks.republishCloudStateIfPending?.call() ?? Future<bool>.value(true);

  void _addRecoveryWarningOnce(String warning) {
    if (!_session.recoveryWarnings.contains(warning)) {
      _hooks.addRecoveryWarning?.call(warning);
    }
  }

  /// Generates a device-independent ID. Existing entry IDs stay valid.
  String newManualEntryId() {
    final random = Random.secure();
    final suffix = List<String>.generate(
      16,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    return 'm-${_clock().millisecondsSinceEpoch}-$suffix';
  }

  // --- Read-only projections & helpers ---
  bool follows(String key) => !_unfollowed.contains(key);

  LocalCourseworkEntry? courseworkEntryFor(Assignment assignment) =>
      CourseworkDeadline.entryFor(assignment, _courseworkState);

  CourseworkDeadline? effectiveDeadlineFor(Assignment assignment) =>
      CourseworkDeadline.resolveEntry(
        assignment,
        _resolveCourseworkEntryFor(assignment),
      );

  DateTime? manualDeadlineFor(Assignment assignment) =>
      _resolveCourseworkEntryFor(assignment)?.manualDeadlineAt;

  bool isLocallyCompleted(Assignment assignment) =>
      _resolveIsAuthenticated() &&
      CourseworkDeadline.isLocallyCompleted(assignment, _courseworkState);

  bool isEffectivelyCompleted(Assignment assignment) =>
      assignment.isCompleted || _resolveIsLocallyCompleted(assignment);

  AssignmentChange? latestDeadlineChangeFor(Assignment assignment) {
    for (final event in _resolveChanges()) {
      if (event.assignmentId == assignment.id &&
          event.kind == AssignmentChangeKind.deadline) {
        return event;
      }
    }
    return null;
  }

  AssignmentChange? activeDeadlineAlertFor(Assignment assignment) {
    final changes = _resolveChanges();
    if (_session.journalRestoreFailed ||
        changes.isEmpty ||
        _resolveIsEffectivelyCompleted(assignment)) {
      return null;
    }
    final latest = _resolveLatestDeadlineChangeFor(assignment);
    if (latest == null || !latest.isAdvanceDeadlineAlert) return null;
    if (_acknowledgedDeadlineChangeIds.contains(latest.effectiveChangeId)) {
      return null;
    }
    return latest;
  }

  bool isPinned(Assignment assignment) =>
      _resolveIsAuthenticated() &&
      pinnedAssignments.containsAny(_pinAliases(assignment));

  bool isManualPinned(ManualEntry entry) =>
      _resolveIsAuthenticated() &&
      pinnedAssignments.containsAny(<String>[manualPinKeyOf(entry)]);

  CourseTermCatalog get termCatalog {
    final currentNow = _clock();
    final currentTerm = AcademicTerm.fromInstant(currentNow);
    final cached = _termCatalogCache;
    if (cached != null && cached.currentTerm == currentTerm) {
      return cached;
    }
    final visible = _resolveVisibleRawAssignments();
    final hidden = _resolveHiddenRawAssignments();
    return _termCatalogCache = CourseTermCatalog.build(
      courses: _resolveCourses(),
      assignments: <Assignment>[...visible, ...hidden],
      notices: _courseNotices.items,
      preferences: _courseTermPreferences,
      now: currentNow,
      coursework: _courseworkState,
      unfollowedCourseKeys: _unfollowed,
      hiddenAssignmentIds: <String>{for (final a in hidden) a.id},
      changes: _resolveChanges(),
    );
  }

  bool isCourseActive(String key) =>
      _resolveFollows(key) && _resolveTermCatalog().isActiveOrRecalled(key);

  List<CourseworkGroup> get localRecordGroups {
    final cached = _localRecordGroupsCache;
    if (cached != null) return cached;
    final visible = _resolveVisibleRawAssignments();
    final hidden = _resolveHiddenRawAssignments();
    return _localRecordGroupsCache = List<CourseworkGroup>.unmodifiable(
      AssignmentGrouping.group(<Assignment>[
        ...visible,
        ...hidden,
      ], hiddenIds: hidden.map((assignment) => assignment.id).toSet()),
    );
  }

  List<CourseworkGroup> get courseworkGroups {
    final cached = _courseworkGroupsCache;
    if (cached != null) return cached;
    final visible = _resolveVisibleRawAssignments();
    final hidden = _resolveHiddenRawAssignments();
    return _courseworkGroupsCache = List<CourseworkGroup>.unmodifiable(
      AssignmentGrouping.group(
        AssignmentQuery.scope(<Assignment>[
              ...visible,
              ...hidden,
            ], const <String>{})
            .where(
              (assignment) =>
                  assignment.courseKey == null ||
                  _resolveIsCourseActive(assignment.courseKey!),
            )
            .toList(),
        hiddenIds: hidden.map((assignment) => assignment.id).toSet(),
      ),
    );
  }

  List<Assignment> get courseAssignments =>
      _courseworkSourcesCache ??= List<Assignment>.unmodifiable(<Assignment>[
        for (final group in _resolveCourseworkGroups())
          if (!group.hidden) ...group.sources,
      ]);

  List<Assignment> get statsAssignments =>
      _statsAssignmentsCache ??= List<Assignment>.unmodifiable(<Assignment>[
        for (final group in _resolveLocalRecordGroups())
          if (!group.hidden &&
              group.primary.isInAssignmentScope &&
              (group.primary.courseKey == null ||
                  (_resolveFollows(group.primary.courseKey!) &&
                      !_resolveTermCatalog().isBlocked(
                        group.primary.courseKey!,
                      ))))
            group.primary,
      ]);

  List<Assignment> statsAssignmentsForScope(
    CourseTermScope scope, {
    DateTime? now,
  }) {
    final visible = _resolveVisibleRawAssignments();
    final hidden = _resolveHiddenRawAssignments();
    final catalog = now == null
        ? _resolveTermCatalog()
        : CourseTermCatalog.build(
            courses: _resolveCourses(),
            assignments: <Assignment>[...visible, ...hidden],
            notices: _courseNotices.items,
            preferences: _courseTermPreferences,
            now: now,
            coursework: _courseworkState,
            unfollowedCourseKeys: _unfollowed,
            hiddenAssignmentIds: <String>{for (final a in hidden) a.id},
            changes: _resolveChanges(),
          );
    return List<Assignment>.unmodifiable(<Assignment>[
      for (final a in _resolveStatsAssignments())
        if (catalog.matchesAssignmentInStatsScope(a, scope)) a,
    ]);
  }

  List<Assignment> homeCatalogAssignmentsWithSelectedCourse(
    String? selectedCourseKey,
  ) {
    final activeCatalog =
        _hooks.readHomeCatalogAssignments?.call() ?? courseAssignments;
    final catalog = _resolveTermCatalog();
    if (selectedCourseKey == null ||
        !_resolveFollows(selectedCourseKey) ||
        catalog.isBlocked(selectedCourseKey) ||
        catalog.isActiveOrRecalled(selectedCourseKey)) {
      return activeCatalog;
    }
    final activeIds = <String>{for (final a in activeCatalog) a.id};
    final extra = <Assignment>[];
    for (final group in _resolveLocalRecordGroups()) {
      if (group.hidden) continue;
      if (group.primary.courseKey != selectedCourseKey) continue;
      for (final source in group.sources) {
        if (!activeIds.contains(source.id)) {
          extra.add(source);
        }
      }
    }
    if (extra.isEmpty) return activeCatalog;
    return List<Assignment>.unmodifiable(<Assignment>[
      ...activeCatalog,
      ...extra,
    ]);
  }

  List<CourseworkGroup> get hiddenCourseworkGroups =>
      List<CourseworkGroup>.unmodifiable(
        _resolveLocalRecordGroups().where((group) => group.hidden),
      );

  Set<String> effectiveHiddenAssignmentIds() => <String>{
    for (final item in _resolveHiddenRawAssignments()) item.id,
    for (final group in _resolveHiddenCourseworkGroups())
      for (final source in group.sources) source.id,
  };

  List<CourseworkGroup> get localCourseTaskGroups =>
      List<CourseworkGroup>.unmodifiable(
        _resolveLocalRecordGroups().where(
          (group) => !group.hidden && group.primary.hasCourseTaskIdentity,
        ),
      );

  CourseworkGroup? courseworkGroupFor(String assignmentId) =>
      _resolveLocalRecordGroups()
          .where(
            (group) => group.sources.any(
              (assignment) => assignment.id == assignmentId,
            ),
          )
          .firstOrNull;

  Assignment? findAssignment(String assignmentId) {
    for (final assignment in _resolveVisibleRawAssignments()) {
      if (assignment.id == assignmentId) {
        return assignment;
      }
    }
    return null;
  }

  Assignment? findAnyAssignment(String assignmentId) {
    final visible = _resolveFindAssignment(assignmentId);
    if (visible != null) return visible;
    for (final assignment in _resolveHiddenRawAssignments()) {
      if (assignment.id == assignmentId) {
        return assignment;
      }
    }
    return null;
  }

  Map<String, Assignment> get dailyPlanAssignmentLookup {
    final visible = _resolveVisibleRawAssignments();
    final hidden = _resolveHiddenRawAssignments();
    final preview = _resolveHomePreviewAssignments();
    if (preview.isEmpty) {
      if (visible.isEmpty && hidden.isEmpty) {
        return const <String, Assignment>{};
      }
      return Map<String, Assignment>.unmodifiable(<String, Assignment>{
        for (final assignment in hidden) assignment.id: assignment,
        for (final assignment in visible) assignment.id: assignment,
      });
    }
    final merged = _mergePreviewAssignments(
      <Assignment>[...visible, ...hidden],
      preview,
      hiddenCompletedIds: const <String>{},
      includeCompleted: true,
    );
    return Map<String, Assignment>.unmodifiable(<String, Assignment>{
      for (final assignment in merged) assignment.id: assignment,
    });
  }

  Assignment? assignmentForDailyPlan(String assignmentId) =>
      dailyPlanAssignmentLookup[assignmentId];

  // --- Session lifecycle & restore stages ---
  void resetAccountMemoryState({bool preserveQueuedPins = false}) {
    _homeFilters = const HomeFilters();
    _notebook = PersonalStateView.freezeNotebook(StudyNotebook());
    _personal = PersonalStateView.freezeWorkspace(PersonalWorkspace());
    _courseNotices = CourseNoticeCollection();
    _courseChapters = CourseChapterCatalog();
    _acknowledgedDeadlineChangeIds = <String>{};
    _unfollowed.clear();
    if (!preserveQueuedPins) _pendingPinChanges.clear();
    _pinned = const PinnedAssignments.empty();
    _courseworkState = const LocalCourseworkState.empty();
    _courseTermPreferences = const CourseTermPreferences.empty();
    _pinsNeedSave = false;
    clearDerivedCaches();
    if (_pinSaveError != null) {
      _pinSaveError = null;
      _hooks.onPinSaveErrorUpdated?.call(null);
    }
    if (_error != null) {
      _error = null;
      _hooks.onPersonalErrorUpdated?.call(null);
    }
    syncNotifiersOnly();
  }

  void handleLoginStarting() {
    if (_error != null) {
      _error = null;
      _hooks.onPersonalErrorUpdated?.call(null);
    }
    if (_pinSaveError != null) {
      _pinSaveError = null;
      _hooks.onPinSaveErrorUpdated?.call(null);
    }
    syncNotifiersOnly();
  }

  void handleLogoutImmediateReset() {
    _acknowledgedDeadlineChangeIds = <String>{};
    if (_pinSaveError != null) {
      _pinSaveError = null;
      _hooks.onPinSaveErrorUpdated?.call(null);
    }
    if (_error != null) {
      _error = null;
      _hooks.onPersonalErrorUpdated?.call(null);
    }
    syncNotifiersOnly();
  }

  Future<void> restoreHomeFiltersStage() async {
    if (_session.isAuthenticated) {
      _homeFilters = await personalStateRepository.loadHomeFilters();
      syncNotifiersOnly();
    }
  }

  Future<void> restorePinnedAssignmentsStage() async {
    final account = _session.account;
    if (manageBackgroundSchedule &&
        _session.isAuthenticated &&
        account != null) {
      _pinned = await personalStateRepository.loadPinnedAssignments(account);
      syncNotifiersOnly();
    }
  }

  Future<void> restoreCourseworkStateStage() async {
    final account = _session.account;
    if (_session.isAuthenticated && account != null) {
      _courseworkState = await personalStateRepository.loadCourseworkState(
        account,
      );
      syncNotifiersOnly();
    }
  }

  Future<void> restoreCourseTermPreferencesStage() async {
    final account = _session.account;
    if (_session.isAuthenticated && account != null) {
      _courseTermPreferences = await personalStateRepository
          .loadCourseTermPreferences(account);
      syncNotifiersOnly();
    }
  }

  Future<void> restoreUnfollowedCoursesStage() async {
    _unfollowed.addAll(
      await personalStateDirectWrites.loadUnfollowedCourses(_session.account),
    );
    syncNotifiersOnly();
  }

  Future<void> restorePersonalWorkspaceStage() async {
    _personal = PersonalStateView.freezeWorkspace(
      await personalStateRepository.loadPersonalWorkspace(),
    );
    syncNotifiersOnly();
  }

  Future<void> restoreNotebookStage() async {
    _notebook = PersonalStateView.freezeNotebook(
      await personalStateRepository.loadNotebook(),
    );
    invalidatePinnableKeys();
    syncNotifiersOnly();
  }

  Future<void> restoreCourseNoticesStage() async {
    _courseNotices = PersonalStateView.freezeCourseNotices(
      await personalStateRepository.loadCourseNotices(),
    );
    syncNotifiersOnly();
  }

  Future<void> restoreCourseChaptersStage() async {
    _courseChapters = PersonalStateView.freezeCourseChapters(
      await personalStateRepository.loadCourseChapters(),
    );
    syncNotifiersOnly();
  }

  Future<void> restoreAcknowledgedDeadlineChangesStage() async {
    final account = _session.account;
    if (_session.isAuthenticated && account != null) {
      _acknowledgedDeadlineChangeIds = Set<String>.of(
        await personalStateRepository.loadAcknowledgedDeadlineChangeIds(
          account,
        ),
      );
      syncNotifiersOnly();
    }
  }

  // --- Cloud sync publication callbacks ---
  void applyCommittedCloudNotebook(StudyNotebook next) {
    _notebook = PersonalStateView.freezeNotebook(next);
    invalidatePinnableKeys();
    syncNotifiersOnly();
  }

  void applyCommittedCloudSettings({
    required PinnedAssignments pins,
    required LocalCourseworkState coursework,
    CourseTermPreferences? courses,
  }) {
    final courseworkChanged = coursework != _courseworkState;
    final coursesChanged = courses != null && courses != _courseTermPreferences;
    _pinned = pins;
    _pinsNeedSave = false;
    _courseworkState = coursework;
    if (courses != null) {
      _courseTermPreferences = courses;
    }
    if (coursesChanged || courseworkChanged) {
      _invalidateHomeAndDerived();
    }
    syncNotifiersOnly();
  }

  void applyPublishedCloudState({
    required PinnedAssignments pins,
    required CourseTermPreferences courses,
    required LocalCourseworkState coursework,
    required StudyNotebook notebook,
  }) {
    _pinned = pins;
    _pinsNeedSave = false;
    _courseTermPreferences = courses;
    _courseworkState = coursework;
    _notebook = PersonalStateView.freezeNotebook(notebook);
    _invalidateHomeAndDerived();
    invalidatePinnableKeys();
    syncNotifiersOnly();
  }

  Future<bool> savePendingPinsForCloudSettings(
    String account,
    int generation, {
    required Future<bool> Function() canCommit,
  }) async {
    if (!_pinsNeedSave) return true;
    final persisted = await _savePins(
      _pinned,
      account,
      generation,
      canCommit: () async =>
          await canCommit() &&
          !accountSessionRepository.syncCheckpointNeedsRecovery,
      requireMirror: true,
    );
    if (!await canCommit()) return false;
    if (!persisted) return false;
    _pinsNeedSave = false;
    syncNotifiersOnly();
    return true;
  }

  // --- Domain write paths & mandatory write guards (exec_P3_P5 §2.2 #4-#6) ---
  Future<bool> saveHomeFilters(HomeFilters next, int expectedEpoch) {
    final account = _resolveAccount();
    if (account == null ||
        !_session.isSessionStateCurrent(epoch: expectedEpoch)) {
      return Future<bool>.value(false);
    }
    final encoded = next.encode();
    final write = (_filterWrites ?? Future<void>.value()).then((_) async {
      if (!_session.isSessionStateCurrent(
        epoch: expectedEpoch,
        account: account,
        checkAccount: true,
      )) {
        return false;
      }
      try {
        await personalStateRepository.saveHomeFilters(next, account);
      } on StaleSessionWriteException {
        return false;
      } on Object catch (error) {
        if (_session.isSessionStateCurrent(
          epoch: expectedEpoch,
          account: account,
          checkAccount: true,
        )) {
          setError(PersonalError.fromException(error));
          _publish();
        }
        return false;
      }
      if (!_session.isSessionStateCurrent(
        epoch: expectedEpoch,
        account: account,
        checkAccount: true,
      )) {
        return false;
      }
      final hadError = error != null;
      clearError();
      _homeFilters = HomeFilters.decode(encoded);
      if (!hadError && _hooks.onHomeFiltersPublished != null) {
        _publishHomeFiltersOnly();
      } else {
        _publish();
      }
      return true;
    });
    _filterWrites = write.then<void>((_) {}, onError: (Object _) {});
    return write;
  }

  Future<bool> saveNotebook(
    StudyNotebook Function(StudyNotebook) update,
    int expectedEpoch,
  ) async {
    final account = _resolveAccount();
    var saved = false;
    await _runPersonalOperation(_session.captureSnapshot(), () async {
      if (account == null ||
          !_session.isSessionStateCurrent(
            epoch: expectedEpoch,
            account: account,
            checkAccount: true,
            requireNotDisposed: false,
          )) {
        return;
      }
      final session = _session.captureSnapshot();
      if (!await _republishCloudIfPending() ||
          !_session.isSessionCurrent(session)) {
        return;
      }
      final next = await _saveLocalNotebook(session, update);
      if (!_session.isSessionStateCurrent(
        epoch: expectedEpoch,
        requireNotDisposed: false,
      )) {
        return;
      }
      final previous = _notebook;
      _notebook = PersonalStateView.freezeNotebook(next);
      invalidatePinnableKeys();
      saved = true;
      await afterManualNotebookSaved(previous, session);
    });
    return saved;
  }

  Future<StudyNotebook> _saveLocalNotebook(
    SessionSnapshot session,
    StudyNotebook Function(StudyNotebook) update,
  ) async {
    final account = session.account!;
    final previous = _hooks.readCloudSettings?.call().metadata;
    final (next, settings) = await personalStateRepository.saveTrackedNotebook(
      account,
      (current) => PersonalStateView.freezeNotebook(update(current)),
      now: _clock(),
      canCommit: _session.scopedWriteGateFor(session),
    );
    if (_session.isSessionCurrent(session)) {
      _hooks.onTrackedNotebookCloudSettingsUpdated?.call(
        settings,
        previousMetadata: previous,
      );
    }
    return next;
  }

  Future<void> afterManualNotebookSaved(
    StudyNotebook previous,
    SessionSnapshot session, {
    bool refreshAll = false,
  }) async {
    if (!_session.isSessionCurrent(session)) return;
    await _cleanupRemovedManualAttachments(previous, _notebook);
    if (!_session.isSessionCurrent(session)) return;
    if (!refreshAll &&
        (_pinsNeedSave || _pinned.keys.any(ManualEntry.isManualKey))) {
      final remaining = <String>{
        for (final entry in _notebook.entries) entry.id,
      };
      await prunePins(
        knownRemovedManual: <String>{
          for (final entry in previous.entries)
            if (!remaining.contains(entry.id)) entry.id,
        },
      );
    }
    if (!_session.isSessionCurrent(session)) return;
    final manualSucceeded =
        await (_hooks.afterAssignmentsChanged?.call(
              updateAssignmentReminders: refreshAll,
              updateSummary: refreshAll,
              updateManual: true,
              updateWidget: refreshAll,
            ) ??
            Future<bool>.value(true));
    if (!_session.isSessionCurrent(session)) return;
    await _hooks.recordManualCancellationOutcomes?.call(
      previous,
      _notebook,
      rescheduleSucceeded: manualSucceeded,
    );
  }

  Future<bool> savePersonal(
    PersonalWorkspace Function(PersonalWorkspace) update,
    int expectedEpoch,
  ) async {
    final account = _resolveAccount();
    var saved = false;
    await _runPersonalOperation(_session.captureSnapshot(), () async {
      if (account == null ||
          !_session.isSessionStateCurrent(
            epoch: expectedEpoch,
            account: account,
            checkAccount: true,
            requireNotDisposed: false,
          )) {
        return;
      }
      final session = _session.captureSnapshot();
      if (!await _republishCloudIfPending() ||
          !_session.isSessionCurrent(session)) {
        return;
      }
      final (:previous, :next) = await personalStateRepository
          .updatePersonalWorkspace(
            account,
            (current) => PersonalStateView.freezeWorkspace(update(current)),
            canCommit: _session.scopedWriteGateFor(session),
          );
      if (!_session.isSessionStateCurrent(
        epoch: expectedEpoch,
        requireNotDisposed: false,
      )) {
        return;
      }
      _personal = PersonalStateView.freezeWorkspace(next);
      saved = true;
      final summarySettingsChanged =
          previous.summaryEnabled != _personal.summaryEnabled ||
          previous.summaryHour != _personal.summaryHour ||
          previous.summaryMinute != _personal.summaryMinute;
      final plansChanged = AssignmentPersonalStateCoordinator.dailyPlansChanged(
        previous.plans,
        _personal.plans,
      );
      final needSummary =
          summarySettingsChanged ||
          ((previous.summaryEnabled || _personal.summaryEnabled) &&
              plansChanged);
      if (needSummary) {
        await _hooks.afterAssignmentsChanged?.call(
          updateAssignmentReminders: false,
          updateSummary: true,
          updateManual: false,
          updateWidget: false,
        );
      }
    });
    return saved;
  }

  Future<bool> markNoticeLocalRead(
    String noticeId, {
    bool read = true,
    int expectedEpoch = -1,
  }) async {
    final currentEpoch = _resolveAccountEpoch();
    final epoch = expectedEpoch >= 0 ? expectedEpoch : currentEpoch;
    if (expectedEpoch >= 0 && expectedEpoch != currentEpoch) return false;
    final account = _resolveAccount();
    var saved = false;
    await _runPersonalOperation(_session.captureSnapshot(), () async {
      if (account == null ||
          !_session.isSessionStateCurrent(
            epoch: epoch,
            account: account,
            checkAccount: true,
          )) {
        return;
      }
      final next = _courseNotices.markLocalRead(noticeId, read: read);
      await personalStateRepository.saveCourseNotices(next, account);
      if (!_session.isSessionStateCurrent(
        epoch: epoch,
        account: account,
        checkAccount: true,
      )) {
        return;
      }
      _courseNotices = next;
      clearDerivedCaches();
      saved = true;
    });
    return saved;
  }

  Future<bool> markAllNoticesLocalRead({Iterable<String>? noticeIds}) async {
    final capturedIds = noticeIds?.toSet();
    final account = _resolveAccount();
    final epoch = _resolveAccountEpoch();
    var saved = false;
    await _runPersonalOperation(_session.captureSnapshot(), () async {
      if (account == null ||
          !_session.isSessionStateCurrent(
            epoch: epoch,
            account: account,
            checkAccount: true,
            requireNotDisposed: false,
          )) {
        return;
      }
      final next = _courseNotices.markAllLocalRead(noticeIds: capturedIds);
      await personalStateRepository.saveCourseNotices(next, account);
      if (!_session.isSessionStateCurrent(
        epoch: epoch,
        account: account,
        checkAccount: true,
        requireNotDisposed: false,
      )) {
        return;
      }
      _courseNotices = next;
      clearDerivedCaches();
      saved = true;
    });
    return saved;
  }

  Future<ManualEntry?> createReminderFromNotice(
    CourseNotice notice, {
    required DateTime remindAt,
    int expectedEpoch = -1,
  }) async {
    final currentEpoch = _resolveAccountEpoch();
    final epoch = expectedEpoch >= 0 ? expectedEpoch : currentEpoch;
    if (expectedEpoch >= 0 && expectedEpoch != currentEpoch) return null;
    final account = _resolveAccount();
    ManualEntry? created;
    await _runPersonalOperation(_session.captureSnapshot(), () async {
      if (account == null ||
          !_session.isSessionStateCurrent(
            epoch: epoch,
            account: account,
            checkAccount: true,
          )) {
        return;
      }
      final session = _session.captureSnapshot();
      if (!await _republishCloudIfPending() ||
          !_session.isSessionCurrent(session)) {
        return;
      }
      final currentNotice = _courseNotices.items
          .where((item) => item.id == notice.id)
          .firstOrNull;
      final linkedId =
          currentNotice?.linkedManualEntryId ?? notice.linkedManualEntryId;
      final existing = _notebook.entries
          .where((e) => e.id == linkedId)
          .firstOrNull;
      if (existing != null) {
        created = existing;
        return;
      }
      if (_notebook.entries.length >= 500) {
        throw const _PersonalDomainFailure(
          PersonalManualEntryLimitReachedError(),
        );
      }
      final rawTitle = '[课程通知] ${notice.title}';
      final entryTitle = rawTitle.length > 200
          ? rawTitle.substring(0, 200)
          : rawTitle;
      final entryCourse = notice.courseName == '通知中心' ? '' : notice.courseName;
      final entryNote = notice.summary.length > 500
          ? notice.summary.substring(0, 500)
          : notice.summary;
      final entry = ManualEntry(
        id: _resolveNewManualEntryId(),
        title: entryTitle,
        kind: 'todo',
        course: entryCourse.length > 200
            ? entryCourse.substring(0, 200)
            : entryCourse,
        note: entryNote,
        at: remindAt.toUtc(),
        remind: true,
        updatedAt: _clock(),
      );
      final nextNotebook = await _saveLocalNotebook(
        session,
        (current) =>
            current.withEntries(<ManualEntry>[...current.entries, entry]),
      );
      if (!_session.isSessionStateCurrent(
        epoch: epoch,
        account: account,
        checkAccount: true,
      )) {
        return;
      }
      final previous = _notebook;
      _notebook = PersonalStateView.freezeNotebook(nextNotebook);
      invalidatePinnableKeys();
      await afterManualNotebookSaved(previous, session, refreshAll: true);
      if (!_session.isSessionStateCurrent(
        epoch: epoch,
        account: account,
        checkAccount: true,
      )) {
        return;
      }
      final nextNotices = _courseNotices.bindManualEntry(notice.id, entry.id);
      await personalStateRepository.saveCourseNotices(nextNotices, account);
      if (!_session.isSessionStateCurrent(
        epoch: epoch,
        account: account,
        checkAccount: true,
      )) {
        return;
      }
      _courseNotices = nextNotices;
      clearDerivedCaches();
      created = _notebook.entries.firstWhere((item) => item.id == entry.id);
    });
    return created;
  }

  Future<ManualEntry?> createTodoFromChapterNode(
    CourseChapterSnapshot snapshot,
    ChapterNode node, {
    DateTime? remindAt,
    int minutes = 30,
    int expectedEpoch = -1,
  }) async {
    final currentEpoch = _resolveAccountEpoch();
    final epoch = expectedEpoch >= 0 ? expectedEpoch : currentEpoch;
    if (expectedEpoch >= 0 && expectedEpoch != currentEpoch) return null;
    final account = _resolveAccount();
    ManualEntry? created;
    await _runPersonalOperation(_session.captureSnapshot(), () async {
      if (account == null ||
          !_session.isSessionStateCurrent(
            epoch: epoch,
            account: account,
            checkAccount: true,
          )) {
        return;
      }
      final session = _session.captureSnapshot();
      if (!await _republishCloudIfPending() ||
          !_session.isSessionCurrent(session)) {
        return;
      }
      final currentNode = _courseChapters.byCourse[snapshot.courseKey]?.nodes
          .where((item) => item.sectionId == node.sectionId)
          .firstOrNull;
      final linkedId =
          currentNode?.linkedManualEntryId ?? node.linkedManualEntryId;
      final existing = _notebook.entries
          .where((e) => e.id == linkedId)
          .firstOrNull;
      if (existing != null) {
        created = existing;
        return;
      }
      if (_notebook.entries.length >= 500) {
        throw const _PersonalDomainFailure(
          PersonalManualEntryLimitReachedError(),
        );
      }
      final rawTitle = '[章节任务点] ${node.code} ${node.title}';
      final entryTitle = rawTitle.length > 200
          ? rawTitle.substring(0, 200)
          : rawTitle;
      final entryNote = node.state == ChapterTaskState.pendingPoints
          ? '待完成任务点：${node.pendingPoints} 个'
          : '';
      final entry = ManualEntry(
        id: _resolveNewManualEntryId(),
        title: entryTitle,
        kind: 'todo',
        course: snapshot.courseName.length > 200
            ? snapshot.courseName.substring(0, 200)
            : snapshot.courseName,
        note: entryNote,
        at: remindAt?.toUtc(),
        remind: remindAt != null,
        minutes: minutes.clamp(0, 1440),
        updatedAt: _clock(),
      );
      final nextNotebook = await _saveLocalNotebook(
        session,
        (current) =>
            current.withEntries(<ManualEntry>[...current.entries, entry]),
      );
      if (!_session.isSessionStateCurrent(
        epoch: epoch,
        account: account,
        checkAccount: true,
      )) {
        return;
      }
      final previous = _notebook;
      _notebook = PersonalStateView.freezeNotebook(nextNotebook);
      invalidatePinnableKeys();
      await afterManualNotebookSaved(previous, session, refreshAll: true);
      if (!_session.isSessionStateCurrent(
        epoch: epoch,
        account: account,
        checkAccount: true,
      )) {
        return;
      }
      final nextCatalog = _courseChapters.bindManualEntry(
        snapshot.courseKey,
        node.sectionId,
        entry.id,
      );
      await personalStateRepository.saveCourseChapters(nextCatalog, account);
      if (!_session.isSessionStateCurrent(
        epoch: epoch,
        account: account,
        checkAccount: true,
      )) {
        return;
      }
      _courseChapters = nextCatalog;
      created = _notebook.entries.firstWhere((item) => item.id == entry.id);
    });
    return created;
  }

  Future<bool> acknowledgeDeadlineAlert(String changeId) async {
    final normalized = changeId.trim();
    if (normalized.isEmpty) return false;
    if (_acknowledgedDeadlineChangeIds.contains(normalized)) return true;
    final snap = _session.captureSnapshot();
    if (!snap.authenticated || snap.account == null) return false;
    var nextSet = <String>{..._acknowledgedDeadlineChangeIds, normalized};
    try {
      await personalStateDirectWrites.acknowledgeDeadlineChange(
        normalizedChangeId: normalized,
        inMemoryAcknowledgedIds: _acknowledgedDeadlineChangeIds,
        currentChangeIds: _resolveChanges().map((c) => c.effectiveChangeId),
        account: snap.account!,
        canCommit: _session.scopedWriteGateFor(snap),
        onCommittedInLease: (committed) {
          nextSet = Set<String>.of(committed);
        },
      );
    } on StaleSessionWriteException {
      return false;
    } on LocalStorageLeaseReleaseException {
      const warning = '时间变更提醒确认状态已保存，本机写入通道释放未确认，请稍后重试其他写入';
      if (snap.generation == _session.epoch) {
        _addRecoveryWarningOnce(warning);
      }
    } on Object {
      return false;
    }
    if (!_session.isSessionCurrent(snap)) return false;
    _acknowledgedDeadlineChangeIds = nextSet;
    _publish();
    return true;
  }

  Future<bool> _mutateCourseworkState(
    SessionSnapshot snap,
    LocalCourseworkState? Function(LocalCourseworkState current) transform, {
    required String leaseWarning,
  }) async {
    var saved = false;
    await _runPersonalOperation(snap, () async {
      if (!_session.isSessionCurrent(snap) ||
          !await _republishCloudIfPending()) {
        return;
      }
      final gate = _session.scopedWriteGateFor(snap);
      late LocalCourseworkState next;
      var changed = false;
      var accepted = false;
      try {
        next = await personalStateRepository.mutateCourseworkState(
          snap.account!,
          canCommit: gate,
          transform: (current, _) async {
            final proposed = transform(current);
            accepted = proposed != null;
            next = proposed ?? current;
            changed = next != current;
            if (changed && await gate()) {
              await _hooks.markReminderMutationPending?.call();
            }
            return next;
          },
        );
      } on StaleSessionWriteException {
        return;
      } on LocalStorageLeaseReleaseException {
        if (snap.generation == _session.epoch) {
          _addRecoveryWarningOnce(leaseWarning);
        }
      } on Object {
        return;
      }
      if (!_session.isSessionCurrent(snap)) return;
      final memoryChanged = _courseworkState != next;
      _courseworkState = next;
      saved = accepted;
      if (!changed && !memoryChanged) return;
      if (changed) _hooks.scheduleCloudEdit?.call(settings: true);
      _invalidateHomeAndDerived();
      await _hooks.afterAssignmentsChanged?.call(
        updateAssignmentReminders: true,
        updateSummary: true,
        updateManual: false,
        updateWidget: true,
      );
      if (_session.isSessionCurrent(snap)) _publish();
    });
    return saved;
  }

  Future<bool> setManualDeadline(Assignment assignment, DateTime? at) async {
    final snap = _session.captureSnapshot();
    if (!snap.authenticated || snap.account == null || assignment.isExam) {
      return false;
    }
    return _mutateCourseworkState(snap, (state) {
      final current = _hooks.findAnyAssignment != null
          ? _resolveFindAnyAssignment(assignment.id)
          : assignment;
      if (current == null) return null;
      return AssignmentPersonalStateCoordinator.computeManualDeadlineState(
        currentState: state,
        target: current,
        at: at,
      );
    }, leaseWarning: '手动截止状态已保存，本机写入通道释放未确认，请稍后重试其他写入');
  }

  Future<bool> setLocallyCompleted(
    Assignment assignment,
    bool completed,
  ) async {
    final snap = _session.captureSnapshot();
    if (!snap.authenticated || snap.account == null) return false;
    final saved = await _mutateCourseworkState(snap, (state) {
      final current = _hooks.findAnyAssignment != null
          ? _resolveFindAnyAssignment(assignment.id)
          : assignment;
      if (current == null) return null;
      return AssignmentPersonalStateCoordinator.computeLocallyCompletedState(
        currentState: state,
        target: current,
        completed: completed,
      );
    }, leaseWarning: '本机完成状态已保存，本机写入通道释放未确认，请稍后重试其他写入');
    if (saved && completed && _session.isSessionCurrent(snap)) {
      await _acknowledgeObservedPinsBestEffort(snap, <String>{
        ..._pinAliases(assignment),
        assignment.id,
      });
    }
    return saved;
  }

  Future<void> _acknowledgeObservedPinsBestEffort(
    SessionSnapshot snap,
    Set<String> pinKeys,
  ) async {
    final account = snap.account;
    if (account == null ||
        pinKeys.isEmpty ||
        !_session.isSessionCurrent(snap)) {
      return;
    }
    try {
      await accountSessionRepository.acknowledgeObservedPinKeys(
        account,
        pinKeys,
        canCommit: _session.scopedWriteGateFor(snap),
      );
    } on StaleSessionWriteException {
      return;
    } on Object catch (error) {
      debugPrint(
        '[PersonalController] acknowledgeObservedPinKeys: ${error.runtimeType}',
      );
    }
  }

  Future<void> reconcileCourseworkState() async {
    final snap = _session.captureSnapshot();
    if (!snap.authenticated ||
        snap.account == null ||
        _session.journalRestoreFailed ||
        accountSessionRepository.recoveryWarning != null ||
        !await _republishCloudIfPending()) {
      return;
    }
    late LocalCourseworkState reconciled;
    try {
      reconciled = await personalStateRepository.mutateCourseworkState(
        snap.account!,
        canCommit: _session.scopedWriteGateFor(snap),
        transform: (current, raw) async {
          reconciled =
              current.isEmpty ||
                  accountSessionRepository.syncCheckpointNeedsRecovery
              ? current
              : CourseworkDeadline.reconcileWithAssignments(
                  current,
                  <Assignment>[
                    ..._resolveVisibleRawAssignments(),
                    ..._resolveHiddenRawAssignments(),
                  ],
                  syncedCanonicalKeys: await _hooks.syncedCourseworkKeys?.call(
                    snap,
                    raw,
                  ),
                  onAliasConflict: (key) {
                    final seen =
                        _hooks.courseworkAliasConflictsForSession?.call() ??
                        _fallbackAliasConflicts;
                    if (_session.isSessionCurrent(snap) && seen.add(key)) {
                      _warningLogger?.call(
                        'sync',
                        'coursework_alias_conflict',
                        'Legacy coursework aliases hold conflicting local values',
                        null,
                      );
                    }
                  },
                );
          return reconciled;
        },
      );
    } on StaleSessionWriteException {
      return;
    } on LocalStorageLeaseReleaseException {
      const warning = '个人截止状态已同步清理，本机写入通道释放未确认，请稍后重试其他写入';
      if (snap.generation == _session.epoch) {
        _addRecoveryWarningOnce(warning);
      }
    } on Object {
      const warning = '部分个人截止状态同步整理未能保存，请稍后重试';
      if (snap.generation == _session.epoch) {
        _addRecoveryWarningOnce(warning);
      }
      return;
    }
    if (!_session.isSessionCurrent(snap) || reconciled == _courseworkState) {
      return;
    }
    _courseworkState = reconciled;
    _invalidateHomeAndDerived();
    syncNotifiersOnly();
  }

  Set<String> _pinAliases(Assignment assignment) =>
      AssignmentPersonalStateCoordinator.pinAliases(
        assignment,
        courseworkGroups: _resolveCourseworkGroups(),
      );

  Set<String> _pinnableKeys() {
    final now = _clock();
    final minute = now.millisecondsSinceEpoch ~/ 60000;
    if (_pinnableKeysCache != null && _pinnableKeysCacheMinute == minute) {
      return _pinnableKeysCache!;
    }
    final visible =
        _hooks.readVisibleAssignments?.call() ??
        AssignmentQuery.currentDisplay(
          courseAssignments,
          now,
          coursework: _resolveIsAuthenticated()
              ? _courseworkState
              : const LocalCourseworkState.empty(),
        );
    _pinnableKeysCacheMinute = minute;
    return _pinnableKeysCache = <String>{
      for (final item in visible) pinKeyOf(item),
      for (final entry in _notebook.entries)
        if (!entry.done) manualPinKeyOf(entry),
    };
  }

  bool canTogglePin(Assignment assignment) =>
      manageBackgroundSchedule &&
      _resolveIsAuthenticated() &&
      _resolveAccount() != null &&
      _pinnableKeys().contains(pinKeyOf(assignment));

  bool canToggleManualPin(ManualEntry entry) =>
      manageBackgroundSchedule &&
      _resolveIsAuthenticated() &&
      _resolveAccount() != null &&
      !entry.done &&
      _pinnableKeys().contains(manualPinKeyOf(entry));

  Future<bool> togglePin(Assignment assignment) => _togglePinKey(
    pinKeyOf(assignment),
    _pinAliases(assignment),
    () => _resolveCanTogglePin(assignment),
  );

  Future<bool> toggleManualPin(ManualEntry entry) {
    final key = manualPinKeyOf(entry);
    return _togglePinKey(key, <String>[
      key,
    ], () => _resolveCanToggleManualPin(entry));
  }

  Future<bool> _togglePinKey(
    String key,
    Iterable<String> aliases,
    bool Function() canToggle,
  ) async {
    if (!canToggle()) return false;
    final aliasList = List<String>.of(aliases);
    final pin = !pinnedAssignments.containsAny(<String>[key, ...aliasList]);
    final snap = _session.captureSnapshot();
    final saved = await _queuePinChange(
      (pins) => pins.containsAny(<String>[key, ...aliasList]) == pin
          ? pins
          : pins.toggle(key, aliasList),
      canApply: canToggle,
    );
    if (saved && !pin && _session.isSessionCurrent(snap)) {
      await _acknowledgeObservedPinsBestEffort(snap, <String>{
        key,
        ...aliasList,
      });
    }
    return saved;
  }

  Future<bool> reorderPinned(List<String> visibleOrderedKeys) async {
    final copiedInput = List<String>.of(visibleOrderedKeys);
    if (_resolveAccount() == null ||
        !_resolveIsAuthenticated() ||
        !manageBackgroundSchedule) {
      return false;
    }
    final cleanOrdered = <String>[
      for (final raw in copiedInput)
        if (raw.trim().isNotEmpty) raw.trim(),
    ];
    // Filters may hide pinned slots; only the visible subset is reordered.
    PinnedAssignments? reorder(PinnedAssignments pins) =>
        AssignmentPersonalStateCoordinator.validateAndReorderVisiblePins(
          current: pins,
          visibleOrderedKeys: cleanOrdered,
          pinnableKeys: _pinnableKeys(),
        );
    if (reorder(pinnedAssignments) == null) return false;
    return _queuePinChange(reorder);
  }

  Future<bool> _queuePinChange(
    PinnedAssignments? Function(PinnedAssignments) apply, {
    bool Function()? canApply,
  }) {
    final session = _session.captureSnapshot();
    final change = (epoch: session.generation, apply: apply);
    bool current() =>
        _session.isSessionCurrent(session) &&
        _pendingPinChanges.contains(change);
    final sessionGate = _session.scopedWriteGateFor(session);
    _pendingPinChanges.add(change);
    if (_pinSaveError != null) clearPinSaveError();
    final write = _operationQueue.enqueue<bool>(() async {
      try {
        if (!current() ||
            !await _republishCloudIfPending() ||
            !current() ||
            !(canApply?.call() ?? true)) {
          return false;
        }
        // Apply the intent to the latest committed state. An older failed
        // write cannot leak its changes into this write or undo this edit.
        final next = apply(_pinned);
        if (next == null) return false;
        final saved = await _savePins(
          next,
          session.account!,
          session.generation,
          canCommit: () async => current() && await sessionGate() && current(),
        );
        if (!saved || !current()) return false;
        _pinned = next;
        _pinsNeedSave = false;
        _hooks.scheduleCloudEdit?.call(settings: true);
        return true;
      } on Object catch (_, stack) {
        if (current()) {
          _warningLogger?.call(
            'storage',
            'pin_save',
            'Local pin change could not be saved',
            stack,
          );
          setPinSaveError(const PersonalPinSaveError());
        }
        return false;
      } finally {
        final notify = current();
        _pendingPinChanges.remove(change);
        if (notify) {
          _publish();
        } else {
          syncNotifiersOnly();
        }
      }
    });
    _publish();
    return write;
  }

  Future<bool> _savePins(
    PinnedAssignments pins,
    String account,
    int generation, {
    required Future<bool> Function() canCommit,
    bool requireMirror = false,
  }) async {
    try {
      await personalStateRepository.savePinnedAssignments(
        pins,
        account,
        canCommit: canCommit,
      );
      return true;
    } on StaleSessionWriteException {
      return false;
    } on LocalPinMirrorWriteException {
      const warning = '置顶已保存，旧版兼容记录暂未更新';
      if (_session.ownsAuthenticatedSession(generation, account)) {
        _addRecoveryWarningOnce(warning);
      }
      return !requireMirror;
    } on LocalStorageLeaseReleaseException {
      const warning = '置顶状态已保存，本机写入通道释放未确认，请稍后重试其他写入';
      if (_session.ownsAuthenticatedSession(generation, account)) {
        _addRecoveryWarningOnce(warning);
      }
      return true;
    }
  }

  Future<void> prunePins({
    Set<String> knownRemovedManual = const <String>{},
  }) async {
    final removedManualCopy = Set<String>.of(knownRemovedManual);
    if (!await _republishCloudIfPending()) return;
    final account = _session.account;
    // Only the foreground store manages pins, and never prune after a
    // failed/damaged journal read. Keys absent merely due to unfollowed
    // courses, partial sync frames, or filters must remain pinned on disk.
    if (!manageBackgroundSchedule ||
        !_session.isAuthenticated ||
        account == null ||
        (_pinned.isEmpty && !_pinsNeedSave) ||
        _session.journalRestoreFailed ||
        accountSessionRepository.recoveryWarning != null) {
      return;
    }
    final session = _session.captureSnapshot();
    final gate = _session.scopedWriteGateFor(session);
    await _hooks.completePendingPinUnhideIntent?.call(
      session,
      canCommit: gate,
      refreshDependents: false,
    );
    if (!_session.isSessionCurrent(session)) return;
    final pendingPinIntent = await accountSessionRepository
        .readPendingPinReconcileIntent(account);
    final pendingRollbackBaseline = await accountSessionRepository
        .readPendingSettingsRollbackBaseline(account);
    final rollbackBaselinePinKeys = <String>{};
    final baselinePinsRaw = pendingRollbackBaseline?.pinsRaw;
    if (baselinePinsRaw != null && baselinePinsRaw.isNotEmpty) {
      try {
        rollbackBaselinePinKeys.addAll(
          PinnedAssignments.decode(baselinePinsRaw).keys,
        );
      } on FormatException {
        /* Ignore unreadable baseline pins snapshot during prune protection. */
      } on TypeError {
        /* Ignore unreadable baseline pins snapshot during prune protection. */
      }
    }
    final protectedUnobserved = <String>{
      ...?pendingPinIntent?.awaitingObservationPinKeys,
      ...?pendingPinIntent?.stagedAwaitingObservationPinKeys,
      ...rollbackBaselinePinKeys,
    };
    final groups = _resolveLocalRecordGroups();
    final rollbackHiddenPinKeys = pendingRollbackBaseline == null
        ? const <String>{}
        : AssignmentPersonalStateCoordinator.rollbackHiddenPinAliases(
            localRecordGroups: groups,
            baselineHiddenIds: pendingRollbackBaseline.hiddenIds,
            restrictToPinKeys: rollbackBaselinePinKeys,
          );
    final protectedUnhide = <String>{
      ...?pendingPinIntent?.unhidePinKeys,
      ...rollbackHiddenPinKeys,
    };
    final metadata = _hooks.readCloudSettings?.call().metadata;
    final syncing = metadata?.enabled == true;
    final retained = AssignmentPersonalStateCoordinator.computePrunedPins(
      current: _pinned,
      localRecordGroups: groups,
      notebook: _notebook,
      now: _clock(),
      isLocallyCompleted: _resolveIsLocallyCompleted,
      knownManualDeletions: syncing
          ? <String>{...metadata!.tombstones.keys, ...removedManualCopy}
          : null,
      protectedUnobservedPinKeys: protectedUnobserved,
      protectedUnhidePinKeys: protectedUnhide,
    );
    if (retained == _pinned && !_pinsNeedSave) return;
    final beforePrune = _pinned;
    final previousPending = _pinsNeedSave;
    _pinned = retained;
    _pinsNeedSave = true;
    syncNotifiersOnly();
    final generation = session.generation;
    try {
      final persisted = await _savePins(
        _pinned,
        account,
        generation,
        canCommit: () async =>
            await gate() && accountSessionRepository.recoveryWarning == null,
        requireMirror: syncing,
      );
      if (_session.ownsAuthenticatedSession(generation, account)) {
        if (persisted) {
          _pinsNeedSave = false;
        } else if (accountSessionRepository.recoveryWarning != null) {
          _pinned = beforePrune;
          _pinsNeedSave = previousPending;
        }
        syncNotifiersOnly();
      }
    } on Object catch (_, stack) {
      _warningLogger?.call(
        'storage',
        'pin_prune',
        'Pruned pins could not be saved; the snapshot is pending',
        stack,
      );
    }
  }

  Future<bool> _mutateCourseTermPreferences(
    SessionSnapshot snap,
    CourseTermPreferences Function(CourseTermPreferences current) transform, {
    required String leaseWarning,
  }) async {
    var saved = false;
    await _runPersonalOperation(snap, () async {
      if (!_session.isSessionCurrent(snap) ||
          !await _republishCloudIfPending()) {
        return;
      }
      final next = transform(_courseTermPreferences);
      if (next == _courseTermPreferences) {
        saved = true;
        return;
      }
      await _hooks.markReminderMutationPending?.call();
      if (!_session.isSessionCurrent(snap)) return;
      try {
        await personalStateDirectWrites.saveCourseTermPreferences(
          next,
          snap.account!,
          canCommit: _session.scopedWriteGateFor(snap),
        );
      } on StaleSessionWriteException {
        return;
      } on LocalStorageLeaseReleaseException {
        if (snap.generation == _session.epoch) {
          _addRecoveryWarningOnce(leaseWarning);
        }
      } on Object {
        return;
      }
      if (!_session.isSessionCurrent(snap)) return;
      _courseTermPreferences = next;
      _hooks.scheduleCloudEdit?.call(settings: true);
      _invalidateHomeAndDerived();
      saved = true;
      await _hooks.afterAssignmentsChanged?.call(
        updateAssignmentReminders: true,
        updateSummary: true,
        updateManual: false,
        updateWidget: true,
      );
      if (_session.isSessionCurrent(snap)) _publish();
    });
    return saved;
  }

  Future<bool> setCourseManualTerm(String courseKey, AcademicTerm? term) async {
    final snap = _session.captureSnapshot();
    if (!snap.authenticated || snap.account == null) return false;
    return _mutateCourseTermPreferences(
      snap,
      (current) => current.withManualTerm(courseKey, term?.key),
      leaseWarning: '学期归属已保存，本机写入通道释放未确认，请稍后重试其他写入',
    );
  }

  Future<bool> setCourseArchiveMode(
    String courseKey,
    CourseArchiveMode mode,
  ) async {
    final snap = _session.captureSnapshot();
    if (!snap.authenticated || snap.account == null) return false;
    return _mutateCourseTermPreferences(
      snap,
      (current) => current.withArchiveMode(courseKey, mode),
      leaseWarning: '课程归档状态已保存，本机写入通道释放未确认，请稍后重试其他写入',
    );
  }

  Future<bool> batchUpdateCourseTerms({
    required Iterable<String> courseKeys,
    AcademicTerm? manualTerm,
    bool updateManualTerm = false,
    CourseArchiveMode? archiveMode,
    CourseBlockMode? blockMode,
  }) async {
    final keys = AssignmentPersonalStateCoordinator.normalizeCourseKeys(
      courseKeys,
    );
    if (!AssignmentPersonalStateCoordinator.hasBatchCourseTermChanges(
      courseKeys: keys,
      updateManualTerm: updateManualTerm,
      archiveMode: archiveMode,
      blockMode: blockMode,
    )) {
      return true;
    }
    final snap = _session.captureSnapshot();
    if (!snap.authenticated || snap.account == null) return false;
    final saved = await _mutateCourseTermPreferences(
      snap,
      (current) =>
          AssignmentPersonalStateCoordinator.applyBatchCourseTermUpdates(
            current: current,
            courseKeys: keys,
            manualTerm: manualTerm,
            updateManualTerm: updateManualTerm,
            archiveMode: archiveMode,
            blockMode: blockMode,
          ),
      leaseWarning: '批量课程设置已保存，本机写入通道释放未确认，请稍后重试其他写入',
    );
    if (saved && _session.isSessionCurrent(snap)) {
      final cleared =
          AssignmentPersonalStateCoordinator.clearedCourseFilterIfBlocked(
            currentFilters: _homeFilters,
            updatedCourseKeys: keys,
            isCourseBlocked: _resolveTermCatalog().isBlocked,
          );
      if (cleared != null) {
        await _resolveSaveHomeFilters(cleared, snap.generation);
      }
    }
    return saved;
  }

  Future<bool> setCourseBlockMode(
    String courseKey,
    CourseBlockMode mode,
  ) async {
    final snap = _session.captureSnapshot();
    if (!snap.authenticated || snap.account == null) return false;
    final saved = await _mutateCourseTermPreferences(
      snap,
      (current) => current.withBlockMode(courseKey, mode),
      leaseWarning: '课程屏蔽状态已保存，本机写入通道释放未确认，请稍后重试其他写入',
    );
    if (saved && _session.isSessionCurrent(snap)) {
      final cleared =
          AssignmentPersonalStateCoordinator.clearedCourseFilterIfBlocked(
            currentFilters: _homeFilters,
            updatedCourseKeys: <String>{courseKey},
            isCourseBlocked: _resolveTermCatalog().isBlocked,
          );
      if (cleared != null) {
        await _resolveSaveHomeFilters(cleared, snap.generation);
      }
    }
    return saved;
  }

  Future<bool> dismissCourseRecall(String courseKey) async {
    final snap = _session.captureSnapshot();
    if (!snap.authenticated || snap.account == null) return false;
    return _mutateCourseTermPreferences(
      snap,
      (current) => AssignmentPersonalStateCoordinator.applyDismissCourseRecall(
        current: current,
        courseKey: courseKey,
        latestRecallEventUtc: _resolveTermCatalog()
            .entryFor(courseKey)
            ?.latestRecallEventUtc,
        now: _clock(),
      ),
      leaseWarning: '召回忽略状态已保存，本机写入通道释放未确认，请稍后重试其他写入',
    );
  }

  Future<bool> archivePastCourses() async {
    final snap = _session.captureSnapshot();
    if (!snap.authenticated || snap.account == null) return false;
    return _mutateCourseTermPreferences(
      snap,
      (current) => current.withBatchArchive(
        _resolveTermCatalog().archivablePastCourseKeys,
      ),
      leaseWarning: '往期课程已批量归档，本机写入通道释放未确认，请稍后重试其他写入',
    );
  }

  Future<void> followCourse(String key, bool followed) {
    final snap = _session.captureSnapshot();
    return _runPersonalOperation(snap, () async {
      if (!_session.isSessionCurrent(snap)) return;
      await _hooks.markReminderMutationPending?.call();
      if (!_session.isSessionCurrent(snap)) return;
      final next = <String>{..._unfollowed};
      if (followed) {
        next.remove(key);
      } else {
        next.add(key);
      }
      try {
        await personalStateDirectWrites.saveUnfollowedCourses(
          next,
          snap.authenticated ? snap.account : null,
          canCommit: _session.scopedWriteGateFor(snap),
        );
      } on StaleSessionWriteException {
        return;
      }
      if (!_session.isSessionCurrent(snap)) return;
      _unfollowed
        ..clear()
        ..addAll(next);
      _invalidateHomeAndDerived();
      await _hooks.afterAssignmentsChanged?.call(
        updateAssignmentReminders: true,
        updateSummary: true,
        updateManual: true,
        updateWidget: true,
      );
    });
  }

  Future<bool> setAssignmentsHidden(
    Iterable<String> assignmentIds,
    bool hidden,
  ) async {
    final ids = assignmentIds.toSet();
    if (ids.isEmpty) return true;
    final epoch = _resolveAccountEpoch();
    final account = _session.account;
    final accountHash = _session.accountHash;
    if (!_session.isAuthenticated || account == null || accountHash == null) {
      return false;
    }
    var saved = false;
    await _runPersonalOperation(_session.captureSnapshot(), () async {
      if (!_session.isSessionStateCurrent(
        epoch: epoch,
        account: account,
        checkAccount: true,
        accountHash: accountHash,
        checkAccountHash: true,
        requireNotDisposed: false,
      )) {
        return;
      }
      await _hooks.markReminderMutationPending?.call();
      if (!_session.isSessionStateCurrent(
        epoch: epoch,
        account: account,
        checkAccount: true,
        accountHash: accountHash,
        checkAccountHash: true,
        requireNotDisposed: false,
      )) {
        return;
      }
      try {
        await courseworkRepository.updateCompletionMany(
          ids,
          hidden,
          canCommit: () async {
            if (!_session.isSessionStateCurrent(
              epoch: epoch,
              account: account,
              checkAccount: true,
              requireNotDisposed: false,
            )) {
              return false;
            }
            if (!_session.nativeReminderAvailable) return true;
            return backgroundReminderGateway.isSessionCurrent(
              accountHash,
              _session.nativeSessionEpoch,
            );
          },
        );
      } on StateError {
        if (_resolveAccountEpoch() != epoch) return;
        rethrow;
      }
      if (!_session.isSessionStateCurrent(
        epoch: epoch,
        account: account,
        checkAccount: true,
        accountHash: accountHash,
        checkAccountHash: true,
        requireNotDisposed: false,
      )) {
        return;
      }
      if (hidden) {
        final affectedKeys = <String>{
          ...ids,
          for (final id in ids)
            if (_resolveFindAnyAssignment(id) case final assignment?)
              ..._pinAliases(assignment),
        };
        await _acknowledgeObservedPinsBestEffort(
          _session.captureSnapshot(),
          affectedKeys,
        );
      }
      await _hooks.reloadJournal?.call();
      saved = true;
    });
    return saved;
  }

  Future<void> _cleanupRemovedManualAttachments(
    StudyNotebook previous,
    StudyNotebook current,
  ) async {
    final retained = <String>{
      for (final entry in current.entries)
        for (final item in entry.attachments) item.relativePath,
      for (final term in current.terms)
        for (final entry in term.entries)
          for (final item in entry.attachments) item.relativePath,
    };
    final removed = <String>[
      for (final entry in previous.entries)
        for (final item in entry.attachments)
          if (!retained.contains(item.relativePath)) item.relativePath,
    ];
    if (removed.isEmpty) return;
    try {
      await manualAttachmentService.deleteFiles(removed);
    } on Object catch (error) {
      debugPrint('[ManualAttachment] cleanup: ${error.runtimeType}');
    }
  }

  // --- Shared serial operation runner & view publication ---
  Future<void> _runPersonalOperation(
    SessionSnapshot? sessionSnapshot,
    Future<void> Function() action,
  ) => _operationQueue.run(
    action,
    isDisposed: () => isDisposed,
    onStart: () {
      clearError();
      _hooks.onQueuedOperationStart?.call();
      _publish();
    },
    onError: (error, _) async {
      if (error is LoginInterruptedException ||
          error is StaleSessionWriteException) {
        return;
      }
      if (sessionSnapshot != null &&
          (sessionSnapshot.generation != _session.epoch ||
              sessionSnapshot.account != _session.account ||
              sessionSnapshot.authenticated != _session.isAuthenticated ||
              isDisposed)) {
        return;
      }
      if (error is _PersonalDomainFailure) {
        setError(error.error);
        return;
      }
      setError(PersonalError.fromException(error));
    },
    onFinally: () {
      _hooks.onQueuedOperationFinally?.call();
      if (!isDisposed) _publish();
    },
  );

  void _onSessionContextChanged() {
    if (_disposed) return;
    final ctx = _session.contextListenable.value;
    final identityChanged =
        ctx.epoch != _lastObservedEpoch ||
        ctx.accountHash != _lastObservedAccountHash;
    _lastObservedEpoch = ctx.epoch;
    _lastObservedAccountHash = ctx.accountHash;
    if (identityChanged) {
      if (_error != null) {
        _error = null;
        _hooks.onPersonalErrorUpdated?.call(null);
      }
      if (_pinSaveError != null) {
        _pinSaveError = null;
        _hooks.onPinSaveErrorUpdated?.call(null);
      }
    }
    syncNotifiersOnly();
  }

  PersonalStateView _buildStateView() => PersonalStateView(
    personal: _personal,
    notebook: _notebook,
    homeFilters: _homeFilters,
    courseNotices: _courseNotices,
    courseChapters: _courseChapters,
    acknowledgedDeadlineChangeIds: _acknowledgedDeadlineChangeIds,
    unfollowedCourseKeys: _unfollowed,
    pinnedAssignments: pinnedAssignments,
    pinsNeedSave: _pinsNeedSave,
    courseworkState: _courseworkState,
    courseTermPreferences: _courseTermPreferences,
    error: _error,
    pinSaveError: _pinSaveError,
  );

  void syncNotifiersOnly() {
    if (_disposed) return;
    _stateNotifier.value = _buildStateView();
  }

  void _publish() {
    if (isDisposed) return;
    syncNotifiersOnly();
    super.notifyListeners();
    _hooks.onPublish?.call();
  }

  void _publishHomeFiltersOnly() {
    if (isDisposed) return;
    syncNotifiersOnly();
    super.notifyListeners();
    _hooks.onHomeFiltersPublished?.call();
  }

  void markDisposing() {
    _disposed = true;
  }

  @override
  void dispose() {
    _disposed = true;
    if (!_session.isDisposed) {
      _session.contextListenable.removeListener(_onSessionContextChanged);
    }
    _stateNotifier.dispose();
    if (_ownsOperationQueue) {
      _operationQueue.dispose();
    }
    super.dispose();
  }
}

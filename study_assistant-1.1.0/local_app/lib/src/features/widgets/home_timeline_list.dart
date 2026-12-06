import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart'
    show listEquals, setEquals, visibleForTesting;
import 'package:flutter/material.dart';
import 'package:intl/intl.dart' show DateFormat;
import 'package:flutter/semantics.dart';
import 'package:go_router/go_router.dart';

import '../../app/journal.dart';
import '../../app/journal_motion.dart';
import '../../models/assignment.dart';
import '../../models/app_deep_links.dart';
import '../../models/campus/campus_data.dart';
import '../../models/assignment_sync_progress.dart';
import '../../models/course.dart';
import '../../models/local_coursework_state.dart';
import '../../models/personal_workspace.dart';
import '../../models/pinned_assignments.dart';
import '../../models/study_notebook.dart';
import '../../models/sync_report.dart';
import '../../services/assignment_personal_state_coordinator.dart';
import '../../services/assignment_query.dart';
import '../../services/assignment_store.dart';
import '../../services/campus_store.dart';
import '../../services/assignment_web_link.dart';
import '../../services/clawd_companion_controller.dart';
import '../../services/home_course_filter.dart';
import '../../services/home_manual_timeline.dart';
import '../../services/home_sync_presentation.dart';
import '../../services/home_upcoming_exam.dart';
import '../../services/interaction_feedback_service.dart';
import 'assignment_card.dart';
import 'campus_agenda_tile.dart';
import 'home_course_picker_projection.dart';

export 'home_course_picker_projection.dart';
import 'home_list_sections.dart';
import 'home_manual_actions.dart';
import 'home_manual_sections.dart';
import 'journal_buttons.dart';
import 'journal_grouped_card.dart';
import 'journal_sliver_grouped_card.dart';
import 'journal_swipe_tile.dart';

class HomeViewData {
  const HomeViewData({
    required this.filtersActive,
    required this.coursework,
    required this.catalogAssignments,
    required this.displayIndex,
    required this.displayAssignments,
    required this.options,
    required this.items,
    required this.sortOrder,
    required this.selectedCourseIdle,
    required this.sortedTimelineItems,
    required this.plans,
    required this.completedPlanCount,
    required this.plannedIds,
    required this.sync,
    required this.dueSummary,
    required this.showDueSummary,
    required this.statusText,
    required this.upcomingExam,
    required this.buddyMood,
    required this.homeSnapshot,
  });

  final bool filtersActive;
  final LocalCourseworkState coursework;
  final List<Assignment> catalogAssignments;
  final AssignmentDisplayIndex displayIndex;
  final List<Assignment> displayAssignments;
  final List<HomeCourseFilterOption> options;
  final List<Assignment> items;
  final HomeSortOrder sortOrder;
  final bool selectedCourseIdle;
  final List<HomeTimelineItem> sortedTimelineItems;
  final List<DailyPlanItem> plans;
  final int completedPlanCount;
  final Set<String> plannedIds;
  final HomeSyncPresentation sync;
  final HomeDueSummary dueSummary;
  final bool showDueSummary;
  final String statusText;
  final HomeUpcomingExam? upcomingExam;
  final JournalPixelBuddyMood buddyMood;
  final ClawdPageContextSnapshot homeSnapshot;
}

class _HomeProjectionCacheEntry {
  const _HomeProjectionCacheEntry({
    required this.store,
    required this.accountEpoch,
    required this.isAuthenticated,
    required this.homeCatalog,
    required this.localRecordGroups,
    required this.termCatalog,
    required this.coursework,
    required this.notebook,
    required this.personal,
    required this.courses,
    required this.unfollowedCourseKeys,
    required this.query,
    required this.typeFilter,
    required this.deadlineFilter,
    required this.courseKey,
    required this.sortOrder,
    required this.completingManualIds,
    required this.nowMinute,
    required this.filtersActive,
    required this.catalogAssignments,
    required this.displayIndex,
    required this.displayAssignments,
    required this.options,
    required this.items,
    required this.selectedCourseIdle,
    required this.sortedTimelineItems,
    required this.plans,
    required this.completedPlanCount,
    required this.plannedIds,
    required this.dueSummary,
    required this.upcomingExam,
    required this.hasManualItems,
    required this.followedCourses,
    required this.activeAgenda,
    required this.campusKey,
  });

  final AssignmentStore store;
  final int accountEpoch;
  final bool isAuthenticated;
  final List<Assignment> homeCatalog;
  final Object localRecordGroups;
  final Object termCatalog;
  final LocalCourseworkState coursework;
  final StudyNotebook notebook;
  final PersonalWorkspace personal;
  final List<CourseRef> courses;
  final Set<String> unfollowedCourseKeys;
  final String query;
  final AssignmentTypeFilter typeFilter;
  final AssignmentDeadlineFilter deadlineFilter;
  final String? courseKey;
  final HomeSortOrder sortOrder;
  final Set<String> completingManualIds;
  final int nowMinute;

  final bool filtersActive;
  final List<Assignment> catalogAssignments;
  final AssignmentDisplayIndex displayIndex;
  final List<Assignment> displayAssignments;
  final List<HomeCourseFilterOption> options;
  final List<Assignment> items;
  final bool selectedCourseIdle;
  final List<HomeTimelineItem> sortedTimelineItems;
  final List<DailyPlanItem> plans;
  final int completedPlanCount;
  final Set<String> plannedIds;
  final HomeDueSummary dueSummary;
  final HomeUpcomingExam? upcomingExam;
  final bool hasManualItems;
  final int followedCourses;
  final int activeAgenda;
  final Object campusKey;

  bool matches({
    required AssignmentStore store,
    required List<Assignment> homeCatalog,
    required Object localRecordGroups,
    required Object termCatalog,
    required List<CourseRef> courses,
    required Set<String> unfollowedCourseKeys,
    required String query,
    required AssignmentTypeFilter typeFilter,
    required AssignmentDeadlineFilter deadlineFilter,
    required String? courseKey,
    required HomeSortOrder sortOrder,
    required Set<String> completingManualIds,
    required int nowMinute,
    required Object campusKey,
  }) =>
      identical(this.store, store) &&
      accountEpoch == store.accountEpoch &&
      isAuthenticated == store.isAuthenticated &&
      identical(this.homeCatalog, homeCatalog) &&
      identical(this.localRecordGroups, localRecordGroups) &&
      identical(this.termCatalog, termCatalog) &&
      identical(coursework, store.courseworkState) &&
      identical(notebook, store.notebook) &&
      identical(personal, store.personal) &&
      this.query == query &&
      this.typeFilter == typeFilter &&
      this.deadlineFilter == deadlineFilter &&
      this.courseKey == courseKey &&
      this.sortOrder == sortOrder &&
      this.nowMinute == nowMinute &&
      this.campusKey == campusKey &&
      setEquals(this.completingManualIds, completingManualIds) &&
      listEquals(this.courses, courses) &&
      setEquals(this.unfollowedCourseKeys, unfollowedCourseKeys);
}

_HomeProjectionCacheEntry? _homeProjectionCache;

@visibleForTesting
void clearHomeProjectionCacheForTesting() {
  _homeProjectionCache = null;
}

HomeViewData prepareHomeViewData({
  required AssignmentStore store,
  required DateTime now,
  required bool busy,
  required bool recoveryActive,
  bool Function(Assignment assignment)? recoveryMatches,
  required String? courseKey,
  required String query,
  required AssignmentDeadlineFilter deadlineFilter,
  required AssignmentTypeFilter typeFilter,
  required HomeSortOrder sortOrder,
  required Set<String> completingManualIds,
  CampusStore? campusStore,
}) {
  final bool filtersActive;
  final LocalCourseworkState coursework;
  final List<Assignment> catalogAssignments;
  final AssignmentDisplayIndex displayIndex;
  final List<Assignment> displayAssignments;
  final List<HomeCourseFilterOption> options;
  final List<Assignment> items;
  final bool selectedCourseIdle;
  final List<HomeTimelineItem> sortedTimelineItems;
  final List<DailyPlanItem> plans;
  final int completedPlanCount;
  final Set<String> plannedIds;
  final HomeDueSummary dueSummary;
  final HomeUpcomingExam? upcomingExam;
  final bool hasManualItems;
  final int followedCourses;
  final int activeAgenda;

  final homeCatalog = store.homeCatalogAssignments;
  final campusKey = (
    campusStore,
    campusStore?.campusBindingEpoch,
    campusStore?.campusRevision
  );
  final campusEntries = recoveryActive
      ? const <CampusEntry>[]
      : campusStore?.events ?? const <CampusEntry>[];
  final localRecordGroups = store.localRecordGroups;
  final termCatalog = store.termCatalog;
  final courses = store.courses;
  final unfollowedCourseKeys = <String>{
    for (final course in courses)
      if (!store.follows(course.key)) course.key,
  };
  final nowMinute = now.millisecondsSinceEpoch ~/ 60000;
  final cached = _homeProjectionCache;
  if (!recoveryActive &&
      cached != null &&
      cached.matches(
        store: store,
        homeCatalog: homeCatalog,
        localRecordGroups: localRecordGroups,
        termCatalog: termCatalog,
        courses: courses,
        unfollowedCourseKeys: unfollowedCourseKeys,
        query: query,
        typeFilter: typeFilter,
        deadlineFilter: deadlineFilter,
        courseKey: courseKey,
        sortOrder: sortOrder,
        completingManualIds: completingManualIds,
        nowMinute: nowMinute,
        campusKey: campusKey,
      )) {
    filtersActive = cached.filtersActive;
    coursework = cached.coursework;
    catalogAssignments = cached.catalogAssignments;
    displayIndex = cached.displayIndex;
    displayAssignments = cached.displayAssignments;
    options = cached.options;
    items = cached.items;
    selectedCourseIdle = cached.selectedCourseIdle;
    sortedTimelineItems = cached.sortedTimelineItems;
    plans = cached.plans;
    completedPlanCount = cached.completedPlanCount;
    plannedIds = cached.plannedIds;
    dueSummary = cached.dueSummary;
    upcomingExam = cached.upcomingExam;
    hasManualItems = cached.hasManualItems;
    followedCourses = cached.followedCourses;
    activeAgenda = cached.activeAgenda;
  } else {
    filtersActive = query.trim().isNotEmpty ||
        typeFilter != AssignmentTypeFilter.all ||
        courseKey != null ||
        deadlineFilter != AssignmentDeadlineFilter.all;
    coursework = store.courseworkState;
    catalogAssignments = courseKey == null
        ? homeCatalog
        : store.homeCatalogAssignmentsWithSelectedCourse(courseKey);
    displayIndex = courseKey == null
        ? store.homeDisplayIndex
        : AssignmentDisplayIndex.from(catalogAssignments);
    displayAssignments = AssignmentQuery.currentDisplay(
      catalogAssignments,
      now,
      index: displayIndex,
      coursework: coursework,
    );
    options = computeHomeCoursePickerProjection(
      store: store,
      now: now,
      selectedCourseKey: courseKey,
      fallbackDisplayIndex: displayIndex,
    ).options;
    items = !recoveryActive
        ? AssignmentQuery.filterHome(
            catalogAssignments,
            query: query,
            courseKey: courseKey,
            deadline: deadlineFilter,
            type: typeFilter,
            includeHistorical: false,
            index: displayIndex,
            now: now,
            coursework: coursework,
          )
        : displayAssignments
            .where((assignment) => recoveryMatches?.call(assignment) ?? false)
            .toList();
    final selectedCourseName = courseKey == null
        ? null
        : options
            .where((option) => option.courseKey == courseKey)
            .firstOrNull
            ?.name;
    final manualItems = !recoveryActive
        ? HomeManualTimeline.filterManualEntries(
            store.isAuthenticated
                ? store.notebook.entries
                : const <ManualEntry>[],
            query: query,
            selectedCourseName: selectedCourseName,
            deadline: deadlineFilter,
            type: typeFilter,
            keepVisibleIds: completingManualIds,
            now: now,
          )
        : const <ManualEntry>[];
    hasManualItems = manualItems.isNotEmpty;
    selectedCourseIdle = !recoveryActive &&
        courseKey != null &&
        query.trim().isEmpty &&
        deadlineFilter == AssignmentDeadlineFilter.all &&
        typeFilter == AssignmentTypeFilter.all &&
        manualItems.isEmpty &&
        !displayAssignments.any((a) => a.courseKey == courseKey);
    sortedTimelineItems = HomeManualTimeline.mergeAndSort(
      assignments: items,
      manualEntries: manualItems,
      order: sortOrder,
      now: now,
      sourceRecords: catalogAssignments,
      displayIndex: displayIndex,
      prioritizeStartOnly: !recoveryActive,
      coursework: coursework,
      keepVisibleIds: completingManualIds,
      campusEvents: courseKey == null
          ? HomeManualTimeline.filterCampusEvents(
              campusEntries,
              now: now,
              query: query,
              deadline: deadlineFilter,
              type: typeFilter,
            )
          : const [],
    );
    final today = PersonalWorkspace.dayKey(now);
    plans = store.personal.plans.where((p) => p.day == today).toList();
    plannedIds = plans.map((p) => p.assignmentId).toSet();
    final planAssignmentsById = store.dailyPlanAssignmentLookup;
    completedPlanCount =
        AssignmentPersonalStateCoordinator.countCompletedDailyPlans(
      plans,
      assignmentsById: planAssignmentsById,
      isEffectivelyCompleted: store.isEffectivelyCompleted,
    );
    dueSummary = HomeDueSummary.from(
      catalogAssignments,
      now: now,
      index: displayIndex,
      coursework: coursework,
      manualEntries: store.isAuthenticated ? store.notebook.entries : const [],
      campusEntries: campusEntries,
    );
    upcomingExam = !recoveryActive
        ? HomeUpcomingExam.select(
            catalogAssignments,
            now: now,
            index: displayIndex,
            coursework: coursework,
            courseKey: courseKey,
          )
        : null;
    followedCourses = courses.length - unfollowedCourseKeys.length;
    activeAgenda = store.notebook.entries.where((e) => !e.done).length;
    if (!recoveryActive) {
      _homeProjectionCache = _HomeProjectionCacheEntry(
        store: store,
        accountEpoch: store.accountEpoch,
        isAuthenticated: store.isAuthenticated,
        homeCatalog: homeCatalog,
        localRecordGroups: localRecordGroups,
        termCatalog: termCatalog,
        coursework: coursework,
        notebook: store.notebook,
        personal: store.personal,
        courses: List<CourseRef>.of(courses),
        unfollowedCourseKeys: unfollowedCourseKeys,
        query: query,
        typeFilter: typeFilter,
        deadlineFilter: deadlineFilter,
        courseKey: courseKey,
        sortOrder: sortOrder,
        completingManualIds: Set<String>.of(completingManualIds),
        nowMinute: nowMinute,
        filtersActive: filtersActive,
        catalogAssignments: catalogAssignments,
        displayIndex: displayIndex,
        displayAssignments: displayAssignments,
        options: options,
        items: items,
        selectedCourseIdle: selectedCourseIdle,
        sortedTimelineItems: sortedTimelineItems,
        plans: plans,
        completedPlanCount: completedPlanCount,
        plannedIds: plannedIds,
        dueSummary: dueSummary,
        upcomingExam: upcomingExam,
        hasManualItems: hasManualItems,
        followedCourses: followedCourses,
        activeAgenda: activeAgenda,
        campusKey: campusKey,
      );
    }
  }
  final sync = HomeSyncPresentation.from(
    store.syncReport,
    loading: store.isLoading,
    hasCache: catalogAssignments.isNotEmpty || displayAssignments.isNotEmpty,
    hasPreviousData: store.hadCacheBeforeLastSync,
    now: now,
    successAt: store.lastSyncAt,
    serviceWarning: (store.hasNonQuietServiceWarning ||
            store.recoveryWarning != null ||
            store.operationError != null) &&
        store.syncReport.phase == SyncPhase.success,
    widgetWarning: store.serviceWarnings.any((w) => w.contains('小组件')) &&
        store.syncReport.phase == SyncPhase.success,
  );
  final showDueSummary = !recoveryActive &&
      (catalogAssignments.isNotEmpty ||
          displayAssignments.isNotEmpty ||
          campusEntries.isNotEmpty ||
          hasManualItems ||
          store.syncReport.phase == SyncPhase.success ||
          store.syncReport.lastDataSuccessAt != null ||
          store.lastSyncAt != null);
  final statusText = sync.gentle && sync.action == HomeSyncAction.retry
      ? '${sync.summary} · 重试'
      : sync.showCached
          ? '${sync.summary} · 显示上次记录'
          : sync.summary;
  final buddyMood = busy
      ? JournalPixelBuddyMood.syncing
      : dueSummary.dueToday > 0
          ? JournalPixelBuddyMood.dueToday
          : (showDueSummary &&
                  dueSummary.dueToday == 0 &&
                  (dueSummary.completedToday > 0 ||
                      sortedTimelineItems.isEmpty))
              ? JournalPixelBuddyMood.allClear
              : JournalPixelBuddyMood.idle;
  final homeSnapshot = _buildClawdSnapshot(
    store,
    now,
    displayAssignments,
    dueSummary,
    followedCourses,
    activeAgenda,
  );
  return HomeViewData(
    filtersActive: filtersActive,
    coursework: coursework,
    catalogAssignments: catalogAssignments,
    displayIndex: displayIndex,
    displayAssignments: displayAssignments,
    options: options,
    items: items,
    sortOrder: sortOrder,
    selectedCourseIdle: selectedCourseIdle,
    sortedTimelineItems: sortedTimelineItems,
    plans: plans,
    completedPlanCount: completedPlanCount,
    plannedIds: plannedIds,
    sync: sync,
    dueSummary: dueSummary,
    showDueSummary: showDueSummary,
    statusText: statusText,
    upcomingExam: upcomingExam,
    buddyMood: buddyMood,
    homeSnapshot: homeSnapshot,
  );
}

({JournalPixelBuddyMood mood, ClawdPageContextSnapshot snapshot})
    prepareHomeClawdState({
  required AssignmentStore store,
  required DateTime now,
  required bool isBusy,
  required String? courseKey,
  required String query,
  required AssignmentDeadlineFilter deadlineFilter,
  required AssignmentTypeFilter typeFilter,
  HomeSortOrder sortOrder = HomeSortOrder.deadlineAsc,
  required Set<String> completingManualIds,
  CampusStore? campusStore,
}) {
  final data = prepareHomeViewData(
    store: store,
    now: now,
    busy: isBusy,
    recoveryActive: false,
    courseKey: courseKey,
    query: query,
    deadlineFilter: deadlineFilter,
    typeFilter: typeFilter,
    sortOrder: sortOrder,
    completingManualIds: completingManualIds,
    campusStore: campusStore,
  );
  return (mood: data.buddyMood, snapshot: data.homeSnapshot);
}

ClawdPageContextSnapshot _buildClawdSnapshot(
  AssignmentStore store,
  DateTime now,
  List<Assignment> assignments,
  HomeDueSummary dueSummary,
  int followedCourses,
  int activeAgenda,
) {
  Assignment? urgent;
  DateTime? earliest;
  final horizon = now.add(const Duration(hours: 2));
  for (final row in assignments) {
    if (row.isExam && (!row.timelineTrusted || row.exam!.noticeOnly)) continue;
    final at =
        row.isExam ? row.exam!.startAt : store.effectiveDeadlineFor(row)?.at;
    if (at != null &&
        at.isAfter(now) &&
        !at.isAfter(horizon) &&
        (earliest == null || at.isBefore(earliest))) {
      earliest = at;
      urgent = row;
    }
  }
  final day = PersonalWorkspace.dayKey(now);
  final plans = store.personal.plans.where((plan) => plan.day == day).toList();
  final planDone = plans.isEmpty
      ? 0
      : AssignmentPersonalStateCoordinator.countCompletedDailyPlans(
          plans,
          assignmentsById: store.dailyPlanAssignmentLookup,
          isEffectivelyCompleted: store.isEffectivelyCompleted,
        );
  return ClawdPageContextSnapshot(
    tab: ClawdPrimaryTab.home,
    dueToday: dueSummary.dueToday,
    dueIn3Days: dueSummary.dueIn3Days,
    completedToday: dueSummary.completedToday,
    followedCourseCount: followedCourses,
    activeAgendaCount: activeAgenda,
    urgentAssignmentId: urgent?.id,
    urgentIsExam: urgent?.isExam ?? false,
    todayPlanCount: plans.length,
    todayPlanDone: planDone,
  );
}

/// Process-wide expanded state of the home overdue group, scoped per store
/// instance and [AssignmentStore.accountEpoch].
///
/// Lives outside the widget tree on purpose: the group is a lazy list item
/// that is disposed whenever it scrolls away or a tab/filter hides overdue
/// rows, and the user's choice must outlive that without being persisted,
/// while automatically resetting to collapsed on account epoch changes.
Expando<ValueNotifier<int?>> _overdueExpandedEpochByStore =
    Expando<ValueNotifier<int?>>('homeOverdueExpandedEpoch');

ValueNotifier<int?> _overdueExpandedNotifierFor(AssignmentStore store) =>
    _overdueExpandedEpochByStore[store] ??= ValueNotifier<int?>(null);

/// Resets [HomeTimelineList]'s overdue group to its default collapsed state.
@visibleForTesting
void resetHomeOverdueGroupExpandedForTesting() {
  _overdueExpandedEpochByStore =
      Expando<ValueNotifier<int?>>('homeOverdueExpandedEpoch');
}

class HomeTimelineList extends StatelessWidget {
  const HomeTimelineList({
    super.key,
    required this.scrollController,
    required this.store,
    required this.now,
    required this.recoveryQueryParameter,
    required this.recoveryQueryValue,
    required this.headerBlock,
    this.topPadding = 14.0,
    required this.catalogAssignments,
    required this.displayAssignments,
    required this.displayIndex,
    required this.coursework,
    required this.courseOptions,
    required this.sortedTimelineItems,
    required this.plannedIds,
    required this.openingAssignments,
    required this.pinPulseByKey,
    required this.completingPinnedKeyById,
    required this.completingPinnedSnapshot,
    required this.manualActions,
    required this.courseKey,
    required this.typeFilter,
    this.sortOrder = HomeSortOrder.deadlineAsc,
    required this.filtersActive,
    required this.selectedCourseIdle,
    required this.busy,
    required this.onClearCourseFilter,
    required this.onClearAllFilters,
    required this.onOpenAssignment,
    required this.onToggleTodayPlan,
    required this.onTogglePin,
    required this.onOpenContextMenu,
    this.onPullRefresh,
    this.onRefresh,
    this.campusSlot,
  });

  final ScrollController scrollController;
  final AssignmentStore store;
  final DateTime now;
  final String recoveryQueryParameter;
  final String? recoveryQueryValue;
  final Widget headerBlock;
  final Widget? campusSlot;
  final VoidCallback? onRefresh;
  final double topPadding;
  final List<Assignment> catalogAssignments;
  final List<Assignment> displayAssignments;
  final AssignmentDisplayIndex displayIndex;
  final LocalCourseworkState coursework;
  final List<HomeCourseFilterOption> courseOptions;
  final List<HomeTimelineItem> sortedTimelineItems;
  final Set<String> plannedIds;
  final Set<String> openingAssignments;
  final Map<String, int> pinPulseByKey;
  final Map<String, String> completingPinnedKeyById;
  final PinnedAssignments? completingPinnedSnapshot;
  final HomeManualActions manualActions;
  final String? courseKey;
  final AssignmentTypeFilter typeFilter;
  final HomeSortOrder sortOrder;
  final bool filtersActive;
  final bool selectedCourseIdle;
  final bool busy;
  final VoidCallback onClearCourseFilter;
  final VoidCallback onClearAllFilters;
  final ValueChanged<String> onOpenAssignment;
  final Future<void> Function(Assignment) onToggleTodayPlan;
  final Future<void> Function(Assignment) onTogglePin;
  final Future<void> Function(
    BuildContext itemContext,
    Assignment assignment,
    Widget previewCard, {
    required bool inTodayPlan,
    bool pinned,
    List<String> pinnedVisibleKeys,
  }) onOpenContextMenu;
  final Future<void> Function()? onPullRefresh;

  @override
  Widget build(BuildContext context) {
    final journal = Journal.of(context);
    final isRecovery = recoveryQueryValue != null;
    final compactDensity = store.display.compact;

    Widget buildCard(
      Assignment a, {
      bool pinned = false,
      bool preview = false,
      bool previewOnly = false,
      Widget? dragHandle,
      VoidCallback? onLongPress,
    }) =>
        AssignmentCard(
          key: preview ? null : ValueKey('assignment-${a.id}'),
          assignment: a,
          examSources: catalogAssignments,
          displayIndex: displayIndex,
          courseworkEntry: store.courseworkEntryFor(a),
          now: now,
          showFullDeadline:
              pinned || isRecovery || sortOrder == HomeSortOrder.courseName,
          showDivider: false,
          enableTapFeedback: false,
          inPinnedSection: pinned,
          homeTimelineBar: true,
          dragHandle: preview ? null : dragHandle,
          compact: compactDensity,
          countdown: store.display.countdown,
          deadlinePending: preview ? false : store.isHomeDeadlinePending(a.id),
          hasDeadlineAlert:
              preview ? false : store.activeDeadlineAlertFor(a) != null,
          previewOnly: preview ? false : previewOnly,
          previewSaving: !preview &&
              store.homeSyncProgress?.stage == AssignmentSyncStage.saving,
          contentPadding: const EdgeInsets.symmetric(horizontal: 14),
          onOpenAssignment: preview || AssignmentWebLink.validatedUrl(a) == null
              ? null
              : () => onOpenAssignment(a.id),
          opening: !preview && openingAssignments.contains(a.id),
          onLongPress: preview ? null : onLongPress,
          onTap: preview
              ? () {}
              : () {
                  InteractionFeedback.trigger(store.display);
                  final path = '/assignments/${Uri.encodeComponent(a.id)}';
                  final scope = !isRecovery
                      ? ''
                      : '?$recoveryQueryParameter=$recoveryQueryValue';
                  context.push('$path$scope');
                },
        );

    Widget card(
      Assignment a, {
      bool pinned = false,
      Widget? dragHandle,
      List<String> pinnedVisibleKeys = const [],
    }) {
      final previewOnly = store.isHomeAssignmentPreviewOnly(a.id);
      if (previewOnly) {
        return buildCard(a, pinned: pinned, previewOnly: true);
      }
      final inTodayPlan = plannedIds.contains(a.id);
      final canPin = store.canTogglePin(a);
      final isPinned = store.isPinned(a);
      final pinKey = AssignmentStore.pinKeyOf(a);
      return Builder(
        key: ValueKey('home-timeline-item-$pinKey'),
        builder: (itemContext) {
          final interactiveCard = buildCard(
            a,
            pinned: pinned,
            dragHandle: dragHandle,
            onLongPress: () => onOpenContextMenu(
              itemContext,
              a,
              buildCard(a, pinned: pinned, preview: true),
              inTodayPlan: inTodayPlan,
              pinned: pinned,
              pinnedVisibleKeys: pinnedVisibleKeys,
            ),
          );

          return JournalMicroBounce(
            key: ValueKey('home-micro-bounce-$pinKey'),
            pulse: pinPulseByKey[pinKey] ?? 0,
            child: JournalSwipeTile(
              key: ValueKey('swipe-${a.id}'),
              displayPrefs: store.display,
              rightAction: store.isEffectivelyCompleted(a)
                  ? null
                  : JournalSwipeAction(
                      label: inTodayPlan ? '移出计划' : '今日计划',
                      icon: inTodayPlan
                          ? Icons.playlist_remove_rounded
                          : Icons.playlist_add_check_rounded,
                      color: journal.accent,
                      backgroundColor: journal.sage,
                      onTrigger: () => unawaited(onToggleTodayPlan(a)),
                    ),
              leftAction: !canPin
                  ? null
                  : JournalSwipeAction(
                      label: isPinned ? '取消置顶' : '置顶',
                      icon: isPinned
                          ? Icons.push_pin_rounded
                          : Icons.push_pin_outlined,
                      color: journal.ink,
                      backgroundColor: journal.parchment,
                      onTrigger: () => unawaited(onTogglePin(a)),
                    ),
              child: interactiveCard,
            ),
          );
        },
      );
    }

    Widget timelineCard(
      HomeTimelineItem item, {
      bool pinned = false,
      Widget? dragHandle,
      List<String> pinnedVisibleKeys = const [],
    }) {
      if (item.manual case final entry?) {
        return buildHomeManualTile(
          store: store,
          now: now,
          entry: entry,
          actions: manualActions,
          pinned: pinned,
          showFullDeadline:
              pinned || isRecovery || sortOrder == HomeSortOrder.courseName,
          dragHandle: dragHandle,
          pinnedVisibleKeys: pinnedVisibleKeys,
          bouncePulse: pinPulseByKey[item.pinKey] ?? 0,
        );
      }
      if (item.assignment case final assignment?) {
        return card(assignment,
            pinned: pinned,
            dragHandle: dragHandle,
            pinnedVisibleKeys: pinnedVisibleKeys);
      }
      final event = item.campus!;
      final payload = event.deepLinkId!;
      final location = AppDeepLinks.campusNotificationLocation(payload,
          contains: (_) => true);
      final instant = event.alertAt;
      return CampusAgendaTile(
        key: ValueKey(payload),
        event: event,
        now: now,
        compact: compactDensity,
        icon: event.eventKind == CampusEventKind.mooc
            ? Icons.school_rounded
            : Icons.event_rounded,
        timeRail: instant == null
            ? null
            : DateFormat('HH:mm').format(AssignmentQuery.beijing(instant)),
        railWidth: instant == null
            ? null
            : AssignmentCard.measureRailWidth(
                context,
                inPinnedSection: false,
                showCountdown: store.display.countdown,
              ),
        subtitle: [
          event.eventKind!.label,
          if (event.subtitle.isNotEmpty) event.subtitle,
        ].join(' · '),
        onTap: location == null ? null : () => context.push(location),
      );
    }

    final largeText = JournalLayout.isLargeText(context);
    final baseRailWidth = AssignmentCard.measureRailWidth(
      context,
      inPinnedSection: false,
      showCountdown: store.display.countdown,
    );
    final dynamicDividerIndent = largeText ? 14.0 : 14.0 + baseRailWidth + 10.0;
    final pinnedBaseWidth = AssignmentCard.measureRailWidth(
      context,
      inPinnedSection: true,
      showCountdown: false,
    );
    final pinnedDividerIndent =
        largeText ? 14.0 : 14.0 + pinnedBaseWidth + 10.0;

    Widget buildEmptyState() {
      if (isRecovery) {
        return const HomeEmptyStateCard(
          icon: Icons.event_available_rounded,
          message: '当前范围没有课业',
        );
      }
      if (selectedCourseIdle) {
        final courseName = store.courses
                .where((course) => course.key == courseKey)
                .firstOrNull
                ?.name ??
            courseOptions
                .where((option) => option.courseKey == courseKey)
                .firstOrNull
                ?.name;
        return HomeEmptyStateCard(
          icon: Icons.event_note_rounded,
          message: '这门课暂无作业和考试',
          actions: [
            JournalPrimaryButton(
              key: const ValueKey('home-course-empty-add'),
              expanded: false,
              label: '为这门课添加待办',
              onPressed: () => manualActions.openEditor(
                context,
                initialCourse: courseName,
              ),
            ),
            JournalSecondaryButton(
              expanded: false,
              label: '查看全部课程',
              onPressed: onClearCourseFilter,
            ),
          ],
        );
      }
      if (filtersActive &&
          (displayAssignments.isNotEmpty ||
              store.assignments.isNotEmpty ||
              (store.isAuthenticated &&
                  store.notebook.entries.any((entry) => !entry.done)))) {
        return HomeEmptyStateCard(
          icon: Icons.filter_alt_off_rounded,
          message: '没有符合搜索、类型或期限条件的记录',
          actions: [
            JournalPrimaryButton(
              expanded: false,
              label: '清除搜索与筛选条件',
              onPressed: onClearAllFilters,
            ),
          ],
        );
      }
      if (store.assignments.isNotEmpty) {
        return HomeEmptyStateCard(
          icon: Icons.inventory_2_rounded,
          message: '本机有已完成、已结束、已隐藏、未关注、历史课堂练习或非课业来源的记录，可在本地记录查看。',
          actions: [
            JournalPrimaryButton(
              expanded: false,
              label: '查看全部本地记录',
              onPressed: () => context.push('/records'),
            ),
            JournalSecondaryButton(
              expanded: false,
              label: '管理课程',
              onPressed: () => context.push('/courses'),
            ),
            JournalSecondaryButton(
              expanded: false,
              label: '添加课业或待办',
              onPressed: () => manualActions.openEditor(
                context,
                initialKind: typeFilter == AssignmentTypeFilter.exam
                    ? ManualEntry.kindExam
                    : ManualEntry.kindTodo,
              ),
            ),
          ],
        );
      }
      final VoidCallback? refreshAction =
          onRefresh ?? (onPullRefresh != null ? () => onPullRefresh!() : null);
      return HomeEmptyStateCard(
        icon: busy
            ? Icons.hourglass_top_rounded
            : store.syncReport.phase == SyncPhase.success
                ? Icons.task_alt_rounded
                : Icons.menu_book_rounded,
        message: store.isLoading || store.syncReport.phase == SyncPhase.running
            ? '正在读取课程与作业，请稍候。'
            : store.syncReport.phase == SyncPhase.success
                ? '暂无待办，已读取的作业、任务与考试会显示在这里。'
                : store.syncReport.phase == SyncPhase.failed
                    ? '本次尚未取得作业，请刷新后继续。'
                    : '刷新后即可开始整理这本课业手记。',
        actions: [
          if (!busy &&
              store.syncReport.phase != SyncPhase.running &&
              store.syncReport.phase != SyncPhase.success &&
              refreshAction != null)
            JournalPrimaryButton(
              expanded: false,
              label: '立即刷新',
              onPressed: refreshAction,
            ),
          JournalSecondaryButton(
            expanded: false,
            label: '添加课业或待办',
            onPressed: () => manualActions.openEditor(
              context,
              initialKind: typeFilter == AssignmentTypeFilter.exam
                  ? ManualEntry.kindExam
                  : ManualEntry.kindTodo,
            ),
          ),
        ],
      );
    }

    final completingPinnedKeys = completingPinnedKeyById.values.toSet();
    final datedSections = sortedTimelineItems.isEmpty
        ? const <HomeTimelineSection>[]
        : buildHomeTimelineSections(
            list: sortedTimelineItems,
            now: now,
            store: store,
            recovery: isRecovery,
            coursework: coursework,
            examSources: catalogAssignments,
            displayIndex: displayIndex,
            keepPinnedKeys: completingPinnedKeys,
            completingPinnedSnapshot: completingPinnedSnapshot,
          );
    final grouping = groupHomeOverdueSections(
      datedSections,
      // "期限=已逾期" keeps overdue rows flat under their own date headings.
      groupOverdue:
          store.homeFilters.deadline != AssignmentDeadlineFilter.overdue,
      recovery: isRecovery,
    );
    final timelineSections = grouping.sections;
    final overdueGroup = grouping.overdue;

    final bottomClearance =
        JournalLayout.floatingNavClearance(context) + (isRecovery ? 0.0 : 68.0);
    final expandedEpoch = _overdueExpandedNotifierFor(store);

    final list = LayoutBuilder(
      builder: (context, constraints) {
        final horizontal = math.max(16.0, (constraints.maxWidth - 720.0) / 2.0);
        Widget padSliver(Widget sliver) => SliverPadding(
              padding: EdgeInsets.symmetric(horizontal: horizontal),
              sliver: sliver,
            );

        Widget buildReorderablePinnedCard(HomeTimelineSection section) {
          final sectionItems = section.items;
          return JournalGroupedCard(
            emphasized: section.pinned,
            pinnedSpine: section.pinned,
            children: [
              Builder(
                builder: (context) {
                  final visualKeys = [
                    for (final item in sectionItems) item.pinKey,
                  ];
                  final activePinnedKeys = [
                    for (final key in visualKeys)
                      if (!completingPinnedKeys.contains(key)) key,
                  ];
                  final accountEpoch = store.accountEpoch;
                  return ReorderableListView.builder(
                    key: ValueKey((store, accountEpoch)),
                    shrinkWrap: true,
                    primary: false,
                    physics: const NeverScrollableScrollPhysics(),
                    buildDefaultDragHandles: false,
                    proxyDecorator: (child, index, animation) => Material(
                      color: journal.sheetElevated,
                      elevation: 4,
                      shadowColor: Colors.black.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(12),
                      clipBehavior: Clip.antiAlias,
                      child: CustomPaint(
                        painter: JournalCardAccentPainter(
                          spineColor: journal.cardEmphasisBar,
                        ),
                        child: child,
                      ),
                    ),
                    onReorderStart: (_) =>
                        JournalMotion.selectionTick(store.display),
                    onReorderItem: (oldIndex, newIndex) {
                      if (oldIndex == newIndex ||
                          store.accountEpoch != accountEpoch) {
                        return;
                      }
                      final nextVisualKeys = List<String>.of(visualKeys);
                      final moved = nextVisualKeys.removeAt(oldIndex);
                      nextVisualKeys.insert(newIndex, moved);
                      final nextActiveKeys = [
                        for (final key in nextVisualKeys)
                          if (!completingPinnedKeys.contains(key)) key,
                      ];
                      if (nextActiveKeys.length < 2) return;
                      unawaited(store.reorderPinned(nextActiveKeys));
                    },
                    itemCount: sectionItems.length,
                    itemBuilder: (context, itemIndex) {
                      final item = sectionItems[itemIndex];
                      final isCompletingItem =
                          completingPinnedKeys.contains(item.pinKey);
                      final activeIndex = activePinnedKeys.indexOf(item.pinKey);
                      final dragCustomActions =
                          <CustomSemanticsAction, VoidCallback>{
                        if (activeIndex > 0)
                          const CustomSemanticsAction(label: '置顶上移'): () {
                            if (store.accountEpoch != accountEpoch) return;
                            final next = List<String>.of(activePinnedKeys);
                            final moved = next.removeAt(activeIndex);
                            next.insert(activeIndex - 1, moved);
                            JournalMotion.selectionTick(store.display);
                            unawaited(store.reorderPinned(next));
                          },
                        if (activeIndex >= 0 &&
                            activeIndex < activePinnedKeys.length - 1)
                          const CustomSemanticsAction(label: '置顶下移'): () {
                            if (store.accountEpoch != accountEpoch) return;
                            final next = List<String>.of(activePinnedKeys);
                            final moved = next.removeAt(activeIndex);
                            next.insert(activeIndex + 1, moved);
                            JournalMotion.selectionTick(store.display);
                            unawaited(store.reorderPinned(next));
                          },
                      };
                      final dragHandle =
                          isCompletingItem || activePinnedKeys.length < 2
                              ? null
                              : Semantics(
                                  container: true,
                                  label: '拖动调整置顶顺序',
                                  hint: '上下拖动调整置顶卡片顺序',
                                  customSemanticsActions: dragCustomActions,
                                  excludeSemantics: true,
                                  child: ReorderableDragStartListener(
                                    key: ValueKey(
                                      'pinned-drag-handle-${item.pinKey}',
                                    ),
                                    index: itemIndex,
                                    child: Builder(
                                      builder: (handleContext) => Listener(
                                        behavior: HitTestBehavior.opaque,
                                        onPointerDown: (event) {
                                          JournalSwipeExclusionNotification(
                                            pointer: event.pointer,
                                            excluded: true,
                                          ).dispatch(handleContext);
                                        },
                                        onPointerUp: (event) {
                                          JournalSwipeExclusionNotification(
                                            pointer: event.pointer,
                                            excluded: false,
                                          ).dispatch(handleContext);
                                        },
                                        onPointerCancel: (event) {
                                          JournalSwipeExclusionNotification(
                                            pointer: event.pointer,
                                            excluded: false,
                                          ).dispatch(handleContext);
                                        },
                                        child: MouseRegion(
                                          cursor: SystemMouseCursors.grab,
                                          opaque: true,
                                          child: SizedBox(
                                            width: 48,
                                            height: 48,
                                            child: ColoredBox(
                                              color: Colors.transparent,
                                              child: Center(
                                                child: Icon(
                                                  Icons.drag_indicator_rounded,
                                                  size: 18,
                                                  color: journal.muted,
                                                ),
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                );
                      return Column(
                        key: ValueKey('pinned-reorder-${item.pinKey}'),
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          timelineCard(
                            item,
                            pinned: true,
                            dragHandle: dragHandle,
                            pinnedVisibleKeys: activePinnedKeys,
                          ),
                          if (itemIndex < sectionItems.length - 1)
                            Padding(
                              padding: EdgeInsets.only(
                                left: section.pinned
                                    ? pinnedDividerIndent
                                    : dynamicDividerIndent,
                              ),
                              child: Divider(
                                height: 1,
                                thickness: 0.8,
                                color: journal.rule,
                              ),
                            ),
                        ],
                      );
                    },
                  );
                },
              ),
            ],
          );
        }

        return ValueListenableBuilder<int?>(
          valueListenable: expandedEpoch,
          builder: (context, activeEpoch, _) {
            final overdueExpanded =
                overdueGroup != null && activeEpoch == store.accountEpoch;
            return CustomScrollView(
              controller: scrollController,
              physics: const AlwaysScrollableScrollPhysics(),
              key: PageStorageKey(
                !isRecovery ? 'home-list' : 'home-recovery-$recoveryQueryValue',
              ),
              slivers: [
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(
                    horizontal,
                    topPadding,
                    horizontal,
                    0,
                  ),
                  sliver: SliverToBoxAdapter(
                    child: campusSlot == null
                        ? headerBlock
                        : Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              headerBlock,
                              campusSlot!,
                            ],
                          ),
                  ),
                ),
                if (timelineSections.isEmpty && overdueGroup == null)
                  padSliver(SliverToBoxAdapter(child: buildEmptyState()))
                else ...[
                  for (var sectionIndex = 0;
                      sectionIndex < timelineSections.length;
                      sectionIndex++)
                    ...() {
                      final section = timelineSections[sectionIndex];
                      final sectionItems = section.items;
                      final useReorderablePinned = section.pinned &&
                          (sectionItems.length >= 2 ||
                              (completingPinnedKeys.isNotEmpty &&
                                  (completingPinnedSnapshot?.keys.length ??
                                          0) >=
                                      2));
                      return <Widget>[
                        if (section.heading != null)
                          padSliver(
                            SliverToBoxAdapter(
                              child: HomeDayHeading(
                                label: section.heading!,
                                top: compactDensity
                                    ? (sectionIndex == 0 ? 4 : 10)
                                    : (sectionIndex == 0 ? 8 : 18),
                                bottom: compactDensity ? 4 : 8,
                                tone: section.tone,
                                badge: section.badge,
                              ),
                            ),
                          ),
                        if (useReorderablePinned)
                          padSliver(
                            SliverToBoxAdapter(
                              child: buildReorderablePinnedCard(section),
                            ),
                          )
                        else
                          padSliver(
                            JournalSliverGroupedCard(
                              emphasized: section.pinned,
                              pinnedSpine: section.pinned,
                              dividerIndent: section.pinned
                                  ? pinnedDividerIndent
                                  : dynamicDividerIndent,
                              itemCount: sectionItems.length,
                              itemBuilder: (context, itemIndex) => timelineCard(
                                sectionItems[itemIndex],
                                pinned: section.pinned,
                              ),
                            ),
                          ),
                      ];
                    }(),
                  if (overdueGroup != null) ...[
                    padSliver(
                      SliverToBoxAdapter(
                        child: HomeOverdueGroupHeading(
                          count: overdueGroup.count,
                          expanded: overdueExpanded,
                          top: compactDensity
                              ? (timelineSections.isEmpty ? 4 : 10)
                              : (timelineSections.isEmpty ? 8 : 18),
                          onToggle: () {
                            final tapEpoch = store.accountEpoch;
                            expandedEpoch.value =
                                expandedEpoch.value == tapEpoch
                                    ? null
                                    : tapEpoch;
                          },
                        ),
                      ),
                    ),
                    if (overdueExpanded)
                      for (var sectionIndex = 0;
                          sectionIndex < overdueGroup.sections.length;
                          sectionIndex++)
                        ...() {
                          final section = overdueGroup.sections[sectionIndex];
                          return <Widget>[
                            if (section.heading != null)
                              padSliver(
                                SliverToBoxAdapter(
                                  child: HomeDayHeading(
                                    label: section.heading!,
                                    top: sectionIndex == 0
                                        ? 0
                                        : (compactDensity ? 10 : 18),
                                    bottom: compactDensity ? 4 : 8,
                                    tone: section.tone,
                                    badge: section.badge,
                                  ),
                                ),
                              ),
                            padSliver(
                              JournalSliverGroupedCard(
                                dividerIndent: dynamicDividerIndent,
                                itemCount: section.items.length,
                                itemBuilder: (context, itemIndex) =>
                                    timelineCard(section.items[itemIndex]),
                              ),
                            ),
                          ];
                        }(),
                  ],
                ],
                SliverPadding(
                  padding: EdgeInsets.only(bottom: bottomClearance),
                ),
              ],
            );
          },
        );
      },
    );
    final pullRefresh = onPullRefresh;
    if (pullRefresh == null) return list;
    return RefreshIndicator(
      color: journal.accent,
      backgroundColor: journal.sheet,
      onRefresh: pullRefresh,
      child: list,
    );
  }
}

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';

import '../app/journal.dart';
import '../app/journal_motion.dart';
import '../app/transient_feedback.dart';
import '../models/assignment.dart';
import '../models/cloud_sync_state.dart';
import '../models/assignment_sync_progress.dart';
import '../models/home_filters.dart';
import '../models/local_coursework_state.dart';
import '../models/personal_workspace.dart';
import '../models/pinned_assignments.dart';
import '../models/study_notebook.dart';
import '../models/sync_report.dart';
import '../services/assignment_query.dart';
import '../services/assignment_store.dart';
import '../services/campus_store.dart';
import '../services/assignment_web_link.dart';
import '../services/clawd_companion_controller.dart';
import '../services/external_link_service.dart';
import '../services/home_sync_presentation.dart';
import '../services/interaction_feedback_service.dart';
import '../services/todo_copy_formatter.dart';
import 'manual_entry_detail_screen.dart';
import 'manual_entry_editor_screen.dart';
import 'widgets/appearance_controls.dart';
import 'widgets/clawd_speech_bubble.dart';
import 'widgets/clawd_title_stage.dart';
import 'widgets/home_action_bar.dart';
import 'widgets/home_filter_sheet.dart';
import 'widgets/home_list_sections.dart';
import 'widgets/home_manual_actions.dart';
import 'widgets/home_timeline_list.dart';
import 'widgets/journal_buttons.dart';
import 'widgets/journal_context_menu.dart';
import 'widgets/journal_grouped_card.dart';
import 'widgets/journal_pixel_buddy.dart';
import 'widgets/journal_sliver_header.dart';

/// A calendar recovery view. It is carried in the route query, never in
/// [HomeFilters], so opening or leaving it cannot rewrite saved preferences.
enum AssignmentRecoveryScope {
  noDeadline('noDeadline', '无截止日期'),
  deadlinePending('deadlinePending', '截止时间未知'),
  examUnknown('examUnknown', '考试');

  const AssignmentRecoveryScope(this.queryValue, this.label);

  static const queryParameter = 'scope';

  final String queryValue;
  final String label;

  static AssignmentRecoveryScope? fromQueryValue(String? value) {
    for (final scope in values) {
      if (scope.queryValue == value) return scope;
    }
    return null;
  }

  static AssignmentRecoveryScope? of(BuildContext context) {
    if (GoRouter.maybeOf(context) == null) return null;
    try {
      return fromQueryValue(
        GoRouterState.of(context).uri.queryParameters[queryParameter],
      );
    } on GoError {
      return null;
    }
  }

  /// Retained historical dates remain visible here even though the trusted
  /// calendar grid excludes them.
  bool matches(
    Assignment assignment,
    DateTime now, {
    LocalCourseworkState coursework = const LocalCourseworkState.empty(),
  }) {
    if (AssignmentQuery.isArchivedPastTerm(assignment, now)) return false;
    if (assignment.isExam) {
      return this == examUnknown &&
          !AssignmentQuery.isExamEnded(assignment, now) &&
          !assignment.isCompleted;
    }
    if (AssignmentQuery.isArchivedClassroomPractice(assignment, now)) {
      return false;
    }
    return switch (this) {
      noDeadline => AssignmentQuery.timelineBucketAt(assignment, now,
              coursework: coursework) ==
          AssignmentDeadlineBucket.confirmedNoDeadline,
      examUnknown => false,
      deadlinePending => AssignmentQuery.timelineBucketAt(assignment, now,
              coursework: coursework) ==
          AssignmentDeadlineBucket.unconfirmed,
    };
  }
}

enum _HomeBubbleMode { none, tucked, sideways, sliver }

@immutable
class _HomeSpeechSlot {
  const _HomeSpeechSlot({
    required this.rowLeft,
    required this.rowRight,
    required this.rowTop,
    required this.rowBottom,
    this.statusControlRight,
    this.summaryLeft,
    this.summaryTop,
    required this.summaryWrapped,
  });

  final double rowLeft;
  final double rowRight;
  final double rowTop;
  final double rowBottom;
  final double? statusControlRight;
  final double? summaryLeft;
  final double? summaryTop;
  final bool summaryWrapped;

  static bool _near(double? a, double? b) {
    if (a == null || b == null) return a == b;
    return (a - b).abs() <= 0.5;
  }

  @override
  bool operator ==(Object other) =>
      other is _HomeSpeechSlot &&
      _near(other.rowLeft, rowLeft) &&
      _near(other.rowRight, rowRight) &&
      _near(other.rowTop, rowTop) &&
      _near(other.rowBottom, rowBottom) &&
      _near(other.statusControlRight, statusControlRight) &&
      _near(other.summaryLeft, summaryLeft) &&
      _near(other.summaryTop, summaryTop) &&
      other.summaryWrapped == summaryWrapped;

  @override
  int get hashCode => Object.hash(
        rowLeft.round(),
        rowRight.round(),
        rowTop.round(),
        rowBottom.round(),
        statusControlRight?.round(),
        summaryLeft?.round(),
        summaryTop?.round(),
        summaryWrapped,
      );
}

@immutable
class _HomeBubblePlacement {
  const _HomeBubblePlacement.none()
      : mode = _HomeBubbleMode.none,
        anchorX = 0.0,
        anchorY = null,
        top = 0.0,
        minLeft = 0.0,
        safeRight = 0.0,
        minTop = null,
        maxBottom = null,
        maxWidth = 0.0,
        maxHeight = null,
        overlayOpacity = 0.0,
        coversStatusText = false;

  const _HomeBubblePlacement.sliver()
      : mode = _HomeBubbleMode.sliver,
        anchorX = 0.0,
        anchorY = null,
        top = 0.0,
        minLeft = 0.0,
        safeRight = 0.0,
        minTop = null,
        maxBottom = null,
        maxWidth = 0.0,
        maxHeight = null,
        overlayOpacity = 0.0,
        coversStatusText = false;

  const _HomeBubblePlacement.tucked({
    required this.anchorX,
    required this.top,
    required this.minLeft,
    required this.safeRight,
    required this.maxWidth,
    required this.maxHeight,
    required this.coversStatusText,
    required this.overlayOpacity,
  })  : mode = _HomeBubbleMode.tucked,
        anchorY = null,
        minTop = null,
        maxBottom = null;

  const _HomeBubblePlacement.sideways({
    required this.anchorX,
    required this.anchorY,
    required this.minLeft,
    required this.safeRight,
    required this.minTop,
    required this.maxBottom,
    required this.maxWidth,
    required this.maxHeight,
    required this.overlayOpacity,
  })  : mode = _HomeBubbleMode.sideways,
        top = 0.0,
        coversStatusText = false;

  final _HomeBubbleMode mode;
  final double anchorX;
  final double? anchorY;
  final double top;
  final double minLeft;
  final double safeRight;
  final double? minTop;
  final double? maxBottom;
  final double maxWidth;
  final double? maxHeight;
  final double overlayOpacity;
  final bool coversStatusText;
}

@immutable
class _HomeBubbleLayoutInputs {
  const _HomeBubbleLayoutInputs({
    required this.showPixelBuddy,
    required this.showSliverBuddy,
    required this.busy,
    required this.syncErrorOrPending,
    required this.statusTappable,
    required this.showDueSummary,
    required this.topPadding,
    required this.roofHeadroom,
    required this.buddySize,
    required this.screenWidth,
    required this.wrapped,
    required this.singleLineHeight,
    required this.minTwoLineBodyHeight,
  });

  final bool showPixelBuddy;
  final bool showSliverBuddy;
  final bool busy;
  final bool syncErrorOrPending;
  final bool statusTappable;
  final bool showDueSummary;
  final double topPadding;
  final double roofHeadroom;
  final double buddySize;
  final double screenWidth;
  final bool wrapped;
  final double singleLineHeight;
  final double minTwoLineBodyHeight;
}

class AssignmentListScreen extends StatefulWidget {
  const AssignmentListScreen(
      {super.key, required this.store, this.clock, this.campusStore});
  final AssignmentStore store;
  final CampusStore? campusStore;
  final DateTime Function()? clock;
  @override
  State<AssignmentListScreen> createState() => _AssignmentListScreenState();
}

class _AssignmentListScreenState extends State<AssignmentListScreen>
    with WidgetsBindingObserver {
  Timer? _clock;
  final _scrollController = ScrollController();
  final _homeStackKey = GlobalKey();
  final _syncStatusRowKey = GlobalKey();
  final _syncStatusControlKey = GlobalKey();
  final _dueSummaryKey = GlobalKey();
  final ValueNotifier<double> _scrollOffset = ValueNotifier<double>(0.0);
  final ValueNotifier<double> _bubbleScrollOffset = ValueNotifier<double>(0.0);
  final ValueNotifier<_HomeSpeechSlot?> _speechSlotAtZero =
      ValueNotifier<_HomeSpeechSlot?>(null);
  final ValueNotifier<bool> _coversStatusText = ValueNotifier<bool>(false);
  final ValueNotifier<ClawdStageAnchor> _stageAnchor =
      ValueNotifier<ClawdStageAnchor>(
    const ClawdStageAnchor(centerX: 140.0, bottomY: 42.0, safeWidth: 160.0),
  );
  ClawdCompanionController? _listenedClawdController;
  _HomeBubbleLayoutInputs? _latestBubbleInputs;
  final _feedback = TransientFeedbackController();
  final Map<String, int> _pinPulseByKey = <String, int>{};
  final Set<String> _completingManualIds = <String>{};
  final Map<String, Timer> _completingManualTimers = <String, Timer>{};
  final Map<String, String> _completingPinnedKeyById = <String, String>{};
  PinnedAssignments? _completingPinnedSnapshot;
  late int _feedbackEpoch;
  String? _feedbackAccount;
  HomeFilters? _preExamStripFilters;
  int? _preExamStripEpoch;
  HomeSortOrder? _pendingSortOrder;
  int? _pendingSortEpoch;
  int _pendingSortSeq = 0;
  ClawdCompanionController? _clawdController;
  ClawdCompanionController? _localClawdController;
  bool _appResumed = true;
  bool _tickerEnabled = true;
  bool _isCurrentRoute = true;
  bool _reducedMotion = false;
  (
    double?,
    String?,
    FontWeight?,
    double?,
    TextScaler,
    TextDirection
  )? _sliverTitleWidthKey;
  double? _sliverTitleWidth;

  double _measureSliverTitleWidth(BuildContext context, TextStyle style) {
    final textScaler = MediaQuery.textScalerOf(context);
    final textDirection = Directionality.of(context);
    final key = (
      style.fontSize,
      style.fontFamily,
      style.fontWeight,
      style.letterSpacing,
      textScaler,
      textDirection,
    );
    if (_sliverTitleWidthKey == key && _sliverTitleWidth != null) {
      return _sliverTitleWidth!;
    }
    final tp = TextPainter(
      text: TextSpan(text: '课业手记', style: style),
      textDirection: textDirection,
      textScaler: textScaler,
      maxLines: 1,
    )..layout();
    final width = tp.width;
    tp.dispose();
    _sliverTitleWidthKey = key;
    _sliverTitleWidth = width;
    return width;
  }

  bool get _isBusy =>
      _refreshing ||
      store.isLoading ||
      store.syncReport.phase == SyncPhase.running;

  bool get _hasStoreSyncErrorOrPending =>
      ClawdCompanionController.resolveHasBlockingSyncNotice(
        store,
        localBusy: _refreshing,
      );

  ClawdCompanionController _ensureClawdController() {
    if (_clawdController != null) return _clawdController!;
    return _localClawdController ??=
        ClawdCompanionController(clock: widget.clock);
  }

  ({JournalPixelBuddyMood mood, ClawdPageContextSnapshot snapshot})
      _buildHomeClawdState() => prepareHomeClawdState(
            store: store,
            now: widget.clock?.call() ?? DateTime.now(),
            isBusy: _isBusy,
            courseKey: _courseKey,
            query: _query,
            deadlineFilter: _deadlineFilter,
            typeFilter: _typeFilter,
            sortOrder: _sortOrder,
            completingManualIds: _completingManualIds,
            campusStore: widget.campusStore,
          );

  void _syncClawdEnvironment({bool notify = true}) {
    final controller = _clawdController;
    if (controller == null) return;
    final isSharedController = !identical(controller, _localClawdController);
    if (isSharedController && !_isCurrentRoute) return;
    final state = _buildHomeClawdState();
    controller.updateEnvironment(
      displayPrefs: store.display,
      appResumed: _appResumed,
      tickerEnabled: isSharedController ? null : _tickerEnabled,
      reducedMotion: _reducedMotion,
      isSyncing: _isBusy,
      hasSyncErrorOrPending: _hasStoreSyncErrorOrPending,
      mood: state.mood,
      snapshot: state.snapshot,
      notify: notify,
    );
  }

  bool _canCheerOnCurrentRoute(ClawdCompanionController controller) {
    if (identical(controller, _localClawdController)) return true;
    final routeCurrent = ModalRoute.of(context)?.isCurrent ?? _isCurrentRoute;
    return routeCurrent &&
        controller.onPrimaryTab &&
        controller.lastVisitedTab == ClawdPrimaryTab.home;
  }

  void _triggerBuddyCheer({bool withSound = false}) {
    if (!mounted || _reducedMotion) return;
    final controller = _ensureClawdController();
    if (_canCheerOnCurrentRoute(controller)) {
      controller.triggerCheer(withSound: withSound);
    }
  }

  void _clearCompletingManual({String? entryId, bool notify = false}) {
    if (entryId != null) {
      _completingManualTimers.remove(entryId)?.cancel();
      final removed = _completingManualIds.remove(entryId);
      _completingPinnedKeyById.remove(entryId);
      if (_completingPinnedKeyById.isEmpty) {
        _completingPinnedSnapshot = null;
      }
      if (removed && notify && mounted) {
        setState(() {});
      }
      return;
    }
    for (final timer in _completingManualTimers.values) {
      timer.cancel();
    }
    _completingManualTimers.clear();
    final hadAny = _completingManualIds.isNotEmpty;
    _completingManualIds.clear();
    _completingPinnedKeyById.clear();
    _completingPinnedSnapshot = null;
    if (hadAny && notify && mounted) {
      setState(() {});
    }
  }

  void _onManualCompletingStart(String entryId) {
    if (!mounted || JournalMotion.isReducedMotion(context)) return;
    _completingManualTimers.remove(entryId)?.cancel();
    final entry =
        store.notebook.entries.where((item) => item.id == entryId).firstOrNull;
    final wasPinned = entry != null && store.isManualPinned(entry);
    setState(() {
      _completingManualIds.add(entryId);
      if (wasPinned) {
        _completingPinnedKeyById[entryId] = entry.pinKey;
        _completingPinnedSnapshot ??= store.pinnedAssignments;
      }
    });
  }

  void _onManualCompletingCommit(String entryId) {
    if (!mounted) return;
    final controller = _ensureClawdController();
    if (_canCheerOnCurrentRoute(controller)) {
      controller.reportBusinessEvent(ClawdBusinessEvent.completed);
    }
    if (JournalMotion.isReducedMotion(context)) {
      _clearCompletingManual(entryId: entryId, notify: true);
      return;
    }
    _completingManualTimers.remove(entryId)?.cancel();
    setState(() {
      _completingManualIds.add(entryId);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_completingManualIds.contains(entryId)) return;
      _completingManualTimers.remove(entryId)?.cancel();
      _completingManualTimers[entryId] = Timer(
        const Duration(milliseconds: 220),
        () {
          _completingManualTimers.remove(entryId);
          if (!mounted) return;
          if (_completingManualIds.remove(entryId)) {
            _completingPinnedKeyById.remove(entryId);
            if (_completingPinnedKeyById.isEmpty) {
              _completingPinnedSnapshot = null;
            }
            setState(() {});
          }
        },
      );
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _onStoreChanged() {
    _checkFeedbackAccount();
    _syncClawdEnvironment();
  }

  void _checkFeedbackAccount() {
    if (_feedbackEpoch != store.accountEpoch ||
        _feedbackAccount != store.account) {
      _feedback.dismiss();
      _localClawdController?.resetForAccountChange();
      _clearCompletingManual();
      _pinPulseByKey.clear();
      _preExamStripFilters = null;
      _preExamStripEpoch = null;
      _feedbackEpoch = store.accountEpoch;
      _feedbackAccount = store.account;
    }
  }

  void _attachClawdController(ClawdCompanionController controller) {
    if (identical(_listenedClawdController, controller)) return;
    _listenedClawdController?.removeListener(_syncCoversStatusText);
    _listenedClawdController = controller;
    controller.addListener(_syncCoversStatusText);
  }

  void _syncCoversStatusText() {
    if (!mounted) return;
    final inputs = _latestBubbleInputs;
    final controller = _listenedClawdController ?? _clawdController;
    if (inputs == null || controller == null) {
      if (_coversStatusText.value) _coversStatusText.value = false;
      return;
    }
    final next = _resolveHomeBubblePlacement(
      inputs,
      controller: controller,
    ).coversStatusText;
    if (_coversStatusText.value != next) {
      _coversStatusText.value = next;
    }
  }

  void _onScroll() {
    if (!_scrollController.hasClients ||
        _scrollController.positions.length != 1) {
      return;
    }
    final raw = _scrollController.offset;
    var bubbleOffsetChanged = false;
    if ((raw - _bubbleScrollOffset.value).abs() >= 0.5 ||
        (raw == 0.0 && _bubbleScrollOffset.value != 0.0)) {
      _bubbleScrollOffset.value = raw;
      bubbleOffsetChanged = true;
    }
    final next = raw.clamp(0.0, 120.0);
    if ((next - _scrollOffset.value).abs() >= 1.5 ||
        (next == 0.0 && _scrollOffset.value != 0.0) ||
        (next == 120.0 && _scrollOffset.value != 120.0)) {
      _scrollOffset.value = next;
    }
    if (bubbleOffsetChanged &&
        (_listenedClawdController?.activeBubble != null ||
            _coversStatusText.value)) {
      _syncCoversStatusText();
    }
  }

  void _scheduleSyncStatusMeasure() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final statusBox =
          _syncStatusRowKey.currentContext?.findRenderObject() as RenderBox?;
      final stackBox =
          _homeStackKey.currentContext?.findRenderObject() as RenderBox?;
      if (statusBox == null ||
          !statusBox.hasSize ||
          stackBox == null ||
          !stackBox.hasSize) {
        return;
      }
      final scrollOffset = _scrollController.hasClients &&
              _scrollController.positions.length == 1
          ? _scrollController.offset
          : _bubbleScrollOffset.value;
      final rowTopLeft = statusBox.localToGlobal(
        Offset.zero,
        ancestor: stackBox,
      );
      final rowBottomRight = statusBox.localToGlobal(
        Offset(statusBox.size.width, statusBox.size.height),
        ancestor: stackBox,
      );
      double? statusControlRight;
      double? statusControlBottom;
      final statusControlBox = _syncStatusControlKey.currentContext
          ?.findRenderObject() as RenderBox?;
      if (statusControlBox != null && statusControlBox.hasSize) {
        final ctrlBottomRight = statusControlBox.localToGlobal(
          Offset(statusControlBox.size.width, statusControlBox.size.height),
          ancestor: stackBox,
        );
        statusControlRight = ctrlBottomRight.dx;
        statusControlBottom = ctrlBottomRight.dy + scrollOffset;
      }
      double? summaryLeft;
      double? summaryTop;
      final summaryBox =
          _dueSummaryKey.currentContext?.findRenderObject() as RenderBox?;
      if (summaryBox != null && summaryBox.hasSize) {
        final sumTopLeft = summaryBox.localToGlobal(
          Offset.zero,
          ancestor: stackBox,
        );
        summaryLeft = sumTopLeft.dx;
        summaryTop = sumTopLeft.dy + scrollOffset;
      }
      final summaryWrapped = summaryTop != null &&
          statusControlBottom != null &&
          summaryTop >= statusControlBottom - 2.0;
      final next = _HomeSpeechSlot(
        rowLeft: rowTopLeft.dx,
        rowRight: rowBottomRight.dx,
        rowTop: rowTopLeft.dy + scrollOffset,
        rowBottom: rowBottomRight.dy + scrollOffset,
        statusControlRight: statusControlRight,
        summaryLeft: summaryLeft,
        summaryTop: summaryTop,
        summaryWrapped: summaryWrapped,
      );
      if (_speechSlotAtZero.value != next) {
        _speechSlotAtZero.value = next;
      }
    });
  }

  @override
  void didUpdateWidget(covariant AssignmentListScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.store != store) {
      oldWidget.store.removeListener(_onStoreChanged);
      _feedback.dismiss();
      _localClawdController?.resetForAccountChange();
      _clearCompletingManual();
      _pinPulseByKey.clear();
      _preExamStripFilters = null;
      _preExamStripEpoch = null;
      _pendingSortOrder = null;
      _pendingSortEpoch = null;
      _pendingSortSeq++;
      _feedbackEpoch = store.accountEpoch;
      _feedbackAccount = store.account;
      store.addListener(_onStoreChanged);
      _syncClawdEnvironment();
    }
  }

  @override
  void initState() {
    super.initState();
    _appResumed =
        (WidgetsBinding.instance.lifecycleState ?? AppLifecycleState.resumed) ==
            AppLifecycleState.resumed;
    WidgetsBinding.instance.addObserver(this);
    _scrollController.addListener(_onScroll);
    _scrollOffset.addListener(_syncCoversStatusText);
    _stageAnchor.addListener(_syncCoversStatusText);
    _speechSlotAtZero.addListener(_syncCoversStatusText);
    _feedbackEpoch = store.accountEpoch;
    _feedbackAccount = store.account;
    store.addListener(_onStoreChanged);
    _clock = Timer.periodic(const Duration(minutes: 1), (_) {
      if (!mounted) return;
      _syncClawdEnvironment(notify: false);
      setState(() {});
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _isCurrentRoute = ModalRoute.of(context)?.isCurrent ?? true;
    _tickerEnabled = TickerMode.valuesOf(context).enabled;
    _reducedMotion = JournalMotion.isReducedMotion(context);
    final scoped = ClawdCompanionScope.maybeOf(context);
    if (scoped != null) {
      _clawdController = scoped;
    } else {
      _clawdController = _localClawdController ??=
          ClawdCompanionController(clock: widget.clock);
    }
    _attachClawdController(_clawdController!);
    if (_reducedMotion) {
      _clearCompletingManual();
    }
    _syncClawdEnvironment(notify: false);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _listenedClawdController?.removeListener(_syncCoversStatusText);
    _listenedClawdController = null;
    _scrollController.removeListener(_onScroll);
    _scrollOffset.removeListener(_syncCoversStatusText);
    _stageAnchor.removeListener(_syncCoversStatusText);
    _speechSlotAtZero.removeListener(_syncCoversStatusText);
    _scrollController.dispose();
    _scrollOffset.dispose();
    _bubbleScrollOffset.dispose();
    _speechSlotAtZero.dispose();
    _coversStatusText.dispose();
    _stageAnchor.dispose();
    _localClawdController?.dispose();
    _clearCompletingManual();
    store.removeListener(_onStoreChanged);
    _feedback.dispose();
    _clock?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final nextResumed = state == AppLifecycleState.resumed;
    if (_appResumed != nextResumed) {
      _appResumed = nextResumed;
      _syncClawdEnvironment();
    }
    if (nextResumed && mounted) setState(() {});
  }

  bool _refreshing = false;
  String? get _courseKey {
    final key = store.homeFilters.courseKey;
    if (key != null && store.termCatalog.isBlocked(key)) return null;
    return key;
  }

  String get _query => store.homeFilters.query;
  AssignmentDeadlineFilter get _deadlineFilter => store.homeFilters.deadline;
  HomeSortOrder get _sortOrder =>
      normalizedHomeSort(store.homeFilters.sortOrder);
  HomeSortOrder _effectiveSortOrder(int epoch) =>
      (_pendingSortEpoch == epoch && _pendingSortOrder != null)
          ? _pendingSortOrder!
          : _sortOrder;
  AssignmentTypeFilter get _typeFilter =>
      normalizedHomeType(store.homeFilters.type);
  final _openingAssignments = <String>{};
  AssignmentStore get store => widget.store;

  Future<void> openAssignment(String id) async {
    if (_openingAssignments.contains(id)) return;
    final assignment = store.findAssignment(id);
    final url =
        assignment == null ? null : AssignmentWebLink.validatedUrl(assignment);
    if (url == null) {
      feedback('作业链接暂不可用，请刷新作业信息');
      return;
    }
    setState(() => _openingAssignments.add(id));
    store.beginAssignmentVisit(id);
    final target = await ExternalLinkService().openAssignment(url);
    if (target == AssignmentLaunchTarget.unavailable) {
      store.cancelAssignmentVisit(id);
    }
    if (!mounted) return;
    setState(() => _openingAssignments.remove(id));
    feedback(target.message);
  }

  void feedback(String message,
      {bool details = false, VoidCallback? action, String? actionLabel}) {
    if (!mounted) return;
    final journal = Journal.of(context);
    final effectiveAction = action ??
        (details
            ? () {
                _feedback.dismiss();
                if (mounted) context.push('/sync?expand=issues');
              }
            : null);
    final effectiveLabel = actionLabel ?? (details ? '查看详情' : null);
    final hasFab = AssignmentRecoveryScope.of(context) == null;
    _feedback.show(
      context,
      SnackBar(
        behavior: SnackBarBehavior.floating,
        margin: hasFab ? const EdgeInsets.fromLTRB(16, 5, 16, 74) : null,
        backgroundColor: journal.ink,
        content: Text(
          message,
          style: journal.metadata.copyWith(color: journal.onInvertedSurface),
        ),
        action: effectiveAction != null && effectiveLabel != null
            ? SnackBarAction(
                label: effectiveLabel,
                onPressed: effectiveAction,
              )
            : null,
      ),
    );
  }

  void _triggerCardPulse(String pinKey) {
    if (!mounted || JournalMotion.isReducedMotion(context)) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || JournalMotion.isReducedMotion(context)) return;
      setState(() {
        _pinPulseByKey[pinKey] = (_pinPulseByKey[pinKey] ?? 0) + 1;
      });
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  Future<void> _togglePin(Assignment assignment) async {
    if (!store.canTogglePin(assignment)) return;
    final epoch = store.accountEpoch;
    final pinned = !store.isPinned(assignment);
    final ok = await store.togglePin(assignment);
    if (!mounted || !ok || store.isPinned(assignment) != pinned) return;
    JournalMotion.pin(store.display, pinned: pinned);
    _triggerCardPulse(AssignmentStore.pinKeyOf(assignment));
    if (pinned) {
      _triggerBuddyCheer();
    }
    feedback(
      pinned ? '已置顶' : '已取消置顶',
      actionLabel: '撤销',
      action: () {
        unawaited(() async {
          if (store.accountEpoch != epoch ||
              !store.canTogglePin(assignment) ||
              store.isPinned(assignment) != pinned) {
            return;
          }
          final undone = await store.togglePin(assignment);
          if (!mounted || store.accountEpoch != epoch) return;
          if (!undone) {
            feedback(store.operationError ?? '撤销失败，请稍后重试');
            return;
          }
          JournalMotion.pin(store.display, pinned: !pinned);
          _triggerCardPulse(AssignmentStore.pinKeyOf(assignment));
        }());
      },
    );
  }

  late final HomeManualActions _manualActions = HomeManualActions(
    store: store,
    feedback: (message, {action, actionLabel}) =>
        feedback(message, action: action, actionLabel: actionLabel),
    isMounted: () => mounted,
    onBouncePulse: _triggerCardPulse,
    onPinAdded: _triggerBuddyCheer,
    onCompletingStart: _onManualCompletingStart,
    onCompletingCommit: _onManualCompletingCommit,
    onCompletingCancel: (id) =>
        _clearCompletingManual(entryId: id, notify: true),
    fallbackDetailBuilder: (entryId) => ManualEntryDetailScreen(
      store: store,
      entryId: entryId,
    ),
    fallbackEditorBuilder: ({entry, initialCourse, initialKind}) =>
        ManualEntryEditor(
      store: store,
      entry: entry,
      initialCourse: initialCourse,
      initialKind: initialKind,
      routeScope: '/assignments',
    ),
  );

  Future<void> _toggleTodayPlan(Assignment assignment) async {
    final epoch = store.accountEpoch;
    final day =
        PersonalWorkspace.dayKey(widget.clock?.call() ?? DateTime.now());
    final existing = store.personal.plans
        .where((p) => p.day == day && p.assignmentId == assignment.id)
        .firstOrNull;
    final adding = existing == null;
    final ok = await store.savePersonal(
      (w) => w.withPlans(
        adding
            ? [
                ...w.plans.where(
                    (p) => p.day != day || p.assignmentId != assignment.id),
                DailyPlanItem(assignment.id, day, 30, done: false),
              ]
            : w.plans
                .where((p) => p.day != day || p.assignmentId != assignment.id)
                .toList(),
      ),
      epoch,
    );
    if (!mounted || !ok) return;
    if (adding) {
      JournalMotion.complete(store.display);
      feedback(
        '已加入今日计划（30 分钟）',
        actionLabel: '改时长',
        action: () {
          _feedback.dismiss();
          if (mounted) context.push('/plan');
        },
      );
    } else {
      JournalMotion.tap(store.display);
      final removedPlan = existing;
      feedback(
        '已移出今日计划',
        actionLabel: '撤销',
        action: () {
          unawaited(() async {
            if (store.accountEpoch != epoch) return;
            final undone = await store.savePersonal(
              (w) => w.withPlans([
                ...w.plans.where(
                    (p) => p.day != day || p.assignmentId != assignment.id),
                removedPlan,
              ]),
              epoch,
            );
            if (!mounted || store.accountEpoch != epoch) return;
            if (!undone) {
              feedback(store.operationError ?? '撤销失败，请稍后重试');
            }
          }());
        },
      );
    }
  }

  Future<void> _copyLinkWithConfirm(Assignment assignment) async {
    final url = AssignmentWebLink.validatedUrl(assignment);
    if (url == null) {
      feedback('当前链接暂不可用，请刷新后再试');
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('复制${assignment.isExam ? "考试" : "作业"}链接'),
        content: const Text('链接含个人访问参数，请只在本人设备使用，勿转发或公开。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('确认复制'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await Clipboard.setData(ClipboardData(text: url));
    if (mounted) feedback('链接已复制，请勿转发他人');
  }

  Future<void> _hideWithUndo(Assignment assignment) async {
    final epoch = store.accountEpoch;
    final group = store.courseworkGroupFor(assignment.id);
    final sourceIds =
        group?.sources.map((a) => a.id).toList() ?? [assignment.id];
    final hidden = await store.setAssignmentsHidden(sourceIds, true);
    if (!mounted || !hidden) return;
    feedback(
      '已在本机隐藏，可在本地记录中恢复',
      actionLabel: '撤销',
      action: () {
        if (store.accountEpoch == epoch) {
          unawaited(store.setAssignmentsHidden(sourceIds, false));
        }
      },
    );
  }

  Future<void> _copyNext7DaysTodos({required DateTime now}) async {
    final result = TodoCopyFormatter.formatNext7Days(
      store.homeCatalogAssignments,
      manualEntries: store.isAuthenticated ? store.notebook.entries : const [],
      now: now,
      index: store.homeDisplayIndex,
      coursework: store.courseworkState,
    );
    if (result.isEmpty) {
      feedback('近 7 天暂无可复制的待办');
      return;
    }
    try {
      await Clipboard.setData(ClipboardData(text: result.text!));
      if (mounted) {
        feedback('已复制近 7 天待办（共 ${result.count} 项）');
      }
    } catch (_) {
      if (mounted) {
        feedback('复制失败，请稍后重试');
      }
    }
  }

  Future<void> _openMoreMenu(BuildContext anchorContext) async {
    final box = anchorContext.findRenderObject() as RenderBox?;
    Rect? anchorRect;
    if (box != null && box.hasSize) {
      final topLeft = box.localToGlobal(Offset.zero);
      anchorRect = topLeft & box.size;
    }
    await showJournalContextMenu(
      context: context,
      anchorRect: anchorRect,
      displayPrefs: store.display,
      useSelectionFeedback: true,
      actions: [
        JournalContextMenuAction(
          label: '每日计划',
          icon: Icons.today_rounded,
          onSelected: () {
            if (mounted) context.push('/plan');
          },
        ),
        JournalContextMenuAction(
          label: '复制近 7 天待办',
          icon: Icons.copy_all_rounded,
          onSelected: () => unawaited(
            _copyNext7DaysTodos(now: widget.clock?.call() ?? DateTime.now()),
          ),
        ),
        JournalContextMenuAction(
          label: '同步详情',
          icon: Icons.sync_alt_rounded,
          onSelected: () {
            if (mounted) context.push('/sync');
          },
        ),
        JournalContextMenuAction(
          label: store.display.soundEnabled ? '交互音效：已开启' : '交互音效：已静音',
          icon: store.display.soundEnabled
              ? Icons.volume_up_rounded
              : Icons.volume_off_rounded,
          onSelected: () => _toggleSound(context),
        ),
      ],
    );
  }

  Future<void> _openContextMenu(
    BuildContext itemContext,
    Assignment assignment,
    Widget previewCard, {
    required bool inTodayPlan,
    bool pinned = false,
    List<String> pinnedVisibleKeys = const [],
  }) async {
    final box = itemContext.findRenderObject() as RenderBox?;
    Rect? anchorRect;
    if (box != null && box.hasSize) {
      final topLeft = box.localToGlobal(Offset.zero);
      anchorRect = topLeft & box.size;
    }
    final url = AssignmentWebLink.validatedUrl(assignment);
    final canPin = store.canTogglePin(assignment);
    final isPinned = store.isPinned(assignment);
    final pinKey = AssignmentStore.pinKeyOf(assignment);
    final pinIndex = pinnedVisibleKeys.indexOf(pinKey);
    final epoch = store.accountEpoch;
    final actions = <JournalContextMenuAction>[
      if (AssignmentRecoveryScope.of(itemContext) == null &&
          !assignment.isExam &&
          (assignment.isFormal || assignment.isSupportedClassroomTask) &&
          !store.isHomeAssignmentPreviewOnly(assignment.id) &&
          !store.isEffectivelyCompleted(assignment))
        JournalContextMenuAction(
          label: '标记为本机已完成',
          icon: Icons.check_rounded,
          onSelected: () {
            if (!mounted ||
                store.accountEpoch != epoch ||
                store.isHomeAssignmentPreviewOnly(assignment.id)) {
              return;
            }
            unawaited(_requestLocalComplete(context, assignment));
          },
        ),
      if (url != null)
        JournalContextMenuAction(
          label: assignment.isExam ? '在学习通查看' : '在学习通打开',
          icon: Icons.open_in_new_rounded,
          onSelected: () => openAssignment(assignment.id),
        ),
      if (pinned && pinnedVisibleKeys.length >= 2 && pinIndex > 0)
        JournalContextMenuAction(
          label: '置顶上移',
          icon: Icons.arrow_upward_rounded,
          onSelected: () {
            final next = List<String>.of(pinnedVisibleKeys);
            final moved = next.removeAt(pinIndex);
            next.insert(pinIndex - 1, moved);
            JournalMotion.selectionTick(store.display);
            unawaited(store.reorderPinned(next));
          },
        ),
      if (pinned &&
          pinnedVisibleKeys.length >= 2 &&
          pinIndex >= 0 &&
          pinIndex < pinnedVisibleKeys.length - 1)
        JournalContextMenuAction(
          label: '置顶下移',
          icon: Icons.arrow_downward_rounded,
          onSelected: () {
            final next = List<String>.of(pinnedVisibleKeys);
            final moved = next.removeAt(pinIndex);
            next.insert(pinIndex + 1, moved);
            JournalMotion.selectionTick(store.display);
            unawaited(store.reorderPinned(next));
          },
        ),
      if (canPin)
        JournalContextMenuAction(
          label: isPinned ? '取消置顶' : '置顶',
          icon: isPinned ? Icons.push_pin_rounded : Icons.push_pin_outlined,
          onSelected: () => _togglePin(assignment),
        ),
      if (!assignment.isCompleted)
        JournalContextMenuAction(
          label: inTodayPlan ? '移出今日计划' : '加入今日计划',
          icon: inTodayPlan
              ? Icons.playlist_remove_rounded
              : Icons.playlist_add_check_rounded,
          onSelected: () => _toggleTodayPlan(assignment),
        ),
      if (url != null)
        JournalContextMenuAction(
          label: '复制链接',
          icon: Icons.copy_rounded,
          onSelected: () => _copyLinkWithConfirm(assignment),
        ),
      if (!assignment.isCompleted)
        JournalContextMenuAction(
          label: '在本机隐藏',
          icon: Icons.visibility_off_rounded,
          destructive: true,
          onSelected: () => _hideWithUndo(assignment),
        ),
    ];
    await showJournalContextMenu(
      context: context,
      anchorRect: anchorRect,
      previewCard: previewCard,
      actions: actions,
      displayPrefs: store.display,
    );
  }

  Future<bool> act(HomeSyncAction action) async {
    switch (action) {
      case HomeSyncAction.read:
      case HomeSyncAction.retry:
        await store.syncAssignments();
        return true;
      case HomeSyncAction.login:
        if (mounted) {
          feedback('需要重新登录，登录后将继续读取作业');
          await context.push('/login?reauth=1');
        }
        return false;
      case HomeSyncAction.verify:
        try {
          feedback('请先完成安全验证，完成后将继续刷新');
          if (await store.verifySessionInBrowser()) {
            await store.retryLastSyncAfterVerification();
            return true;
          }
          feedback('验证尚未完成，请在同步详情继续', details: true);
        } on VerificationTargetUnavailable {
          feedback('请先刷新作业数据，再完成安全验证', details: true);
        } catch (_) {
          feedback('验证页面未能打开，请到同步详情重试', details: true);
        }
        return false;
      case HomeSyncAction.settings:
        if (mounted) {
          await context.push('/reminders');
        }
        return false;
      case HomeSyncAction.none:
        return false;
    }
  }

  Future<void> refresh(HomeSyncAction action) async {
    if (_refreshing ||
        store.isLoading ||
        store.syncReport.phase == SyncPhase.running) {
      return;
    }
    _clawdController?.dismissBubble();
    setState(() => _refreshing = true);
    _syncClawdEnvironment();
    final before = store.syncReport;
    final epoch = store.accountEpoch;
    try {
      if (widget.campusStore case final campus? when campus.isBound) {
        unawaited(campus.refreshTimely());
      }
      final primary = act(action);
      unawaited(store.refreshCloudFromHome());
      final attempted = await primary;
      if (!mounted || store.accountEpoch != epoch) return;
      if (!attempted) return;
      final report = store.syncReport;
      if (identical(report, before) ||
          report.phase == SyncPhase.idle ||
          report.phase == SyncPhase.running) {
        feedback('刷新未完成，请查看同步详情', details: true);
      } else if (report.phase == SyncPhase.success) {
        InteractionFeedback.triggerSyncDoneIfReady(
          prefs: store.display,
          before: before,
          after: report,
          beforeEpoch: epoch,
          afterEpoch: store.accountEpoch,
          operationError: store.operationError,
        );
        feedback(store.error == null ? '作业已更新' : '作业已更新，本机服务需要处理',
            details: store.error != null);
      } else if (report.phase == SyncPhase.partial) {
        final detailOnly = report.issues.isNotEmpty &&
            report.issues.every((issue) => issue.stage == 'detail');
        feedback(detailOnly ? '作业已更新，部分截止时间待确认' : report.summary,
            details: true);
      } else {
        feedback(store.assignments.isEmpty ? '刷新失败，请查看同步详情' : '更新失败，已保留上次记录',
            details: true);
      }
    } catch (_) {
      feedback('刷新未完成，请查看同步详情', details: true);
    } finally {
      if (mounted) {
        setState(() => _refreshing = false);
        _syncClawdEnvironment();
      }
    }
  }

  void _exitRecoveryScope(BuildContext context) {
    if (GoRouter.maybeOf(context) != null) {
      context.go('/assignments');
    } else if (Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
    }
  }

  Future<void> _requestLocalComplete(
    BuildContext context,
    Assignment assignment,
  ) async {
    final epoch = store.accountEpoch;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        final journal = Journal.of(dialogContext);
        return AlertDialog(
          title: const Text('标记为本机已完成？'),
          content: Text(
            '仅在本机与加密云同步归档，不会同步提交到学习通。可随时在作业详情或本地记录中撤销。',
            style: journal.metadata.copyWith(color: journal.ink),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('取消'),
            ),
            FilledButton(
              key: const ValueKey('local-complete-confirm-button'),
              style: FilledButton.styleFrom(enableFeedback: false),
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('标记本机完成'),
            ),
          ],
        );
      },
    );
    if (confirmed != true || !mounted || !context.mounted) return;
    if (store.accountEpoch != epoch) return;
    final ok = await store.setLocallyCompleted(assignment, true);
    if (!mounted || !context.mounted || store.accountEpoch != epoch) return;
    if (!ok) {
      feedback(store.operationError ?? '标记失败，请稍后重试');
      return;
    }
    InteractionFeedback.trigger(
      store.display,
      kind: InteractionSoundKind.complete,
    );
    _triggerBuddyCheer();
    feedback(
      '已标记「${assignment.title}」为本机已完成（未同步线上）',
      actionLabel: '撤销',
      action: () {
        unawaited(() async {
          if (store.accountEpoch != epoch) return;
          final undone = await store.setLocallyCompleted(assignment, false);
          if (!mounted || store.accountEpoch != epoch) return;
          if (!undone) {
            feedback(store.operationError ?? '撤销失败，请稍后重试');
          }
        }());
      },
    );
  }

  void _toggleSound(BuildContext context) {
    final display = store.display;
    final nextEnabled = !display.soundEnabled;
    final next = display.copyWith(soundEnabled: nextEnabled);
    if (nextEnabled) {
      InteractionFeedback.trigger(
        next.copyWith(hapticsEnabled: false),
        preview: true,
      );
    } else {
      JournalMotion.selectionTick(next);
    }
    saveDisplaySetting(context, store, next);
    feedback(nextEnabled ? '已开启交互音效' : '已静音交互音效');
  }

  String _syncProgressLabel(AssignmentStore store) {
    final progress = store.homeSyncProgress;
    if (progress == null) return '正在刷新作业…';
    if (progress.stage == AssignmentSyncStage.details &&
        progress.attemptedCount > 0) {
      return '${progress.stageLabel}，已处理 ${progress.resolvedCount} 项详情';
    }
    return progress.stageLabel;
  }

  Future<void> _saveFilters(
      HomeFilters filters, int epoch, String? expectedAccount) async {
    if (store.accountEpoch != epoch || store.account != expectedAccount) {
      return;
    }
    final saved = await store.saveHomeFilters(filters, epoch);
    if (!mounted ||
        epoch != store.accountEpoch ||
        store.account != expectedAccount) {
      return;
    }
    if (saved) {
      InteractionFeedback.trigger(store.display);
    } else {
      feedback('搜索、筛选与排序未能保存，请重试；原偏好已保留');
    }
  }

  Future<void> _selectSortOrder(
    HomeSortOrder order,
    int openingEpoch,
    String? openingAccount,
  ) async {
    if (!mounted ||
        store.accountEpoch != openingEpoch ||
        store.account != openingAccount) {
      return;
    }
    final seq = ++_pendingSortSeq;
    _pendingSortOrder = order;
    _pendingSortEpoch = openingEpoch;
    try {
      await _saveFilters(
        HomeFilters(
          query: _query,
          courseKey: _courseKey,
          deadline: _deadlineFilter,
          type: _typeFilter,
          sortOrder: order,
        ),
        openingEpoch,
        openingAccount,
      );
    } finally {
      if (_pendingSortSeq == seq) {
        _pendingSortOrder = null;
        _pendingSortEpoch = null;
      }
    }
  }

  Future<void> _openFilters() async {
    final openingEpoch = store.accountEpoch;
    final openingAccount = store.account;
    final selection = await showHomeFilterSheet(
      context: context,
      store: store,
      initialFilters: HomeFilters(
        query: _query,
        courseKey: _courseKey,
        deadline: _deadlineFilter,
        type: _typeFilter,
        sortOrder: _effectiveSortOrder(openingEpoch),
      ),
      clock: widget.clock,
    );
    if (!mounted ||
        selection == null ||
        store.accountEpoch != openingEpoch ||
        store.account != openingAccount) {
      return;
    }
    _preExamStripFilters = null;
    _preExamStripEpoch = null;
    _pendingSortOrder = null;
    _pendingSortEpoch = null;
    _pendingSortSeq++;
    await _saveFilters(
      HomeFilters(
        query: selection.query.trim(),
        courseKey: selection.courseKey,
        deadline: selection.deadline,
        type: selection.type,
        sortOrder: selection.sortOrder,
      ),
      openingEpoch,
      openingAccount,
    );
  }

  void _toggleUpcomingExamView() {
    final inExamView = _typeFilter == AssignmentTypeFilter.exam;
    final epoch = store.accountEpoch;
    final account = store.account;
    final effectiveSortOrder = _effectiveSortOrder(epoch);
    if (!inExamView) {
      _preExamStripFilters = HomeFilters(
        query: _query,
        courseKey: _courseKey,
        deadline: _deadlineFilter,
        type: _typeFilter,
        sortOrder: effectiveSortOrder,
      );
      _preExamStripEpoch = epoch;
      unawaited(_saveFilters(
        HomeFilters(
          query: _query,
          courseKey: _courseKey,
          deadline: AssignmentDeadlineFilter.all,
          type: AssignmentTypeFilter.exam,
          sortOrder: effectiveSortOrder,
        ),
        epoch,
        account,
      ));
    } else {
      final previous =
          _preExamStripEpoch == epoch ? _preExamStripFilters : null;
      _preExamStripFilters = null;
      _preExamStripEpoch = null;
      final previousCourseKey = previous?.courseKey;
      final restoredCourseKey = previous == null
          ? _courseKey
          : (previousCourseKey != null &&
                  store.termCatalog.isBlocked(previousCourseKey)
              ? null
              : previousCourseKey);
      unawaited(_saveFilters(
        HomeFilters(
          query: previous?.query ?? _query,
          courseKey: restoredCourseKey,
          deadline: previous?.deadline ?? _deadlineFilter,
          type: previous?.type ?? AssignmentTypeFilter.all,
          sortOrder: effectiveSortOrder,
        ),
        epoch,
        account,
      ));
    }
  }

  JournalPixelBuddyPose _poseForController(
    ClawdCompanionController controller,
  ) =>
      switch (controller.transientPose) {
        ClawdTransientPose.none => JournalPixelBuddyPose.normal,
        ClawdTransientPose.wave => JournalPixelBuddyPose.wave,
        ClawdTransientPose.doubleStar => JournalPixelBuddyPose.doubleStar,
        ClawdTransientPose.tsundere => JournalPixelBuddyPose.tsunderePuff,
        ClawdTransientPose.petting => JournalPixelBuddyPose.petSquint,
        ClawdTransientPose.grabbed => JournalPixelBuddyPose.grabbedFlail,
        ClawdTransientPose.landing => JournalPixelBuddyPose.landing,
        ClawdTransientPose.cheer => JournalPixelBuddyPose.cheer,
      };

  _HomeBubblePlacement _resolveHomeBubblePlacement(
    _HomeBubbleLayoutInputs inputs, {
    required ClawdCompanionController controller,
  }) {
    final bubble = controller.activeBubble;
    if (!inputs.showPixelBuddy ||
        inputs.busy ||
        inputs.syncErrorOrPending ||
        bubble == null ||
        bubble.tab != ClawdPrimaryTab.home) {
      return const _HomeBubblePlacement.none();
    }
    final offset = _scrollOffset.value;
    final headerProgress =
        ((offset - (18.0 + inputs.roofHeadroom)) / 36.0).clamp(0.0, 1.0);
    final sliverVisible = offset >= 30.6 + inputs.roofHeadroom;
    final sliverActive =
        sliverVisible && (bubble.fromSliver || headerProgress >= 0.5);
    if (sliverActive) {
      if (!inputs.showSliverBuddy) {
        return const _HomeBubblePlacement.none();
      }
      return const _HomeBubblePlacement.sliver();
    }
    final overlayOpacity = (1.0 - headerProgress * 2.0).clamp(0.0, 1.0);
    if (overlayOpacity <= 0.01) {
      return const _HomeBubblePlacement.none();
    }

    final actualOffset = _bubbleScrollOffset.value;
    final anchor = _stageAnchor.value;

    if (inputs.wrapped) {
      final hitWidth = ClawdTitleStage.hitWidthFor(inputs.buddySize);
      final minLeft = 16.0 +
          anchor.centerX +
          math.max(inputs.buddySize * 0.5 + 3.0, hitWidth * 0.5);
      final safeRight = inputs.screenWidth - 16.0;
      final slotWidth = safeRight - minLeft;
      final bodyWidth = slotWidth - ClawdSpeechBubble.pointerHeight;
      final stageTop = inputs.topPadding - actualOffset;
      final stageBottom =
          inputs.topPadding - actualOffset + anchor.stageBottomY;
      final minTop = math.max(
        2.0,
        math.min(stageTop - 6.0, stageBottom - inputs.minTwoLineBodyHeight),
      );
      final maxBottom = stageBottom;
      final availableHeight = maxBottom - minTop;
      if (bodyWidth >= ClawdSpeechBubble.minSlotWidth &&
          availableHeight >= inputs.minTwoLineBodyHeight - 0.1) {
        final anchorY = inputs.topPadding -
            actualOffset +
            anchor.bottomY -
            inputs.buddySize * 0.5;
        return _HomeBubblePlacement.sideways(
          anchorX: minLeft,
          anchorY: anchorY,
          minLeft: minLeft,
          safeRight: safeRight,
          minTop: minTop,
          maxBottom: maxBottom,
          maxWidth: math.min(320.0, slotWidth),
          maxHeight: availableHeight,
          overlayOpacity: overlayOpacity,
        );
      }
      // Sideways slot cannot fit 2 lines (or is too narrow): fall back into
      // the status row slot below the wrapped action buttons (P2-4).
    }

    final slot = _speechSlotAtZero.value;
    final fallbackTop = inputs.topPadding +
        math.max(anchor.bottomY, anchor.stageBottomY) +
        (inputs.wrapped ? 50.0 : 2.0);
    final fallbackBottom = fallbackTop + (inputs.showDueSummary ? 48.0 : 22.0);
    final slotTop = (slot?.rowTop ?? fallbackTop) - actualOffset;
    final slotBottom = (slot?.rowBottom ?? fallbackBottom) - actualOffset;
    final slotLeft = (inputs.statusTappable && slot?.statusControlRight != null)
        ? slot!.statusControlRight! + 6.0
        : (slot?.rowLeft ?? 16.0);
    final double slotRight;
    final double maxBodyBottom;
    if (slot != null && slot.summaryLeft != null && !slot.summaryWrapped) {
      slotRight = slot.summaryLeft! - 6.0;
      maxBodyBottom = slotBottom + 4.0;
    } else if (slot != null && slot.summaryTop != null && slot.summaryWrapped) {
      slotRight = slot.rowRight;
      maxBodyBottom = slot.summaryTop! - actualOffset - 2.0;
    } else if (slot == null && inputs.showDueSummary) {
      slotRight = inputs.screenWidth - 16.0 - 104.0;
      maxBodyBottom = slotBottom + 4.0;
    } else {
      slotRight = slot?.rowRight ?? (inputs.screenWidth - 16.0);
      maxBodyBottom = slotBottom + 4.0;
    }

    final slotWidth = slotRight - slotLeft;
    final feetY = inputs.topPadding - actualOffset + anchor.bottomY;
    final tip = inputs.wrapped
        ? math.max(0.0, slotTop - 2.0)
        : math.max(
            0.0,
            math.max(
                feetY + 3.0, slotTop - ClawdSpeechBubble.pointerHeight - 2.0),
          );
    final bodyTop = tip + ClawdSpeechBubble.pointerHeight;
    final availableBodyHeight = maxBodyBottom - bodyTop;
    final minRequiredBodyHeight = math.max(
      ClawdSpeechBubble.minBodyHeight,
      inputs.singleLineHeight,
    );
    if (slotWidth < ClawdSpeechBubble.minSlotWidth ||
        availableBodyHeight < minRequiredBodyHeight - 0.1) {
      return const _HomeBubblePlacement.none();
    }
    return _HomeBubblePlacement.tucked(
      anchorX: 16.0 + anchor.centerX,
      top: tip,
      minLeft: slotLeft,
      safeRight: slotRight,
      maxWidth: math.min(320.0, slotWidth),
      maxHeight: availableBodyHeight + ClawdSpeechBubble.pointerHeight,
      coversStatusText: !inputs.statusTappable && overlayOpacity >= 0.2,
      overlayOpacity: overlayOpacity,
    );
  }

  Widget _buildClawdBubbleOverlay(
    BuildContext context, {
    required ClawdCompanionController controller,
    required _HomeBubbleLayoutInputs inputs,
  }) =>
      Positioned.fill(
        child: AnimatedBuilder(
          animation: Listenable.merge([
            controller,
            _scrollOffset,
            _bubbleScrollOffset,
            _stageAnchor,
            _speechSlotAtZero,
          ]),
          builder: (context, _) {
            final placement = _resolveHomeBubblePlacement(
              inputs,
              controller: controller,
            );
            if (placement.mode != _HomeBubbleMode.tucked &&
                placement.mode != _HomeBubbleMode.sideways) {
              return const SizedBox.shrink();
            }
            final bubble = controller.activeBubble!;
            final anchored = ClawdAnchoredSpeechBubble(
              bubbleKey: const ValueKey('clawd-speech-bubble'),
              message: bubble,
              anchorX: placement.anchorX,
              anchorY: placement.anchorY,
              top: placement.top,
              minLeft: placement.minLeft,
              safeRight: placement.safeRight,
              minTop: placement.minTop,
              maxBottom: placement.maxBottom,
              maxWidth: placement.maxWidth,
              maxHeight: placement.maxHeight,
              pointerDirection: placement.mode == _HomeBubbleMode.sideways
                  ? ClawdBubblePointerDirection.left
                  : ClawdBubblePointerDirection.up,
              shortcutsAxis: (JournalLayout.isLargeText(context) ||
                      inputs.screenWidth < 360.0)
                  ? Axis.vertical
                  : Axis.horizontal,
              onTap: controller.onBubbleTapped,
              onOpenShortcuts: controller.openShortcuts,
              onShortcut: controller.tapShortcut,
            );
            return IgnorePointer(
              ignoring: placement.overlayOpacity < 0.2,
              child: placement.overlayOpacity >= 0.99
                  ? anchored
                  : Opacity(
                      opacity: placement.overlayOpacity,
                      child: anchored,
                    ),
            );
          },
        ),
      );

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
      animation: Listenable.merge(
          [store, if (widget.campusStore case final campus?) campus]),
      builder: (context, _) {
        final journal = Journal.of(context);
        final busy = _refreshing ||
            store.isLoading ||
            store.syncReport.phase == SyncPhase.running;
        final recoveryScope = AssignmentRecoveryScope.of(context);
        final now = widget.clock?.call() ?? DateTime.now();
        final data = prepareHomeViewData(
          store: store,
          now: now,
          busy: busy,
          recoveryActive: recoveryScope != null,
          recoveryMatches: recoveryScope == null
              ? null
              : (assignment) => recoveryScope.matches(
                    assignment,
                    now,
                    coursework: store.courseworkState,
                  ),
          courseKey: _courseKey,
          query: _query,
          deadlineFilter: _deadlineFilter,
          typeFilter: _typeFilter,
          sortOrder: _sortOrder,
          completingManualIds: _completingManualIds,
          campusStore: widget.campusStore,
        );
        final reduceMotion = JournalMotion.isReducedMotion(context);
        _reducedMotion = reduceMotion;
        final showPixelBuddy = store.display.showPixelBuddy;
        final controller = _ensureClawdController();
        final syncAction = data.sync.action == HomeSyncAction.login ||
                data.sync.action == HomeSyncAction.verify
            ? data.sync.action
            : HomeSyncAction.retry;
        final canPullRefresh = recoveryScope == null && store.isAuthenticated;
        final syncErrorOrPending =
            ClawdCompanionController.resolveHasBlockingSyncNotice(
          store,
          localBusy: _refreshing,
        );
        final syncBusyWithBuddy = busy && showPixelBuddy;
        final epoch = store.accountEpoch;
        final account = store.account;
        final screenWidth = MediaQuery.sizeOf(context).width;
        final contentWidth = math.max(0.0, screenWidth - 32.0);
        final largeText = JournalLayout.isLargeText(context);
        final allowHomeRoofMotion = showPixelBuddy &&
            !reduceMotion &&
            recoveryScope == null &&
            !largeText &&
            screenWidth >= 350.0 &&
            contentWidth >= 316.0;
        final homeBuddySize = ClawdTitleStage.resolvedBuddySize(context);
        final homeRoofHeadroom = ClawdTitleStage.roofHeadroomFor(
          allowStageMotion: allowHomeRoofMotion,
          buddySize: homeBuddySize,
        );
        final homeTopPadding = homeRoofHeadroom > 0.0 ? 6.0 : 14.0;
        final showSliverBuddy =
            showPixelBuddy && !largeText && screenWidth >= 330;
        final statusTappable =
            HomeSyncStatusRow.isStatusTappable(data.sync, busy: busy);
        final bubbleInputs = _HomeBubbleLayoutInputs(
          showPixelBuddy: showPixelBuddy,
          showSliverBuddy: showSliverBuddy,
          busy: busy,
          syncErrorOrPending: syncErrorOrPending,
          statusTappable: statusTappable,
          showDueSummary: data.showDueSummary,
          topPadding: homeTopPadding,
          roofHeadroom: homeRoofHeadroom,
          buddySize: homeBuddySize,
          screenWidth: screenWidth,
          wrapped: HomeTitleHeaderRow.wrapsFor(context, contentWidth),
          singleLineHeight: ClawdSpeechBubble.singleLineTextHeight(context),
          minTwoLineBodyHeight: ClawdSpeechBubble.minTwoLineBodyHeight(context),
        );
        _latestBubbleInputs = bubbleInputs;
        _attachClawdController(controller);
        final expectedCovers = _resolveHomeBubblePlacement(
          bubbleInputs,
          controller: controller,
        ).coversStatusText;
        if (_coversStatusText.value != expectedCovers) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            _syncCoversStatusText();
          });
        }

        final cloud = store.cloudSyncState;
        final String statusText;
        if (cloud.enabled && recoveryScope == null && !data.sync.gentle) {
          final pending = [
            if (cloud.pendingCount > 0) '${cloud.pendingCount} 条待办待同步',
            if (store.hasUnconfirmedCloudSettings) '设置待同步',
          ];
          final lastResult = cloud.lastResult?.status;
          final needsAttention = cloud.hasStorageError ||
              (lastResult != null &&
                  lastResult != CloudSyncStatus.synced &&
                  lastResult != CloudSyncStatus.sessionChanged);
          final cloudText = cloud.isSyncing
              ? '加密云同步中'
              : pending.isNotEmpty
                  ? pending.join(' · ')
                  : needsAttention
                      ? '加密云同步待处理'
                      : cloud.lastSyncedAt == null
                          ? '加密云同步已开启'
                          : '加密云同步已就绪';
          statusText = '${data.statusText} · $cloudText';
        } else {
          statusText = data.statusText;
        }
        final headerBlock = HomeAccountGuardScope(
          currentAccountEpoch: () => store.accountEpoch,
          currentAccount: () => store.account,
          child: HomeHeaderSection(
            controller: controller,
            showPixelBuddy: showPixelBuddy,
            busy: busy,
            reduceMotion: reduceMotion,
            recoveryLabel: recoveryScope?.label,
            recoveryItemCount: data.items.length,
            syncErrorOrPending: syncErrorOrPending,
            displayPrefs: store.display,
            accountEpoch: epoch,
            account: account,
            buddyMood: data.buddyMood,
            homeSnapshot: data.homeSnapshot,
            stageAnchor: _stageAnchor,
            scrollOffsetListenable: _scrollOffset,
            statusRowKey: _syncStatusRowKey,
            statusControlKey: _syncStatusControlKey,
            summaryKey: _dueSummaryKey,
            speechCoveringListenable: _coversStatusText,
            sync: data.sync,
            syncPhase: store.syncReport.phase,
            statusText: statusText,
            syncStage: store.homeSyncProgress?.stage,
            syncBusyWithBuddy: syncBusyWithBuddy,
            showDueSummary: data.showDueSummary,
            dueSummary: data.dueSummary,
            plans: data.plans,
            completedPlanCount: data.completedPlanCount,
            upcomingExam: data.upcomingExam,
            filtersActive: data.filtersActive,
            query: _query,
            typeFilter: _typeFilter,
            deadlineFilter: _deadlineFilter,
            courseKey: _courseKey,
            sortOrder: data.sortOrder,
            courseOptions: data.options,
            syncProgressLabel: _syncProgressLabel(store),
            hasTimelineItems: data.sortedTimelineItems.isNotEmpty,
            onOpenAgenda: () => context.push('/agenda'),
            onRefresh: () => refresh(syncAction),
            onRetrySync: () => refresh(HomeSyncAction.retry),
            onOpenSyncIssues: () => context.push('/sync?expand=issues'),
            onToggleNearDueFilter: () {
              final nextDeadline =
                  _deadlineFilter == AssignmentDeadlineFilter.next7Days
                      ? AssignmentDeadlineFilter.all
                      : AssignmentDeadlineFilter.next7Days;
              unawaited(_saveFilters(
                HomeFilters(
                  query: _query,
                  courseKey: _courseKey,
                  deadline: nextDeadline,
                  type: _typeFilter,
                  sortOrder: _effectiveSortOrder(epoch),
                ),
                epoch,
                account,
              ));
            },
            onToggleSound: () => _toggleSound(context),
            onOpenMoreMenu: (anchorContext) =>
                unawaited(_openMoreMenu(anchorContext)),
            onExitRecoveryScope: () => _exitRecoveryScope(context),
            onOpenPlan: () => context.push('/plan'),
            onToggleUpcomingExam: _toggleUpcomingExamView,
            onOpenFilters: () => unawaited(_openFilters()),
            onSelectSortOrder: _selectSortOrder,
            onAddManual: () => _manualActions.openEditor(
              context,
              initialKind: _typeFilter == AssignmentTypeFilter.exam
                  ? ManualEntry.kindExam
                  : ManualEntry.kindTodo,
            ),
            onClearQuery: () => _saveFilters(
              HomeFilters(
                query: '',
                courseKey: _courseKey,
                deadline: _deadlineFilter,
                type: _typeFilter,
                sortOrder: _effectiveSortOrder(epoch),
              ),
              epoch,
              account,
            ),
            onClearType: () {
              _preExamStripFilters = null;
              _preExamStripEpoch = null;
              unawaited(_saveFilters(
                HomeFilters(
                  query: _query,
                  courseKey: _courseKey,
                  deadline: _deadlineFilter,
                  type: AssignmentTypeFilter.all,
                  sortOrder: _effectiveSortOrder(epoch),
                ),
                epoch,
                account,
              ));
            },
            onClearDeadline: () => _saveFilters(
              HomeFilters(
                query: _query,
                courseKey: _courseKey,
                deadline: AssignmentDeadlineFilter.all,
                type: _typeFilter,
                sortOrder: _effectiveSortOrder(epoch),
              ),
              epoch,
              account,
            ),
            onClearCourse: () => _saveFilters(
              HomeFilters(
                query: _query,
                courseKey: null,
                deadline: _deadlineFilter,
                type: _typeFilter,
                sortOrder: _effectiveSortOrder(epoch),
              ),
              epoch,
              account,
            ),
            onResetAllFilters: () {
              _preExamStripFilters = null;
              _preExamStripEpoch = null;
              unawaited(_saveFilters(
                HomeFilters(sortOrder: _effectiveSortOrder(epoch)),
                epoch,
                account,
              ));
            },
          ),
        );

        final nextClass =
            recoveryScope == null ? widget.campusStore?.nextClass(now) : null;
        final listView = HomeTimelineList(
          scrollController: _scrollController,
          store: store,
          now: now,
          recoveryQueryParameter: AssignmentRecoveryScope.queryParameter,
          recoveryQueryValue: recoveryScope?.queryValue,
          headerBlock: headerBlock,
          campusSlot: nextClass == null
              ? null
              : Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: JournalGroupedCard(
                    backgroundColor: journal.parchment,
                    elevated: false,
                    children: [
                      Builder(builder: (context) {
                        final at = AssignmentQuery.beijing(nextClass.$2);
                        final clock =
                            '${at.hour.toString().padLeft(2, '0')}:${at.minute.toString().padLeft(2, '0')}';
                        final detail = [
                          if (nextClass.$1.room.isNotEmpty) nextClass.$1.room,
                          '今日还剩 ${nextClass.$3} 节课',
                        ].join(' · ');
                        return Material(
                          type: MaterialType.transparency,
                          child: InkWell(
                            onTap: () => context.push('/campus/schedule'),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 10,
                              ),
                              child: Row(
                                children: [
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 6,
                                    ),
                                    decoration: BoxDecoration(
                                      color: journal.sheet,
                                      borderRadius: JournalRadius.smBorder,
                                      border: Border.all(
                                        color: journal.cardBorder,
                                        width: 0.8,
                                      ),
                                    ),
                                    child: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Text(
                                          clock,
                                          style: journal.timeRail.copyWith(
                                            color: journal.ink,
                                          ),
                                        ),
                                        const SizedBox(height: 1),
                                        Text(
                                          '下节课',
                                          style: journal.micro.copyWith(
                                            color: journal.subtle,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Text(
                                          nextClass.$1.title,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: journal.entryTitle.copyWith(
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          detail,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: journal.metadata,
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  Icon(
                                    Icons.chevron_right_rounded,
                                    size: 20,
                                    color: journal.muted,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        );
                      }),
                    ],
                  ),
                ),
          topPadding: homeTopPadding,
          catalogAssignments: data.catalogAssignments,
          displayAssignments: data.displayAssignments,
          displayIndex: data.displayIndex,
          coursework: data.coursework,
          courseOptions: data.options,
          sortedTimelineItems: data.sortedTimelineItems,
          plannedIds: data.plannedIds,
          openingAssignments: _openingAssignments,
          pinPulseByKey: _pinPulseByKey,
          completingPinnedKeyById: _completingPinnedKeyById,
          completingPinnedSnapshot: _completingPinnedSnapshot,
          manualActions: _manualActions,
          courseKey: _courseKey,
          typeFilter: _typeFilter,
          sortOrder: data.sortOrder,
          filtersActive: data.filtersActive,
          selectedCourseIdle: data.selectedCourseIdle,
          busy: busy,
          onClearCourseFilter: () => _saveFilters(
            HomeFilters(
              query: _query,
              deadline: _deadlineFilter,
              type: _typeFilter,
              sortOrder: _effectiveSortOrder(epoch),
            ),
            epoch,
            account,
          ),
          onClearAllFilters: () => _saveFilters(
            HomeFilters(sortOrder: _effectiveSortOrder(epoch)),
            epoch,
            account,
          ),
          onOpenAssignment: openAssignment,
          onToggleTodayPlan: _toggleTodayPlan,
          onTogglePin: _togglePin,
          onOpenContextMenu: _openContextMenu,
          onRefresh: () => refresh(syncAction),
          onPullRefresh: canPullRefresh ? () => refresh(syncAction) : null,
        );

        final headerActions = buildHomeSliverActions(
          context,
          soundEnabled: store.display.soundEnabled,
          recoveryActive: recoveryScope != null,
          busy: busy,
          onOpenAgenda: () => context.push('/agenda'),
          onRefresh: () => refresh(syncAction),
          onToggleSound: () => _toggleSound(context),
          onOpenMoreMenu: (anchorContext) =>
              unawaited(_openMoreMenu(anchorContext)),
        );
        final Widget? sliverSyncStatus = syncBusyWithBuddy
            ? HomeSliverSyncStatus(
                key: const ValueKey('home-sliver-sync-status'),
                syncTick: controller.syncTick,
                syncStage: store.homeSyncProgress?.stage,
                reduceMotion: reduceMotion,
              )
            : null;

        _scheduleSyncStatusMeasure();

        return Stack(
          key: _homeStackKey,
          children: [
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              height: 240,
              child: IgnorePointer(
                child: RepaintBoundary(
                  child: ValueListenableBuilder<double>(
                    valueListenable: _scrollOffset,
                    builder: (context, offset, _) {
                      final fade = (1.0 - offset / 110.0).clamp(0.0, 1.0);
                      if (fade <= 0.01) {
                        return const SizedBox.shrink();
                      }
                      return CustomPaint(
                        key: const ValueKey('home-ambient-glow'),
                        painter: HomeAmbientGlowPainter(
                          primaryGlow: journal.ambientPrimaryGlow,
                          warmGlow: journal.ambientWarmGlow,
                          fade: fade,
                        ),
                      );
                    },
                  ),
                ),
              ),
            ),
            listView,
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: ValueListenableBuilder<double>(
                valueListenable: _scrollOffset,
                builder: (context, offset, _) => AnimatedBuilder(
                  animation: controller,
                  builder: (context, _) {
                    final placement = _resolveHomeBubblePlacement(
                      bubbleInputs,
                      controller: controller,
                    );
                    final Widget? effectiveSliverStatus;
                    if (syncBusyWithBuddy) {
                      effectiveSliverStatus = sliverSyncStatus;
                    } else if (placement.mode == _HomeBubbleMode.sliver) {
                      final actionsWidth = headerActions.fold<double>(
                        0.0,
                        (sum, action) =>
                            sum +
                            (action is SizedBox ? (action.width ?? 0.0) : 48.0),
                      );
                      final titleAvailable = math.max(
                        12.0,
                        screenWidth - 36.0 - actionsWidth - 5.0 - 26.0,
                      );
                      final measuredTitleWidth = _measureSliverTitleWidth(
                        context,
                        journal.pageTitle,
                      );
                      final titleW =
                          math.min(measuredTitleWidth, titleAvailable);
                      final sliverMaxWidth =
                          math.min(320.0, math.max(36.0, screenWidth - 36.0));
                      effectiveSliverStatus = Align(
                        alignment: Alignment.centerLeft,
                        child: ClawdSpeechBubble(
                          key: const ValueKey('clawd-speech-bubble'),
                          message: controller.activeBubble!,
                          maxWidth: sliverMaxWidth,
                          pointerDirection: ClawdBubblePointerDirection.up,
                          pointerOffsetFromLeft: titleW + 5.0 + 13.0,
                          shortcutsAxis: (JournalLayout.isLargeText(context) ||
                                  screenWidth < 360.0)
                              ? Axis.vertical
                              : Axis.horizontal,
                          onTap: controller.onBubbleTapped,
                          onOpenShortcuts: controller.openShortcuts,
                          onShortcut: controller.tapShortcut,
                        ),
                      );
                    } else {
                      effectiveSliverStatus = null;
                    }
                    return JournalSliverHeader(
                      title: '课业手记',
                      scrollOffset: offset,
                      scrollThresholdOffset: homeRoofHeadroom,
                      titleTrailing: showSliverBuddy
                          ? JournalPixelBuddy(
                              key: const ValueKey('home-sliver-pixel-buddy'),
                              mood: data.buddyMood,
                              mini: true,
                              size: 20.0,
                              prop: controller.propFor(data.buddyMood),
                              onTap: () => controller.registerTap(
                                snapshot: data.homeSnapshot,
                                fromSliver: true,
                              ),
                              syncTickListenable: controller.syncTick,
                              celebratePulse: controller.celebratePulse,
                              allowTapCombo: !busy && !syncErrorOrPending,
                              poseOverride: _poseForController(controller),
                              posePulse: controller.transientPulse,
                            )
                          : null,
                      statusContent: effectiveSliverStatus,
                      actions: headerActions,
                    );
                  },
                ),
              ),
            ),
            _buildClawdBubbleOverlay(
              context,
              controller: controller,
              inputs: bubbleInputs,
            ),
            if (recoveryScope == null)
              Positioned(
                right: 16,
                bottom: MediaQuery.paddingOf(context).bottom + 14.0,
                child: Semantics(
                  container: true,
                  button: true,
                  label: '添加课业或待办',
                  excludeSemantics: true,
                  onTap: () => _manualActions.openEditor(
                    context,
                    initialKind: _typeFilter == AssignmentTypeFilter.exam
                        ? ManualEntry.kindExam
                        : ManualEntry.kindTodo,
                  ),
                  child: Tooltip(
                    message: '添加课业或待办',
                    child: JournalPressableScale(
                      pressScale: 0.96,
                      child: Material(
                        color: journal.primaryFill,
                        elevation: 2,
                        shadowColor: journal.cardShadowAmbient,
                        shape: RoundedRectangleBorder(
                          borderRadius: JournalRadius.fullBorder,
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          key: const ValueKey('home-add-fab'),
                          enableFeedback: false,
                          onTap: () => _manualActions.openEditor(
                            context,
                            initialKind:
                                _typeFilter == AssignmentTypeFilter.exam
                                    ? ManualEntry.kindExam
                                    : ManualEntry.kindTodo,
                          ),
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(
                              minWidth: 48,
                              minHeight: 48,
                            ),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 12,
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.add_rounded,
                                    size: 19,
                                    color: journal.onPrimaryFill,
                                  ),
                                  const SizedBox(width: 6),
                                  Text(
                                    '记一条',
                                    style: journal.dayHeading.copyWith(
                                      color: journal.onPrimaryFill,
                                      height: 1.0,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        );
      });
}

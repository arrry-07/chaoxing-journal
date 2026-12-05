import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../app/journal.dart';
import '../app/journal_motion.dart';
import '../app/transient_feedback.dart';
import '../models/assignment.dart';
import '../models/personal_workspace.dart';
import '../models/study_notebook.dart';
import '../models/sync_report.dart';
import '../services/assignment_query.dart';
import '../services/assignment_store.dart';
import '../services/calendar_day_workload.dart';
import '../services/clawd_companion_controller.dart';
import '../services/interaction_feedback_service.dart';
import 'assignment_list_screen.dart';
import 'daily_plan_screen.dart';
import 'manual_agenda_screen.dart';
import 'manual_entry_detail_screen.dart';
import 'widgets/assignment_card.dart';
import 'widgets/clawd_speech_bubble.dart';
import 'widgets/clawd_title_stage.dart';
import 'widgets/journal_buttons.dart';
import 'widgets/journal_context_menu.dart';
import 'widgets/journal_grouped_card.dart';
import 'widgets/journal_info_popover.dart';
import 'widgets/journal_swipe_tile.dart';
import 'widgets/manual_agenda_entry_row.dart';

class CalendarScreen extends StatefulWidget {
  const CalendarScreen({super.key, required this.store, this.clock});
  final AssignmentStore store;
  final DateTime Function()? clock;
  @override
  State<CalendarScreen> createState() => _CalendarScreenState();
}

class _CalendarScreenState extends State<CalendarScreen>
    with WidgetsBindingObserver {
  static const int _basePageIndex = 1200;
  static const int _maxWeekRows = 6;
  static const TextStyle _dateStyle = TextStyle(
    fontSize: 14,
    fontWeight: FontWeight.w500,
    fontFeatures: [FontFeature.tabularFigures()],
    height: 1.35,
  );

  Timer? _clock;
  late DateTime _now;
  late DateTime today;
  late DateTime _baseMonth;
  late DateTime month;
  late final PageController _pageController;
  DateTime? selected;
  bool _weekCollapsed = false;
  bool _refreshing = false;
  String? _refreshMessage;
  ClawdCompanionController? _clawdController;
  ClawdCompanionController? _localClawdController;
  final GlobalKey _cameoKey = GlobalKey();
  final GlobalKey _titleRowKey = GlobalKey();
  final GlobalKey _stackKey = GlobalKey();
  final ScrollController _scrollController = ScrollController();
  final ValueNotifier<double> _scrollOffset = ValueNotifier<double>(0.0);
  final ValueNotifier<Offset> _cameoAnchor =
      ValueNotifier<Offset>(const Offset(156.0, 48.0));
  late int _lastAccountEpoch;
  String? _lastAccountHash;
  String? _lastAccount;
  late bool _wasAuthenticated;
  bool _appResumed = true;
  bool _tickerEnabled = true;
  bool _isCurrentRoute = true;
  bool _reducedMotion = false;
  bool _manualBusy = false;
  final _feedback = TransientFeedbackController();

  ClawdCompanionController _ensureClawdController() {
    if (_clawdController != null) return _clawdController!;
    return _localClawdController ??=
        ClawdCompanionController(clock: widget.clock);
  }

  ClawdPageContextSnapshot _buildCalendarSnapshot() {
    final now = _now;
    final coursework = widget.store.courseworkState;
    final all = AssignmentQuery.projectDisplay(
      widget.store.courseAssignments,
      index: widget.store.homeDisplayIndex,
    );
    final assignmentsByDay = AssignmentQuery.groupCalendarByDay(
      all,
      now,
      coursework: coursework,
    );
    final manualByDay = <DateTime, List<ManualEntry>>{};
    for (final entry in widget.store.notebook.entries) {
      final at = entry.at;
      if (entry.done || at == null) continue;
      final day = AssignmentQuery.dayKey(at);
      (manualByDay[day] ??= []).add(entry);
    }
    final selectedDay = selected;
    final daysInMonth = DateTime(month.year, month.month + 1, 0).day;
    var monthItemCount = 0;
    for (var d = 1; d <= daysInMonth; d++) {
      final dayKey = DateTime(month.year, month.month, d);
      monthItemCount += (assignmentsByDay[dayKey]?.length ?? 0) +
          (manualByDay[dayKey]?.length ?? 0);
    }
    final selectedCount = selectedDay == null
        ? monthItemCount
        : (assignmentsByDay[selectedDay]?.length ?? 0) +
            (manualByDay[selectedDay]?.length ?? 0);
    return ClawdPageContextSnapshot(
      tab: ClawdPrimaryTab.calendar,
      calendarSelectedDayCount: selectedCount,
      calendarMonthCount: monthItemCount,
      calendarSelectedIsToday: selectedDay == today,
      calendarShowsWholeMonth: selectedDay == null,
    );
  }

  void _syncClawdEnvironment({bool notify = true}) {
    final controller = _clawdController;
    if (controller == null) return;
    final isSharedController = !identical(controller, _localClawdController);
    if (isSharedController && !_isCurrentRoute) return;
    final busy = _refreshing ||
        widget.store.isLoading ||
        widget.store.syncReport.phase == SyncPhase.running;
    final hasError = ClawdCompanionController.resolveHasBlockingSyncNotice(
      widget.store,
      localBusy: _refreshing,
    );
    controller.updateEnvironment(
      displayPrefs: widget.store.display,
      appResumed: _appResumed,
      tickerEnabled: isSharedController ? null : _tickerEnabled,
      reducedMotion: _reducedMotion,
      isSyncing: busy,
      hasSyncErrorOrPending: hasError,
      snapshot: _buildCalendarSnapshot(),
      notify: notify,
    );
  }

  void _onStoreChanged() {
    final epochChanged = _lastAccountEpoch != widget.store.accountEpoch;
    final hashChanged = _lastAccountHash != widget.store.accountHash;
    final accountChanged = _lastAccount != widget.store.account;
    final loggedOut = _wasAuthenticated && !widget.store.isAuthenticated;
    if (epochChanged || hashChanged || accountChanged || loggedOut) {
      _feedback.dismiss();
      _lastAccountEpoch = widget.store.accountEpoch;
      _lastAccountHash = widget.store.accountHash;
      _lastAccount = widget.store.account;
      _wasAuthenticated = widget.store.isAuthenticated;
      _localClawdController?.resetForAccountChange();
    }
    _syncClawdEnvironment();
  }

  double _currentScrollOffset() {
    if (_scrollController.hasClients &&
        _scrollController.positions.length == 1) {
      return _scrollController.offset;
    }
    return _scrollOffset.value;
  }

  void _onScroll() {
    if (!_scrollController.hasClients ||
        _scrollController.positions.length != 1) {
      return;
    }
    final raw = _scrollController.offset;
    if ((raw - _scrollOffset.value).abs() >= 0.5 ||
        (raw == 0.0 && _scrollOffset.value != 0.0)) {
      _scrollOffset.value = raw;
    }
  }

  void _measureCameoAnchorNow() {
    if (!mounted) return;
    final cameoBox = _cameoKey.currentContext?.findRenderObject() as RenderBox?;
    final stackBox = _stackKey.currentContext?.findRenderObject() as RenderBox?;
    if (cameoBox == null ||
        !cameoBox.attached ||
        !cameoBox.hasSize ||
        stackBox == null ||
        !stackBox.attached ||
        !stackBox.hasSize) {
      return;
    }
    final scrollOffset = _currentScrollOffset();
    if ((scrollOffset - _scrollOffset.value).abs() >= 0.5 ||
        (scrollOffset == 0.0 && _scrollOffset.value != 0.0)) {
      _scrollOffset.value = scrollOffset;
    }
    final topLeft = cameoBox.localToGlobal(Offset.zero, ancestor: stackBox);
    var bottomInStack = topLeft.dy + cameoBox.size.height;
    final rowBox =
        _titleRowKey.currentContext?.findRenderObject() as RenderBox?;
    if (rowBox != null && rowBox.attached && rowBox.hasSize) {
      final rowTopLeft = rowBox.localToGlobal(Offset.zero, ancestor: stackBox);
      bottomInStack =
          math.max(bottomInStack, rowTopLeft.dy + rowBox.size.height);
    }
    final nextAtZero = Offset(
      topLeft.dx + cameoBox.size.width * 0.5,
      bottomInStack + scrollOffset,
    );
    if ((nextAtZero - _cameoAnchor.value).distance > 0.5) {
      _cameoAnchor.value = nextAtZero;
    }
  }

  void _scheduleCameoAnchorMeasure() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _measureCameoAnchorNow();
    });
  }

  @override
  void initState() {
    super.initState();
    _appResumed =
        (WidgetsBinding.instance.lifecycleState ?? AppLifecycleState.resumed) ==
            AppLifecycleState.resumed;
    _lastAccountEpoch = widget.store.accountEpoch;
    _lastAccountHash = widget.store.accountHash;
    _lastAccount = widget.store.account;
    _wasAuthenticated = widget.store.isAuthenticated;
    widget.store.addListener(_onStoreChanged);
    WidgetsBinding.instance.addObserver(this);
    _now = widget.clock?.call() ?? DateTime.now();
    today = AssignmentQuery.dayKey(_now);
    _baseMonth = DateTime(today.year, today.month);
    month = _baseMonth;
    selected = today;
    _scrollController.addListener(_onScroll);
    _pageController = PageController(initialPage: _basePageIndex);
    _clock = Timer.periodic(const Duration(minutes: 1), (_) {
      if (!mounted) return;
      setState(() {
        _now = widget.clock?.call() ?? DateTime.now();
        today = AssignmentQuery.dayKey(_now);
      });
      _syncClawdEnvironment(notify: false);
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _isCurrentRoute = ModalRoute.of(context)?.isCurrent ?? true;
    _tickerEnabled = TickerMode.valuesOf(context).enabled;
    _reducedMotion = JournalMotion.isReducedMotion(context);
    final scoped = ClawdCompanionScope.maybeOf(context);
    _clawdController = scoped ??
        (_localClawdController ??=
            ClawdCompanionController(clock: widget.clock));
    _syncClawdEnvironment(notify: false);
  }

  @override
  void didUpdateWidget(covariant CalendarScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.store != widget.store) {
      oldWidget.store.removeListener(_onStoreChanged);
      _feedback.dismiss();
      _lastAccountEpoch = widget.store.accountEpoch;
      _lastAccountHash = widget.store.accountHash;
      _lastAccount = widget.store.account;
      _wasAuthenticated = widget.store.isAuthenticated;
      widget.store.addListener(_onStoreChanged);
      _localClawdController?.resetForAccountChange();
      _syncClawdEnvironment();
    }
  }

  @override
  void dispose() {
    widget.store.removeListener(_onStoreChanged);
    _pageController.dispose();
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    _scrollOffset.dispose();
    _cameoAnchor.dispose();
    _localClawdController?.dispose();
    _feedback.dispose();
    WidgetsBinding.instance.removeObserver(this);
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
    if (state != AppLifecycleState.resumed || !mounted) return;
    setState(() {
      _now = widget.clock?.call() ?? DateTime.now();
      today = AssignmentQuery.dayKey(_now);
    });
  }

  int _pageIndexForMonth(DateTime target) =>
      _basePageIndex +
      (target.year - _baseMonth.year) * 12 +
      (target.month - _baseMonth.month);

  DateTime _monthForPageIndex(int index) =>
      DateTime(_baseMonth.year, _baseMonth.month + (index - _basePageIndex));

  void move(int delta) {
    final target = DateTime(month.year, month.month + delta);
    final targetPage = _pageIndexForMonth(target);
    setState(() {
      month = target;
      selected = DateTime(target.year, target.month);
    });
    _syncClawdEnvironment(notify: false);
    if (_pageController.hasClients) {
      if (!JournalMotion.isReducedMotion(context)) {
        _pageController.animateToPage(
          targetPage,
          duration: const Duration(milliseconds: 260),
          curve: JournalMotion.easeOut,
        );
      } else {
        _pageController.jumpToPage(targetPage);
      }
    }
  }

  void _goToday() {
    JournalMotion.tap(widget.store.display);
    final target = DateTime(today.year, today.month);
    final targetPage = _pageIndexForMonth(target);
    if (_pageController.hasClients && !JournalMotion.isReducedMotion(context)) {
      _pageController.animateToPage(
        targetPage,
        duration: const Duration(milliseconds: 260),
        curve: JournalMotion.easeOut,
      );
    } else if (_pageController.hasClients) {
      _pageController.jumpToPage(targetPage);
    }
    setState(() {
      month = target;
      selected = today;
    });
    _syncClawdEnvironment(notify: false);
  }

  void _toggleWeekCollapse([bool? collapsed]) {
    final next = collapsed ?? !_weekCollapsed;
    if (next == _weekCollapsed) return;
    JournalMotion.tap(widget.store.display);
    setState(() => _weekCollapsed = next);
  }

  Future<void> _refresh() async {
    if (_refreshing || widget.store.isLoading) return;
    setState(() {
      _refreshing = true;
      _refreshMessage = null;
    });
    _syncClawdEnvironment();
    final before = widget.store.syncReport;
    final epoch = widget.store.accountEpoch;
    try {
      await widget.store.syncAssignments();
      if (!mounted) return;
      final completedAt = widget.clock?.call() ?? DateTime.now();
      final report = widget.store.syncReport;
      final last = report.lastDataSuccessAt ?? widget.store.lastSyncAt;
      final formattedTime = DateFormat('HH:mm:ss').format(completedAt);
      final String message;
      switch (report.phase) {
        case SyncPhase.success:
          InteractionFeedback.triggerSyncDoneIfReady(
            prefs: widget.store.display,
            before: before,
            after: report,
            beforeEpoch: epoch,
            afterEpoch: widget.store.accountEpoch,
            operationError: widget.store.operationError,
          );
          if (widget.store.operationError != null) {
            message = last == null
                ? '本次刷新失败，且没有可用的本机缓存；请到同步详情重试'
                : '本次刷新失败，已保留上次成功数据（${DateFormat('M月d日 HH:mm').format(last.toLocal())}）';
          } else if (widget.store.serviceWarnings.isNotEmpty) {
            message = '本次刷新已完成（$formattedTime），本机提醒或小组件需处理';
          } else {
            message = '本次刷新已完成（$formattedTime）';
          }
        case SyncPhase.partial:
          message = '本次刷新部分完成（$formattedTime），部分来源待确认；请查看同步详情';
        case SyncPhase.cancelled:
          message = last == null
              ? '本次刷新已取消，且没有可用的本机缓存；请重试'
              : '本次刷新已取消，已保留上次成功数据（${DateFormat('M月d日 HH:mm').format(last.toLocal())}）';
        case SyncPhase.idle:
        case SyncPhase.running:
        case SyncPhase.failed:
          message = last == null
              ? '本次刷新失败，且没有可用的本机缓存；请到同步详情重试'
              : '本次刷新失败，已保留上次成功数据（${DateFormat('M月d日 HH:mm').format(last.toLocal())}）';
      }
      setState(() => _refreshMessage = message);
    } catch (error) {
      if (!mounted) return;
      final last = widget.store.lastSyncAt;
      setState(() {
        _refreshMessage = last == null
            ? '本次刷新失败：$error'
            : '本次刷新失败，已保留上次成功数据（${DateFormat('M月d日 HH:mm').format(last.toLocal())}）：$error';
      });
    } finally {
      if (mounted) {
        setState(() => _refreshing = false);
        _syncClawdEnvironment();
      }
    }
  }

  void _showFeedback(
    String message, {
    VoidCallback? action,
    String? actionLabel,
  }) {
    if (!mounted) return;
    final journal = Journal.of(context);
    _feedback.show(
      context,
      SnackBar(
        behavior: SnackBarBehavior.floating,
        backgroundColor: journal.ink,
        content: Text(
          message,
          style: journal.metadata.copyWith(color: journal.onInvertedSurface),
        ),
        action: action != null && actionLabel != null
            ? SnackBarAction(
                label: actionLabel,
                onPressed: action,
              )
            : null,
      ),
    );
  }

  Future<void> _toggleTodayPlan(Assignment assignment) async {
    final epoch = widget.store.accountEpoch;
    final day =
        PersonalWorkspace.dayKey(widget.clock?.call() ?? DateTime.now());
    final existing = widget.store.personal.plans
        .where((p) => p.day == day && p.assignmentId == assignment.id)
        .firstOrNull;
    final adding = existing == null;
    final ok = await widget.store.savePersonal(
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
      JournalMotion.complete(widget.store.display);
      _showFeedback(
        '已加入今日计划（30 分钟）',
        actionLabel: '改时长',
        action: () {
          _feedback.dismiss();
          if (!mounted) return;
          final router = GoRouter.maybeOf(context);
          if (router != null) {
            router.push('/plan');
          } else {
            Navigator.of(context, rootNavigator: true).push(
              MaterialPageRoute<void>(
                builder: (_) => DailyPlanScreen(store: widget.store),
              ),
            );
          }
        },
      );
    } else {
      JournalMotion.tap(widget.store.display);
      final removedPlan = existing;
      _showFeedback(
        '已移出今日计划',
        actionLabel: '撤销',
        action: () {
          unawaited(() async {
            if (widget.store.accountEpoch != epoch) return;
            final undone = await widget.store.savePersonal(
              (w) => w.withPlans([
                ...w.plans.where(
                    (p) => p.day != day || p.assignmentId != assignment.id),
                removedPlan,
              ]),
              epoch,
            );
            if (!mounted || widget.store.accountEpoch != epoch) return;
            if (!undone) {
              _showFeedback(widget.store.operationError ?? '撤销失败，请稍后重试');
            }
          }());
        },
      );
    }
  }

  Future<void> _togglePin(Assignment assignment) async {
    if (!widget.store.canTogglePin(assignment)) return;
    final epoch = widget.store.accountEpoch;
    final ok = await widget.store.togglePin(assignment);
    if (!mounted || !ok) return;
    final pinned = widget.store.isPinned(assignment);
    JournalMotion.pin(widget.store.display, pinned: pinned);
    _showFeedback(
      pinned ? '已置顶' : '已取消置顶',
      actionLabel: '撤销',
      action: () {
        unawaited(() async {
          if (widget.store.accountEpoch != epoch ||
              !widget.store.canTogglePin(assignment) ||
              widget.store.isPinned(assignment) != pinned) {
            return;
          }
          final undone = await widget.store.togglePin(assignment);
          if (!mounted || widget.store.accountEpoch != epoch) return;
          if (!undone) {
            _showFeedback(widget.store.operationError ?? '撤销失败，请稍后重试');
            return;
          }
          JournalMotion.pin(widget.store.display, pinned: !pinned);
        }());
      },
    );
  }

  Future<void> _toggleManualPinWithUndo(ManualEntry entry) async {
    if (_manualBusy || !widget.store.canToggleManualPin(entry)) return;
    final epoch = widget.store.accountEpoch;
    final pinned = !widget.store.isManualPinned(entry);
    setState(() => _manualBusy = true);
    final ok = await widget.store.toggleManualPin(entry);
    if (!mounted) return;
    setState(() => _manualBusy = false);
    if (!ok || widget.store.isManualPinned(entry) != pinned) {
      _showFeedback(widget.store.operationError ?? '置顶状态保存失败，请稍后重试');
      return;
    }
    JournalMotion.pin(widget.store.display, pinned: pinned);
    _showFeedback(
      pinned ? '已置顶' : '已取消置顶',
      actionLabel: '撤销',
      action: () {
        unawaited(() async {
          if (widget.store.accountEpoch != epoch ||
              !widget.store.canToggleManualPin(entry) ||
              widget.store.isManualPinned(entry) != pinned) {
            return;
          }
          final undone = await widget.store.toggleManualPin(entry);
          if (!mounted || widget.store.accountEpoch != epoch) return;
          if (!undone) {
            _showFeedback(widget.store.operationError ?? '撤销失败，请稍后重试');
            return;
          }
          JournalMotion.pin(widget.store.display, pinned: !pinned);
        }());
      },
    );
  }

  void _openManualDetail(ManualEntry entry) {
    final router = GoRouter.maybeOf(context);
    if (router != null) {
      router.push('/assignments/manual/${Uri.encodeComponent(entry.id)}');
    } else {
      Navigator.of(context, rootNavigator: true).push(
        MaterialPageRoute<void>(
          builder: (_) => ManualEntryDetailScreen(
            store: widget.store,
            entryId: entry.id,
          ),
        ),
      );
    }
  }

  Future<void> _openManualEditor(ManualEntry entry) async {
    final router = GoRouter.maybeOf(context);
    if (router != null) {
      await router
          .push('/assignments/manual/${Uri.encodeComponent(entry.id)}/edit');
    } else {
      await Navigator.of(context, rootNavigator: true).push(
        MaterialPageRoute<void>(
          builder: (_) => ManualEntryEditor(
            store: widget.store,
            entry: entry,
          ),
        ),
      );
    }
  }

  Future<void> _openManualEntryMenu(
    BuildContext itemContext,
    ManualEntry entry,
  ) async {
    final box = itemContext.findRenderObject() as RenderBox?;
    Rect? anchorRect;
    if (box != null && box.hasSize) {
      anchorRect = box.localToGlobal(Offset.zero) & box.size;
    }
    final canPin = widget.store.canToggleManualPin(entry);
    final isPinned = widget.store.isManualPinned(entry);
    await showJournalContextMenu(
      context: context,
      anchorRect: anchorRect,
      displayPrefs: widget.store.display,
      actions: [
        JournalContextMenuAction(
          label: '编辑',
          icon: Icons.edit_rounded,
          onSelected: () => unawaited(_openManualEditor(entry)),
        ),
        if (canPin)
          JournalContextMenuAction(
            label: isPinned ? '取消置顶' : '置顶',
            icon: isPinned ? Icons.push_pin_rounded : Icons.push_pin_outlined,
            onSelected: () => unawaited(_toggleManualPinWithUndo(entry)),
          ),
        JournalContextMenuAction(
          label: entry.done ? '恢复未完成' : '标记完成',
          icon: entry.done ? Icons.undo_rounded : Icons.check_rounded,
          onSelected: () => unawaited(_toggleManualDoneWithUndo(entry)),
        ),
        JournalContextMenuAction(
          label: '删除',
          icon: Icons.delete_outline_rounded,
          destructive: true,
          onSelected: () => unawaited(_removeManualEntry(entry)),
        ),
      ],
    );
  }

  Future<void> _toggleManualDoneWithUndo(ManualEntry entry) async {
    if (_manualBusy) return;
    final epoch = widget.store.accountEpoch;
    setState(() => _manualBusy = true);
    final nextDone = !entry.done;
    final ok = await widget.store.saveNotebook(
      (n) => n.withEntries([
        for (final q in n.entries) q.id == entry.id ? q.completed(nextDone) : q,
      ]),
      epoch,
    );
    if (!mounted) return;
    setState(() => _manualBusy = false);
    if (!ok) {
      _showFeedback(
        widget.store.operationError ?? '个人安排保存失败，请核对账号后重试',
      );
      return;
    }
    final warnings = widget.store.manualSaveWarnings;
    final warningSuffix = warnings.isEmpty ? '' : '；${warnings.join('；')}';
    if (nextDone) {
      JournalMotion.complete(widget.store.display);
    } else {
      JournalMotion.tap(widget.store.display);
    }
    _showFeedback(
      nextDone ? '已完成「${entry.title}」$warningSuffix' : '已恢复为未完成$warningSuffix',
      actionLabel: '撤销',
      action: () {
        if (widget.store.accountEpoch != epoch) return;
        unawaited(
          widget.store.saveNotebook(
            (n) => n.withEntries([
              for (final q in n.entries)
                q.id == entry.id ? q.completed(!nextDone) : q,
            ]),
            epoch,
          ),
        );
      },
    );
  }

  Future<void> _removeManualEntry(ManualEntry entry) async {
    if (_manualBusy) return;
    final epoch = widget.store.accountEpoch;
    final yes = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('删除这项个人日程？'),
        content: Text(entry.title),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('取消'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Journal.of(c).berry,
              foregroundColor: Journal.of(c).onPrimaryFill,
            ),
            onPressed: () => Navigator.pop(c, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (!mounted || yes != true) return;
    setState(() => _manualBusy = true);
    final ok = await widget.store.saveNotebook(
      (n) => n.withEntries(n.entries.where((v) => v.id != entry.id).toList()),
      epoch,
    );
    if (!mounted) return;
    setState(() => _manualBusy = false);
    if (!ok) {
      _showFeedback(
        widget.store.operationError ?? '个人安排保存失败，请核对账号后重试',
      );
      return;
    }
    final warnings = widget.store.manualSaveWarnings;
    final warningSuffix = warnings.isEmpty ? '' : '；${warnings.join('；')}';
    _showFeedback('已删除个人安排$warningSuffix');
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: widget.store,
        builder: (context, _) {
          final journal = Journal.of(context);
          final now = _now;
          final coursework = widget.store.courseworkState;
          final courseSources = widget.store.courseAssignments;
          final displayIndex = widget.store.homeDisplayIndex;
          final all = AssignmentQuery.projectDisplay(courseSources,
              index: displayIndex);
          final assignmentsByDay = AssignmentQuery.groupCalendarByDay(
            all,
            now,
            coursework: coursework,
          );
          final manualByDay = <DateTime, List<ManualEntry>>{};
          for (final entry in widget.store.notebook.entries) {
            final at = entry.at;
            if (entry.done || at == null) continue;
            final day = AssignmentQuery.dayKey(at);
            (manualByDay[day] ??= []).add(entry);
          }
          for (final entries in manualByDay.values) {
            entries.sort((a, b) => a.at!.compareTo(b.at!));
          }
          final dayWorkloadCounts = CalendarDayWorkload.countsByDay(
            assignmentsByDay: assignmentsByDay,
            manualByDay: manualByDay,
            now: now,
            coursework: coursework,
          );
          final noDeadlineCount = all
              .where((a) => AssignmentRecoveryScope.noDeadline.matches(
                    a,
                    now,
                    coursework: coursework,
                  ))
              .length;
          final pendingDeadlineCount = all
              .where((a) => AssignmentRecoveryScope.deadlinePending.matches(
                    a,
                    now,
                    coursework: coursework,
                  ))
              .length;
          final selectedDay = selected;
          final List<Assignment> agenda;
          final List<ManualEntry> manualAgenda;
          if (selectedDay == null) {
            final daysInMonth = DateTime(month.year, month.month + 1, 0).day;
            final days = [
              for (var day = 1; day <= daysInMonth; day++)
                DateTime(month.year, month.month, day),
            ];
            agenda = [for (final day in days) ...?assignmentsByDay[day]];
            manualAgenda = [for (final day in days) ...?manualByDay[day]];
          } else {
            agenda = assignmentsByDay[selectedDay] ?? const [];
            manualAgenda = manualByDay[selectedDay] ?? const [];
          }

          final textScaler = MediaQuery.textScalerOf(context);
          final cellHeight = _calendarCellHeight(textScaler);
          final isOffToday = selected != today ||
              month.year != today.year ||
              month.month != today.month;
          final busy = _refreshing ||
              widget.store.isLoading ||
              widget.store.syncReport.phase == SyncPhase.running;
          final effectiveLastSync =
              widget.store.syncReport.lastCurrentSuccessAt ??
                  widget.store.lastSyncAt;
          final syncStatusText = busy
              ? '正在刷新${effectiveLastSync == null ? '' : ' · 上次 ${DateFormat('M月d日 HH:mm').format(effectiveLastSync.toLocal())}'}…'
              : _refreshMessage ??
                  (effectiveLastSync == null
                      ? '尚未同步 · 当前显示本机记录'
                      : '上次同步 ${DateFormat('M月d日 HH:mm').format(effectiveLastSync.toLocal())}');

          final daysInMonth = DateTime(month.year, month.month + 1, 0).day;
          final leading = month.weekday % 7;
          final rowCount = (leading + daysInMonth + 6) ~/ 7;
          final gridHeight =
              _weekCollapsed ? cellHeight : rowCount * cellHeight;

          final controller = _ensureClawdController();
          final showCameo = widget.store.display.showClawdOnSecondaryTabs;
          final selectedCount = agenda.length + manualAgenda.length;
          var monthItemCount = selectedCount;
          if (selectedDay != null) {
            monthItemCount = 0;
            for (var d = 1; d <= daysInMonth; d++) {
              final dayKey = DateTime(month.year, month.month, d);
              monthItemCount += (assignmentsByDay[dayKey]?.length ?? 0) +
                  (manualByDay[dayKey]?.length ?? 0);
            }
          }
          final calendarSnapshot = ClawdPageContextSnapshot(
            tab: ClawdPrimaryTab.calendar,
            calendarSelectedDayCount: selectedCount,
            calendarMonthCount: monthItemCount,
            calendarSelectedIsToday: selectedDay == today,
            calendarShowsWholeMonth: selectedDay == null,
          );
          if (showCameo) {
            _scheduleCameoAnchorMeasure();
          }

          final listView = ListView(
            controller: _scrollController,
            padding: EdgeInsets.fromLTRB(
              16,
              14,
              16,
              JournalLayout.floatingNavClearance(context),
            ),
            children: [
              Builder(builder: (context) {
                final titleWidget = JournalTabTitleScale(
                  child: Text('课业日历', style: journal.tabTitle),
                );
                final cameo = showCameo
                    ? Padding(
                        padding: const EdgeInsets.only(left: 6),
                        child: KeyedSubtree(
                          key: _cameoKey,
                          child: ClawdTabCameo(
                            key: const ValueKey('calendar-pixel-buddy'),
                            controller: controller,
                            snapshotBuilder: () {
                              _measureCameoAnchorNow();
                              return calendarSnapshot;
                            },
                          ),
                        ),
                      )
                    : null;
                final refreshBtn = IconButton(
                  tooltip: '刷新',
                  visualDensity: VisualDensity.compact,
                  onPressed: busy ? null : _refresh,
                  icon: busy
                      ? JournalMotion.isReducedMotion(context)
                          ? const Icon(Icons.hourglass_top_rounded, size: 20)
                          : SizedBox.square(
                              dimension: 19,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: journal.ink,
                              ),
                            )
                      : const Icon(Icons.sync_rounded, size: 21),
                );
                final agendaBtn = Semantics(
                  hint: '打开个人待办与考试',
                  child: JournalPillButton(
                    key: const ValueKey('calendar-agenda-entry'),
                    label: '待办',
                    icon: Icons.checklist_rounded,
                    onPressed: () => context.push('/agenda'),
                  ),
                );
                return LayoutBuilder(
                  builder: (context, constraints) {
                    if (!JournalLayout.isLargeText(context) &&
                        constraints.maxWidth >= 300) {
                      return Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          Expanded(
                            child: Align(
                              alignment: Alignment.centerLeft,
                              child: Row(
                                key: _titleRowKey,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Flexible(
                                    child: FittedBox(
                                      fit: BoxFit.scaleDown,
                                      alignment: Alignment.centerLeft,
                                      child: titleWidget,
                                    ),
                                  ),
                                  if (cameo != null) cameo,
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          refreshBtn,
                          agendaBtn,
                        ],
                      );
                    }
                    return Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        Row(
                          key: _titleRowKey,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            titleWidget,
                            if (cameo != null) cameo,
                          ],
                        ),
                        Wrap(
                          spacing: 4,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            refreshBtn,
                            agendaBtn,
                          ],
                        ),
                      ],
                    );
                  },
                );
              }),
              const SizedBox(height: 2),
              Text(
                syncStatusText,
                style: journal.metadata.copyWith(
                  color: _refreshMessage?.contains('失败') == true
                      ? journal.berry
                      : journal.muted,
                ),
              ),
              const SizedBox(height: 12),
              JournalGroupedCard(
                padding: const EdgeInsets.fromLTRB(8, 8, 8, 6),
                children: [
                  Column(
                    children: [
                      LayoutBuilder(
                        builder: (context, constraints) {
                          final monthLabelText =
                              DateFormat('yyyy年M月').format(month);
                          final label = Text(
                            monthLabelText,
                            maxLines: 1,
                            softWrap: false,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.center,
                            style: journal.section.copyWith(
                              fontFeatures: const [
                                FontFeature.tabularFigures()
                              ],
                            ),
                          );
                          final painter = TextPainter(
                            text: TextSpan(
                                text: monthLabelText, style: journal.section),
                            textDirection: Directionality.of(context),
                            textScaler: textScaler,
                          )..layout();
                          final labelWidth = painter.width;
                          painter.dispose();

                          final todayPill = !isOffToday
                              ? null
                              : Semantics(
                                  button: true,
                                  label: '回今天',
                                  excludeSemantics: true,
                                  child: Material(
                                    type: MaterialType.transparency,
                                    child: InkWell(
                                      borderRadius: BorderRadius.circular(14),
                                      onTap: _goToday,
                                      child: ConstrainedBox(
                                        constraints: const BoxConstraints(
                                            minWidth: 48, minHeight: 48),
                                        child: Center(
                                          widthFactor: 1,
                                          child: Container(
                                            padding: const EdgeInsets.symmetric(
                                                horizontal: 9, vertical: 4),
                                            decoration: BoxDecoration(
                                              color: journal.parchment,
                                              borderRadius:
                                                  BorderRadius.circular(14),
                                              border: Border.all(
                                                color: journal.controlBorder,
                                                width: 0.8,
                                              ),
                                            ),
                                            child: Text(
                                              '回今天',
                                              style: journal.pillLabel.copyWith(
                                                fontSize: 12,
                                                color: journal.accent,
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                );

                          final monthPill = Semantics(
                            button: true,
                            selected: selected == null,
                            label: '本月',
                            excludeSemantics: true,
                            child: Material(
                              type: MaterialType.transparency,
                              child: InkWell(
                                borderRadius: BorderRadius.circular(14),
                                onTap: () {
                                  JournalMotion.tap(widget.store.display);
                                  setState(() => selected = null);
                                  _syncClawdEnvironment(notify: false);
                                },
                                child: ConstrainedBox(
                                  constraints: const BoxConstraints(
                                      minWidth: 48, minHeight: 48),
                                  child: Center(
                                    widthFactor: 1,
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 9, vertical: 4),
                                      decoration: BoxDecoration(
                                        color: selected == null
                                            ? journal.sage
                                            : journal.parchment,
                                        borderRadius: BorderRadius.circular(14),
                                        border: Border.all(
                                          color: selected == null
                                              ? journal.sageBorder
                                              : Colors.transparent,
                                          width: 0.8,
                                        ),
                                      ),
                                      child: Text(
                                        '本月',
                                        style: journal.pillLabel.copyWith(
                                          fontSize: 12,
                                          color:
                                              selected == null && journal.isDark
                                                  ? journal.accent
                                                  : journal.ink,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          );

                          const infoBtn = JournalInfoButton(
                            title: '日历统计与圆点说明',
                            items: [
                              '蓝点表示作业或课堂任务，橙点表示考试或考试通知，绿点表示个人待办；超过 3 项时显示“+”。',
                              '考试按开考日展示，作业与课堂任务按截止日展示，均使用北京时间。',
                              '今天使用蓝色加粗数字标记，带圆圈的是所选日期。',
                              '左右滑动可切换月份；上滑或轻点底部横条可收拢为单周视图。',
                            ],
                          );

                          final previous = IconButton(
                            tooltip: '上个月',
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(
                                minWidth: 48, minHeight: 48),
                            onPressed: () => move(-1),
                            icon: const Icon(Icons.chevron_left_rounded),
                          );
                          final next = IconButton(
                            tooltip: '下个月',
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(
                                minWidth: 48, minHeight: 48),
                            onPressed: () => move(1),
                            icon: const Icon(Icons.chevron_right_rounded),
                          );

                          final controlsEstimate = 196.0 +
                              (todayPill != null ? 56.0 : 0.0) +
                              (textScaler.scale(12) - 12).clamp(0.0, 24.0) *
                                  2.5;
                          if (labelWidth + controlsEstimate <=
                              constraints.maxWidth) {
                            return Row(
                              key: const ValueKey('calendar-month-inline'),
                              children: [
                                Expanded(
                                  child: Align(
                                    alignment: Alignment.centerLeft,
                                    child: FittedBox(
                                      fit: BoxFit.scaleDown,
                                      alignment: Alignment.centerLeft,
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          previous,
                                          const SizedBox(width: 2),
                                          label,
                                          const SizedBox(width: 2),
                                          next,
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                                if (todayPill != null) ...[
                                  const SizedBox(width: 4),
                                  todayPill,
                                ],
                                const SizedBox(width: 4),
                                monthPill,
                                const SizedBox(width: 2),
                                infoBtn,
                              ],
                            );
                          }
                          return Column(
                            key: const ValueKey('calendar-month-stacked'),
                            children: [
                              Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [previous, next],
                                  ),
                                  Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      if (todayPill != null) ...[
                                        todayPill,
                                        const SizedBox(width: 4),
                                      ],
                                      monthPill,
                                      infoBtn,
                                    ],
                                  ),
                                ],
                              ),
                              Padding(
                                padding: const EdgeInsets.only(bottom: 4),
                                child: label,
                              ),
                            ],
                          );
                        },
                      ),
                      const SizedBox(height: 4),
                      Row(
                        children: [
                          for (final label in [
                            '日',
                            '一',
                            '二',
                            '三',
                            '四',
                            '五',
                            '六',
                          ])
                            Expanded(
                              child: Center(
                                child: Text(
                                  label,
                                  style: journal.metadata.copyWith(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Divider(
                        height: 0.6,
                        thickness: 0.6,
                        indent: 6,
                        endIndent: 6,
                        color: journal.divider,
                      ),
                      const SizedBox(height: 4),
                      AnimatedContainer(
                        key: const ValueKey('calendar-grid-viewport'),
                        duration: JournalMotion.duration(
                          context,
                          const Duration(milliseconds: 240),
                        ),
                        curve: JournalMotion.easeOut,
                        height: gridHeight,
                        clipBehavior: Clip.hardEdge,
                        decoration: const BoxDecoration(),
                        child: OverflowBox(
                          // Neighbouring months may need up to six rows while
                          // they slide in; render that full height and let the
                          // animated viewport clip to the current month.
                          minHeight: cellHeight,
                          maxHeight: _maxWeekRows * cellHeight,
                          alignment: Alignment.topCenter,
                          child: SizedBox(
                            height: _maxWeekRows * cellHeight,
                            child: PageView.builder(
                              controller: _pageController,
                              onPageChanged: (index) {
                                final nextMonth = _monthForPageIndex(index);
                                if (nextMonth.year == month.year &&
                                    nextMonth.month == month.month) {
                                  return;
                                }
                                setState(() {
                                  month = nextMonth;
                                  if (selected != null) {
                                    selected = (nextMonth.year == today.year &&
                                            nextMonth.month == today.month)
                                        ? today
                                        : DateTime(
                                            nextMonth.year, nextMonth.month, 1);
                                  }
                                });
                                _syncClawdEnvironment(notify: false);
                              },
                              itemBuilder: (context, index) {
                                final pageMonth = _monthForPageIndex(index);
                                return _buildMonthGrid(
                                  context,
                                  pageMonth: pageMonth,
                                  assignmentsByDay: assignmentsByDay,
                                  manualByDay: manualByDay,
                                  dayWorkloadCounts: dayWorkloadCounts,
                                  now: now,
                                  cellHeight: cellHeight,
                                );
                              },
                            ),
                          ),
                        ),
                      ),
                      Padding(
                        key: const ValueKey('calendar-dot-legend'),
                        padding: const EdgeInsets.only(top: 6, bottom: 2),
                        child: Wrap(
                          alignment: WrapAlignment.center,
                          spacing: 14,
                          runSpacing: 6,
                          children: [
                            _CalendarLegendDot(
                              color: journal.accent,
                              label: '作业',
                              textStyle:
                                  journal.metadata.copyWith(fontSize: 12),
                            ),
                            _CalendarLegendDot(
                              color: journal.examOrange,
                              label: '考试',
                              textStyle:
                                  journal.metadata.copyWith(fontSize: 12),
                            ),
                            _CalendarLegendDot(
                              color: journal.todoGreen,
                              label: '待办',
                              textStyle:
                                  journal.metadata.copyWith(fontSize: 12),
                            ),
                          ],
                        ),
                      ),
                      Semantics(
                        button: true,
                        label: _weekCollapsed ? '展开月视图' : '收拢为周视图',
                        onTap: () => _toggleWeekCollapse(),
                        excludeSemantics: true,
                        child: GestureDetector(
                          onVerticalDragEnd: (details) {
                            final v = details.primaryVelocity ?? 0;
                            if (v < -180) {
                              _toggleWeekCollapse(true);
                            } else if (v > 180) {
                              _toggleWeekCollapse(false);
                            }
                          },
                          child: InkWell(
                            key: const ValueKey('calendar-week-toggle'),
                            borderRadius: BorderRadius.circular(12),
                            onTap: () => _toggleWeekCollapse(),
                            child: SizedBox(
                              height: 44,
                              width: double.infinity,
                              child: Center(
                                child: Container(
                                  width: 34,
                                  height: 4.0,
                                  decoration: BoxDecoration(
                                    color: journal.isDark
                                        ? journal.subtle.withValues(alpha: 0.58)
                                        : journal.ruleStrong,
                                    borderRadius: BorderRadius.circular(2),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
              Padding(
                padding: const EdgeInsets.only(top: 18, bottom: 8, left: 2),
                child: Builder(builder: (context) {
                  final heading = Text(
                    selected == null
                        ? '本月议程'
                        : '${DateFormat('M月d日').format(selected!)} · 议程',
                    style: journal.section,
                  );
                  final canQuickAdd =
                      widget.store.notebook.entries.length < 500;
                  final targetDay = selected ??
                      ((month.year == today.year && month.month == today.month)
                          ? today
                          : DateTime(month.year, month.month, 1));
                  final quickAddBtn = JournalPillButton(
                    key: const ValueKey('calendar-quick-add-entry'),
                    label: '+ 记一条',
                    onPressed: canQuickAdd
                        ? () {
                            JournalMotion.tap(widget.store.display);
                            final router = GoRouter.maybeOf(context);
                            if (router != null) {
                              final dayParam =
                                  DateFormat('yyyy-MM-dd').format(targetDay);
                              router.push('/calendar/new?day=$dayParam');
                            } else {
                              Navigator.of(context, rootNavigator: true).push(
                                MaterialPageRoute<void>(
                                  builder: (_) => ManualEntryEditor(
                                    store: widget.store,
                                    initialDay: targetDay,
                                    routeScope: '/calendar',
                                  ),
                                ),
                              );
                            }
                          }
                        : null,
                  );
                  return LayoutBuilder(
                    builder: (context, constraints) {
                      if (!JournalLayout.isLargeText(context) &&
                          constraints.maxWidth >= 240) {
                        return Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            Expanded(child: heading),
                            const SizedBox(width: 8),
                            quickAddBtn,
                          ],
                        );
                      }
                      return Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 8,
                        runSpacing: 6,
                        children: [heading, quickAddBtn],
                      );
                    },
                  );
                }),
              ),
              if (agenda.isEmpty && manualAgenda.isEmpty)
                JournalGroupedCard(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 18),
                  children: [
                    Text(
                      widget.store.syncReport.phase == SyncPhase.failed
                          ? '本次读取失败，请到同步详情重试'
                          : widget.store.lastSyncAt == null && all.isEmpty
                              ? '尚未获取作业，请先同步'
                              : '所选范围没有已知日期的课业',
                      style: journal.metadata.copyWith(fontSize: 13.5),
                    ),
                  ],
                )
              else
                JournalGroupedCard(
                  dividerIndent: 16,
                  children: [
                    for (final a in agenda)
                      Builder(builder: (context) {
                        final planDay = PersonalWorkspace.dayKey(now);
                        final inTodayPlan = widget.store.personal.plans.any(
                          (p) => p.day == planDay && p.assignmentId == a.id,
                        );
                        final canPin = widget.store.canTogglePin(a);
                        final isPinned = widget.store.isPinned(a);
                        return JournalSwipeTile(
                          key: ValueKey('calendar-swipe-${a.id}'),
                          displayPrefs: widget.store.display,
                          rightAction: widget.store.isEffectivelyCompleted(a)
                              ? null
                              : JournalSwipeAction(
                                  label: inTodayPlan ? '移出计划' : '今日计划',
                                  icon: inTodayPlan
                                      ? Icons.playlist_remove_rounded
                                      : Icons.playlist_add_check_rounded,
                                  color: journal.accent,
                                  backgroundColor: journal.sage,
                                  onTrigger: () =>
                                      unawaited(_toggleTodayPlan(a)),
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
                                  onTrigger: () => unawaited(_togglePin(a)),
                                ),
                          child: AssignmentCard(
                            assignment: a,
                            examSources: courseSources,
                            displayIndex: displayIndex,
                            courseworkEntry: widget.store.courseworkEntryFor(a),
                            now: now,
                            compact: widget.store.display.compact,
                            countdown: widget.store.display.countdown,
                            showFullDeadline: selected == null,
                            showDivider: false,
                            contentPadding:
                                const EdgeInsets.symmetric(horizontal: 14),
                            onTap: () => context.push(
                                '/assignments/${Uri.encodeComponent(a.id)}'),
                          ),
                        );
                      }),
                    for (final e in manualAgenda)
                      Builder(builder: (rowContext) {
                        final canPin = widget.store.canToggleManualPin(e);
                        final isPinned = widget.store.isManualPinned(e);
                        return JournalSwipeTile(
                          key: ValueKey('calendar-manual-swipe-${e.id}'),
                          displayPrefs: widget.store.display,
                          enabled: !_manualBusy,
                          rightAction: e.done
                              ? JournalSwipeAction(
                                  label: '恢复未完成',
                                  icon: Icons.undo_rounded,
                                  color: journal.accent,
                                  backgroundColor: journal.sage,
                                  onTrigger: () =>
                                      unawaited(_toggleManualDoneWithUndo(e)),
                                )
                              : JournalSwipeAction(
                                  label: '标记完成',
                                  icon: Icons.check_rounded,
                                  color: journal.todoGreen,
                                  backgroundColor: journal.todoGreenBg,
                                  onTrigger: () =>
                                      unawaited(_toggleManualDoneWithUndo(e)),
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
                                  onTrigger: () =>
                                      unawaited(_toggleManualPinWithUndo(e)),
                                ),
                          child: ManualAgendaEntryRow(
                            entry: e,
                            now: now,
                            busy: _manualBusy,
                            toggleButtonKey:
                                ValueKey('calendar-manual-toggle-${e.id}'),
                            onToggleDone: () =>
                                unawaited(_toggleManualDoneWithUndo(e)),
                            onTap: () => _openManualDetail(e),
                            onLongPress: () =>
                                unawaited(_openManualEntryMenu(rowContext, e)),
                          ),
                        );
                      }),
                  ],
                ),
              if (noDeadlineCount > 0 || pendingDeadlineCount > 0) ...[
                Padding(
                  padding: const EdgeInsets.only(top: 20, bottom: 8, left: 2),
                  child: Text('待核对课业', style: journal.section),
                ),
                JournalGroupedCard(
                  dividerIndent: 48,
                  children: [
                    if (noDeadlineCount > 0)
                      _buildRecoveryRow(
                        key: const ValueKey('calendar-no-deadline-scope'),
                        icon: Icons.event_busy_outlined,
                        label: '无截止日期',
                        count: noDeadlineCount,
                        color: journal.ink,
                        journal: journal,
                        onTap: () => context.go(_recoveryLocation(
                            AssignmentRecoveryScope.noDeadline)),
                      ),
                    if (pendingDeadlineCount > 0)
                      _buildRecoveryRow(
                        key: const ValueKey('calendar-deadline-pending-scope'),
                        icon: Icons.help_outline_rounded,
                        label: '截止时间未知',
                        count: pendingDeadlineCount,
                        color: journal.ochre,
                        journal: journal,
                        onTap: () => context.go(_recoveryLocation(
                            AssignmentRecoveryScope.deadlinePending)),
                      ),
                  ],
                ),
              ],
            ],
          );
          return Stack(
            key: _stackKey,
            children: [
              NotificationListener<ScrollNotification>(
                onNotification: (notification) {
                  if (notification.depth != 0 ||
                      notification.metrics.axis != Axis.vertical) {
                    return false;
                  }
                  if (notification is ScrollUpdateNotification &&
                      (notification.scrollDelta ?? 0.0).abs() > 0.5) {
                    final active = controller.activeBubble;
                    if (active != null &&
                        active.tab == ClawdPrimaryTab.calendar) {
                      controller.dismissBubble();
                    }
                  } else if (notification is ScrollEndNotification) {
                    _measureCameoAnchorNow();
                  }
                  return false;
                },
                child: listView,
              ),
              Positioned.fill(
                child: AnimatedBuilder(
                  animation: Listenable.merge(
                    [controller, _cameoAnchor, _scrollOffset],
                  ),
                  builder: (context, _) {
                    final bubble = controller.activeBubble;
                    if (!showCameo ||
                        busy ||
                        controller.isSyncing ||
                        controller.hasSyncErrorOrPending ||
                        bubble == null ||
                        bubble.tab != ClawdPrimaryTab.calendar) {
                      return const SizedBox.shrink();
                    }
                    final screenW = MediaQuery.sizeOf(context).width;
                    final maxW =
                        math.min(210.0, math.max(96.0, screenW - 32.0));
                    final anchor = _cameoAnchor.value;
                    return ClawdAnchoredSpeechBubble(
                      bubbleKey: const ValueKey('clawd-speech-bubble'),
                      message: bubble,
                      anchorX: anchor.dx,
                      top: math.max(
                        8.0,
                        anchor.dy - _scrollOffset.value + 4.0,
                      ),
                      minLeft: 16.0,
                      safeRight: math.max(16.0, screenW - 16.0),
                      maxWidth: maxW,
                      pointerDirection: ClawdBubblePointerDirection.up,
                      onTap: controller.onBubbleTapped,
                    );
                  },
                ),
              ),
            ],
          );
        },
      );

  Widget _buildMonthGrid(
    BuildContext context, {
    required DateTime pageMonth,
    required Map<DateTime, List<Assignment>> assignmentsByDay,
    required Map<DateTime, List<ManualEntry>> manualByDay,
    required Map<DateTime, int> dayWorkloadCounts,
    required DateTime now,
    required double cellHeight,
  }) {
    final days = DateTime(pageMonth.year, pageMonth.month + 1, 0).day;
    final leading = pageMonth.weekday % 7;
    final totalRows = (leading + days + 6) ~/ 7;

    int activeRow = 0;
    if (_weekCollapsed) {
      final anchorDay = (selected != null &&
              selected!.year == pageMonth.year &&
              selected!.month == pageMonth.month)
          ? selected!.day
          : (today.year == pageMonth.year && today.month == pageMonth.month)
              ? today.day
              : 1;
      activeRow = ((leading + anchorDay - 1) ~/ 7).clamp(0, totalRows - 1);
    }

    final rowIndices =
        _weekCollapsed ? [activeRow] : [for (var r = 0; r < totalRows; r++) r];

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final row in rowIndices)
          Row(
            children: [
              for (var col = 0; col < 7; col++)
                Expanded(
                  child: _buildDayCell(
                    context,
                    pageMonth: pageMonth,
                    day: row * 7 + col - leading + 1,
                    daysInMonth: days,
                    assignmentsByDay: assignmentsByDay,
                    manualByDay: manualByDay,
                    dayWorkloadCounts: dayWorkloadCounts,
                    now: now,
                    cellHeight: cellHeight,
                  ),
                ),
            ],
          ),
      ],
    );
  }

  Widget _buildDayCell(
    BuildContext context, {
    required DateTime pageMonth,
    required int day,
    required int daysInMonth,
    required Map<DateTime, List<Assignment>> assignmentsByDay,
    required Map<DateTime, List<ManualEntry>> manualByDay,
    required Map<DateTime, int> dayWorkloadCounts,
    required DateTime now,
    required double cellHeight,
  }) {
    if (day < 1 || day > daysInMonth) {
      return SizedBox(height: cellHeight);
    }
    final journal = Journal.of(context);
    final date = DateTime(pageMonth.year, pageMonth.month, day);
    final items = assignmentsByDay[date] ?? const [];
    final unknown =
        items.where((a) => !a.isExam && !a.isPendingConfirmed).length;
    final exams = items.where((a) => a.isExam).length;
    final manualEntries = manualByDay[date] ?? const <ManualEntry>[];
    final manualExams =
        manualEntries.where((e) => e.kind == ManualEntry.kindExam).length;
    final personalCount = manualEntries.length;
    final homeworkCount = items.length - exams;
    final examCount = exams + manualExams;
    final todoCount = personalCount - manualExams;
    final activeCount = dayWorkloadCounts[date] ?? 0;
    final isBusy = CalendarDayWorkload.isBusyCount(activeCount);
    final isSelected = selected == date;
    final isToday = date == today;

    final categoryCounts = <int>[homeworkCount, examCount, todoCount];
    final categoryColors = <Color>[
      journal.accent,
      journal.examOrange,
      journal.todoGreen,
    ];
    final allocated = <int>[0, 0, 0];
    var allocatedTotal = 0;
    for (var i = 0; i < categoryCounts.length && allocatedTotal < 3; i++) {
      if (categoryCounts[i] > 0) {
        allocated[i] = 1;
        allocatedTotal++;
      }
    }
    while (allocatedTotal < 3) {
      var added = false;
      for (var i = 0; i < categoryCounts.length && allocatedTotal < 3; i++) {
        if (allocated[i] < categoryCounts[i]) {
          allocated[i]++;
          allocatedTotal++;
          added = true;
        }
      }
      if (!added) break;
    }
    final dots = <Color>[
      for (var i = 0; i < allocated.length; i++)
        for (var j = 0; j < allocated[i]; j++) categoryColors[i],
    ];
    final totalEvents = homeworkCount + examCount + todoCount;
    final hasMoreDots = totalEvents > 3;

    final circleSize =
        (MediaQuery.textScalerOf(context).scale(14) * 1.9).clamp(32.0, 46.0);
    return Semantics(
      label:
          '${pageMonth.month}月$day日${isToday ? '，今天' : ''}，${items.length - unknown - exams}份待交，$unknown份待确认，$exams项考试或考试通知，$personalCount项个人安排${isBusy ? '，安排较满（共$activeCount项）' : ''}',
      selected: isSelected,
      button: true,
      onTap: () {
        JournalMotion.tap(widget.store.display);
        setState(() => selected = date);
        _syncClawdEnvironment(notify: false);
      },
      excludeSemantics: true,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: () {
            JournalMotion.tap(widget.store.display);
            setState(() => selected = date);
            _syncClawdEnvironment(notify: false);
          },
          borderRadius: BorderRadius.circular(12),
          child: SizedBox(
            height: cellHeight,
            child: Container(
              key: ValueKey(
                  'calendar-day-${pageMonth.year}-${pageMonth.month}-$day'),
              margin: const EdgeInsets.symmetric(horizontal: 2, vertical: 1.5),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  AnimatedContainer(
                    duration: JournalMotion.duration(
                      context,
                      const Duration(milliseconds: 160),
                    ),
                    curve: JournalMotion.easeOut,
                    width: circleSize,
                    height: circleSize,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: isSelected ? journal.sage : Colors.transparent,
                      border: isSelected
                          ? Border.all(color: journal.sageBorder, width: 1.0)
                          : null,
                    ),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        '$day',
                        maxLines: 1,
                        softWrap: false,
                        style: _dateStyle.copyWith(
                          fontFamily: journal.fontFamily,
                          fontFamilyFallback: Journal.bodyFallback,
                          color: isToday ? journal.accent : journal.ink,
                          fontWeight: isSelected || isToday
                              ? FontWeight.w700
                              : FontWeight.w500,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 2),
                  SizedBox(
                    height: 7,
                    child: dots.isEmpty
                        ? const SizedBox.shrink()
                        : FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Row(
                              key: ValueKey('calendar-dots-$day'),
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                for (var i = 0; i < dots.length; i++) ...[
                                  if (i > 0) const SizedBox(width: 2.5),
                                  Container(
                                    width: 4.5,
                                    height: 4.5,
                                    decoration: BoxDecoration(
                                      color: dots[i],
                                      shape: BoxShape.circle,
                                    ),
                                  ),
                                ],
                                if (hasMoreDots) ...[
                                  const SizedBox(width: 2),
                                  Text(
                                    '+',
                                    key:
                                        ValueKey('calendar-dots-overflow-$day'),
                                    style: journal.metadata.copyWith(
                                      fontSize: 9.5,
                                      height: 1.0,
                                      fontWeight: FontWeight.w700,
                                      color: journal.muted,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildRecoveryRow({
    required Key key,
    required IconData icon,
    required String label,
    required int count,
    required Color color,
    required JournalPalette journal,
    required VoidCallback onTap,
  }) =>
      Material(
        type: MaterialType.transparency,
        child: InkWell(
          key: key,
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
              child: Row(
                children: [
                  Icon(icon, size: 19, color: color),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      label,
                      style: journal.entryTitle.copyWith(color: color),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    '$count 项',
                    style: journal.metadata.copyWith(
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  const SizedBox(width: 2),
                  Icon(
                    Icons.chevron_right_rounded,
                    size: 18,
                    color: journal.muted,
                  ),
                ],
              ),
            ),
          ),
        ),
      );

  String _recoveryLocation(AssignmentRecoveryScope scope) =>
      Uri(path: '/assignments', queryParameters: {
        AssignmentRecoveryScope.queryParameter: scope.queryValue,
      }).toString();

  double _calendarCellHeight(TextScaler textScaler) {
    final circleSize = (textScaler.scale(14) * 1.9).clamp(32.0, 46.0);
    // Circle + 2dp gap + 7dp dot row + 3dp vertical margin; cells keep a
    // 48dp touch target.
    return math.max(48.0, circleSize + 12.0);
  }
}

class _CalendarLegendDot extends StatelessWidget {
  const _CalendarLegendDot({
    required this.color,
    required this.label,
    required this.textStyle,
  });

  final Color color;
  final String label;
  final TextStyle textStyle;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 6,
          height: 6,
          decoration: BoxDecoration(
            color: color,
            shape: BoxShape.circle,
          ),
        ),
        const SizedBox(width: 5),
        Text(label, style: textStyle),
      ],
    );
  }
}

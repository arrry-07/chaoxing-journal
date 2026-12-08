import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart' hide TextDirection;

import '../app/journal.dart';
import '../app/journal_motion.dart';
import '../app/transient_feedback.dart';
import 'package:journal_core/journal_core.dart';
import '../app/clawd_companion_controller.dart';
import '../domain/scope/journal_scope.dart';
import 'assignment_list_screen.dart';
import 'daily_plan_screen.dart';
import 'manual_entry_detail_screen.dart';
import 'manual_entry_editor_screen.dart';
import 'widgets/assignment_card.dart';
import 'widgets/campus_agenda_tile.dart';
import 'widgets/clawd_speech_bubble.dart';
import 'widgets/clawd_title_stage.dart';
import 'widgets/journal_buttons.dart';
import 'widgets/journal_context_menu.dart';
import 'widgets/journal_grouped_card.dart';
import 'widgets/journal_info_popover.dart';
import 'widgets/journal_sliver_grouped_card.dart';
import 'widgets/journal_swipe_tile.dart';
import 'widgets/manual_agenda_entry_row.dart';

class CalendarScreen extends StatefulWidget {
  const CalendarScreen({
    super.key,
    this.home,
    this.notebook,
    this.sync,
    this.display,
    this.reminders,
    this.campusController,
    this.clock,
  });
  final HomeCourseworkFeed? home;
  final ManualNotebookActions? notebook;
  final SyncStatusFeed? sync;
  final DisplayPreferencesActions? display;
  final ReminderSettingsActions? reminders;
  final CampusController? campusController;
  final DateTime Function()? clock;
  @override
  State<CalendarScreen> createState() => _CalendarScreenState();
}

class _CalendarScreenState extends State<CalendarScreen>
    with WidgetsBindingObserver {
  static const int _basePageIndex = 1200;
  static const int _baseWeekPageIndex = 1200;
  static const int _maxWeekRows = 6;

  HomeCourseworkFeed? _homeRef;
  ManualNotebookActions? _notebookRef;
  SyncStatusFeed? _syncRef;
  DisplayPreferencesActions? _displayRef;
  ReminderSettingsActions? _remindersRef;
  CampusController? _campusRef;
  Listenable? _boundListenable;
  Timer? _clock;
  late DateTime _now;
  late DateTime today;
  late DateTime _baseMonth;
  late DateTime _baseWeekStart;
  late DateTime month;
  late PageController _pageController;
  late PageController _weekPageController;
  DateTime? selected;
  DateTime? _weekAnchorDate;
  bool _weekCollapsed = false;
  bool _suppressPageChange = false;
  bool _refreshing = false;
  String? _refreshMessage;
  ClawdCompanionController? _clawdController;
  ClawdCompanionController? _localClawdController;
  final GlobalKey _cameoKey = GlobalKey();
  final GlobalKey _titleRowKey = GlobalKey();
  final GlobalKey _stackKey = GlobalKey();
  final ScrollController _scrollController = ScrollController();
  final ValueNotifier<double> _scrollOffset = ValueNotifier<double>(0.0);
  final ValueNotifier<Offset> _cameoAnchor = ValueNotifier<Offset>(
    const Offset(156.0, 48.0),
  );
  int _lastAccountEpoch = 0;
  String? _lastAccountHash;
  String? _lastAccount;
  bool _wasAuthenticated = false;
  bool _appResumed = true;
  bool _tickerEnabled = true;
  bool _isCurrentRoute = true;
  bool _reducedMotion = false;
  bool _manualBusy = false;
  bool _cameoMeasureScheduled = false;
  final _feedback = TransientFeedbackController();

  HomeCourseworkFeed get _home =>
      _homeRef ?? widget.home ?? JournalScope.readHomeOf(context);
  ManualNotebookActions get _notebook =>
      _notebookRef ?? widget.notebook ?? JournalScope.readNotebookOf(context);
  SyncStatusFeed get _sync =>
      _syncRef ?? widget.sync ?? JournalScope.readSyncOf(context);
  DisplayPreferencesActions get _display =>
      _displayRef ?? widget.display ?? JournalScope.readDisplayOf(context);
  ReminderSettingsActions? get _reminders =>
      _remindersRef ??
      widget.reminders ??
      JournalScope.maybeReadOf(context)?.reminders;
  CampusController? get _campusController =>
      _campusRef ??
      widget.campusController ??
      JournalScope.readCampusOf(context);

  bool _bindDependencies({required bool subscribeContext}) {
    final nextHome =
        widget.home ??
        (subscribeContext
            ? JournalScope.homeOf(context)
            : JournalScope.readHomeOf(context));
    final nextNotebook =
        widget.notebook ??
        (subscribeContext
            ? JournalScope.notebookOf(context)
            : JournalScope.readNotebookOf(context));
    final nextSync =
        widget.sync ??
        (subscribeContext
            ? JournalScope.syncOf(context)
            : JournalScope.readSyncOf(context));
    final nextDisplay =
        widget.display ??
        (subscribeContext
            ? JournalScope.displayOf(context)
            : JournalScope.readDisplayOf(context));
    final nextReminders =
        widget.reminders ??
        (subscribeContext
            ? JournalScope.maybeOf(context)?.reminders
            : JournalScope.maybeReadOf(context)?.reminders);
    final nextCampus =
        widget.campusController ??
        (subscribeContext
            ? JournalScope.maybeCampusOf(context)
            : JournalScope.readCampusOf(context));
    _remindersRef = nextReminders;
    _campusRef = nextCampus;
    final changed =
        _boundListenable == null ||
        !identical(_homeRef, nextHome) ||
        !identical(_notebookRef, nextNotebook) ||
        !identical(_syncRef, nextSync) ||
        !identical(_displayRef, nextDisplay);
    if (!changed) return false;
    _boundListenable?.removeListener(_onStoreChanged);
    _homeRef = nextHome;
    _notebookRef = nextNotebook;
    _syncRef = nextSync;
    _displayRef = nextDisplay;
    _boundListenable = Listenable.merge(<Listenable>[
      nextHome.listenable,
      nextNotebook.listenable,
      nextSync.listenable,
      nextDisplay.displayListenable,
    ])..addListener(_onStoreChanged);
    return true;
  }

  // Cached calendar aggregation (UI-091) keyed by store data references & minute.
  _CalendarDataCache? _calendarDataCache;
  // Single-slot month label width cache (UI-091) to avoid TextPainter per build.
  String? _cachedMonthLabelText;
  double? _cachedMonthTextScale;
  String? _cachedMonthFontFamily;
  double? _cachedMonthFontSize;
  double _cachedMonthLabelWidth = 0.0;

  _CalendarDataCache _resolveCalendarData(DateTime now) {
    final home = _home;
    final courseSources = home.courseAssignments;
    final displayIndex = home.homeDisplayIndex;
    final coursework = home.courseworkState;
    final notebookEntries = _notebook.notebook.entries;
    final nowMinute = now.millisecondsSinceEpoch ~/ 60000;
    final campus = _campusController;
    final campusKey = (
      campus,
      campus?.campusBindingEpoch,
      campus?.campusRevision,
    );
    final cached = _calendarDataCache;
    if (cached != null &&
        identical(cached.courseSources, courseSources) &&
        identical(cached.displayIndex, displayIndex) &&
        identical(cached.coursework, coursework) &&
        identical(cached.notebookEntries, notebookEntries) &&
        cached.nowMinute == nowMinute &&
        cached.campusKey == campusKey) {
      return cached;
    }
    final all = AssignmentQuery.projectDisplay(
      courseSources,
      index: displayIndex,
    );
    final assignmentsByDay = AssignmentQuery.groupCalendarByDay(
      all,
      now,
      coursework: coursework,
    );
    final manualByDay = <DateTime, List<ManualEntry>>{};
    for (final entry in notebookEntries) {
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
    final campusByDay = <DateTime, List<CampusEntry>>{};
    for (final event in campus?.events ?? const <CampusEntry>[]) {
      final at = event.alertAt;
      if (at == null || event.completed) continue;
      final day = AssignmentQuery.dayKey(at);
      (campusByDay[day] ??= []).add(event);
    }
    for (final rows in campusByDay.values) {
      rows.sort((a, b) => a.alertAt!.compareTo(b.alertAt!));
    }
    final noDeadlineCount = all
        .where(
          (a) => AssignmentRecoveryScope.noDeadline.matches(
            a,
            now,
            coursework: coursework,
          ),
        )
        .length;
    final pendingDeadlineCount = all
        .where(
          (a) => AssignmentRecoveryScope.deadlinePending.matches(
            a,
            now,
            coursework: coursework,
          ),
        )
        .length;
    final next = _CalendarDataCache(
      courseSources: courseSources,
      displayIndex: displayIndex,
      coursework: coursework,
      notebookEntries: notebookEntries,
      nowMinute: nowMinute,
      campusKey: campusKey,
      campusByDay: campusByDay,
      all: all,
      assignmentsByDay: assignmentsByDay,
      manualByDay: manualByDay,
      dayWorkloadCounts: dayWorkloadCounts,
      noDeadlineCount: noDeadlineCount,
      pendingDeadlineCount: pendingDeadlineCount,
    );
    _calendarDataCache = next;
    return next;
  }

  double _measureMonthLabelWidth(
    String monthLabelText,
    TextStyle style,
    TextDirection direction,
    TextScaler textScaler,
  ) {
    final scaleKey = textScaler.scale(14.0);
    if (_cachedMonthLabelText == monthLabelText &&
        _cachedMonthTextScale == scaleKey &&
        _cachedMonthFontFamily == style.fontFamily &&
        _cachedMonthFontSize == style.fontSize) {
      return _cachedMonthLabelWidth;
    }
    final painter = TextPainter(
      text: TextSpan(text: monthLabelText, style: style),
      textDirection: direction,
      textScaler: textScaler,
    )..layout();
    final width = painter.width;
    painter.dispose();
    _cachedMonthLabelText = monthLabelText;
    _cachedMonthTextScale = scaleKey;
    _cachedMonthFontFamily = style.fontFamily;
    _cachedMonthFontSize = style.fontSize;
    _cachedMonthLabelWidth = width;
    return width;
  }

  ClawdCompanionController _ensureClawdController() {
    if (_clawdController != null) return _clawdController!;
    return _localClawdController ??= ClawdCompanionController(
      clock: widget.clock,
    );
  }

  ClawdPageContextSnapshot _buildCalendarSnapshot() {
    final data = _resolveCalendarData(_now);
    final assignmentsByDay = data.assignmentsByDay;
    final manualByDay = data.manualByDay;
    final selectedDay = selected;
    final daysInMonth = DateTime(month.year, month.month + 1, 0).day;
    var monthItemCount = 0;
    for (var d = 1; d <= daysInMonth; d++) {
      final dayKey = DateTime(month.year, month.month, d);
      monthItemCount +=
          (assignmentsByDay[dayKey]?.length ?? 0) +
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
    final busy =
        _refreshing ||
        _sync.isLoading ||
        _sync.syncReport.phase == SyncPhase.running;
    final hasError = ClawdCompanionController.resolveHasBlockingSyncNotice(
      _sync,
      localBusy: _refreshing,
    );
    controller.updateEnvironment(
      displayPrefs: _display.display,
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
    final home = _home;
    final epochChanged = _lastAccountEpoch != home.accountEpoch;
    final hashChanged = _lastAccountHash != home.accountHash;
    final accountChanged = _lastAccount != home.account;
    final loggedOut = _wasAuthenticated && !home.isAuthenticated;
    if (epochChanged || hashChanged || accountChanged || loggedOut) {
      _feedback.dismiss();
      _lastAccountEpoch = home.accountEpoch;
      _lastAccountHash = home.accountHash;
      _lastAccount = home.account;
      _wasAuthenticated = home.isAuthenticated;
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
      bottomInStack = math.max(
        bottomInStack,
        rowTopLeft.dy + rowBox.size.height,
      );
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
    if (_cameoMeasureScheduled) return;
    _cameoMeasureScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _cameoMeasureScheduled = false;
      _measureCameoAnchorNow();
    });
  }

  @override
  void initState() {
    super.initState();
    _appResumed =
        (WidgetsBinding.instance.lifecycleState ?? AppLifecycleState.resumed) ==
        AppLifecycleState.resumed;
    _bindDependencies(subscribeContext: false);
    final home = _home;
    _lastAccountEpoch = home.accountEpoch;
    _lastAccountHash = home.accountHash;
    _lastAccount = home.account;
    _wasAuthenticated = home.isAuthenticated;
    WidgetsBinding.instance.addObserver(this);
    _now = widget.clock?.call() ?? DateTime.now();
    today = AssignmentQuery.dayKey(_now);
    _baseMonth = DateTime(today.year, today.month);
    _baseWeekStart = _startOfWeek(today);
    month = _baseMonth;
    selected = today;
    _weekAnchorDate = today;
    _scrollController.addListener(_onScroll);
    _pageController = PageController(initialPage: _basePageIndex);
    _weekPageController = PageController(initialPage: _baseWeekPageIndex);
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
    final rebound = _bindDependencies(subscribeContext: true);
    if (rebound) {
      final home = _home;
      if (_lastAccountEpoch != home.accountEpoch ||
          _lastAccountHash != home.accountHash ||
          _lastAccount != home.account ||
          (_wasAuthenticated && !home.isAuthenticated)) {
        _feedback.dismiss();
        _lastAccountEpoch = home.accountEpoch;
        _lastAccountHash = home.accountHash;
        _lastAccount = home.account;
        _wasAuthenticated = home.isAuthenticated;
        _localClawdController?.resetForAccountChange();
      }
    }
    _isCurrentRoute = ModalRoute.of(context)?.isCurrent ?? true;
    _tickerEnabled = TickerMode.valuesOf(context).enabled;
    _reducedMotion = JournalMotion.isReducedMotion(context);
    final scoped = ClawdCompanionScope.maybeOf(context);
    _clawdController =
        scoped ??
        (_localClawdController ??= ClawdCompanionController(
          clock: widget.clock,
        ));
    _syncClawdEnvironment(notify: false);
  }

  @override
  void didUpdateWidget(covariant CalendarScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_bindDependencies(subscribeContext: false)) {
      _feedback.dismiss();
      final home = _home;
      _lastAccountEpoch = home.accountEpoch;
      _lastAccountHash = home.accountHash;
      _lastAccount = home.account;
      _wasAuthenticated = home.isAuthenticated;
      _localClawdController?.resetForAccountChange();
      _syncClawdEnvironment();
    }
  }

  @override
  void dispose() {
    _boundListenable?.removeListener(_onStoreChanged);
    _boundListenable = null;
    _pageController.dispose();
    _weekPageController.dispose();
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

  static DateTime _startOfWeek(DateTime date) =>
      DateTime(date.year, date.month, date.day - (date.weekday % 7));

  int _pageIndexForMonth(DateTime target) =>
      _basePageIndex +
      (target.year - _baseMonth.year) * 12 +
      (target.month - _baseMonth.month);

  DateTime _monthForPageIndex(int index) =>
      DateTime(_baseMonth.year, _baseMonth.month + (index - _basePageIndex));

  int _weekPageIndexForDate(DateTime date) {
    final start = _startOfWeek(date);
    final diffDays = DateTime.utc(start.year, start.month, start.day)
        .difference(
          DateTime.utc(
            _baseWeekStart.year,
            _baseWeekStart.month,
            _baseWeekStart.day,
          ),
        )
        .inDays;
    return _baseWeekPageIndex + (diffDays ~/ 7);
  }

  DateTime _weekStartForPageIndex(int index) => DateTime(
    _baseWeekStart.year,
    _baseWeekStart.month,
    _baseWeekStart.day + (index - _baseWeekPageIndex) * 7,
  );

  DateTime _currentWeekAnchor() {
    if (selected != null) return selected!;
    if (_weekAnchorDate != null &&
        _weekAnchorDate!.year == month.year &&
        _weekAnchorDate!.month == month.month) {
      return _weekAnchorDate!;
    }
    if (today.year == month.year && today.month == month.month) {
      return today;
    }
    return DateTime(month.year, month.month, 1);
  }

  void _jumpPageController(
    PageController controller,
    int targetPage, {
    bool animate = false,
  }) {
    if (!controller.hasClients) return;
    if (animate && !JournalMotion.isReducedMotion(context)) {
      controller.animateToPage(
        targetPage,
        duration: const Duration(milliseconds: 260),
        curve: JournalMotion.easeOut,
      );
      return;
    }
    _suppressPageChange = true;
    try {
      controller.jumpToPage(targetPage);
    } finally {
      _suppressPageChange = false;
    }
  }

  void move(int delta) {
    final target = DateTime(month.year, month.month + delta);
    final targetDate = DateTime(target.year, target.month, 1);
    final targetPage = _pageIndexForMonth(target);
    final targetWeekPage = _weekPageIndexForDate(targetDate);
    setState(() {
      month = target;
      selected = targetDate;
      _weekAnchorDate = targetDate;
    });
    _syncClawdEnvironment(notify: false);
    if (_weekCollapsed) {
      _jumpPageController(_weekPageController, targetWeekPage);
    } else {
      _jumpPageController(_pageController, targetPage, animate: true);
    }
  }

  void _goToday() {
    JournalMotion.tap(_display.display);
    final target = DateTime(today.year, today.month);
    final targetPage = _pageIndexForMonth(target);
    final targetWeekPage = _weekPageIndexForDate(today);
    setState(() {
      month = target;
      selected = today;
      _weekAnchorDate = today;
    });
    _syncClawdEnvironment(notify: false);
    if (_weekCollapsed) {
      _jumpPageController(_weekPageController, targetWeekPage);
    } else {
      _jumpPageController(_pageController, targetPage, animate: true);
    }
  }

  void _toggleWeekCollapse([bool? collapsed]) {
    final next = collapsed ?? !_weekCollapsed;
    if (next == _weekCollapsed) return;
    JournalMotion.tap(_display.display);
    if (next) {
      final anchor = _currentWeekAnchor();
      final targetWeekPage = _weekPageIndexForDate(anchor);
      _weekPageController.dispose();
      _weekPageController = PageController(initialPage: targetWeekPage);
      setState(() {
        _weekCollapsed = true;
        _weekAnchorDate = anchor;
      });
    } else {
      final targetMonthPage = _pageIndexForMonth(month);
      _pageController.dispose();
      _pageController = PageController(initialPage: targetMonthPage);
      setState(() => _weekCollapsed = false);
    }
  }

  void _openSyncStatus() {
    JournalMotion.tap(_display.display);
    final router = GoRouter.maybeOf(context);
    if (router != null) {
      router.push('/sync');
    }
  }

  Future<void> _refresh() async {
    final sync = _sync;
    final home = _home;
    if (_refreshing || sync.isLoading) return;
    setState(() {
      _refreshing = true;
      _refreshMessage = null;
    });
    _syncClawdEnvironment();
    final before = sync.syncReport;
    final epoch = home.accountEpoch;
    try {
      await sync.syncAssignments();
      if (!mounted) return;
      final completedAt = widget.clock?.call() ?? DateTime.now();
      final report = sync.syncReport;
      final last = report.lastDataSuccessAt ?? sync.lastSyncAt;
      final formattedTime = DateFormat('HH:mm:ss').format(completedAt);
      final String message;
      switch (report.phase) {
        case SyncPhase.success:
          InteractionFeedback.triggerSyncDoneIfReady(
            prefs: _display.display,
            before: before,
            after: report,
            beforeEpoch: epoch,
            afterEpoch: home.accountEpoch,
            operationError: sync.operationError,
          );
          if (sync.operationError != null) {
            message = last == null
                ? '本次刷新失败，且没有可用的本机缓存；请到同步详情重试'
                : '本次刷新失败，已保留上次成功数据（${DateFormat('M月d日 HH:mm').format(last.toLocal())}）';
          } else if (sync.serviceWarnings.isNotEmpty) {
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
      final last = sync.lastSyncAt;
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
            ? SnackBarAction(label: actionLabel, onPressed: action)
            : null,
      ),
    );
  }

  Future<void> _toggleTodayPlan(Assignment assignment) async {
    final home = _home;
    final epoch = home.accountEpoch;
    final day = PersonalWorkspace.dayKey(
      widget.clock?.call() ?? DateTime.now(),
    );
    final existing = home.personal.plans
        .where((p) => p.day == day && p.assignmentId == assignment.id)
        .firstOrNull;
    final adding = existing == null;
    final ok = await home.savePersonal(
      (w) => w.withPlans(
        adding
            ? [
                ...w.plans.where(
                  (p) => p.day != day || p.assignmentId != assignment.id,
                ),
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
      JournalMotion.complete(_display.display);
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
                builder: (_) => DailyPlanScreen(home: _home, display: _display),
              ),
            );
          }
        },
      );
    } else {
      JournalMotion.tap(_display.display);
      final removedPlan = existing;
      _showFeedback(
        '已移出今日计划',
        actionLabel: '撤销',
        action: () {
          unawaited(() async {
            if (home.accountEpoch != epoch) return;
            final undone = await home.savePersonal(
              (w) => w.withPlans([
                ...w.plans.where(
                  (p) => p.day != day || p.assignmentId != assignment.id,
                ),
                removedPlan,
              ]),
              epoch,
            );
            if (!mounted || home.accountEpoch != epoch) return;
            if (!undone) {
              _showFeedback(home.operationError ?? '撤销失败，请稍后重试');
            }
          }());
        },
      );
    }
  }

  Future<void> _togglePin(Assignment assignment) async {
    final home = _home;
    if (!home.canTogglePin(assignment)) return;
    final epoch = home.accountEpoch;
    final ok = await home.togglePin(assignment);
    if (!mounted || !ok) return;
    final pinned = home.isPinned(assignment);
    JournalMotion.pin(_display.display, pinned: pinned);
    _showFeedback(
      pinned ? '已置顶' : '已取消置顶',
      actionLabel: '撤销',
      action: () {
        unawaited(() async {
          if (home.accountEpoch != epoch ||
              !home.canTogglePin(assignment) ||
              home.isPinned(assignment) != pinned) {
            return;
          }
          final undone = await home.togglePin(assignment);
          if (!mounted || home.accountEpoch != epoch) return;
          if (!undone) {
            _showFeedback(home.pinSaveError ?? '撤销失败，请稍后重试');
            return;
          }
          JournalMotion.pin(_display.display, pinned: !pinned);
        }());
      },
    );
  }

  Future<void> _toggleManualPinWithUndo(ManualEntry entry) async {
    final notebook = _notebook;
    if (_manualBusy || !notebook.canToggleManualPin(entry)) return;
    final epoch = notebook.accountEpoch;
    final pinned = !notebook.isManualPinned(entry);
    setState(() => _manualBusy = true);
    final ok = await notebook.toggleManualPin(entry);
    if (!mounted) return;
    setState(() => _manualBusy = false);
    if (!ok || notebook.isManualPinned(entry) != pinned) {
      _showFeedback(notebook.pinSaveError ?? '置顶状态保存失败，请稍后重试');
      return;
    }
    JournalMotion.pin(_display.display, pinned: pinned);
    _showFeedback(
      pinned ? '已置顶' : '已取消置顶',
      actionLabel: '撤销',
      action: () {
        unawaited(() async {
          if (notebook.accountEpoch != epoch ||
              !notebook.canToggleManualPin(entry) ||
              notebook.isManualPinned(entry) != pinned) {
            return;
          }
          final undone = await notebook.toggleManualPin(entry);
          if (!mounted || notebook.accountEpoch != epoch) return;
          if (!undone) {
            _showFeedback(notebook.pinSaveError ?? '撤销失败，请稍后重试');
            return;
          }
          JournalMotion.pin(_display.display, pinned: !pinned);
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
            notebook: _notebook,
            reminders: _reminders,
            display: _display,
            entryId: entry.id,
          ),
        ),
      );
    }
  }

  Future<void> _openManualEditor(ManualEntry entry) async {
    final router = GoRouter.maybeOf(context);
    if (router != null) {
      await router.push(
        '/assignments/manual/${Uri.encodeComponent(entry.id)}/edit',
      );
    } else {
      await Navigator.of(context, rootNavigator: true).push(
        MaterialPageRoute<void>(
          builder: (_) => ManualEntryEditor(
            notebook: _notebook,
            reminders: _reminders,
            display: _display,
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
    final canPin = _notebook.canToggleManualPin(entry);
    final isPinned = _notebook.isManualPinned(entry);
    await showJournalContextMenu(
      context: context,
      anchorRect: anchorRect,
      displayPrefs: _display.display,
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
    final notebook = _notebook;
    final epoch = notebook.accountEpoch;
    setState(() => _manualBusy = true);
    final nextDone = !entry.done;
    final ok = await notebook.saveNotebook(
      (n) => n.withEntries([
        for (final q in n.entries) q.id == entry.id ? q.completed(nextDone) : q,
      ]),
      epoch,
    );
    if (!mounted) return;
    setState(() => _manualBusy = false);
    if (!ok) {
      _showFeedback(notebook.operationError ?? '个人安排保存失败，请核对账号后重试');
      return;
    }
    final warnings = notebook.manualSaveWarnings;
    final warningSuffix = warnings.isEmpty ? '' : '；${warnings.join('；')}';
    if (nextDone) {
      JournalMotion.complete(_display.display);
    } else {
      JournalMotion.tap(_display.display);
    }
    _showFeedback(
      nextDone ? '已完成「${entry.title}」$warningSuffix' : '已恢复为未完成$warningSuffix',
      actionLabel: '撤销',
      action: () {
        if (notebook.accountEpoch != epoch) return;
        unawaited(
          notebook.saveNotebook(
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
    final notebook = _notebook;
    final epoch = notebook.accountEpoch;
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
    final ok = await notebook.saveNotebook(
      (n) => n.withEntries(n.entries.where((v) => v.id != entry.id).toList()),
      epoch,
    );
    if (!mounted) return;
    setState(() => _manualBusy = false);
    if (!ok) {
      _showFeedback(notebook.operationError ?? '个人安排保存失败，请核对账号后重试');
      return;
    }
    final warnings = notebook.manualSaveWarnings;
    final warningSuffix = warnings.isEmpty ? '' : '；${warnings.join('；')}';
    _showFeedback('已删除个人安排$warningSuffix');
  }

  @override
  Widget build(BuildContext context) {
    final campus =
        widget.campusController ?? JournalScope.maybeCampusOf(context);
    _campusRef = campus;
    return AnimatedBuilder(
      animation: campus == null
          ? _boundListenable!
          : Listenable.merge([_boundListenable!, campus]),
      builder: (context, _) {
        final journal = Journal.of(context);
        final home = _home;
        final notebook = _notebook;
        final sync = _sync;
        final display = _display;
        final now = _now;
        final aggregated = _resolveCalendarData(now);
        final coursework = aggregated.coursework;
        final courseSources = aggregated.courseSources;
        final displayIndex = aggregated.displayIndex;
        final all = aggregated.all;
        final assignmentsByDay = aggregated.assignmentsByDay;
        final manualByDay = aggregated.manualByDay;
        final campusByDay = aggregated.campusByDay;
        final dayWorkloadCounts = aggregated.dayWorkloadCounts;
        final noDeadlineCount = aggregated.noDeadlineCount;
        final pendingDeadlineCount = aggregated.pendingDeadlineCount;
        final selectedDay = selected;
        final List<Assignment> agenda;
        final List<ManualEntry> manualAgenda;
        final List<CampusEntry> campusAgenda;
        if (selectedDay == null) {
          final daysInMonth = DateTime(month.year, month.month + 1, 0).day;
          final days = [
            for (var day = 1; day <= daysInMonth; day++)
              DateTime(month.year, month.month, day),
          ];
          agenda = [for (final day in days) ...?assignmentsByDay[day]];
          manualAgenda = [for (final day in days) ...?manualByDay[day]];
          campusAgenda = [for (final day in days) ...?campusByDay[day]];
        } else {
          agenda = assignmentsByDay[selectedDay] ?? const [];
          manualAgenda = manualByDay[selectedDay] ?? const [];
          campusAgenda = campusByDay[selectedDay] ?? const [];
        }

        final textScaler = MediaQuery.textScalerOf(context);
        final cellHeight = _calendarCellHeight(textScaler);
        final isOffToday =
            selected != today ||
            month.year != today.year ||
            month.month != today.month;
        final busy =
            _refreshing ||
            sync.isLoading ||
            sync.syncReport.phase == SyncPhase.running;
        final effectiveLastSync =
            sync.syncReport.lastCurrentSuccessAt ?? sync.lastSyncAt;
        final syncStatusText = busy
            ? '正在刷新${effectiveLastSync == null ? '' : ' · 上次 ${DateFormat('M月d日 HH:mm').format(effectiveLastSync.toLocal())}'}…'
            : _refreshMessage ??
                  (effectiveLastSync == null
                      ? '尚未同步 · 当前显示本机记录'
                      : '上次同步 ${DateFormat('M月d日 HH:mm').format(effectiveLastSync.toLocal())}');

        final daysInMonth = DateTime(month.year, month.month + 1, 0).day;
        final leading = month.weekday % 7;
        final rowCount = (leading + daysInMonth + 6) ~/ 7;
        final gridHeight = _weekCollapsed ? cellHeight : rowCount * cellHeight;

        final controller = _ensureClawdController();
        final showCameo = display.display.showClawdOnSecondaryTabs;
        final selectedCount =
            agenda.length + manualAgenda.length + campusAgenda.length;
        var monthItemCount = selectedCount;
        if (selectedDay != null) {
          monthItemCount = 0;
          for (var d = 1; d <= daysInMonth; d++) {
            final dayKey = DateTime(month.year, month.month, d);
            monthItemCount +=
                (assignmentsByDay[dayKey]?.length ?? 0) +
                (manualByDay[dayKey]?.length ?? 0) +
                (campusByDay[dayKey]?.length ?? 0);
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

        final syncNeedsAttention =
            !busy &&
            (sync.syncReport.phase == SyncPhase.failed ||
                sync.syncReport.phase == SyncPhase.partial ||
                _refreshMessage?.contains('失败') == true ||
                _refreshMessage?.contains('部分完成') == true ||
                _refreshMessage?.contains('同步详情') == true);
        final syncStatusColor =
            _refreshMessage?.contains('失败') == true ||
                sync.syncReport.phase == SyncPhase.failed
            ? journal.berry
            : syncNeedsAttention
            ? journal.ochre
            : journal.muted;

        Widget buildHeaderBlock({required bool sleepOnScroll}) => Builder(
          builder: (context) {
            final titleWidget = JournalTabTitleScale(
              child: Text('课业日历', style: journal.tabTitle),
            );
            final cameoInner = KeyedSubtree(
              key: _cameoKey,
              child: ClawdTabCameo(
                key: const ValueKey('calendar-pixel-buddy'),
                controller: controller,
                snapshotBuilder: () {
                  _measureCameoAnchorNow();
                  return calendarSnapshot;
                },
              ),
            );
            final cameo = showCameo
                ? Padding(
                    padding: const EdgeInsets.only(left: 6),
                    child: sleepOnScroll
                        ? ValueListenableBuilder<double>(
                            valueListenable: _scrollOffset,
                            builder: (context, offset, child) => TickerMode(
                              enabled: offset < 96.0,
                              child: child!,
                            ),
                            child: cameoInner,
                          )
                        : cameoInner,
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
                      children: [titleWidget, if (cameo != null) cameo],
                    ),
                    Wrap(
                      spacing: 4,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [refreshBtn, agendaBtn],
                    ),
                  ],
                );
              },
            );
          },
        );

        final syncStatusRow = syncNeedsAttention
            ? Semantics(
                button: true,
                hint: '打开同步详情',
                child: Material(
                  type: MaterialType.transparency,
                  child: InkWell(
                    key: const ValueKey('calendar-sync-status-link'),
                    borderRadius: BorderRadius.circular(JournalRadius.sm),
                    onTap: _openSyncStatus,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 40),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          vertical: JournalSpacing.xs,
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                syncStatusText,
                                style: journal.metadata.copyWith(
                                  color: syncStatusColor,
                                ),
                              ),
                            ),
                            const SizedBox(width: JournalSpacing.xs),
                            Icon(
                              Icons.chevron_right_rounded,
                              size: 20,
                              color: syncStatusColor,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              )
            : Text(
                syncStatusText,
                style: journal.metadata.copyWith(color: syncStatusColor),
              );

        final calendarCard = JournalGroupedCard(
          padding: const EdgeInsets.fromLTRB(
            JournalSpacing.sm,
            JournalSpacing.sm,
            JournalSpacing.sm,
            6,
          ),
          children: [
            Column(
              children: [
                LayoutBuilder(
                  builder: (context, constraints) {
                    final monthLabelText = DateFormat('yyyy年M月').format(month);
                    final label = Text(
                      monthLabelText,
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: journal.section.copyWith(
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    );
                    final labelWidth = _measureMonthLabelWidth(
                      monthLabelText,
                      journal.section,
                      Directionality.of(context),
                      textScaler,
                    );

                    final todayPill = !isOffToday
                        ? null
                        : Semantics(
                            button: true,
                            label: '回今天',
                            excludeSemantics: true,
                            onTap: _goToday,
                            child: Material(
                              type: MaterialType.transparency,
                              child: InkWell(
                                borderRadius: JournalRadii.mdBorder,
                                onTap: _goToday,
                                child: ConstrainedBox(
                                  constraints: const BoxConstraints(
                                    minWidth: 48,
                                    minHeight: 48,
                                  ),
                                  child: Center(
                                    widthFactor: 1,
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 9,
                                        vertical: JournalSpacing.xs,
                                      ),
                                      decoration: BoxDecoration(
                                        color: journal.parchment,
                                        borderRadius: JournalRadii.mdBorder,
                                        border: Border.all(
                                          color: journal.controlBorder,
                                          width: 0.8,
                                        ),
                                      ),
                                      child: Text(
                                        '回今天',
                                        style: journal.badge.copyWith(
                                          color: journal.accent,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          );

                    void selectWholeMonth() {
                      JournalMotion.tap(display.display);
                      setState(() => selected = null);
                      _syncClawdEnvironment(notify: false);
                    }

                    final monthPill = Semantics(
                      button: true,
                      selected: selected == null,
                      label: '本月',
                      excludeSemantics: true,
                      onTap: selectWholeMonth,
                      child: Material(
                        type: MaterialType.transparency,
                        child: InkWell(
                          borderRadius: JournalRadii.mdBorder,
                          onTap: selectWholeMonth,
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(
                              minWidth: 48,
                              minHeight: 48,
                            ),
                            child: Center(
                              widthFactor: 1,
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 9,
                                  vertical: JournalSpacing.xs,
                                ),
                                decoration: BoxDecoration(
                                  color: selected == null
                                      ? journal.sage
                                      : journal.parchment,
                                  borderRadius: JournalRadii.mdBorder,
                                  border: Border.all(
                                    color: selected == null
                                        ? journal.sageBorder
                                        : Colors.transparent,
                                    width: 0.8,
                                  ),
                                ),
                                child: Text(
                                  '本月',
                                  style: journal.badge.copyWith(
                                    color: selected == null && journal.isDark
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
                        '圆点表示作业或课堂任务，菱形表示考试或考试通知，方块表示个人待办；超过 3 项时显示“+”。',
                        '考试按开考日展示，作业与课堂任务按截止日展示，均使用北京时间。',
                        '今天带外框与底杠标记，实心圆圈为所选日期；当天安排达到 3 项时会显示柔和暖底。',
                        '左右滑动可切换月份（收拢单周后按周切换）；上滑或轻点底部横条可切换周视图。',
                      ],
                    );

                    final previous = IconButton(
                      tooltip: '上个月',
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(
                        minWidth: 48,
                        minHeight: 48,
                      ),
                      onPressed: () => move(-1),
                      icon: const Icon(Icons.chevron_left_rounded),
                    );
                    final next = IconButton(
                      tooltip: '下个月',
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(
                        minWidth: 48,
                        minHeight: 48,
                      ),
                      onPressed: () => move(1),
                      icon: const Icon(Icons.chevron_right_rounded),
                    );

                    final controlsEstimate =
                        164.0 +
                        (todayPill != null ? 56.0 : 0.0) +
                        (textScaler.scale(12) - 12).clamp(0.0, 24.0) * 3.5;
                    if (labelWidth + controlsEstimate <= constraints.maxWidth) {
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
                                    const SizedBox(width: JournalSpacing.xxs),
                                    label,
                                    const SizedBox(width: JournalSpacing.xxs),
                                    next,
                                  ],
                                ),
                              ),
                            ),
                          ),
                          if (todayPill != null) ...[
                            const SizedBox(width: JournalSpacing.xs),
                            todayPill,
                          ],
                          const SizedBox(width: JournalSpacing.xs),
                          monthPill,
                          const SizedBox(width: JournalSpacing.xxs),
                          infoBtn,
                        ],
                      );
                    }
                    return Column(
                      key: const ValueKey('calendar-month-stacked'),
                      children: [
                        SizedBox(
                          width: double.infinity,
                          child: Wrap(
                            alignment: WrapAlignment.spaceBetween,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            spacing: 4,
                            runSpacing: 2,
                            children: [
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [previous, next],
                              ),
                              Wrap(
                                spacing: 4,
                                runSpacing: 2,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  if (todayPill != null) todayPill,
                                  monthPill,
                                  infoBtn,
                                ],
                              ),
                            ],
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.only(
                            bottom: JournalSpacing.xs,
                          ),
                          child: label,
                        ),
                      ],
                    );
                  },
                ),
                const SizedBox(height: JournalSpacing.xs),
                ExcludeSemantics(
                  child: Row(
                    children: [
                      for (final label in ['日', '一', '二', '三', '四', '五', '六'])
                        Expanded(
                          child: Center(
                            child: Text(
                              label,
                              style: journal.metadata.copyWith(
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 6),
                Divider(
                  height: 0.6,
                  thickness: 0.6,
                  indent: 6,
                  endIndent: 6,
                  color: journal.divider,
                ),
                const SizedBox(height: JournalSpacing.xs),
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
                  child: _weekCollapsed
                      ? PageView.builder(
                          key: const ValueKey('calendar-week-page-view'),
                          controller: _weekPageController,
                          onPageChanged: (index) {
                            if (_suppressPageChange) return;
                            final weekStart = _weekStartForPageIndex(index);
                            final prevAnchor = _currentWeekAnchor();
                            final offset = prevAnchor.weekday % 7;
                            final nextDate = DateTime(
                              weekStart.year,
                              weekStart.month,
                              weekStart.day + offset,
                            );
                            final nextMonth = DateTime(
                              nextDate.year,
                              nextDate.month,
                            );
                            setState(() {
                              _weekAnchorDate = nextDate;
                              month = nextMonth;
                              if (selected != null) {
                                selected = nextDate;
                              }
                            });
                            _syncClawdEnvironment(notify: false);
                          },
                          itemBuilder: (context, index) {
                            final weekStart = _weekStartForPageIndex(index);
                            return _buildWeekGrid(
                              context,
                              weekStart: weekStart,
                              assignmentsByDay: assignmentsByDay,
                              manualByDay: manualByDay,
                              dayWorkloadCounts: dayWorkloadCounts,
                              now: now,
                              coursework: coursework,
                              cellHeight: cellHeight,
                            );
                          },
                        )
                      : OverflowBox(
                          // Neighbouring months may need up to six rows while
                          // they slide in; render that full height and let the
                          // animated viewport clip to the current month.
                          minHeight: cellHeight,
                          maxHeight: _maxWeekRows * cellHeight,
                          alignment: Alignment.topCenter,
                          child: SizedBox(
                            height: _maxWeekRows * cellHeight,
                            child: PageView.builder(
                              key: const ValueKey('calendar-month-page-view'),
                              controller: _pageController,
                              onPageChanged: (index) {
                                if (_suppressPageChange) return;
                                final nextMonth = _monthForPageIndex(index);
                                if (nextMonth.year == month.year &&
                                    nextMonth.month == month.month) {
                                  return;
                                }
                                setState(() {
                                  month = nextMonth;
                                  if (selected != null) {
                                    selected =
                                        (nextMonth.year == today.year &&
                                            nextMonth.month == today.month)
                                        ? today
                                        : DateTime(
                                            nextMonth.year,
                                            nextMonth.month,
                                            1,
                                          );
                                    _weekAnchorDate = selected;
                                  } else {
                                    _weekAnchorDate = DateTime(
                                      nextMonth.year,
                                      nextMonth.month,
                                      1,
                                    );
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
                                  coursework: coursework,
                                  cellHeight: cellHeight,
                                );
                              },
                            ),
                          ),
                        ),
                ),
                Semantics(
                  container: true,
                  excludeSemantics: true,
                  label: '图例：圆点作业，菱形考试，方块待办',
                  child: Padding(
                    key: const ValueKey('calendar-dot-legend'),
                    padding: const EdgeInsets.only(
                      top: 6,
                      bottom: JournalSpacing.xxs,
                    ),
                    child: Wrap(
                      alignment: WrapAlignment.center,
                      spacing: 14,
                      runSpacing: 6,
                      children: [
                        _CalendarLegendDot(
                          kind: _CalendarMarkerKind.homework,
                          color: journal.accent,
                          label: '作业',
                          textStyle: journal.metadata,
                        ),
                        _CalendarLegendDot(
                          kind: _CalendarMarkerKind.exam,
                          color: journal.examOrange,
                          label: '考试',
                          textStyle: journal.metadata,
                        ),
                        _CalendarLegendDot(
                          kind: _CalendarMarkerKind.todo,
                          color: journal.todoGreen,
                          label: '待办',
                          textStyle: journal.metadata,
                        ),
                      ],
                    ),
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
                        height: 48,
                        width: double.infinity,
                        child: Center(
                          child: Container(
                            width: 34,
                            height: 4.0,
                            decoration: BoxDecoration(
                              color: journal.ruleStrong,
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
        );

        final agendaHeadingRow = Builder(
          builder: (context) {
            final heading = Text(
              selected == null
                  ? '本月议程'
                  : '${DateFormat('M月d日').format(selected!)} · 议程',
              style: journal.section,
            );
            final canQuickAdd = notebook.notebook.entries.length < 500;
            final targetDay =
                selected ??
                ((month.year == today.year && month.month == today.month)
                    ? today
                    : DateTime(month.year, month.month, 1));
            final quickAddBtn = JournalPillButton(
              key: const ValueKey('calendar-quick-add-entry'),
              label: '+ 记一条',
              onPressed: canQuickAdd
                  ? () {
                      JournalMotion.tap(display.display);
                      final router = GoRouter.maybeOf(context);
                      if (router != null) {
                        final dayParam = DateFormat(
                          'yyyy-MM-dd',
                        ).format(targetDay);
                        router.push('/calendar/new?day=$dayParam');
                      } else {
                        Navigator.of(context, rootNavigator: true).push(
                          MaterialPageRoute<void>(
                            builder: (_) => ManualEntryEditor(
                              notebook: _notebook,
                              reminders: _reminders,
                              display: _display,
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
                      const SizedBox(width: JournalSpacing.sm),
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
          },
        );

        final agendaFailed = sync.syncReport.phase == SyncPhase.failed;
        final planDay = PersonalWorkspace.dayKey(now);
        final totalAgendaItems = selectedCount;
        Widget buildAgendaItem(BuildContext context, int index) {
          if (index < agenda.length) {
            final a = agenda[index];
            final inTodayPlan = home.personal.plans.any(
              (p) => p.day == planDay && p.assignmentId == a.id,
            );
            final canPin = home.canTogglePin(a);
            final isPinned = home.isPinned(a);
            return JournalSwipeTile(
              key: ValueKey('calendar-swipe-${a.id}'),
              displayPrefs: display.display,
              rightAction: home.isEffectivelyCompleted(a)
                  ? null
                  : JournalSwipeAction(
                      label: inTodayPlan ? '移出计划' : '今日计划',
                      icon: inTodayPlan
                          ? Icons.playlist_remove_rounded
                          : Icons.playlist_add_check_rounded,
                      color: journal.accent,
                      backgroundColor: journal.sage,
                      onTrigger: () => unawaited(_toggleTodayPlan(a)),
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
                courseworkEntry: home.courseworkEntryFor(a),
                now: now,
                compact: display.display.compact,
                countdown: display.display.countdown,
                showFullDeadline: selected == null,
                showDivider: false,
                contentPadding: const EdgeInsets.symmetric(horizontal: 14),
                onTap: () =>
                    context.push('/assignments/${Uri.encodeComponent(a.id)}'),
              ),
            );
          }
          if (index >= agenda.length + manualAgenda.length) {
            final event =
                campusAgenda[index - agenda.length - manualAgenda.length];
            final target = AppDeepLinks.campusNotificationLocation(
              event.deepLinkId!,
              contains: (_) => true,
            );
            return CampusAgendaTile(
              event: event,
              now: now,
              compact: display.display.compact,
              icon: Icons.event_rounded,
              subtitle:
                  '${event.eventKind!.label} · ${DateFormat('M月d日 HH:mm').format(AssignmentQuery.beijing(event.alertAt!))}',
              onTap: target == null ? null : () => context.push(target),
            );
          }
          final e = manualAgenda[index - agenda.length];
          final canPin = notebook.canToggleManualPin(e);
          final isPinned = notebook.isManualPinned(e);
          return Builder(
            builder: (rowContext) => JournalSwipeTile(
              key: ValueKey('calendar-manual-swipe-${e.id}'),
              displayPrefs: display.display,
              enabled: !_manualBusy,
              rightAction: JournalSwipeAction(
                label: '标记完成',
                icon: Icons.check_rounded,
                color: journal.todoGreen,
                backgroundColor: journal.todoGreenBg,
                onTrigger: () => unawaited(_toggleManualDoneWithUndo(e)),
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
                      onTrigger: () => unawaited(_toggleManualPinWithUndo(e)),
                    ),
              child: ManualAgendaEntryRow(
                entry: e,
                now: now,
                busy: _manualBusy,
                toggleButtonKey: ValueKey('calendar-manual-toggle-${e.id}'),
                onToggleDone: () => unawaited(_toggleManualDoneWithUndo(e)),
                onTap: () => _openManualDetail(e),
                onLongPress: () =>
                    unawaited(_openManualEntryMenu(rowContext, e)),
              ),
            ),
          );
        }

        List<Widget> buildAgendaSlivers({double horizontal = 0.0}) {
          Widget pad(Widget sliver) => horizontal == 0.0
              ? sliver
              : SliverPadding(
                  padding: EdgeInsets.symmetric(horizontal: horizontal),
                  sliver: sliver,
                );
          return [
            if (totalAgendaItems == 0)
              pad(
                SliverToBoxAdapter(
                  child: JournalGroupedCard(
                    padding: agendaFailed
                        ? EdgeInsets.zero
                        : const EdgeInsets.symmetric(
                            horizontal: JournalSpacing.lg,
                            vertical: 18,
                          ),
                    children: [
                      if (agendaFailed)
                        Material(
                          type: MaterialType.transparency,
                          child: InkWell(
                            key: const ValueKey('calendar-empty-sync-retry'),
                            onTap: _openSyncStatus,
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(minHeight: 48),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: JournalSpacing.lg,
                                  vertical: 14,
                                ),
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        '本次读取失败，请到同步详情重试',
                                        style: journal.metadata.copyWith(
                                          color: journal.berry,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: JournalSpacing.sm),
                                    Icon(
                                      Icons.chevron_right_rounded,
                                      size: 20,
                                      color: journal.berry,
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        )
                      else
                        Text(
                          sync.lastSyncAt == null && all.isEmpty
                              ? '尚未获取作业，请先同步'
                              : '所选范围没有已知日期的课业',
                          style: journal.metadata,
                        ),
                    ],
                  ),
                ),
              )
            else
              pad(
                JournalSliverGroupedCard(
                  dividerIndent: 16,
                  itemCount: totalAgendaItems,
                  itemBuilder: buildAgendaItem,
                ),
              ),
            if (noDeadlineCount > 0 || pendingDeadlineCount > 0)
              pad(
                SliverToBoxAdapter(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(
                          top: JournalSpacing.xl,
                          bottom: JournalSpacing.sm,
                          left: JournalSpacing.xxs,
                        ),
                        child: Text('待核对课业', style: journal.section),
                      ),
                      JournalGroupedCard(
                        dividerIndent: 48,
                        children: [
                          if (noDeadlineCount > 0)
                            _buildRecoveryRow(
                              key: const ValueKey('calendar-no-deadline-scope'),
                              icon: Icons.event_busy_rounded,
                              label: '无截止日期',
                              count: noDeadlineCount,
                              color: journal.ink,
                              journal: journal,
                              onTap: () => context.go(
                                _recoveryLocation(
                                  AssignmentRecoveryScope.noDeadline,
                                ),
                              ),
                            ),
                          if (pendingDeadlineCount > 0)
                            _buildRecoveryRow(
                              key: const ValueKey(
                                'calendar-deadline-pending-scope',
                              ),
                              icon: Icons.help_outline_rounded,
                              label: '截止时间未知',
                              count: pendingDeadlineCount,
                              color: journal.ochre,
                              journal: journal,
                              onTap: () => context.go(
                                _recoveryLocation(
                                  AssignmentRecoveryScope.deadlinePending,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
          ];
        }

        final content = LayoutBuilder(
          builder: (context, constraints) {
            if (constraints.maxWidth >= 840.0) {
              final horizontal = math.max(
                20.0,
                (constraints.maxWidth - 1040.0) / 2.0,
              );
              final usableWidth = constraints.maxWidth - horizontal * 2;
              final leftWidth = math.min(440.0, usableWidth * 0.45);
              return Padding(
                padding: EdgeInsets.fromLTRB(horizontal, 14, horizontal, 0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    buildHeaderBlock(sleepOnScroll: false),
                    const SizedBox(height: JournalSpacing.xxs),
                    syncStatusRow,
                    const SizedBox(height: JournalSpacing.md),
                    Expanded(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SizedBox(
                            width: leftWidth,
                            child: SingleChildScrollView(
                              padding: EdgeInsets.only(
                                bottom: JournalLayout.floatingNavClearance(
                                  context,
                                ),
                              ),
                              child: calendarCard,
                            ),
                          ),
                          const SizedBox(width: JournalSpacing.xl),
                          Expanded(
                            child: CustomScrollView(
                              controller: _scrollController,
                              slivers: [
                                SliverToBoxAdapter(
                                  child: Padding(
                                    padding: const EdgeInsets.only(
                                      bottom: JournalSpacing.sm,
                                      left: JournalSpacing.xxs,
                                    ),
                                    child: agendaHeadingRow,
                                  ),
                                ),
                                ...buildAgendaSlivers(),
                                SliverPadding(
                                  padding: EdgeInsets.only(
                                    bottom: JournalLayout.floatingNavClearance(
                                      context,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              );
            }
            final horizontal = math.max(
              16.0,
              (constraints.maxWidth - 680.0) / 2.0,
            );
            return CustomScrollView(
              controller: _scrollController,
              slivers: [
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(horizontal, 14, horizontal, 0),
                  sliver: SliverToBoxAdapter(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        buildHeaderBlock(sleepOnScroll: true),
                        const SizedBox(height: JournalSpacing.xxs),
                        syncStatusRow,
                        const SizedBox(height: JournalSpacing.md),
                        calendarCard,
                        Padding(
                          padding: const EdgeInsets.only(
                            top: 18,
                            bottom: JournalSpacing.sm,
                            left: JournalSpacing.xxs,
                          ),
                          child: agendaHeadingRow,
                        ),
                      ],
                    ),
                  ),
                ),
                ...buildAgendaSlivers(horizontal: horizontal),
                SliverPadding(
                  padding: EdgeInsets.only(
                    bottom: JournalLayout.floatingNavClearance(context),
                  ),
                ),
              ],
            );
          },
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
              child: content,
            ),
            Positioned.fill(
              child: AnimatedBuilder(
                animation: Listenable.merge([
                  controller,
                  _cameoAnchor,
                  _scrollOffset,
                ]),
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
                  final maxW = math.min(210.0, math.max(96.0, screenW - 32.0));
                  final anchor = _cameoAnchor.value;
                  return ClawdAnchoredSpeechBubble(
                    bubbleKey: const ValueKey('clawd-speech-bubble'),
                    message: bubble,
                    anchorX: anchor.dx,
                    top: math.max(8.0, anchor.dy - _scrollOffset.value + 4.0),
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
  }

  Widget _buildWeekGrid(
    BuildContext context, {
    required DateTime weekStart,
    required Map<DateTime, List<Assignment>> assignmentsByDay,
    required Map<DateTime, List<ManualEntry>> manualByDay,
    required Map<DateTime, int> dayWorkloadCounts,
    required DateTime now,
    required LocalCourseworkState coursework,
    required double cellHeight,
  }) {
    return Row(
      children: [
        for (var col = 0; col < 7; col++)
          Expanded(
            child: _buildDayCellForDate(
              context,
              date: DateTime(
                weekStart.year,
                weekStart.month,
                weekStart.day + col,
              ),
              assignmentsByDay: assignmentsByDay,
              manualByDay: manualByDay,
              dayWorkloadCounts: dayWorkloadCounts,
              now: now,
              coursework: coursework,
              cellHeight: cellHeight,
              syncMonthOnTap: true,
            ),
          ),
      ],
    );
  }

  Widget _buildMonthGrid(
    BuildContext context, {
    required DateTime pageMonth,
    required Map<DateTime, List<Assignment>> assignmentsByDay,
    required Map<DateTime, List<ManualEntry>> manualByDay,
    required Map<DateTime, int> dayWorkloadCounts,
    required DateTime now,
    required LocalCourseworkState coursework,
    required double cellHeight,
  }) {
    final days = DateTime(pageMonth.year, pageMonth.month + 1, 0).day;
    final leading = pageMonth.weekday % 7;
    final totalRows = (leading + days + 6) ~/ 7;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var row = 0; row < totalRows; row++)
          Row(
            children: [
              for (var col = 0; col < 7; col++)
                Expanded(
                  child: () {
                    final day = row * 7 + col - leading + 1;
                    if (day < 1 || day > days) {
                      return SizedBox(height: cellHeight);
                    }
                    return _buildDayCellForDate(
                      context,
                      date: DateTime(pageMonth.year, pageMonth.month, day),
                      assignmentsByDay: assignmentsByDay,
                      manualByDay: manualByDay,
                      dayWorkloadCounts: dayWorkloadCounts,
                      now: now,
                      coursework: coursework,
                      cellHeight: cellHeight,
                    );
                  }(),
                ),
            ],
          ),
      ],
    );
  }

  String _buildDaySemanticsLabel({
    required DateTime date,
    required bool isToday,
    required List<Assignment> items,
    required List<ManualEntry> manualEntries,
    required int campusCount,
    required DateTime now,
    required LocalCourseworkState coursework,
    required bool isBusy,
    required int activeCount,
  }) {
    final prefix = '${date.month}月${date.day}日${isToday ? '，今天' : ''}';
    if (items.isEmpty && manualEntries.isEmpty && campusCount == 0) {
      return '$prefix，无安排';
    }
    var overdueHomework = 0;
    var pendingHomework = 0;
    var unknownHomework = 0;
    var officialExams = 0;
    for (final a in items) {
      if (a.isExam) {
        officialExams++;
        continue;
      }
      final bucket = AssignmentQuery.timelineBucketAt(
        a,
        now,
        coursework: coursework,
      );
      if (bucket == AssignmentDeadlineBucket.overdue) {
        overdueHomework++;
      } else if (a.isPendingConfirmed) {
        pendingHomework++;
      } else {
        unknownHomework++;
      }
    }
    final manualExams = manualEntries
        .where((e) => e.kind == ManualEntry.kindExam)
        .length;
    final manualTodos = manualEntries.length - manualExams;
    final parts = <String>[
      if (overdueHomework > 0) '$overdueHomework份已逾期作业',
      if (pendingHomework > 0) '$pendingHomework份待交作业',
      if (unknownHomework > 0) '$unknownHomework份状态待确认作业',
      if (officialExams > 0) '$officialExams项考试或考试通知',
      if (manualExams > 0) '$manualExams项个人考试',
      if (manualTodos > 0) '$manualTodos项个人待办',
      if (campusCount > 0) '$campusCount项校园安排',
    ];
    if (parts.isEmpty) {
      parts.add('${items.length}项记录');
    }
    if (isBusy) {
      parts.add('安排较满（共$activeCount项）');
    }
    return '$prefix，${parts.join('，')}';
  }

  Widget _buildDayCellForDate(
    BuildContext context, {
    required DateTime date,
    required Map<DateTime, List<Assignment>> assignmentsByDay,
    required Map<DateTime, List<ManualEntry>> manualByDay,
    required Map<DateTime, int> dayWorkloadCounts,
    required DateTime now,
    required LocalCourseworkState coursework,
    required double cellHeight,
    bool syncMonthOnTap = false,
  }) {
    final day = date.day;
    final journal = Journal.of(context);
    final items = assignmentsByDay[date] ?? const [];
    final exams = items.where((a) => a.isExam).length;
    final manualEntries = manualByDay[date] ?? const <ManualEntry>[];
    final manualExams = manualEntries
        .where((e) => e.kind == ManualEntry.kindExam)
        .length;
    final personalCount = manualEntries.length;
    final campusEntries =
        _calendarDataCache?.campusByDay[date] ?? const <CampusEntry>[];
    final campusExamCount = campusEntries.where((event) => event.isExam).length;
    final campusExperimentCount = campusEntries
        .where((event) => event.eventKind == CampusEventKind.phy)
        .length;
    final campusHomeworkCount =
        campusEntries.length - campusExamCount - campusExperimentCount;
    final homeworkCount = items.length - exams;
    final examCount = exams + manualExams + campusExamCount;
    final todoCount = personalCount - manualExams;
    final activeCount =
        (dayWorkloadCounts[date] ?? 0) +
        campusEntries
            .where((event) => !(event.endAt ?? event.alertAt!).isBefore(now))
            .length;
    final isBusy = CalendarDayWorkload.isBusyCount(activeCount);
    final isSelected = selected == date;
    final isToday = date == today;

    final categoryCounts = <int>[
      homeworkCount,
      examCount,
      todoCount,
      campusExperimentCount,
      campusHomeworkCount,
    ];
    const categoryKinds = <_CalendarMarkerKind>[
      _CalendarMarkerKind.homework,
      _CalendarMarkerKind.exam,
      _CalendarMarkerKind.todo,
      _CalendarMarkerKind.todo,
      _CalendarMarkerKind.homework,
    ];
    final categoryColors = <Color>[
      journal.accent,
      journal.examOrange,
      journal.todoGreen,
      journal.todoGreen,
      journal.ochre,
    ];
    final allocated = List<int>.filled(categoryCounts.length, 0);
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
    final markers = <({Color color, _CalendarMarkerKind kind})>[
      for (var i = 0; i < allocated.length; i++)
        for (var j = 0; j < allocated[i]; j++)
          (color: categoryColors[i], kind: categoryKinds[i]),
    ];
    final totalEvents = categoryCounts.fold<int>(0, (total, n) => total + n);
    final hasMoreDots = totalEvents > 3;

    void handleSelect() {
      JournalMotion.tap(_display.display);
      setState(() {
        selected = date;
        _weekAnchorDate = date;
        if (syncMonthOnTap) {
          month = DateTime(date.year, date.month);
        }
      });
      _syncClawdEnvironment(notify: false);
    }

    final busyFill = Color.alphaBlend(
      journal.examOrange.withValues(alpha: journal.isDark ? 0.06 : 0.08),
      journal.sheet,
    );
    final busyBorder = journal.examOrangeBorder.withValues(
      alpha: journal.isDark ? 0.55 : 0.75,
    );
    final circleSize = (MediaQuery.textScalerOf(context).scale(14) * 1.9).clamp(
      32.0,
      46.0,
    );
    final dateTextColor = isSelected
        ? journal.onPrimaryFill
        : isToday
        ? journal.accent
        : journal.ink;
    final isOutOfCurrentMonth =
        syncMonthOnTap &&
        (date.year != month.year || date.month != month.month);
    return Semantics(
      label: _buildDaySemanticsLabel(
        date: date,
        isToday: isToday,
        items: items,
        manualEntries: manualEntries,
        campusCount: campusEntries.length,
        now: now,
        coursework: coursework,
        isBusy: isBusy,
        activeCount: activeCount,
      ),
      selected: isSelected,
      button: true,
      onTap: handleSelect,
      excludeSemantics: true,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: handleSelect,
          borderRadius: BorderRadius.circular(12),
          child: SizedBox(
            height: cellHeight,
            child: Container(
              key: ValueKey('calendar-day-${date.year}-${date.month}-$day'),
              margin: const EdgeInsets.symmetric(
                horizontal: JournalSpacing.xxs,
                vertical: 1.5,
              ),
              decoration: isBusy && !isSelected
                  ? BoxDecoration(
                      color: busyFill,
                      borderRadius: BorderRadius.circular(JournalRadius.sm),
                    )
                  : null,
              foregroundDecoration: isBusy && !isSelected
                  ? BoxDecoration(
                      borderRadius: BorderRadius.circular(JournalRadius.sm),
                      border: Border.all(color: busyBorder, width: 0.8),
                    )
                  : null,
              child: KeyedSubtree(
                key: isBusy && !isSelected
                    ? ValueKey(
                        'calendar-busy-day-${date.year}-${date.month}-$day',
                      )
                    : null,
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
                        color: isSelected
                            ? journal.primaryFill
                            : Colors.transparent,
                        border: !isSelected && isToday
                            ? Border.all(color: journal.accent, width: 1.5)
                            : null,
                      ),
                      child: Stack(
                        alignment: Alignment.center,
                        children: [
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              '$day',
                              maxLines: 1,
                              softWrap: false,
                              style: journal.time.copyWith(
                                color: isOutOfCurrentMonth && !isSelected
                                    ? journal.subtle
                                    : dateTextColor,
                                fontWeight: isSelected || isToday
                                    ? FontWeight.w700
                                    : FontWeight.w500,
                              ),
                            ),
                          ),
                          if (isToday)
                            Positioned(
                              bottom: 3,
                              child: Container(
                                key: ValueKey(
                                  'calendar-today-bar-${date.year}-${date.month}-$day',
                                ),
                                width: 10,
                                height: 2,
                                decoration: BoxDecoration(
                                  color: isSelected
                                      ? journal.onPrimaryFill
                                      : journal.accent,
                                  borderRadius: BorderRadius.circular(1),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: JournalSpacing.xxs),
                    SizedBox(
                      height: 7,
                      child: markers.isEmpty
                          ? const SizedBox.shrink()
                          : FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Row(
                                key: ValueKey('calendar-dots-$day'),
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  for (var i = 0; i < markers.length; i++) ...[
                                    if (i > 0) const SizedBox(width: 2.5),
                                    _CalendarMarkerShape(
                                      kind: markers[i].kind,
                                      color: markers[i].color,
                                      size: 4.5,
                                    ),
                                  ],
                                  if (hasMoreDots) ...[
                                    const SizedBox(width: JournalSpacing.xxs),
                                    Text(
                                      '+',
                                      key: ValueKey(
                                        'calendar-dots-overflow-$day',
                                      ),
                                      style: journal.navLabel.copyWith(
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
  }) => Material(
    type: MaterialType.transparency,
    child: InkWell(
      key: key,
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: JournalSpacing.lg,
            vertical: 11,
          ),
          child: Row(
            children: [
              Icon(icon, size: 19, color: color),
              const SizedBox(width: JournalSpacing.md),
              Expanded(
                child: Text(
                  label,
                  style: journal.entryTitle.copyWith(color: color),
                ),
              ),
              const SizedBox(width: JournalSpacing.sm),
              Text(
                '$count 项',
                style: journal.metadata.copyWith(
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              const SizedBox(width: JournalSpacing.xxs),
              Icon(Icons.chevron_right_rounded, size: 20, color: journal.muted),
            ],
          ),
        ),
      ),
    ),
  );

  String _recoveryLocation(AssignmentRecoveryScope scope) => Uri(
    path: '/assignments',
    queryParameters: {AssignmentRecoveryScope.queryParameter: scope.queryValue},
  ).toString();

  double _calendarCellHeight(TextScaler textScaler) {
    final circleSize = (textScaler.scale(14) * 1.9).clamp(32.0, 46.0);
    // Circle + 2dp gap + 7dp dot row + 3dp vertical margin; cells keep a
    // 48dp touch target.
    return math.max(48.0, circleSize + 12.0);
  }
}

enum _CalendarMarkerKind { homework, exam, todo }

class _CalendarMarkerShape extends StatelessWidget {
  const _CalendarMarkerShape({
    required this.kind,
    required this.color,
    required this.size,
  });

  final _CalendarMarkerKind kind;
  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) {
    switch (kind) {
      case _CalendarMarkerKind.homework:
        return Container(
          width: size,
          height: size,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        );
      case _CalendarMarkerKind.exam:
        final diamondSide = size * 0.88;
        return Transform.rotate(
          angle: math.pi / 4,
          child: Container(
            width: diamondSide,
            height: diamondSide,
            decoration: BoxDecoration(
              color: color,
              borderRadius: BorderRadius.circular(0.8),
            ),
          ),
        );
      case _CalendarMarkerKind.todo:
        return Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(1.0),
          ),
        );
    }
  }
}

class _CalendarLegendDot extends StatelessWidget {
  const _CalendarLegendDot({
    required this.kind,
    required this.color,
    required this.label,
    required this.textStyle,
  });

  final _CalendarMarkerKind kind;
  final Color color;
  final String label;
  final TextStyle textStyle;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _CalendarMarkerShape(kind: kind, color: color, size: 6),
        const SizedBox(width: 5),
        Text(label, style: textStyle),
      ],
    );
  }
}

class _CalendarDataCache {
  const _CalendarDataCache({
    required this.courseSources,
    required this.displayIndex,
    required this.coursework,
    required this.notebookEntries,
    required this.nowMinute,
    required this.campusKey,
    required this.campusByDay,
    required this.all,
    required this.assignmentsByDay,
    required this.manualByDay,
    required this.dayWorkloadCounts,
    required this.noDeadlineCount,
    required this.pendingDeadlineCount,
  });

  final List<Assignment> courseSources;
  final AssignmentDisplayIndex displayIndex;
  final LocalCourseworkState coursework;
  final List<ManualEntry> notebookEntries;
  final int nowMinute;
  final Object campusKey;
  final Map<DateTime, List<CampusEntry>> campusByDay;
  final List<Assignment> all;
  final Map<DateTime, List<Assignment>> assignmentsByDay;
  final Map<DateTime, List<ManualEntry>> manualByDay;
  final Map<DateTime, int> dayWorkloadCounts;
  final int noDeadlineCount;
  final int pendingDeadlineCount;
}

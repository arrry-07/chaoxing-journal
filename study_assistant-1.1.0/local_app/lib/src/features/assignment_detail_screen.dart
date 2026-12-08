import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../app/journal.dart';
import '../app/journal_motion.dart';
import '../app/transient_feedback.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import 'package:journal_core/journal_core.dart';
import '../domain/scope/journal_scope.dart';
import 'assignment_list_screen.dart' show AssignmentRecoveryScope;
import 'widgets/assignment_card.dart';
import 'widgets/coursework_status_pill.dart';
import 'widgets/journal_buttons.dart';
import 'widgets/journal_expansion_tile.dart';
import 'widgets/journal_floating_detail_header.dart';
import 'widgets/journal_grouped_card.dart';

class DetailRequirementsDisplay {
  const DetailRequirementsDisplay({
    required this.title,
    required this.body,
    required this.rawText,
    required this.trimmedRedundantLines,
  });

  final String title;
  final String body;
  final String rawText;
  final bool trimmedRedundantLines;
}

class AssignmentDetailScreen extends StatefulWidget {
  const AssignmentDetailScreen({
    super.key,
    this.home,
    this.sync,
    this.display,
    required this.assignmentId,
    this.clock,
    this.externalLinkService,
  });

  final HomeCourseworkFeed? home;
  final SyncStatusFeed? sync;
  final DisplayPreferencesActions? display;
  final String assignmentId;
  final DateTime Function()? clock;
  final ExternalLinkService? externalLinkService;

  static DetailRequirementsDisplay formatRequirementsForDisplay(
    Assignment assignment, {
    required String displayTitle,
    required String displayCourse,
    required bool hasTrustedFullExamRange,
  }) {
    final rawText = assignment.requirementsText.trim();
    if (!assignment.isExam || rawText.isEmpty) {
      return DetailRequirementsDisplay(
        title: assignment.isExam ? '考试说明' : '要求与说明',
        body: rawText,
        rawText: rawText,
        trimmedRedundantLines: false,
      );
    }

    String normalize(String text) =>
        text.replaceAll(RegExp(r'\s+'), '').toLowerCase();

    final exam = assignment.exam;
    final normTitle = normalize(displayTitle);
    final normCourse = normalize(displayCourse);
    final hasDuration =
        exam?.durationMinutes != null && exam!.durationMinutes! > 0;
    final location = exam?.location.trim() ?? '';
    final normLocation = normalize(location);

    final kept = <String>[];
    var trimmed = false;
    var hasTipPrefix = false;

    final kvRegex = RegExp(r'^([^：:]+)[：:](.*)$');
    final tipPrefixRegex = RegExp(r'^(?:温馨提示|考试提示|注意事项|提示)[：:]\s*');

    for (final rawLine in rawText.split(RegExp(r'\r?\n'))) {
      final line = rawLine.trim();
      if (line.isEmpty) continue;

      if (tipPrefixRegex.hasMatch(line)) {
        hasTipPrefix = true;
        final stripped = line.replaceFirst(tipPrefixRegex, '').trim();
        if (stripped.isNotEmpty) {
          kept.add(stripped);
        } else {
          trimmed = true;
        }
        continue;
      }

      final kv = kvRegex.firstMatch(line);
      if (kv != null) {
        final key = kv.group(1)!.trim();
        final value = kv.group(2)!.trim();
        final normValue = normalize(value);

        if (key == '试卷名称' || key == '考试名称' || key == '课程名称') {
          if (normValue.isEmpty ||
              normValue == normTitle ||
              normValue == normCourse) {
            trimmed = true;
            continue;
          }
        }
        if ((key == '考试时间' || key == '开考时间') && hasTrustedFullExamRange) {
          trimmed = true;
          continue;
        }
        if ((key == '答题时长' || key == '考试时长') && hasDuration) {
          final minutesMatch = RegExp(r'(\d+)').firstMatch(value);
          if (minutesMatch != null &&
              minutesMatch.group(1) == '${exam.durationMinutes}') {
            trimmed = true;
            continue;
          }
        }
        if ((key == '考试地点' || key == '地点') &&
            normLocation.isNotEmpty &&
            (normValue.isEmpty || normValue == normLocation)) {
          trimmed = true;
          continue;
        }
      }

      kept.add(line);
    }

    return DetailRequirementsDisplay(
      title: hasTipPrefix ? '考试提示' : '考试说明',
      body: kept.join('\n'),
      rawText: rawText,
      trimmedRedundantLines: trimmed,
    );
  }

  @override
  State<AssignmentDetailScreen> createState() => _AssignmentDetailScreenState();
}

class _AssignmentDetailScreenState extends State<AssignmentDetailScreen>
    with WidgetsBindingObserver {
  late final _links = widget.externalLinkService ?? ExternalLinkService();
  final ScrollController _scrollController = ScrollController();

  HomeCourseworkFeed? _boundHome;
  SyncStatusFeed? _boundSync;
  DisplayPreferencesActions? _boundDisplay;

  HomeCourseworkFeed get _home =>
      widget.home ?? _boundHome ?? JournalScope.readHomeOf(context);

  SyncStatusFeed get _sync =>
      widget.sync ?? _boundSync ?? JournalScope.readSyncOf(context);

  DisplayPreferences get _displayPrefs =>
      (widget.display ??
              _boundDisplay ??
              (mounted ? JournalScope.maybeReadOf(context)?.display : null))
          ?.display ??
      const DisplayPreferences();
  final ValueNotifier<double> _headerProgress = ValueNotifier<double>(0.0);
  bool _opening = false, _hiding = false, _refreshing = false;
  bool _togglingPin = false;
  bool _savingManualDeadline = false;
  bool _acknowledgingDeadlineAlert = false;
  String? _actionMessage;
  _DetailNoticeTarget? _actionMessageTarget;
  Timer? _clock;
  late DateTime _now;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _scrollController.addListener(_handleScroll);
    _now = widget.clock?.call() ?? DateTime.now();
    _clock = Timer.periodic(const Duration(minutes: 1), (_) => _refreshClock());
  }

  void _handleScroll() {
    if (!_scrollController.hasClients) return;
    final next = ((_scrollController.offset - 24.0) / 40.0).clamp(0.0, 1.0);
    if ((next - _headerProgress.value).abs() > 0.004 ||
        next == 0.0 ||
        next == 1.0) {
      _headerProgress.value = next;
    }
  }

  void _resetDetailViewportState() {
    _acknowledgingDeadlineAlert = false;
    if (_scrollController.hasClients) {
      _scrollController.jumpTo(0);
    }
    _headerProgress.value = 0.0;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final nextHome = widget.home ?? JournalScope.homeOf(context);
    final nextSync = widget.sync ?? JournalScope.syncOf(context);
    final nextDisplay =
        widget.display ?? JournalScope.maybeOf(context)?.display;
    final hadBinding = _boundHome != null || _boundSync != null;
    final scopeChanged =
        hadBinding &&
        (!identical(_boundHome, nextHome) || !identical(_boundSync, nextSync));
    _boundHome = nextHome;
    _boundSync = nextSync;
    _boundDisplay = nextDisplay;
    if (scopeChanged) {
      _resetDetailViewportState();
    }
  }

  @override
  void didUpdateWidget(covariant AssignmentDetailScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.assignmentId != widget.assignmentId ||
        !identical(oldWidget.home, widget.home) ||
        !identical(oldWidget.sync, widget.sync)) {
      if (widget.home != null) _boundHome = widget.home;
      if (widget.sync != null) _boundSync = widget.sync;
      if (widget.display != null) _boundDisplay = widget.display;
      _resetDetailViewportState();
    }
  }

  void _refreshClock() {
    if (!mounted) return;
    setState(() => _now = widget.clock?.call() ?? DateTime.now());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refreshClock();
  }

  @override
  void dispose() {
    _scrollController.removeListener(_handleScroll);
    _scrollController.dispose();
    _headerProgress.dispose();
    WidgetsBinding.instance.removeObserver(this);
    _clock?.cancel();
    super.dispose();
  }

  String get _itemLabel {
    final assignment = _home.findAnyAssignment(widget.assignmentId);
    return assignment?.isExam == true
        ? assignment!.exam!.noticeOnly
              ? '考试通知'
              : '考试'
        : assignment?.isSupportedClassroomTask == true
        ? '任务'
        : '作业';
  }

  String? get _currentUrl {
    final assignment = _home.findAnyAssignment(widget.assignmentId);
    return assignment == null
        ? null
        : AssignmentWebLink.validatedUrl(assignment);
  }

  Future<void> _openWeb() async {
    if (_opening) return;
    final url = _currentUrl;
    if (url == null) return;
    setState(() {
      _opening = true;
      _actionMessage = null;
      _actionMessageTarget = null;
    });
    _sync.beginAssignmentVisit(widget.assignmentId);
    final opened = await _links.openBrowser(url);
    if (!opened) _sync.cancelAssignmentVisit(widget.assignmentId);
    if (!mounted) return;
    setState(() {
      _opening = false;
      _actionMessage = opened
          ? '已请求浏览器打开。页面是否可用、登录及提交状态请在网页中核对。'
          : '未能启动浏览器，请重试，或刷新作业信息后复制链接。';
      _actionMessageTarget = _DetailNoticeTarget.opening;
    });
  }

  Future<void> _openAssignment() async {
    if (_opening) return;
    final url = _currentUrl;
    if (url == null) return;
    setState(() {
      _opening = true;
      _actionMessage = null;
      _actionMessageTarget = null;
    });
    _sync.beginAssignmentVisit(widget.assignmentId);
    final target = await _links.openAssignment(url);
    if (target == AssignmentLaunchTarget.unavailable) {
      _sync.cancelAssignmentVisit(widget.assignmentId);
    }
    if (!mounted) return;
    setState(() {
      _opening = false;
      _actionMessage = target.message;
      _actionMessageTarget = _DetailNoticeTarget.opening;
    });
  }

  Future<void> _refresh() async {
    if (_refreshing || _sync.isLoading) return;
    setState(() {
      _refreshing = true;
      _actionMessage = null;
      _actionMessageTarget = null;
    });
    final before = _sync.syncReport;
    final beforeEpoch = _home.accountEpoch;
    var message = '刷新已结束，请核对最新截止时间和提交状态。';
    try {
      await _sync.syncAssignments();
      InteractionFeedback.triggerSyncDoneIfReady(
        prefs: _displayPrefs,
        before: before,
        after: _sync.syncReport,
        beforeEpoch: beforeEpoch,
        afterEpoch: _home.accountEpoch,
        operationError: _sync.error,
      );
      if (_sync.error != null) {
        message = '刷新未完成，请查看同步详情后重试。';
      }
    } catch (_) {
      message = '刷新失败，请稍后重试。';
    }
    if (!mounted) return;
    setState(() {
      _refreshing = false;
      _actionMessage = message;
      _actionMessageTarget = _DetailNoticeTarget.records;
    });
  }

  Future<void> _copyLink() async {
    if (_currentUrl == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('复制$_itemLabel链接'),
        content: Text('链接含$_itemLabel访问参数，请只在本人设备使用，勿转发或公开。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('确认复制'),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    // A sync or account change may have replaced the assignment during the dialog.
    final url = _currentUrl;
    if (url == null) return;
    var message = '链接已复制，请只在本人设备使用。';
    try {
      await Clipboard.setData(ClipboardData(text: url));
    } on PlatformException {
      message = '复制失败，请稍后重试。';
    } on MissingPluginException {
      message = '当前设备不支持复制链接。';
    }
    if (mounted) {
      setState(() {
        _actionMessage = message;
        _actionMessageTarget = _DetailNoticeTarget.records;
      });
    }
  }

  Future<void> _togglePin(Assignment assignment) async {
    if (_togglingPin) return;
    final store = _home;
    final accountEpoch = store.accountEpoch;
    final wasPinned = store.isPinned(assignment);
    final routeId = widget.assignmentId;
    setState(() {
      _togglingPin = true;
      if (_actionMessageTarget == _DetailNoticeTarget.pin) {
        _actionMessage = null;
        _actionMessageTarget = null;
      }
    });
    var saved = false;
    try {
      saved = await store.togglePin(assignment);
    } catch (_) {
      saved = false;
    }
    if (!mounted) return;
    final current =
        identical(_home, store) &&
        store.accountEpoch == accountEpoch &&
        widget.assignmentId == routeId;
    if (saved && current) {
      InteractionFeedback.trigger(
        _displayPrefs,
        kind: store.isPinned(assignment)
            ? InteractionSoundKind.pin
            : InteractionSoundKind.unpin,
      );
    }
    setState(() {
      _togglingPin = false;
      if (saved || !current) return;
      _actionMessage = wasPinned ? '取消置顶失败，请稍后重试。' : '置顶失败，请稍后重试。';
      _actionMessageTarget = _DetailNoticeTarget.pin;
    });
  }

  Future<void> _pickManualDeadline(
    Assignment assignment, {
    DateTime? existing,
  }) async {
    if (_savingManualDeadline) return;
    final store = _home;
    final epoch = store.accountEpoch;
    final routeId = widget.assignmentId;
    final beijing = AssignmentQuery.beijing(existing ?? _now);
    final pickedDate = await showDatePicker(
      context: context,
      initialDate: DateTime(beijing.year, beijing.month, beijing.day),
      firstDate: DateTime(2000),
      lastDate: DateTime(2200, 12, 31),
    );
    if (!mounted || pickedDate == null) return;
    final pickedTime = await showTimePicker(
      context: context,
      initialTime: existing != null
          ? TimeOfDay(hour: beijing.hour, minute: beijing.minute)
          : const TimeOfDay(hour: 23, minute: 59),
    );
    if (!mounted || pickedTime == null) return;
    final utcInstant = DateTime.utc(
      pickedDate.year,
      pickedDate.month,
      pickedDate.day,
      pickedTime.hour,
      pickedTime.minute,
    ).subtract(const Duration(hours: 8));
    setState(() {
      _savingManualDeadline = true;
      if (_actionMessageTarget == _DetailNoticeTarget.manual) {
        _actionMessage = null;
        _actionMessageTarget = null;
      }
    });
    var saved = false;
    try {
      saved = await store.setManualDeadline(assignment, utcInstant.toLocal());
    } catch (_) {
      saved = false;
    }
    if (!mounted) return;
    final current =
        identical(_home, store) &&
        store.accountEpoch == epoch &&
        widget.assignmentId == routeId;
    if (saved && current) {
      InteractionFeedback.trigger(_displayPrefs);
    }
    setState(() {
      _savingManualDeadline = false;
      if (!current) return;
      _actionMessage = saved ? '已保存手动截止时间，官方截止仍待确认。' : '手动截止时间保存失败，请稍后重试。';
      _actionMessageTarget = _DetailNoticeTarget.manual;
    });
  }

  Future<void> _clearManualDeadline(Assignment assignment) async {
    if (_savingManualDeadline) return;
    final store = _home;
    final epoch = store.accountEpoch;
    final routeId = widget.assignmentId;
    setState(() {
      _savingManualDeadline = true;
      if (_actionMessageTarget == _DetailNoticeTarget.manual) {
        _actionMessage = null;
        _actionMessageTarget = null;
      }
    });
    var cleared = false;
    try {
      cleared = await store.setManualDeadline(assignment, null);
    } catch (_) {
      cleared = false;
    }
    if (!mounted) return;
    final current =
        identical(_home, store) &&
        store.accountEpoch == epoch &&
        widget.assignmentId == routeId;
    if (cleared && current) {
      InteractionFeedback.trigger(_displayPrefs);
    }
    setState(() {
      _savingManualDeadline = false;
      if (!current) return;
      _actionMessage = cleared ? '已清除手动截止记录。' : '清除手动截止失败，请稍后重试。';
      _actionMessageTarget = _DetailNoticeTarget.manual;
    });
  }

  Future<void> _toggleLocallyCompleted(
    Assignment assignment,
    bool completed,
  ) async {
    if (_savingManualDeadline) return;
    final store = _home;
    final epoch = store.accountEpoch;
    final routeId = widget.assignmentId;
    setState(() {
      _savingManualDeadline = true;
      if (_actionMessageTarget == _DetailNoticeTarget.tools ||
          _actionMessageTarget == _DetailNoticeTarget.records) {
        _actionMessage = null;
        _actionMessageTarget = null;
      }
    });
    var saved = false;
    try {
      saved = await store.setLocallyCompleted(assignment, completed);
    } catch (_) {
      saved = false;
    }
    if (!mounted) return;
    final current =
        identical(_home, store) &&
        store.accountEpoch == epoch &&
        widget.assignmentId == routeId;
    if (saved && current) {
      InteractionFeedback.trigger(
        _displayPrefs,
        kind: completed
            ? InteractionSoundKind.complete
            : InteractionSoundKind.tap,
      );
    }
    setState(() {
      _savingManualDeadline = false;
      if (!current) return;
      _actionMessage = saved
          ? (completed ? '已标记为本机已完成，待办提醒已暂停并退顶。' : '已撤销本机完成标记。')
          : '本机完成状态更新失败，请稍后重试。';
      _actionMessageTarget = _DetailNoticeTarget.tools;
    });
  }

  Future<void> _acknowledgeDeadlineAlert(AssignmentChange alert) async {
    if (_acknowledgingDeadlineAlert) return;
    final store = _home;
    final epoch = store.accountEpoch;
    final routeId = widget.assignmentId;
    setState(() => _acknowledgingDeadlineAlert = true);
    var saved = false;
    try {
      saved = await store.acknowledgeDeadlineAlert(alert.effectiveChangeId);
    } catch (_) {
      saved = false;
    }
    if (!mounted) return;
    final current =
        identical(_home, store) &&
        store.accountEpoch == epoch &&
        widget.assignmentId == routeId;
    if (saved && current) {
      InteractionFeedback.trigger(_displayPrefs);
    }
    setState(() {
      _acknowledgingDeadlineAlert = false;
      if (!current || saved) return;
      _actionMessage = '警示确认状态未能保存，请稍后重试。';
      _actionMessageTarget = _DetailNoticeTarget.manual;
    });
  }

  Future<void> _hide() async {
    if (_hiding) return;
    final journal = Journal.of(context);
    final original = _home.findAnyAssignment(widget.assignmentId);
    final group = original == null
        ? null
        : _home.courseworkGroupFor(original.id);
    final sources =
        group?.sources.map((assignment) => assignment.id).toList() ??
        (original == null ? const <String>[] : [original.id]);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('在本机隐藏此$_itemLabel？'),
        content: Text(
          sources.length > 1
              ? '隐藏后将从首页、日历、统计、小组件和提醒中移出（共 ${sources.length} 条合并来源），随时可在「我的 → 学习记录 → 已隐藏作业」恢复。'
              : '隐藏后将从首页、日历、统计、小组件和提醒中移出，随时可在「我的 → 学习记录 → 已隐藏作业」恢复。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('取消'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: journal.berry,
              foregroundColor: journal.onPrimaryFill,
            ),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('确认隐藏'),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    final store = _home;
    final epoch = store.accountEpoch;
    final labelName = (original?.title.trim().isNotEmpty ?? false)
        ? original!.title.trim()
        : _itemLabel;
    setState(() {
      _hiding = true;
      _actionMessage = null;
      _actionMessageTarget = null;
    });
    var hidden = false;
    try {
      hidden = await store.setAssignmentsHidden(sources, true);
    } catch (_) {
      hidden = false;
    }
    if (!mounted) return;
    if (hidden) {
      showJournalMessage(
        context,
        '已在本机隐藏「$labelName」',
        action: SnackBarAction(
          label: '撤销',
          onPressed: () {
            if (store.accountEpoch != epoch) return;
            unawaited(
              group != null
                  ? store.setCourseworkGroupHidden(group, false)
                  : store.setAssignmentsHidden(sources, false),
            );
          },
        ),
      );
      GoRouter.maybeOf(context)?.go('/assignments');
      return;
    }
    setState(() {
      _hiding = false;
      _actionMessage = '隐藏失败，请稍后重试；整组来源均未作为完成结果提交。';
      _actionMessageTarget = _DetailNoticeTarget.records;
    });
  }

  Future<void> _restore(CourseworkGroup? group, Assignment original) async {
    if (_hiding) return;
    setState(() {
      _hiding = true;
      _actionMessage = null;
      _actionMessageTarget = null;
    });
    var restored = false;
    try {
      restored = group != null
          ? await _home.setCourseworkGroupHidden(group, false)
          : await _home.setAssignmentsHidden([original.id], false);
    } catch (_) {
      restored = false;
    }
    if (!mounted) return;
    setState(() {
      _hiding = false;
      _actionMessage = restored ? '已恢复到课业清单' : '恢复失败，请稍后重试。';
      _actionMessageTarget = restored
          ? _DetailNoticeTarget.records
          : _DetailNoticeTarget.restore;
    });
  }

  String _sourceType(Assignment source) {
    if (source.isExam) {
      return source.exam!.noticeOnly ? '考试通知' : '正式考试';
    }
    if (source.isSupportedClassroomTask) return '课堂任务';
    return switch (source.source) {
      AssignmentSource.courseWork => '正式作业',
      AssignmentSource.manual => '个人记录',
      AssignmentSource.legacyUnknown => '历史来源',
      AssignmentSource.classroomActivity => '课堂任务',
      AssignmentSource.exam => '考试',
    };
  }

  Future<void> _showSourceDetail(Assignment source) => showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('原始来源详情'),
      content: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('${_sourceType(source)} · ${source.statusLabel}'),
            const SizedBox(height: JournalSpacing.sm),
            Text(source.courseName),
            if (source.title.trim().isNotEmpty) Text(source.title),
            const SizedBox(height: JournalSpacing.sm),
            Text(
              '读取时间：${DateFormat('yyyy-MM-dd HH:mm').format(source.lastSyncedAt.toLocal())}',
            ),
            if (source.requirementsText.trim().isNotEmpty) ...[
              const SizedBox(height: JournalSpacing.sm),
              Text(source.requirementsText),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('关闭'),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final home = widget.home ?? JournalScope.homeOf(context);
    final sync = widget.sync ?? JournalScope.syncOf(context);
    final display = widget.display ?? JournalScope.maybeOf(context)?.display;
    return AnimatedBuilder(
      animation: Listenable.merge([
        home.listenable,
        sync.listenable,
        if (display != null) display.displayListenable,
      ]),
      builder: (context, _) {
        final journal = Journal.of(context);
        final original = home.findAnyAssignment(widget.assignmentId);
        final sourceGroup = original == null
            ? null
            : home.courseworkGroupFor(original.id);
        final isHidden = sourceGroup?.hidden == true;
        final courseSources = home.courseAssignments;
        final projectionRecords = original == null
            ? courseSources
            : <Assignment>[
                ...courseSources,
                if (sourceGroup != null)
                  for (final src in sourceGroup.sources)
                    if (!courseSources.any((item) => item.id == src.id))
                      src
                    else if (!courseSources.any(
                      (item) => item.id == original.id,
                    ))
                      original,
              ];
        // Use the same display projection as the list; actions above keep
        // resolving the original ID so supplementation cannot rewrite records.
        final assignment = original == null
            ? null
            : AssignmentQuery.projectDisplay(
                    projectionRecords,
                  ).where((a) => a.id == original.id).firstOrNull ??
                  original;
        if (assignment == null) {
          return Scaffold(
            backgroundColor: journal.paper,
            body: Stack(
              children: [
                SafeArea(
                  child: Center(
                    child: Padding(
                      padding: const EdgeInsets.all(JournalSpacing.xxl),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 420),
                        child: JournalGroupedCard(
                          padding: const EdgeInsets.all(JournalSpacing.xl),
                          children: [
                            Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Text(
                                  '未找到这条$_itemLabel记录',
                                  style: journal.section,
                                  textAlign: TextAlign.center,
                                ),
                                const SizedBox(height: JournalSpacing.sm),
                                Text(
                                  '此作业尚未在当前账号的本机记录中找到，请刷新后重试。',
                                  style: journal.metadata,
                                  textAlign: TextAlign.center,
                                ),
                                if (_actionMessage != null) ...[
                                  const SizedBox(height: 10),
                                  Semantics(
                                    liveRegion: true,
                                    child: Text(
                                      _actionMessage!,
                                      style: journal.metadata.copyWith(
                                        color: journal.ink,
                                      ),
                                      textAlign: TextAlign.center,
                                    ),
                                  ),
                                ],
                                const SizedBox(height: JournalSpacing.lg),
                                JournalPrimaryButton(
                                  loading: _refreshing,
                                  icon: Icons.refresh_rounded,
                                  label: _refreshing ? '正在刷新…' : '刷新作业信息',
                                  onPressed: _refreshing || sync.isLoading
                                      ? null
                                      : _refresh,
                                ),
                                const SizedBox(height: 10),
                                JournalSecondaryButton(
                                  icon: Icons.home_rounded,
                                  label: '返回主页',
                                  outlined: true,
                                  onPressed: () => context.go('/assignments'),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  child: JournalFloatingDetailHeader(
                    backKey: const ValueKey('assignment-detail-back'),
                    title: _itemLabel,
                    onBack: () => context.canPop()
                        ? context.pop()
                        : context.go('/assignments'),
                  ),
                ),
              ],
            ),
          );
        }

        final exam = assignment.isExam ? assignment.exam : null;
        final sources = sourceGroup?.sources ?? <Assignment>[assignment];
        final schedule = exam == null
            ? null
            : ExamSchedulePresentation.build(
                assignment,
                records: projectionRecords,
              );
        final examLines = exam == null
            ? const <String>[]
            : <String>[
                ...schedule!.detailTimeLines,
                if (exam.durationMinutes != null && exam.durationMinutes! > 0)
                  '时长 ${exam.durationMinutes} 分钟',
                if (exam.location.trim().isNotEmpty)
                  '地点 ${exam.location.trim()}',
              ];
        final hasExamTime =
            exam != null &&
            ((exam.startTrusted && exam.startAt != null) ||
                (exam.endTrusted && exam.endAt != null));
        final unverified =
            exam != null &&
            (!exam.startTrusted ||
                exam.startAt == null ||
                !exam.endTrusted ||
                exam.endAt == null ||
                !const {
                  'pending',
                  'submitted',
                  'graded',
                  'reviewing',
                  'completed',
                  'returned',
                }.contains(assignment.status));
        final unverifiedTimes = <String>[
          if (exam != null && exam.startAt != null && !exam.startTrusted)
            '开考（未核实） ${DateFormat('yyyy年M月d日 HH:mm').format(AssignmentQuery.beijing(exam.startAt!))}',
          if (exam != null && exam.endAt != null && !exam.endTrusted)
            '结束（未核实） ${DateFormat('yyyy年M月d日 HH:mm').format(AssignmentQuery.beijing(exam.endAt!))}',
        ];
        final courseworkTarget = original ?? assignment;
        final courseworkEntry = home.courseworkEntryFor(courseworkTarget);
        final localDoneOnly =
            !assignment.isExam &&
            CourseworkDeadline.isLocallyCompletedEntry(
              assignment,
              courseworkEntry,
            );
        final effectivelyCompleted = assignment.isCompleted || localDoneOnly;
        final latestDeadlineChange = home.latestDeadlineChangeFor(assignment);
        final displayDeadlineAlert = effectivelyCompleted
            ? null
            : home.activeDeadlineAlertFor(assignment);
        final acknowledgedAdvanceChange =
            !effectivelyCompleted &&
                displayDeadlineAlert == null &&
                latestDeadlineChange != null &&
                latestDeadlineChange.isAdvanceDeadlineAlert
            ? latestDeadlineChange
            : null;
        final directPersonal = home.personal.work[widget.assignmentId];
        final fallbackPersonal =
            directPersonal == null && assignment.id != widget.assignmentId
            ? home.personal.work[assignment.id]
            : null;
        final personalTargetId = directPersonal != null
            ? widget.assignmentId
            : assignment.id;
        final personalWork = directPersonal ?? fallbackPersonal;
        final notePreviewText = personalWork?.note.trim() ?? '';
        final personalSteps = personalWork?.steps ?? const <PersonalStep>[];
        final showPersonalPreview =
            personalWork != null &&
            (notePreviewText.isNotEmpty || personalSteps.isNotEmpty);
        final resolvedDeadline = assignment.isExam
            ? null
            : CourseworkDeadline.resolveEntry(assignment, courseworkEntry);
        final manualAt = courseworkEntry?.manualDeadlineAt;
        final hasActiveManual = resolvedDeadline?.isManual == true;
        final canEditManual =
            !assignment.isExam &&
            CourseworkDeadline.canSetManualDeadline(
              assignment,
              entry: courseworkEntry,
            );
        final effectiveAt = assignment.isExam
            ? assignment.timelineAt
            : resolvedDeadline?.at;
        final bucket = assignment.isExam
            ? AssignmentQuery.timelineBucketAt(assignment, _now)
            : CourseworkDeadline.bucketAt(
                assignment,
                _now,
                entry: courseworkEntry,
              );
        final overdue =
            !effectivelyCompleted && bucket == AssignmentDeadlineBucket.overdue;
        final today =
            effectiveAt != null &&
            bucket != AssignmentDeadlineBucket.unconfirmed &&
            AssignmentQuery.dayKey(effectiveAt) == AssignmentQuery.dayKey(_now);
        final urgentLabel = effectivelyCompleted
            ? null
            : overdue
            ? '${hasActiveManual ? '手动截止已过' : '已逾期'}${_now.difference(effectiveAt!).inDays > 0 ? '${_now.difference(effectiveAt).inDays}天' : ''}'
            : !assignment.isExam &&
                  assignment.isPendingConfirmed &&
                  resolvedDeadline != null &&
                  today
            ? '今天截止'
            : null;
        final statusLabel = assignment.isExam
            ? AssignmentCard.examStateLabel(assignment, _now)
            : assignment.statusLabel;
        final statusTone = assignment.isExam
            ? CourseworkPillTone.exam
            : assignment.isCompleted
            ? CourseworkPillTone.completed
            : (bucket == AssignmentDeadlineBucket.unconfirmed ||
                  assignment.status == 'unknown' ||
                  (!hasActiveManual &&
                      (!assignment.deadlineTrusted ||
                          assignment.deadlineReadFailed)))
            ? CourseworkPillTone.unconfirmed
            : CourseworkPillTone.neutral;
        final cleanRequirements = assignment.requirementsText.trim();
        final showRequirements =
            cleanRequirements.isNotEmpty &&
            cleanRequirements != assignment.title.trim();
        final displayCourse = assignment.courseName.trim();
        final displayTitle = assignment.title.trim().isNotEmpty
            ? assignment.title.trim()
            : displayCourse;
        final isGenericExamLabel =
            assignment.isExam &&
            const {'考试通知', '账号考试', '课程考试', '考试'}.contains(displayCourse);
        final showCourseLabel =
            displayCourse.isNotEmpty &&
            displayCourse != displayTitle &&
            !isGenericExamLabel;
        final rawCourseKey = assignment.courseKey?.trim();
        final verifiedCourseKey =
            rawCourseKey != null &&
                RegExp(r'^[1-9]\d*:[1-9]\d*$').hasMatch(rawCourseKey)
            ? rawCourseKey
            : null;
        final hasTrustedFullExamRange =
            exam != null &&
            exam.startTrusted &&
            exam.startAt != null &&
            exam.endTrusted &&
            exam.endAt != null;
        final reqDisplay = AssignmentDetailScreen.formatRequirementsForDisplay(
          assignment,
          displayTitle: displayTitle,
          displayCourse: displayCourse,
          hasTrustedFullExamRange: hasTrustedFullExamRange,
        );
        final statusWidgets = <Widget>[
          if (statusLabel.isNotEmpty)
            CourseworkStatusPill(label: statusLabel, tone: statusTone),
          if (localDoneOnly)
            const CourseworkStatusPill(
              label: '本机已完成',
              tone: CourseworkPillTone.completed,
              icon: Icons.check_circle_outline_rounded,
            ),
          if (hasActiveManual)
            const CourseworkStatusPill(
              label: '手动截止',
              tone: CourseworkPillTone.neutral,
              icon: Icons.edit_calendar_rounded,
            ),
          if (urgentLabel != null)
            CourseworkStatusPill(
              label: urgentLabel,
              tone: overdue
                  ? CourseworkPillTone.overdue
                  : CourseworkPillTone.urgentToday,
            ),
        ];
        final showRawDeadline =
            !assignment.isExam &&
            assignment.deadlineRawText != null &&
            (!assignment.deadlineTrusted ||
                assignment.deadlineAt == null ||
                assignment.deadlineReadFailed);
        final verificationNotes = <String>[
          if (schedule?.verificationNote != null)
            schedule!.verificationNote!
          else if (unverified)
            '部分信息尚未核实',
          if (hasActiveManual) '官方截止仍待确认，当前日历与提醒已按手动截止投影。',
          if (!assignment.isExam &&
              !assignment.deadlineTrusted &&
              assignment.deadlineAt != null &&
              !hasActiveManual)
            '历史截止时间待确认，不参与日历和提醒',
          if (showRawDeadline) assignment.deadlineRawText!,
          if (!assignment.isExam &&
              assignment.deadlineReadFailed &&
              assignment.deadlineAt != null)
            assignment.deadlineLabel,
        ];
        final hasTimeLine = assignment.isExam ? examLines.isNotEmpty : true;
        final workStart = assignment.availableFromAt;
        final workStartText = assignment.availableFromText?.trim() ?? '';
        final workDeadline = assignment.deadlineAt;
        final hasWorkBeijingTime =
            !assignment.isExam &&
            (workStart != null || workDeadline != null || manualAt != null);
        final workTimeRows = assignment.isExam
            ? const <
                ({IconData icon, Color iconColor, String label, String value})
              >[]
            : <({IconData icon, Color iconColor, String label, String value})>[
                if (workStart != null)
                  (
                    icon: Icons.play_circle_outline_rounded,
                    iconColor: journal.muted,
                    label: '开始',
                    value: DateFormat(
                      'yyyy年M月d日 HH:mm',
                      'zh_CN',
                    ).format(AssignmentQuery.beijing(workStart)),
                  )
                else if (workStartText.isNotEmpty)
                  (
                    icon: Icons.play_circle_outline_rounded,
                    iconColor: journal.muted,
                    label: '开始',
                    value: workStartText,
                  ),
                if (workDeadline != null)
                  (
                    icon: Icons.schedule_rounded,
                    iconColor: !hasActiveManual && overdue
                        ? journal.overdueSky
                        : journal.muted,
                    label:
                        !assignment.deadlineTrusted ||
                            assignment.deadlineReadFailed
                        ? '历史截止（未核实）'
                        : '截止',
                    value: DateFormat(
                      'yyyy年M月d日 HH:mm',
                      'zh_CN',
                    ).format(AssignmentQuery.beijing(workDeadline)),
                  )
                else
                  (
                    icon: Icons.schedule_rounded,
                    iconColor: journal.muted,
                    label: '截止',
                    value: assignment.deadlineLabel,
                  ),
                if (manualAt != null)
                  (
                    icon: Icons.edit_calendar_rounded,
                    iconColor: hasActiveManual && overdue
                        ? journal.overdueSky
                        : journal.ink,
                    label: hasActiveManual ? '手动截止（官方待确认）' : '手动旧记录（已被官方接管）',
                    value: DateFormat(
                      'yyyy年M月d日 HH:mm',
                      'zh_CN',
                    ).format(AssignmentQuery.beijing(manualAt)),
                  ),
              ];
        final showManualNotice =
            _actionMessage != null &&
            _actionMessageTarget == _DetailNoticeTarget.manual;
        final pinTarget =
            original != null &&
                !isHidden &&
                AssignmentRecoveryScope.of(context) == null &&
                home.canTogglePin(original)
            ? original
            : null;
        final pinned = pinTarget != null && home.isPinned(pinTarget);
        final showOpeningNotice =
            _actionMessage != null &&
            _actionMessageTarget == _DetailNoticeTarget.opening;
        final showToolsNotice =
            _actionMessage != null &&
            _actionMessageTarget == _DetailNoticeTarget.tools;
        final showRecordsNotice =
            _actionMessage != null &&
            _actionMessageTarget == _DetailNoticeTarget.records;
        final showRestoreNotice =
            _actionMessage != null &&
            _actionMessageTarget == _DetailNoticeTarget.restore;

        return Scaffold(
          backgroundColor: journal.paper,
          body: Stack(
            children: [
              Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 540),
                  child: ListView(
                    controller: _scrollController,
                    padding: EdgeInsets.fromLTRB(
                      18,
                      JournalFloatingDetailHeader.contentTopPadding(context),
                      18,
                      JournalLayout.subpageBottomPadding(context),
                    ),
                    children: [
                      if (_actionMessageTarget == _DetailNoticeTarget.pin &&
                          _actionMessage != null) ...[
                        _DetailActionNotice(
                          key: const ValueKey('assignment-pin-result'),
                          message: _actionMessage!,
                        ),
                        const SizedBox(height: JournalSpacing.sm),
                      ],
                      JournalGroupedCard(
                        key: const ValueKey('assignment-detail-sheet'),
                        padding: const EdgeInsets.all(JournalSpacing.lg),
                        children: [
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              if (showCourseLabel) ...[
                                if (verifiedCourseKey != null)
                                  InkWell(
                                    key: const ValueKey(
                                      'assignment-detail-course-link',
                                    ),
                                    borderRadius: BorderRadius.circular(8),
                                    onTap: () {
                                      JournalMotion.tap(_displayPrefs);
                                      GoRouter.maybeOf(context)?.push(
                                        Uri(
                                          path: '/course-hub',
                                          queryParameters: {
                                            'courseKey': verifiedCourseKey,
                                          },
                                        ).toString(),
                                      );
                                    },
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                        vertical: JournalSpacing.xxs,
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Flexible(
                                            child: Text(
                                              displayCourse,
                                              key: const ValueKey(
                                                'assignment-detail-course',
                                              ),
                                              style: journal.metadata.copyWith(
                                                color: journal.ink,
                                              ),
                                            ),
                                          ),
                                          const SizedBox(
                                            width: JournalSpacing.xxs,
                                          ),
                                          Icon(
                                            Icons.chevron_right_rounded,
                                            size: 16,
                                            color: journal.muted,
                                          ),
                                        ],
                                      ),
                                    ),
                                  )
                                else
                                  Text(
                                    displayCourse,
                                    key: const ValueKey(
                                      'assignment-detail-course',
                                    ),
                                    style: journal.metadata,
                                  ),
                                const SizedBox(height: JournalSpacing.xs),
                              ],
                              if (displayTitle.isNotEmpty)
                                Text(
                                  displayTitle,
                                  key: const ValueKey(
                                    'assignment-detail-title',
                                  ),
                                  style: journal.detailTitle.copyWith(
                                    height: 1.34,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              if (statusWidgets.isNotEmpty) ...[
                                const SizedBox(height: 10),
                                Wrap(
                                  key: const ValueKey(
                                    'assignment-detail-status',
                                  ),
                                  spacing: 8,
                                  runSpacing: 6,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: statusWidgets,
                                ),
                              ],
                              if (hasTimeLine) ...[
                                const SizedBox(height: JournalSpacing.md),
                                Divider(
                                  height: 1,
                                  thickness: 0.6,
                                  color: journal.divider,
                                ),
                                const SizedBox(height: JournalSpacing.md),
                                if (assignment.isExam)
                                  Column(
                                    key: const ValueKey(
                                      'assignment-detail-time',
                                    ),
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          Expanded(
                                            child: Text(
                                              '考试安排',
                                              style: journal.metaCompact
                                                  .copyWith(
                                                    fontWeight: FontWeight.w500,
                                                  ),
                                            ),
                                          ),
                                          if (hasExamTime)
                                            Text(
                                              '北京时间',
                                              style: journal.caption,
                                            ),
                                        ],
                                      ),
                                      const SizedBox(height: JournalSpacing.sm),
                                      for (
                                        var i = 0;
                                        i < examLines.length;
                                        i++
                                      ) ...[
                                        if (i > 0) const SizedBox(height: 6),
                                        _ExamDetailRow(line: examLines[i]),
                                      ],
                                    ],
                                  )
                                else
                                  Column(
                                    key: const ValueKey(
                                      'assignment-detail-time',
                                    ),
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          Expanded(
                                            child: Text(
                                              '时间安排',
                                              style: journal.metaCompact
                                                  .copyWith(
                                                    fontWeight: FontWeight.w500,
                                                  ),
                                            ),
                                          ),
                                          if (hasWorkBeijingTime)
                                            Text(
                                              '北京时间',
                                              style: journal.caption,
                                            ),
                                        ],
                                      ),
                                      const SizedBox(height: JournalSpacing.sm),
                                      for (
                                        var i = 0;
                                        i < workTimeRows.length;
                                        i++
                                      ) ...[
                                        if (i > 0)
                                          const SizedBox(
                                            height: JournalSpacing.sm,
                                          ),
                                        Row(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Padding(
                                              padding: const EdgeInsets.only(
                                                top: JournalSpacing.xxs,
                                              ),
                                              child: Icon(
                                                workTimeRows[i].icon,
                                                size: 17,
                                                color:
                                                    workTimeRows[i].iconColor,
                                              ),
                                            ),
                                            const SizedBox(
                                              width: JournalSpacing.sm,
                                            ),
                                            Expanded(
                                              child: Column(
                                                crossAxisAlignment:
                                                    CrossAxisAlignment.start,
                                                children: [
                                                  Text(
                                                    workTimeRows[i].label,
                                                    style: journal.metaCompact,
                                                  ),
                                                  const SizedBox(height: 1),
                                                  Text(
                                                    workTimeRows[i].value,
                                                    style: journal.time
                                                        .copyWith(
                                                          fontWeight:
                                                              FontWeight.w600,
                                                        ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                          ],
                                        ),
                                      ],
                                      if (!assignment.isExam &&
                                          (canEditManual ||
                                              manualAt != null)) ...[
                                        const SizedBox(height: 10),
                                        Wrap(
                                          spacing: 8,
                                          runSpacing: 6,
                                          crossAxisAlignment:
                                              WrapCrossAlignment.center,
                                          children: [
                                            if (canEditManual)
                                              OutlinedButton.icon(
                                                key: const ValueKey(
                                                  'assignment-set-manual-deadline',
                                                ),
                                                style: OutlinedButton.styleFrom(
                                                  minimumSize: const Size(
                                                    48,
                                                    48,
                                                  ),
                                                  padding:
                                                      const EdgeInsets.symmetric(
                                                        horizontal:
                                                            JournalSpacing.md,
                                                        vertical:
                                                            JournalSpacing.sm,
                                                      ),
                                                  foregroundColor: journal.ink,
                                                  backgroundColor:
                                                      journal.parchment,
                                                  side: BorderSide(
                                                    color: journal.cardBorder,
                                                    width: 0.8,
                                                  ),
                                                ),
                                                onPressed:
                                                    _savingManualDeadline ||
                                                        _refreshing ||
                                                        _hiding
                                                    ? null
                                                    : () => _pickManualDeadline(
                                                        courseworkTarget,
                                                        existing: manualAt,
                                                      ),
                                                icon: const Icon(
                                                  Icons.edit_calendar_rounded,
                                                  size: 17,
                                                ),
                                                label: Text(
                                                  hasActiveManual
                                                      ? '修改手动截止'
                                                      : '手动设置截止时间',
                                                ),
                                              ),
                                            if (manualAt != null)
                                              TextButton.icon(
                                                key: const ValueKey(
                                                  'assignment-clear-manual-deadline',
                                                ),
                                                style: TextButton.styleFrom(
                                                  minimumSize: const Size(
                                                    48,
                                                    48,
                                                  ),
                                                  padding:
                                                      const EdgeInsets.symmetric(
                                                        horizontal: 10,
                                                        vertical:
                                                            JournalSpacing.sm,
                                                      ),
                                                  foregroundColor:
                                                      journal.berry,
                                                ),
                                                onPressed:
                                                    _savingManualDeadline ||
                                                        _refreshing ||
                                                        _hiding
                                                    ? null
                                                    : () =>
                                                          _clearManualDeadline(
                                                            courseworkTarget,
                                                          ),
                                                icon: const Icon(
                                                  Icons.clear_rounded,
                                                  size: 17,
                                                ),
                                                label: Text(
                                                  hasActiveManual
                                                      ? '清除手动截止'
                                                      : '清除手动旧记录',
                                                ),
                                              ),
                                          ],
                                        ),
                                      ],
                                      if (showManualNotice) ...[
                                        const SizedBox(
                                          height: JournalSpacing.sm,
                                        ),
                                        _DetailActionNotice(
                                          key: const ValueKey(
                                            'assignment-manual-deadline-result',
                                          ),
                                          message: _actionMessage!,
                                        ),
                                      ],
                                    ],
                                  ),
                              ],
                              if (displayDeadlineAlert != null) ...[
                                const SizedBox(height: JournalSpacing.md),
                                _DetailDeadlineAlertBanner(
                                  alert: displayDeadlineAlert,
                                  acknowledging: _acknowledgingDeadlineAlert,
                                  onAcknowledge: () =>
                                      _acknowledgeDeadlineAlert(
                                        displayDeadlineAlert,
                                      ),
                                ),
                              ] else if (acknowledgedAdvanceChange != null) ...[
                                const SizedBox(height: 10),
                                _DetailAcknowledgedChangeSummary(
                                  alert: acknowledgedAdvanceChange,
                                ),
                              ],
                              if (verificationNotes.isNotEmpty) ...[
                                const SizedBox(height: JournalSpacing.md),
                                Container(
                                  key: const ValueKey(
                                    'assignment-detail-verification',
                                  ),
                                  width: double.infinity,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 11,
                                    vertical: JournalSpacing.sm,
                                  ),
                                  decoration: BoxDecoration(
                                    color: journal.ochreBg.withValues(
                                      alpha: journal.isDark ? 0.65 : 0.72,
                                    ),
                                    borderRadius: JournalRadii.smBorder,
                                    border: Border.all(
                                      color: journal.ochreBorder,
                                      width: 0.7,
                                    ),
                                  ),
                                  child: Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Padding(
                                        padding: const EdgeInsets.only(
                                          top: JournalSpacing.xxs,
                                        ),
                                        child: Icon(
                                          Icons.info_outline_rounded,
                                          size: 15,
                                          color: journal.ochre,
                                        ),
                                      ),
                                      const SizedBox(width: JournalSpacing.sm),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            for (
                                              var i = 0;
                                              i < verificationNotes.length;
                                              i++
                                            ) ...[
                                              if (i > 0)
                                                const SizedBox(
                                                  height: JournalSpacing.xs,
                                                ),
                                              Text(
                                                verificationNotes[i],
                                                style: journal.metaCompact
                                                    .copyWith(
                                                      color: journal.ochre,
                                                      height: 1.4,
                                                    ),
                                              ),
                                            ],
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                              if (unverifiedTimes.isNotEmpty) ...[
                                const SizedBox(height: JournalSpacing.xs),
                                JournalExpansionTile(
                                  key: const ValueKey(
                                    'assignment-unverified-times',
                                  ),
                                  tilePadding: EdgeInsets.zero,
                                  childrenPadding: const EdgeInsets.only(
                                    bottom: JournalSpacing.xxs,
                                  ),
                                  title: Text(
                                    '未核实的时间记录',
                                    style: journal.metadata.copyWith(
                                      color: journal.ink,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  children: [
                                    for (final line in unverifiedTimes)
                                      Align(
                                        alignment: Alignment.centerLeft,
                                        child: Padding(
                                          padding: const EdgeInsets.only(
                                            bottom: JournalSpacing.xs,
                                          ),
                                          child: Text(
                                            line,
                                            style: journal.metadata,
                                          ),
                                        ),
                                      ),
                                    Align(
                                      alignment: Alignment.centerLeft,
                                      child: Text(
                                        '时间记录尚未核实，仅供参考，不作为当前考试安排。以上时间均为北京时间。',
                                        style: journal.metaCompact,
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ],
                          ),
                        ],
                      ),
                      if (showPersonalPreview) ...[
                        const SizedBox(height: JournalSpacing.md),
                        _DetailPersonalNotePreviewCard(
                          targetAssignmentId: personalTargetId,
                          note: notePreviewText,
                          steps: personalSteps,
                        ),
                      ],
                      if (isHidden) ...[
                        const SizedBox(height: JournalSpacing.lg),
                        Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: journal.parchment,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Icon(
                                    Icons.visibility_off_rounded,
                                    color: journal.muted,
                                    size: 20,
                                  ),
                                  SizedBox(width: 10),
                                  Expanded(
                                    child: Text(
                                      '当前课业已在本机隐藏，不参与首页、日历、统计、小组件与提醒',
                                      style: journal.metadata,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 10),
                              OutlinedButton.icon(
                                style: OutlinedButton.styleFrom(
                                  backgroundColor: journal.sheet,
                                ),
                                onPressed: _hiding || _opening || _refreshing
                                    ? null
                                    : () => _restore(sourceGroup, original!),
                                icon: const Icon(
                                  Icons.visibility_rounded,
                                  size: 18,
                                ),
                                label: const Text('恢复到课业清单'),
                              ),
                              if (showRestoreNotice) ...[
                                const SizedBox(height: 10),
                                _DetailActionNotice(message: _actionMessage!),
                              ],
                            ],
                          ),
                        ),
                      ],
                      if (showRequirements) ...[
                        const SizedBox(height: 14),
                        JournalGroupedCard(
                          title: reqDisplay.title,
                          dividerIndent: 16,
                          children: [
                            if (reqDisplay.body.isNotEmpty)
                              Padding(
                                padding: EdgeInsets.fromLTRB(
                                  JournalSpacing.lg,
                                  JournalSpacing.md,
                                  JournalSpacing.lg,
                                  reqDisplay.trimmedRedundantLines ? 10 : 14,
                                ),
                                child: Text(
                                  reqDisplay.body,
                                  key: const ValueKey(
                                    'assignment-detail-requirements',
                                  ),
                                  style: journal.body.copyWith(
                                    color: journal.ink,
                                    height: 1.55,
                                  ),
                                ),
                              ),
                            if (reqDisplay.trimmedRedundantLines)
                              _RawNoticeTile(
                                tileKey: reqDisplay.body.isEmpty
                                    ? const ValueKey(
                                        'assignment-detail-requirements',
                                      )
                                    : null,
                                rawText: reqDisplay.rawText,
                              ),
                          ],
                        ),
                      ],
                      if (sources.length > 1) ...[
                        const SizedBox(height: 14),
                        JournalGroupedCard(
                          children: [
                            JournalExpansionTile(
                              key: const ValueKey('assignment-source-records'),
                              tilePadding: const EdgeInsets.symmetric(
                                horizontal: 14,
                              ),
                              childrenPadding: const EdgeInsets.only(
                                bottom: JournalSpacing.sm,
                              ),
                              title: Text(
                                '来源记录 · ${sources.length} 条',
                                style: journal.metadata.copyWith(
                                  color: journal.ink,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              children: [
                                for (final source in sources)
                                  ListTile(
                                    dense: true,
                                    contentPadding: const EdgeInsets.symmetric(
                                      horizontal: 14,
                                    ),
                                    title: Text(
                                      '${_sourceType(source)} · ${source.statusLabel}',
                                    ),
                                    subtitle: Text(
                                      '读取 ${DateFormat('yyyy-MM-dd HH:mm').format(source.lastSyncedAt.toLocal())}',
                                    ),
                                    trailing: TextButton(
                                      onPressed: () =>
                                          _showSourceDetail(source),
                                      child: const Text('查看'),
                                    ),
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ],
                      const SizedBox(height: JournalSpacing.lg),
                      LayoutBuilder(
                        builder: (context, constraints) {
                          final stackButtons =
                              constraints.maxWidth < 380 ||
                              MediaQuery.textScalerOf(context).scale(14) >=
                                  16.5;
                          final primaryBtn = JournalPrimaryButton(
                            buttonKey: const ValueKey('assignment-detail-open'),
                            height: 48,
                            padding: stackButtons
                                ? null
                                : const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: JournalSpacing.md,
                                  ),
                            singleLineLabel: !stackButtons,
                            onPressed:
                                _opening || _hiding || _currentUrl == null
                                ? null
                                : _openAssignment,
                            icon: Icons.open_in_new_rounded,
                            label: _opening
                                ? '正在打开…'
                                : assignment.isExam
                                ? '在学习通内查看$_itemLabel'
                                : '在学习通内打开$_itemLabel',
                          );
                          final secondaryBtn = JournalSecondaryButton(
                            buttonKey: const ValueKey(
                              'assignment-detail-open-web',
                            ),
                            height: 48,
                            outlined: true,
                            padding: stackButtons
                                ? null
                                : const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: JournalSpacing.md,
                                  ),
                            singleLineLabel: !stackButtons,
                            onPressed:
                                _opening || _hiding || _currentUrl == null
                                ? null
                                : _openWeb,
                            icon: Icons.open_in_browser_rounded,
                            label: _opening ? '正在请求浏览器…' : '打开$_itemLabel网页',
                          );
                          if (stackButtons) {
                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                primaryBtn,
                                const SizedBox(height: 10),
                                secondaryBtn,
                              ],
                            );
                          }
                          return IntrinsicHeight(
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Expanded(child: primaryBtn),
                                const SizedBox(width: 10),
                                Expanded(child: secondaryBtn),
                              ],
                            ),
                          );
                        },
                      ),
                      const SizedBox(height: JournalSpacing.sm),
                      if (_currentUrl != null)
                        Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: JournalSpacing.xs,
                          ),
                          child: Text(
                            '将在学习通内打开$_itemLabel网页；浏览器打开可能需要另行登录，返回可刷新核对状态。',
                            style: journal.metaCompact.copyWith(height: 1.45),
                          ),
                        )
                      else
                        Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: JournalSpacing.xs,
                          ),
                          child: Text(
                            switch (AssignmentWebLink.unavailableReason(
                              assignment,
                            )) {
                              AssignmentWebLinkUnavailableReason.notOpenYet =>
                                '$_itemLabel尚未开放，暂无法在学习通内打开；开放后刷新即可查看。',
                              AssignmentWebLinkUnavailableReason
                                  .unsupportedType =>
                                '当前$_itemLabel类型暂不支持直接外跳学习通，请在学习通内查看。',
                              _ => '$_itemLabel链接暂不可用，请刷新信息后再试。',
                            },
                            style: journal.metaCompact.copyWith(
                              color: journal.ochre,
                              height: 1.45,
                            ),
                          ),
                        ),
                      if (showOpeningNotice) ...[
                        const SizedBox(height: 10),
                        _DetailActionNotice(
                          key: const ValueKey('assignment-open-result'),
                          message: _actionMessage!,
                        ),
                      ],
                      const SizedBox(height: JournalSpacing.lg),
                      JournalGroupedCard(
                        title: '手记工具',
                        dividerIndent: 52,
                        children: [
                          JournalGroupTile(
                            onTap: () => context.push(
                              '/personal/${Uri.encodeComponent(widget.assignmentId)}',
                            ),
                            icon: Icons.edit_note_rounded,
                            title: '个人清单与备注',
                            showChevron: true,
                          ),
                          if (!isHidden &&
                              !assignment.isExam &&
                              !assignment.isCompleted)
                            JournalGroupTile(
                              key: const ValueKey(
                                'assignment-detail-local-complete',
                              ),
                              onTap:
                                  _savingManualDeadline ||
                                      _hiding ||
                                      _refreshing
                                  ? null
                                  : () => _toggleLocallyCompleted(
                                      courseworkTarget,
                                      !localDoneOnly,
                                    ),
                              icon: localDoneOnly
                                  ? Icons.undo_rounded
                                  : Icons.check_circle_outline_rounded,
                              iconColor:
                                  _savingManualDeadline ||
                                      _hiding ||
                                      _refreshing
                                  ? journal.muted
                                  : journal.ink,
                              titleColor:
                                  _savingManualDeadline ||
                                      _hiding ||
                                      _refreshing
                                  ? journal.muted
                                  : journal.ink,
                              title: localDoneOnly ? '撤销本机完成标记' : '标记为本机已完成',
                              showChevron: false,
                            ),
                          if (showToolsNotice)
                            Padding(
                              padding: const EdgeInsets.fromLTRB(
                                JournalSpacing.md,
                                JournalSpacing.sm,
                                JournalSpacing.md,
                                JournalSpacing.sm,
                              ),
                              child: _DetailActionNotice(
                                key: const ValueKey('assignment-tools-result'),
                                message: _actionMessage!,
                              ),
                            ),
                          if (!isHidden)
                            JournalGroupTile(
                              onTap: () => context.push(
                                '/plan?focus=${Uri.encodeComponent(assignment.id)}',
                              ),
                              icon: Icons.checklist_rounded,
                              title: '安排每日计划',
                              showChevron: true,
                            ),
                          JournalGroupTile(
                            onTap: () => context.push(
                              '/reminder-status/assignment/'
                              '${Uri.encodeComponent(assignment.id)}',
                            ),
                            icon: Icons.notifications_active_rounded,
                            title: '提醒状态',
                            showChevron: true,
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      JournalGroupedCard(
                        title: '记录管理',
                        dividerIndent: 52,
                        children: [
                          JournalGroupTile(
                            onTap: _refreshing || sync.isLoading || _hiding
                                ? null
                                : _refresh,
                            icon: Icons.refresh_rounded,
                            iconColor: _refreshing || sync.isLoading || _hiding
                                ? journal.muted
                                : journal.ink,
                            titleColor: _refreshing || sync.isLoading || _hiding
                                ? journal.muted
                                : journal.ink,
                            title: _refreshing ? '正在刷新…' : '刷新$_itemLabel信息',
                            showChevron: false,
                            trailing: _refreshing
                                ? SizedBox(
                                    width: 18,
                                    height: 18,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: journal.accent,
                                    ),
                                  )
                                : null,
                          ),
                          JournalGroupTile(
                            onTap: _currentUrl == null || _hiding
                                ? null
                                : _copyLink,
                            icon: Icons.copy_rounded,
                            iconColor: _currentUrl == null || _hiding
                                ? journal.muted
                                : journal.ink,
                            titleColor: _currentUrl == null || _hiding
                                ? journal.muted
                                : journal.ink,
                            title: '复制$_itemLabel链接',
                            showChevron: false,
                          ),
                          if (showRecordsNotice)
                            Padding(
                              padding: const EdgeInsets.fromLTRB(
                                JournalSpacing.md,
                                JournalSpacing.sm,
                                JournalSpacing.md,
                                JournalSpacing.sm,
                              ),
                              child: _DetailActionNotice(
                                key: const ValueKey(
                                  'assignment-records-result',
                                ),
                                message: _actionMessage!,
                              ),
                            ),
                          if (!isHidden && !assignment.isCompleted)
                            JournalGroupTile(
                              key: const ValueKey('assignment-detail-hide'),
                              onTap: _hiding || _opening || _refreshing
                                  ? null
                                  : _hide,
                              icon: Icons.visibility_off_rounded,
                              iconColor: _hiding || _opening || _refreshing
                                  ? journal.muted
                                  : journal.berry,
                              titleColor: _hiding || _opening || _refreshing
                                  ? journal.muted
                                  : journal.berry,
                              showChevron: false,
                              title: sources.length > 1
                                  ? '在本机隐藏此$_itemLabel（${sources.length} 条来源）'
                                  : '在本机隐藏此$_itemLabel',
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: JournalFloatingDetailHeader(
                  backKey: const ValueKey('assignment-detail-back'),
                  title: displayTitle,
                  progressListenable: _headerProgress,
                  onBack: () => context.canPop()
                      ? context.pop()
                      : context.go('/assignments'),
                  trailing: pinTarget == null
                      ? null
                      : ValueListenableBuilder<double>(
                          valueListenable: _headerProgress,
                          builder: (context, progress, _) =>
                              JournalFloatingActionCapsule(
                                buttonKey: const ValueKey(
                                  'assignment-detail-pin',
                                ),
                                label: pinned ? '已置顶' : '置顶',
                                icon: pinned
                                    ? Icons.push_pin_rounded
                                    : Icons.push_pin_outlined,
                                active: pinned,
                                enabled: !_togglingPin && !_hiding,
                                scrollProgress: progress,
                                onPressed: () => _togglePin(pinTarget),
                              ),
                        ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

enum _DetailNoticeTarget { opening, tools, records, restore, pin, manual }

class _DetailActionNotice extends StatelessWidget {
  const _DetailActionNotice({super.key, required this.message});

  final String message;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(
      horizontal: JournalSpacing.md,
      vertical: 9,
    ),
    decoration: BoxDecoration(
      color: Journal.of(context).sage.withValues(alpha: 0.65),
      borderRadius: JournalRadii.smBorder,
    ),
    child: Semantics(
      liveRegion: true,
      child: Text(
        message,
        style: Journal.of(context).metadata.copyWith(
          color: Journal.of(context).ink,
          fontWeight: FontWeight.w600,
        ),
      ),
    ),
  );
}

class _ExamDetailRow extends StatelessWidget {
  const _ExamDetailRow({required this.line});

  final String line;

  IconData _iconFor(String text) {
    if (text.startsWith('开考')) return Icons.play_circle_outline_rounded;
    if (text.startsWith('结束')) return Icons.stop_circle_rounded;
    if (text.startsWith('时长')) return Icons.timer_rounded;
    if (text.startsWith('地点')) return Icons.place_rounded;
    return Icons.schedule_rounded;
  }

  @override
  Widget build(BuildContext context) {
    final journal = Journal.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: JournalSpacing.xxs),
          child: Icon(_iconFor(line), size: 17, color: journal.muted),
        ),
        const SizedBox(width: JournalSpacing.sm),
        Expanded(
          child: Text(
            line,
            style: journal.time.copyWith(fontWeight: FontWeight.w500),
          ),
        ),
      ],
    );
  }
}

class _RawNoticeTile extends StatelessWidget {
  const _RawNoticeTile({this.tileKey, required this.rawText});

  final Key? tileKey;
  final String rawText;

  @override
  Widget build(BuildContext context) {
    final journal = Journal.of(context);
    return JournalExpansionTile(
      key: tileKey,
      tilePadding: const EdgeInsets.symmetric(horizontal: JournalSpacing.lg),
      childrenPadding: const EdgeInsets.fromLTRB(
        JournalSpacing.lg,
        0,
        JournalSpacing.lg,
        JournalSpacing.md,
      ),
      title: Text(
        '查看通知原文',
        style: journal.metadata.copyWith(fontWeight: FontWeight.w500),
      ),
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: SelectableText(
            rawText,
            style: journal.metaCompact.copyWith(height: 1.5),
          ),
        ),
      ],
    );
  }
}

class _DetailDeadlineAlertBanner extends StatelessWidget {
  const _DetailDeadlineAlertBanner({
    required this.alert,
    required this.onAcknowledge,
    this.acknowledging = false,
  });

  final AssignmentChange alert;
  final VoidCallback? onAcknowledge;
  final bool acknowledging;

  static String _formatBeijing(DateTime utcTime) =>
      DateFormat('yyyy年M月d日 HH:mm').format(AssignmentQuery.beijing(utcTime));

  @override
  Widget build(BuildContext context) {
    final journal = Journal.of(context);
    final beforeUtc = alert.effectiveBeforeUtc;
    final afterUtc = alert.effectiveAfterUtc;
    final oldLabel = beforeUtc == null ? '待确认' : _formatBeijing(beforeUtc);
    final newLabel = afterUtc == null ? '待确认' : _formatBeijing(afterUtc);
    final headline = beforeUtc == null ? '时间变更：官方截止已明确' : '时间变更：官方截止已提前';
    return Container(
      key: const ValueKey('assignment-detail-deadline-alert'),
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(11, 9, JournalSpacing.sm, 6),
      decoration: BoxDecoration(
        color: journal.ochreBg,
        borderRadius: JournalRadii.smBorder,
        border: Border.all(color: journal.ochreBorder, width: 0.8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: JournalSpacing.xxs),
                child: Icon(
                  Icons.update_rounded,
                  size: 16,
                  color: journal.ochre,
                ),
              ),
              const SizedBox(width: JournalSpacing.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      headline,
                      style: journal.metaCompact.copyWith(
                        color: journal.ochre,
                        fontWeight: FontWeight.w700,
                        height: 1.35,
                      ),
                    ),
                    const SizedBox(height: JournalSpacing.xxs),
                    Text(
                      '原截止：$oldLabel → 新截止：$newLabel（北京时间）',
                      style: journal.metaCompact.copyWith(
                        color: journal.ink,
                        height: 1.4,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              key: const ValueKey('assignment-detail-deadline-alert-ack'),
              style: TextButton.styleFrom(
                minimumSize: const Size(48, 40),
                padding: const EdgeInsets.symmetric(
                  horizontal: JournalSpacing.md,
                  vertical: 6,
                ),
                foregroundColor: journal.ochre,
              ),
              onPressed: acknowledging ? null : onAcknowledge,
              child: Text(acknowledging ? '确认中…' : '知道了'),
            ),
          ),
        ],
      ),
    );
  }
}

class _DetailAcknowledgedChangeSummary extends StatelessWidget {
  const _DetailAcknowledgedChangeSummary({required this.alert});

  final AssignmentChange alert;

  @override
  Widget build(BuildContext context) {
    final journal = Journal.of(context);
    final beforeUtc = alert.effectiveBeforeUtc;
    final afterUtc = alert.effectiveAfterUtc;
    final oldLabel = beforeUtc == null
        ? '待确认'
        : _DetailDeadlineAlertBanner._formatBeijing(beforeUtc);
    final newLabel = afterUtc == null
        ? '待确认'
        : _DetailDeadlineAlertBanner._formatBeijing(afterUtc);
    return Text(
      '已确认时间变更：原截止 $oldLabel → 新截止 $newLabel（北京时间）',
      key: const ValueKey('assignment-detail-deadline-history-summary'),
      style: journal.caption.copyWith(color: journal.subtle, height: 1.4),
    );
  }
}

class _DetailPersonalNotePreviewCard extends StatelessWidget {
  const _DetailPersonalNotePreviewCard({
    required this.targetAssignmentId,
    required this.note,
    required this.steps,
  });

  final String targetAssignmentId;
  final String note;
  final List<PersonalStep> steps;

  @override
  Widget build(BuildContext context) {
    final journal = Journal.of(context);
    final doneSteps = steps.where((s) => s.done).length;
    return Material(
      key: const ValueKey('assignment-detail-personal-preview'),
      color: journal.sheet,
      shape: RoundedRectangleBorder(
        borderRadius: JournalRadii.mdBorder,
        side: BorderSide(color: journal.cardBorder, width: 0.8),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => GoRouter.maybeOf(
          context,
        )?.push('/personal/${Uri.encodeComponent(targetAssignmentId)}'),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: 14,
              vertical: JournalSpacing.md,
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 1),
                  child: Icon(
                    Icons.edit_note_rounded,
                    size: 19,
                    color: journal.accent,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            '个人便签',
                            style: journal.metadata.copyWith(
                              color: journal.ink,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          if (steps.isNotEmpty)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 1.5,
                              ),
                              decoration: BoxDecoration(
                                color: journal.parchment,
                                borderRadius: JournalRadii.xsBorder,
                              ),
                              child: Text(
                                '清单 $doneSteps/${steps.length}',
                                style: journal.microBadge.copyWith(
                                  color: journal.muted,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                        ],
                      ),
                      if (note.isNotEmpty) ...[
                        const SizedBox(height: JournalSpacing.xs),
                        Text(
                          note,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: journal.dayHeading.copyWith(
                            color: journal.ink,
                            height: 1.45,
                            fontWeight: FontWeight.w400,
                          ),
                        ),
                      ] else if (steps.isNotEmpty) ...[
                        const SizedBox(height: JournalSpacing.xs),
                        Text(
                          steps
                              .firstWhere(
                                (s) => !s.done,
                                orElse: () => steps.first,
                              )
                              .text,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: journal.metadata.copyWith(
                            color: journal.muted,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: JournalSpacing.xs),
                Padding(
                  padding: const EdgeInsets.only(top: 1),
                  child: Icon(
                    Icons.chevron_right_rounded,
                    size: 18,
                    color: journal.muted,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

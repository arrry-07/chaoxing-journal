import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../app/journal.dart';
import '../app/transient_feedback.dart';
import 'package:journal_core/journal_core.dart';
import '../domain/scope/journal_scope.dart';
import 'widgets/campus_week_grid.dart';
import 'widgets/journal_buttons.dart';
import 'widgets/journal_empty_state.dart';
import 'widgets/journal_feature_card.dart';
import 'widgets/journal_grouped_card.dart';
import 'widgets/journal_modal_sheet.dart';
import 'widgets/journal_subpage_scaffold.dart';

class CampusScreen extends StatefulWidget {
  const CampusScreen({
    super.key,
    this.controller,
    this.source,
    this.focusId,
    this.clock,
  });
  final CampusController? controller;
  final CampusSource? source;
  final String? focusId;
  final DateTime Function()? clock;

  static const paths = <CampusSource, String>{
    CampusSource.schedule: '/campus/schedule',
    CampusSource.grades: '/campus/grades',
    CampusSource.exams: '/campus/exams',
    CampusSource.physics: '/campus/physics-lab',
    CampusSource.mooc: '/campus/mooc',
    CampusSource.classrooms: '/campus/classrooms',
  };

  @override
  State<CampusScreen> createState() => _CampusScreenState();
}

class _CampusScreenState extends State<CampusScreen> {
  CampusController get store =>
      widget.controller ?? JournalScope.readCampusOf(context)!;
  final _focusKey = GlobalKey();
  int _week = 1;
  int _day = 1;
  int _period = 1;
  int _lastPeriod = 2;
  String _campus = '';
  bool _choosingDorm = false;
  CampusDataset? _selectedSchedule;
  String? _selectedScheduleSemester;
  int? _scheduleWeek;
  bool? _showWeekendOverride;
  String? _gradeSemester;

  static const _gatewayDisclosure =
      '手机至学校统一认证与 WebVPN 网关全程使用 HTTPS，校内老系统由学校网关在内网代转。';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final target = _focusKey.currentContext;
      if (target != null) {
        Scrollable.ensureVisible(target);
      } else {
        final source = widget.source;
        if (source != null &&
            source != CampusSource.classrooms &&
            store.isBound &&
            store.data(source) == null) {
          store.refresh(source);
        }
      }
    });
  }

  Future<void> _signIn() async {
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _CampusLoginDialog(store: store),
    );
    store.cancelSignIn();
  }

  Future<void> _unbind() async {
    if (!store.unbindingPending) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: const Text('解除校园账号绑定？'),
          content: const Text('将清理本机保存的校园账号、校园记录和校园提醒。'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialog, true),
              child: const Text('解除绑定'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
    }
    try {
      await store.unbind();
    } on Object {
      if (mounted) showJournalMessage(context, '校园记录仍在清理，请稍后重试');
    }
  }

  Future<void> _refresh() async {
    final source = widget.source;
    if (source == null || !store.isBound || store.isRefreshing(source)) return;
    if (source == CampusSource.classrooms && _lastPeriod < _period) {
      showJournalMessage(context, '结束节次不能早于开始节次');
      return;
    }
    await store.refresh(
      source,
      classroom: source == CampusSource.classrooms
          ? (
              week: _week,
              weekday: _day,
              firstPeriod: _period,
              lastPeriod: _lastPeriod,
              campus: _campus,
            )
          : null,
    );
    if (mounted && source == CampusSource.schedule) {
      setState(() {
        _selectedSchedule = null;
        _selectedScheduleSemester = null;
        _scheduleWeek = null;
      });
    }
  }

  Future<void> _physicsPassword() async {
    var value = '';
    final password = await showDialog<String>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('大物实验平台密码'),
        content: TextField(
          obscureText: true,
          onChanged: (text) => value = text,
          decoration: const InputDecoration(labelText: '独立密码'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () {
              if (value.isNotEmpty) Navigator.pop(dialog, value);
            },
            child: const Text('验证并刷新'),
          ),
        ],
      ),
    );
    if (password != null && mounted) {
      await store.refresh(CampusSource.physics, physicsPassword: password);
    }
  }

  Future<T?> _choose<T>(
    String title,
    List<T> choices,
    String Function(T) label, {
    T? selected,
  }) {
    return showJournalModalSheet<T>(
      context: context,
      builder: (sheetContext) {
        final journal = Journal.of(sheetContext);
        final maxHeight = MediaQuery.sizeOf(sheetContext).height * 0.62;
        return SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              JournalSpacing.xl,
              JournalSpacing.md,
              JournalSpacing.xl,
              18,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                JournalModalSheetHeader(
                  title: title,
                  onClose: () => Navigator.pop(sheetContext),
                ),
                const SizedBox(height: 10),
                if (choices.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      vertical: JournalSpacing.xl,
                    ),
                    child: Text(
                      '学校暂未返回可选项',
                      textAlign: TextAlign.center,
                      style: journal.metadata,
                    ),
                  )
                else
                  ConstrainedBox(
                    constraints: BoxConstraints(maxHeight: maxHeight),
                    child: SingleChildScrollView(
                      child: JournalGroupedCard(
                        elevated: false,
                        children: [
                          for (final choice in choices)
                            JournalGroupTile(
                              title: label(choice),
                              showChevron: false,
                              trailing: selected != null && choice == selected
                                  ? Icon(
                                      Icons.check_rounded,
                                      size: 19,
                                      color: journal.accent,
                                    )
                                  : null,
                              onTap: () => Navigator.pop(sheetContext, choice),
                            ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _selectDorm() async {
    if (_choosingDorm) return;
    setState(() => _choosingDorm = true);
    final epoch = store.campusBindingEpoch;
    try {
      final site = await _choose(
        '选择校区',
        CampusCardSite.values,
        (site) => site.label,
      );
      if (site == null || !mounted || store.campusBindingEpoch != epoch) return;
      final buildings = await store.buildings(site);
      if (!mounted || store.campusBindingEpoch != epoch) return;
      final building = await _choose('选择宿舍楼', buildings, (item) => item.label);
      if (building == null || !mounted || store.campusBindingEpoch != epoch) {
        return;
      }
      final rooms = await store.rooms(site, building.id);
      if (!mounted || store.campusBindingEpoch != epoch) return;
      final room = await _choose('选择房间', rooms, (item) => item.label);
      if (room == null || !mounted || store.campusBindingEpoch != epoch) return;
      await store.refresh(
        CampusSource.electricity,
        dorm: (site: site, building: building, room: room),
      );
    } on Object {
      if (mounted && store.campusBindingEpoch == epoch) {
        showJournalMessage(context, '宿舍资料暂时无法查询');
      }
    } finally {
      if (mounted) setState(() => _choosingDorm = false);
    }
  }

  Future<void> _showKeyValueSheet({
    required String title,
    String? subtitle,
    required List<(String, String)> rows,
  }) {
    return showJournalModalSheet<void>(
      context: context,
      builder: (sheetContext) {
        final journal = Journal.of(sheetContext);
        final maxHeight = MediaQuery.sizeOf(sheetContext).height * 0.65;
        return SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              JournalSpacing.xl,
              JournalSpacing.md,
              JournalSpacing.xl,
              JournalSpacing.xl,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                JournalModalSheetHeader(
                  title: title,
                  onClose: () => Navigator.pop(sheetContext),
                ),
                if (subtitle != null && subtitle.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text(subtitle, style: journal.metadata),
                ],
                const SizedBox(height: JournalSpacing.md),
                ConstrainedBox(
                  constraints: BoxConstraints(maxHeight: maxHeight),
                  child: SingleChildScrollView(
                    child: JournalGroupedCard(
                      elevated: false,
                      children: [
                        for (final (k, v) in rows)
                          Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 11,
                            ),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                SizedBox(
                                  width: 88,
                                  child: Text(
                                    k,
                                    style: journal.metadata.copyWith(
                                      color: journal.subtle,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text(
                                    v,
                                    textAlign: TextAlign.end,
                                    style: journal.label.copyWith(
                                      color: journal.ink,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                JournalSecondaryButton(
                  label: '关闭',
                  height: 44,
                  onPressed: () => Navigator.pop(sheetContext),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _details(CampusEntry entry, bool grade) async {
    final epoch = store.campusBindingEpoch;
    final details = <String, String>{...entry.details};
    if (grade) {
      try {
        details.addAll(await store.gradeDetail(entry.id));
      } on Object {
        details['明细'] = '暂时无法读取';
      }
    }
    if (!mounted || store.campusBindingEpoch != epoch) return;
    final rows = <(String, String)>[
      if (entry.startAt != null) ('开始时间', _stamp(entry.startAt!)),
      if (entry.endAt != null) ('结束时间', _stamp(entry.endAt!)),
      for (final item in details.entries)
        if (item.value.isNotEmpty) (item.key, item.value),
    ];
    await _showKeyValueSheet(
      title: entry.title,
      subtitle: entry.subtitle,
      rows: rows.isEmpty ? [('状态', '暂无更多明细')] : rows,
    );
  }

  Future<void> _meetingDetails(CampusMeeting meeting) {
    final startIdx = meeting.firstPeriod - 1;
    final startClock =
        startIdx >= 0 && startIdx < CampusWeekGrid.periodStarts.length
        ? '（${CampusWeekGrid.periodStarts[startIdx]} 起）'
        : '';
    final weekList = meeting.weeks.toList()..sort();
    final weekSummary = weekList.isEmpty
        ? ''
        : weekList.length == 1
        ? '第 ${weekList.first} 周'
        : '第 ${weekList.first}–${weekList.last} 周（共 ${weekList.length} 周）';
    return _showKeyValueSheet(
      title: meeting.title,
      rows: [
        ('上课节次', '第 ${meeting.firstPeriod}–${meeting.lastPeriod} 节$startClock'),
        if (meeting.room.isNotEmpty) ('上课地点', meeting.room),
        if (meeting.teacher.isNotEmpty) ('任课教师', meeting.teacher),
        if (weekSummary.isNotEmpty) ('周次范围', weekSummary),
      ],
    );
  }

  static String _stamp(DateTime time) =>
      DateFormat('M月d日 HH:mm').format(BeijingTime.wallClock(time));

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.controller ?? JournalScope.maybeCampusOf(context)!,
    builder: (context, _) {
      final source = widget.source;
      return JournalSubpageScaffold(
        title: source?.label ?? '长沙理工校园服务',
        actions: [
          if (source != null && store.isBound)
            IconButton(
              tooltip: '刷新',
              icon: const Icon(Icons.refresh_rounded),
              onPressed: store.isRefreshing(source) ? null : _refresh,
            ),
        ],
        body: ListView(
          padding: JournalLayout.subpagePadding(context),
          children: [
            if (store.storageIssue case final issue?) ...[
              JournalCalloutBanner(
                icon: Icons.warning_amber_rounded,
                message: issue,
                toneColor: Journal.of(context).examOrange,
                backgroundColor: Journal.of(context).examOrangeBg,
              ),
              const SizedBox(height: JournalSpacing.md),
            ],
            if (store.unbindingPending)
              JournalGroupedCard(
                children: [
                  JournalGroupTile(
                    title: '继续清理校园记录',
                    icon: Icons.cleaning_services_rounded,
                    onTap: _unbind,
                  ),
                ],
              )
            else if (!store.isBound) ...[
              JournalFeatureCard(
                icon: Icons.account_balance_rounded,
                title: '绑定校园账号',
                subtitle: '绑定长沙理工统一认证账号后即可查看课表、成绩与电量',
                onTap: _signIn,
              ),
              const SizedBox(height: JournalSpacing.md),
              const JournalCalloutBanner(
                icon: Icons.lock_rounded,
                message: _gatewayDisclosure,
              ),
            ] else if (source == null)
              ..._overview(context)
            else
              ..._sourceView(context, source),
          ],
        ),
      );
    },
  );

  String _serviceSummary(CampusSource source) {
    final data = store.data(source);
    return switch (source) {
      CampusSource.schedule => () {
        final next = store.nextClass((widget.clock ?? DateTime.now)());
        if (next != null) return '下节 ${next.$1.title}';
        if (data != null && data.meetings.isNotEmpty) {
          return '${data.semester ?? '本学期'} · 周视图课表';
        }
        return '查看周视图课表';
      }(),
      CampusSource.grades => () {
        final gpa = data?.weightedGradePoint;
        if (gpa != null) {
          return 'GPA ${gpa.toStringAsFixed(2)} · ${data!.entries.length} 门';
        }
        if (data != null && data.entries.isNotEmpty) {
          return '已读取 ${data.entries.length} 门成绩';
        }
        return '各学期成绩与绩点';
      }(),
      CampusSource.exams =>
        data != null && data.entries.isNotEmpty
            ? '${data.entries.length} 场考试安排'
            : '教务考表查询',
      CampusSource.physics =>
        data != null && data.entries.isNotEmpty
            ? '${data.entries.length} 项实验记录'
            : '实验排期与选课配额',
      CampusSource.mooc =>
        data != null && data.entries.isNotEmpty
            ? '${data.entries.length} 项网课任务'
            : '校内网课与测验',
      CampusSource.classrooms => '按节次查云塘 / 金盆岭',
      CampusSource.electricity => '实时查询宿舍电量',
    };
  }

  ({IconData icon, Color bg, Color fg}) _serviceVisual(
    JournalPalette journal,
    CampusSource source,
  ) => switch (source) {
    CampusSource.schedule => (
      icon: Icons.calendar_view_week_rounded,
      bg: journal.sage,
      fg: journal.accent,
    ),
    CampusSource.grades => (
      icon: Icons.school_rounded,
      bg: journal.todoGreenBg,
      fg: journal.todoGreen,
    ),
    CampusSource.exams => (
      icon: Icons.assignment_rounded,
      bg: journal.examOrangeBg,
      fg: journal.examOrange,
    ),
    CampusSource.physics => (
      icon: Icons.science_rounded,
      bg: journal.ochreBg,
      fg: journal.ochre,
    ),
    CampusSource.mooc => (
      icon: Icons.laptop_chromebook_rounded,
      bg: journal.parchment,
      fg: journal.ink,
    ),
    CampusSource.classrooms => (
      icon: Icons.meeting_room_rounded,
      bg: journal.parchment,
      fg: journal.muted,
    ),
    CampusSource.electricity => (
      icon: Icons.bolt_rounded,
      bg: journal.todoGreenBg,
      fg: journal.todoGreen,
    ),
  };

  Widget _buildElectricityCard(BuildContext context) {
    final journal = Journal.of(context);
    final power = store.data(CampusSource.electricity)?.entries.firstOrNull;
    final refreshing = store.isRefreshing(CampusSource.electricity);
    final updated = store.updatedAt(CampusSource.electricity);
    final errorMsg = store.error(CampusSource.electricity);

    if (power == null && store.dorm == null) {
      final prompt = JournalFeatureCard(
        icon: Icons.bolt_rounded,
        title: '选择宿舍查看电量',
        subtitle: '绑定云塘或金盆岭宿舍后实时查看余量',
        accentColor: journal.todoGreen,
        onTap: _choosingDorm ? null : _selectDorm,
      );
      if (errorMsg == null) return prompt;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          prompt,
          const SizedBox(height: JournalSpacing.sm),
          JournalCalloutBanner(
            icon: Icons.info_outline_rounded,
            message: errorMsg,
            toneColor: journal.berry,
            backgroundColor: journal.berryBg,
          ),
        ],
      );
    }

    final rawSubtitle = power?.subtitle ?? '';
    final numericMatch = RegExp(r'(-?\d+(?:\.\d+)?)').firstMatch(rawSubtitle);
    final numericValue = numericMatch == null
        ? null
        : double.tryParse(numericMatch.group(1)!);
    final statusTone = numericValue == null
        ? null
        : numericValue < 20
        ? (label: '请尽快充值', bg: journal.berryBg, fg: journal.berry)
        : numericValue < 50
        ? (label: '电量偏低', bg: journal.examOrangeBg, fg: journal.examOrange)
        : (label: '电量充足', bg: journal.todoGreenBg, fg: journal.todoGreen);
    final roomTitle =
        power?.title ??
        (store.dorm == null
            ? '选择宿舍'
            : '${store.dorm!.building.label} ${store.dorm!.room.label}');

    return JournalGroupedCard(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
            JournalSpacing.lg,
            14,
            JournalSpacing.lg,
            14,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(Icons.bolt_rounded, size: 18, color: journal.todoGreen),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      roomTitle,
                      style: journal.label.copyWith(color: journal.muted),
                    ),
                  ),
                  IconButton(
                    tooltip: '刷新电量',
                    visualDensity: VisualDensity.compact,
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(
                      minWidth: 32,
                      minHeight: 32,
                    ),
                    alignment: Alignment.centerRight,
                    onPressed: refreshing
                        ? null
                        : () => store.refresh(CampusSource.electricity),
                    icon: refreshing
                        ? SizedBox.square(
                            dimension: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: journal.ink,
                            ),
                          )
                        : Icon(
                            Icons.refresh_rounded,
                            size: 20,
                            color: journal.ink,
                          ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  if (numericValue != null) ...[
                    Text(
                      numericValue.toStringAsFixed(2),
                      style: journal.statHero,
                    ),
                    const SizedBox(width: JournalSpacing.xs),
                    Text(
                      '度',
                      style: journal.metadata.copyWith(color: journal.subtle),
                    ),
                  ] else
                    Expanded(
                      child: Text(
                        rawSubtitle.isEmpty ? '点击右上角刷新电量' : rawSubtitle,
                        style: journal.section,
                      ),
                    ),
                  if (numericValue != null) const Spacer(),
                  if (statusTone != null)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 9,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: statusTone.bg,
                        borderRadius: JournalRadius.fullBorder,
                      ),
                      child: Text(
                        statusTone.label,
                        style: journal.microBadge.copyWith(
                          color: statusTone.fg,
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      updated != null ? '${_stamp(updated)} 更新' : '本机缓存',
                      style: journal.caption.copyWith(color: journal.subtle),
                    ),
                  ),
                  TextButton(
                    style: TextButton.styleFrom(
                      foregroundColor: journal.ink,
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.only(left: JournalSpacing.sm),
                      minimumSize: Size.zero,
                    ),
                    onPressed: _choosingDorm ? null : _selectDorm,
                    child: Text(
                      '切换宿舍 ›',
                      style: journal.caption.copyWith(
                        color: journal.ink,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
              if (errorMsg != null) ...[
                const SizedBox(height: JournalSpacing.sm),
                JournalCalloutBanner(
                  icon: Icons.info_outline_rounded,
                  message: errorMsg,
                  toneColor: journal.berry,
                  backgroundColor: journal.berryBg,
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildServiceGrid(BuildContext context) {
    final journal = Journal.of(context);
    final entries = CampusScreen.paths.entries.toList();
    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = constraints.maxWidth >= 560 ? 3 : 2;
        const gap = 10.0;
        final tileWidth =
            (constraints.maxWidth - gap * (columns - 1)) / columns;
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (final entry in entries)
              SizedBox(
                width: tileWidth,
                child: Builder(
                  builder: (context) {
                    final visual = _serviceVisual(journal, entry.key);
                    final summary = _serviceSummary(entry.key);
                    return JournalGroupedCard(
                      children: [
                        Material(
                          type: MaterialType.transparency,
                          child: InkWell(
                            onTap: () => context.push(entry.value),
                            child: Padding(
                              padding: const EdgeInsets.all(14),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Row(
                                    mainAxisAlignment:
                                        MainAxisAlignment.spaceBetween,
                                    children: [
                                      Container(
                                        width: 36,
                                        height: 36,
                                        decoration: BoxDecoration(
                                          color: visual.bg,
                                          borderRadius: JournalRadius.smBorder,
                                        ),
                                        alignment: Alignment.center,
                                        child: Icon(
                                          visual.icon,
                                          size: 20,
                                          color: visual.fg,
                                        ),
                                      ),
                                      Icon(
                                        Icons.chevron_right_rounded,
                                        size: 18,
                                        color: journal.subtle,
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: JournalSpacing.md),
                                  Text(
                                    entry.key.label,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: journal.entryTitle.copyWith(
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    summary,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: journal.caption.copyWith(
                                      color: journal.subtle,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
          ],
        );
      },
    );
  }

  List<Widget> _overview(BuildContext context) {
    final journal = Journal.of(context);
    return [
      const JournalSectionLabel(title: '宿舍电量', topPadding: 4),
      _buildElectricityCard(context),
      const JournalSectionLabel(title: '校园功能'),
      _buildServiceGrid(context),
      const JournalSectionLabel(title: '首页联动'),
      JournalGroupedCard(
        children: [
          SwitchListTile(
            contentPadding: journalSwitchTilePadding,
            title: Text('首页显示今日下节课', style: journal.entryTitle),
            subtitle: Text('有课时在首页顶部显示下节课时间与教室', style: journal.metadata),
            value: store.showScheduleOnHome,
            onChanged: (value) async {
              try {
                await store.setShowSchedule(value);
              } on Object {
                if (context.mounted) showJournalMessage(context, '暂时无法保存显示设置');
              }
            },
          ),
        ],
      ),
      const JournalSectionLabel(title: '校园账号'),
      JournalGroupedCard(
        children: [
          JournalGroupTile(
            title: '重新验证校园账号',
            icon: Icons.verified_user_rounded,
            onTap: _signIn,
          ),
          JournalGroupTile(
            title: '解除校园账号绑定',
            icon: Icons.link_off_rounded,
            iconColor: journal.berry,
            titleColor: journal.berry,
            onTap: _unbind,
          ),
        ],
      ),
    ];
  }

  List<Widget> _sourceView(BuildContext context, CampusSource source) {
    final journal = Journal.of(context);
    final data = store.data(source);
    final allEntries = data?.entries ?? const <CampusEntry>[];
    final terms =
        allEntries
            .map((entry) => entry.details['学期'])
            .whereType<String>()
            .where((term) => term.isNotEmpty)
            .toSet()
            .toList()
          ..sort((a, b) => b.compareTo(a));
    final entries =
        source == CampusSource.grades && terms.contains(_gradeSemester)
        ? allEntries
              .where((entry) => entry.details['学期'] == _gradeSemester)
              .toList()
        : allEntries;
    final focus = entries
        .where((entry) => entry.id == widget.focusId)
        .firstOrNull;
    final notice = store.error(source);
    final updated = store.updatedAt(source);

    return [
      if (source == CampusSource.classrooms) ...[
        const JournalSectionLabel(title: '查询时段', topPadding: 4),
        JournalGroupedCard(
          children: [
            JournalGroupTile(
              title: '校区',
              trailingText: _campus == '1'
                  ? '云塘'
                  : _campus == '2'
                  ? '金盆岭'
                  : '全部',
              onTap: () async {
                final value = await _choose(
                  '选择校区',
                  ['', '1', '2'],
                  (value) => value == '1'
                      ? '云塘'
                      : value == '2'
                      ? '金盆岭'
                      : '全部',
                  selected: _campus,
                );
                if (value != null && mounted) setState(() => _campus = value);
              },
            ),
            _number('周次', _week, 30, (value) => _week = value),
            _number('星期', _day, 7, (value) => _day = value),
            _number('开始节次', _period, 12, (value) => _period = value),
            _number('结束节次', _lastPeriod, 12, (value) => _lastPeriod = value),
          ],
        ),
        const SizedBox(height: JournalSpacing.md),
        JournalPrimaryButton(
          icon: Icons.search_rounded,
          label: store.isRefreshing(source) ? '正在查询...' : '查询空教室',
          loading: store.isRefreshing(source),
          onPressed: store.isRefreshing(source) ? null : _refresh,
        ),
        const SizedBox(height: JournalSpacing.sm),
      ],
      if (store.isRefreshing(source) && source != CampusSource.classrooms) ...[
        const LinearProgressIndicator(),
        const SizedBox(height: 10),
      ],
      if (notice != null) ...[
        JournalCalloutBanner(
          icon: Icons.info_outline_rounded,
          message: notice,
          toneColor: journal.berry,
          backgroundColor: journal.berryBg,
        ),
        if (source == CampusSource.physics && notice == '大物实验平台拒绝了密码') ...[
          const SizedBox(height: JournalSpacing.sm),
          JournalSecondaryButton(
            icon: Icons.key_rounded,
            label: '验证大物实验独立密码',
            onPressed: _physicsPassword,
          ),
        ],
        if (notice.contains('重新验证')) ...[
          const SizedBox(height: JournalSpacing.sm),
          JournalSecondaryButton(
            icon: Icons.verified_user_rounded,
            label: '重新验证',
            onPressed: _signIn,
          ),
        ],
        const SizedBox(height: 10),
      ],
      if (focus != null) ...[
        const JournalSectionLabel(title: '通知对应的记录', topPadding: 4),
        JournalGroupedCard(
          key: _focusKey,
          emphasized: true,
          children: [_entry(focus, false)],
        ),
      ],
      if (source == CampusSource.grades && entries.isNotEmpty) ...[
        _gradeSummary(context, entries, terms, updated: updated),
        const JournalSectionLabel(title: '课程成绩'),
      ],
      if (source == CampusSource.schedule && data != null) ...[
        _weekSchedule(data),
        if ((_selectedSchedule ?? data).notes.isNotEmpty) ...[
          JournalSectionLabel(
            title: '课表备注',
            trailing: updated != null
                ? Text(
                    '${_stamp(updated)} 更新',
                    style: journal.caption.copyWith(color: journal.subtle),
                  )
                : null,
          ),
          JournalGroupedCard(
            children: [
              for (final note in (_selectedSchedule ?? data).notes)
                JournalGroupTile(title: note, showChevron: false),
            ],
          ),
        ] else if (updated != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(
              JournalSpacing.xs,
              10,
              JournalSpacing.xs,
              0,
            ),
            child: Text(
              '${_stamp(updated)} 更新',
              style: journal.caption.copyWith(color: journal.subtle),
            ),
          ),
      ],
      if (entries.isNotEmpty && source == CampusSource.classrooms)
        ..._classroomGroups(entries, updated: updated)
      else if (entries.isNotEmpty) ...[
        if (source != CampusSource.grades)
          JournalSectionLabel(
            title: '${source.label}记录',
            topPadding: 4,
            trailing: updated != null
                ? Text(
                    '${_stamp(updated)} 更新',
                    style: journal.caption.copyWith(color: journal.subtle),
                  )
                : null,
          ),
        JournalGroupedCard(
          children: [
            for (final entry in entries)
              _entry(entry, source == CampusSource.grades),
          ],
        ),
      ],
      if (source == CampusSource.physics &&
          data != null &&
          data.notes.isNotEmpty) ...[
        const JournalSectionLabel(title: '实验选课配额'),
        JournalGroupedCard(
          children: [
            for (final note in data.notes)
              JournalGroupTile(title: note, showChevron: false),
          ],
        ),
      ],
      if ((data?.meetings.isEmpty ?? true) &&
          entries.isEmpty &&
          !store.isRefreshing(source))
        Padding(
          padding: const EdgeInsets.only(top: JournalSpacing.lg),
          child: JournalGroupedCard(
            padding: const EdgeInsets.symmetric(
              vertical: 18,
              horizontal: JournalSpacing.lg,
            ),
            children: [
              JournalEmptyState(
                icon: Icons.inbox_rounded,
                title: data == null ? '暂无本机记录' : '学校暂未返回记录',
                subtitle: updated != null ? '上次更新 ${_stamp(updated)}' : null,
              ),
            ],
          ),
        ),
    ];
  }

  Widget _gradeSummary(
    BuildContext context,
    List<CampusEntry> entries,
    List<String> terms, {
    DateTime? updated,
  }) {
    final journal = Journal.of(context);
    final point = CampusDataset(entries: entries).weightedGradePoint;
    var total = 0.0, weighted = 0.0, earned = 0.0;
    for (final entry in entries) {
      final credit = double.tryParse(entry.details['学分'] ?? '');
      if (credit == null || !credit.isFinite || credit <= 0) continue;
      final mark = double.tryParse(entry.subtitle);
      if (mark != null && mark.isFinite && mark >= 0 && mark <= 100) {
        total += credit;
        weighted += mark * credit;
      }
      if ((mark != null && mark >= 60 && mark <= 100) ||
          const {'及格', '合格', '中等', '良好', '优秀', '通过'}.contains(entry.subtitle)) {
        earned += credit;
      }
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        JournalSectionLabel(
          title: '成绩概览',
          topPadding: 4,
          trailing: updated != null
              ? Text(
                  '${_stamp(updated)} 更新',
                  style: journal.caption.copyWith(color: journal.subtle),
                )
              : null,
        ),
        JournalGroupedCard(
          children: [
            if (terms.isNotEmpty)
              JournalGroupTile(
                title: '学期',
                trailingText: _gradeSemester ?? '全部学期',
                onTap: () async {
                  final value = await _choose(
                    '选择学期',
                    ['', ...terms],
                    (term) => term.isEmpty ? '全部学期' : term,
                    selected: _gradeSemester ?? '',
                  );
                  if (value != null && mounted) {
                    setState(
                      () => _gradeSemester = value.isEmpty ? null : value,
                    );
                  }
                },
              ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
              child: Row(
                children: [
                  if (point != null)
                    Expanded(
                      child: _metricCell(
                        journal,
                        label: '加权绩点',
                        value: point.toStringAsFixed(2),
                      ),
                    ),
                  if (total > 0)
                    Expanded(
                      child: _metricCell(
                        journal,
                        label: '加权均分',
                        value: (weighted / total).toStringAsFixed(2),
                      ),
                    ),
                  Expanded(
                    child: _metricCell(
                      journal,
                      label: '已修学分',
                      value: earned.toStringAsFixed(1),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _metricCell(
    JournalPalette journal, {
    required String label,
    required String value,
  }) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      Text(
        value,
        style: journal.pageTitle.copyWith(
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
      const SizedBox(height: JournalSpacing.xxs),
      Text(label, style: journal.caption.copyWith(color: journal.subtle)),
    ],
  );

  Widget _weekSchedule(CampusDataset current) {
    final schedule = _selectedSchedule ?? current;
    final now = (widget.clock ?? DateTime.now)();
    final experiments = schedule == current
        ? store.events
              .where((entry) => entry.eventKind == CampusEventKind.phy)
              .toList()
        : const <CampusEntry>[];
    final maxWeek = [
      1,
      for (final meeting in schedule.meetings) ...meeting.weeks,
      for (final event in experiments)
        if (event.startAt case final start?)
          if (schedule.weekAt(start) case final w?) w,
    ].reduce((a, b) => a > b ? a : b);
    final currentWeek = schedule.weekAt(now);
    final week = (_scheduleWeek ?? currentWeek ?? 1).clamp(1, maxWeek);
    final showWeekend =
        _showWeekendOverride ??
        CampusWeekGrid.hasWeekendActivity(schedule, week, experiments);

    return CampusWeekGrid(
      schedule: schedule,
      week: week,
      maxWeek: maxWeek,
      currentWeek: currentWeek,
      showWeekend: showWeekend,
      semesters: current.semesters,
      activeSemester: _selectedScheduleSemester ?? current.semester,
      experiments: experiments,
      now: now,
      onWeekChanged: (next) => setState(() => _scheduleWeek = next),
      onPickWeek: () async {
        final next = await _choose(
          '选择课表周次',
          List.generate(maxWeek, (index) => index + 1),
          (v) => currentWeek == v ? '第 $v 周（本周）' : '第 $v 周',
          selected: week,
        );
        if (next != null && mounted) setState(() => _scheduleWeek = next);
      },
      onToggleWeekend: () =>
          setState(() => _showWeekendOverride = !showWeekend),
      onPickSemester: current.semesters.isEmpty
          ? null
          : () async {
              final value = await _choose(
                '选择学期',
                current.semesters,
                (term) => term,
                selected: _selectedScheduleSemester ?? current.semester,
              );
              if (value == null || !mounted) return;
              final epoch = store.campusBindingEpoch;
              try {
                final data = await store.scheduleForSemester(value);
                if (data == null ||
                    !mounted ||
                    epoch != store.campusBindingEpoch) {
                  return;
                }
                setState(() {
                  _selectedSchedule = value == current.semester ? null : data;
                  _selectedScheduleSemester = value;
                  _scheduleWeek = null;
                });
              } on Object {
                if (mounted) showJournalMessage(context, '学期课表暂时无法加载');
              }
            },
      onTapMeeting: _meetingDetails,
      onTapExperiment: (event) => _details(event, false),
    );
  }

  List<Widget> _classroomGroups(
    List<CampusEntry> entries, {
    DateTime? updated,
  }) {
    final groups = <String, List<String>>{};
    for (final entry in entries) {
      final building = entry.details['教学楼'] ?? '其他教室';
      (groups[building] ??= []).add(entry.title);
    }
    var first = true;
    return [
      for (final group in groups.entries) ...[
        JournalSectionLabel(
          title: group.key,
          trailing: first && updated != null
              ? Text(
                  '${_stamp(updated)} 更新',
                  style: Journal.of(
                    context,
                  ).caption.copyWith(color: Journal.of(context).subtle),
                )
              : null,
        ),
        Builder(
          builder: (_) {
            first = false;
            return JournalGroupedCard(
              children: [
                Padding(
                  padding: const EdgeInsets.all(JournalSpacing.md),
                  child: Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final room in group.value) Chip(label: Text(room)),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      ],
    ];
  }

  Widget _entry(CampusEntry entry, bool grade) {
    final journal = Journal.of(context);
    if (grade) {
      final sub = [
        if (entry.details['学期'] case final term?) term,
        if (entry.details['学分'] case final credit?) '$credit 学分',
        if (entry.details['绩点'] case final gp?) '绩点 $gp',
      ].where((text) => text.isNotEmpty).join(' · ');
      return JournalGroupTile(
        title: entry.title,
        subtitle: sub.isEmpty ? null : sub,
        trailing: entry.subtitle.isEmpty
            ? null
            : Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                decoration: BoxDecoration(
                  color: journal.parchment,
                  borderRadius: JournalRadius.smBorder,
                ),
                child: Text(
                  entry.subtitle,
                  style: journal.label.copyWith(fontWeight: FontWeight.w600),
                ),
              ),
        onTap: () => _details(entry, true),
      );
    }
    return JournalGroupTile(
      title: entry.title,
      subtitle: [
        entry.subtitle,
        if (entry.alertAt case final instant?) _stamp(instant),
        if (entry.details['类别'] case final category?) category,
        if (entry.completed) '已提交',
      ].where((text) => text.isNotEmpty).join(' · '),
      onTap: () => _details(entry, false),
    );
  }

  Widget _number(String label, int value, int max, void Function(int) update) =>
      JournalGroupTile(
        title: label,
        trailingText: '$value',
        onTap: () async {
          final next = await _choose(
            label,
            List.generate(max, (index) => index + 1),
            (v) => '$v',
            selected: value,
          );
          if (next != null && mounted) setState(() => update(next));
        },
      );
}

class _CampusLoginDialog extends StatefulWidget {
  const _CampusLoginDialog({required this.store});
  final CampusController store;

  @override
  State<_CampusLoginDialog> createState() => _CampusLoginDialogState();
}

class _CampusLoginDialogState extends State<_CampusLoginDialog> {
  final _id = TextEditingController();
  final _password = TextEditingController();
  final _captcha = TextEditingController();
  bool _working = false;

  @override
  void dispose() {
    _id.dispose();
    _password.dispose();
    _captcha.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_id.text.trim().isEmpty || _password.text.isEmpty) return;
    setState(() => _working = true);
    final ok = await widget.store.signIn(
      _id.text.trim(),
      _password.text,
      captchaText: _captcha.text,
    );
    if (!mounted) return;
    if (ok) {
      Navigator.pop(context);
    } else {
      _captcha.clear();
      setState(() => _working = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = widget.store;
    return PopScope(
      canPop: !_working,
      child: AlertDialog(
        title: Text(store.isBound ? '重新验证校园账号' : '绑定校园账号'),
        scrollable: true,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const JournalCalloutBanner(
              icon: Icons.lock_rounded,
              message: _CampusScreenState._gatewayDisclosure,
            ),
            const SizedBox(height: JournalSpacing.md),
            TextField(
              controller: _id,
              enabled: !_working,
              decoration: const InputDecoration(labelText: '校园学号'),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _password,
              enabled: !_working,
              obscureText: true,
              decoration: const InputDecoration(labelText: '统一认证密码'),
            ),
            if (store.captcha case final picture?) ...[
              const SizedBox(height: 10),
              Image.memory(
                picture,
                height: 52,
                errorBuilder: (_, __, ___) => const Text('图形验证码读取失败'),
              ),
              const SizedBox(height: JournalSpacing.sm),
              TextField(
                controller: _captcha,
                enabled: !_working,
                decoration: const InputDecoration(labelText: '图形验证码'),
              ),
            ],
            if (store.loginIssue case final message?) ...[
              const SizedBox(height: 10),
              Text(
                message,
                style: Journal.of(
                  context,
                ).metadata.copyWith(color: Journal.of(context).berry),
              ),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: _working ? null : () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: _working ? null : _submit,
            child: Text(_working ? '正在验证' : '验证账号'),
          ),
        ],
      ),
    );
  }
}

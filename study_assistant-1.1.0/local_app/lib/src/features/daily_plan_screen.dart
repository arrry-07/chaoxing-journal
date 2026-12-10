import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../app/journal.dart';
import '../app/journal_motion.dart';
import '../app/transient_feedback.dart';
import 'package:journal_core/journal_core.dart';
import '../domain/scope/journal_scope.dart';
import 'widgets/data_recovery_warning.dart';
import 'widgets/journal_buttons.dart';
import 'widgets/journal_grouped_card.dart';
import 'widgets/journal_modal_sheet.dart';
import 'widgets/journal_picker_sheet.dart';

class DailyPlanScreen extends StatefulWidget {
  const DailyPlanScreen({
    super.key,
    this.home,
    this.display,
    this.focusAssignmentId,
    this.clock,
  });
  final HomeCourseworkFeed? home;
  final DisplayPreferencesActions? display;
  final String? focusAssignmentId;
  final DateTime Function()? clock;
  @override
  State<DailyPlanScreen> createState() => _DailyPlanState();
}

class _DailyPlanState extends State<DailyPlanScreen> {
  late String day;
  bool busy = false;
  String? message;

  DateTime _now() => widget.clock?.call() ?? DateTime.now();

  HomeCourseworkFeed get _home =>
      widget.home ?? JournalScope.readHomeOf(context);

  DisplayPreferences get _displayPrefs =>
      (widget.display ?? JournalScope.maybeReadOf(context)?.display)?.display ??
      const DisplayPreferences();

  @override
  void initState() {
    super.initState();
    day = PersonalWorkspace.dayKey(_now());
  }

  String _formatDayLabel(String dayKey) {
    final parsed = DateTime.tryParse(dayKey);
    if (parsed == null) return dayKey;
    final nowDay = DateTime.parse(PersonalWorkspace.dayKey(_now()));
    final target = DateTime(parsed.year, parsed.month, parsed.day);
    final diff = DateTime.utc(
      target.year,
      target.month,
      target.day,
    ).difference(DateTime.utc(nowDay.year, nowDay.month, nowDay.day)).inDays;
    final base = target.year == nowDay.year
        ? DateFormat('M月d日').format(target)
        : DateFormat('yyyy年M月d日').format(target);
    if (diff == 0) return '$base（今天）';
    if (diff == -1) return '$base（昨天）';
    if (diff == 1) return '$base（明天）';
    return base;
  }

  Future<void> update(
    List<DailyPlanItem> Function(List<DailyPlanItem>) action, {
    bool completing = false,
    int? expectedEpoch,
  }) async {
    if (busy) return;
    final actionEpoch = expectedEpoch ?? _home.accountEpoch;
    setState(() => busy = true);
    final ok = await _home.savePersonal(
      (w) => w.withPlans(action(w.plans)),
      actionEpoch,
    );
    if (mounted) {
      if (ok && completing && actionEpoch == _home.accountEpoch) {
        InteractionFeedback.trigger(
          _displayPrefs,
          kind: InteractionSoundKind.complete,
        );
      }
      setState(() {
        busy = false;
        message = _home.saveFeedback(
          ok,
          successMessage: '个人计划已保存',
          failureMessage: '个人计划保存失败，请检查账号后重试',
        );
      });
    }
  }

  Future<void> add() async {
    final actionEpoch = _home.accountEpoch;
    final now = _now();
    final candidates =
        AssignmentQuery.currentDisplay(
              _home.courseAssignments,
              now,
              coursework: _home.courseworkState,
            )
            .where(
              (a) =>
                  !_home.isEffectivelyCompleted(a) &&
                  !_home.personal.plans.any(
                    (p) => p.day == day && p.assignmentId == a.id,
                  ),
            )
            .toList();
    if (candidates.isEmpty) {
      setState(() => message = '没有可添加的作业，请先同步，或查看其他日期。');
      return;
    }
    final id = await showJournalPickerSheet<String>(
      context,
      title: '选择准备完成的作业',
      searchable: candidates.length > 5,
      searchHint: '搜索作业标题或课程...',
      displayPrefs: _displayPrefs,
      options: [
        for (final a in candidates)
          JournalPickerOption<String>(
            value: a.id,
            label: a.title,
            subtitle: () {
              if (a.isExam) {
                final start = a.timelineAt;
                final startText = start != null && a.timelineTrusted
                    ? '开考 ${DateFormat('M月d日 HH:mm').format(AssignmentQuery.beijing(start))}'
                    : '开考时间待确认';
                return '${a.courseName} · $startText';
              }
              final coursework = _home.courseworkState;
              final bucket = AssignmentQuery.timelineBucketAt(
                a,
                now,
                coursework: coursework,
              );
              final resolved = AssignmentQuery.effectiveDeadline(
                a,
                coursework: coursework,
              );
              final overdue = bucket == AssignmentDeadlineBucket.overdue;
              final deadlineText = resolved != null
                  ? '${resolved.isManual ? '手动截止 ' : '截止 '}${DateFormat('M月d日 HH:mm').format(AssignmentQuery.beijing(resolved.at))}'
                  : a.deadlineLabel;
              return '${a.courseName} · ${overdue ? '$deadlineText · ${resolved?.isManual == true ? '手动截止已过' : '已逾期'}' : deadlineText}';
            }(),
            keywords: a.courseName,
            icon: courseIconFor(a.courseName),
          ),
      ],
    );
    if (!mounted || id == null) return;
    if (_home.accountEpoch != actionEpoch) {
      setState(() => message = '账号已变化，请重新选择作业');
      return;
    }
    await minutes(id, expectedEpoch: actionEpoch);
  }

  Future<void> minutes(
    String id, {
    DailyPlanItem? existing,
    int? expectedEpoch,
  }) async {
    final actionEpoch = expectedEpoch ?? _home.accountEpoch;
    final controller = TextEditingController(
      text: '${existing?.minutes ?? 30}',
    );
    String? error;
    final value = await showDialog<int>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => AlertDialog(
          title: Text(existing == null ? '预计需要多久？' : '调整预计耗时'),
          content: TextField(
            controller: controller,
            keyboardType: TextInputType.number,
            decoration: InputDecoration(
              labelText: '分钟（1–1440）',
              errorText: error,
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () {
                final v = int.tryParse(controller.text.trim());
                if (v == null || v < 1 || v > 1440) {
                  set(() => error = '请输入1–1440之间的整数');
                  return;
                }
                Navigator.pop(c, v);
              },
              child: const Text('保存'),
            ),
          ],
        ),
      ),
    );
    Future<void>.delayed(const Duration(milliseconds: 350), controller.dispose);
    if (!mounted || value == null) return;
    await update(
      (plans) => [
        ...plans.where((p) => p.day != day || p.assignmentId != id),
        DailyPlanItem(id, day, value, done: existing?.done ?? false),
      ],
      expectedEpoch: actionEpoch,
    );
  }

  Future<void> openPlanner() async {
    if (busy) return;
    final candidates = _home.visibleAssignments;
    if (candidates.isEmpty) {
      setState(() => message = '没有可规划作业，请先同步或查看其他日期。');
      return;
    }
    final result = await showJournalModalSheet<String>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (_) =>
          _PlannerSheet(store: _home, day: day, clock: widget.clock),
    );
    if (mounted && result != null) {
      setState(() => message = result);
    }
  }

  @override
  Widget build(BuildContext context) {
    final home = widget.home ?? JournalScope.homeOf(context);
    final display = widget.display ?? JournalScope.maybeOf(context)?.display;
    return AnimatedBuilder(
      animation: display == null
          ? home.listenable
          : Listenable.merge([home.listenable, display.displayListenable]),
      builder: (context, _) {
        final journal = Journal.of(context);
        final plans = _home.personal.plans.where((p) => p.day == day).toList();
        final planAssignmentsById = _home.dailyPlanAssignmentLookup;
        bool isPlanDone(DailyPlanItem plan) =>
            AssignmentPersonalStateCoordinator.isDailyPlanEffectivelyDone(
              plan,
              assignment: planAssignmentsById[plan.assignmentId],
              isEffectivelyCompleted: _home.isEffectivelyCompleted,
            );
        final doneCount =
            AssignmentPersonalStateCoordinator.countCompletedDailyPlans(
              plans,
              assignmentsById: planAssignmentsById,
              isEffectivelyCompleted: _home.isEffectivelyCompleted,
            );
        final remaining = plans
            .where((p) => !isPlanDone(p))
            .fold<int>(0, (v, p) => v + p.minutes);
        final focusId = widget.focusAssignmentId?.trim();
        final focusedAssignment = focusId == null || focusId.isEmpty
            ? null
            : _home.assignmentForDailyPlan(focusId);
        final focusedAlreadyPlanned =
            focusedAssignment != null &&
            plans.any((p) => p.assignmentId == focusedAssignment.id);
        final showFocusPrompt =
            focusedAssignment != null &&
            !focusedAlreadyPlanned &&
            !_home.isEffectivelyCompleted(focusedAssignment);
        return Scaffold(
          backgroundColor: journal.paper,
          appBar: AppBar(
            backgroundColor: journal.paper,
            title: const Text('每日计划'),
          ),
          body: LayoutBuilder(
            builder: (context, outerConstraints) {
              final horizontal = math.max(
                16.0,
                (outerConstraints.maxWidth - 680.0) / 2.0,
              );
              return ListView(
                padding: JournalLayout.subpagePadding(
                  context,
                  horizontal: horizontal,
                ),
                children: [
                  if (_home.recoveryWarning case final warning?) ...[
                    DataRecoveryWarning(warning: warning),
                    const SizedBox(height: JournalSpacing.md),
                  ],
                  if (showFocusPrompt) ...[
                    JournalGroupedCard(
                      key: const ValueKey('daily-plan-focus-card'),
                      emphasized: true,
                      padding: const EdgeInsets.all(14),
                      children: [
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(
                              '当前查看课业：${focusedAssignment.title}',
                              style: journal.entryTitle,
                            ),
                            const SizedBox(height: JournalSpacing.xs),
                            Text(
                              '${focusedAssignment.courseName} · 可直接加入当天计划',
                              style: journal.metadata,
                            ),
                            const SizedBox(height: 10),
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                FilledButton.icon(
                                  onPressed: busy
                                      ? null
                                      : () => minutes(focusedAssignment.id),
                                  icon: const Icon(Icons.add_rounded, size: 18),
                                  label: const Text('加入当天计划'),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ],
                    ),
                    const SizedBox(height: JournalSpacing.md),
                  ],
                  JournalGroupedCard(
                    padding: const EdgeInsets.fromLTRB(
                      JournalSpacing.lg,
                      JournalSpacing.md,
                      JournalSpacing.lg,
                      JournalSpacing.md,
                    ),
                    children: [
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          LayoutBuilder(
                            builder: (context, constraints) {
                              final summaryText = Text(
                                '$doneCount/${plans.length} 项已完成 · 预计剩余 $remaining 分钟',
                                style: journal.section.copyWith(
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              );
                              final dateButton = Semantics(
                                hint: '轻点切换计划日期',
                                child: JournalPillButton(
                                  key: const ValueKey('daily-plan-date-pill'),
                                  icon: Icons.calendar_today_rounded,
                                  label: _formatDayLabel(day),
                                  onPressed: busy
                                      ? null
                                      : () async {
                                          final d = DateTime.parse(day);
                                          final selected = await showDatePicker(
                                            context: context,
                                            initialDate: d,
                                            firstDate: DateTime(2000),
                                            lastDate: DateTime(2200, 12, 31),
                                          );
                                          if (mounted && selected != null) {
                                            setState(
                                              () => day =
                                                  '${selected.year}-${selected.month.toString().padLeft(2, '0')}-${selected.day.toString().padLeft(2, '0')}',
                                            );
                                          }
                                        },
                                ),
                              );
                              if (JournalLayout.isLargeText(context) ||
                                  constraints.maxWidth < 340) {
                                return Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    summaryText,
                                    const SizedBox(height: JournalSpacing.sm),
                                    dateButton,
                                  ],
                                );
                              }
                              return Row(
                                children: [
                                  Expanded(child: summaryText),
                                  const SizedBox(width: JournalSpacing.sm),
                                  Flexible(child: dateButton),
                                ],
                              );
                            },
                          ),
                          const SizedBox(height: 6),
                          Text(
                            '计划完成不代表学习通已提交。未完成的计划会保留在原日期，不会自动移动。',
                            style: journal.metadata,
                          ),
                        ],
                      ),
                    ],
                  ),
                  const SizedBox(height: JournalSpacing.md),
                  if (plans.isEmpty)
                    JournalGroupedCard(
                      padding: const EdgeInsets.symmetric(
                        horizontal: JournalSpacing.lg,
                        vertical: 22,
                      ),
                      children: [
                        Text(
                          '这一天还没有计划。选几份作业，给自己留出完成时间。',
                          style: journal.metadata,
                        ),
                      ],
                    )
                  else
                    JournalGroupedCard(
                      dividerIndent: 16,
                      children: [
                        for (final p in plans)
                          Builder(
                            builder: (context) {
                              final assignment =
                                  planAssignmentsById[p.assignmentId];
                              final effectiveDone =
                                  AssignmentPersonalStateCoordinator.isDailyPlanEffectivelyDone(
                                    p,
                                    assignment: assignment,
                                    isEffectivelyCompleted:
                                        _home.isEffectivelyCompleted,
                                  );
                              final isFocusedPlan =
                                  focusedAssignment != null &&
                                  p.assignmentId == focusedAssignment.id;
                              return Material(
                                key: isFocusedPlan
                                    ? const ValueKey('daily-plan-focused-item')
                                    : null,
                                color: isFocusedPlan
                                    ? journal.sage.withValues(alpha: 0.35)
                                    : Colors.transparent,
                                child: Padding(
                                  padding: const EdgeInsets.only(
                                    bottom: JournalSpacing.xs,
                                  ),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      CheckboxListTile(
                                        contentPadding:
                                            const EdgeInsets.symmetric(
                                              horizontal: JournalSpacing.md,
                                            ),
                                        enableFeedback: false,
                                        value: effectiveDone,
                                        onChanged: busy
                                            ? null
                                            : (v) {
                                                final nextDone = v ?? false;
                                                if (!nextDone &&
                                                    assignment != null &&
                                                    _home
                                                        .isEffectivelyCompleted(
                                                          assignment,
                                                        )) {
                                                  setState(() {
                                                    message =
                                                        assignment.isCompleted
                                                        ? '该作业在学习通已提交，计划已自动计入完成'
                                                        : '已在作业详情标记本机完成，如需取消请前往作业详情操作';
                                                  });
                                                  return;
                                                }
                                                update(
                                                  (items) => items
                                                      .map(
                                                        (q) =>
                                                            q.day == day &&
                                                                q.assignmentId ==
                                                                    p.assignmentId
                                                            ? DailyPlanItem(
                                                                q.assignmentId,
                                                                q.day,
                                                                q.minutes,
                                                                done: nextDone,
                                                              )
                                                            : q,
                                                      )
                                                      .toList(),
                                                  completing:
                                                      nextDone &&
                                                      !effectiveDone,
                                                );
                                              },
                                        title: Text(
                                          assignment?.title ?? '本机未找到此作业，请同步核对',
                                          style: journal.entryTitle,
                                        ),
                                        subtitle: Text(
                                          assignment != null &&
                                                  assignment.courseName
                                                      .trim()
                                                      .isNotEmpty
                                              ? '${assignment.courseName}\n预计 ${p.minutes} 分钟 · 平台：${assignment.statusLabel}'
                                              : '预计 ${p.minutes} 分钟 · 平台：${assignment?.statusLabel ?? '状态待确认'}',
                                          style: journal.metadata,
                                        ),
                                      ),
                                      Padding(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: JournalSpacing.md,
                                        ),
                                        child: Align(
                                          alignment: Alignment.centerLeft,
                                          child: Wrap(
                                            alignment: WrapAlignment.start,
                                            spacing: 8,
                                            children: [
                                              TextButton(
                                                onPressed:
                                                    busy || assignment == null
                                                    ? null
                                                    : () => context.push(
                                                        '/assignments/${Uri.encodeComponent(p.assignmentId)}',
                                                      ),
                                                child: const Text('查看作业'),
                                              ),
                                              TextButton(
                                                onPressed: busy
                                                    ? null
                                                    : () => minutes(
                                                        p.assignmentId,
                                                        existing: p,
                                                      ),
                                                child: const Text('调整耗时'),
                                              ),
                                              TextButton(
                                                onPressed: busy
                                                    ? null
                                                    : () async {
                                                        final removed = p;
                                                        final actionEpoch =
                                                            _home.accountEpoch;
                                                        await update(
                                                          (items) => items
                                                              .where(
                                                                (q) =>
                                                                    q.day !=
                                                                        day ||
                                                                    q.assignmentId !=
                                                                        p.assignmentId,
                                                              )
                                                              .toList(),
                                                          expectedEpoch:
                                                              actionEpoch,
                                                        );
                                                        if (!mounted ||
                                                            _home.accountEpoch !=
                                                                actionEpoch) {
                                                          return;
                                                        }
                                                        if (_home.personal.plans.any(
                                                          (q) =>
                                                              q.day == day &&
                                                              q.assignmentId ==
                                                                  removed
                                                                      .assignmentId,
                                                        )) {
                                                          return;
                                                        }
                                                        showJournalMessage(
                                                          this.context,
                                                          '已移出计划',
                                                          action: SnackBarAction(
                                                            label: '撤销',
                                                            onPressed: () {
                                                              unawaited(() async {
                                                                if (_home
                                                                        .accountEpoch !=
                                                                    actionEpoch) {
                                                                  return;
                                                                }
                                                                var skippedBecauseReadded =
                                                                    false;
                                                                final undone = await _home.savePersonal((
                                                                  w,
                                                                ) {
                                                                  final alreadyExists = w.plans.any(
                                                                    (q) =>
                                                                        q.day ==
                                                                            removed.day &&
                                                                        q.assignmentId ==
                                                                            removed.assignmentId,
                                                                  );
                                                                  if (alreadyExists) {
                                                                    skippedBecauseReadded =
                                                                        true;
                                                                    return w;
                                                                  }
                                                                  return w
                                                                      .withPlans([
                                                                        ...w.plans,
                                                                        removed,
                                                                      ]);
                                                                }, actionEpoch);
                                                                if (!mounted) {
                                                                  return;
                                                                }
                                                                if (skippedBecauseReadded) {
                                                                  showJournalMessage(
                                                                    this.context,
                                                                    '该课业已在计划中，保留当前设置',
                                                                  );
                                                                  return;
                                                                }
                                                                if (!undone) {
                                                                  showJournalMessage(
                                                                    this.context,
                                                                    _home.operationError ??
                                                                        '撤销失败，请稍后重试',
                                                                  );
                                                                }
                                                              }());
                                                            },
                                                          ),
                                                        );
                                                      },
                                                child: const Text('移出计划'),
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
                          ),
                      ],
                    ),
                  if (message != null) ...[
                    const SizedBox(height: 10),
                    Semantics(
                      liveRegion: true,
                      child: Text(message!, style: journal.metadata),
                    ),
                  ],
                  const SizedBox(height: 14),
                  JournalGroupedCard(
                    children: [
                      JournalGroupTile(
                        icon: Icons.edit_calendar_rounded,
                        title: '安排学习时间',
                        subtitle: '选作业、填预计耗时，根据可用时间生成安排。',
                        onTap: busy ? null : openPlanner,
                      ),
                    ],
                  ),
                  const SizedBox(height: JournalSpacing.md),
                  JournalPrimaryButton(
                    icon: Icons.add_rounded,
                    label: '添加作业到计划',
                    onPressed: busy ? null : add,
                  ),
                ],
              );
            },
          ),
        );
      },
    );
  }
}

class _PlannerSectionHeader extends StatelessWidget {
  const _PlannerSectionHeader({required this.icon, required this.title});

  final IconData icon;
  final String title;

  @override
  Widget build(BuildContext context) {
    final journal = Journal.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Semantics(
        header: true,
        child: Row(
          children: [
            Icon(icon, size: 19, color: journal.ink),
            const SizedBox(width: JournalSpacing.sm),
            Expanded(child: Text(title, style: journal.section)),
          ],
        ),
      ),
    );
  }
}

class _PlannerSheet extends StatefulWidget {
  const _PlannerSheet({required this.store, required this.day, this.clock});

  final HomeCourseworkFeed store;
  final String day;
  final DateTime Function()? clock;

  @override
  State<_PlannerSheet> createState() => _PlannerSheetState();
}

class _PlannerSheetState extends State<_PlannerSheet> {
  late final List<Assignment> candidates;
  late final TextEditingController budgetController;
  late final String? openingAccount;
  final estimates = <String, TextEditingController>{};
  final selected = <String>{};
  PlanningPreview? preview;
  final accepted = <String>{};
  String? error;
  bool saving = false;

  @override
  void initState() {
    super.initState();
    candidates = widget.store.visibleAssignments;
    openingAccount = widget.store.account;
    budgetController = TextEditingController(text: '120');
    for (final assignment in candidates) {
      estimates[assignment.id] = TextEditingController();
    }
  }

  @override
  void dispose() {
    budgetController.dispose();
    for (final controller in estimates.values) {
      controller.dispose();
    }
    super.dispose();
  }

  void generate() {
    FocusManager.instance.primaryFocus?.unfocus();
    if (selected.isEmpty) {
      setState(() => error = '请先勾选要规划的作业，再填写预计耗时。');
      return;
    }
    final budget = int.tryParse(budgetController.text.trim());
    if (budget == null || budget < 1 || budget > 1440) {
      setState(() => error = '当天可用时间应为1至1440分钟');
      return;
    }
    final minutes = <String, int>{};
    for (final id in selected) {
      final raw = estimates[id]?.text.trim() ?? '';
      if (raw.isEmpty) continue;
      final value = int.tryParse(raw);
      if (value == null || value < 1 || value > 1440) {
        setState(() => error = '预计耗时应为1至1440分钟；未填写的作业不会被自动安排');
        return;
      }
      minutes[id] = value;
    }
    try {
      final next = RulePlanningService.preview(
        assignments: widget.store.visibleAssignments,
        selectedIds: selected,
        estimates: minutes,
        existingPlans: widget.store.personal.plans,
        day: widget.day,
        budgetMinutes: budget,
        now: widget.clock?.call() ?? DateTime.now(),
        accountEpoch: widget.store.accountEpoch,
        planAssignmentsById: widget.store.dailyPlanAssignmentLookup,
        isEffectivelyCompleted: widget.store.isEffectivelyCompleted,
      );
      setState(() {
        preview = next;
        accepted
          ..clear()
          ..addAll(next.suggested.map((item) => item.assignment.id));
        error = null;
      });
    } on ArgumentError catch (value) {
      setState(() => error = value.message?.toString() ?? '规划条件无效');
    }
  }

  void invalidatePreview() {
    if (preview == null && accepted.isEmpty && error == null) return;
    setState(() {
      preview = null;
      accepted.clear();
      error = null;
    });
  }

  Future<void> save() async {
    final currentPreview = preview;
    if (currentPreview == null || accepted.isEmpty || saving) return;
    if (widget.store.account != openingAccount) {
      setState(() => error = '账号已变化，请重新生成安排');
      return;
    }
    try {
      currentPreview.ensureCurrentEpoch(widget.store.accountEpoch);
    } on StateError {
      setState(() => error = '账号已变化，请重新生成安排');
      return;
    }
    final chosen = currentPreview.suggested
        .where((item) => accepted.contains(item.assignment.id))
        .toList();
    var stale = false;
    void validate(PersonalWorkspace workspace) {
      currentPreview.ensureCurrentEpoch(widget.store.accountEpoch);
      final now = widget.clock?.call() ?? DateTime.now();
      final visible = widget.store.visibleAssignments;
      final assignments = {for (final a in visible) a.id: a};
      for (final item in chosen) {
        final original = item.assignment;
        final current = assignments[original.id];
        if (current == null ||
            widget.store.isEffectivelyCompleted(current) ||
            current.status != original.status ||
            current.title != original.title ||
            current.courseName != original.courseName ||
            !_sameMoment(current.timelineAt, original.timelineAt) ||
            !_sameMoment(current.deadlineAt, original.deadlineAt) ||
            AssignmentQuery.isExamEnded(current, now)) {
          stale = true;
          throw StateError('作业信息已变化，请重新生成安排');
        }
      }
      final refreshed = RulePlanningService.preview(
        assignments: visible,
        selectedIds: chosen.map((item) => item.assignment.id).toSet(),
        estimates: {
          for (final item in chosen) item.assignment.id: item.minutes,
        },
        existingPlans: workspace.plans,
        day: widget.day,
        budgetMinutes: currentPreview.budgetMinutes,
        now: now,
        accountEpoch: currentPreview.accountEpoch,
        planAssignmentsById: widget.store.dailyPlanAssignmentLookup,
        isEffectivelyCompleted: widget.store.isEffectivelyCompleted,
      );
      if (refreshed.suggested.length != chosen.length) {
        stale = true;
        throw StateError('作业或当天计划已变化，请重新生成安排');
      }
    }

    try {
      validate(widget.store.personal);
    } on StateError catch (value) {
      setState(() => error = value.message.toString());
      return;
    } on ArgumentError {
      setState(() => error = '安排条件已变化，请重新生成安排');
      return;
    }
    setState(() => saving = true);
    try {
      final ok = await widget.store.savePersonal((workspace) {
        validate(workspace);
        final existing = workspace.plans
            .where((plan) => plan.day == widget.day)
            .map((plan) => plan.assignmentId)
            .toSet();
        return workspace.withPlans([
          ...workspace.plans,
          for (final item in chosen)
            if (!existing.contains(item.assignment.id))
              DailyPlanItem(item.assignment.id, widget.day, item.minutes),
        ]);
      }, currentPreview.accountEpoch);
      if (!mounted) return;
      final feedback = widget.store.saveFeedback(
        ok,
        successMessage: '已加入当天计划',
        failureMessage: stale ? '作业或当天计划已变化，请重新生成安排' : '加入当天计划失败，请检查账号后重试',
      );
      if (ok) {
        Navigator.pop(context, feedback);
      } else {
        setState(() {
          saving = false;
          error = feedback;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          saving = false;
          error = '加入当天计划失败，请检查账号后重试';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final journal = Journal.of(context);
    final currentPreview = preview;
    final needsPreview =
        currentPreview == null || currentPreview.suggested.isEmpty;
    final selectedAssignments = [
      for (final assignment in candidates)
        if (selected.contains(assignment.id)) assignment,
    ];
    final guidance =
        error ??
        (currentPreview == null
            ? '选好作业、填写可用时间与预计耗时即可生成安排'
            : currentPreview.suggested.isEmpty
            ? currentPreview.manual.isNotEmpty
                  ? '暂不能加入当天计划：${currentPreview.manual.map((item) => _planningReason(item.reason)).toSet().join('；')}。请调整条件后重新生成。'
                  : '没有可加入的作业，请检查作业是否已在当天计划中或调整条件。'
            : accepted.isEmpty
            ? '请至少选择一项建议，再加入当天计划。'
            : '已选择 ${accepted.length} 项建议，确认后加入当天计划。');
    final media = MediaQuery.of(context);
    final availableHeight = (media.size.height - media.viewInsets.bottom) * 0.9;
    final compact = media.viewInsets.bottom > 0;

    Widget header(JournalSheetGrabWrapper wrapGrabArea) => wrapGrabArea(
      Padding(
        padding: const EdgeInsets.fromLTRB(
          JournalSpacing.xl,
          JournalSpacing.md,
          JournalSpacing.lg,
          JournalSpacing.sm,
        ),
        child: JournalModalSheetHeader(
          title: '安排学习时间',
          closeTooltip: '关闭安排学习时间',
          onClose: saving ? null : () => Navigator.pop(context),
        ),
      ),
    );

    Widget footer() => SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          JournalSpacing.xl,
          10,
          JournalSpacing.xl,
          14,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Semantics(
              liveRegion: true,
              child: Text(
                guidance,
                textAlign: TextAlign.center,
                style: journal.metadata.copyWith(
                  color: error == null ? journal.muted : journal.berry,
                ),
              ),
            ),
            const SizedBox(height: 10),
            JournalPrimaryButton(
              buttonKey: const ValueKey('planning-save'),
              loading: saving,
              icon: needsPreview
                  ? Icons.auto_awesome_rounded
                  : Icons.playlist_add_check_rounded,
              label: saving
                  ? '正在加入…'
                  : needsPreview
                  ? currentPreview == null
                        ? '生成安排'
                        : '重新生成安排'
                  : '加入当天计划',
              onPressed: saving
                  ? null
                  : needsPreview
                  ? generate
                  : accepted.isEmpty
                  ? null
                  : save,
            ),
          ],
        ),
      ),
    );

    return Padding(
      padding: EdgeInsets.only(bottom: media.viewInsets.bottom),
      child: JournalSheetRubberBand(
        fillColor: journal.sheetElevated,
        builder: (context, wrapGrabArea) => SizedBox(
          height: availableHeight,
          child: Container(
            decoration: BoxDecoration(
              color: journal.sheetElevated,
              borderRadius: const BorderRadius.vertical(
                top: JournalRadii.xlRadius,
              ),
              border: Border(
                top: BorderSide(color: journal.cardBorder, width: 0.8),
              ),
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                if (!compact) header(wrapGrabArea),
                if (!compact) Divider(height: 0.6, color: journal.divider),
                Expanded(
                  child: ListView(
                    keyboardDismissBehavior:
                        ScrollViewKeyboardDismissBehavior.onDrag,
                    padding: const EdgeInsets.fromLTRB(
                      JournalSpacing.xl,
                      JournalSpacing.lg,
                      JournalSpacing.xl,
                      JournalSpacing.xxl,
                    ),
                    children: [
                      if (compact) header(wrapGrabArea),
                      if (compact) Divider(height: 0.6, color: journal.divider),
                      const _PlannerSectionHeader(
                        icon: Icons.checklist_rtl_rounded,
                        title: '选择作业',
                      ),
                      Text('目标日期：${widget.day}', style: journal.metadata),
                      const SizedBox(height: JournalSpacing.sm),
                      if (candidates.isEmpty)
                        JournalGroupedCard(
                          padding: const EdgeInsets.all(14),
                          children: [
                            Text('当前没有可选择的作业，请先同步。', style: journal.metadata),
                          ],
                        )
                      else
                        JournalGroupedCard(
                          dividerIndent: 16,
                          children: [
                            for (final assignment in candidates)
                              _candidate(assignment),
                          ],
                        ),
                      const SizedBox(height: 18),
                      const _PlannerSectionHeader(
                        icon: Icons.schedule_rounded,
                        title: '填写可用时间与耗时',
                      ),
                      TextField(
                        key: const ValueKey('planning-budget'),
                        controller: budgetController,
                        keyboardType: TextInputType.number,
                        onChanged: (_) => invalidatePreview(),
                        decoration: const InputDecoration(
                          labelText: '当天可用时间（分钟）',
                          helperText: '当天已有未完成计划会先占用可用时间',
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        '示例：今天有 60 分钟，两份作业预计各 30 分钟，可生成安排后再确认。',
                        style: journal.metadata,
                      ),
                      const SizedBox(height: JournalSpacing.md),
                      if (selectedAssignments.isEmpty)
                        Text('勾选作业后可填写预计耗时。', style: journal.metadata)
                      else
                        JournalGroupedCard(
                          padding: const EdgeInsets.all(14),
                          dividerIndent: 14,
                          children: [
                            for (final assignment in selectedAssignments)
                              _estimateField(assignment),
                          ],
                        ),
                      const SizedBox(height: 18),
                      const _PlannerSectionHeader(
                        icon: Icons.event_note_rounded,
                        title: '查看安排',
                      ),
                      JournalSecondaryButton(
                        key: const ValueKey('planning-generate'),
                        icon: Icons.auto_awesome_rounded,
                        label: currentPreview == null ? '生成安排' : '重新生成安排',
                        onPressed: selected.isEmpty || saving ? null : generate,
                      ),
                      if (currentPreview != null) ...[
                        const SizedBox(height: 14),
                        JournalGroupedCard(
                          padding: const EdgeInsets.all(14),
                          children: [
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '当天可用时间 ${currentPreview.budgetMinutes} 分钟',
                                  style: journal.time,
                                ),
                                const SizedBox(height: JournalSpacing.xs),
                                Text(
                                  '已有未完成计划占用 ${currentPreview.existingMinutes} 分钟',
                                  style: journal.metadata,
                                ),
                                const SizedBox(height: JournalSpacing.xs),
                                Text(
                                  currentPreview.remainingMinutes == null
                                      ? '已有计划耗时未确认，剩余可用时间暂不能确定'
                                      : '预计剩余 ${currentPreview.remainingMinutes} 分钟',
                                  style: journal.entryTitle,
                                ),
                                if (currentPreview.suggested.isNotEmpty) ...[
                                  const SizedBox(height: JournalSpacing.md),
                                  Text('自动纳入', style: journal.dayHeading),
                                  for (final item in currentPreview.suggested)
                                    CheckboxListTile(
                                      key: ValueKey(
                                        'planning-suggested-${item.assignment.id}',
                                      ),
                                      contentPadding: EdgeInsets.zero,
                                      value: accepted.contains(
                                        item.assignment.id,
                                      ),
                                      onChanged: saving
                                          ? null
                                          : (value) => setState(() {
                                              if (value ?? false) {
                                                accepted.add(
                                                  item.assignment.id,
                                                );
                                              } else {
                                                accepted.remove(
                                                  item.assignment.id,
                                                );
                                              }
                                            }),
                                      title: Text(item.assignment.title),
                                      subtitle: Text(
                                        '${item.assignment.courseName} · ${item.minutes} 分钟',
                                      ),
                                    ),
                                ],
                                if (currentPreview.manual.isNotEmpty) ...[
                                  const SizedBox(height: JournalSpacing.md),
                                  Text('需要人工处理', style: journal.dayHeading),
                                  for (final item in currentPreview.manual)
                                    ListTile(
                                      contentPadding: EdgeInsets.zero,
                                      title: Text(item.assignment.title),
                                      subtitle: Text(
                                        '${item.assignment.courseName} · ${_planningReason(item.reason)}',
                                      ),
                                    ),
                                ],
                                if (currentPreview.unavailableIds.isNotEmpty)
                                  Padding(
                                    padding: const EdgeInsets.only(top: 10),
                                    child: Text(
                                      '${currentPreview.unavailableIds.length} 项选择已在本机记录中失效，请重新选择。',
                                      style: journal.metadata.copyWith(
                                        color: journal.berry,
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ],
                      if (compact) footer(),
                    ],
                  ),
                ),
                if (!compact) footer(),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _candidate(Assignment assignment) {
    final chosen = selected.contains(assignment.id);
    final time = assignment.timelineAt;
    final String timeText;
    if (assignment.isExam) {
      timeText = time != null && assignment.timelineTrusted
          ? '开考 ${DateFormat('yyyy年M月d日 HH:mm').format(AssignmentQuery.beijing(time))}'
          : '开考时间待确认';
    } else {
      final resolved = AssignmentQuery.effectiveDeadline(
        assignment,
        coursework: widget.store.courseworkState,
      );
      timeText = resolved != null
          ? '${resolved.isManual ? '手动截止 ' : '截止 '}${DateFormat('yyyy年M月d日 HH:mm').format(AssignmentQuery.beijing(resolved.at))}'
          : assignment.deadlineLabel;
    }
    return CheckboxListTile(
      key: ValueKey('planning-candidate-${assignment.id}'),
      contentPadding: const EdgeInsets.symmetric(horizontal: JournalSpacing.md),
      value: chosen,
      onChanged: saving
          ? null
          : (value) => setState(() {
              if (value ?? false) {
                selected.add(assignment.id);
              } else {
                selected.remove(assignment.id);
              }
              preview = null;
              accepted.clear();
              error = null;
            }),
      title: Text(assignment.title),
      subtitle: Text(
        '${assignment.courseName} · ${assignment.statusLabel} · $timeText',
      ),
    );
  }

  Widget _estimateField(Assignment assignment) {
    final journal = Journal.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(assignment.title, style: journal.entryTitle),
        const SizedBox(height: JournalSpacing.xxs),
        Text(assignment.courseName, style: journal.metadata),
        const SizedBox(height: JournalSpacing.sm),
        TextField(
          key: ValueKey('planning-estimate-${assignment.id}'),
          controller: estimates[assignment.id],
          enabled: !saving,
          keyboardType: TextInputType.number,
          onChanged: (_) => invalidatePreview(),
          decoration: const InputDecoration(
            labelText: '预计耗时（分钟）',
            helperText: '未填写时列为人工处理，不会按 0 分钟安排',
          ),
        ),
      ],
    );
  }
}

bool _sameMoment(DateTime? left, DateTime? right) => left == null
    ? right == null
    : right != null && left.isAtSameMomentAs(right);

String _planningReason(PlanningReason reason) => switch (reason) {
  PlanningReason.statusUnknown => '提交状态未知，请先核对',
  PlanningReason.deadlineReadFailed => '截止时间读取失败',
  PlanningReason.deadlineUntrusted => '截止时间待确认',
  PlanningReason.noDeadline => '没有可信截止时间',
  PlanningReason.overdue => '已经超过截止时间',
  PlanningReason.deadlineBeforeTarget => '截止时间早于目标日期',
  PlanningReason.missingEstimate => '需要填写预计耗时',
  PlanningReason.insufficientBudget => '预计耗时超过当天剩余可用时间',
  PlanningReason.existingBudgetUnknown => '已有计划耗时未确认',
  PlanningReason.existingBudgetExceeded => '已有计划已超过当天可用时间',
};

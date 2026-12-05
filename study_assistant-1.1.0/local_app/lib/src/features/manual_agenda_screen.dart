import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../app/journal.dart';
import '../app/journal_motion.dart';
import '../app/transient_feedback.dart';
import '../models/study_notebook.dart';
import '../services/assignment_query.dart';
import '../services/assignment_store.dart';
import 'manual_entry_detail_screen.dart';
import 'manual_entry_editor_screen.dart';

export 'manual_entry_editor_screen.dart' show ManualEntryEditor, manualTime;
import 'widgets/coursework_status_pill.dart';
import 'widgets/data_recovery_warning.dart';
import 'widgets/journal_buttons.dart';
import 'widgets/journal_context_menu.dart';
import 'widgets/journal_expansion_tile.dart';
import 'widgets/journal_grouped_card.dart';
import 'widgets/journal_swipe_tile.dart';

String _compactAgendaTime(DateTime? at, DateTime now) {
  if (at == null) return '未安排时间';
  final bAt = AssignmentQuery.beijing(at);
  final bNow = AssignmentQuery.beijing(now);
  final clock = DateFormat('HH:mm').format(bAt);
  final atDay = DateTime(bAt.year, bAt.month, bAt.day);
  final today = DateTime(bNow.year, bNow.month, bNow.day);
  if (atDay == today) return '今天 $clock';
  if (atDay == today.add(const Duration(days: 1))) return '明天 $clock';
  if (bAt.year == bNow.year) return '${bAt.month}月${bAt.day}日 $clock';
  return '${bAt.year}年${bAt.month}月${bAt.day}日 $clock';
}

class ManualAgendaScreen extends StatefulWidget {
  const ManualAgendaScreen({super.key, required this.store, this.clock});
  final AssignmentStore store;
  final DateTime Function()? clock;
  @override
  State<ManualAgendaScreen> createState() => _AgendaState();
}

class _AgendaState extends State<ManualAgendaScreen> {
  final _feedback = TransientFeedbackController();

  @override
  void dispose() {
    _feedback.dispose();
    super.dispose();
  }

  bool busy = false;
  String filter = 'all';
  bool _completedExpanded = false;
  final Map<String, int> _bouncePulseById = <String, int>{};

  Future<void> _toggleDoneWithUndo(ManualEntry e) async {
    if (busy) return;
    final actionEpoch = widget.store.accountEpoch;
    setState(() {
      busy = true;
      _bouncePulseById[e.id] = (_bouncePulseById[e.id] ?? 0) + 1;
    });
    final nextDone = !e.done;
    final ok = await widget.store.saveNotebook(
      (n) => n.withEntries([
        for (final q in n.entries) q.id == e.id ? q.completed(nextDone) : q,
      ]),
      actionEpoch,
    );
    if (!mounted) return;
    setState(() => busy = false);
    if (!ok) {
      showJournalMessage(
        context,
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
    _feedback.show(
      context,
      SnackBar(
        behavior: SnackBarBehavior.floating,
        content: Text(
          nextDone ? '已完成「${e.title}」$warningSuffix' : '已恢复为未完成$warningSuffix',
        ),
        action: SnackBarAction(
          label: '撤销',
          onPressed: () {
            if (widget.store.accountEpoch != actionEpoch) return;
            unawaited(() async {
              final undone = await widget.store.saveNotebook(
                (n) => n.withEntries([
                  for (final q in n.entries)
                    q.id == e.id ? q.completed(!nextDone) : q,
                ]),
                actionEpoch,
              );
              if (!undone && mounted) {
                showJournalMessage(
                  context,
                  widget.store.operationError ?? '撤销失败，请核对账号后重试',
                );
              }
            }());
          },
        ),
      ),
    );
  }

  Future<void> remove(ManualEntry e) async {
    if (busy) return;
    final actionEpoch = widget.store.accountEpoch;
    final yes = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
                title: const Text('删除这项个人日程？'),
                content: Text(e.title),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(c, false),
                      child: const Text('取消')),
                  FilledButton(
                      style: FilledButton.styleFrom(
                        backgroundColor: Journal.of(c).berry,
                        foregroundColor: Journal.of(c).onPrimaryFill,
                      ),
                      onPressed: () => Navigator.pop(c, true),
                      child: const Text('删除'))
                ]));
    if (!mounted || yes != true) return;
    setState(() => busy = true);
    final ok = await widget.store.saveNotebook(
      (n) => n.withEntries(n.entries.where((v) => v.id != e.id).toList()),
      actionEpoch,
    );
    if (!mounted) return;
    setState(() => busy = false);
    if (!ok) {
      showJournalMessage(
        context,
        widget.store.operationError ?? '个人安排保存失败，请核对账号后重试',
      );
      return;
    }
    final warnings = widget.store.manualSaveWarnings;
    final warningSuffix = warnings.isEmpty ? '' : '；${warnings.join('；')}';
    showJournalMessage(context, '已删除个人安排$warningSuffix');
  }

  Future<void> edit([ManualEntry? e]) async {
    final kind = filter == ManualEntry.kindExam
        ? ManualEntry.kindExam
        : ManualEntry.kindTodo;
    final router = GoRouter.maybeOf(context);
    if (router != null) {
      await router.push(
        e != null
            ? '/assignments/manual/${Uri.encodeComponent(e.id)}/edit'
            : Uri(
                path: '/assignments/new',
                queryParameters: {'kind': kind},
              ).toString(),
      );
      return;
    }
    await Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => ManualEntryEditor(
              store: widget.store,
              entry: e,
              initialKind: e == null ? kind : null,
            )));
  }

  void _openDetail(ManualEntry e) {
    final router = GoRouter.maybeOf(context);
    if (router != null) {
      router.push('/assignments/manual/${Uri.encodeComponent(e.id)}');
    } else {
      Navigator.of(context, rootNavigator: true).push(
        MaterialPageRoute<void>(
          builder: (_) => ManualEntryDetailScreen(
            store: widget.store,
            entryId: e.id,
          ),
        ),
      );
    }
  }

  Future<void> _openEntryMenu(BuildContext itemContext, ManualEntry e) async {
    final box = itemContext.findRenderObject() as RenderBox?;
    Rect? anchorRect;
    if (box != null && box.hasSize) {
      anchorRect = box.localToGlobal(Offset.zero) & box.size;
    }
    await showJournalContextMenu(
      context: context,
      anchorRect: anchorRect,
      displayPrefs: widget.store.display,
      actions: [
        JournalContextMenuAction(
          label: '编辑',
          icon: Icons.edit_outlined,
          onSelected: () => unawaited(edit(e)),
        ),
        JournalContextMenuAction(
          label: e.done ? '恢复未完成' : '标记完成',
          icon: e.done ? Icons.undo_rounded : Icons.check_rounded,
          onSelected: () => unawaited(_toggleDoneWithUndo(e)),
        ),
        JournalContextMenuAction(
          label: '删除',
          icon: Icons.delete_outline_rounded,
          destructive: true,
          onSelected: () => unawaited(remove(e)),
        ),
      ],
    );
  }

  Widget _buildSwipeableRow(
    ManualEntry e,
    DateTime now,
    JournalPalette journal,
  ) {
    return JournalSwipeTile(
      key: ValueKey('agenda-swipe-${e.id}'),
      displayPrefs: widget.store.display,
      enabled: !busy,
      rightAction: e.done
          ? JournalSwipeAction(
              label: '恢复未完成',
              icon: Icons.undo_rounded,
              color: journal.accent,
              backgroundColor: journal.sage,
              onTrigger: () => unawaited(_toggleDoneWithUndo(e)),
            )
          : JournalSwipeAction(
              label: '标记完成',
              icon: Icons.check_rounded,
              color: journal.todoGreen,
              backgroundColor: journal.todoGreenBg,
              onTrigger: () => unawaited(_toggleDoneWithUndo(e)),
            ),
      leftAction: JournalSwipeAction(
        label: '删除',
        icon: Icons.delete_outline_rounded,
        color: journal.berry,
        backgroundColor: journal.berryBg,
        onTrigger: () => unawaited(remove(e)),
      ),
      child: Builder(
        builder: (rowContext) => _AgendaEntryRow(
          entry: e,
          now: now,
          busy: busy,
          bouncePulse: _bouncePulseById[e.id] ?? 0,
          onToggleDone: () => unawaited(_toggleDoneWithUndo(e)),
          onTap: () => _openDetail(e),
          onLongPress: () => unawaited(_openEntryMenu(rowContext, e)),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
      animation: widget.store,
      builder: (context, _) {
        final journal = Journal.of(context);
        final now = widget.clock?.call() ?? DateTime.now();
        final allEntries = widget.store.notebook.entries;
        final activeAllCount = allEntries.where((e) => !e.done).length;
        final activeTodoCount = allEntries
            .where((e) => !e.done && e.kind == ManualEntry.kindTodo)
            .length;
        final activeExamCount = allEntries
            .where((e) => !e.done && e.kind == ManualEntry.kindExam)
            .length;
        final scoped = allEntries
            .where((e) => filter == 'all' || e.kind == filter)
            .toList(growable: false);
        final activeRows = scoped.where((e) => !e.done).toList()
          ..sort((a, b) {
            final cmp = (a.at ?? DateTime.utc(2200))
                .compareTo(b.at ?? DateTime.utc(2200));
            return cmp != 0 ? cmp : a.id.compareTo(b.id);
          });
        final doneRows = scoped.where((e) => e.done).toList()
          ..sort((a, b) {
            final aKey = a.updatedAt ??
                a.at ??
                DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
            final bKey = b.updatedAt ??
                b.at ??
                DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
            final cmp = bKey.compareTo(aKey);
            return cmp != 0 ? cmp : a.id.compareTo(b.id);
          });
        final filterCounts = {
          'all': activeAllCount,
          'todo': activeTodoCount,
          'exam': activeExamCount,
        };
        return Scaffold(
            backgroundColor: journal.paper,
            appBar: AppBar(
              backgroundColor: journal.paper,
              title: const Text('个人待办与考试'),
            ),
            body: ListView(
                padding: JournalLayout.subpagePadding(context),
                children: [
                  if (widget.store.recoveryWarning case final warning?) ...[
                    DataRecoveryWarning(warning: warning),
                    const SizedBox(height: 12),
                  ],
                  Text(
                    '手动记录独立于学习通作业；考试时间请以教务通知为准（北京时间）。',
                    style: journal.metadata,
                  ),
                  const SizedBox(height: 12),
                  Wrap(spacing: 8, runSpacing: 6, children: [
                    for (final item
                        in {'all': '全部', 'todo': '待办', 'exam': '考试'}.entries)
                      ChoiceChip(
                          label: Text(
                            (filterCounts[item.key] ?? 0) > 0
                                ? '${item.value} (${filterCounts[item.key]})'
                                : item.value,
                          ),
                          selected: filter == item.key,
                          onSelected: busy
                              ? null
                              : (_) => setState(() => filter = item.key))
                  ]),
                  const SizedBox(height: 12),
                  if (activeRows.isEmpty && doneRows.isEmpty)
                    JournalGroupedCard(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 16, vertical: 22),
                      children: [
                        Text('还没有个人安排，点击下方按钮添加待办或考试。', style: journal.metadata),
                      ],
                    )
                  else ...[
                    if (activeRows.isEmpty)
                      JournalGroupedCard(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 16, vertical: 20),
                        children: [
                          Text('当前筛选下的个人安排已全部完成', style: journal.metadata),
                        ],
                      )
                    else
                      JournalGroupedCard(
                        key: const ValueKey('agenda-active-card'),
                        dividerIndent: 52,
                        children: [
                          for (final e in activeRows)
                            _buildSwipeableRow(e, now, journal),
                        ],
                      ),
                    if (doneRows.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      JournalGroupedCard(
                        key: const ValueKey('agenda-completed-card'),
                        dividerIndent: 52,
                        children: [
                          JournalExpansionTile(
                            toggleKey:
                                const ValueKey('agenda-completed-toggle'),
                            expanded: _completedExpanded,
                            title: Text(
                              '已完成（${doneRows.length}）',
                              style: journal.section.copyWith(fontSize: 15),
                            ),
                            leading: Icon(
                              Icons.check_circle_outline_rounded,
                              size: 18,
                              color: journal.todoGreen,
                            ),
                            tilePadding: const EdgeInsets.symmetric(
                                horizontal: 16, vertical: 12),
                            dividerIndent: 52,
                            dividerEndIndent: 16,
                            onExpansionChanged: (value) {
                              JournalMotion.tap(widget.store.display);
                              setState(() => _completedExpanded = value);
                            },
                            children: [
                              for (final e in doneRows)
                                _buildSwipeableRow(e, now, journal),
                            ],
                          ),
                        ],
                      ),
                    ],
                  ],
                  const SizedBox(height: 16),
                  JournalPrimaryButton(
                    icon: Icons.add_rounded,
                    label: '添加个人安排',
                    onPressed:
                        busy || widget.store.notebook.entries.length >= 500
                            ? null
                            : () => edit(),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    '最多保存 500 项；右滑可快速完成或恢复，左滑可删除，勾选完成或删除后将自动移除该项未来提醒。',
                    style: journal.metadata,
                  ),
                ]));
      });
}

class _AgendaEntryRow extends StatelessWidget {
  const _AgendaEntryRow({
    required this.entry,
    required this.now,
    required this.busy,
    this.bouncePulse = 0,
    required this.onToggleDone,
    required this.onTap,
    required this.onLongPress,
  });

  final ManualEntry entry;
  final DateTime now;
  final bool busy;
  final int bouncePulse;
  final VoidCallback onToggleDone;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context) {
    final journal = Journal.of(context);
    final isExam = entry.kind == ManualEntry.kindExam;
    final at = entry.at;
    final overdue = !entry.done && at != null && !at.isAfter(now);
    final overdueDays = overdue ? now.difference(at).inDays : 0;
    final overdueLabel = overdueDays > 0 ? '已逾期$overdueDays天' : '已逾期';
    final metaParts = <String>[
      if (entry.course.trim().isNotEmpty) entry.course.trim(),
      _compactAgendaTime(at, now),
      if (entry.location.trim().isNotEmpty) entry.location.trim(),
      if (entry.attachments.isNotEmpty) '附件 ${entry.attachments.length}',
    ];

    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: busy ? null : onTap,
        onLongPress: busy ? null : onLongPress,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(6, 10, 12, 10),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              JournalMicroBounce(
                pulse: bouncePulse,
                child: IconButton(
                  key: ValueKey('agenda-toggle-${entry.id}'),
                  enableFeedback: false,
                  tooltip:
                      entry.done ? '恢复未完成：${entry.title}' : '标记完成：${entry.title}',
                  constraints:
                      const BoxConstraints.tightFor(width: 48, height: 48),
                  padding: EdgeInsets.zero,
                  onPressed: busy ? null : onToggleDone,
                  icon: AnimatedSwitcher(
                    duration: JournalMotion.duration(
                      context,
                      const Duration(milliseconds: 160),
                    ),
                    child: Icon(
                      entry.done
                          ? Icons.check_circle_rounded
                          : Icons.radio_button_unchecked_rounded,
                      key: ValueKey(entry.done),
                      size: 22,
                      color: entry.done ? journal.todoGreen : journal.muted,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 4),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      entry.title,
                      style: entry.done
                          ? journal.entryTitle.copyWith(
                              color: journal.muted,
                              decoration: TextDecoration.lineThrough,
                            )
                          : journal.entryTitle,
                    ),
                    const SizedBox(height: 4),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        CourseworkStatusPill(
                          label: isExam ? '考试' : '待办',
                          tone: isExam
                              ? CourseworkPillTone.exam
                              : CourseworkPillTone.todo,
                        ),
                        if (overdue)
                          CourseworkStatusPill(
                            label: overdueLabel,
                            tone: CourseworkPillTone.overdue,
                          ),
                        Text(
                          metaParts.join(' · '),
                          style: journal.metadata.copyWith(fontSize: 12.5),
                        ),
                      ],
                    ),
                    if (!entry.done && entry.note.trim().isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        entry.note.trim(),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: journal.metadata.copyWith(fontSize: 12.5),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 6),
              Icon(
                Icons.chevron_right_rounded,
                size: 18,
                color: journal.muted,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

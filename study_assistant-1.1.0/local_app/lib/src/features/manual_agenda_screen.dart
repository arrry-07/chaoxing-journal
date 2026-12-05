import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../app/journal.dart';
import '../app/journal_motion.dart';
import '../app/transient_feedback.dart';
import '../models/study_notebook.dart';
import '../services/assignment_store.dart';
import 'manual_entry_detail_screen.dart';
import 'manual_entry_editor_screen.dart';

export 'manual_entry_editor_screen.dart' show ManualEntryEditor, manualTime;
import 'widgets/data_recovery_warning.dart';
import 'widgets/journal_buttons.dart';
import 'widgets/journal_context_menu.dart';
import 'widgets/journal_empty_state.dart';
import 'widgets/journal_grouped_card.dart';
import 'widgets/journal_info_popover.dart';
import 'widgets/journal_sliver_grouped_card.dart';
import 'widgets/journal_swipe_tile.dart';
import 'widgets/manual_agenda_entry_row.dart';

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

  Future<void> _togglePinWithUndo(ManualEntry e) async {
    if (busy || !widget.store.canToggleManualPin(e)) return;
    final epoch = widget.store.accountEpoch;
    final pinned = !widget.store.isManualPinned(e);
    setState(() {
      busy = true;
      _bouncePulseById[e.id] = (_bouncePulseById[e.id] ?? 0) + 1;
    });
    final ok = await widget.store.toggleManualPin(e);
    if (!mounted) return;
    setState(() => busy = false);
    if (!ok || widget.store.isManualPinned(e) != pinned) {
      showJournalMessage(
        context,
        widget.store.operationError ?? '置顶状态保存失败，请稍后重试',
      );
      return;
    }
    JournalMotion.pin(widget.store.display, pinned: pinned);
    _feedback.show(
      context,
      SnackBar(
        content: Text(pinned ? '已置顶' : '已取消置顶'),
        action: SnackBarAction(
          label: '撤销',
          onPressed: () {
            unawaited(() async {
              if (widget.store.accountEpoch != epoch ||
                  !widget.store.canToggleManualPin(e) ||
                  widget.store.isManualPinned(e) != pinned) {
                return;
              }
              final undone = await widget.store.toggleManualPin(e);
              if (!mounted || widget.store.accountEpoch != epoch) return;
              if (!undone) {
                showJournalMessage(
                  context,
                  widget.store.operationError ?? '撤销失败，请稍后重试',
                );
                return;
              }
              JournalMotion.pin(widget.store.display, pinned: !pinned);
            }());
          },
        ),
      ),
    );
  }

  Future<void> _openEntryMenu(BuildContext itemContext, ManualEntry e) async {
    final box = itemContext.findRenderObject() as RenderBox?;
    Rect? anchorRect;
    if (box != null && box.hasSize) {
      anchorRect = box.localToGlobal(Offset.zero) & box.size;
    }
    final canPin = widget.store.canToggleManualPin(e);
    final isPinned = widget.store.isManualPinned(e);
    await showJournalContextMenu(
      context: context,
      anchorRect: anchorRect,
      displayPrefs: widget.store.display,
      actions: [
        JournalContextMenuAction(
          label: '编辑',
          icon: Icons.edit_rounded,
          onSelected: () => unawaited(edit(e)),
        ),
        if (canPin)
          JournalContextMenuAction(
            label: isPinned ? '取消置顶' : '置顶',
            icon: isPinned ? Icons.push_pin_rounded : Icons.push_pin_outlined,
            onSelected: () => unawaited(_togglePinWithUndo(e)),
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
    final canPin = widget.store.canToggleManualPin(e);
    final isPinned = widget.store.isManualPinned(e);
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
      leftAction: !canPin
          ? null
          : JournalSwipeAction(
              label: isPinned ? '取消置顶' : '置顶',
              icon: isPinned ? Icons.push_pin_rounded : Icons.push_pin_outlined,
              color: journal.ink,
              backgroundColor: journal.parchment,
              onTrigger: () => unawaited(_togglePinWithUndo(e)),
            ),
      child: Builder(
        builder: (rowContext) => ManualAgendaEntryRow(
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
        final hasEntries = allEntries.isNotEmpty;
        final nearLimit = allEntries.length >= 450;
        return Scaffold(
            backgroundColor: journal.paper,
            appBar: AppBar(
              backgroundColor: journal.paper,
              title: const Text('个人待办与考试'),
              actions: const [
                JournalInfoButton(
                  title: '个人待办与考试说明',
                  items: [
                    '手动记录独立于学习通作业；考试时间请以教务通知为准（北京时间）。',
                    '最多保存 500 项；右滑可快速完成或恢复，左滑可置顶，长按可编辑或删除。',
                  ],
                ),
              ],
            ),
            body: LayoutBuilder(
              builder: (context, constraints) {
                final horizontal =
                    math.max(16.0, (constraints.maxWidth - 680.0) / 2.0);
                final pad = JournalLayout.subpagePadding(
                  context,
                  horizontal: horizontal,
                );
                return CustomScrollView(
                  slivers: [
                    SliverPadding(
                      padding: EdgeInsets.fromLTRB(
                        pad.left,
                        pad.top,
                        pad.right,
                        0,
                      ),
                      sliver: SliverToBoxAdapter(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (widget.store.recoveryWarning
                                case final warning?) ...[
                              DataRecoveryWarning(warning: warning),
                              const SizedBox(height: 12),
                            ],
                            if (!hasEntries)
                              const JournalEmptyState(
                                key: ValueKey('agenda-empty-state'),
                                icon: Icons.event_note_rounded,
                                title: '还没有个人安排',
                                subtitle: '还没有个人安排，点击下方按钮添加待办或考试。',
                              )
                            else ...[
                              Wrap(spacing: 8, runSpacing: 6, children: [
                                for (final item in {
                                  'all': '全部',
                                  'todo': '待办',
                                  'exam': '考试',
                                }.entries)
                                  ChoiceChip(
                                    label: Text(
                                      (filterCounts[item.key] ?? 0) > 0
                                          ? '${item.value} (${filterCounts[item.key]})'
                                          : item.value,
                                    ),
                                    selected: filter == item.key,
                                    onSelected: busy
                                        ? null
                                        : (_) {
                                            if (filter == item.key) return;
                                            JournalMotion.selectionTick(
                                              widget.store.display,
                                            );
                                            setState(() => filter = item.key);
                                          },
                                  ),
                              ]),
                              const SizedBox(height: 12),
                              if (activeRows.isEmpty && doneRows.isEmpty)
                                const JournalEmptyState(
                                  icon: Icons.filter_list_rounded,
                                  title: '当前分类暂无安排',
                                  subtitle: '可切换上方分类，或点击下方按钮添加一条新记录。',
                                )
                              else if (activeRows.isEmpty)
                                JournalGroupedCard(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 16,
                                    vertical: 20,
                                  ),
                                  children: [
                                    Text(
                                      '当前筛选下的个人安排已全部完成',
                                      style: journal.metadata,
                                    ),
                                  ],
                                ),
                            ],
                          ],
                        ),
                      ),
                    ),
                    if (hasEntries && activeRows.isNotEmpty)
                      SliverPadding(
                        padding: EdgeInsets.symmetric(horizontal: pad.left),
                        sliver: JournalSliverGroupedCard(
                          key: const ValueKey('agenda-active-card'),
                          dividerIndent: 52,
                          itemCount: activeRows.length,
                          itemBuilder: (context, index) => _buildSwipeableRow(
                            activeRows[index],
                            now,
                            journal,
                          ),
                        ),
                      ),
                    if (hasEntries && doneRows.isNotEmpty)
                      SliverPadding(
                        padding: EdgeInsets.fromLTRB(
                          pad.left,
                          12,
                          pad.right,
                          0,
                        ),
                        sliver: JournalSliverGroupedCard(
                          key: const ValueKey('agenda-completed-card'),
                          dividerIndent: 52,
                          itemCount:
                              _completedExpanded ? 1 + doneRows.length : 1,
                          itemBuilder: (context, index) {
                            if (index == 0) {
                              return Semantics(
                                button: true,
                                expanded: _completedExpanded,
                                child: Material(
                                  type: MaterialType.transparency,
                                  child: InkWell(
                                    key: const ValueKey(
                                      'agenda-completed-toggle',
                                    ),
                                    onTap: () {
                                      JournalMotion.tap(widget.store.display);
                                      setState(
                                        () => _completedExpanded =
                                            !_completedExpanded,
                                      );
                                    },
                                    child: ConstrainedBox(
                                      constraints:
                                          const BoxConstraints(minHeight: 48),
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 16,
                                          vertical: 12,
                                        ),
                                        child: Row(
                                          children: [
                                            Icon(
                                              Icons
                                                  .check_circle_outline_rounded,
                                              size: 18,
                                              color: journal.todoGreen,
                                            ),
                                            const SizedBox(width: 12),
                                            Expanded(
                                              child: Text(
                                                '已完成（${doneRows.length}）',
                                                style:
                                                    journal.entryTitle.copyWith(
                                                  fontWeight: FontWeight.w600,
                                                  fontFeatures: const [
                                                    FontFeature
                                                        .tabularFigures(),
                                                  ],
                                                ),
                                              ),
                                            ),
                                            const SizedBox(width: 8),
                                            AnimatedRotation(
                                              turns: _completedExpanded
                                                  ? 0.5
                                                  : 0.0,
                                              duration: JournalMotion.duration(
                                                context,
                                                const Duration(
                                                  milliseconds: 200,
                                                ),
                                              ),
                                              curve: JournalMotion.easeOut,
                                              child: Icon(
                                                Icons.expand_more_rounded,
                                                size: 20,
                                                color: journal.muted,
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
                            return _buildSwipeableRow(
                              doneRows[index - 1],
                              now,
                              journal,
                            );
                          },
                        ),
                      ),
                    SliverPadding(
                      padding: EdgeInsets.fromLTRB(
                        pad.left,
                        16,
                        pad.right,
                        pad.bottom,
                      ),
                      sliver: SliverToBoxAdapter(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            JournalPrimaryButton(
                              icon: Icons.add_rounded,
                              label: '添加个人安排',
                              onPressed: busy ||
                                      widget.store.notebook.entries.length >=
                                          500
                                  ? null
                                  : () => edit(),
                            ),
                            if (nearLimit) ...[
                              const SizedBox(height: 8),
                              Text(
                                '已保存 ${allEntries.length}/500 项，接近上限时可清理已完成条目。',
                                style: journal.metadata,
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ],
                );
              },
            ));
      });
}

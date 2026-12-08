import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../app/journal.dart';
import '../app/journal_motion.dart';
import '../app/transient_feedback.dart';
import 'package:journal_core/journal_core.dart';
import '../domain/scope/journal_scope.dart';
import 'manual_entry_editor_screen.dart';
import 'reminder_status_screen.dart';
import 'widgets/coursework_status_pill.dart';
import 'widgets/journal_buttons.dart';
import 'widgets/journal_floating_detail_header.dart';
import 'widgets/journal_grouped_card.dart';
import 'widgets/manual_attachment_gallery.dart';

class ManualEntryDetailScreen extends StatefulWidget {
  const ManualEntryDetailScreen({
    super.key,
    this.notebook,
    this.reminders,
    this.display,
    required this.entryId,
    this.clock,
  });

  final ManualNotebookActions? notebook;
  final ReminderSettingsActions? reminders;
  final DisplayPreferencesActions? display;
  final String entryId;
  final DateTime Function()? clock;

  @override
  State<ManualEntryDetailScreen> createState() =>
      _ManualEntryDetailScreenState();
}

class _ManualEntryDetailScreenState extends State<ManualEntryDetailScreen> {
  final ScrollController _scrollController = ScrollController();
  final ValueNotifier<double> _headerProgress = ValueNotifier<double>(0.0);
  bool _busy = false;

  ManualNotebookActions get _notebook =>
      widget.notebook ?? JournalScope.readNotebookOf(context);

  ReminderSettingsActions? get _maybeReminders =>
      widget.reminders ?? JournalScope.maybeReadOf(context)?.reminders;

  DisplayPreferencesActions? get _maybeDisplay =>
      widget.display ?? JournalScope.maybeReadOf(context)?.display;

  DisplayPreferences get _displayPrefs =>
      _maybeDisplay?.display ?? const DisplayPreferences();

  DateTime get _now => widget.clock?.call() ?? DateTime.now();

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_handleScroll);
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

  @override
  void didUpdateWidget(covariant ManualEntryDetailScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.entryId != widget.entryId ||
        !identical(oldWidget.notebook, widget.notebook)) {
      if (_scrollController.hasClients) {
        _scrollController.jumpTo(0);
      }
      _headerProgress.value = 0.0;
    }
  }

  @override
  void dispose() {
    _scrollController.removeListener(_handleScroll);
    _scrollController.dispose();
    _headerProgress.dispose();
    super.dispose();
  }

  void _navigateBack(BuildContext context) {
    final router = GoRouter.maybeOf(context);
    if (router != null) {
      if (router.canPop()) {
        router.pop();
      } else {
        router.go('/assignments');
      }
      return;
    }
    Navigator.of(context).maybePop();
  }

  Widget _buildCopyNoteButton(
    BuildContext context,
    JournalPalette journal,
    ManualEntry entry,
  ) {
    Future<void> copyNote() async {
      try {
        await Clipboard.setData(ClipboardData(text: entry.note.trim()));
        if (context.mounted) {
          showJournalMessage(context, '已复制备注');
        }
      } catch (_) {
        if (context.mounted) {
          showJournalMessage(context, '无法写入剪贴板，请手动长按复制');
        }
      }
    }

    return Semantics(
      button: true,
      label: '复制备注',
      excludeSemantics: true,
      onTap: copyNote,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          key: const ValueKey('manual-detail-copy-note'),
          borderRadius: JournalRadii.fullBorder,
          onTap: copyNote,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            child: Center(
              widthFactor: 1,
              heightFactor: 1,
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 5,
                ),
                decoration: BoxDecoration(
                  color: journal.parchment,
                  borderRadius: JournalRadii.fullBorder,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.copy_rounded, size: 14, color: journal.ink),
                    const SizedBox(width: JournalSpacing.xs),
                    Text(
                      '复制',
                      style: journal.caption.copyWith(
                        fontWeight: FontWeight.w600,
                        color: journal.ink,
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

  Future<void> _openEditor(BuildContext context, ManualEntry entry) async {
    if (_busy) return;
    final router = GoRouter.maybeOf(context);
    if (router != null) {
      await router.push(
        '/assignments/manual/${Uri.encodeComponent(entry.id)}/edit',
      );
      return;
    }
    await Navigator.of(context, rootNavigator: true).push(
      MaterialPageRoute<void>(
        builder: (_) => ManualEntryEditor(
          notebook: _notebook,
          reminders: _maybeReminders,
          display: _maybeDisplay,
          entry: entry,
          routeScope: '/agenda',
        ),
      ),
    );
  }

  Future<void> _openReminderStatus(
    BuildContext context,
    ManualEntry entry,
  ) async {
    final router = GoRouter.maybeOf(context);
    if (router != null) {
      await router.push(
        '/reminder-status/manual/${Uri.encodeComponent(entry.id)}?unsaved=0',
      );
      return;
    }
    await Navigator.of(context, rootNavigator: true).push(
      MaterialPageRoute<void>(
        builder: (_) => ReminderStatusScreen(
          reminders: _maybeReminders,
          kind: 'manual',
          id: entry.id,
          hasUnsavedEdits: false,
        ),
      ),
    );
  }

  Future<void> _togglePin(ManualEntry entry) async {
    if (_busy || !_notebook.canToggleManualPin(entry)) return;
    final epoch = _notebook.accountEpoch;
    final pinned = !_notebook.isManualPinned(entry);
    setState(() => _busy = true);
    try {
      final ok = await _notebook.toggleManualPin(entry);
      if (!mounted) return;
      if (ok && _notebook.isManualPinned(entry) == pinned) {
        JournalMotion.pin(_displayPrefs, pinned: pinned);
        showJournalMessage(
          context,
          pinned ? '已置顶' : '已取消置顶',
          action: SnackBarAction(
            label: '撤销',
            onPressed: () {
              unawaited(() async {
                if (_notebook.accountEpoch != epoch ||
                    !_notebook.canToggleManualPin(entry) ||
                    _notebook.isManualPinned(entry) != pinned) {
                  return;
                }
                final undone = await _notebook.toggleManualPin(entry);
                if (!mounted || _notebook.accountEpoch != epoch) return;
                if (!undone) {
                  showJournalMessage(
                    context,
                    _notebook.pinSaveError ?? '撤销失败，请稍后重试',
                  );
                }
              }());
            },
          ),
        );
      } else {
        showJournalMessage(context, _notebook.pinSaveError ?? '置顶状态保存失败，请稍后重试');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _toggleDone(ManualEntry entry) async {
    if (_busy) return;
    final epoch = _notebook.accountEpoch;
    setState(() => _busy = true);
    try {
      final targetDone = !entry.done;
      final ok = await _notebook.saveNotebook(
        (n) => n.withEntries([
          for (final item in n.entries)
            item.id == entry.id ? item.completed(targetDone) : item,
        ]),
        epoch,
      );
      if (!mounted) return;
      if (ok) {
        if (targetDone) JournalMotion.complete(_displayPrefs);
        showJournalMessage(context, targetDone ? '已标记为完成' : '已恢复为未完成');
      } else {
        showJournalMessage(context, _notebook.operationError ?? '保存失败，请稍后重试');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _deleteEntry(ManualEntry entry) async {
    if (_busy) return;
    final journal = Journal.of(context);
    final epoch = _notebook.accountEpoch;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('删除这项个人安排？'),
        content: Text(entry.title),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: journal.berry,
              foregroundColor: journal.onPrimaryFill,
            ),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _busy = true);
    var deleted = false;
    try {
      deleted = await _notebook.saveNotebook(
        (n) => n.withEntries([
          for (final item in n.entries)
            if (item.id != entry.id) item,
        ]),
        epoch,
      );
      if (!mounted) return;
      if (deleted) {
        showJournalMessage(context, '已删除个人安排');
        _navigateBack(context);
      } else {
        showJournalMessage(context, _notebook.operationError ?? '删除失败，请稍后重试');
      }
    } finally {
      if (mounted && !deleted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final notebook = widget.notebook ?? JournalScope.notebookOf(context);
    final display = widget.display ?? JournalScope.maybeOf(context)?.display;
    return AnimatedBuilder(
      animation: display == null
          ? notebook.listenable
          : Listenable.merge([notebook.listenable, display.displayListenable]),
      builder: (context, _) {
        final journal = Journal.of(context);
        final entry = notebook.notebook.entries
            .where((item) => item.id == widget.entryId)
            .firstOrNull;
        final isExam = entry?.kind == ManualEntry.kindExam;
        final headerTitle = entry == null
            ? '个人安排详情'
            : (entry.title.trim().isNotEmpty
                  ? entry.title.trim()
                  : (isExam ? '考试详情' : '待办详情'));

        return Scaffold(
          backgroundColor: journal.paper,
          body: Stack(
            children: [
              entry == null
                  ? SafeArea(
                      child: Center(
                        child: Padding(
                          padding: const EdgeInsets.all(JournalSpacing.xxl),
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 420),
                            child: JournalGroupedCard(
                              padding: const EdgeInsets.all(JournalSpacing.xl),
                              children: [
                                Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    Text(
                                      '未找到这条个人安排',
                                      style: journal.section,
                                      textAlign: TextAlign.center,
                                    ),
                                    const SizedBox(height: JournalSpacing.sm),
                                    Text(
                                      '该记录可能已被删除，或当前账号已切换。',
                                      style: journal.metadata,
                                      textAlign: TextAlign.center,
                                    ),
                                    const SizedBox(height: JournalSpacing.lg),
                                    JournalSecondaryButton(
                                      label: '返回',
                                      outlined: true,
                                      height: 48,
                                      onPressed: () => _navigateBack(context),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    )
                  : Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 540),
                        child: _buildDetailBody(context, entry, journal),
                      ),
                    ),
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: JournalFloatingDetailHeader(
                  backKey: const ValueKey('manual-detail-back'),
                  title: headerTitle,
                  progressListenable: _headerProgress,
                  onBack: () => _navigateBack(context),
                  trailing: entry != null && notebook.canToggleManualPin(entry)
                      ? ValueListenableBuilder<double>(
                          valueListenable: _headerProgress,
                          builder: (context, progress, _) {
                            final pinned = notebook.isManualPinned(entry);
                            return JournalFloatingActionCapsule(
                              buttonKey: const ValueKey('manual-detail-pin'),
                              label: pinned ? '已置顶' : '置顶',
                              icon: pinned
                                  ? Icons.push_pin_rounded
                                  : Icons.push_pin_outlined,
                              active: pinned,
                              enabled: !_busy,
                              scrollProgress: progress,
                              onPressed: () => _togglePin(entry),
                            );
                          },
                        )
                      : null,
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildDetailBody(
    BuildContext context,
    ManualEntry entry,
    JournalPalette journal,
  ) {
    final now = _now;
    final isExam = entry.kind == ManualEntry.kindExam;
    final bucket = HomeManualTimeline.manualBucketAt(entry, now);
    final overdue = !entry.done && bucket == AssignmentDeadlineBucket.overdue;
    final overdueDays = overdue && entry.at != null
        ? now.difference(entry.at!).inDays
        : 0;
    final overdueLabel = overdueDays > 0 ? '已逾期$overdueDays天' : '已逾期';
    final quietSkipped =
        NotificationSchedulePolicy.isManualReminderQuietHoursSkipped(
          entry,
          now: now,
          allowUrgentNightBreakthrough:
              _notebook.allowUrgentDeadlineNightBreakthrough,
        );
    final missedWindow =
        !quietSkipped &&
        !entry.done &&
        entry.remind &&
        entry.at != null &&
        !entry.at!.subtract(const Duration(minutes: 30)).isAfter(now);
    final reminderSummary = !entry.remind
        ? '未开启提前提醒'
        : entry.at == null
        ? '已开启提醒（需先设置时间）'
        : entry.done
        ? '已开启提醒（条目已完成）'
        : '开始前 30 分钟提醒';

    return ListView(
      controller: _scrollController,
      padding: EdgeInsets.fromLTRB(
        18,
        JournalFloatingDetailHeader.contentTopPadding(context),
        18,
        JournalLayout.floatingNavClearance(context),
      ),
      children: [
        JournalGroupedCard(
          padding: const EdgeInsets.all(JournalSpacing.lg),
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  entry.title.trim(),
                  key: const ValueKey('manual-detail-title'),
                  style: journal.detailTitle.copyWith(
                    height: 1.34,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 10),
                Wrap(
                  key: const ValueKey('manual-detail-status'),
                  spacing: 8,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    CourseworkStatusPill(
                      label: isExam ? '考试' : '待办',
                      tone: isExam
                          ? CourseworkPillTone.exam
                          : CourseworkPillTone.todo,
                    ),
                    if (entry.done)
                      const CourseworkStatusPill(
                        label: '已完成',
                        tone: CourseworkPillTone.completed,
                      )
                    else if (overdue)
                      CourseworkStatusPill(
                        label: overdueLabel,
                        tone: CourseworkPillTone.overdue,
                      ),
                  ],
                ),
              ],
            ),
          ],
        ),
        const SizedBox(height: JournalSpacing.md),
        JournalGroupedCard(
          title: '安排详情',
          padding: EdgeInsets.zero,
          dividerIndent: 16,
          children: [
            Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _DetailMetaRow(
                    icon: Icons.schedule_rounded,
                    label: '时间',
                    value: entry.at == null
                        ? '无截止日期'
                        : '${DateFormat('yyyy年M月d日 HH:mm').format(AssignmentQuery.beijing(entry.at!))}（北京时间）',
                  ),
                  if (entry.course.trim().isNotEmpty) ...[
                    const SizedBox(height: 10),
                    _DetailMetaRow(
                      icon: Icons.menu_book_rounded,
                      label: '课程',
                      value: entry.course.trim(),
                    ),
                  ],
                  if (entry.location.trim().isNotEmpty) ...[
                    const SizedBox(height: 10),
                    _DetailMetaRow(
                      icon: Icons.location_on_rounded,
                      label: '地点',
                      value: entry.location.trim(),
                    ),
                  ],
                  if (entry.minutes > 0) ...[
                    const SizedBox(height: 10),
                    _DetailMetaRow(
                      icon: Icons.timer_rounded,
                      label: '预计耗时',
                      value: '${entry.minutes} 分钟',
                    ),
                  ],
                  const SizedBox(height: 10),
                  _DetailMetaRow(
                    icon: Icons.notifications_active_rounded,
                    label: '提醒',
                    value: reminderSummary,
                  ),
                  if (quietSkipped) ...[
                    const SizedBox(height: 10),
                    Container(
                      key: const ValueKey('manual-detail-quiet-hours-notice'),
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
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Padding(
                            padding: const EdgeInsets.only(
                              top: JournalSpacing.xxs,
                            ),
                            child: Icon(
                              Icons.notifications_paused_rounded,
                              size: 16,
                              color: journal.ochre,
                            ),
                          ),
                          const SizedBox(width: JournalSpacing.sm),
                          Expanded(
                            child: Text(
                              '当前提醒时间落在夜间静音时段（23:30–07:30），且无可用白天时段；本次不会发出有声提醒，可在编辑中调整时间或关闭提醒。',
                              style: journal.metadata.copyWith(
                                color: journal.ochre,
                                height: 1.4,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ] else if (missedWindow) ...[
                    const SizedBox(height: JournalSpacing.sm),
                    Text(
                      '提前 30 分钟提醒时间已过，不会再安排本次提醒。',
                      style: journal.metadata.copyWith(color: journal.ochre),
                    ),
                  ],
                ],
              ),
            ),
            JournalGroupTile(
              key: const ValueKey('manual-detail-reminder-status'),
              icon: Icons.tune_rounded,
              iconColor: journal.muted,
              title: '查看提醒状态',
              onTap: () => _openReminderStatus(context, entry),
            ),
          ],
        ),
        if (entry.note.trim().isNotEmpty) ...[
          const SizedBox(height: JournalSpacing.md),
          JournalGroupedCard(
            title: '备注',
            trailing: _buildCopyNoteButton(context, journal, entry),
            padding: const EdgeInsets.fromLTRB(
              JournalSpacing.lg,
              14,
              JournalSpacing.lg,
              JournalSpacing.lg,
            ),
            children: [
              SelectableText(
                entry.note.trim(),
                key: const ValueKey('manual-detail-note'),
                style: journal.entryTitle.copyWith(
                  fontWeight: FontWeight.w400,
                  height: 1.6,
                ),
              ),
            ],
          ),
        ],
        ManualAttachmentGallery(
          attachments: entry.attachments,
          service: _notebook.manualAttachmentService,
        ),
        const SizedBox(height: JournalSpacing.lg),
        JournalPrimaryButton(
          buttonKey: const ValueKey('manual-detail-toggle-done'),
          loading: _busy,
          icon: entry.done
              ? Icons.undo_rounded
              : Icons.check_circle_outline_rounded,
          label: entry.done ? '标为未完成' : '标记完成',
          onPressed: _busy ? null : () => _toggleDone(entry),
        ),
        const SizedBox(height: 10),
        LayoutBuilder(
          builder: (context, constraints) {
            final stackButtons =
                constraints.maxWidth < 380 ||
                MediaQuery.textScalerOf(context).scale(14) >= 16.5;
            final editBtn = JournalSecondaryButton(
              buttonKey: const ValueKey('manual-detail-edit-button'),
              height: 48,
              outlined: true,
              icon: Icons.edit_rounded,
              label: '编辑',
              padding: stackButtons
                  ? null
                  : const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: JournalSpacing.md,
                    ),
              singleLineLabel: !stackButtons,
              onPressed: _busy ? null : () => _openEditor(context, entry),
            );
            final deleteBtn = JournalSecondaryButton(
              buttonKey: const ValueKey('manual-detail-delete'),
              height: 48,
              outlined: true,
              foregroundColor: journal.berry,
              borderColor: journal.berryBorder,
              icon: Icons.delete_outline_rounded,
              label: '删除',
              padding: stackButtons
                  ? null
                  : const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: JournalSpacing.md,
                    ),
              singleLineLabel: !stackButtons,
              onPressed: _busy ? null : () => _deleteEntry(entry),
            );
            if (stackButtons) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [editBtn, const SizedBox(height: 10), deleteBtn],
              );
            }
            return IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(child: editBtn),
                  const SizedBox(width: 10),
                  Expanded(child: deleteBtn),
                ],
              ),
            );
          },
        ),
      ],
    );
  }
}

class _DetailMetaRow extends StatelessWidget {
  const _DetailMetaRow({
    required this.icon,
    required this.label,
    required this.value,
  });

  final IconData icon;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final journal = Journal.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: JournalSpacing.xxs),
          child: Icon(icon, size: 17, color: journal.muted),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: journal.metadata),
              const SizedBox(height: JournalSpacing.xxs),
              Text(
                value,
                style: journal.entryTitle.copyWith(fontWeight: FontWeight.w500),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

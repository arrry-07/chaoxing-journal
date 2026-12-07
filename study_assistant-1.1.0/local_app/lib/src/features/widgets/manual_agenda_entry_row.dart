import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../app/journal.dart';
import '../../app/journal_motion.dart';
import 'package:journal_core/journal_core.dart';
import 'coursework_status_pill.dart';
import 'journal_buttons.dart';

/// Shared compact time formatting for manual entries in agenda & calendar rows.
String formatCompactManualAgendaTime(DateTime? at, DateTime now) {
  if (at == null) return '未设置时间';
  final bj = AssignmentQuery.beijing(at);
  final day = DateTime(bj.year, bj.month, bj.day);
  final today = AssignmentQuery.dayKey(now);
  final tomorrow = DateTime(today.year, today.month, today.day + 1);
  final yesterday = DateTime(today.year, today.month, today.day - 1);
  final clock = DateFormat('HH:mm').format(bj);
  if (day == today) return '今天 $clock';
  if (day == tomorrow) return '明天 $clock';
  if (day == yesterday) return '昨天 $clock';
  if (bj.year == today.year) return '${DateFormat('M月d日').format(bj)} $clock';
  return '${DateFormat('yyyy年M月d日').format(bj)} $clock';
}

/// Shared manual-entry row used by [ManualAgendaScreen] and [CalendarScreen]
/// (`UI-044`, `UI-084`): 48dp left completion button, overdue badge, no
/// redundant "自己添加" pill, and accessible long-press menu support.
class ManualAgendaEntryRow extends StatelessWidget {
  const ManualAgendaEntryRow({
    super.key,
    required this.entry,
    required this.now,
    required this.busy,
    this.bouncePulse = 0,
    this.toggleButtonKey,
    required this.onToggleDone,
    required this.onTap,
    required this.onLongPress,
  });

  final ManualEntry entry;
  final DateTime now;
  final bool busy;
  final int bouncePulse;
  final Key? toggleButtonKey;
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
      formatCompactManualAgendaTime(at, now),
      if (entry.location.trim().isNotEmpty) entry.location.trim(),
      if (entry.attachments.isNotEmpty) '附件 ${entry.attachments.length}',
    ];

    return Material(
      type: MaterialType.transparency,
      child: Semantics(
        onLongPress: busy ? null : onLongPress,
        onLongPressHint: '打开更多操作菜单',
        child: InkWell(
          onTap: busy ? null : onTap,
          onLongPress: busy ? null : onLongPress,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(6, 10, JournalSpacing.md, 10),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                JournalMicroBounce(
                  pulse: bouncePulse,
                  child: IconButton(
                    key:
                        toggleButtonKey ??
                        ValueKey('agenda-toggle-${entry.id}'),
                    enableFeedback: false,
                    tooltip: entry.done
                        ? '恢复未完成：${entry.title}'
                        : '标记完成：${entry.title}',
                    constraints: const BoxConstraints.tightFor(
                      width: 48,
                      height: 48,
                    ),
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
                const SizedBox(width: JournalSpacing.xs),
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
                      const SizedBox(height: JournalSpacing.xs),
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
                            style: journal.metadata.copyWith(
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ],
                      ),
                      if (!entry.done && entry.note.trim().isNotEmpty) ...[
                        const SizedBox(height: JournalSpacing.xs),
                        Text(
                          entry.note.trim(),
                          maxLines: JournalLayout.isLargeText(context) ? 2 : 1,
                          overflow: TextOverflow.ellipsis,
                          style: journal.metadata,
                        ),
                      ],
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
      ),
    );
  }
}

import 'package:flutter/material.dart';

import '../../app/journal.dart';
import 'package:journal_core/journal_core.dart';
import 'home_card_bar.dart';
import 'journal_bookmark_ribbon.dart';
import 'journal_grouped_card.dart';

class CampusAgendaTile extends StatelessWidget {
  const CampusAgendaTile({
    super.key,
    required this.event,
    required this.now,
    required this.compact,
    required this.icon,
    required this.subtitle,
    this.timeRail,
    this.railWidth,
    this.onTap,
  });

  final CampusEntry event;
  final DateTime now;
  final bool compact;
  final IconData icon;
  final String subtitle;
  final String? timeRail;
  final double? railWidth;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final journal = Journal.of(context);
    final at = event.alertAt;
    final end = event.endAt ?? at;
    final overdue = end != null && !end.isAfter(now);
    final deadline = at != null && at.isAfter(now) ? at : end;
    final tier = DeadlineUrgencyPolicy.tierFor(
      deadlineAt: deadline,
      now: now,
      isCompleted: event.completed,
      isTrusted: deadline != null,
      isOverdue: overdue,
    );
    final isMooc = event.eventKind == CampusEventKind.mooc;
    final isExam = event.isExam;
    final color =
        isMooc && !isExam && tier == DeadlineUrgencyTier.withinTwoWeeks
        ? journal.ochre
        : homeCardBarColor(
            journal,
            tier: tier,
            active: !event.completed,
            overdue: overdue,
            isExam: isExam,
            isTodo: event.eventKind == CampusEventKind.phy,
          );

    return Stack(
      children: [
        JournalBookmarkRibbon(color: color, compact: compact),
        if (timeRail case final time?)
          Positioned(
            top: 13,
            left: 12,
            width: railWidth,
            child: IgnorePointer(
              child: Text(time, style: journal.metadata, maxLines: 1),
            ),
          ),
        JournalGroupTile(
          title: event.title,
          icon: timeRail == null ? icon : null,
          subtitle: subtitle,
          padding: railWidth == null
              ? null
              : EdgeInsetsDirectional.fromSTEB(railWidth! + 16, 13, 9, 13),
          trailing: event.isInProgressAt(now)
              ? DecoratedBox(
                  decoration: BoxDecoration(
                    color: journal.examOrangeBg,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: JournalSpacing.sm,
                      vertical: 3,
                    ),
                    child: Text(
                      '进行中',
                      style: journal.metadata.copyWith(
                        color: journal.examOrange,
                      ),
                    ),
                  ),
                )
              : null,
          onTap: onTap,
        ),
      ],
    );
  }
}

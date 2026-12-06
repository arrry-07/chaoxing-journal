import 'package:flutter/material.dart';

import '../../app/journal.dart';
import '../../models/campus/campus_data.dart';
import '../../services/deadline_urgency_policy.dart';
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
    this.onTap,
  });

  final CampusEntry event;
  final DateTime now;
  final bool compact;
  final IconData icon;
  final String subtitle;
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
    final isExam = event.eventKind == CampusEventKind.exam ||
        (isMooc && event.details['类别'] == '测验');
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
        JournalGroupTile(
          title: event.title,
          icon: icon,
          subtitle: subtitle,
          onTap: onTap,
        ),
      ],
    );
  }
}

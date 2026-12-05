import 'package:flutter/material.dart';

import '../../app/journal.dart';
import 'journal_buttons.dart';
import 'journal_grouped_card.dart';

/// Shared paper-warm empty state foundation (`UI-060`, `UI-137`).
class JournalEmptyState extends StatelessWidget {
  const JournalEmptyState({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    this.actionLabel,
    this.onAction,
    this.secondaryLabel,
    this.onSecondary,
    this.actionKey,
    this.iconColor,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final String? actionLabel;
  final VoidCallback? onAction;
  final String? secondaryLabel;
  final VoidCallback? onSecondary;
  final Key? actionKey;
  final Color? iconColor;

  @override
  Widget build(BuildContext context) {
    final journal = Journal.of(context);
    return JournalGroupedCard(
      padding: const EdgeInsets.fromLTRB(20, 24, 20, 22),
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.center,
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(
                color: journal.parchment,
                shape: BoxShape.circle,
              ),
              child: Icon(
                icon,
                size: 24,
                color: iconColor ?? journal.accent,
              ),
            ),
            const SizedBox(height: 12),
            Text(
              title,
              textAlign: TextAlign.center,
              style: journal.section,
            ),
            if (subtitle != null && subtitle!.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(
                subtitle!,
                textAlign: TextAlign.center,
                style: journal.metadata,
              ),
            ],
            if (actionLabel != null && onAction != null) ...[
              const SizedBox(height: 16),
              JournalSecondaryButton(
                buttonKey: actionKey,
                label: actionLabel!,
                expanded: false,
                outlined: true,
                onPressed: onAction,
              ),
            ],
            if (secondaryLabel != null && onSecondary != null) ...[
              const SizedBox(height: 8),
              TextButton(
                onPressed: onSecondary,
                child: Text(secondaryLabel!),
              ),
            ],
          ],
        ),
      ],
    );
  }
}

import 'package:flutter/material.dart';

import '../../app/journal.dart';
import 'journal_grouped_card.dart';

/// Extensible campus-service or feature hub card (`UI-137`) pre-built for
/// Profile Slot A and Home Slot B campus extensions.
class JournalFeatureCard extends StatelessWidget {
  const JournalFeatureCard({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    this.badge,
    this.onTap,
    this.accentColor,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final String? badge;
  final VoidCallback? onTap;
  final Color? accentColor;

  @override
  Widget build(BuildContext context) {
    final journal = Journal.of(context);
    final effectiveAccent = accentColor ?? journal.accent;
    return JournalGroupedCard(
      children: [
        Semantics(
          button: onTap != null,
          label: subtitle == null ? title : '$title，$subtitle',
          child: InkWell(
            onTap: onTap,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 56),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(
                  JournalSpacing.lg,
                  13,
                  JournalSpacing.md,
                  13,
                ),
                child: Row(
                  children: [
                    Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        color: journal.sage,
                        borderRadius: JournalRadius.smBorder,
                        border: Border.all(
                          color: journal.sageBorder,
                          width: 0.7,
                        ),
                      ),
                      child: Icon(icon, size: 20, color: effectiveAccent),
                    ),
                    const SizedBox(width: JournalSpacing.md),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Wrap(
                            spacing: 6,
                            runSpacing: 4,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Text(title, style: journal.entryTitle),
                              if (badge != null && badge!.isNotEmpty)
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6,
                                    vertical: JournalSpacing.xxs,
                                  ),
                                  decoration: BoxDecoration(
                                    color: journal.parchment,
                                    borderRadius: JournalRadius.xsBorder,
                                  ),
                                  child: Text(badge!, style: journal.badge),
                                ),
                            ],
                          ),
                          if (subtitle != null && subtitle!.isNotEmpty) ...[
                            const SizedBox(height: JournalSpacing.xxs),
                            Text(subtitle!, style: journal.metadata),
                          ],
                        ],
                      ),
                    ),
                    if (onTap != null)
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
        ),
      ],
    );
  }
}

import 'package:flutter/material.dart';

import '../../app/journal.dart';

/// One-line course picker entry for the home filter sheet: "课程 全部课程 ▾".
///
/// The value sits right after the label; a selected course gets a clear
/// button at the end of the row.
class HomeCourseFilterRow extends StatelessWidget {
  const HomeCourseFilterRow({
    super.key,
    required this.value,
    required this.selected,
    required this.onTap,
    required this.onClear,
    this.tapKey,
  });

  final String value;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback onClear;
  final Key? tapKey;

  @override
  Widget build(BuildContext context) {
    final journal = Journal.of(context);
    final largeText = JournalLayout.isLargeText(context);
    return Material(
      color: journal.sheet,
      shape: RoundedRectangleBorder(
        borderRadius: JournalRadii.mdBorder,
        side: BorderSide(color: journal.cardBorder, width: 0.8),
      ),
      clipBehavior: Clip.antiAlias,
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              container: true,
              button: true,
              label: '课程：$value，点按选择',
              onTap: onTap,
              excludeSemantics: true,
              child: InkWell(
                key: tapKey,
                onTap: onTap,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 50),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: JournalSpacing.lg,
                      vertical: 10,
                    ),
                    child: Row(
                      children: [
                        Text('课程', style: journal.dayHeading),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Text(
                            value,
                            maxLines: largeText ? 2 : 1,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.end,
                            style: journal.time.copyWith(
                              color: selected ? journal.accent : journal.ink,
                              fontWeight: selected
                                  ? FontWeight.w600
                                  : FontWeight.w500,
                            ),
                          ),
                        ),
                        const SizedBox(width: JournalSpacing.xs),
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
          ),
          if (selected)
            IconButton(
              key: const ValueKey('home-course-filter-clear'),
              tooltip: '清除课程筛选',
              onPressed: onClear,
              icon: Icon(Icons.close_rounded, size: 19, color: journal.ink),
            ),
        ],
      ),
    );
  }
}

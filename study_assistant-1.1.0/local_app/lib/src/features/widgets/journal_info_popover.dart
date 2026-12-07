import 'package:flutter/material.dart';

import '../../app/journal.dart';
import 'journal_buttons.dart';
import 'journal_modal_sheet.dart';

class JournalInfoButton extends StatelessWidget {
  const JournalInfoButton({
    super.key,
    required this.title,
    required this.items,
    this.tooltip = '查看说明',
    this.alignTrailing = false,
  });

  final String title;
  final List<String> items;
  final String tooltip;
  final bool alignTrailing;

  @override
  Widget build(BuildContext context) {
    final journal = Journal.of(context);
    final icon = Icon(
      Icons.help_outline_rounded,
      size: 19,
      color: journal.muted,
    );
    void showInfo() =>
        showJournalInfoSheet(context, title: title, items: items);
    if (alignTrailing) {
      return JournalTrailingIconButton(
        tooltip: tooltip,
        icon: icon,
        onPressed: showInfo,
      );
    }
    return IconButton(
      tooltip: tooltip,
      visualDensity: VisualDensity.compact,
      constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
      icon: icon,
      onPressed: showInfo,
    );
  }
}

Future<void> showJournalInfoSheet(
  BuildContext context, {
  required String title,
  required List<String> items,
}) {
  return showJournalModalSheet<void>(
    context: context,
    backgroundColor: Colors.transparent,
    builder: (sheetContext) {
      final journal = Journal.of(sheetContext);
      return JournalModalSheetShell(
        title: title,
        body: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < items.length; i++) ...[
                if (i > 0) const SizedBox(height: JournalSpacing.sm),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: EdgeInsets.only(
                        top:
                            ((MediaQuery.textScalerOf(
                                      sheetContext,
                                    ).scale(13.5) *
                                    1.5) -
                                5.0) /
                            2.0,
                        right: 10,
                      ),
                      child: Container(
                        width: 5,
                        height: 5,
                        decoration: BoxDecoration(
                          color: journal.accent,
                          shape: BoxShape.circle,
                        ),
                      ),
                    ),
                    Expanded(
                      child: Text(
                        items[i],
                        style: journal.dayHeading.copyWith(
                          color: journal.ink,
                          height: 1.5,
                          fontWeight: FontWeight.w400,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
        footer: JournalPrimaryButton(
          label: '知道了',
          onPressed: () => Navigator.of(sheetContext).pop(),
        ),
      );
    },
  );
}

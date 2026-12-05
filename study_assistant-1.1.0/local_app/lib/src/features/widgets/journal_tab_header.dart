import 'package:flutter/material.dart';

import '../../app/journal.dart';

/// Unified top header foundation shared across primary tabs (`UI-008`, `UI-137`).
class JournalTabHeader extends StatelessWidget {
  const JournalTabHeader({
    super.key,
    required this.title,
    this.titleTrailing,
    this.actions = const <Widget>[],
    this.statusBanner,
    this.padding = const EdgeInsets.fromLTRB(16, 12, 16, 6),
  });

  final String title;
  final Widget? titleTrailing;
  final List<Widget> actions;
  final Widget? statusBanner;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final journal = Journal.of(context);
    return Padding(
      padding: padding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: Semantics(
                  header: true,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Flexible(
                        child: JournalTabTitleScale(
                          child: Text(
                            title,
                            style: journal.tabTitle,
                          ),
                        ),
                      ),
                      if (titleTrailing != null) ...[
                        const SizedBox(width: 6),
                        titleTrailing!,
                      ],
                    ],
                  ),
                ),
              ),
              if (actions.isNotEmpty) ...[
                const SizedBox(width: 4),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: actions,
                ),
              ],
            ],
          ),
          if (statusBanner != null) ...[
            const SizedBox(height: 6),
            statusBanner!,
          ],
        ],
      ),
    );
  }
}

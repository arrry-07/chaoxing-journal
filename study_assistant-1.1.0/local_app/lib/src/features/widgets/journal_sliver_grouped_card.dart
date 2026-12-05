import 'package:flutter/material.dart';

import '../../app/journal.dart';
import 'journal_grouped_card.dart';

class JournalSliverGroupedCard extends StatelessWidget {
  const JournalSliverGroupedCard({
    super.key,
    required this.itemCount,
    required this.itemBuilder,
    this.dividerIndent = 16.0,
    this.emphasized = false,
    this.findChildIndexCallback,
  });

  final int itemCount;
  final IndexedWidgetBuilder itemBuilder;
  final double dividerIndent;
  final bool emphasized;
  final ChildIndexGetter? findChildIndexCallback;

  @override
  Widget build(BuildContext context) {
    if (itemCount <= 0) {
      return const SliverToBoxAdapter(child: SizedBox.shrink());
    }
    final journal = Journal.of(context);
    final edge = BorderSide(
      color: emphasized ? journal.sageBorder : journal.cardBorder,
      width: 0.9,
    );
    const corner = Radius.circular(JournalRadius.lg);
    final findIndex = findChildIndexCallback;
    return DecoratedSliver(
      decoration: BoxDecoration(
        borderRadius: JournalRadius.lgBorder,
        boxShadow: JournalCardChrome.shadows(journal),
      ),
      sliver: SliverList.builder(
        itemCount: itemCount,
        findChildIndexCallback: findIndex == null
            ? null
            : (key) => key is ValueKey<Key> ? findIndex(key.value) : null,
        itemBuilder: (context, index) {
          final item = itemBuilder(context, index);
          final itemKey = item.key;
          final first = index == 0;
          final last = index == itemCount - 1;
          final radius = BorderRadius.vertical(
            top: first ? corner : Radius.zero,
            bottom: last ? corner : Radius.zero,
          );
          final body = CustomPaint(
            painter: emphasized
                ? _SliverEmphasisTintPainter(
                    startColor: journal.cardEmphasisTintStart,
                    endColor: journal.cardEmphasisTintEnd,
                  )
                : null,
            foregroundPainter: first
                ? JournalTopHighlightPainter(
                    highlightColor: journal.cardTopHighlight,
                    radius: JournalRadius.lg,
                  )
                : null,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (!first)
                  Divider(
                    height: 0.6,
                    thickness: 0.6,
                    indent: dividerIndent,
                    endIndent: 16,
                    color: journal.divider,
                  ),
                item,
              ],
            ),
          );
          return Material(
            // Keep the item's key for its subtree and pass it back to the
            // caller's index lookup when the sliver moves a row.
            key: itemKey == null ? null : ValueKey<Key>(itemKey),
            color: journal.sheet,
            shape: RoundedRectangleBorder(borderRadius: radius),
            clipBehavior: Clip.antiAlias,
            child: DecoratedBox(
              position: DecorationPosition.foreground,
              decoration: BoxDecoration(
                borderRadius: radius,
                border: Border(
                  top: first ? edge : BorderSide.none,
                  right: edge,
                  bottom: last ? edge : BorderSide.none,
                  left: edge,
                ),
              ),
              child: body,
            ),
          );
        },
      ),
    );
  }
}

class _SliverEmphasisTintPainter extends CustomPainter {
  const _SliverEmphasisTintPainter({
    required this.startColor,
    required this.endColor,
  });

  final Color startColor;
  final Color endColor;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final rect = Offset.zero & size;
    canvas.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [startColor, endColor],
        ).createShader(rect),
    );
  }

  @override
  bool shouldRepaint(covariant _SliverEmphasisTintPainter oldDelegate) =>
      oldDelegate.startColor != startColor || oldDelegate.endColor != endColor;
}

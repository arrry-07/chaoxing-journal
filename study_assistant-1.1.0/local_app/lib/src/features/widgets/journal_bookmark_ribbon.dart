import 'package:flutter/material.dart';

/// Edge-hugging bookmark accent bar (`Override 2` slim geometry:
/// `left: 2.0, width: 3.0, borderRadius: 1.5, top/bottom: compact ? 11.0 : 14.0`).
/// When [color] is `null` (far-future > 14d, unpinned unconfirmed, completed),
/// renders nothing (`SizedBox.shrink`).
class JournalBookmarkRibbon extends StatelessWidget {
  const JournalBookmarkRibbon({
    super.key,
    required this.color,
    this.compact = false,
    this.ribbonKey,
  });

  final Color? color;
  final bool compact;
  final Key? ribbonKey;

  @override
  Widget build(BuildContext context) {
    final effective = color;
    if (effective == null) return const SizedBox.shrink();
    final insetY = compact ? 11.0 : 14.0;
    return Positioned(
      left: 2.0,
      top: insetY,
      bottom: insetY,
      width: 3.0,
      child: DecoratedBox(
        key: ribbonKey,
        decoration: BoxDecoration(
          color: effective,
          borderRadius: BorderRadius.circular(1.5),
        ),
      ),
    );
  }
}

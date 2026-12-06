import 'package:flutter/material.dart';

/// Home ribbons meet the outer card clip. Calendar rows use an inset marker.
class JournalBookmarkRibbon extends StatelessWidget {
  const JournalBookmarkRibbon({
    super.key,
    required this.color,
    this.edgeToEdge = true,
    this.compact = false,
    this.ribbonKey,
  });

  final Color? color;
  final bool edgeToEdge;
  final bool compact;
  final Key? ribbonKey;

  @override
  Widget build(BuildContext context) {
    final effective = color;
    if (effective == null) return const SizedBox.shrink();
    final insetY = edgeToEdge ? 0.0 : (compact ? 11.0 : 14.0);
    return Positioned(
      left: edgeToEdge ? 0.0 : 2.0,
      top: insetY,
      bottom: insetY,
      width: edgeToEdge ? 2.8 : 3.0,
      child: DecoratedBox(
        key: ribbonKey,
        decoration: BoxDecoration(
          color: effective,
          borderRadius: edgeToEdge ? null : BorderRadius.circular(1.5),
        ),
      ),
    );
  }
}

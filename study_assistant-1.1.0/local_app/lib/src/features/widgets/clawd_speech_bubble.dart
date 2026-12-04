import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../app/journal.dart';
import '../../app/journal_motion.dart';
import '../../services/clawd_companion_controller.dart';

enum ClawdBubblePointerDirection { up, down, left }

/// Mutable holder updated during [CustomSingleChildLayout] positioning so
/// [_ClawdBubblePainter] receives the exact rendered pointer offset on the
/// same frame without triggering an extra build pass.
class ClawdBubblePointerAnchor {
  ClawdBubblePointerAnchor([this.offset]);
  double? offset;
}

class ClawdSpeechBubble extends StatelessWidget {
  const ClawdSpeechBubble({
    super.key,
    required this.message,
    required this.onTap,
    this.onOpenShortcuts,
    this.onShortcut,
    this.maxWidth = 220.0,
    this.maxBodyHeight,
    this.pointerDirection = ClawdBubblePointerDirection.up,
    this.pointerOffsetFromLeft,
    this.pointerOffsetFromRight,
    this.pointerOffsetFromTop,
    this.pointerAnchor,
    this.pointerAnchorVersion = 0,
    this.shortcutsAxis = Axis.vertical,
    this.allowShortcuts = true,
  });

  final ClawdSpeechMessage message;
  final VoidCallback onTap;
  final VoidCallback? onOpenShortcuts;
  final ValueChanged<ClawdBubbleActionKind>? onShortcut;
  final double maxWidth;
  final double? maxBodyHeight;
  final ClawdBubblePointerDirection pointerDirection;
  final double? pointerOffsetFromLeft;
  final double? pointerOffsetFromRight;
  final double? pointerOffsetFromTop;
  final ClawdBubblePointerAnchor? pointerAnchor;
  final int pointerAnchorVersion;
  final Axis shortcutsAxis;
  final bool allowShortcuts;

  static const double _pointerWidth = 11.0;
  static const double pointerHeight = 6.0;
  static const double _borderRadius = 11.0;
  static const double _borderWidth = 0.8;
  static const double minSlotWidth = 72.0;
  static const double minBodyHeight = 30.0;
  static const double shortcutRowHeight = 48.0;

  static const List<(ClawdBubbleActionKind, String)> shortcutItems = [
    (ClawdBubbleActionKind.openDailyPlan, '今日计划'),
    (ClawdBubbleActionKind.quickRefresh, '快速刷新'),
    (ClawdBubbleActionKind.quiet, '安静一会'),
  ];

  static (
    TextScaler,
    TextDirection,
    String?,
    double?,
    double?
  )? _cachedHorizShortcutsKey;
  static double? _cachedHorizShortcutsWidth;
  static (
    TextScaler,
    TextDirection,
    String?,
    double?,
    double?
  )? _cachedSingleLineKey;
  static double? _cachedSingleLineHeight;

  /// Cached single-line speech text height keyed by [TextScaler],
  /// [TextDirection], and typography metrics so scroll/animation frames do not
  /// re-run [TextPainter.layout].
  static double singleLineTextHeight(BuildContext context) {
    final journal = Journal.of(context);
    final style = journal.metadata.copyWith(
      fontSize: 12.5,
      height: 1.32,
      color: journal.ink,
    );
    final scaler = MediaQuery.textScalerOf(context);
    final direction = Directionality.of(context);
    final key = (
      scaler,
      direction,
      style.fontFamily,
      style.fontSize,
      style.height,
    );
    if (_cachedSingleLineKey == key && _cachedSingleLineHeight != null) {
      return _cachedSingleLineHeight!;
    }
    final painter = TextPainter(
      text: TextSpan(text: '汉', style: style),
      textScaler: scaler,
      textDirection: direction,
      maxLines: 1,
    )..layout();
    final height = painter.height;
    painter.dispose();
    _cachedSingleLineKey = key;
    _cachedSingleLineHeight = height;
    return height;
  }

  /// Minimum body height needed to render 2 lines of speech copy without clipping.
  static double minTwoLineBodyHeight(BuildContext context) =>
      singleLineTextHeight(context) * 2.0 + 8.0;

  /// Minimum body width required to display all 3 shortcut buttons side by side
  /// at [shortcutRowHeight] height with >= 48dp width and zero label truncation.
  /// Cached by [TextScaler], [TextDirection], and typography metrics.
  static double minHorizontalShortcutsWidth(BuildContext context) {
    final journal = Journal.of(context);
    final style = journal.metadata.copyWith(fontSize: 12.5);
    final scaler = MediaQuery.textScalerOf(context);
    final direction = Directionality.of(context);
    final key = (
      scaler,
      direction,
      style.fontFamily,
      style.fontSize,
      style.height,
    );
    if (_cachedHorizShortcutsKey == key && _cachedHorizShortcutsWidth != null) {
      return _cachedHorizShortcutsWidth!;
    }
    var widest = 0.0;
    for (final (_, label) in shortcutItems) {
      final painter = TextPainter(
        text: TextSpan(text: label, style: style),
        textScaler: scaler,
        textDirection: direction,
        maxLines: 1,
      )..layout();
      if (painter.width > widest) widest = painter.width;
      painter.dispose();
    }
    final perButton = math.max(48.0, widest.ceilToDouble() + 10.0);
    final width = perButton * shortcutItems.length + 2.0;
    _cachedHorizShortcutsKey = key;
    _cachedHorizShortcutsWidth = width;
    return width;
  }

  /// Computes the clamped pointer tip X within `[minCenter, max(minCenter, actualWidth - 14.0)]`.
  static double clampPointerCenterX({
    required double actualWidth,
    double? pointerOffsetFromLeft,
    double? pointerOffsetFromRight,
    double? dynamicOffset,
  }) {
    final double raw;
    if (dynamicOffset != null) {
      raw = dynamicOffset;
    } else if (pointerOffsetFromRight != null) {
      raw = actualWidth - pointerOffsetFromRight;
    } else {
      raw = pointerOffsetFromLeft ?? 24.0;
    }
    final minCenter = math.min(14.0, actualWidth * 0.5);
    final maxCenter = math.max(minCenter, actualWidth - 14.0);
    return raw.clamp(minCenter, maxCenter);
  }

  /// Computes the clamped pointer tip Y within `[minCenter, max(minCenter, actualHeight - 14.0)]`.
  static double clampPointerCenterY({
    required double actualHeight,
    double? pointerOffsetFromTop,
    double? dynamicOffset,
  }) {
    final raw = dynamicOffset ?? pointerOffsetFromTop ?? (actualHeight * 0.5);
    final minCenter = math.min(14.0, actualHeight * 0.5);
    final maxCenter = math.max(minCenter, actualHeight - 14.0);
    return raw.clamp(minCenter, maxCenter);
  }

  @override
  Widget build(BuildContext context) {
    final journal = Journal.of(context);
    final fillColor =
        Color.lerp(journal.sheetElevated, journal.parchment, 0.22)!;
    final borderColor = message.isTsundere
        ? Color.lerp(journal.ruleStrong, journal.berry, 0.42)!
        : message.action != null
            ? Color.lerp(journal.ruleStrong, journal.accent, 0.36)!
            : journal.ruleStrong;
    final pointsLeft = pointerDirection == ClawdBubblePointerDirection.left;
    final pointsUp = pointerDirection == ClawdBubblePointerDirection.up;
    final pointsDown = pointerDirection == ClawdBubblePointerDirection.down;
    final safeBodyWidth =
        math.max(36.0, pointsLeft ? maxWidth - pointerHeight : maxWidth);
    final rightAnchored = pointerOffsetFromRight != null;

    final speechStyle = journal.metadata.copyWith(
      fontSize: 12.5,
      height: 1.32,
      color: journal.ink,
    );
    final singleLineHeight = singleLineTextHeight(context);

    final boundedH = maxBodyHeight;
    double verticalPad = 6.0;
    if (boundedH != null && boundedH < singleLineHeight + 12.0) {
      verticalPad = math.max(0.0, (boundedH - singleLineHeight) * 0.5);
    } else if (boundedH != null &&
        boundedH >= singleLineHeight * 2.0 + 8.0 &&
        boundedH < singleLineHeight * 2.0 + 12.0) {
      verticalPad = 4.0;
    }
    final effectiveMaxLines = boundedH == null ||
            boundedH - verticalPad * 2.0 >= singleLineHeight * 2.0 - 0.5
        ? 2
        : 1;

    final actionHint = switch (message.action?.kind) {
      ClawdBubbleActionKind.openAssignment => '查看课业',
      ClawdBubbleActionKind.openDailyPlan => '打开今日计划',
      _ => null,
    };

    final minHorizShortcutsW = shortcutsAxis == Axis.horizontal
        ? minHorizontalShortcutsWidth(context)
        : 104.0;
    final requiredShortcutsHeight =
        shortcutsAxis == Axis.horizontal ? shortcutRowHeight : 144.0;
    final shortcutsFit = allowShortcuts &&
        safeBodyWidth >= minHorizShortcutsW - 0.1 &&
        (boundedH == null || boundedH >= requiredShortcutsHeight - 0.1);
    final offersShortcuts =
        message.offersShortcuts && onOpenShortcuts != null && shortcutsFit;
    final showShortcutsNow = message.showShortcuts && shortcutsFit;

    final desiredMinHeight =
        actionHint != null || offersShortcuts ? 48.0 : minBodyHeight;
    final effectiveMinHeight = boundedH == null
        ? desiredMinHeight
        : math.min(desiredMinHeight, boundedH);

    final speech = Semantics(
      button: true,
      liveRegion: true,
      label: '${message.text}，${actionHint ?? '点击收起'}',
      onTap: onTap,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            minHeight: effectiveMinHeight,
          ),
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: 10,
              vertical: verticalPad,
            ),
            child: Align(
              widthFactor: 1,
              heightFactor: 1,
              child: Text(
                actionHint == null ? message.text : '${message.text} ›',
                maxLines: effectiveMaxLines,
                overflow: TextOverflow.ellipsis,
                style: speechStyle,
              ),
            ),
          ),
        ),
      ),
    );

    Widget buildShortcuts() {
      if (shortcutsAxis == Axis.horizontal) {
        final shortcutTextStyle = journal.metadata.copyWith(fontSize: 12.5);
        final targetWidth = math.min(
          safeBodyWidth,
          math.max(minHorizShortcutsW, 220.0),
        );
        return ClipRRect(
          borderRadius: BorderRadius.circular(_borderRadius),
          child: SizedBox(
            width: targetWidth,
            height: shortcutRowHeight,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var i = 0; i < shortcutItems.length; i++) ...[
                  if (i > 0)
                    VerticalDivider(
                      width: 0.8,
                      thickness: 0.8,
                      indent: 8,
                      endIndent: 8,
                      color: journal.rule,
                    ),
                  Expanded(
                    child: TextButton(
                      style: TextButton.styleFrom(
                        foregroundColor: journal.ink,
                        minimumSize: const Size(48, 48),
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        shape: const RoundedRectangleBorder(),
                        textStyle: shortcutTextStyle,
                      ),
                      onPressed: onShortcut == null
                          ? null
                          : () => onShortcut!(shortcutItems[i].$1),
                      child: Text(
                        shortcutItems[i].$2,
                        maxLines: 1,
                        softWrap: false,
                        overflow: TextOverflow.clip,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        );
      }
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (kind, label) in shortcutItems)
            TextButton(
              style: TextButton.styleFrom(
                foregroundColor: journal.ink,
                minimumSize: const Size(48, 48),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                textStyle: journal.metadata,
              ),
              onPressed: onShortcut == null ? null : () => onShortcut!(kind),
              child: Text(label),
            ),
        ],
      );
    }

    final composed = CustomPaint(
      painter: _ClawdBubblePainter(
        fillColor: fillColor,
        borderColor: borderColor,
        shadowColor: journal.cardShadowContact,
        borderWidth: _borderWidth,
        borderRadius: _borderRadius,
        pointerWidth: _pointerWidth,
        pointerHeight: pointerHeight,
        pointerDirection: pointerDirection,
        pointerOffsetFromLeft: pointerOffsetFromLeft,
        pointerOffsetFromRight: pointerOffsetFromRight,
        pointerOffsetFromTop: pointerOffsetFromTop,
        pointerAnchor: pointerAnchor,
        layoutVersion: pointerAnchorVersion,
      ),
      child: Padding(
        padding: EdgeInsets.only(
          left: pointsLeft ? pointerHeight : 0.0,
          top: pointsUp ? pointerHeight : 0.0,
          bottom: pointsDown ? pointerHeight : 0.0,
        ),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            minWidth: math.min(36.0, safeBodyWidth),
            maxWidth: safeBodyWidth,
            maxHeight: boundedH ?? double.infinity,
          ),
          child: showShortcutsNow
              ? buildShortcuts()
              : offersShortcuts
                  ? Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Flexible(child: speech),
                        IconButton(
                          tooltip: '像素伙伴快捷操作',
                          onPressed: onOpenShortcuts,
                          icon: Icon(Icons.more_horiz_rounded,
                              size: 18, color: journal.ink),
                        ),
                      ],
                    )
                  : speech,
        ),
      ),
    );

    final duration = JournalMotion.duration(
      context,
      const Duration(milliseconds: 140),
    );
    if (duration == Duration.zero) {
      return composed;
    }
    final scaleAlignment = switch (pointerDirection) {
      ClawdBubblePointerDirection.left => Alignment.centerLeft,
      ClawdBubblePointerDirection.up =>
        rightAnchored ? Alignment.topRight : Alignment.topLeft,
      ClawdBubblePointerDirection.down =>
        rightAnchored ? Alignment.bottomRight : Alignment.bottomLeft,
    };
    return TweenAnimationBuilder<double>(
      key: ValueKey<int>(message.id),
      tween: Tween<double>(begin: 0.92, end: 1.0),
      duration: duration,
      curve: JournalMotion.easeOut,
      builder: (context, scale, child) => Transform.scale(
        scale: scale,
        alignment: scaleAlignment,
        child: Opacity(
          opacity: ((scale - 0.92) / 0.08).clamp(0.0, 1.0),
          child: child,
        ),
      ),
      child: composed,
    );
  }
}

/// Positions [ClawdSpeechBubble] centered around [anchorX] (or vertically
/// centered around [anchorY] when [pointerDirection] is [ClawdBubblePointerDirection.left])
/// using its actual measured size while clamping strictly inside the safe slot,
/// and passes the exact pointer offset directly to the bubble painter.
class ClawdAnchoredSpeechBubble extends StatelessWidget {
  const ClawdAnchoredSpeechBubble({
    super.key,
    required this.message,
    required this.onTap,
    this.onOpenShortcuts,
    this.onShortcut,
    required this.anchorX,
    required this.top,
    required this.minLeft,
    required this.safeRight,
    this.maxWidth = 210.0,
    this.maxHeight,
    this.anchorY,
    this.minTop,
    this.maxBottom,
    this.pointerDirection = ClawdBubblePointerDirection.up,
    this.shortcutsAxis = Axis.vertical,
    this.allowShortcuts = true,
    this.bubbleKey,
  });

  final ClawdSpeechMessage message;
  final VoidCallback onTap;
  final VoidCallback? onOpenShortcuts;
  final ValueChanged<ClawdBubbleActionKind>? onShortcut;
  final double anchorX;
  final double top;
  final double minLeft;
  final double safeRight;
  final double maxWidth;
  final double? maxHeight;
  final double? anchorY;
  final double? minTop;
  final double? maxBottom;
  final ClawdBubblePointerDirection pointerDirection;
  final Axis shortcutsAxis;
  final bool allowShortcuts;
  final Key? bubbleKey;

  @override
  Widget build(BuildContext context) {
    final availableWidth = math.max(36.0, safeRight - minLeft);
    final effectiveMaxWidth = math.min(maxWidth, availableWidth);
    final double? effectiveMaxBodyHeight;
    if (pointerDirection == ClawdBubblePointerDirection.left) {
      final boundH = (minTop != null && maxBottom != null)
          ? math.max(0.0, maxBottom! - minTop!)
          : null;
      effectiveMaxBodyHeight = maxHeight == null
          ? boundH
          : (boundH == null ? maxHeight : math.min(maxHeight!, boundH));
    } else {
      effectiveMaxBodyHeight = maxHeight == null
          ? null
          : math.max(0.0, maxHeight! - ClawdSpeechBubble.pointerHeight);
    }
    final pointerTarget = ClawdBubblePointerAnchor();
    return CustomSingleChildLayout(
      delegate: _ClawdAnchoredBubbleLayoutDelegate(
        anchorX: anchorX,
        top: top,
        minLeft: minLeft,
        safeRight: safeRight,
        maxWidth: effectiveMaxWidth,
        maxHeight: maxHeight,
        anchorY: anchorY,
        minTop: minTop,
        maxBottom: maxBottom,
        pointerDirection: pointerDirection,
        pointerTarget: pointerTarget,
      ),
      child: ClawdSpeechBubble(
        key: bubbleKey,
        message: message,
        maxWidth: effectiveMaxWidth,
        maxBodyHeight: effectiveMaxBodyHeight,
        pointerDirection: pointerDirection,
        pointerAnchor: pointerTarget,
        pointerAnchorVersion: Object.hash(
          message.id,
          pointerDirection,
          anchorX.round(),
          anchorY?.round(),
          minLeft.round(),
          safeRight.round(),
          minTop?.round(),
          maxBottom?.round(),
          effectiveMaxWidth.round(),
          maxHeight?.round(),
        ),
        shortcutsAxis: shortcutsAxis,
        allowShortcuts: allowShortcuts,
        onTap: onTap,
        onOpenShortcuts: onOpenShortcuts,
        onShortcut: onShortcut,
      ),
    );
  }
}

class _ClawdAnchoredBubbleLayoutDelegate extends SingleChildLayoutDelegate {
  const _ClawdAnchoredBubbleLayoutDelegate({
    required this.anchorX,
    required this.top,
    required this.minLeft,
    required this.safeRight,
    required this.maxWidth,
    required this.pointerTarget,
    this.maxHeight,
    this.anchorY,
    this.minTop,
    this.maxBottom,
    this.pointerDirection = ClawdBubblePointerDirection.up,
  });

  final double anchorX;
  final double top;
  final double minLeft;
  final double safeRight;
  final double maxWidth;
  final double? maxHeight;
  final double? anchorY;
  final double? minTop;
  final double? maxBottom;
  final ClawdBubblePointerDirection pointerDirection;
  final ClawdBubblePointerAnchor pointerTarget;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    if (pointerDirection == ClawdBubblePointerDirection.left) {
      final boundTop = minTop ?? top;
      final boundBottom = maxBottom ??
          (constraints.hasBoundedHeight
              ? constraints.maxHeight
              : double.infinity);
      final availH = boundBottom.isFinite
          ? math.max(0.0, boundBottom - boundTop)
          : double.infinity;
      final effectiveMaxH =
          maxHeight == null ? availH : math.min(maxHeight!, availH);
      return BoxConstraints(
        maxWidth: maxWidth,
        maxHeight: effectiveMaxH,
      );
    }
    final availH = constraints.hasBoundedHeight
        ? math.max(0.0, constraints.maxHeight - top)
        : double.infinity;
    final effectiveMaxH =
        maxHeight == null ? availH : math.min(maxHeight!, availH);
    return BoxConstraints(
      maxWidth: maxWidth,
      maxHeight: effectiveMaxH,
    );
  }

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    if (pointerDirection == ClawdBubblePointerDirection.left) {
      final boundTop = minTop ?? 0.0;
      final boundBottom = maxBottom ?? size.height;
      final maxTop = math.max(boundTop, boundBottom - childSize.height);
      final targetY = anchorY ?? (boundTop + childSize.height * 0.5);
      final bubbleTop =
          (targetY - childSize.height * 0.5).clamp(boundTop, maxTop).toDouble();
      pointerTarget.offset = targetY - bubbleTop;
      return Offset(minLeft, bubbleTop);
    }
    final maxLeft = math.max(minLeft, safeRight - childSize.width);
    final bubbleLeft =
        (anchorX - childSize.width * 0.5).clamp(minLeft, maxLeft).toDouble();
    pointerTarget.offset = anchorX - bubbleLeft;
    return Offset(bubbleLeft, top);
  }

  @override
  bool shouldRelayout(_ClawdAnchoredBubbleLayoutDelegate oldDelegate) =>
      oldDelegate.anchorX != anchorX ||
      oldDelegate.top != top ||
      oldDelegate.minLeft != minLeft ||
      oldDelegate.safeRight != safeRight ||
      oldDelegate.maxWidth != maxWidth ||
      oldDelegate.maxHeight != maxHeight ||
      oldDelegate.anchorY != anchorY ||
      oldDelegate.minTop != minTop ||
      oldDelegate.maxBottom != maxBottom ||
      oldDelegate.pointerDirection != pointerDirection ||
      oldDelegate.pointerTarget != pointerTarget;
}

class _ClawdBubblePainter extends CustomPainter {
  const _ClawdBubblePainter({
    required this.fillColor,
    required this.borderColor,
    required this.shadowColor,
    required this.borderWidth,
    required this.borderRadius,
    required this.pointerWidth,
    required this.pointerHeight,
    required this.pointerDirection,
    required this.pointerOffsetFromLeft,
    required this.pointerOffsetFromRight,
    required this.pointerOffsetFromTop,
    required this.pointerAnchor,
    required this.layoutVersion,
  });

  final Color fillColor;
  final Color borderColor;
  final Color shadowColor;
  final double borderWidth;
  final double borderRadius;
  final double pointerWidth;
  final double pointerHeight;
  final ClawdBubblePointerDirection pointerDirection;
  final double? pointerOffsetFromLeft;
  final double? pointerOffsetFromRight;
  final double? pointerOffsetFromTop;
  final ClawdBubblePointerAnchor? pointerAnchor;
  final int layoutVersion;

  double resolvedPointerCenterX(double actualWidth) =>
      ClawdSpeechBubble.clampPointerCenterX(
        actualWidth: actualWidth,
        pointerOffsetFromLeft: pointerOffsetFromLeft,
        pointerOffsetFromRight: pointerOffsetFromRight,
        dynamicOffset: pointerAnchor?.offset,
      );

  double resolvedPointerCenterY(double actualHeight) =>
      ClawdSpeechBubble.clampPointerCenterY(
        actualHeight: actualHeight,
        pointerOffsetFromTop: pointerOffsetFromTop,
        dynamicOffset: pointerAnchor?.offset,
      );

  @override
  bool? hitTest(Offset position) => false;

  @override
  void paint(Canvas canvas, Size size) {
    final pointsLeft = pointerDirection == ClawdBubblePointerDirection.left;
    final pointsUp = pointerDirection == ClawdBubblePointerDirection.up;
    if (pointsLeft) {
      if (size.width <= pointerHeight || size.height <= 0) return;
    } else {
      if (size.width <= 0 || size.height <= pointerHeight) return;
    }
    final halfStroke = borderWidth * 0.5;
    final pillRect = switch (pointerDirection) {
      ClawdBubblePointerDirection.up => Rect.fromLTRB(
          halfStroke,
          pointerHeight,
          size.width - halfStroke,
          size.height - halfStroke,
        ),
      ClawdBubblePointerDirection.down => Rect.fromLTRB(
          halfStroke,
          halfStroke,
          size.width - halfStroke,
          size.height - pointerHeight,
        ),
      ClawdBubblePointerDirection.left => Rect.fromLTRB(
          pointerHeight,
          halfStroke,
          size.width - halfStroke,
          size.height - halfStroke,
        ),
    };
    final r = math.min(
      borderRadius,
      math.min(pillRect.width * 0.5, pillRect.height * 0.5),
    );
    final pillPath = Path()
      ..addRRect(RRect.fromRectAndRadius(pillRect, Radius.circular(r)));

    final halfPtr = pointerWidth * 0.5;
    final pointerPath = Path();
    if (pointsLeft) {
      final cy = resolvedPointerCenterY(size.height);
      final baseX = pointerHeight + 1.0;
      pointerPath
        ..moveTo(baseX, cy - halfPtr)
        ..lineTo(halfStroke, cy)
        ..lineTo(baseX, cy + halfPtr)
        ..close();
    } else if (pointsUp) {
      final cx = resolvedPointerCenterX(size.width);
      final baseY = pointerHeight + 1.0;
      pointerPath
        ..moveTo(cx - halfPtr, baseY)
        ..lineTo(cx, halfStroke)
        ..lineTo(cx + halfPtr, baseY)
        ..close();
    } else {
      final cx = resolvedPointerCenterX(size.width);
      final baseY = pillRect.bottom - 1.0;
      pointerPath
        ..moveTo(cx - halfPtr, baseY)
        ..lineTo(cx, size.height - halfStroke)
        ..lineTo(cx + halfPtr, baseY)
        ..close();
    }

    final unifiedPath =
        Path.combine(PathOperation.union, pillPath, pointerPath);

    canvas.drawPath(
      unifiedPath.shift(const Offset(0, 2)),
      Paint()
        ..color = shadowColor
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3.0),
    );
    canvas.drawPath(unifiedPath, Paint()..color = fillColor);
    canvas.drawPath(
      unifiedPath,
      Paint()
        ..color = borderColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = borderWidth
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(_ClawdBubblePainter oldDelegate) =>
      oldDelegate.fillColor != fillColor ||
      oldDelegate.borderColor != borderColor ||
      oldDelegate.shadowColor != shadowColor ||
      oldDelegate.borderWidth != borderWidth ||
      oldDelegate.borderRadius != borderRadius ||
      oldDelegate.pointerWidth != pointerWidth ||
      oldDelegate.pointerHeight != pointerHeight ||
      oldDelegate.pointerDirection != pointerDirection ||
      oldDelegate.pointerOffsetFromLeft != pointerOffsetFromLeft ||
      oldDelegate.pointerOffsetFromRight != pointerOffsetFromRight ||
      oldDelegate.pointerOffsetFromTop != pointerOffsetFromTop ||
      oldDelegate.layoutVersion != layoutVersion ||
      oldDelegate.pointerAnchor?.offset != pointerAnchor?.offset;
}

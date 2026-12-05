import 'package:flutter/material.dart';

import '../../app/journal.dart';
import '../../app/journal_motion.dart';

/// Reusable tactile surface providing M3 Expressive subtle corner-radius
/// morphing on press plus focus ring support (`UI-131`, `UI-134`, `UI-137`).
class JournalTactileSurface extends StatefulWidget {
  const JournalTactileSurface({
    super.key,
    required this.child,
    this.onTap,
    this.onLongPress,
    this.borderRadius = JournalRadius.md,
    this.pressedBorderRadius = JournalRadius.sm,
    this.backgroundColor,
    this.borderSide,
    this.padding = EdgeInsets.zero,
    this.semanticLabel,
    this.selected,
  });

  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final double borderRadius;
  final double pressedBorderRadius;
  final Color? backgroundColor;
  final BorderSide? borderSide;
  final EdgeInsetsGeometry padding;
  final String? semanticLabel;
  final bool? selected;

  @override
  State<JournalTactileSurface> createState() => _JournalTactileSurfaceState();
}

class _JournalTactileSurfaceState extends State<JournalTactileSurface> {
  bool _pressed = false;
  bool _focused = false;

  void _setPressed(bool next) {
    if (_pressed != next && mounted) {
      setState(() => _pressed = next);
    }
  }

  @override
  Widget build(BuildContext context) {
    final journal = Journal.of(context);
    final reduced = JournalMotion.isReducedMotion(context);
    final enabled = widget.onTap != null || widget.onLongPress != null;
    final activeRadius = (!reduced && _pressed && enabled)
        ? widget.pressedBorderRadius
        : widget.borderRadius;
    final radius = BorderRadius.circular(activeRadius);
    final side = _focused
        ? BorderSide(color: journal.accent, width: 2.0)
        : (widget.borderSide ?? BorderSide.none);
    final isPressedActive = _pressed && enabled;
    final pressOffset = (!reduced && isPressedActive) ? 1.5 : 0.0;

    Widget content = AnimatedContainer(
      duration: JournalMotion.duration(
        context,
        const Duration(milliseconds: 110),
      ),
      curve: JournalMotion.easeOut,
      transform: Matrix4.translationValues(0, pressOffset, 0),
      decoration: BoxDecoration(
        color: isPressedActive && reduced
            ? Color.alphaBlend(
                journal.stateLayerPressed,
                widget.backgroundColor ?? journal.sheet,
              )
            : (widget.backgroundColor ?? Colors.transparent),
        borderRadius: radius,
        border: side == BorderSide.none ? null : Border.fromBorderSide(side),
        boxShadow: _focused
            ? [
                BoxShadow(
                  color: journal.focusRing,
                  blurRadius: 6,
                  spreadRadius: 1.5,
                ),
              ]
            : (widget.backgroundColor != null && !isPressedActive
                ? [
                    BoxShadow(
                      color: journal.cardShadowContact,
                      offset: const Offset(0, 2),
                      blurRadius: 0,
                    ),
                  ]
                : null),
      ),
      child: Material(
        type: MaterialType.transparency,
        shape: RoundedRectangleBorder(borderRadius: radius),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: widget.onTap,
          onLongPress: widget.onLongPress,
          onHighlightChanged: _setPressed,
          onFocusChange: (focused) {
            if (_focused != focused && mounted) {
              setState(() => _focused = focused);
            }
          },
          splashColor: journal.stateLayerPressed,
          highlightColor: journal.stateLayerPressed,
          focusColor: journal.focusRing,
          child: Padding(
            padding: widget.padding,
            child: widget.child,
          ),
        ),
      ),
    );

    if (widget.semanticLabel != null || widget.selected != null) {
      content = Semantics(
        button: enabled,
        selected: widget.selected,
        label: widget.semanticLabel,
        child: content,
      );
    }
    return content;
  }
}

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
        ? BorderSide(color: journal.accent, width: 1.6)
        : (widget.borderSide ?? BorderSide.none);

    Widget content = AnimatedContainer(
      duration: JournalMotion.duration(
        context,
        const Duration(milliseconds: 110),
      ),
      curve: JournalMotion.easeOut,
      decoration: BoxDecoration(
        color: widget.backgroundColor ?? Colors.transparent,
        borderRadius: radius,
        border: side == BorderSide.none ? null : Border.fromBorderSide(side),
        boxShadow: _focused
            ? [
                BoxShadow(
                  color: journal.focusRing,
                  blurRadius: 6,
                  spreadRadius: 1,
                ),
              ]
            : null,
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

import 'package:flutter/material.dart';

import '../../app/journal.dart';
import '../../app/journal_motion.dart';

/// Keeps the tap target at 48dp while placing the glyph at the row's end.
class JournalTrailingIconButton extends StatelessWidget {
  const JournalTrailingIconButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
  });

  final Widget icon;
  final String tooltip;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: 48,
    child: IconButton(
      tooltip: tooltip,
      icon: icon,
      onPressed: onPressed,
      padding: EdgeInsets.zero,
      alignment: AlignmentDirectional.centerEnd,
      visualDensity: VisualDensity.standard,
      style: IconButton.styleFrom(
        padding: EdgeInsets.zero,
        alignment: AlignmentDirectional.centerEnd,
      ),
    ),
  );
}

class JournalPrimaryButton extends StatelessWidget {
  const JournalPrimaryButton({
    super.key,
    this.buttonKey,
    required this.label,
    required this.onPressed,
    this.icon,
    this.loading = false,
    this.destructive = false,
    this.expanded = true,
    this.height = 48.0,
    this.padding,
    this.singleLineLabel = false,
    this.backgroundColor,
    this.foregroundColor,
  });

  final Key? buttonKey;
  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final bool loading;
  final bool destructive;
  final bool expanded;
  final double height;
  final EdgeInsetsGeometry? padding;
  final bool singleLineLabel;
  final Color? backgroundColor;
  final Color? foregroundColor;

  @override
  Widget build(BuildContext context) {
    final journal = Journal.of(context);
    final enabled = onPressed != null && !loading;
    final bg =
        backgroundColor ?? (destructive ? journal.berry : journal.primaryFill);
    final fg = foregroundColor ?? journal.onPrimaryFill;
    final disabledBg = journal.parchment.withValues(
      alpha: journal.isDark ? 0.45 : 0.55,
    );
    final disabledFg = journal.subtle.withValues(alpha: 0.48);

    final labelText = Text(
      label,
      maxLines: singleLineLabel ? 1 : null,
      softWrap: !singleLineLabel,
      style: journal.compactSection.copyWith(
        color: enabled ? fg : disabledFg,
        fontWeight: FontWeight.w600,
      ),
    );
    final child = loading
        ? SizedBox.square(
            dimension: 18,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: enabled ? fg : journal.muted,
            ),
          )
        : (singleLineLabel
              ? FittedBox(fit: BoxFit.scaleDown, child: labelText)
              : labelText);

    final style =
        FilledButton.styleFrom(
          minimumSize: Size(expanded ? double.infinity : 0, height),
          padding:
              padding ??
              const EdgeInsets.symmetric(
                horizontal: 18,
                vertical: JournalSpacing.md,
              ),
          backgroundColor: bg,
          foregroundColor: fg,
          disabledBackgroundColor: disabledBg,
          disabledForegroundColor: disabledFg,
          elevation: 0,
          shape: const RoundedRectangleBorder(
            borderRadius: JournalRadius.mdBorder,
          ),
        ).copyWith(
          side: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.disabled)
                ? BorderSide(color: journal.rule, width: 0.8)
                : BorderSide.none,
          ),
        );

    final Widget button = icon != null && !loading
        ? FilledButton.icon(
            key: buttonKey,
            onPressed: enabled ? onPressed : null,
            style: style,
            icon: Icon(icon, size: 18),
            label: child,
          )
        : FilledButton(
            key: buttonKey,
            onPressed: enabled ? onPressed : null,
            style: style,
            child: child,
          );

    final Widget result = JournalPressableScale(
      enabled: enabled,
      pressScale: 0.98,
      child: button,
    );
    if (!loading) return result;
    return Semantics(
      button: true,
      enabled: false,
      label: '$label，处理中',
      excludeSemantics: true,
      child: result,
    );
  }
}

class JournalSecondaryButton extends StatelessWidget {
  const JournalSecondaryButton({
    super.key,
    this.buttonKey,
    required this.label,
    required this.onPressed,
    this.icon,
    this.loading = false,
    this.expanded = true,
    this.height = 48.0,
    this.outlined = false,
    this.padding,
    this.singleLineLabel = false,
    this.foregroundColor,
    this.borderColor,
  });

  final Key? buttonKey;
  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final bool loading;
  final bool expanded;
  final double height;
  final bool outlined;
  final EdgeInsetsGeometry? padding;
  final bool singleLineLabel;
  final Color? foregroundColor;
  final Color? borderColor;

  @override
  Widget build(BuildContext context) {
    final journal = Journal.of(context);
    final enabled = onPressed != null && !loading;
    final disabledBg = outlined
        ? Colors.transparent
        : journal.parchment.withValues(alpha: journal.isDark ? 0.45 : 0.55);
    final disabledFg = journal.subtle.withValues(alpha: 0.48);
    final style =
        OutlinedButton.styleFrom(
          minimumSize: Size(expanded ? double.infinity : 0, height),
          padding:
              padding ??
              const EdgeInsets.symmetric(
                horizontal: JournalSpacing.lg,
                vertical: 10,
              ),
          backgroundColor: outlined ? Colors.transparent : journal.parchment,
          foregroundColor: foregroundColor ?? journal.ink,
          disabledBackgroundColor: disabledBg,
          disabledForegroundColor: disabledFg,
          shape: const RoundedRectangleBorder(
            borderRadius: JournalRadius.mdBorder,
          ),
          textStyle: journal.body.copyWith(fontWeight: FontWeight.w500),
        ).copyWith(
          side: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.disabled)) {
              return BorderSide(color: journal.rule, width: 0.8);
            }
            return outlined
                ? BorderSide(
                    color: borderColor ?? journal.controlBorder,
                    width: 1.0,
                  )
                : BorderSide.none;
          }),
        );

    final rawText = Text(
      label,
      maxLines: singleLineLabel ? 1 : null,
      softWrap: !singleLineLabel,
    );
    final labelWidget = loading
        ? SizedBox.square(
            dimension: 18,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: foregroundColor ?? journal.muted,
            ),
          )
        : (singleLineLabel
              ? FittedBox(fit: BoxFit.scaleDown, child: rawText)
              : rawText);

    final Widget button = icon != null && !loading
        ? OutlinedButton.icon(
            key: buttonKey,
            onPressed: enabled ? onPressed : null,
            style: style,
            icon: Icon(icon, size: 17),
            label: labelWidget,
          )
        : OutlinedButton(
            key: buttonKey,
            onPressed: enabled ? onPressed : null,
            style: style,
            child: labelWidget,
          );

    final Widget result = JournalPressableScale(
      enabled: enabled,
      pressScale: 0.97,
      child: button,
    );
    if (!loading) return result;
    return Semantics(
      button: true,
      enabled: false,
      label: '$label，处理中',
      excludeSemantics: true,
      child: result,
    );
  }
}

class JournalPillButton extends StatelessWidget {
  const JournalPillButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.active = false,
    this.trailingIcon,
    this.textKey,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final bool active;
  final IconData? trailingIcon;
  final Key? textKey;

  @override
  Widget build(BuildContext context) {
    final journal = Journal.of(context);
    final bg = active ? journal.sage : journal.parchment;
    final fg = active && !journal.isDark
        ? journal.ink
        : active
        ? journal.accent
        : journal.ink;
    final border = active
        ? Border.all(color: journal.sageBorder, width: 0.9)
        : Border.all(color: Colors.transparent, width: 0.9);

    return Semantics(
      button: true,
      selected: active,
      container: true,
      child: JournalPressableScale(
        enabled: onPressed != null,
        pressScale: 0.97,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: onPressed,
            borderRadius: JournalRadius.fullBorder,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
              child: Center(
                widthFactor: 1.0,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: bg,
                    borderRadius: JournalRadius.fullBorder,
                    border: Border.all(
                      color: active
                          ? border.top.color
                          : journal.controlBorderOnWell,
                      width: 0.9,
                    ),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 13,
                      vertical: JournalSpacing.sm,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (icon != null) ...[
                          Icon(
                            icon,
                            size: 16,
                            color: active ? journal.accent : journal.muted,
                          ),
                          const SizedBox(width: 6),
                        ],
                        Flexible(
                          child: Text(
                            label,
                            key: textKey,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: journal.pillLabel.copyWith(color: fg),
                          ),
                        ),
                        if (trailingIcon != null) ...[
                          const SizedBox(width: JournalSpacing.xs),
                          Icon(trailingIcon, size: 16, color: journal.muted),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class JournalPressableScale extends StatefulWidget {
  const JournalPressableScale({
    super.key,
    this.enabled = true,
    this.pressScale = 0.96,
    required this.child,
  });

  final bool enabled;
  final double pressScale;
  final Widget child;

  @override
  State<JournalPressableScale> createState() => _JournalPressableScaleState();
}

class _JournalPressableScaleState extends State<JournalPressableScale>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  bool _pressed = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController.unbounded(vsync: this, value: 1.0);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (JournalMotion.isReducedMotion(context)) {
      if (_controller.isAnimating || _controller.value != 1.0) {
        _controller.stop();
        _controller.value = 1.0;
      }
    }
  }

  @override
  void didUpdateWidget(covariant JournalPressableScale oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.enabled && !widget.enabled) {
      if (_pressed) {
        setState(() => _pressed = false);
      }
      _controller.stop();
      _controller.value = 1.0;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _handlePointerDown(PointerDownEvent _) {
    if (!widget.enabled) return;
    final reduced = JournalMotion.isReducedMotion(context);
    if (!_pressed) {
      if (reduced) {
        setState(() => _pressed = true);
      } else {
        _pressed = true;
      }
    }
    if (reduced) {
      _controller.stop();
      _controller.value = 1.0;
      return;
    }
    _controller.animateWith(
      JournalMotion.springFor(
        JournalMotion.effectsDefault,
        start: _controller.value,
        end: widget.pressScale,
        velocity: _controller.velocity,
      ),
    );
  }

  void _release() {
    if (!_pressed && !_controller.isAnimating && _controller.value == 1.0) {
      return;
    }
    final reduced = JournalMotion.isReducedMotion(context);
    if (_pressed) {
      if (reduced) {
        setState(() => _pressed = false);
      } else {
        _pressed = false;
      }
    }
    if (reduced) {
      _controller.stop();
      _controller.value = 1.0;
      return;
    }
    _controller.animateWith(
      JournalMotion.springFor(
        JournalMotion.pressSpring,
        start: _controller.value,
        end: 1.0,
        velocity: _controller.velocity,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final reduced = JournalMotion.isReducedMotion(context);
    final journal = Journal.of(context);
    final scaleSpan = (1.0 - widget.pressScale).abs();
    return Listener(
      onPointerDown: widget.enabled ? _handlePointerDown : null,
      onPointerUp: (_) => _release(),
      onPointerCancel: (_) => _release(),
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, child) {
          final currentScale = reduced ? 1.0 : _controller.value;
          final pressProgress = (!reduced && scaleSpan > 1e-4)
              ? ((1.0 - currentScale) / scaleSpan).clamp(0.0, 1.25)
              : 0.0;
          return Transform(
            alignment: Alignment.center,
            transform: Matrix4.identity()
              ..translateByDouble(
                0.0,
                reduced ? 0.0 : 1.8 * pressProgress,
                0.0,
                1.0,
              )
              ..scaleByDouble(currentScale, currentScale, 1.0, 1.0),
            child: DecoratedBox(
              position: DecorationPosition.foreground,
              decoration: reduced && _pressed && widget.enabled
                  ? BoxDecoration(
                      color: journal.stateLayerPressed,
                      borderRadius: JournalRadius.mdBorder,
                    )
                  : const BoxDecoration(),
              child: child,
            ),
          );
        },
        child: widget.child,
      ),
    );
  }
}

class JournalMicroBounce extends StatefulWidget {
  const JournalMicroBounce({
    super.key,
    required this.pulse,
    this.peakScale = 1.04,
    required this.child,
  });

  final int pulse;
  final double peakScale;
  final Widget child;

  @override
  State<JournalMicroBounce> createState() => _JournalMicroBounceState();
}

class _JournalMicroBounceState extends State<JournalMicroBounce>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController.unbounded(vsync: this, value: 1.0);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (JournalMotion.isReducedMotion(context) &&
        (_controller.isAnimating || _controller.value != 1.0)) {
      _controller.stop();
      _controller.value = 1.0;
    }
  }

  @override
  void didUpdateWidget(covariant JournalMicroBounce oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (JournalMotion.isReducedMotion(context)) {
      if (_controller.isAnimating || _controller.value != 1.0) {
        _controller.stop();
        _controller.value = 1.0;
      }
      return;
    }
    if (widget.pulse > oldWidget.pulse && widget.peakScale > 1.0) {
      final delta = (widget.peakScale - 1.0).clamp(0.0, 0.25);
      // For popSpring (m=1, k=500, c=28), peak occurs at t~0.0513s with
      // displacement/velocity = 0.02181.
      final impulseVelocity = delta * 45.85;
      _controller.animateWith(
        JournalMotion.springFor(
          JournalMotion.popSpring,
          start: _controller.value,
          end: 1.0,
          velocity: (_controller.velocity + impulseVelocity).clamp(-6.0, 6.0),
        ),
      );
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduced = JournalMotion.isReducedMotion(context);
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, child) => Transform.scale(
        scale: reduced ? 1.0 : _controller.value,
        child: child,
      ),
      child: widget.child,
    );
  }
}

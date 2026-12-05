import 'package:flutter/material.dart';

import '../../app/journal.dart';
import '../../app/journal_motion.dart';
import 'journal_buttons.dart';

/// Shared modal bottom sheet entry applying the app's unified spring-open and
/// crisp 180ms ease-out dismiss motion (plus reduced-motion fallback).
Future<T?> showJournalModalSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool useRootNavigator = true,
  bool isScrollControlled = true,
  bool useSafeArea = true,
  Color? backgroundColor,
  ShapeBorder? shape,
  Color? barrierColor,
  bool enableDrag = true,
  bool isDismissible = true,
}) {
  return showModalBottomSheet<T>(
    context: context,
    builder: builder,
    useRootNavigator: useRootNavigator,
    isScrollControlled: isScrollControlled,
    useSafeArea: useSafeArea,
    backgroundColor: backgroundColor,
    shape: shape,
    barrierColor: barrierColor,
    enableDrag: enableDrag,
    isDismissible: isDismissible,
    sheetAnimationStyle: JournalMotion.modalSheetAnimationStyle(context),
  );
}

typedef JournalSheetGrabWrapper = Widget Function(Widget child);

/// Shared upward rubber-band drag and critical-spring rebound wrapper for modal sheets.
///
/// Keeps a constant two-child [Stack] structure inside [AnimatedBuilder] so
/// [dy] crossing 0.0 never unmounts or rebuilds the sheet content subtree.
class JournalSheetRubberBand extends StatefulWidget {
  const JournalSheetRubberBand({
    super.key,
    required this.fillColor,
    required this.builder,
  });

  final Color fillColor;
  final Widget Function(
    BuildContext context,
    JournalSheetGrabWrapper wrapGrabArea,
  ) builder;

  @override
  State<JournalSheetRubberBand> createState() => _JournalSheetRubberBandState();
}

class _JournalSheetRubberBandState extends State<JournalSheetRubberBand>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pullController;
  int? _activeHandlePointer;
  double _rawHandleDragDy = 0.0;

  @override
  void initState() {
    super.initState();
    _pullController = AnimationController.unbounded(vsync: this, value: 0.0);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (JournalMotion.isReducedMotion(context) &&
        (_pullController.isAnimating || _pullController.value != 0.0)) {
      _pullController.stop();
      _pullController.value = 0.0;
    }
  }

  @override
  void dispose() {
    _pullController.dispose();
    super.dispose();
  }

  static double _rubberBandUpOffset(double upwardPull) {
    if (upwardPull <= 0.0) return 0.0;
    return -(upwardPull * 0.36) / (1.0 + upwardPull / 56.0);
  }

  void _handleGrabDown(PointerDownEvent event) {
    _activeHandlePointer = event.pointer;
    if (JournalMotion.isReducedMotion(context)) {
      _rawHandleDragDy = 0.0;
      _pullController.stop();
      _pullController.value = 0.0;
      return;
    }
    if (_pullController.value < 0.0) {
      final u = (-_pullController.value).clamp(0.0, 19.5);
      final denom = (0.36 - u / 56.0).clamp(0.01, 0.36);
      _rawHandleDragDy = -(u / denom);
      _pullController.stop();
    } else {
      _rawHandleDragDy = 0.0;
    }
  }

  void _handleGrabMove(PointerMoveEvent event) {
    if (event.pointer != _activeHandlePointer) return;
    if (JournalMotion.isReducedMotion(context)) return;
    _rawHandleDragDy += event.delta.dy;
    if (_rawHandleDragDy < 0.0) {
      _pullController.stop();
      _pullController.value = _rubberBandUpOffset(-_rawHandleDragDy);
    } else if (_pullController.value != 0.0) {
      _pullController.stop();
      _pullController.value = 0.0;
    }
  }

  void _handleGrabEnd(PointerEvent event) {
    if (event.pointer != _activeHandlePointer) return;
    _activeHandlePointer = null;
    _rawHandleDragDy = 0.0;
    if (_pullController.value == 0.0 && !_pullController.isAnimating) return;
    if (JournalMotion.isReducedMotion(context)) {
      _pullController.stop();
      _pullController.value = 0.0;
      return;
    }
    _pullController.animateWith(
      JournalMotion.springFor(
        JournalMotion.criticalSpring,
        start: _pullController.value,
        end: 0.0,
        velocity: _pullController.velocity,
      ),
    );
  }

  Widget _wrapGrabArea(Widget child) => Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: _handleGrabDown,
        onPointerMove: _handleGrabMove,
        onPointerUp: _handleGrabEnd,
        onPointerCancel: _handleGrabEnd,
        child: child,
      );

  static const double _maxUpwardHeadroom = 22.0;

  @override
  Widget build(BuildContext context) {
    final reduced = JournalMotion.isReducedMotion(context);
    final content = widget.builder(context, _wrapGrabArea);
    return AnimatedBuilder(
      animation: _pullController,
      builder: (context, child) {
        final dy = reduced ? 0.0 : _pullController.value;
        return Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              height: _maxUpwardHeadroom,
              child: Semantics(
                button: true,
                label: '关闭面板',
                onTap: () => Navigator.of(context).maybePop(),
                child: GestureDetector(
                  key: const ValueKey('journal-sheet-top-dismiss-strip'),
                  behavior: HitTestBehavior.opaque,
                  onTap: () => Navigator.of(context).maybePop(),
                ),
              ),
            ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              height: dy < 0.0 ? (-dy).ceilToDouble() + 1.0 : 0.0,
              child: IgnorePointer(
                child: ColoredBox(color: widget.fillColor),
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(top: _maxUpwardHeadroom),
              child: Transform.translate(
                offset: Offset(0, dy),
                child: child,
              ),
            ),
          ],
        );
      },
      child: content,
    );
  }
}

/// Shared modal sheet header with drag handle, semantic section title,
/// and optional close button (`UI-063`).
class JournalModalSheetHeader extends StatelessWidget {
  const JournalModalSheetHeader({
    super.key,
    required this.title,
    this.handleKey,
    this.onClose,
    this.closeTooltip = '关闭',
    this.trailingEndPadding = 0.0,
  });

  final String title;
  final Key? handleKey;
  final VoidCallback? onClose;
  final String closeTooltip;
  final double trailingEndPadding;

  @override
  Widget build(BuildContext context) {
    final journal = Journal.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Center(
          key: handleKey,
          child: Container(
            width: 36,
            height: 4,
            decoration: BoxDecoration(
              color: journal.ruleStrong,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
        ),
        const SizedBox(height: 14),
        Row(
          children: [
            Expanded(
              child: Semantics(
                header: true,
                child: Text(title, style: journal.section),
              ),
            ),
            if (onClose != null)
              Padding(
                padding: EdgeInsetsDirectional.only(end: trailingEndPadding),
                child: JournalTrailingIconButton(
                  tooltip: closeTooltip,
                  icon: Icon(
                    Icons.close_rounded,
                    size: 20,
                    color: journal.muted,
                  ),
                  onPressed: onClose,
                ),
              ),
          ],
        ),
      ],
    );
  }
}

/// Shared elevated modal sheet surface with top border, rubber-band drag,
/// safe-area padding, drag handle, title, and close affordance (`UI-063`).
class JournalModalSheetShell extends StatelessWidget {
  const JournalModalSheetShell({
    super.key,
    required this.title,
    required this.body,
    this.footer,
    this.handleKey,
    this.onClose,
    this.maxHeightFactor = 0.84,
    this.horizontalPadding = 20.0,
    this.bottomPadding = 20.0,
    this.bodyTopGap = 12.0,
    this.footerTopGap = 20.0,
  });

  final String title;
  final Widget body;
  final Widget? footer;
  final Key? handleKey;
  final VoidCallback? onClose;
  final double maxHeightFactor;
  final double horizontalPadding;
  final double bottomPadding;
  final double bodyTopGap;
  final double footerTopGap;

  @override
  Widget build(BuildContext context) {
    final journal = Journal.of(context);
    final media = MediaQuery.of(context);
    final bottomInset = media.viewInsets.bottom;
    final resolvedBottomPad =
        bottomInset > 0 ? bottomPadding : bottomPadding + media.padding.bottom;

    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: JournalSheetRubberBand(
        fillColor: journal.sheetElevated,
        builder: (context, wrapGrabArea) => ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: media.size.height * maxHeightFactor,
          ),
          child: Container(
            decoration: BoxDecoration(
              color: journal.sheetElevated,
              borderRadius:
                  const BorderRadius.vertical(top: Radius.circular(24)),
              border: Border(
                top: BorderSide(color: journal.cardBorder, width: 0.8),
              ),
            ),
            padding: EdgeInsets.fromLTRB(
              horizontalPadding,
              12,
              horizontalPadding,
              resolvedBottomPad,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                wrapGrabArea(
                  JournalModalSheetHeader(
                    title: title,
                    handleKey: handleKey,
                    onClose: onClose ?? () => Navigator.of(context).maybePop(),
                  ),
                ),
                SizedBox(height: bodyTopGap),
                Flexible(child: body),
                if (footer != null) ...[
                  SizedBox(height: footerTopGap),
                  footer!,
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

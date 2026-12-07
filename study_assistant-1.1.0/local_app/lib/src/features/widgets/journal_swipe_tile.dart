import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';

import '../../app/journal.dart';
import '../../app/journal_motion.dart';
import 'package:journal_core/journal_core.dart';

class JournalSwipeExclusionNotification extends Notification {
  const JournalSwipeExclusionNotification({
    required this.pointer,
    required this.excluded,
  });

  final int pointer;
  final bool excluded;
}

class _SwipeHorizontalDragGestureRecognizer
    extends HorizontalDragGestureRecognizer {
  _SwipeHorizontalDragGestureRecognizer({
    super.debugOwner,
    required this.isPointerEventBlocked,
  });

  final bool Function(PointerEvent event) isPointerEventBlocked;

  @override
  bool isPointerAllowed(PointerEvent event) {
    if (isPointerEventBlocked(event)) return false;
    return super.isPointerAllowed(event);
  }
}

class JournalSwipeAction {
  const JournalSwipeAction({
    required this.label,
    required this.icon,
    required this.color,
    required this.backgroundColor,
    required this.onTrigger,
  });

  final String label;
  final IconData icon;
  final Color color;
  final Color backgroundColor;
  final VoidCallback onTrigger;
}

class JournalSwipeTile extends StatefulWidget {
  const JournalSwipeTile({
    super.key,
    required this.child,
    this.displayPrefs = const DisplayPreferences(),
    this.rightAction,
    this.leftAction,
    this.enabled = true,
  });

  final Widget child;
  final DisplayPreferences displayPrefs;
  final JournalSwipeAction? rightAction;
  final JournalSwipeAction? leftAction;
  final bool enabled;

  @override
  State<JournalSwipeTile> createState() => _JournalSwipeTileState();
}

class _JournalSwipeTileState extends State<JournalSwipeTile>
    with SingleTickerProviderStateMixin {
  static const double _rightThreshold = 72.0;
  static const double _leftThreshold = 68.0;
  static const double _maxDrag = 108.0;
  static const double _minEdgeBackExclusionWidth = 32.0;

  late final AnimationController _snapController;
  final ValueNotifier<double> _offsetNotifier = ValueNotifier<double>(0.0);
  // Displayed (rubber-banded) offset and the raw finger travel behind it.
  // Damping is always derived from the raw value; feeding the displayed value
  // back into the damping made the tile creep backwards on slow forward drags.
  double _rawOffset = 0.0;
  bool _crossedRight = false;
  bool _crossedLeft = false;
  bool _ignoredEdgeDrag = false;
  int? _activePointer;
  final Set<int> _excludedPointers = <int>{};

  double get _offset => _offsetNotifier.value;

  @override
  void initState() {
    super.initState();
    _snapController = AnimationController.unbounded(vsync: this)
      ..addListener(() {
        if (!mounted) return;
        _offsetNotifier.value = _snapController.value;
        _rawOffset = _snapController.value;
      });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (JournalMotion.isReducedMotion(context) &&
        (_snapController.isAnimating || _offset.abs() > 0.0)) {
      _snapController.stop();
      _offsetNotifier.value = 0.0;
      _rawOffset = 0.0;
      _crossedRight = false;
      _crossedLeft = false;
    }
  }

  @override
  void didUpdateWidget(JournalSwipeTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    // The revealed action may disappear (item completed, pin no longer
    // allowed, tile disabled) while the tile is open: never leave it stuck.
    final lostRight = _offset > 0 && widget.rightAction == null;
    final lostLeft = _offset < 0 && widget.leftAction == null;
    if (!widget.enabled || lostRight || lostLeft) {
      _snapController.stop();
      _offsetNotifier.value = 0.0;
      _rawOffset = 0.0;
      _crossedRight = false;
      _crossedLeft = false;
      _activePointer = null;
      if (!widget.enabled) {
        _excludedPointers.clear();
      }
    }
  }

  @override
  void dispose() {
    _excludedPointers.clear();
    _snapController.dispose();
    _offsetNotifier.dispose();
    super.dispose();
  }

  double _applyRubberBand(double rawDelta, double threshold, double sign) {
    final absVal = rawDelta.abs();
    if (absVal <= threshold) return absVal * sign;
    final excess = absVal - threshold;
    final damped = threshold + (excess * 0.42).clamp(0.0, _maxDrag - threshold);
    return damped * sign;
  }

  double _maxRawFor(double threshold) =>
      threshold + (_maxDrag - threshold) / 0.42;

  double _undoRubberBand(double displayed, double threshold) {
    final absVal = displayed.abs();
    if (absVal <= threshold) return displayed;
    final raw = threshold + (absVal - threshold) / 0.42;
    return displayed.isNegative ? -raw : raw;
  }

  bool _isInEdgeExclusion(Offset globalPosition) {
    final media = MediaQuery.maybeOf(context);
    if (media == null) return false;
    final screenWidth = media.size.width;
    final leftExclusion = math.max(
      _minEdgeBackExclusionWidth,
      media.systemGestureInsets.left,
    );
    final rightExclusion = math.max(
      _minEdgeBackExclusionWidth,
      media.systemGestureInsets.right,
    );
    final dx = globalPosition.dx;
    return dx < leftExclusion || dx > screenWidth - rightExclusion;
  }

  void _handleDragStart(DragStartDetails details) {
    if (!widget.enabled) return;
    if (_isInEdgeExclusion(details.globalPosition)) {
      _ignoredEdgeDrag = true;
      return;
    }
    _ignoredEdgeDrag = false;
    _snapController.stop();
    _rawOffset = _undoRubberBand(
      _offset,
      _offset >= 0 ? _rightThreshold : _leftThreshold,
    );
    _crossedRight = _offset >= _rightThreshold;
    _crossedLeft = _offset <= -_leftThreshold;
  }

  void _handleDragUpdate(DragUpdateDetails details) {
    if (!widget.enabled || _ignoredEdgeDrag) return;
    final delta = details.primaryDelta ?? 0.0;
    final maxRightRaw = widget.rightAction == null
        ? 0.0
        : _maxRawFor(_rightThreshold);
    final maxLeftRaw = widget.leftAction == null
        ? 0.0
        : _maxRawFor(_leftThreshold);
    final nextRaw = (_rawOffset + delta).clamp(-maxLeftRaw, maxRightRaw);
    _rawOffset = nextRaw;

    final nextOffset = nextRaw >= 0
        ? _applyRubberBand(nextRaw, _rightThreshold, 1.0)
        : _applyRubberBand(nextRaw, _leftThreshold, -1.0);

    if (nextOffset >= _rightThreshold && !_crossedRight) {
      _crossedRight = true;
      JournalMotion.mediumThreshold(widget.displayPrefs);
    } else if (nextOffset < _rightThreshold - 6 && _crossedRight) {
      _crossedRight = false;
      JournalMotion.selectionTick(widget.displayPrefs);
    }

    if (nextOffset <= -_leftThreshold && !_crossedLeft) {
      _crossedLeft = true;
      JournalMotion.mediumThreshold(widget.displayPrefs);
    } else if (nextOffset > -_leftThreshold + 6 && _crossedLeft) {
      _crossedLeft = false;
    }

    _offsetNotifier.value = nextOffset;
  }

  void _handleDragEnd(DragEndDetails details) {
    _activePointer = null;
    if (!widget.enabled || _ignoredEdgeDrag) {
      _ignoredEdgeDrag = false;
      return;
    }
    final velocity = details.primaryVelocity ?? 0.0;
    final triggerRight =
        widget.rightAction != null &&
        (_offset >= _rightThreshold || (_offset >= 42 && velocity > 750));
    final triggerLeft =
        widget.leftAction != null &&
        (_offset <= -_leftThreshold || (_offset <= -42 && velocity < -750));

    if (triggerRight) {
      widget.rightAction!.onTrigger();
    } else if (triggerLeft) {
      widget.leftAction!.onTrigger();
    }

    _snapBack(velocity);
  }

  void _snapBack(double velocityPxPerSec) {
    _activePointer = null;
    if (!mounted) return;
    _crossedRight = false;
    _crossedLeft = false;
    _rawOffset = 0.0;
    _ignoredEdgeDrag = false;
    if (_offset.abs() < 0.5) {
      _offsetNotifier.value = 0.0;
      return;
    }
    if (JournalMotion.isReducedMotion(context)) {
      _offsetNotifier.value = 0.0;
      return;
    }
    _snapController.value = _offset;
    _snapController.animateWith(
      JournalMotion.springFor(
        JournalMotion.spatialFast,
        start: _offset,
        end: 0.0,
        velocity: velocityPxPerSec.clamp(-2400.0, 2400.0),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled ||
        (widget.rightAction == null && widget.leftAction == null)) {
      return widget.child;
    }
    final journal = Journal.of(context);
    final reduced = JournalMotion.isReducedMotion(context);

    final customActions = <CustomSemanticsAction, VoidCallback>{
      if (widget.rightAction != null)
        CustomSemanticsAction(label: widget.rightAction!.label):
            widget.rightAction!.onTrigger,
      if (widget.leftAction != null)
        CustomSemanticsAction(label: widget.leftAction!.label):
            widget.leftAction!.onTrigger,
    };

    return Semantics(
      customSemanticsActions: customActions,
      child: NotificationListener<JournalSwipeExclusionNotification>(
        onNotification: (notification) {
          if (notification.excluded) {
            _excludedPointers.add(notification.pointer);
          } else {
            _excludedPointers.remove(notification.pointer);
          }
          return true;
        },
        child: Listener(
          behavior: HitTestBehavior.translucent,
          onPointerDown: (event) {
            if (_excludedPointers.contains(event.pointer)) return;
            _activePointer ??= event.pointer;
          },
          onPointerUp: (event) {
            _excludedPointers.remove(event.pointer);
            if (_activePointer == event.pointer) _activePointer = null;
          },
          onPointerCancel: (event) {
            _excludedPointers.remove(event.pointer);
            if (_activePointer == event.pointer) _activePointer = null;
          },
          child: RawGestureDetector(
            behavior: HitTestBehavior.translucent,
            gestures: <Type, GestureRecognizerFactory>{
              _SwipeHorizontalDragGestureRecognizer:
                  GestureRecognizerFactoryWithHandlers<
                    _SwipeHorizontalDragGestureRecognizer
                  >(
                    () => _SwipeHorizontalDragGestureRecognizer(
                      debugOwner: this,
                      isPointerEventBlocked: (event) =>
                          !widget.enabled ||
                          _excludedPointers.contains(event.pointer) ||
                          (_activePointer != null &&
                              _activePointer != event.pointer) ||
                          (event is PointerDownEvent &&
                              _isInEdgeExclusion(event.position)),
                    ),
                    (_SwipeHorizontalDragGestureRecognizer instance) {
                      instance
                        ..onStart = _handleDragStart
                        ..onUpdate = _handleDragUpdate
                        ..onEnd = _handleDragEnd
                        ..onCancel = () => _snapBack(0.0);
                    },
                  ),
            },
            child: ClipRect(
              child: ValueListenableBuilder<double>(
                valueListenable: _offsetNotifier,
                child: widget.child,
                builder: (context, offset, cachedChild) {
                  final showingRight =
                      offset > 1.0 && widget.rightAction != null;
                  final showingLeft =
                      offset < -1.0 && widget.leftAction != null;
                  final activeAction = showingRight
                      ? widget.rightAction
                      : showingLeft
                      ? widget.leftAction
                      : null;
                  final threshold = showingRight
                      ? _rightThreshold
                      : _leftThreshold;
                  final progress = (offset.abs() / threshold).clamp(0.0, 1.0);
                  final reached = offset.abs() >= threshold;
                  final iconScale = reduced
                      ? 1.0
                      : (reached ? 1.20 : (0.86 + 0.14 * progress));

                  return Stack(
                    alignment: Alignment.center,
                    children: [
                      if (activeAction != null)
                        Positioned.fill(
                          child: ColoredBox(
                            color: Color.lerp(
                              journal.sheet,
                              activeAction.backgroundColor,
                              0.45 + 0.55 * progress,
                            )!,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 18,
                              ),
                              child: Align(
                                alignment: showingRight
                                    ? Alignment.centerLeft
                                    : Alignment.centerRight,
                                child: Opacity(
                                  opacity: math.min(1.0, progress * 1.2),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      if (showingLeft) ...[
                                        Text(
                                          activeAction.label,
                                          style: journal.pillLabel.copyWith(
                                            color: activeAction.color,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                        const SizedBox(
                                          width: JournalSpacing.sm,
                                        ),
                                      ],
                                      AnimatedScale(
                                        scale: iconScale,
                                        duration: reduced
                                            ? Duration.zero
                                            : Duration(
                                                milliseconds: reached
                                                    ? 160
                                                    : 90,
                                              ),
                                        curve: reached
                                            ? Curves.easeOutBack
                                            : JournalMotion.easeOut,
                                        child: Icon(
                                          activeAction.icon,
                                          size: 20,
                                          color: activeAction.color,
                                        ),
                                      ),
                                      if (showingRight) ...[
                                        const SizedBox(
                                          width: JournalSpacing.sm,
                                        ),
                                        Text(
                                          activeAction.label,
                                          style: journal.pillLabel.copyWith(
                                            color: activeAction.color,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      Transform.translate(
                        key: const ValueKey('journal-swipe-foreground'),
                        offset: Offset(offset, 0),
                        child: ColoredBox(
                          color: offset.abs() > 0.5
                              ? journal.sheet
                              : Colors.transparent,
                          child: cachedChild,
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

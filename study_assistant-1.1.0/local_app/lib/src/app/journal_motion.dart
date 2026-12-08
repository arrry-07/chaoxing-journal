import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'package:journal_core/journal_core.dart';
import '../services/interaction_feedback_service.dart';
import 'journal_tokens.dart';

export '../services/interaction_feedback_service.dart'
    show InteractionFeedback, InteractionSoundKind;

class JournalMotion {
  const JournalMotion._();

  // M3 Expressive Spatial springs (position / scale / size motion)
  static const interactiveSpring = SpringDescription(
    mass: 1.0,
    stiffness: 380.0,
    damping: 33.5, // damping ratio ~0.86
  );

  static const spatialDefault = interactiveSpring;

  static const snappySpring = SpringDescription(
    mass: 1.0,
    stiffness: 520.0,
    damping: 37.4, // damping ratio ~0.82
  );

  static const spatialFast = snappySpring;

  static const spatialSlow = SpringDescription(
    mass: 1.0,
    stiffness: 260.0,
    damping: 29.0, // damping ratio ~0.90
  );

  // M3 Expressive Effects springs (critically damped, zero overshoot)
  static const criticalSpring = SpringDescription(
    mass: 1.0,
    stiffness: 420.0,
    damping: 41.0, // damping ratio ~1.00 (no overshoot)
  );

  static const effectsDefault = criticalSpring;

  static const effectsFast = SpringDescription(
    mass: 1.0,
    stiffness: 620.0,
    damping: 49.8, // damping ratio ~1.00 (no overshoot)
  );

  static const pressSpring = SpringDescription(
    mass: 1.0,
    stiffness: 620.0,
    damping: 42.0, // damping ratio ~0.84
  );

  static const popSpring = SpringDescription(
    mass: 1.0,
    stiffness: 500.0,
    damping: 28.0, // damping ratio ~0.63
  );

  static const springTolerance = Tolerance(distance: 1e-3, velocity: 1e-3);

  static const Curve criticalCurve = _CriticalSpringCurve._();

  static const Curve easeOut = Cubic(0.23, 1.0, 0.32, 1.0);
  static const Curve easeDrawer = Cubic(0.32, 0.72, 0.0, 1.0);
  static const Curve easeInOut = Cubic(0.77, 0.0, 0.175, 1.0);

  static bool isReducedMotion(BuildContext context) =>
      (MediaQuery.maybeDisableAnimationsOf(context) ?? false) ||
      (MediaQuery.maybeAccessibleNavigationOf(context) ?? false);

  static Duration duration(
    BuildContext context, [
    Duration normal = JournalDurations.medium,
  ]) => isReducedMotion(context) ? Duration.zero : normal;

  static Duration themeTransitionDuration(BuildContext context) =>
      isReducedMotion(context) ? Duration.zero : JournalDurations.medium;

  static AnimationStyle modalSheetAnimationStyle(BuildContext context) =>
      isReducedMotion(context)
      ? AnimationStyle.noAnimation
      : const AnimationStyle(
          curve: criticalCurve,
          reverseCurve: easeOut,
          duration: JournalDurations.sheetEnter,
          reverseDuration: JournalDurations.normal,
        );

  static SpringSimulation springFor(
    SpringDescription description, {
    required double start,
    required double end,
    double velocity = 0.0,
    Tolerance tolerance = springTolerance,
    bool snapToEnd = true,
  }) => SpringSimulation(
    description,
    start,
    end,
    velocity,
    snapToEnd: snapToEnd,
    tolerance: tolerance,
  );

  static void tap(DisplayPreferences prefs) {
    InteractionFeedback.trigger(prefs, kind: InteractionSoundKind.tap);
  }

  static void pin(DisplayPreferences prefs, {required bool pinned}) {
    InteractionFeedback.trigger(
      prefs,
      kind: pinned ? InteractionSoundKind.pin : InteractionSoundKind.unpin,
    );
  }

  static void complete(DisplayPreferences prefs) {
    InteractionFeedback.trigger(prefs, kind: InteractionSoundKind.complete);
  }

  static void selectionTick(DisplayPreferences prefs) {
    if (!prefs.hapticsEnabled) return;
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      InteractionFeedback.trigger(
        prefs.copyWith(soundEnabled: false),
        kind: InteractionSoundKind.tap,
      );
      return;
    }
    unawaited(_optionalHaptic(HapticFeedback.selectionClick()));
  }

  static void mediumThreshold(DisplayPreferences prefs) {
    if (!prefs.hapticsEnabled) return;
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      InteractionFeedback.trigger(
        prefs.copyWith(soundEnabled: false),
        kind: InteractionSoundKind.swipeThreshold,
      );
      return;
    }
    unawaited(_optionalHaptic(HapticFeedback.mediumImpact()));
  }

  static Future<void> _optionalHaptic(Future<void> feedback) async {
    try {
      await feedback;
    } on MissingPluginException {
      // Haptics can be unavailable on test or desktop hosts.
    } on PlatformException {
      // Never allow haptic channel failure to disrupt an interaction.
    }
  }
}

class _CriticalSpringCurve extends Curve {
  const _CriticalSpringCurve._();

  static final SpringSimulation _simulation = SpringSimulation(
    JournalMotion.criticalSpring,
    0.0,
    1.0,
    0.0,
    tolerance: JournalMotion.springTolerance,
  );

  // criticalSpring (m=1, k=420, c=41) settles well before 0.55s with zero overshoot.
  static const double _sampleDurationSeconds = 0.55;
  static final double _endValue = _simulation.x(_sampleDurationSeconds);

  @override
  double transformInternal(double t) {
    if (t <= 0.0) return 0.0;
    if (t >= 1.0) return 1.0;
    final value = _simulation.x(t * _sampleDurationSeconds);
    return (_endValue > 0.0 ? value / _endValue : value).clamp(0.0, 1.0);
  }
}

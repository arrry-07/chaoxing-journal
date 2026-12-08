import 'package:flutter/widgets.dart';

/// Canonical spacing scale (4dp grid plus 2dp optical micro-gap).
///
/// Use these constants for `EdgeInsets` and spacer `SizedBox` dimensions.
/// Legacy off-scale literals remain tracked by the UI design-system ratchet
/// until dedicated UI iterations migrate them intentionally.
abstract final class JournalSpacing {
  static const double xxs = 2.0;
  static const double xs = 4.0;
  static const double sm = 8.0;
  static const double md = 12.0;
  static const double lg = 16.0;
  static const double xl = 20.0;
  static const double xxl = 24.0;
  static const double section = 32.0;
}

/// Canonical 6-tier corner radius scale aligned with `JournalRadius` (`UI-131`).
abstract final class JournalRadii {
  static const double xs = 6.0;
  static const double sm = 10.0;
  static const double md = 14.0;
  static const double lg = 18.0;
  static const double xl = 24.0;
  static const double full = 999.0;
  static const double pill = full;

  static const Radius xsRadius = Radius.circular(xs);
  static const Radius smRadius = Radius.circular(sm);
  static const Radius mdRadius = Radius.circular(md);
  static const Radius lgRadius = Radius.circular(lg);
  static const Radius xlRadius = Radius.circular(xl);
  static const Radius fullRadius = Radius.circular(full);
  static const Radius pillRadius = fullRadius;

  static const BorderRadius xsBorder = BorderRadius.all(xsRadius);
  static const BorderRadius smBorder = BorderRadius.all(smRadius);
  static const BorderRadius mdBorder = BorderRadius.all(mdRadius);
  static const BorderRadius lgBorder = BorderRadius.all(lgRadius);
  static const BorderRadius xlBorder = BorderRadius.all(xlRadius);
  static const BorderRadius fullBorder = BorderRadius.all(fullRadius);
  static const BorderRadius pillBorder = fullBorder;
}

/// Canonical motion duration scale.
///
/// Pass these constants through `JournalMotion.duration(context, ...)` so
/// reduced-motion accessibility settings collapse transitions to `Duration.zero`.
abstract final class JournalDurations {
  static const Duration fast = Duration(milliseconds: 120);
  static const Duration normal = Duration(milliseconds: 180);
  static const Duration medium = Duration(milliseconds: 220);
  static const Duration sheetEnter = Duration(milliseconds: 280);
  static const Duration slow = Duration(milliseconds: 360);
}

/// Canonical timing tokens for pixel companion poses, combo windows, and speech bubbles.
abstract final class ClawdCompanionDurations {
  static const Duration syncFrameInterval = JournalDurations.normal;
  static const Duration poseLanding = JournalDurations.sheetEnter;
  static const Duration poseWave = Duration(milliseconds: 420);
  static const Duration poseCheer = Duration(milliseconds: 440);
  static const Duration poseDoubleStar = Duration(milliseconds: 460);
  static const Duration poseTsundere = Duration(milliseconds: 520);
  static const Duration poseGrabbed = Duration(milliseconds: 560);
  static const Duration posePetting = Duration(milliseconds: 620);
  static const Duration comboWindow = Duration(milliseconds: 1200);
  static const Duration landingBubble = Duration(milliseconds: 1800);
  static const Duration defaultBubble = Duration(milliseconds: 2500);
  static const Duration proactiveDelay = Duration(milliseconds: 3200);
}

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../models/display_preferences.dart';
import '../models/platform_channels.dart';
import '../models/sync_report.dart';

enum InteractionSoundKind {
  tap,
  swipeThreshold,
  pin,
  unpin,
  syncDone,
  complete,
  clawdJump,
  clawdCombo2,
  clawdCombo3,
  clawdPet,
  clawdGrab,
  clawdLand,
  clawdCheer,
  clawdSyncTick,
}

class InteractionFeedback {
  InteractionFeedback._();

  static const _channel = MethodChannel(PlatformChannels.interactionSound);
  static const _defaultThrottle = Duration(milliseconds: 80);
  static const _syncTickThrottle = Duration(milliseconds: 320);

  static DisplayPreferences Function()? systemClickPrefs;

  @visibleForTesting
  static DateTime Function() now = DateTime.now;
  static final Map<InteractionSoundKind, DateTime> _lastEmittedByKind =
      <InteractionSoundKind, DateTime>{};
  static DateTime? _lastExplicitAt;

  @visibleForTesting
  static void debugReset() {
    _lastEmittedByKind.clear();
    _lastExplicitAt = null;
    now = DateTime.now;
  }

  static void systemClick() {
    final p = systemClickPrefs?.call();
    if (p == null) return;
    final current = now();
    if (_lastExplicitAt != null) {
      final elapsed = current.difference(_lastExplicitAt!);
      if (!elapsed.isNegative && elapsed < _defaultThrottle) {
        return;
      }
    }
    trigger(p);
  }

  /// Trigger `syncDone` only after a genuine, clean refresh in the same account epoch.
  static void triggerSyncDoneIfReady({
    required DisplayPreferences prefs,
    required SyncReport before,
    required SyncReport after,
    required int beforeEpoch,
    required int afterEpoch,
    required String? operationError,
  }) {
    if (identical(after, before) ||
        after.phase != SyncPhase.success ||
        operationError != null ||
        beforeEpoch != afterEpoch) {
      return;
    }
    trigger(prefs, kind: InteractionSoundKind.syncDone);
  }

  static void trigger(
    DisplayPreferences prefs, {
    InteractionSoundKind kind = InteractionSoundKind.tap,
    bool preview = false,
  }) {
    final allowSound =
        prefs.soundEnabled && kind != InteractionSoundKind.swipeThreshold;
    final allowHaptics =
        prefs.hapticsEnabled && kind != InteractionSoundKind.clawdSyncTick;
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      if (!allowSound && !allowHaptics) return;
      if (!_shouldEmit(kind, preview)) return;
      unawaited(_optional(_channel.invokeMethod<void>('feedback', {
        'kind': kind.name,
        'sound': allowSound,
        'haptics': allowHaptics,
      })));
      return;
    }
    if (!allowHaptics) return;
    if (!_shouldEmit(kind, preview)) return;
    final Future<void>? vibration = switch (kind) {
      InteractionSoundKind.tap => HapticFeedback.selectionClick(),
      InteractionSoundKind.swipeThreshold ||
      InteractionSoundKind.pin ||
      InteractionSoundKind.unpin ||
      InteractionSoundKind.syncDone ||
      InteractionSoundKind.clawdJump ||
      InteractionSoundKind.clawdCombo2 ||
      InteractionSoundKind.clawdPet =>
        HapticFeedback.lightImpact(),
      InteractionSoundKind.complete ||
      InteractionSoundKind.clawdCombo3 ||
      InteractionSoundKind.clawdGrab ||
      InteractionSoundKind.clawdLand ||
      InteractionSoundKind.clawdCheer =>
        HapticFeedback.mediumImpact(),
      InteractionSoundKind.clawdSyncTick => null,
    };
    if (vibration != null) {
      unawaited(_optional(vibration));
    }
  }

  static bool _shouldEmit(InteractionSoundKind kind, bool preview) {
    if (preview) return true;
    final current = now();
    final minInterval = kind == InteractionSoundKind.clawdSyncTick
        ? _syncTickThrottle
        : _defaultThrottle;
    final last = _lastEmittedByKind[kind];
    if (last != null) {
      final elapsed = current.difference(last);
      if (!elapsed.isNegative && elapsed < minInterval) {
        return false;
      }
    }
    _lastEmittedByKind[kind] = current;
    if (kind != InteractionSoundKind.tap &&
        kind != InteractionSoundKind.clawdSyncTick) {
      _lastExplicitAt = current;
    }
    return true;
  }

  static Future<void> _optional(Future<void> feedback) async {
    try {
      await feedback;
    } on MissingPluginException {
      // Feedback can be unavailable on another host.
    } on PlatformException {
      // A feedback error must not interrupt the completed interaction.
    }
  }
}

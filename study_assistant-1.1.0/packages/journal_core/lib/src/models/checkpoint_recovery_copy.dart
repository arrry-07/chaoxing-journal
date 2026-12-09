enum CheckpointRecoverySource { primary, history, unverifiedActive }

enum CheckpointRecoveryState { verified, partial, unavailable, unverified }

typedef CheckpointRecoveryCopy = ({
  CheckpointRecoverySource source,
  CheckpointRecoveryState state,
  int slot,
  String? fingerprint,
  Map<String, Object?>? data,
});

typedef CheckpointRecoveryCopies = ({
  String fingerprint,
  List<CheckpointRecoveryCopy> copies,
});

/// Snapshot of the rolled-back trusted archive (`T1`) settings taken once at
/// recovery commit time so the first settings cloud sync can tell post-recovery
/// user edits apart from stale `T1` values.
class SettingsRollbackBaseline {
  const SettingsRollbackBaseline({
    this.pinsRaw,
    this.coursesRaw,
    this.courseworkRaw,
    this.hiddenIds = const <String>{},
  });

  final String? pinsRaw;
  final String? coursesRaw;
  final String? courseworkRaw;
  final Set<String> hiddenIds;

  Map<String, Object?> toJson() => <String, Object?>{
    'pinsRaw': pinsRaw,
    'coursesRaw': coursesRaw,
    'courseworkRaw': courseworkRaw,
    'hiddenIds': hiddenIds.toList()..sort(),
  };

  static SettingsRollbackBaseline? tryFromJson(Object? raw) {
    if (raw is! Map) return null;
    final pinsRaw = raw['pinsRaw'];
    final coursesRaw = raw['coursesRaw'];
    final courseworkRaw = raw['courseworkRaw'];
    final rawHidden = raw['hiddenIds'];
    if ((pinsRaw != null && pinsRaw is! String) ||
        (coursesRaw != null && coursesRaw is! String) ||
        (courseworkRaw != null && courseworkRaw is! String)) {
      return null;
    }
    final hiddenIds = <String>{};
    if (rawHidden is List) {
      for (final item in rawHidden) {
        if (item is String && item.isNotEmpty) {
          hiddenIds.add(item);
        }
      }
    }
    return SettingsRollbackBaseline(
      pinsRaw: pinsRaw as String?,
      coursesRaw: coursesRaw as String?,
      courseworkRaw: courseworkRaw as String?,
      hiddenIds: Set<String>.unmodifiable(hiddenIds),
    );
  }
}

/// Durable intent persisted before committing reconciled cloud settings after
/// a rollback so any crash between cloud settings commit and journal unhide
/// completes forward without reversing authoritative cloud pins.
class PendingPinReconcileIntent {
  const PendingPinReconcileIntent({
    required this.gen,
    this.unhidePinKeys = const <String>{},
    this.awaitingObservationPinKeys = const <String>{},
  });

  final int gen;
  final Set<String> unhidePinKeys;
  final Set<String> awaitingObservationPinKeys;

  bool get isEmpty =>
      unhidePinKeys.isEmpty && awaitingObservationPinKeys.isEmpty;

  PendingPinReconcileIntent copyWith({
    int? gen,
    Set<String>? unhidePinKeys,
    Set<String>? awaitingObservationPinKeys,
  }) => PendingPinReconcileIntent(
    gen: gen ?? this.gen,
    unhidePinKeys: unhidePinKeys ?? this.unhidePinKeys,
    awaitingObservationPinKeys:
        awaitingObservationPinKeys ?? this.awaitingObservationPinKeys,
  );

  Map<String, Object?> toJson() => <String, Object?>{
    'gen': gen,
    'unhidePinKeys': unhidePinKeys.toList()..sort(),
    'awaitingObservationPinKeys': awaitingObservationPinKeys.toList()..sort(),
  };

  static PendingPinReconcileIntent? tryFromJson(Object? raw) {
    if (raw is! Map) return null;
    final gen = raw['gen'];
    if (gen is! int || gen <= 0) return null;
    final unhide = <String>{};
    final rawUnhide = raw['unhidePinKeys'];
    if (rawUnhide is List) {
      for (final item in rawUnhide) {
        if (item is String && item.isNotEmpty) unhide.add(item);
      }
    }
    final awaiting = <String>{};
    final rawAwaiting = raw['awaitingObservationPinKeys'];
    if (rawAwaiting is List) {
      for (final item in rawAwaiting) {
        if (item is String && item.isNotEmpty) awaiting.add(item);
      }
    }
    return PendingPinReconcileIntent(
      gen: gen,
      unhidePinKeys: Set<String>.unmodifiable(unhide),
      awaitingObservationPinKeys: Set<String>.unmodifiable(awaiting),
    );
  }
}

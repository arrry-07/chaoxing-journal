import 'dart:convert';

import 'package:crypto/crypto.dart';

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

/// Thrown when quarantining a doubtful active scope or unproven legacy archive
/// exceeds the 4-slot unverified recovery quota for [blockedOwnerHash].
class QuarantineSlotFullException extends StateError {
  QuarantineSlotFullException(this.blockedOwnerHash, super.message);

  final String blockedOwnerHash;
}

/// Durable intent persisted before committing reconciled cloud settings after
/// a rollback so any crash between cloud settings commit and journal unhide
/// completes forward without reversing authoritative cloud pins.
///
/// Stage I writes only [stagedGen]/[stagedUnhidePinKeys]/
/// [stagedAwaitingObservationPinKeys]. Stage II atomically promotes staged keys
/// into committed [unhidePinKeys]/[awaitingObservationPinKeys] only after the
/// settings CAS commit succeeds, so a crash or CAS rejection after Stage I can
/// never trigger a phantom unhide.
class PendingPinReconcileIntent {
  const PendingPinReconcileIntent({
    required this.gen,
    this.unhidePinKeys = const <String>{},
    this.awaitingObservationPinKeys = const <String>{},
    this.stagedGen,
    this.stagedUnhidePinKeys = const <String>{},
    this.stagedAwaitingObservationPinKeys = const <String>{},
    this.stagedPreCommitDigest,
    this.stagedCommitDigest,
  });

  final int gen;
  final Set<String> unhidePinKeys;
  final Set<String> awaitingObservationPinKeys;
  final int? stagedGen;
  final Set<String> stagedUnhidePinKeys;
  final Set<String> stagedAwaitingObservationPinKeys;
  final String? stagedPreCommitDigest;
  final String? stagedCommitDigest;

  bool get hasCommitted =>
      unhidePinKeys.isNotEmpty || awaitingObservationPinKeys.isNotEmpty;

  bool get hasStaged =>
      stagedUnhidePinKeys.isNotEmpty ||
      stagedAwaitingObservationPinKeys.isNotEmpty;

  bool get isEmpty => !hasCommitted && !hasStaged;

  static const Object _unset = Object();

  PendingPinReconcileIntent copyWith({
    int? gen,
    Set<String>? unhidePinKeys,
    Set<String>? awaitingObservationPinKeys,
    Object? stagedGen = _unset,
    Set<String>? stagedUnhidePinKeys,
    Set<String>? stagedAwaitingObservationPinKeys,
    Object? stagedPreCommitDigest = _unset,
    Object? stagedCommitDigest = _unset,
  }) => PendingPinReconcileIntent(
    gen: gen ?? this.gen,
    unhidePinKeys: unhidePinKeys ?? this.unhidePinKeys,
    awaitingObservationPinKeys:
        awaitingObservationPinKeys ?? this.awaitingObservationPinKeys,
    stagedGen: identical(stagedGen, _unset)
        ? this.stagedGen
        : stagedGen as int?,
    stagedUnhidePinKeys: stagedUnhidePinKeys ?? this.stagedUnhidePinKeys,
    stagedAwaitingObservationPinKeys:
        stagedAwaitingObservationPinKeys ??
        this.stagedAwaitingObservationPinKeys,
    stagedPreCommitDigest: identical(stagedPreCommitDigest, _unset)
        ? this.stagedPreCommitDigest
        : stagedPreCommitDigest as String?,
    stagedCommitDigest: identical(stagedCommitDigest, _unset)
        ? this.stagedCommitDigest
        : stagedCommitDigest as String?,
  );

  Map<String, Object?> toJson() => <String, Object?>{
    'gen': gen,
    'unhidePinKeys': unhidePinKeys.toList()..sort(),
    'awaitingObservationPinKeys': awaitingObservationPinKeys.toList()..sort(),
    if (stagedGen != null) 'stagedGen': stagedGen,
    if (stagedUnhidePinKeys.isNotEmpty)
      'stagedUnhidePinKeys': stagedUnhidePinKeys.toList()..sort(),
    if (stagedAwaitingObservationPinKeys.isNotEmpty)
      'stagedAwaitingObservationPinKeys':
          stagedAwaitingObservationPinKeys.toList()..sort(),
    if (stagedPreCommitDigest != null)
      'stagedPreCommitDigest': stagedPreCommitDigest,
    if (stagedCommitDigest != null) 'stagedCommitDigest': stagedCommitDigest,
  };

  static PendingPinReconcileIntent? tryFromJson(Object? raw) {
    if (raw is! Map) return null;
    final gen = raw['gen'];
    if (gen is! int || gen <= 0) return null;
    Set<String> readSet(Object? value) {
      final out = <String>{};
      if (value is List) {
        for (final item in value) {
          if (item is String && item.isNotEmpty) out.add(item);
        }
      }
      return Set<String>.unmodifiable(out);
    }

    final stagedGenRaw = raw['stagedGen'];
    if (stagedGenRaw != null && (stagedGenRaw is! int || stagedGenRaw <= 0)) {
      return null;
    }
    final preDigest = raw['stagedPreCommitDigest'];
    if (preDigest != null && (preDigest is! String || preDigest.isEmpty)) {
      return null;
    }
    final commitDigest = raw['stagedCommitDigest'];
    if (commitDigest != null &&
        (commitDigest is! String || commitDigest.isEmpty)) {
      return null;
    }
    return PendingPinReconcileIntent(
      gen: gen,
      unhidePinKeys: readSet(raw['unhidePinKeys']),
      awaitingObservationPinKeys: readSet(raw['awaitingObservationPinKeys']),
      stagedGen: stagedGenRaw as int?,
      stagedUnhidePinKeys: readSet(raw['stagedUnhidePinKeys']),
      stagedAwaitingObservationPinKeys: readSet(
        raw['stagedAwaitingObservationPinKeys'],
      ),
      stagedPreCommitDigest: preDigest as String?,
      stagedCommitDigest: commitDigest as String?,
    );
  }

  static String computeSettingsCommitDigest({
    required String? pinsRaw,
    required String? coursesRaw,
    required String? settingsMetaRaw,
  }) => sha256
      .convert(
        utf8.encode(
          jsonEncode(<Object?>[pinsRaw, coursesRaw, settingsMetaRaw]),
        ),
      )
      .toString();
}

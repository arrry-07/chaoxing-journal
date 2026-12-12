import 'dart:convert';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:journal_core/journal_core.dart';
import 'package:journal_data/journal_data.dart';

import 'account_switch_recovery_codec.dart';

/// Storage-handle-free adapter allowing [AccountSwitchRecoveryMachine] to drive
/// the W0..W9 state machine without referencing platform storage types directly.
abstract interface class ScopedPrefDriver {
  Object? readRaw(String key);
  String? readString(String key);
  bool hasKey(String key);
  Set<String> allKeys();
  Future<bool> putString(String key, String value);
  Future<bool> deleteKey(String key);
  Future<void> writeVerified(String key, String value, String failureMessage);
  Future<void> removeVerified(String key);
  Future<void> restoreScope(Map<String, dynamic> snapshot);
  Future<void> backupDamagedSwitchRaw(Object pending);
  void refreshCheckpointRecovery({bool includePending = false});
  void clearVerifiedCache();
}

/// Snapshot of recovery status computed by [AccountSwitchRecoveryMachine].
typedef RecoveryStatusSummary = ({
  bool hasActiveScopeFence,
  String? unverifiedRecoveryAccount,
  String? checkpointRecoveryFingerprint,
});

/// Forward-quarantine account-switch state machine (W0..W9), provenance fence,
/// per-account ack/dismiss protocol, and rollback reconciliation persistence.
///
/// Strictly free of platform storage handle types and raw reload calls.
abstract final class AccountSwitchRecoveryMachine {
  static const String _ownerKey = StorageKeyRegistry.journalAccountOwner;
  static const String _switchKey = StorageKeyRegistry.journalAccountSwitch;
  static const String _switchRecoveryKey =
      StorageKeyRegistry.journalAccountSwitchRecoveryBackup;
  static const String _switchRecoveryHistoryKey =
      StorageKeyRegistry.journalAccountSwitchRecoveryBackups;
  static const String _switchRecoveryOwnerKey =
      StorageKeyRegistry.journalAccountSwitchRecoveryOwner;
  static const String _recoveryStateKey =
      StorageKeyRegistry.journalAccountSwitchRecoveryStateV1;
  static const String _archivePrefix =
      StorageKeyRegistry.journalAccountArchivePrefix;
  // A proven active scope may coexist with a damaged same-owner archive.
  // Both slots belong to the archive key family and are cleared together.
  static const String _retainedArchivePrefix = '${_archivePrefix}retained_';
  static String _archiveKey(ScopedPrefDriver d, String owner) {
    final retained = '$_retainedArchivePrefix$owner';
    return d.hasKey(retained) ? retained : '$_archivePrefix$owner';
  }

  static String _archiveOwner(String key) => key.substring(
    key.startsWith(_retainedArchivePrefix)
        ? _retainedArchivePrefix.length
        : _archivePrefix.length,
  );

  static const String _unverifiedActivePrefix =
      StorageKeyRegistry.journalAccountUnverifiedActivePrefix;
  static const String _unverifiedHistoryPrefix =
      StorageKeyRegistry.journalAccountUnverifiedHistoryPrefix;
  static const String _syncWatermarkKey = StorageKeyRegistry.syncWatermarksV1;
  static final List<String> _scopedKeys = StorageKeyRegistry.scopedKeys;
  static final List<String> _retiredScopedKeys =
      StorageKeyRegistry.retiredAccountScopedKeys;
  static const String _unclaimed = 'unclaimed';

  static String _owner(String account) => AccountIdentity.hash(account);

  static List<String> unionOwner(List<String> existing, String owner) =>
      existing.contains(owner) ? existing : <String>[...existing, owner];

  static ({bool corrupted, AccountSwitchRecoveryState state}) tryDecodeState(
    ScopedPrefDriver d,
  ) => AccountSwitchRecoveryState.tryDecode(d.readRaw(_recoveryStateKey));

  static Set<String> _archiveOwners(ScopedPrefDriver d) {
    final owners = <String>{};
    for (final key in d.allKeys()) {
      if (!key.startsWith(_archivePrefix)) continue;
      final raw = d.readRaw(key);
      if (raw == null || raw == '') continue;
      final suffix = _archiveOwner(key);
      if (suffix == _unclaimed) {
        final vals = AccountSwitchRecoveryCodec.extractValuesMap(raw);
        if (vals != null && vals.isEmpty) continue;
      }
      owners.add(suffix);
    }
    return owners;
  }

  static bool hasAnyNonEmptyArchive(ScopedPrefDriver d) =>
      _archiveOwners(d).isNotEmpty;

  static bool _hasMultiAccountArchiveEvidence(ScopedPrefDriver d) {
    final archiveOwners = _archiveOwners(d);
    if (archiveOwners.isEmpty) return false;
    final rawOwner = d.readString(_ownerKey);
    return rawOwner == null ||
        archiveOwners.length >= 2 ||
        archiveOwners.any((owner) => owner != rawOwner);
  }

  static bool _hasAnyScopedBusinessData(ScopedPrefDriver d) {
    for (final key in _scopedKeys) {
      if (!_retiredScopedKeys.contains(key) && d.hasKey(key)) return true;
    }
    return false;
  }

  static bool _hasPhysicalRecoveryMarker(ScopedPrefDriver d) =>
      d.hasKey(_recoveryStateKey) || _hasPhysicalSwitchMarker(d);

  static bool _hasPhysicalSwitchMarker(ScopedPrefDriver d) =>
      d.hasKey(_switchKey) ||
      d.hasKey(_switchRecoveryKey) ||
      d.hasKey(_switchRecoveryHistoryKey) ||
      d.hasKey(_switchRecoveryOwnerKey) ||
      d.hasKey(StorageKeyRegistry.journalAccountSwitchRecoveryScopes);

  static bool _canBindLegacySingleAccount(ScopedPrefDriver d, String owner) {
    if (_hasPhysicalRecoveryMarker(d) || !_hasAnyScopedBusinessData(d)) {
      return false;
    }
    const defaultArchive = '$_archivePrefix$_unclaimed';
    for (final key in d.allKeys()) {
      if ((key.startsWith(_archivePrefix) && key != defaultArchive) ||
          key.startsWith(_unverifiedActivePrefix) ||
          key.startsWith(_unverifiedHistoryPrefix)) {
        return false;
      }
    }
    return AccountSwitchRecoveryCodec.isLegacyDefaultUnclaimedArchive(
          d.readRaw(defaultArchive),
        ) &&
        AccountSwitchRecoveryCodec.legacyCloudBindingMatches(
          owner,
          d.readRaw(StorageKeyRegistry.cloudSyncMetaV1),
          d.readRaw(StorageKeyRegistry.cloudSyncSettingsMetaV1),
        );
  }

  static bool _canConsiderSettledArchive(
    ScopedPrefDriver d,
    AccountSwitchRecoveryState state,
    String target,
    String? previous,
  ) {
    final entry = state.accounts[target];
    final settledGen = state.settledGen;
    return previous == target &&
        d.readRaw(_ownerKey) == target &&
        state.activeScopeProvenanceOwner == target &&
        state.settledOwner == target &&
        settledGen != null &&
        settledGen <= state.nextGen &&
        state.pendingOwner == null &&
        state.pendingGen == null &&
        state.quarantinedGen == null &&
        state.pendingPurgeArchiveOwner == null &&
        state.blockedSlotOwner == null &&
        state.settledLegacyMarkerOwner == null &&
        state.rawBackupPendingOwners.isEmpty &&
        state.accounts.length == 1 &&
        entry != null &&
        entry.requiresRecoveryAck &&
        entry.pendingSanitizeGen == null &&
        entry.sanitizedGen == null &&
        entry.awaitingSettingsReconcileGen == null &&
        entry.rollbackBaseline == null &&
        entry.pendingPinReconcileIntent == null &&
        !_hasPhysicalSwitchMarker(d) &&
        d.readRaw(_recoveryStateKey) == state.encode();
  }

  static bool _provenSettledArchiveForEmptyScope(
    ScopedPrefDriver d,
    String target,
    Object archiveRaw,
    Map<String, dynamic> archive,
  ) {
    for (final key in _scopedKeys) {
      if (d.hasKey(key) &&
          !AccountSwitchRecoveryCodec.isUnchangedLegacyReminder(
            key,
            d.readRaw(key),
            archive,
          )) {
        return false;
      }
    }
    const defaultArchive = '$_archivePrefix$_unclaimed';
    final archiveKey = '$_archivePrefix$target';
    final primaryKey = '$_unverifiedActivePrefix$target';
    final historyKey = '$_unverifiedHistoryPrefix$target';
    for (final key in d.allKeys()) {
      if (key.startsWith(_archivePrefix) && key != archiveKey) {
        if (key != defaultArchive ||
            !AccountSwitchRecoveryCodec.isLegacyDefaultUnclaimedArchive(
              d.readRaw(key),
            )) {
          return false;
        }
      }
      if ((key.startsWith(_unverifiedActivePrefix) && key != primaryKey) ||
          (key.startsWith(_unverifiedHistoryPrefix) && key != historyKey)) {
        return false;
      }
    }
    return AccountSwitchRecoveryCodec.matchesTrustedQuarantinedScope(
      owner: target,
      rawArchive: archiveRaw,
      archive: archive,
      rawPrimary: d.readRaw(primaryKey),
      rawHistory: d.readRaw(historyKey),
    );
  }

  static bool _hasDoubtfulActiveData(ScopedPrefDriver d) {
    final decoded = tryDecodeState(d);
    if (decoded.corrupted) return true;
    final state = decoded.state;
    if (state.pendingOwner != null) return true;
    final rawOwner = d.readString(_ownerKey);
    final recoveryOwner = d.readString(_switchRecoveryOwnerKey);
    final hasAnyArchive = hasAnyNonEmptyArchive(d);
    final multi = _hasMultiAccountArchiveEvidence(d);
    if (recoveryOwner != null &&
        state.settledLegacyMarkerOwner != recoveryOwner) {
      if (rawOwner == null) {
        if (hasAnyArchive) return true;
      } else if (recoveryOwner == rawOwner && multi) {
        return true;
      }
    }
    if (hasAnyArchive && _hasAnyScopedBusinessData(d)) {
      if (state.activeScopeProvenanceOwner == null ||
          (rawOwner != null && state.activeScopeProvenanceOwner != rawOwner)) {
        return true;
      }
    }
    return false;
  }

  static bool hasUnresolvedDoubtfulActiveScope(ScopedPrefDriver d) {
    final decoded = tryDecodeState(d);
    if (decoded.corrupted) return true;
    if (decoded.state.blockedSlotOwner != null) return true;
    return _hasDoubtfulActiveData(d);
  }

  static bool canReadActiveScope(ScopedPrefDriver d, {String? account}) {
    if (d.hasKey(_switchKey) || hasUnresolvedDoubtfulActiveScope(d)) {
      return false;
    }
    if (account == null) return true;
    return account.trim().isNotEmpty &&
        d.readString(_ownerKey) == _owner(account);
  }

  static bool hasQuarantineOrRecoveryZone(ScopedPrefDriver d) {
    if (d.hasKey(_switchKey) ||
        hasUnresolvedDoubtfulActiveScope(d) ||
        d.hasKey(_switchRecoveryKey) ||
        d.hasKey(_switchRecoveryHistoryKey)) {
      return true;
    }
    for (final key in d.allKeys()) {
      if (key.startsWith(_unverifiedActivePrefix) ||
          key.startsWith(_unverifiedHistoryPrefix)) {
        return true;
      }
      if (key.startsWith(_archivePrefix)) {
        final suffix = _archiveOwner(key);
        if (!AccountSwitchRecoveryCodec.isTrustedWellFormedArchiveRaw(
          d.readRaw(key),
          suffix,
        )) {
          return true;
        }
      }
    }
    final decoded = tryDecodeState(d);
    return decoded.corrupted || decoded.state.hasAnyUnfinishedRecoveryLifecycle;
  }

  static RecoveryStatusSummary computeRecoveryStatus(
    ScopedPrefDriver d, {
    bool includePending = false,
  }) {
    final decodedState = tryDecodeState(d);
    final state = decodedState.state;
    final rawOwner = d.readRaw(_ownerKey);
    final currentOwner = rawOwner is String ? rawOwner : null;
    final effectiveOwner =
        state.blockedSlotOwner ?? currentOwner ?? state.pendingOwner;
    final hasUnverified =
        effectiveOwner != null &&
        effectiveOwner != _unclaimed &&
        (d.hasKey('$_unverifiedActivePrefix$effectiveOwner') ||
            d.hasKey('$_unverifiedHistoryPrefix$effectiveOwner'));
    final unverifiedAccount = hasUnverified ? effectiveOwner : null;

    final fenced = d.hasKey(_switchKey) || hasUnresolvedDoubtfulActiveScope(d);

    final ownerOwnsRawBackup =
        state.rawBackupPendingOwners.isEmpty ||
        (currentOwner != null &&
            state.rawBackupPendingOwners.contains(currentOwner));
    final visiblePrimary = ownerOwnsRawBackup
        ? d.readRaw(_switchRecoveryKey)
        : null;
    final visibleHistory = ownerOwnsRawBackup
        ? d.readRaw(_switchRecoveryHistoryKey)
        : null;
    final pending = (includePending || fenced) ? d.readRaw(_switchKey) : null;
    final requiresAck =
        currentOwner != null &&
        state.accounts[currentOwner]?.requiresRecoveryAck == true;
    final needsRecovery =
        decodedState.corrupted ||
        fenced ||
        requiresAck ||
        visiblePrimary != null ||
        pending != null;

    if (!needsRecovery) {
      return (
        hasActiveScopeFence: fenced,
        unverifiedRecoveryAccount: unverifiedAccount,
        checkpointRecoveryFingerprint: null,
      );
    }
    final unverifiedPrimary =
        effectiveOwner != null && effectiveOwner != _unclaimed
        ? d.readRaw('$_unverifiedActivePrefix$effectiveOwner')
        : null;
    final unverifiedHistory =
        effectiveOwner != null && effectiveOwner != _unclaimed
        ? d.readRaw('$_unverifiedHistoryPrefix$effectiveOwner')
        : null;
    return (
      hasActiveScopeFence: fenced,
      unverifiedRecoveryAccount: unverifiedAccount,
      checkpointRecoveryFingerprint:
          AccountSwitchRecoveryCodec.computeAckFingerprint(
            currentOwner: currentOwner ?? effectiveOwner,
            visiblePrimary: visiblePrimary,
            visibleHistory: visibleHistory,
            pendingSwitch: pending,
            unverifiedPrimary: unverifiedPrimary,
            unverifiedHistory: unverifiedHistory,
            requiresRecoveryAck: requiresAck,
          ),
    );
  }

  static CheckpointRecoveryCopies? buildRecoveryCopies(
    ScopedPrefDriver d,
    String owner,
  ) {
    final state = tryDecodeState(d).state;
    final currentOwner = d.readString(_ownerKey);
    if (currentOwner != owner &&
        state.pendingOwner != owner &&
        state.blockedSlotOwner != owner) {
      return null;
    }
    final ownerOwnsRawBackup =
        state.rawBackupPendingOwners.isEmpty ||
        state.rawBackupPendingOwners.contains(owner);
    final visiblePrimary = ownerOwnsRawBackup
        ? d.readRaw(_switchRecoveryKey)
        : null;
    final visibleHistory = ownerOwnsRawBackup
        ? d.readRaw(_switchRecoveryHistoryKey)
        : null;
    final active = d.readRaw('$_unverifiedActivePrefix$owner');
    final activeHistory = d.readRaw('$_unverifiedHistoryPrefix$owner');
    final archived =
        (active == null &&
            activeHistory == null &&
            visiblePrimary == null &&
            visibleHistory == null)
        ? null
        : d.readRaw('$_archivePrefix$owner');
    return AccountSwitchRecoveryCodec.buildRecoveryCopies(
      owner: owner,
      visiblePrimary: visiblePrimary,
      visibleHistory: visibleHistory,
      active: active,
      activeHistoryRaw: activeHistory,
      archived: archived,
      pending: d.readRaw(_switchKey),
    );
  }

  static Map<String, dynamic> _collectActiveScopedValues(ScopedPrefDriver d) =>
      <String, dynamic>{
        for (final key in _scopedKeys)
          if (!_retiredScopedKeys.contains(key) && d.hasKey(key))
            key: d.readRaw(key),
      };

  static Future<void> _require(Future<bool> write) async {
    if (!await write) throw StateError('未能保存账号本机记录，原记录已保留');
  }

  static Future<void> _quarantineSnapshot(
    ScopedPrefDriver d, {
    required String slotOwner,
    required Map<String, dynamic> snapshot,
  }) async {
    final values = snapshot['values'];
    if (values is! Map<String, dynamic> || values.isEmpty) return;
    final encoded = jsonEncode(snapshot);
    if (utf8.encode(encoded).length >
        AccountSwitchRecoveryCodec.maxRecoveryValueBytes) {
      throw const LocalStorageWriteException('待核对本机快照超过 4 MiB 上限，已冻结原件');
    }
    final primaryKey = '$_unverifiedActivePrefix$slotOwner';
    final historyKey = '$_unverifiedHistoryPrefix$slotOwner';
    final primaryRaw = d.readString(primaryKey);
    final rawHistory = AccountSwitchRecoveryCodec.decodeUnverifiedHistory(
      d.readRaw(historyKey),
    );
    if (rawHistory == null) {
      throw StateError('待核对历史副本格式损坏，已冻结原件');
    }
    final seenHistory = <String>{if (primaryRaw != null) primaryRaw};
    final history = <String>[
      for (final item in rawHistory)
        if (seenHistory.add(item)) item,
    ];
    if (AccountSwitchRecoveryCodec.hasMatchingUnverifiedSlot(
      primaryRaw: primaryRaw,
      historyRaw: history,
      candidateValues: values,
    )) {
      if (history.length != rawHistory.length) {
        if (history.isEmpty) {
          await d.removeVerified(historyKey);
        } else {
          await d.writeVerified(
            historyKey,
            AccountSwitchRecoveryCodec.encodeUnverifiedHistory(history),
            '待核对历史副本去重修复失败',
          );
        }
      }
      return;
    }
    if (!d.hasKey(primaryKey)) {
      await d.writeVerified(primaryKey, encoded, '待核对本机副本保存失败');
      return;
    }
    if (history.length >=
        AccountSwitchRecoveryCodec.maxAdditionalRecoveryBackups) {
      throw QuarantineSlotFullException(
        slotOwner,
        '待核对本机副本已达上限（4 份），请先清理旧副本后再试',
      );
    }
    await d.writeVerified(
      historyKey,
      AccountSwitchRecoveryCodec.encodeUnverifiedHistory(<String>[
        ...history,
        encoded,
      ]),
      '待核对历史副本保存失败',
    );
  }

  static Future<void> _deactivateToUnownedState(
    ScopedPrefDriver d,
    AccountSwitchRecoveryState nextState,
  ) async {
    await _require(
      d.putString(
        _switchKey,
        jsonEncode(<String, Object?>{
          'owner': null,
          'values': <String, Object?>{},
        }),
      ),
    );
    await d.restoreScope(<String, dynamic>{
      'owner': null,
      'values': <String, dynamic>{},
    });
    if (d.hasKey(_syncWatermarkKey)) {
      await d.removeVerified(_syncWatermarkKey);
    }
    await d.writeVerified(_recoveryStateKey, nextState.encode(), '隔离冻结状态保存失败');
    await d.removeVerified(_switchKey);
    d.clearVerifiedCache();
    d.refreshCheckpointRecovery(includePending: true);
  }

  static Future<void> _completeForwardQuarantine(
    ScopedPrefDriver d,
    Map<String, dynamic> checkpoint,
  ) async {
    final gen = checkpoint['gen'] as int;
    final targetOwner = checkpoint['owner'] as String;
    final sourceOwner = checkpoint['sourceOwner'] as String;
    final sanitizedTarget = checkpoint['sanitizedTarget'] == true;
    final targetRequiresAck = checkpoint['targetRequiresRecoveryAck'] == true;
    final cleanSanitizeSwitch = checkpoint['cleanSanitizeSwitch'] == true;
    final legacyMarkerOwner = checkpoint['legacyMarkerOwner'] as String?;
    final rollbackTargets = <String>[
      if (checkpoint['rollbackTargets'] is List)
        for (final item in checkpoint['rollbackTargets'] as List)
          if (item is String && item.isNotEmpty) item,
    ];
    final purgeOwners = <String>[
      if (checkpoint['purgeUnprovenArchiveOwners'] is List)
        for (final item in checkpoint['purgeUnprovenArchiveOwners'] as List)
          if (item is String && item.isNotEmpty) item,
    ];
    final targetBaseline = SettingsRollbackBaseline.tryFromJson(
      checkpoint['targetRollbackBaseline'],
    );
    final values = Map<String, dynamic>.of(
      checkpoint['values'] as Map<String, dynamic>,
    );

    // W6: purge quarantined unproven archives & forward-overwrite 57 keys + owner.
    for (final owner in purgeOwners) {
      // A retained scope was created specifically to leave the primary intact.
      if (d.hasKey('$_retainedArchivePrefix$owner')) continue;
      final key = '$_archivePrefix$owner';
      if (d.hasKey(key)) await d.removeVerified(key);
    }
    d.clearVerifiedCache();
    await d.restoreScope(<String, dynamic>{
      'owner': targetOwner,
      'values': values,
    });
    if (d.hasKey(_syncWatermarkKey)) {
      await d.removeVerified(_syncWatermarkKey);
    }

    // W7: persist settled state & per-account ack / sanitize flags BEFORE W8.
    final decodedState = tryDecodeState(d);
    if (decodedState.corrupted) {
      throw const LocalStorageWriteException('恢复状态记录已损坏，无法完成结案');
    }
    var state = decodedState.state;
    if (cleanSanitizeSwitch) {
      final existingTarget = state.accounts[targetOwner];
      if (state.activeScopeProvenanceOwner != targetOwner ||
          state.blockedSlotOwner == targetOwner ||
          (sanitizedTarget && existingTarget?.sanitizedGen != gen)) {
        state = state.copyWith(
          pendingOwner: null,
          pendingGen: null,
          quarantinedGen: null,
          pendingPurgeArchiveOwner: null,
          blockedSlotOwner: state.blockedSlotOwner == targetOwner
              ? null
              : state.blockedSlotOwner,
          activeScopeProvenanceOwner: targetOwner,
        );
        if (sanitizedTarget) {
          state = state.updateAccount(
            targetOwner,
            (entry) => entry.copyWith(
              pendingSanitizeGen: null,
              sanitizedGen: gen,
              awaitingSettingsReconcileGen: gen,
              rollbackBaseline: targetBaseline,
            ),
          );
        }
        await d.writeVerified(_recoveryStateKey, state.encode(), '账号切换状态保存失败');
      }
    } else if (state.settledGen != gen) {
      final ackOwner = sourceOwner != _unclaimed ? sourceOwner : targetOwner;
      final markerToSettle =
          legacyMarkerOwner ??
          d.readString(_switchRecoveryOwnerKey) ??
          state.settledLegacyMarkerOwner;
      state = state.copyWith(
        pendingOwner: null,
        pendingGen: null,
        quarantinedGen: null,
        pendingPurgeArchiveOwner: null,
        blockedSlotOwner: null,
        settledOwner: sourceOwner,
        settledGen: gen,
        settledLegacyMarkerOwner: markerToSettle,
        activeScopeProvenanceOwner: targetOwner,
        rawBackupPendingOwners: d.hasKey(_switchRecoveryKey)
            ? unionOwner(state.rawBackupPendingOwners, ackOwner)
            : state.rawBackupPendingOwners,
      );
      state = state.updateAccount(
        ackOwner,
        (entry) => entry.copyWith(
          requiresRecoveryAck: true,
          pendingSanitizeGen:
              (sourceOwner != targetOwner &&
                  sourceOwner != _unclaimed &&
                  rollbackTargets.contains(sourceOwner))
              ? gen
              : entry.pendingSanitizeGen,
        ),
      );
      if (targetRequiresAck || sanitizedTarget) {
        state = state.updateAccount(
          targetOwner,
          (entry) => entry.copyWith(
            requiresRecoveryAck: true,
            pendingSanitizeGen: sanitizedTarget
                ? null
                : entry.pendingSanitizeGen,
            sanitizedGen: sanitizedTarget ? gen : entry.sanitizedGen,
            awaitingSettingsReconcileGen: sanitizedTarget
                ? gen
                : entry.awaitingSettingsReconcileGen,
            rollbackBaseline: sanitizedTarget
                ? targetBaseline
                : entry.rollbackBaseline,
          ),
        );
      }
      await d.writeVerified(_recoveryStateKey, state.encode(), '隔离恢复结案状态保存失败');
    }

    // W8: remove forward checkpoint -> enters S4_SETTLED_AWAITING_ACK.
    await d.removeVerified(_switchKey);
    d.clearVerifiedCache();

    // W9: best-effort cleanup of legacy recovery marker.
    final currentMarker = d.readString(_switchRecoveryOwnerKey);
    if (currentMarker != null &&
        (currentMarker == sourceOwner ||
            currentMarker == _unclaimed ||
            currentMarker == legacyMarkerOwner ||
            currentMarker == targetOwner)) {
      try {
        await d.removeVerified(_switchRecoveryOwnerKey);
      } on LocalStorageWriteException catch (error) {
        debugPrint(
          '[JournalRecovery] checkpoint_marker_clear_failed=1 (${error.runtimeType})',
        );
      }
    }
    d.refreshCheckpointRecovery();
  }

  static Future<void> _restoreTrustedEmptyScope(
    ScopedPrefDriver d,
    AccountSwitchRecoveryState state,
    String target,
    Map<String, dynamic> values,
  ) async {
    final gen = state.nextGen + 1;
    final baseline = AccountSwitchRecoveryCodec.extractRollbackBaseline(values);
    final sanitized = AccountSwitchRecoveryCodec.sanitizeRolledBackScopeOnce(
      values,
      ownerHash: target,
    );
    await d.writeVerified(
      _recoveryStateKey,
      state.copyWith(nextGen: gen).encode(),
      '恢复代次保存失败',
    );
    final forwardJson = AccountSwitchRecoveryCodec.buildQuarantineCheckpoint(
      gen: gen,
      targetOwner: target,
      sourceOwner: target,
      rollbackTargets: <String>[target],
      sanitizedTarget: true,
      targetRollbackBaseline: baseline,
      purgeUnprovenArchiveOwners: const <String>[],
      cleanSanitizeSwitch: true,
      values: sanitized,
    );
    await d.writeVerified(_switchKey, forwardJson, '前向恢复检查点保存失败');
    await _completeForwardQuarantine(
      d,
      jsonDecode(forwardJson) as Map<String, dynamic>,
    );
  }

  static Future<void> activateAccount(
    ScopedPrefDriver d,
    String account, {
    String? previousAccount,
    required Future<void> Function() recoverSameAccountSyncCheckpoint,
  }) async {
    final target = _owner(account);
    final normalizedPrev =
        (previousAccount != null && previousAccount.trim().isNotEmpty)
        ? _owner(previousAccount)
        : null;
    final enteredWithLegacyScope =
        normalizedPrev == target &&
        d.readRaw(_ownerKey) == target &&
        _canBindLegacySingleAccount(d, target);

    // Fail closed if recovery_state_v1 is corrupted.
    var decodedState = tryDecodeState(d);
    if (decodedState.corrupted) {
      final rawCorrupt = d.readRaw(_recoveryStateKey);
      if (rawCorrupt != null && !d.hasKey(_switchRecoveryKey)) {
        await d.backupDamagedSwitchRaw(rawCorrupt);
      }
      d.refreshCheckpointRecovery(includePending: true);
      throw const LocalStorageWriteException('恢复状态记录已损坏，已冻结当前活跃域以保护原数据');
    }

    // Step C may settle a pending settings commit; keep the entry eligibility
    // so the same activation cannot then start an unrelated archive restore.
    final enteredWithSettledScope = _canConsiderSettledArchive(
      d,
      decodedState.state,
      target,
      normalizedPrev,
    );

    // Step B: Resume S3_FORWARD_RESTORING if W5 quarantineRestore is on disk.
    final initialPending = d.readRaw(_switchKey);
    if (initialPending is String) {
      Map<String, dynamic>? decodedPending;
      try {
        final parsed = jsonDecode(initialPending);
        if (parsed is Map<String, dynamic>) decodedPending = parsed;
      } on FormatException {
        decodedPending = null;
      }
      if (decodedPending != null &&
          decodedPending[AccountSwitchRecoveryCodec.quarantineRestoreMarker] ==
              true) {
        try {
          final validated = AccountSwitchRecoveryCodec.validateScope(
            d.readString(_ownerKey),
            decodedPending,
          );
          if (validated.quarantineRestore) {
            await _completeForwardQuarantine(d, decodedPending);
            if (d.readString(_ownerKey) == target) return;
          }
        } on FormatException {
          // Corrupted quarantineRestore payload falls through to Class D W1.
        }
      }
    }

    // Step C: Resolve Class A / Class B same-account sync checkpoints first.
    await recoverSameAccountSyncCheckpoint();

    // Step D: Inspect remaining _switchKey (W0 regular switch vs Class D damaged).
    decodedState = tryDecodeState(d);
    var state = decodedState.state;
    final initialRecoveryOwner = d.readString(_switchRecoveryOwnerKey);
    final hasUnsettledLegacyMarker =
        initialRecoveryOwner != null &&
        state.settledLegacyMarkerOwner != initialRecoveryOwner;
    Map<String, dynamic>? w0DoubtfulBefore;
    String? w0PurgePollutedArchiveOwner;
    var hasClassDDamagedSwitch = false;

    final remainingPending = d.readRaw(_switchKey);
    if (remainingPending != null) {
      Map<String, dynamic>? decodedSwitch;
      try {
        final parsed = remainingPending is String
            ? jsonDecode(remainingPending)
            : null;
        if (parsed is! Map<String, dynamic>) {
          throw const FormatException('本机检查点格式无效');
        }
        AccountSwitchRecoveryCodec.validateScope(
          d.readString(_ownerKey),
          parsed,
        );
        decodedSwitch = parsed;
      } on FormatException {
        hasClassDDamagedSwitch = true;
      }
      if (decodedSwitch != null) {
        if (!hasUnsettledLegacyMarker) {
          d.clearVerifiedCache();
          await d.restoreScope(decodedSwitch);
          if (decodedSwitch.containsKey('hadRecoveryState')) {
            final hadState = decodedSwitch['hadRecoveryState'] == true;
            final priorStateRaw = decodedSwitch['priorRecoveryStateRaw'];
            if (hadState && priorStateRaw is String) {
              await d.writeVerified(
                _recoveryStateKey,
                priorStateRaw,
                '账号切换状态回滚失败',
              );
            } else if (!hadState && d.hasKey(_recoveryStateKey)) {
              await d.removeVerified(_recoveryStateKey);
            }
          }
          await d.removeVerified(_switchKey);
          d.refreshCheckpointRecovery();
          decodedState = tryDecodeState(d);
          state = decodedState.state;
        } else {
          // W0 (Upgrade-U2): legacy switch checkpoint coexists with recovery_owner.
          final beforeOwner = decodedSwitch['owner'] as String?;
          final beforeValues = Map<String, dynamic>.of(
            decodedSwitch['values'] as Map<String, dynamic>,
          );
          final sourceKey = beforeOwner ?? _unclaimed;
          w0DoubtfulBefore = <String, dynamic>{
            'owner': sourceKey,
            'values': beforeValues,
          };
          final rawArchive = d.readRaw(_archiveKey(d, sourceKey));
          if (rawArchive != null &&
              AccountSwitchRecoveryCodec.checkpointValues(
                    rawArchive,
                    sourceKey,
                    requireTrustedProvenance: true,
                    enforceRecoverySizeCap: false,
                  ) ==
                  null &&
              !d.hasKey('$_unverifiedActivePrefix$sourceKey')) {
            final archiveVals = AccountSwitchRecoveryCodec.extractValuesMap(
              rawArchive,
            );
            final strippedBefore = Map<String, dynamic>.of(beforeValues)
              ..remove(_syncWatermarkKey);
            if (archiveVals != null &&
                AccountSwitchRecoveryCodec.valuesEqual(
                  archiveVals,
                  strippedBefore,
                )) {
              w0PurgePollutedArchiveOwner = sourceKey;
            }
          }
        }
      }
    }

    final current = d.readString(_ownerKey);
    final recoveryOwner = d.readString(_switchRecoveryOwnerKey);
    final hasAnyArchive = hasAnyNonEmptyArchive(d);

    // Validate target archive owner and payload shape (CT-04c / P0-03) before touching disk.
    final targetArchiveKey = _archiveKey(d, target);
    final rawTargetArchive = d.readRaw(targetArchiveKey);
    if (targetArchiveKey.startsWith(_retainedArchivePrefix) &&
        !AccountSwitchRecoveryCodec.isTrustedWellFormedArchiveRaw(
          rawTargetArchive,
          target,
        )) {
      throw StateError('账号本机记录归档格式损坏，已保留原件');
    }
    Map<String, dynamic>? decodedTargetArchive;
    if (rawTargetArchive != null) {
      if (rawTargetArchive is! String) {
        throw StateError('账号本机记录归档格式损坏，已保留原件');
      }
      final parsed = jsonDecode(rawTargetArchive);
      if (parsed is! Map<String, dynamic> || parsed['owner'] != target) {
        throw StateError('账号本机记录归属不一致');
      }
      if (parsed['values'] is! Map<String, dynamic>) {
        throw StateError('账号本机记录归档格式损坏，已保留原件');
      }
      decodedTargetArchive = parsed;
    }
    final trustedTargetValues = rawTargetArchive == null
        ? null
        : AccountSwitchRecoveryCodec.checkpointValues(
            rawTargetArchive,
            target,
            requireTrustedProvenance: true,
            enforceRecoverySizeCap: false,
          );
    final targetArchiveUntrusted =
        rawTargetArchive != null && trustedTargetValues == null;
    final candidateOutgoingOwner = (current != null && current != target)
        ? current
        : (current == null && normalizedPrev != null && normalizedPrev != target
              ? normalizedPrev
              : (current == null &&
                        normalizedPrev == null &&
                        _hasAnyScopedBusinessData(d)
                    ? _unclaimed
                    : null));
    final rawOutgoingArchive = candidateOutgoingOwner == null
        ? null
        : d.readRaw(_archiveKey(d, candidateOutgoingOwner));
    final sourceArchiveUntrusted =
        rawOutgoingArchive != null &&
        AccountSwitchRecoveryCodec.checkpointValues(
              rawOutgoingArchive,
              candidateOutgoingOwner == _unclaimed
                  ? ''
                  : candidateOutgoingOwner!,
              requireTrustedProvenance: true,
              enforceRecoverySizeCap: false,
            ) ==
            null;
    final sourceArchiveUnprovenOverwrite =
        rawOutgoingArchive != null &&
        (current == null ||
            state.activeScopeProvenanceOwner != candidateOutgoingOwner);
    final sourceNeedsProtection =
        sourceArchiveUntrusted || sourceArchiveUnprovenOverwrite;
    final hasDoubtfulData =
        hasClassDDamagedSwitch ||
        w0DoubtfulBefore != null ||
        (_hasDoubtfulActiveData(d) &&
            !(enteredWithLegacyScope &&
                current == target &&
                rawTargetArchive == null &&
                !sourceNeedsProtection &&
                _canBindLegacySingleAccount(d, target)));
    final unprovenEmptyActiveWithTargetArchive =
        !_hasAnyScopedBusinessData(d) &&
        trustedTargetValues != null &&
        trustedTargetValues.isNotEmpty &&
        current == target &&
        state.activeScopeProvenanceOwner != target;
    final doubtfulActive =
        hasDoubtfulData || unprovenEmptyActiveWithTargetArchive;

    // --- CLEAN NORMAL PATH ---
    if (!doubtfulActive && !targetArchiveUntrusted && !sourceNeedsProtection) {
      if (current == target) {
        if (enteredWithSettledScope &&
            _canConsiderSettledArchive(d, state, target, normalizedPrev) &&
            rawTargetArchive != null &&
            trustedTargetValues != null &&
            _provenSettledArchiveForEmptyScope(
              d,
              target,
              rawTargetArchive,
              trustedTargetValues,
            )) {
          await _restoreTrustedEmptyScope(
            d,
            state,
            target,
            trustedTargetValues,
          );
          return;
        }
        if (state.activeScopeProvenanceOwner != target ||
            state.blockedSlotOwner != null) {
          state = state.copyWith(
            activeScopeProvenanceOwner: target,
            blockedSlotOwner: null,
          );
          await d.writeVerified(
            _recoveryStateKey,
            state.encode(),
            '账号来源状态保存失败',
          );
        }
        d.refreshCheckpointRecovery();
        return;
      }
      // Pure single-account unclaimed first claim (CT-04b).
      if (current == null &&
          !hasAnyArchive &&
          previousAccount?.trim() == account.trim()) {
        if (recoveryOwner == _unclaimed) {
          await d.writeVerified(_switchRecoveryOwnerKey, target, '检查点恢复标记保存失败');
        }
        await _require(d.putString(_ownerKey, target));
        state = state.copyWith(
          activeScopeProvenanceOwner: target,
          blockedSlotOwner: null,
        );
        if (recoveryOwner != null) {
          state = state
              .copyWith(
                rawBackupPendingOwners: unionOwner(
                  state.rawBackupPendingOwners,
                  target,
                ),
              )
              .updateAccount(
                target,
                (entry) => entry.copyWith(requiresRecoveryAck: true),
              );
        }
        await d.writeVerified(_recoveryStateKey, state.encode(), '账号来源状态保存失败');
        d.refreshCheckpointRecovery();
        return;
      }
      // Clean switch or unclaimed stranger first login (CT-04a).
      final activeValues = _collectActiveScopedValues(d);
      final beforeOwner =
          current ??
          (normalizedPrev != null && normalizedPrev != target
              ? normalizedPrev
              : null);
      final before = <String, dynamic>{
        'owner': beforeOwner,
        'values': activeValues,
      };
      final archivedValues = Map<String, dynamic>.of(activeValues)
        ..remove(_syncWatermarkKey);
      final source = beforeOwner ?? _unclaimed;
      if ((current != null && current != target) || archivedValues.isNotEmpty) {
        await d.writeVerified(
          _archiveKey(d, source),
          AccountSwitchRecoveryCodec.buildTrustedArchive(
            beforeOwner,
            archivedValues,
          ),
          '账号归档保存失败',
        );
      }

      var afterValues = trustedTargetValues == null
          ? <String, dynamic>{}
          : Map<String, dynamic>.of(trustedTargetValues);
      final targetEntry = state.accounts[target];
      final consumeSanitizeGen =
          (trustedTargetValues != null &&
              targetEntry?.pendingSanitizeGen != null &&
              targetEntry?.sanitizedGen != targetEntry?.pendingSanitizeGen)
          ? targetEntry!.pendingSanitizeGen
          : null;
      SettingsRollbackBaseline? rollbackBaseline;
      if (consumeSanitizeGen != null) {
        rollbackBaseline = AccountSwitchRecoveryCodec.extractRollbackBaseline(
          afterValues,
        );
        afterValues = AccountSwitchRecoveryCodec.sanitizeRolledBackScopeOnce(
          afterValues,
          ownerHash: target,
        );
        final forwardCheckpointJson =
            AccountSwitchRecoveryCodec.buildQuarantineCheckpoint(
              gen: consumeSanitizeGen,
              targetOwner: target,
              sourceOwner: source,
              rollbackTargets: <String>[target],
              sanitizedTarget: true,
              targetRollbackBaseline: rollbackBaseline,
              purgeUnprovenArchiveOwners: const <String>[],
              cleanSanitizeSwitch: true,
              values: afterValues,
            );
        await d.writeVerified(_switchKey, forwardCheckpointJson, '前向切换检查点保存失败');
        await _completeForwardQuarantine(
          d,
          jsonDecode(forwardCheckpointJson) as Map<String, dynamic>,
        );
        return;
      }

      final hadRecoveryState = d.hasKey(_recoveryStateKey);
      final priorRecoveryStateRaw = d.readString(_recoveryStateKey);
      final switchCheckpoint = <String, dynamic>{
        ...before,
        'hadRecoveryState': hadRecoveryState,
        if (priorRecoveryStateRaw != null)
          'priorRecoveryStateRaw': priorRecoveryStateRaw,
      };
      final switchCheckpointJson = jsonEncode(switchCheckpoint);
      await _require(d.putString(_switchKey, switchCheckpointJson));
      var removingSwitch = false;
      try {
        await d.restoreScope(<String, dynamic>{
          'owner': target,
          'values': afterValues,
        });
        if (d.hasKey(_syncWatermarkKey)) {
          await _require(d.deleteKey(_syncWatermarkKey));
        }
        final nextState = state.copyWith(
          activeScopeProvenanceOwner: target,
          blockedSlotOwner: null,
        );
        await d.writeVerified(
          _recoveryStateKey,
          nextState.encode(),
          '账号切换状态保存失败',
        );
        removingSwitch = true;
        await d.removeVerified(_switchKey);
        d.clearVerifiedCache();
      } on Object {
        d.clearVerifiedCache();
        if (removingSwitch) {
          await d.writeVerified(
            _switchKey,
            switchCheckpointJson,
            '账号切换检查点恢复失败',
          );
        }
        if (hadRecoveryState && priorRecoveryStateRaw != null) {
          await d.writeVerified(
            _recoveryStateKey,
            priorRecoveryStateRaw,
            '账号切换状态回滚失败',
          );
        } else if (!hadRecoveryState && d.hasKey(_recoveryStateKey)) {
          await d.removeVerified(_recoveryStateKey);
        }
        await d.restoreScope(before);
        await d.removeVerified(_switchKey);
        rethrow;
      }
      d.refreshCheckpointRecovery();
      return;
    }

    // Fast forward-restore when active scope is empty & unstamped while target
    // already holds a trusted non-empty archive (R2-02b).
    if (unprovenEmptyActiveWithTargetArchive &&
        !hasDoubtfulData &&
        !targetArchiveUntrusted &&
        !sourceNeedsProtection) {
      await _restoreTrustedEmptyScope(d, state, target, trustedTargetValues);
      return;
    }

    // --- DOUBTFUL / DAMAGED / UNSTAMPED ARCHIVE FORWARD QUARANTINE (W1..W9) ---
    final source =
        state.pendingOwner ??
        (w0DoubtfulBefore != null
            ? w0DoubtfulBefore['owner'] as String
            : (current ??
                  (recoveryOwner != null && recoveryOwner != _unclaimed
                      ? recoveryOwner
                      : (previousAccount != null &&
                                previousAccount.trim().isNotEmpty
                            ? _owner(previousAccount)
                            : _unclaimed))));

    // W1 + W2a for Class D damaged checkpoint.
    if (hasClassDDamagedSwitch) {
      try {
        await d.backupDamagedSwitchRaw(remainingPending!);
        await d.writeVerified(_switchRecoveryOwnerKey, source, '检查点恢复标记保存失败');
      } on Object catch (error) {
        debugPrint(
          '[JournalRecovery] checkpoint_recovery_deferred=1 (${error.runtimeType})',
        );
        d.refreshCheckpointRecovery(includePending: true);
        if (current == target) return;
        throw const LocalStorageWriteException('未能保存账号本机记录，原记录已保留');
      }

      // W2b single-account named no-archive branch (preserves CT-06).
      if (!hasAnyArchive && current != null && current == target) {
        state = state
            .copyWith(
              activeScopeProvenanceOwner: current,
              settledLegacyMarkerOwner: current,
              rawBackupPendingOwners: unionOwner(
                state.rawBackupPendingOwners,
                current,
              ),
            )
            .updateAccount(
              current,
              (entry) => entry.copyWith(requiresRecoveryAck: true),
            );
        await d.writeVerified(_recoveryStateKey, state.encode(), '恢复状态保存失败');
        await d.removeVerified(_switchKey);
        try {
          await d.removeVerified(_switchRecoveryOwnerKey);
        } on LocalStorageWriteException catch (error) {
          debugPrint(
            '[JournalRecovery] single_account_marker_clear=${error.runtimeType}',
          );
        }
        d.refreshCheckpointRecovery();
        return;
      }
    }

    // Preserve trusted outgoing account when only target archive is unstamped.
    final outgoingIsTrusted =
        !hasDoubtfulData &&
        !sourceNeedsProtection &&
        current != null &&
        current != target &&
        state.activeScopeProvenanceOwner == current;
    if (outgoingIsTrusted) {
      final outgoingValues = _collectActiveScopedValues(d)
        ..remove(_syncWatermarkKey);
      await d.writeVerified(
        _archiveKey(d, current),
        AccountSwitchRecoveryCodec.buildTrustedArchive(current, outgoingValues),
        '账号归档保存失败',
      );
    }

    // W2b: persist pendingGen & pendingOwner when outgoing scope is doubtful
    // (or source archive needs protection). When only target archive is
    // untrusted and outgoing A is trusted, do NOT fence A before checking B's
    // quarantine slot capacity (P1-08).
    final int gen;
    if (outgoingIsTrusted) {
      gen = state.nextGen + 1;
    } else if (state.pendingOwner != null && state.pendingGen != null) {
      gen = state.pendingGen!;
      if (w0PurgePollutedArchiveOwner != null &&
          state.pendingPurgeArchiveOwner != w0PurgePollutedArchiveOwner) {
        state = state.copyWith(
          pendingPurgeArchiveOwner: w0PurgePollutedArchiveOwner,
        );
        await d.writeVerified(
          _recoveryStateKey,
          state.encode(),
          '隔离恢复挂起状态保存失败',
        );
      }
    } else {
      gen = state.nextGen + 1;
      final ackOwner = source != _unclaimed ? source : target;
      state = state.copyWith(
        nextGen: gen,
        pendingOwner: source,
        pendingGen: gen,
        pendingPurgeArchiveOwner:
            w0PurgePollutedArchiveOwner ?? state.pendingPurgeArchiveOwner,
        activeScopeProvenanceOwner: null,
        rawBackupPendingOwners: d.hasKey(_switchRecoveryKey)
            ? unionOwner(state.rawBackupPendingOwners, ackOwner)
            : state.rawBackupPendingOwners,
      );
      await d.writeVerified(_recoveryStateKey, state.encode(), '隔离恢复挂起状态保存失败');
    }

    // W4 BEFORE W3 (P1-06): durably quarantine full W0/doubtful active scope
    // and mark quarantinedGen BEFORE deleting _switchKey so a crash after W3
    // never loses W0's unique before/watermark payload or re-quarantines B.
    if (!outgoingIsTrusted && state.quarantinedGen != gen) {
      final activeValues = w0DoubtfulBefore != null
          ? Map<String, dynamic>.of(
              w0DoubtfulBefore['values'] as Map<String, dynamic>,
            )
          : _collectActiveScopedValues(d);
      final trustedSourceArchive = AccountSwitchRecoveryCodec.checkpointValues(
        d.readRaw(_archiveKey(d, source)),
        source,
        requireTrustedProvenance: true,
        enforceRecoverySizeCap: false,
      );
      final strictlyIdenticalToTrusted =
          trustedSourceArchive != null &&
          !activeValues.containsKey(_syncWatermarkKey) &&
          AccountSwitchRecoveryCodec.valuesEqual(
            activeValues,
            trustedSourceArchive,
          );
      if (activeValues.isNotEmpty && !strictlyIdenticalToTrusted) {
        try {
          await _quarantineSnapshot(
            d,
            slotOwner: source,
            snapshot: <String, dynamic>{
              'owner': source,
              'values': activeValues,
            },
          );
        } on QuarantineSlotFullException {
          state = state.copyWith(blockedSlotOwner: source);
          await d.writeVerified(
            _recoveryStateKey,
            state.encode(),
            '满槽阻塞状态保存失败',
          );
          d.refreshCheckpointRecovery(includePending: true);
          rethrow;
        }
      }
      state = state.copyWith(
        quarantinedGen: gen,
        blockedSlotOwner: state.blockedSlotOwner == source
            ? null
            : state.blockedSlotOwner,
      );
      await d.writeVerified(_recoveryStateKey, state.encode(), '隔离副本完成状态保存失败');
    }

    // W3: remove damaged/legacy _switchKey AFTER W4 is durable -> crashes land in S2.
    if (d.hasKey(_switchKey)) {
      await d.removeVerified(_switchKey);
    }

    // W5: verify target archive (Policy 1A), run one-time sanitize, commit W5.
    final purgeOwnerFromW0 =
        w0PurgePollutedArchiveOwner ?? state.pendingPurgeArchiveOwner;
    final purgeOwners = <String>[
      if (purgeOwnerFromW0 != null) purgeOwnerFromW0,
    ];
    var afterValues = <String, dynamic>{};
    var sanitizedTarget = false;
    var targetRequiresAck = false;
    SettingsRollbackBaseline? targetBaseline;

    if (decodedTargetArchive != null) {
      final rawTargetVals = decodedTargetArchive['values'];
      if (trustedTargetValues == null) {
        if (rawTargetVals is! Map<String, dynamic>) {
          throw StateError('账号本机记录归档格式损坏，已保留原件');
        }
        if (purgeOwnerFromW0 == target) {
          // W4 already durably quarantined the fuller unstripped W0 before
          // snapshot whose stripped copy equals this polluted archive.
          if (!purgeOwners.contains(target)) purgeOwners.add(target);
        } else if (rawTargetVals.isNotEmpty) {
          try {
            await _quarantineSnapshot(
              d,
              slotOwner: target,
              snapshot: <String, dynamic>{
                'owner': target,
                'values': rawTargetVals,
              },
            );
          } on QuarantineSlotFullException {
            state = state.copyWith(
              activeScopeProvenanceOwner: null,
              blockedSlotOwner: target,
            );
            if (outgoingIsTrusted || (current != null && current != target)) {
              await _deactivateToUnownedState(d, state);
            } else {
              await d.writeVerified(
                _recoveryStateKey,
                state.encode(),
                '满槽阻塞状态保存失败',
              );
              d.refreshCheckpointRecovery(includePending: true);
            }
            rethrow;
          } on LocalStorageWriteException {
            if (outgoingIsTrusted) {
              state = state.copyWith(
                nextGen: gen,
                pendingOwner: target,
                pendingGen: gen,
                activeScopeProvenanceOwner: null,
                blockedSlotOwner: null,
              );
              await _deactivateToUnownedState(d, state);
            } else {
              d.refreshCheckpointRecovery(includePending: true);
            }
            rethrow;
          }
          if (!purgeOwners.contains(target)) purgeOwners.add(target);
        } else {
          final onlyKnownMetadataKeys = decodedTargetArchive.keys.every(
            (key) =>
                key == 'owner' ||
                key == 'values' ||
                key == AccountSwitchRecoveryCodec.trustedProvenanceKey,
          );
          if (!onlyKnownMetadataKeys) {
            throw StateError('目标账号归档包含未识别字段，已冻结原件');
          }
          if (!purgeOwners.contains(target)) purgeOwners.add(target);
        }
        targetRequiresAck = true;
      } else {
        final targetEntry = state.accounts[target];
        final needsRollbackSanitize =
            source == target ||
            source == _unclaimed ||
            (targetEntry?.pendingSanitizeGen != null &&
                targetEntry?.sanitizedGen != targetEntry?.pendingSanitizeGen);
        if (needsRollbackSanitize) {
          targetBaseline = AccountSwitchRecoveryCodec.extractRollbackBaseline(
            trustedTargetValues,
          );
          afterValues = AccountSwitchRecoveryCodec.sanitizeRolledBackScopeOnce(
            trustedTargetValues,
            ownerHash: target,
          );
          sanitizedTarget = true;
        } else {
          afterValues = Map<String, dynamic>.of(trustedTargetValues);
        }
      }
    }

    if (outgoingIsTrusted) {
      state = state.copyWith(
        nextGen: gen,
        pendingOwner: target,
        pendingGen: gen,
        quarantinedGen: gen,
        blockedSlotOwner: null,
        activeScopeProvenanceOwner: null,
      );
      await d.writeVerified(_recoveryStateKey, state.encode(), '隔离恢复挂起状态保存失败');
    }

    final rollbackTargets = <String>[
      if (!outgoingIsTrusted &&
          source != target &&
          source != _unclaimed &&
          AccountSwitchRecoveryCodec.checkpointValues(
                d.readRaw(_archiveKey(d, source)),
                source,
                requireTrustedProvenance: true,
                enforceRecoverySizeCap: false,
              ) !=
              null)
        source,
      if (sanitizedTarget) target,
    ];

    final forwardCheckpointJson =
        AccountSwitchRecoveryCodec.buildQuarantineCheckpoint(
          gen: gen,
          targetOwner: target,
          sourceOwner: source,
          rollbackTargets: rollbackTargets,
          sanitizedTarget: sanitizedTarget,
          targetRollbackBaseline: targetBaseline,
          purgeUnprovenArchiveOwners: purgeOwners,
          targetRequiresRecoveryAck: targetRequiresAck,
          legacyMarkerOwner: recoveryOwner,
          values: afterValues,
        );
    await d.writeVerified(_switchKey, forwardCheckpointJson, '前向隔离检查点保存失败');

    // W6..W9
    await _completeForwardQuarantine(
      d,
      jsonDecode(forwardCheckpointJson) as Map<String, dynamic>,
    );
  }

  static Future<void> deactivateActiveScopePreservingRecords(
    ScopedPrefDriver d,
  ) async {
    d.clearVerifiedCache();
    if (d.hasKey(_switchKey) || hasUnresolvedDoubtfulActiveScope(d)) {
      d.refreshCheckpointRecovery(includePending: true);
      return;
    }
    final decodedState = tryDecodeState(d);
    if (decodedState.corrupted) {
      d.refreshCheckpointRecovery(includePending: true);
      return;
    }
    final state = decodedState.state;
    final current = d.readString(_ownerKey);
    if (current != null && state.activeScopeProvenanceOwner == current) {
      final activeValues = _collectActiveScopedValues(d)
        ..remove(_syncWatermarkKey);
      final existingArchiveRaw = d.readRaw('$_archivePrefix$current');
      final existingArchiveProtected =
          existingArchiveRaw != null &&
          !AccountSwitchRecoveryCodec.isTrustedWellFormedArchiveRaw(
            existingArchiveRaw,
            current,
          );
      final retainedKey = '$_retainedArchivePrefix$current';
      final retainedRaw = d.readRaw(retainedKey);
      if (retainedRaw != null &&
          !AccountSwitchRecoveryCodec.isTrustedWellFormedArchiveRaw(
            retainedRaw,
            current,
          )) {
        // Both the damaged retained slot and the live scope may be unique. Let
        // normal pending recovery quarantine the live scope on the next switch.
        final gen = state.nextGen + 1;
        await d.writeVerified(
          _recoveryStateKey,
          state
              .copyWith(nextGen: gen, pendingOwner: current, pendingGen: gen)
              .encode(),
          '退出账号的隔离状态保存失败',
        );
        d.refreshCheckpointRecovery(includePending: true);
        return;
      }
      if (existingArchiveProtected) {
        if (activeValues.isNotEmpty || retainedRaw != null) {
          await d.writeVerified(
            retainedKey,
            AccountSwitchRecoveryCodec.buildTrustedArchive(
              current,
              activeValues,
            ),
            '退出账号的活跃记录保存失败',
          );
          // Unauthenticated readers cannot replay an account checkpoint. The
          // next activation resumes from the empty scope before choosing its archive.
          await d.writeVerified(
            _switchKey,
            jsonEncode({'owner': null, 'values': <String, dynamic>{}}),
            '退出账号的隔离检查点保存失败',
          );
          d.refreshCheckpointRecovery(includePending: true);
          return;
        }
      } else if (existingArchiveRaw != null || activeValues.isNotEmpty) {
        await d.writeVerified(
          _archiveKey(d, current),
          AccountSwitchRecoveryCodec.buildTrustedArchive(current, activeValues),
          '账号归档保存失败',
        );
      }
    }
    await _require(
      d.putString(
        _switchKey,
        jsonEncode(<String, Object?>{
          'owner': null,
          'values': <String, Object?>{},
        }),
      ),
    );
    await d.restoreScope(<String, dynamic>{
      'owner': null,
      'values': <String, dynamic>{},
    });
    await d.writeVerified(
      _recoveryStateKey,
      state.copyWith(activeScopeProvenanceOwner: null).encode(),
      '账号退出状态保存失败',
    );
    await d.removeVerified(_switchKey);
    d.clearVerifiedCache();
    d.refreshCheckpointRecovery();
  }

  static Future<bool> dismissUnverifiedRecoveryCopy(
    ScopedPrefDriver d,
    String account, {
    required int slot,
    required String bundleFingerprint,
    required Future<bool> Function() canCommit,
  }) async {
    if (account.trim().isEmpty || slot < 0 || !await canCommit()) return false;
    final owner = _owner(account);
    final decodedState = tryDecodeState(d);
    if (decodedState.corrupted) return false;
    final state = decodedState.state;
    final currentOwner = d.readString(_ownerKey);
    if (currentOwner != owner &&
        state.pendingOwner != owner &&
        state.blockedSlotOwner != owner) {
      return false;
    }
    final bundle = buildRecoveryCopies(d, owner);
    if (bundle == null || bundle.fingerprint != bundleFingerprint) return false;
    if (!await canCommit()) return false;
    final primaryKey = '$_unverifiedActivePrefix$owner';
    final historyKey = '$_unverifiedHistoryPrefix$owner';
    final primaryRaw = d.readString(primaryKey);
    final rawHistory = AccountSwitchRecoveryCodec.decodeUnverifiedHistory(
      d.readRaw(historyKey),
    );
    if (rawHistory == null) return false;
    final seenHistory = <String>{if (primaryRaw != null) primaryRaw};
    final history = <String>[
      for (final item in rawHistory)
        if (seenHistory.add(item)) item,
    ];
    if (slot == 0) {
      if (primaryRaw == null) return false;
      if (history.isNotEmpty) {
        await d.writeVerified(primaryKey, history.first, '待核对主副本更新失败');
        final rest = history.sublist(1);
        if (rest.isEmpty) {
          await d.removeVerified(historyKey);
        } else {
          await d.writeVerified(
            historyKey,
            AccountSwitchRecoveryCodec.encodeUnverifiedHistory(rest),
            '待核对历史副本更新失败',
          );
        }
      } else {
        if (d.hasKey(historyKey)) {
          await d.removeVerified(historyKey);
        }
        await d.removeVerified(primaryKey);
      }
    } else {
      final histIndex = slot - 1;
      if (histIndex < 0 || histIndex >= history.length) return false;
      final nextHistory = List<String>.of(history)..removeAt(histIndex);
      if (nextHistory.isEmpty) {
        await d.removeVerified(historyKey);
      } else {
        await d.writeVerified(
          historyKey,
          AccountSwitchRecoveryCodec.encodeUnverifiedHistory(nextHistory),
          '待核对历史副本更新失败',
        );
      }
    }
    d.refreshCheckpointRecovery(includePending: true);
    return true;
  }

  static Future<bool> clearCloudCheckpointRecoveryBackup(
    ScopedPrefDriver d,
    String account, {
    required String fingerprint,
    required String? Function() currentAckFingerprint,
    required bool Function() currentNeedsRecovery,
    required Future<void> Function() checkCommit,
  }) async {
    final owner = _owner(account);
    if (d.readString(_ownerKey) != owner) {
      throw StaleSessionWriteException('当前账号已变化，请重新打开备份页面');
    }
    d.refreshCheckpointRecovery(includePending: true);
    if (d.hasKey(_switchKey) || hasUnresolvedDoubtfulActiveScope(d)) {
      return false;
    }
    if (currentAckFingerprint() != fingerprint) return false;
    await checkCommit();
    final decoded = tryDecodeState(d);
    if (decoded.corrupted) return false;
    final state = decoded.state;
    final pendingOwnersSource = state.rawBackupPendingOwners.isNotEmpty
        ? state.rawBackupPendingOwners
        : <String>[
            for (final entry in state.accounts.entries)
              if (entry.value.requiresRecoveryAck) entry.key,
          ];
    final remainingPendingOwners = pendingOwnersSource
        .where((item) => item != owner)
        .toList();
    final otherNeedsAck = state.accounts.entries.any(
      (entry) => entry.key != owner && entry.value.requiresRecoveryAck,
    );
    if (remainingPendingOwners.isEmpty && !otherNeedsAck) {
      for (final key in <String>[
        _switchRecoveryHistoryKey,
        _switchRecoveryKey,
      ]) {
        if (d.hasKey(key)) await d.removeVerified(key);
      }
    }
    final nextState = state
        .copyWith(rawBackupPendingOwners: remainingPendingOwners)
        .updateAccount(
          owner,
          (entry) => entry.copyWith(requiresRecoveryAck: false),
        );
    await d.writeVerified(_recoveryStateKey, nextState.encode(), '检查点恢复确认保存失败');
    d.refreshCheckpointRecovery(includePending: true);
    return !currentNeedsRecovery();
  }

  static String _currentSettingsDiskDigest(ScopedPrefDriver d) =>
      AccountSwitchRecoveryCodec.computeSettingsCommitDigest(
        pinsRaw: d.readString(StorageKeyRegistry.pinnedAssignmentsV2),
        coursesRaw: d.readString(StorageKeyRegistry.courseTermPreferencesV1),
        settingsMetaRaw: d.readString(
          StorageKeyRegistry.cloudSyncSettingsMetaV1,
        ),
      );

  static bool _hasCommittedStagedSettingsOnDisk(
    ScopedPrefDriver d,
    PendingPinReconcileIntent? intent,
  ) {
    if (intent == null ||
        intent.stagedCommitDigest == null ||
        d.hasKey(_switchKey)) {
      return false;
    }
    final currentDigest = _currentSettingsDiskDigest(d);
    return currentDigest == intent.stagedCommitDigest &&
        currentDigest != intent.stagedPreCommitDigest;
  }

  static PendingPinReconcileIntent? _buildPromotedIntent(
    AccountRecoveryEntry entry,
    PendingPinReconcileIntent? intent,
  ) {
    if (intent == null) return null;
    final merged = PendingPinReconcileIntent(
      gen: intent.stagedGen ?? entry.awaitingSettingsReconcileGen ?? intent.gen,
      unhidePinKeys: <String>{
        ...intent.unhidePinKeys,
        ...intent.stagedUnhidePinKeys,
      },
      awaitingObservationPinKeys: <String>{
        ...intent.awaitingObservationPinKeys,
        ...intent.stagedAwaitingObservationPinKeys,
      },
    );
    return merged.isEmpty ? null : merged;
  }

  static SettingsRollbackBaseline? readPendingSettingsRollbackBaseline(
    ScopedPrefDriver d,
    String account,
  ) {
    final decoded = tryDecodeState(d);
    if (decoded.corrupted) return null;
    final entry = decoded.state.accounts[_owner(account)];
    if (entry == null || entry.awaitingSettingsReconcileGen == null) {
      return null;
    }
    if (_hasCommittedStagedSettingsOnDisk(d, entry.pendingPinReconcileIntent)) {
      return null;
    }
    return entry.rollbackBaseline ?? const SettingsRollbackBaseline();
  }

  static PendingPinReconcileIntent? readPendingPinReconcileIntent(
    ScopedPrefDriver d,
    String account,
  ) {
    final decoded = tryDecodeState(d);
    if (decoded.corrupted) return null;
    final entry = decoded.state.accounts[_owner(account)];
    if (entry == null) return null;
    final rawIntent = entry.pendingPinReconcileIntent;
    final effective = _hasCommittedStagedSettingsOnDisk(d, rawIntent)
        ? _buildPromotedIntent(entry, rawIntent)
        : rawIntent;
    return (effective == null || effective.isEmpty) ? null : effective;
  }

  static Future<void> savePendingPinReconcileIntent(
    ScopedPrefDriver d,
    String account,
    PendingPinReconcileIntent intent,
  ) async {
    final decoded = tryDecodeState(d);
    if (decoded.corrupted) {
      throw const LocalStorageWriteException('恢复状态记录已损坏，无法写入置顶对账意图');
    }
    final owner = _owner(account);
    final entry = decoded.state.accounts[owner];
    final realGen =
        entry?.awaitingSettingsReconcileGen ?? intent.stagedGen ?? intent.gen;
    final currentIntent = entry?.pendingPinReconcileIntent;
    final preCommitDigest = intent.hasStaged
        ? (intent.stagedPreCommitDigest ?? _currentSettingsDiskDigest(d))
        : null;
    final updatedIntent = PendingPinReconcileIntent(
      gen: currentIntent?.gen ?? realGen,
      unhidePinKeys: currentIntent?.unhidePinKeys ?? intent.unhidePinKeys,
      awaitingObservationPinKeys:
          currentIntent?.awaitingObservationPinKeys ??
          intent.awaitingObservationPinKeys,
      stagedGen: intent.hasStaged ? realGen : null,
      stagedUnhidePinKeys: intent.stagedUnhidePinKeys,
      stagedAwaitingObservationPinKeys: intent.stagedAwaitingObservationPinKeys,
      stagedPreCommitDigest: preCommitDigest,
      stagedCommitDigest: intent.hasStaged ? intent.stagedCommitDigest : null,
    );
    final next = decoded.state.updateAccount(
      owner,
      (current) => current.copyWith(
        pendingPinReconcileIntent: updatedIntent.isEmpty ? null : updatedIntent,
      ),
    );
    await d.writeVerified(_recoveryStateKey, next.encode(), '置顶对账意图保存失败');
  }

  static Future<void> clearStagedPinReconcileIntent(
    ScopedPrefDriver d,
    String account,
  ) async {
    final decoded = tryDecodeState(d);
    if (decoded.corrupted) return;
    final owner = _owner(account);
    final intent = decoded.state.accounts[owner]?.pendingPinReconcileIntent;
    if (intent == null ||
        (!intent.hasStaged &&
            intent.stagedGen == null &&
            intent.stagedCommitDigest == null)) {
      return;
    }
    final updatedIntent = intent.copyWith(
      stagedGen: null,
      stagedUnhidePinKeys: const <String>{},
      stagedAwaitingObservationPinKeys: const <String>{},
      stagedPreCommitDigest: null,
      stagedCommitDigest: null,
    );
    final next = decoded.state.updateAccount(
      owner,
      (current) => current.copyWith(
        pendingPinReconcileIntent: updatedIntent.isEmpty ? null : updatedIntent,
      ),
    );
    await d.writeVerified(_recoveryStateKey, next.encode(), '暂存置顶意图清理失败');
  }

  static Future<void> promoteStagedPinReconcileAndClearBaseline(
    ScopedPrefDriver d, {
    required String ownerHash,
    bool requireCommittedDigest = false,
  }) async {
    final decoded = tryDecodeState(d);
    if (decoded.corrupted) return;
    final entry = decoded.state.accounts[ownerHash];
    if (entry == null) return;
    final intent = entry.pendingPinReconcileIntent;
    if (requireCommittedDigest &&
        !_hasCommittedStagedSettingsOnDisk(d, intent)) {
      return;
    }
    final hasBaseline =
        entry.awaitingSettingsReconcileGen != null ||
        entry.rollbackBaseline != null;
    final hasStaged =
        intent != null &&
        (intent.hasStaged ||
            intent.stagedGen != null ||
            intent.stagedCommitDigest != null);
    if (!hasBaseline && !hasStaged) return;
    final promoted = _buildPromotedIntent(entry, intent);
    final next = decoded.state.updateAccount(
      ownerHash,
      (current) => current.copyWith(
        awaitingSettingsReconcileGen: null,
        rollbackBaseline: null,
        pendingPinReconcileIntent: promoted,
      ),
    );
    await d.writeVerified(_recoveryStateKey, next.encode(), '回退对账核销失败');
  }

  static Future<void> markSettingsRollbackReconciled(
    ScopedPrefDriver d,
    String account,
  ) => promoteStagedPinReconcileAndClearBaseline(d, ownerHash: _owner(account));

  static Future<void> clearPendingPinUnhideKeys(
    ScopedPrefDriver d,
    String account,
  ) async {
    final decoded = tryDecodeState(d);
    if (decoded.corrupted) return;
    final owner = _owner(account);
    final entry = decoded.state.accounts[owner];
    if (entry == null) return;
    final rawIntent = entry.pendingPinReconcileIntent;
    final autoPromote = _hasCommittedStagedSettingsOnDisk(d, rawIntent);
    final intent = autoPromote
        ? _buildPromotedIntent(entry, rawIntent)
        : rawIntent;
    if (intent == null || intent.unhidePinKeys.isEmpty) return;
    final updatedIntent = intent.copyWith(unhidePinKeys: const <String>{});
    final next = decoded.state.updateAccount(
      owner,
      (current) => current.copyWith(
        awaitingSettingsReconcileGen: autoPromote
            ? null
            : current.awaitingSettingsReconcileGen,
        rollbackBaseline: autoPromote ? null : current.rollbackBaseline,
        pendingPinReconcileIntent: updatedIntent.isEmpty ? null : updatedIntent,
      ),
    );
    await d.writeVerified(_recoveryStateKey, next.encode(), '解隐意图核销失败');
  }

  static Future<void> acknowledgeObservedPinKeys(
    ScopedPrefDriver d,
    String account,
    Set<String> observedPinKeys,
  ) async {
    if (observedPinKeys.isEmpty) return;
    final decoded = tryDecodeState(d);
    if (decoded.corrupted) return;
    final owner = _owner(account);
    final entry = decoded.state.accounts[owner];
    if (entry == null) return;
    final rawIntent = entry.pendingPinReconcileIntent;
    final autoPromote = _hasCommittedStagedSettingsOnDisk(d, rawIntent);
    final intent = autoPromote
        ? _buildPromotedIntent(entry, rawIntent)
        : rawIntent;
    if (intent == null || intent.awaitingObservationPinKeys.isEmpty) return;
    final remaining = intent.awaitingObservationPinKeys.difference(
      observedPinKeys,
    );
    if (!autoPromote &&
        remaining.length == intent.awaitingObservationPinKeys.length) {
      return;
    }
    final updatedIntent = intent.copyWith(
      awaitingObservationPinKeys: remaining,
    );
    final next = decoded.state.updateAccount(
      owner,
      (current) => current.copyWith(
        awaitingSettingsReconcileGen: autoPromote
            ? null
            : current.awaitingSettingsReconcileGen,
        rollbackBaseline: autoPromote ? null : current.rollbackBaseline,
        pendingPinReconcileIntent: updatedIntent.isEmpty ? null : updatedIntent,
      ),
    );
    await d.writeVerified(_recoveryStateKey, next.encode(), '待观测置顶核销失败');
  }
}

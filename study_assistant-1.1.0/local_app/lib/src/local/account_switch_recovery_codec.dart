import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:journal_core/journal_core.dart';
import 'package:journal_data/journal_data.dart';

/// Per-account durable recovery bookkeeping inside
/// `journal_account_switch_recovery_state_v1`.
class AccountRecoveryEntry {
  const AccountRecoveryEntry({
    this.requiresRecoveryAck = false,
    this.pendingSanitizeGen,
    this.sanitizedGen,
    this.awaitingSettingsReconcileGen,
    this.rollbackBaseline,
    this.pendingPinReconcileIntent,
  });

  final bool requiresRecoveryAck;
  final int? pendingSanitizeGen;
  final int? sanitizedGen;
  final int? awaitingSettingsReconcileGen;
  final SettingsRollbackBaseline? rollbackBaseline;
  final PendingPinReconcileIntent? pendingPinReconcileIntent;

  bool get isEmpty =>
      !requiresRecoveryAck &&
      pendingSanitizeGen == null &&
      sanitizedGen == null &&
      awaitingSettingsReconcileGen == null &&
      rollbackBaseline == null &&
      (pendingPinReconcileIntent == null || pendingPinReconcileIntent!.isEmpty);

  bool get hasUnfinishedRecoveryLifecycle =>
      requiresRecoveryAck ||
      (pendingSanitizeGen != null && pendingSanitizeGen != sanitizedGen) ||
      awaitingSettingsReconcileGen != null ||
      rollbackBaseline != null ||
      (pendingPinReconcileIntent != null &&
          !pendingPinReconcileIntent!.isEmpty);

  static const Object _unset = Object();

  AccountRecoveryEntry copyWith({
    bool? requiresRecoveryAck,
    Object? pendingSanitizeGen = _unset,
    Object? sanitizedGen = _unset,
    Object? awaitingSettingsReconcileGen = _unset,
    Object? rollbackBaseline = _unset,
    Object? pendingPinReconcileIntent = _unset,
  }) => AccountRecoveryEntry(
    requiresRecoveryAck: requiresRecoveryAck ?? this.requiresRecoveryAck,
    pendingSanitizeGen: identical(pendingSanitizeGen, _unset)
        ? this.pendingSanitizeGen
        : pendingSanitizeGen as int?,
    sanitizedGen: identical(sanitizedGen, _unset)
        ? this.sanitizedGen
        : sanitizedGen as int?,
    awaitingSettingsReconcileGen:
        identical(awaitingSettingsReconcileGen, _unset)
        ? this.awaitingSettingsReconcileGen
        : awaitingSettingsReconcileGen as int?,
    rollbackBaseline: identical(rollbackBaseline, _unset)
        ? this.rollbackBaseline
        : rollbackBaseline as SettingsRollbackBaseline?,
    pendingPinReconcileIntent: identical(pendingPinReconcileIntent, _unset)
        ? this.pendingPinReconcileIntent
        : pendingPinReconcileIntent as PendingPinReconcileIntent?,
  );

  Map<String, Object?> toJson() => <String, Object?>{
    'requiresRecoveryAck': requiresRecoveryAck,
    if (pendingSanitizeGen != null) 'pendingSanitizeGen': pendingSanitizeGen,
    if (sanitizedGen != null) 'sanitizedGen': sanitizedGen,
    if (awaitingSettingsReconcileGen != null)
      'awaitingSettingsReconcileGen': awaitingSettingsReconcileGen,
    if (rollbackBaseline != null)
      'rollbackBaseline': rollbackBaseline!.toJson(),
    if (pendingPinReconcileIntent != null &&
        !pendingPinReconcileIntent!.isEmpty)
      'pendingPinReconcileIntent': pendingPinReconcileIntent!.toJson(),
  };

  static AccountRecoveryEntry? tryFromJson(Object? raw) {
    if (raw is! Map) return null;
    final ack = raw['requiresRecoveryAck'];
    if (ack != null && ack is! bool) return null;
    final pendingSanitize = raw['pendingSanitizeGen'];
    if (pendingSanitize != null &&
        (pendingSanitize is! int || pendingSanitize <= 0)) {
      return null;
    }
    final sanitized = raw['sanitizedGen'];
    if (sanitized != null && (sanitized is! int || sanitized <= 0)) {
      return null;
    }
    final awaiting = raw['awaitingSettingsReconcileGen'];
    if (awaiting != null && (awaiting is! int || awaiting <= 0)) return null;
    SettingsRollbackBaseline? baseline;
    if (raw.containsKey('rollbackBaseline') &&
        raw['rollbackBaseline'] != null) {
      baseline = SettingsRollbackBaseline.tryFromJson(raw['rollbackBaseline']);
      if (baseline == null) return null;
    }
    PendingPinReconcileIntent? intent;
    if (raw.containsKey('pendingPinReconcileIntent') &&
        raw['pendingPinReconcileIntent'] != null) {
      intent = PendingPinReconcileIntent.tryFromJson(
        raw['pendingPinReconcileIntent'],
      );
      if (intent == null) return null;
    }
    return AccountRecoveryEntry(
      requiresRecoveryAck: ack == true,
      pendingSanitizeGen: pendingSanitize as int?,
      sanitizedGen: sanitized as int?,
      awaitingSettingsReconcileGen: awaiting as int?,
      rollbackBaseline: baseline,
      pendingPinReconcileIntent: intent,
    );
  }
}

/// Unified durable state machine persisted under
/// `StorageKeyRegistry.journalAccountSwitchRecoveryStateV1`.
class AccountSwitchRecoveryState {
  const AccountSwitchRecoveryState({
    this.version = currentVersion,
    this.nextGen = 0,
    this.activeScopeProvenanceOwner,
    this.pendingOwner,
    this.pendingGen,
    this.quarantinedGen,
    this.pendingPurgeArchiveOwner,
    this.blockedSlotOwner,
    this.settledOwner,
    this.settledGen,
    this.settledLegacyMarkerOwner,
    this.rawBackupPendingOwners = const <String>[],
    this.accounts = const <String, AccountRecoveryEntry>{},
  });

  static const int currentVersion = 1;

  final int version;
  final int nextGen;
  final String? activeScopeProvenanceOwner;
  final String? pendingOwner;
  final int? pendingGen;
  final int? quarantinedGen;
  final String? pendingPurgeArchiveOwner;
  final String? blockedSlotOwner;
  final String? settledOwner;
  final int? settledGen;
  final String? settledLegacyMarkerOwner;
  final List<String> rawBackupPendingOwners;
  final Map<String, AccountRecoveryEntry> accounts;

  bool get hasAnyAccountRequiringAck =>
      accounts.values.any((entry) => entry.requiresRecoveryAck);

  bool get hasAnyUnfinishedRecoveryLifecycle =>
      pendingOwner != null ||
      blockedSlotOwner != null ||
      rawBackupPendingOwners.isNotEmpty ||
      accounts.values.any((entry) => entry.hasUnfinishedRecoveryLifecycle);

  static const Object _unset = Object();

  AccountSwitchRecoveryState copyWith({
    int? nextGen,
    Object? activeScopeProvenanceOwner = _unset,
    Object? pendingOwner = _unset,
    Object? pendingGen = _unset,
    Object? quarantinedGen = _unset,
    Object? pendingPurgeArchiveOwner = _unset,
    Object? blockedSlotOwner = _unset,
    Object? settledOwner = _unset,
    Object? settledGen = _unset,
    Object? settledLegacyMarkerOwner = _unset,
    List<String>? rawBackupPendingOwners,
    Map<String, AccountRecoveryEntry>? accounts,
  }) => AccountSwitchRecoveryState(
    version: currentVersion,
    nextGen: nextGen ?? this.nextGen,
    activeScopeProvenanceOwner: identical(activeScopeProvenanceOwner, _unset)
        ? this.activeScopeProvenanceOwner
        : activeScopeProvenanceOwner as String?,
    pendingOwner: identical(pendingOwner, _unset)
        ? this.pendingOwner
        : pendingOwner as String?,
    pendingGen: identical(pendingGen, _unset)
        ? this.pendingGen
        : pendingGen as int?,
    quarantinedGen: identical(quarantinedGen, _unset)
        ? this.quarantinedGen
        : quarantinedGen as int?,
    pendingPurgeArchiveOwner: identical(pendingPurgeArchiveOwner, _unset)
        ? this.pendingPurgeArchiveOwner
        : pendingPurgeArchiveOwner as String?,
    blockedSlotOwner: identical(blockedSlotOwner, _unset)
        ? this.blockedSlotOwner
        : blockedSlotOwner as String?,
    settledOwner: identical(settledOwner, _unset)
        ? this.settledOwner
        : settledOwner as String?,
    settledGen: identical(settledGen, _unset)
        ? this.settledGen
        : settledGen as int?,
    settledLegacyMarkerOwner: identical(settledLegacyMarkerOwner, _unset)
        ? this.settledLegacyMarkerOwner
        : settledLegacyMarkerOwner as String?,
    rawBackupPendingOwners: rawBackupPendingOwners == null
        ? this.rawBackupPendingOwners
        : List<String>.unmodifiable(rawBackupPendingOwners),
    accounts: accounts == null
        ? this.accounts
        : Map<String, AccountRecoveryEntry>.unmodifiable(accounts),
  );

  AccountSwitchRecoveryState updateAccount(
    String owner,
    AccountRecoveryEntry Function(AccountRecoveryEntry current) transform,
  ) {
    final nextAccounts = Map<String, AccountRecoveryEntry>.of(accounts);
    final updated = transform(
      nextAccounts[owner] ?? const AccountRecoveryEntry(),
    );
    if (updated.isEmpty) {
      nextAccounts.remove(owner);
    } else {
      nextAccounts[owner] = updated;
    }
    return copyWith(accounts: nextAccounts);
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'version': currentVersion,
    'nextGen': nextGen,
    'activeScopeProvenanceOwner': activeScopeProvenanceOwner,
    'pendingOwner': pendingOwner,
    'pendingGen': pendingGen,
    if (quarantinedGen != null) 'quarantinedGen': quarantinedGen,
    if (pendingPurgeArchiveOwner != null)
      'pendingPurgeArchiveOwner': pendingPurgeArchiveOwner,
    if (blockedSlotOwner != null) 'blockedSlotOwner': blockedSlotOwner,
    'settledOwner': settledOwner,
    'settledGen': settledGen,
    'settledLegacyMarkerOwner': settledLegacyMarkerOwner,
    'rawBackupPendingOwners': rawBackupPendingOwners,
    'accounts': <String, Object?>{
      for (final entry in accounts.entries)
        if (!entry.value.isEmpty) entry.key: entry.value.toJson(),
    },
  };

  String encode() => jsonEncode(toJson());

  static ({bool corrupted, AccountSwitchRecoveryState state}) tryDecode(
    Object? raw,
  ) {
    if (raw == null) {
      return (corrupted: false, state: const AccountSwitchRecoveryState());
    }
    if (raw is! String || raw.isEmpty) {
      return (corrupted: true, state: const AccountSwitchRecoveryState());
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) {
        return (corrupted: true, state: const AccountSwitchRecoveryState());
      }
      final version = decoded['version'];
      final nextGen = decoded['nextGen'];
      if (version != currentVersion || nextGen is! int || nextGen < 0) {
        return (corrupted: true, state: const AccountSwitchRecoveryState());
      }
      final provenance = decoded['activeScopeProvenanceOwner'];
      final pendingOwner = decoded['pendingOwner'];
      final pendingGen = decoded['pendingGen'];
      final quarantinedGen = decoded['quarantinedGen'];
      final pendingPurgeArchiveOwner = decoded['pendingPurgeArchiveOwner'];
      final blockedSlotOwner = decoded['blockedSlotOwner'];
      final settledOwner = decoded['settledOwner'];
      final settledGen = decoded['settledGen'];
      final settledLegacy = decoded['settledLegacyMarkerOwner'];
      if ((provenance != null && provenance is! String) ||
          (pendingOwner != null && pendingOwner is! String) ||
          (pendingGen != null && (pendingGen is! int || pendingGen <= 0)) ||
          (quarantinedGen != null &&
              (quarantinedGen is! int || quarantinedGen <= 0)) ||
          (pendingPurgeArchiveOwner != null &&
              pendingPurgeArchiveOwner is! String) ||
          (blockedSlotOwner != null && blockedSlotOwner is! String) ||
          (settledOwner != null && settledOwner is! String) ||
          (settledGen != null && (settledGen is! int || settledGen <= 0)) ||
          (settledLegacy != null && settledLegacy is! String)) {
        return (corrupted: true, state: const AccountSwitchRecoveryState());
      }
      final rawPendingOwners = decoded['rawBackupPendingOwners'];
      final pendingOwners = <String>[];
      if (rawPendingOwners != null) {
        if (rawPendingOwners is! List) {
          return (corrupted: true, state: const AccountSwitchRecoveryState());
        }
        for (final item in rawPendingOwners) {
          if (item is! String || item.isEmpty) {
            return (corrupted: true, state: const AccountSwitchRecoveryState());
          }
          if (!pendingOwners.contains(item)) pendingOwners.add(item);
        }
      }
      final rawAccounts = decoded['accounts'];
      final accounts = <String, AccountRecoveryEntry>{};
      if (rawAccounts != null) {
        if (rawAccounts is! Map) {
          return (corrupted: true, state: const AccountSwitchRecoveryState());
        }
        for (final entry in rawAccounts.entries) {
          if (entry.key is! String || (entry.key as String).isEmpty) {
            return (corrupted: true, state: const AccountSwitchRecoveryState());
          }
          final parsed = AccountRecoveryEntry.tryFromJson(entry.value);
          if (parsed == null) {
            return (corrupted: true, state: const AccountSwitchRecoveryState());
          }
          if (!parsed.isEmpty) accounts[entry.key as String] = parsed;
        }
      }
      return (
        corrupted: false,
        state: AccountSwitchRecoveryState(
          version: currentVersion,
          nextGen: nextGen,
          activeScopeProvenanceOwner: provenance as String?,
          pendingOwner: pendingOwner as String?,
          pendingGen: pendingGen as int?,
          quarantinedGen: quarantinedGen as int?,
          pendingPurgeArchiveOwner: pendingPurgeArchiveOwner as String?,
          blockedSlotOwner: blockedSlotOwner as String?,
          settledOwner: settledOwner as String?,
          settledGen: settledGen as int?,
          settledLegacyMarkerOwner: settledLegacy as String?,
          rawBackupPendingOwners: List<String>.unmodifiable(pendingOwners),
          accounts: Map<String, AccountRecoveryEntry>.unmodifiable(accounts),
        ),
      );
    } on FormatException {
      return (corrupted: true, state: const AccountSwitchRecoveryState());
    } on TypeError {
      return (corrupted: true, state: const AccountSwitchRecoveryState());
    }
  }
}

/// Pure codec & validation helpers for account-switch checkpoint recovery,
/// quarantine snapshots, provenance checks, and one-time rollback sanitization.
///
/// Strictly free of platform storage handles so it remains pure Dart logic.
abstract final class AccountSwitchRecoveryCodec {
  static const String notebookCheckpointMarker = 'notebookTransaction';
  static const String settingsCheckpointMarker = 'settingsTransaction';
  static const String quarantineRestoreMarker = 'quarantineRestore';
  static const String trustedProvenanceKey = 'trustedProvenance';
  static const int trustedProvenanceVersion = 1;
  static const int maxRecoveryValueBytes = 4 * 1024 * 1024;
  static const int maxAdditionalRecoveryBackups = 3;

  static final List<String> _scopedKeys = StorageKeyRegistry.scopedKeys;
  static final List<String> _notebookCheckpointKeys =
      StorageKeyRegistry.notebookCheckpointKeys;
  static final List<String> _settingsCheckpointKeys =
      StorageKeyRegistry.settingsCheckpointKeys;
  static const String _pinnedKey = StorageKeyRegistry.pinnedAssignmentIdsV1;
  static const String _pinnedV2Key = StorageKeyRegistry.pinnedAssignmentsV2;
  static const String _notebookKey = StorageKeyRegistry.notebookV1;
  static const String _courseworkStateKey =
      StorageKeyRegistry.localCourseworkStateV1;
  static const String _courseTermPreferencesKey =
      StorageKeyRegistry.courseTermPreferencesV1;
  static const String _cloudSyncMetaKey = StorageKeyRegistry.cloudSyncMetaV1;
  static const String _cloudSettingsMetaKey =
      StorageKeyRegistry.cloudSyncSettingsMetaV1;
  static const String _journalKey = StorageKeyRegistry.chaoxingJournalV2;
  static const String _syncWatermarkKey = StorageKeyRegistry.syncWatermarksV1;

  // Keep the original v2.6.0 insertion order, types, and values. Current
  // reminder defaults can change independently of this physical format.
  static const _legacyDefaultReminderValues = <String, Object>{
    StorageKeyRegistry.autoSyncIntervalMinutes: 240,
    StorageKeyRegistry.backgroundCheckEnabledV1: true,
    StorageKeyRegistry.backgroundCheckIntervalMinutesV1: 240,
    StorageKeyRegistry.notificationListenerEnabledV1: false,
    StorageKeyRegistry.newAssignmentReminderEnabledV1: true,
    StorageKeyRegistry.backgroundCheckLegacyMigrationV1: true,
  };

  static final _legacyDefaultUnclaimedArchive = jsonEncode({
    'owner': null,
    'values': {
      _journalKey:
          '{"schemaVersion":2,"records":[],"hidden":[],"lastSync":null}',
      ..._legacyDefaultReminderValues,
    },
  });

  static bool isLegacyDefaultUnclaimedArchive(Object? raw) =>
      raw == _legacyDefaultUnclaimedArchive;

  static bool isUnchangedLegacyReminder(
    String key,
    Object? active,
    Map<String, dynamic> archive,
  ) {
    final expected = _legacyDefaultReminderValues[key];
    return expected != null &&
        active.runtimeType == expected.runtimeType &&
        active == expected &&
        archive[key].runtimeType == expected.runtimeType &&
        archive[key] == expected;
  }

  static final _restorableScopedKinds = <String, StorageValueKind>{
    for (final spec in StorageKeyRegistry.allSpecs)
      if (spec.scopedOrder != null && !spec.isRetired) spec.key: spec.valueKind,
  };

  static bool _hasValidArchiveScope(Map<String, dynamic> values) {
    for (final entry in values.entries) {
      final value = entry.value;
      final valid = switch (_restorableScopedKinds[entry.key]) {
        StorageValueKind.string => value is String,
        StorageValueKind.integer => value is int,
        StorageValueKind.boolean => value is bool,
        StorageValueKind.stringList =>
          value is List && value.every((item) => item is String),
        _ => false,
      };
      if (!valid) return false;
    }
    final journalRaw = values[_journalKey];
    if (journalRaw != null) {
      final journal = jsonDecode(journalRaw as String);
      if (journal is! Map<String, dynamic> ||
          journal['schemaVersion'] is! int ||
          !{1, 2}.contains(journal['schemaVersion']) ||
          journal['records'] is! List ||
          journal['hidden'] is! List ||
          (journal['hidden'] as List).any((id) => id is! String)) {
        return false;
      }
      final lastSync = journal['lastSync'];
      if (lastSync != null &&
          (lastSync is! String || DateTime.tryParse(lastSync) == null)) {
        return false;
      }
      final ids = <String>{};
      for (final raw in journal['records'] as List) {
        final row = raw as Map<String, dynamic>;
        final assignment = Assignment.fromJson(row);
        final task = row['courseTaskKey'];
        if (assignment.id.trim().isEmpty ||
            !ids.add(assignment.id) ||
            (task != null &&
                !BackupSnapshot.isValidCourseTaskKey(assignment, task))) {
          return false;
        }
      }
    }
    final courseRaw = values[StorageKeyRegistry.courseRefs];
    if (courseRaw != null) {
      final ids = <String>{};
      for (final row in jsonDecode(courseRaw as String) as List) {
        final course = CourseRef.fromJson(row as Map<String, dynamic>);
        if (course.courseId.trim().isEmpty ||
            course.clazzId.trim().isEmpty ||
            !ids.add(course.key)) {
          return false;
        }
      }
    }
    return true;
  }

  static bool matchesTrustedQuarantinedScope({
    required String owner,
    required Object rawArchive,
    required Map<String, dynamic> archive,
    required Object? rawPrimary,
    required Object? rawHistory,
  }) {
    if (rawArchive is! String ||
        rawArchive.length > maxRecoveryValueBytes ||
        utf8.encode(rawArchive).length > maxRecoveryValueBytes ||
        (rawHistory is String &&
            rawHistory.length >
                (2 * maxRecoveryValueBytes + 3) * maxAdditionalRecoveryBackups +
                    2)) {
      return false;
    }
    final history = decodeUnverifiedHistory(rawHistory);
    if (history == null || history.length > maxAdditionalRecoveryBackups) {
      return false;
    }
    final slots = [if (rawPrimary != null) rawPrimary, ...history];
    if (slots.isEmpty || slots.length > maxAdditionalRecoveryBackups) {
      return false;
    }
    try {
      final decodedArchive = jsonDecode(rawArchive) as Map<String, dynamic>;
      if (decodedArchive.length != 3 ||
          decodedArchive[trustedProvenanceKey] is! int ||
          decodedArchive[trustedProvenanceKey] != trustedProvenanceVersion ||
          jsonEncode(decodedArchive) != rawArchive ||
          !isTrustedWellFormedArchiveRaw(rawArchive, owner) ||
          !_hasValidArchiveScope(archive)) {
        return false;
      }
      validateScope(owner, decodedArchive);
      final journal = archive[_journalKey];
      if (journal is! String ||
          (jsonDecode(journal)['records'] as List).isEmpty) {
        return false;
      }
      final comparableArchive = Map.of(archive)..remove(_syncWatermarkKey);
      final seen = <String>{};
      var matches = 0;
      for (final raw in slots) {
        if (raw is! String ||
            raw.length > maxRecoveryValueBytes ||
            utf8.encode(raw).length > maxRecoveryValueBytes ||
            !seen.add(raw)) {
          return false;
        }
        final slot = jsonDecode(raw) as Map<String, dynamic>;
        if (slot.length != 2 ||
            slot['owner'] != owner ||
            jsonEncode(slot) != raw) {
          return false;
        }
        final values = validateScope(owner, slot).values;
        if (!_hasValidArchiveScope(values)) return false;
        final compared = Map.of(values)..remove(_syncWatermarkKey);
        if (valuesEqual(compared, comparableArchive)) matches++;
      }
      return matches == 1;
    } on FormatException {
      return false;
    } on TypeError {
      return false;
    } on ArgumentError {
      return false;
    }
  }

  static bool legacyCloudBindingMatches(
    String owner,
    Object? rawCloud,
    Object? rawSettings,
  ) {
    if (rawCloud == null && rawSettings == null) return true;
    if (rawCloud is! String || rawSettings is! String) return false;
    try {
      final cloud = jsonDecode(rawCloud);
      final settings = jsonDecode(rawSettings);
      if (cloud is! Map<String, dynamic> || settings is! Map<String, dynamic>) {
        return false;
      }
      final metadata = CloudSyncMetadata.fromJson(
        cloud..remove('alternateKey'),
      );
      final vault = metadata.vaultId;
      final seed = metadata.localWriterSeed;
      return vault != null &&
          seed != null &&
          settings['binding'] == settingsBindingHash(owner, vault, seed);
    } on FormatException {
      return false;
    }
  }

  static String generateWriterSeed() {
    final random = Random.secure();
    return List<String>.generate(
      32,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
  }

  static String settingsBindingHash(
    String ownerHash,
    String vaultId,
    String writerSeed,
  ) => sha256
      .convert(
        utf8.encode(jsonEncode(<String>[ownerHash, vaultId, writerSeed])),
      )
      .toString();

  static String computeSettingsCommitDigest({
    required String? pinsRaw,
    required String? coursesRaw,
    required String? settingsMetaRaw,
  }) => PendingPinReconcileIntent.computeSettingsCommitDigest(
    pinsRaw: pinsRaw,
    coursesRaw: coursesRaw,
    settingsMetaRaw: settingsMetaRaw,
  );

  static ({bool sync, bool quarantineRestore, Map<String, dynamic> values})
  validateScope(String? activeOwner, Map<String, dynamic> snapshot) {
    final settings = snapshot.containsKey(settingsCheckpointMarker);
    final sync = settings || snapshot.containsKey(notebookCheckpointMarker);
    final hasQuarantineKey = snapshot.containsKey(quarantineRestoreMarker);
    if (hasQuarantineKey && snapshot[quarantineRestoreMarker] != true) {
      throw const FormatException('前向隔离检查点标记无效');
    }
    final quarantineRestore = snapshot[quarantineRestoreMarker] == true;
    if (sync && quarantineRestore) {
      throw const FormatException('云同步检查点与隔离恢复检查点冲突');
    }
    if (sync &&
        (snapshot[notebookCheckpointMarker] != true ||
            (settings && snapshot[settingsCheckpointMarker] != true))) {
      throw const FormatException('云同步检查点事务标记无效');
    }
    final raw = snapshot['values'];
    final owner = snapshot['owner'];
    if (!snapshot.containsKey('owner') ||
        (owner != null && owner is! String) ||
        raw is! Map<String, dynamic> ||
        (sync && raw.isEmpty)) {
      throw const FormatException('本机检查点值格式无效');
    }
    if (quarantineRestore) {
      final gen = snapshot['gen'];
      final sourceOwner = snapshot['sourceOwner'];
      if (owner is! String ||
          owner.isEmpty ||
          gen is! int ||
          gen <= 0 ||
          sourceOwner is! String ||
          sourceOwner.isEmpty) {
        throw const FormatException('前向隔离检查点元数据无效');
      }
    }
    if (sync) {
      final requiredKeys = <String>{
        ..._notebookCheckpointKeys,
        if (settings) ..._settingsCheckpointKeys,
      };
      if (owner is! String ||
          activeOwner != owner ||
          !requiredKeys.every(raw.containsKey) ||
          raw.entries.any((entry) {
            final value = entry.value;
            return !(requiredKeys.contains(entry.key) ||
                    (settings && entry.key == _courseworkStateKey)) ||
                (value != null &&
                    value is! String &&
                    !(entry.key == _pinnedKey &&
                        value is List &&
                        value.every((item) => item is String))) ||
                (entry.key == _pinnedKey && value is String);
          })) {
        throw const FormatException('云同步检查点账号或字段不匹配');
      }
    } else if (raw.containsValue(null) ||
        raw.entries.any((entry) {
          final value = entry.value;
          return _scopedKeys.contains(entry.key) &&
              value is! String &&
              value is! int &&
              value is! bool &&
              !(value is List && value.every((item) => item is String));
        })) {
      throw const FormatException('本机账号检查点字段格式无效');
    }
    return (sync: sync, quarantineRestore: quarantineRestore, values: raw);
  }

  static Map<String, dynamic>? checkpointValues(
    Object? raw,
    String owner, {
    bool requireTrustedProvenance = false,
    bool enforceRecoverySizeCap = true,
  }) {
    if (raw is! String) {
      return null;
    }
    if (enforceRecoverySizeCap &&
        (raw.length > maxRecoveryValueBytes ||
            utf8.encode(raw).length > maxRecoveryValueBytes)) {
      return null;
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic> || decoded['owner'] != owner) {
        return null;
      }
      if (requireTrustedProvenance &&
          decoded[trustedProvenanceKey] != trustedProvenanceVersion) {
        return null;
      }
      final values = decoded['values'];
      return values is Map<String, dynamic> ? values : null;
    } on FormatException {
      return null;
    } on TypeError {
      return null;
    }
  }

  /// Returns true only when [raw] is a self-proven same-account cloud-sync
  /// transaction checkpoint stamped with [trustedProvenanceVersion].
  static bool isSelfProvenSyncTransaction(Object? raw, String owner) {
    if (raw is! String ||
        raw.length > maxRecoveryValueBytes ||
        utf8.encode(raw).length > maxRecoveryValueBytes) {
      return false;
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return false;
      if (decoded[notebookCheckpointMarker] != true ||
          decoded[trustedProvenanceKey] != trustedProvenanceVersion ||
          decoded['owner'] != owner) {
        return false;
      }
      if (decoded.containsKey(settingsCheckpointMarker) &&
          decoded[settingsCheckpointMarker] != true) {
        return false;
      }
      return decoded['values'] is Map<String, dynamic>;
    } on FormatException {
      return false;
    } on TypeError {
      return false;
    }
  }

  static CheckpointRecoveryCopy exportRecoveryCopy(
    Object? raw,
    String owner,
    CheckpointRecoverySource source,
    int slot, {
    Map<String, dynamic>? corroboratedBy,
  }) {
    final values = checkpointValues(raw, owner);
    final data = <String, Object?>{};
    var state =
        raw == null ||
            (raw is String &&
                raw.length < 128 &&
                raw.startsWith('{"type":"checkpoint_backup_unavailable"'))
        ? CheckpointRecoveryState.unavailable
        : CheckpointRecoveryState.unverified;
    if (values != null) {
      const exportKeys = <String>{
        _notebookKey,
        _pinnedV2Key,
        _courseworkStateKey,
        _courseTermPreferencesKey,
      };
      var skipped = false;
      for (final key in exportKeys) {
        final value = values[key];
        if (value == null) continue;
        if (value is! String ||
            (corroboratedBy != null && corroboratedBy[key] != value)) {
          skipped = true;
          continue;
        }
        try {
          data[key] = switch (key) {
            _notebookKey => StudyNotebook.decode(value).toJson(portable: true),
            _pinnedV2Key => PinnedAssignments.decode(value).toJson(),
            _courseworkStateKey => LocalCourseworkState.decode(value).toJson(),
            _ => CourseTermPreferences.decode(value).toJson(),
          };
        } on FormatException {
          skipped = true;
        }
      }
      if (data.isNotEmpty) {
        state = skipped
            ? CheckpointRecoveryState.partial
            : CheckpointRecoveryState.verified;
      } else if (!skipped) {
        state = CheckpointRecoveryState.unavailable;
      }
    }
    return (
      source: source,
      slot: slot,
      state: state,
      fingerprint: data.isEmpty ? null : AccountIdentity.hash(raw! as String),
      data: data.isEmpty ? null : Map<String, Object?>.unmodifiable(data),
    );
  }

  static List<String>? decodeUnverifiedHistory(Object? raw) {
    if (raw == null) return const <String>[];
    if (raw is! String || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return null;
      final out = <String>[];
      for (final item in decoded) {
        if (item is! String) return null;
        out.add(item);
      }
      return out;
    } on FormatException {
      return null;
    } on TypeError {
      return null;
    }
  }

  static String encodeUnverifiedHistory(List<String> snapshots) =>
      jsonEncode(snapshots);

  static Map<String, dynamic>? extractValuesMap(Object? raw) {
    if (raw is! String || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return null;
      final values = decoded['values'];
      return values is Map<String, dynamic> ? values : null;
    } on FormatException {
      return null;
    } on TypeError {
      return null;
    }
  }

  static bool sameScopedValue(Object? a, Object? b) {
    if (a is List && b is List) {
      return listEquals(a.cast<Object?>(), b.cast<Object?>());
    }
    return a == b;
  }

  static bool valuesEqual(Map<String, dynamic> a, Map<String, dynamic> b) {
    if (a.length != b.length) return false;
    for (final entry in a.entries) {
      if (!b.containsKey(entry.key)) return false;
      if (!sameScopedValue(entry.value, b[entry.key])) return false;
    }
    return true;
  }

  /// Extracts `T1_initial` settings & hidden IDs from a trusted archive snapshot
  /// before rollback sanitization/commit so the first settings cloud sync can
  /// distinguish post-recovery user edits from stale rolled-back values.
  static SettingsRollbackBaseline extractRollbackBaseline(
    Map<String, dynamic> values,
  ) {
    String? pinsRaw = values[_pinnedV2Key] is String
        ? values[_pinnedV2Key] as String
        : null;
    if (pinsRaw == null) {
      final legacyRaw = values[_pinnedKey];
      if (legacyRaw is List) {
        final legacy = legacyRaw
            .whereType<String>()
            .map((id) => id.trim())
            .where((id) => id.isNotEmpty)
            .toList();
        if (legacy.isNotEmpty) {
          pinsRaw = PinnedAssignments.fromLegacyV1(legacy).encode();
        }
      }
    }
    final coursesRaw = values[_courseTermPreferencesKey] is String
        ? values[_courseTermPreferencesKey] as String
        : null;
    final courseworkRaw = values[_courseworkStateKey] is String
        ? values[_courseworkStateKey] as String
        : null;
    final hiddenIds = <String>{};
    final rawJournal = values[_journalKey];
    if (rawJournal is String && rawJournal.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawJournal);
        if (decoded is Map<String, dynamic>) {
          final rawHidden = decoded['hidden'];
          if (rawHidden is List) {
            for (final item in rawHidden) {
              if (item is String && item.isNotEmpty) hiddenIds.add(item);
            }
          }
        }
      } on FormatException {
        // Ignore malformed journal payload when extracting baseline hidden set.
      } on TypeError {
        // Ignore unexpected hidden list shape.
      }
    }
    return SettingsRollbackBaseline(
      pinsRaw: pinsRaw,
      coursesRaw: coursesRaw,
      courseworkRaw: courseworkRaw,
      hiddenIds: Set<String>.unmodifiable(hiddenIds),
    );
  }

  /// Sanitizes a rolled-back trusted archive `T1` in memory exactly once:
  /// 1. Rotates `cloud_sync_meta_v1.localWriterSeed` to a fresh seed (keeping
  ///    `alternateKey` intact), strips unconfirmed offline pending deletions
  ///    absent from `notebook_v1`, and resets `lastServerSeq = 0` when any
  ///    non-deleted item version was stripped so cloud truth is pulled fresh.
  /// 2. Removes `outbox` and `superseded` from `cloud_sync_settings_meta_v1`,
  ///    and rebinds `binding` ONLY when `vaultId` & `oldWriterSeed` are non-empty
  ///    and match the existing binding hash.
  static Map<String, dynamic> sanitizeRolledBackScopeOnce(
    Map<String, dynamic> sourceValues, {
    required String ownerHash,
    String Function()? writerSeedGenerator,
  }) {
    final values = Map<String, dynamic>.of(sourceValues);
    String? oldSeed;
    String? newSeed;
    String? vaultId;

    final rawManualMeta = values[_cloudSyncMetaKey];
    if (rawManualMeta is String && rawManualMeta.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawManualMeta);
        if (decoded is Map<String, dynamic>) {
          final alternateKey = decoded['alternateKey'] == true;
          final metaMap = Map<String, dynamic>.of(decoded)
            ..remove('alternateKey');
          final metadata = CloudSyncMetadata.fromJson(metaMap);
          oldSeed = metadata.localWriterSeed;
          vaultId = metadata.vaultId;
          final generator = writerSeedGenerator ?? generateWriterSeed;
          var candidateSeed = generator();
          if (candidateSeed == oldSeed) {
            candidateSeed = generator();
          }
          newSeed = candidateSeed;

          final presentIds = <String>{};
          final rawNotebook = values[_notebookKey];
          if (rawNotebook is String && rawNotebook.isNotEmpty) {
            try {
              final notebook = StudyNotebook.decode(rawNotebook);
              for (final entry in notebook.entries) {
                presentIds.add(entry.id);
              }
            } on FormatException {
              // Keep presentIds empty if notebook JSON is unreadable.
            } on TypeError {
              // Keep presentIds empty if notebook JSON shape is invalid.
            }
          }

          final dirty = Set<String>.of(metadata.dirtyEntryIds);
          final tombstones = Map<String, DateTime>.of(metadata.tombstones);
          final itemVersions = Map<String, CloudSyncItemState>.of(
            metadata.itemVersions,
          );
          var resetSeq = false;
          final stalePendingDeletes = <String>[
            for (final id in dirty)
              if (!presentIds.contains(id)) id,
          ];
          for (final id in stalePendingDeletes) {
            dirty.remove(id);
            tombstones.remove(id);
            if (itemVersions[id]?.deleted != true) {
              itemVersions.remove(id);
              resetSeq = true;
            }
          }

          final sanitized = metadata.copyWith(
            localWriterSeed: newSeed,
            dirtyEntryIds: dirty,
            tombstones: tombstones,
            itemVersions: itemVersions,
            lastServerSeq: resetSeq ? 0 : metadata.lastServerSeq,
          );
          values[_cloudSyncMetaKey] = jsonEncode(<String, Object?>{
            ...sanitized.toJson(),
            'alternateKey': alternateKey,
          });
        }
      } on FormatException {
        // Preserve corrupted metadata raw string for single-domain recovery.
      } on TypeError {
        // Preserve unexpected metadata raw string.
      } on ArgumentError {
        // Preserve invalid metadata raw string.
      }
    }

    final rawSettingsMeta = values[_cloudSettingsMetaKey];
    if (rawSettingsMeta is String && rawSettingsMeta.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawSettingsMeta);
        if (decoded is Map<String, dynamic>) {
          final nextSettingsMeta = Map<String, dynamic>.of(decoded)
            ..remove('outbox')
            ..remove('superseded');
          if (vaultId != null &&
              vaultId.isNotEmpty &&
              oldSeed != null &&
              oldSeed.isNotEmpty &&
              newSeed != null &&
              newSeed.isNotEmpty) {
            final expectedOldBinding = settingsBindingHash(
              ownerHash,
              vaultId,
              oldSeed,
            );
            if (nextSettingsMeta['binding'] == expectedOldBinding) {
              nextSettingsMeta['binding'] = settingsBindingHash(
                ownerHash,
                vaultId,
                newSeed,
              );
            }
          }
          values[_cloudSettingsMetaKey] = jsonEncode(nextSettingsMeta);
        }
      } on FormatException {
        // Preserve malformed settings metadata untouched.
      } on TypeError {
        // Preserve unexpected settings metadata shape untouched.
      }
    }

    return values;
  }

  /// Detects cross-archive contamination (shared manual entry IDs, `vaultId`,
  /// or `localWriterSeed`) between [targetValues] and any other account archive.
  static bool hasCrossArchiveContamination(
    Map<String, dynamic> targetValues,
    Iterable<Map<String, dynamic>> otherArchiveValues,
  ) {
    final targetFingerprints = _extractContaminationFingerprints(targetValues);
    if (targetFingerprints.isEmpty) return false;
    for (final other in otherArchiveValues) {
      final otherFingerprints = _extractContaminationFingerprints(other);
      if (targetFingerprints.any(otherFingerprints.contains)) return true;
    }
    return false;
  }

  static Set<String> _extractContaminationFingerprints(
    Map<String, dynamic> values,
  ) {
    final out = <String>{};
    final rawNotebook = values[_notebookKey];
    if (rawNotebook is String && rawNotebook.isNotEmpty) {
      try {
        final notebook = StudyNotebook.decode(rawNotebook);
        for (final entry in notebook.entries) {
          if (entry.id.startsWith('m-')) out.add('entry:${entry.id}');
        }
      } on FormatException {
        // Ignore malformed notebook.
      } on TypeError {
        // Ignore unexpected notebook shape.
      }
    }
    final rawMeta = values[_cloudSyncMetaKey];
    if (rawMeta is String && rawMeta.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawMeta);
        if (decoded is Map<String, dynamic>) {
          final vaultId = decoded['vaultId'];
          if (vaultId is String && vaultId.isNotEmpty) {
            out.add('vault:$vaultId');
          }
          final seed = decoded['localWriterSeed'];
          if (seed is String && seed.isNotEmpty) {
            out.add('seed:$seed');
          }
        }
      } on FormatException {
        // Ignore malformed metadata.
      } on TypeError {
        // Ignore unexpected metadata shape.
      }
    }
    return out;
  }

  static String buildTrustedArchive(
    String? owner,
    Map<String, dynamic> values,
  ) => jsonEncode(<String, Object?>{
    'owner': owner,
    trustedProvenanceKey: trustedProvenanceVersion,
    'values': values,
  });

  /// Returns `true` only when [raw] is a well-formed JSON archive whose inner
  /// `owner` matches [expectedKeySuffix], whose `values` is a JSON object map,
  /// whose top-level keys are strictly recognized, and (when non-empty) carries
  /// [trustedProvenanceVersion]. Any malformed, non-Map, oversized unstamped,
  /// or legacy unstamped archive returns `false` so Policy 2A logout preserves
  /// it untouched.
  static bool isTrustedWellFormedArchiveRaw(
    Object? raw,
    String expectedKeySuffix,
  ) {
    if (raw is! String || raw.isEmpty) return false;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return false;
      final expectedOwner = expectedKeySuffix == 'unclaimed'
          ? null
          : expectedKeySuffix;
      if (decoded['owner'] != expectedOwner) return false;
      final values = decoded['values'];
      if (values is! Map<String, dynamic>) return false;
      final onlyKnownKeys = decoded.keys.every(
        (key) =>
            key == 'owner' || key == 'values' || key == trustedProvenanceKey,
      );
      if (!onlyKnownKeys) return false;
      if (values.isNotEmpty &&
          decoded[trustedProvenanceKey] != trustedProvenanceVersion) {
        return false;
      }
      return true;
    } on FormatException {
      return false;
    } on TypeError {
      return false;
    }
  }

  static String buildQuarantineCheckpoint({
    required int gen,
    required String targetOwner,
    required String sourceOwner,
    required List<String> rollbackTargets,
    required bool sanitizedTarget,
    required SettingsRollbackBaseline? targetRollbackBaseline,
    required List<String> purgeUnprovenArchiveOwners,
    required Map<String, dynamic> values,
    bool targetRequiresRecoveryAck = false,
    bool cleanSanitizeSwitch = false,
    String? legacyMarkerOwner,
  }) => jsonEncode(<String, Object?>{
    quarantineRestoreMarker: true,
    'gen': gen,
    'owner': targetOwner,
    'sourceOwner': sourceOwner,
    'targetTrustedProvenance': true,
    'rollbackTargets': rollbackTargets,
    'sanitizedTarget': sanitizedTarget,
    'targetRequiresRecoveryAck': targetRequiresRecoveryAck,
    if (cleanSanitizeSwitch) 'cleanSanitizeSwitch': true,
    if (legacyMarkerOwner != null) 'legacyMarkerOwner': legacyMarkerOwner,
    if (targetRollbackBaseline != null)
      'targetRollbackBaseline': targetRollbackBaseline.toJson(),
    if (purgeUnprovenArchiveOwners.isNotEmpty)
      'purgeUnprovenArchiveOwners': purgeUnprovenArchiveOwners,
    'values': values,
  });

  static bool hasMatchingUnverifiedSlot({
    required Object? primaryRaw,
    required List<String> historyRaw,
    required Map<String, dynamic> candidateValues,
  }) {
    final primaryValues = extractValuesMap(primaryRaw);
    if (primaryValues != null && valuesEqual(primaryValues, candidateValues)) {
      return true;
    }
    for (final entry in historyRaw) {
      final histValues = extractValuesMap(entry);
      if (histValues != null && valuesEqual(histValues, candidateValues)) {
        return true;
      }
    }
    return false;
  }

  static String computeAckFingerprint({
    required Object? currentOwner,
    required Object? visiblePrimary,
    required Object? visibleHistory,
    required Object? pendingSwitch,
    required Object? unverifiedPrimary,
    required Object? unverifiedHistory,
    required bool requiresRecoveryAck,
  }) => AccountIdentity.hash(
    jsonEncode(<Object?>[
      'ack_v2',
      currentOwner,
      visiblePrimary,
      visibleHistory,
      pendingSwitch,
      unverifiedPrimary,
      unverifiedHistory,
      requiresRecoveryAck,
    ]),
  );

  static String computeBundleFingerprint({
    required String owner,
    required Object? visiblePrimary,
    required Object? visibleHistory,
    required Object? active,
    required Object? activeHistory,
    required Object? archived,
    required Object? pending,
  }) => AccountIdentity.hash(
    jsonEncode(<Object?>[
      'bundle_v2',
      owner,
      visiblePrimary,
      visibleHistory,
      active,
      activeHistory,
      archived,
      pending,
    ]),
  );

  static CheckpointRecoveryCopies? buildRecoveryCopies({
    required String owner,
    required Object? visiblePrimary,
    required Object? visibleHistory,
    required Object? active,
    required Object? activeHistoryRaw,
    required Object? archived,
    required Object? pending,
  }) {
    final rawActiveHistory = decodeUnverifiedHistory(activeHistoryRaw);
    final seenHistory = <String>{if (active is String) active};
    final historyUnverifiedSlots = rawActiveHistory == null
        ? const <String>[]
        : <String>[
            for (final item in rawActiveHistory)
              if (seenHistory.add(item)) item,
          ];
    if (visiblePrimary == null &&
        visibleHistory == null &&
        active == null &&
        historyUnverifiedSlots.isEmpty &&
        pending == null) {
      return null;
    }
    final verifiedArchive = checkpointValues(
      archived,
      owner,
      requireTrustedProvenance: true,
      enforceRecoverySizeCap: false,
    );
    final rawSlots = visibleHistory is List
        ? visibleHistory.take(maxAdditionalRecoveryBackups).toList()
        : const <Object?>[];
    final copies = <CheckpointRecoveryCopy>[
      if (visiblePrimary != null || pending != null)
        exportRecoveryCopy(
          visiblePrimary,
          owner,
          CheckpointRecoverySource.primary,
          0,
          corroboratedBy: isSelfProvenSyncTransaction(visiblePrimary, owner)
              ? null
              : (verifiedArchive ?? const <String, dynamic>{}),
        ),
      for (var index = 0; index < rawSlots.length; index++)
        exportRecoveryCopy(
          rawSlots[index],
          owner,
          CheckpointRecoverySource.history,
          index,
          corroboratedBy: isSelfProvenSyncTransaction(rawSlots[index], owner)
              ? null
              : (verifiedArchive ?? const <String, dynamic>{}),
        ),
      if (active != null)
        exportRecoveryCopy(
          active,
          owner,
          CheckpointRecoverySource.unverifiedActive,
          0,
          corroboratedBy: verifiedArchive ?? const <String, dynamic>{},
        ),
      for (var index = 0; index < historyUnverifiedSlots.length; index++)
        exportRecoveryCopy(
          historyUnverifiedSlots[index],
          owner,
          CheckpointRecoverySource.unverifiedActive,
          index + 1,
          corroboratedBy: verifiedArchive ?? const <String, dynamic>{},
        ),
    ];
    return (
      fingerprint: computeBundleFingerprint(
        owner: owner,
        visiblePrimary: visiblePrimary,
        visibleHistory: visibleHistory,
        active: active,
        activeHistory: activeHistoryRaw,
        archived: archived,
        pending: pending,
      ),
      copies: List<CheckpointRecoveryCopy>.unmodifiable(copies),
    );
  }

  static int estimateJsonChars(Object? node, {required int limit}) {
    var total = 0;
    void visit(Object? value) {
      if (total >= limit) return;
      if (value == null) {
        total += 4;
      } else if (value is String) {
        total += value.length + 2;
      } else if (value is num || value is bool) {
        total += 8;
      } else if (value is List) {
        total += 2;
        for (final item in value) {
          visit(item);
          if (total >= limit) return;
        }
      } else if (value is Map) {
        total += 2;
        for (final entry in value.entries) {
          total += entry.key.toString().length + 4;
          visit(entry.value);
          if (total >= limit) return;
        }
      } else {
        total += 16;
      }
    }

    visit(node);
    return total;
  }

  static String encodeAndVerifyNotebookStatic(Map<String, dynamic> payload) {
    final raw = jsonEncode(payload);
    StudyNotebook.decode(raw);
    return raw;
  }

  static String encodeAndVerifyPersonalStatic(Map<String, dynamic> payload) {
    final raw = jsonEncode(payload);
    PersonalWorkspace.decode(raw);
    return raw;
  }

  static String encodeAndVerifyNoticesStatic(Map<String, dynamic> payload) {
    final raw = jsonEncode(payload);
    CourseNoticeCollection.decode(raw);
    return raw;
  }

  static String encodeAndVerifyChaptersStatic(Map<String, dynamic> payload) {
    final raw = jsonEncode(payload);
    CourseChapterCatalog.decode(raw);
    return raw;
  }

  static String encodeJournalStatic(Map<String, dynamic> payload) {
    final raw = jsonEncode(payload);
    final decoded = jsonDecode(raw);
    if (decoded is! Map<String, dynamic> ||
        decoded['records'] is! List ||
        decoded['hidden'] is! List) {
      throw const FormatException('本机课业记录写前校验失败');
    }
    return raw;
  }

  static (StudyNotebook, CloudSyncSettings) trackManualChanges(
    StudyNotebook currentNotebook,
    CloudSyncSettings currentSettings,
    StudyNotebook next,
    DateTime now,
  ) {
    final metadata = currentSettings.metadata;
    if (metadata == null) return (next, currentSettings);
    final previous = <String, ManualEntry>{
      for (final entry in currentNotebook.entries) entry.id: entry,
    };
    final dirty = <String>{...metadata.dirtyEntryIds};
    final tombstones = <String, DateTime>{...metadata.tombstones};
    final utc = now.toUtc();
    final entries = <ManualEntry>[];
    for (final entry in next.entries) {
      final old = previous.remove(entry.id);
      if (old != null &&
          ManualEntryHash.payloadHash(old) ==
              ManualEntryHash.payloadHash(entry)) {
        final previousTime = old.updatedAt;
        final nextTime = entry.updatedAt;
        entries.add(
          previousTime != null &&
                  (nextTime == null || nextTime.isBefore(previousTime))
              ? entry.copyWith(updatedAt: previousTime)
              : entry,
        );
        continue;
      }
      if (isCloudSyncEntryId(entry.id)) {
        dirty.add(entry.id);
        if (metadata.itemVersions[entry.id]?.deleted != true) {
          tombstones.remove(entry.id);
        }
      }
      final prior = old?.updatedAt?.toUtc();
      var updatedAt = utc;
      if (prior != null && !utc.isAfter(prior)) {
        updatedAt = prior.add(const Duration(microseconds: 1));
        if (updatedAt.year > 2200) updatedAt = prior;
      }
      entries.add(entry.copyWith(updatedAt: updatedAt));
    }
    for (final id in previous.keys.where(isCloudSyncEntryId)) {
      if (metadata.itemVersions[id]?.deleted == true) {
        dirty.remove(id);
      } else {
        dirty.add(id);
        tombstones[id] = utc;
      }
    }
    return (
      next.withEntries(entries),
      (
        metadata: metadata.copyWith(
          dirtyEntryIds: dirty,
          tombstones: tombstones,
        ),
        alternateKey: currentSettings.alternateKey,
      ),
    );
  }

  static String? encodeCloudSyncSettings(CloudSyncSettings settings) {
    final metadata = settings.metadata;
    return metadata == null
        ? null
        : jsonEncode(<String, Object?>{
            ...metadata.toJson(),
            'alternateKey': settings.alternateKey,
          });
  }
}

import 'dart:convert';
import 'dart:math';

import 'personal_workspace.dart';
import 'study_notebook.dart';

enum CloudSyncStatus {
  disabled,
  notConfigured,
  synced,
  recoveredPending,
  sessionChanged,
  vaultNotFound,
  vaultIdentityUnverified,
  authenticationFailed,
  unavailable,
  rateLimited,
  invalidRemoteData,
  invalidLocalData,
  settingsOutboxDamaged,
  capacityExceeded,
  conflictsPending,
}

class CloudSyncResult {
  const CloudSyncResult(
    this.status, {
    required this.pendingCount,
    this.conflictCount = 0,
    this.deleteConflictCount = 0,
  });

  final CloudSyncStatus status;
  final int pendingCount;

  /// Conflicts resolved by preserving a local edit in a separate entry.
  final int conflictCount;

  /// Local deletions superseded by a newer active cloud record.
  final int deleteConflictCount;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is CloudSyncResult &&
          other.status == status &&
          other.pendingCount == pendingCount &&
          other.conflictCount == conflictCount &&
          other.deleteConflictCount == deleteConflictCount;

  @override
  int get hashCode =>
      Object.hash(status, pendingCount, conflictCount, deleteConflictCount);
}

class CloudSyncItemState {
  const CloudSyncItemState({
    required this.version,
    required this.payloadHash,
    required this.deleted,
  });

  final int version;
  final String payloadHash;
  final bool deleted;

  Map<String, Object> toJson() => {
    'version': version,
    'payloadHash': payloadHash,
    'deleted': deleted,
  };

  factory CloudSyncItemState.fromJson(Object? value) {
    final json = PersonalWorkspace.map(value, {
      'version',
      'payloadHash',
      'deleted',
    });
    final version = json['version'];
    final hash = json['payloadHash'];
    final deleted = json['deleted'];
    if (version is! int ||
        version <= 0 ||
        hash is! String ||
        !_sha256Hex.hasMatch(hash) ||
        deleted is! bool) {
      PersonalWorkspace.bad();
    }
    return CloudSyncItemState(
      version: version,
      payloadHash: hash,
      deleted: deleted,
    );
  }
}

final _sha256Hex = RegExp(r'^[0-9a-f]{64}$');

bool isCloudSyncEntryId(String value) =>
    value.length <= 100 && value.trim().isNotEmpty && !value.contains('\u0000');

class ManualTombstone {
  const ManualTombstone({
    required this.entryId,
    required this.deletedAt,
    required this.version,
  });

  final String entryId;
  final DateTime deletedAt;
  final int version;

  Map<String, Object> toJson() => {
    'entryId': entryId,
    'deletedAt': deletedAt.toUtc().toIso8601String(),
    'version': version,
  };

  factory ManualTombstone.fromJson(Object? value) {
    final json = PersonalWorkspace.map(value, {
      'entryId',
      'deletedAt',
      'version',
    });
    final id = json['entryId'];
    final date = notebookDate(json['deletedAt']);
    final version = json['version'];
    if (id is! String ||
        !isCloudSyncEntryId(id) ||
        date == null ||
        version is! int ||
        version <= 0) {
      PersonalWorkspace.bad();
    }
    return ManualTombstone(
      entryId: id,
      deletedAt: date.toUtc(),
      version: version,
    );
  }
}

/// Account-scoped state. The pull cursor advances independently of push ACKs.
class CloudSyncMetadata {
  CloudSyncMetadata({
    this.enabled = false,
    this.vaultId,
    this.localWriterSeed,
    this.lastServerSeq = 0,
    this.lastSyncedAt,
    Map<String, CloudSyncItemState> itemVersions = const {},
    Map<String, DateTime> tombstones = const {},
    Set<String> dirtyEntryIds = const {},
  }) : itemVersions = Map.unmodifiable(itemVersions),
       tombstones = Map.unmodifiable(tombstones),
       dirtyEntryIds = Set.unmodifiable(dirtyEntryIds);

  final bool enabled;

  /// Non-secret binding for these versions and tombstones. Legacy preview
  /// metadata has no binding until the selected key can be read.
  final String? vaultId;

  /// Local-only entropy for identifying this installation's writes to the
  /// vault after an ACK is lost. Never included in a portable backup.
  final String? localWriterSeed;
  final int lastServerSeq;
  final DateTime? lastSyncedAt;
  final Map<String, CloudSyncItemState> itemVersions;

  /// Includes pending local deletions and confirmed remote deletions. A local
  /// import may clear a pending deletion, but keeps a confirmed tombstone
  /// until the engine can give the imported entry a new ID.
  final Map<String, DateTime> tombstones;
  final Set<String> dirtyEntryIds;

  CloudSyncMetadata withLocalWriter() {
    if (localWriterSeed != null) return this;
    final random = Random.secure();
    final seed = List.generate(
      32,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    return copyWith(localWriterSeed: seed);
  }

  CloudSyncMetadata copyWith({
    bool? enabled,
    String? vaultId,
    String? localWriterSeed,
    int? lastServerSeq,
    DateTime? lastSyncedAt,
    Map<String, CloudSyncItemState>? itemVersions,
    Map<String, DateTime>? tombstones,
    Set<String>? dirtyEntryIds,
  }) => CloudSyncMetadata(
    enabled: enabled ?? this.enabled,
    vaultId: vaultId ?? this.vaultId,
    localWriterSeed: localWriterSeed ?? this.localWriterSeed,
    lastServerSeq: lastServerSeq ?? this.lastServerSeq,
    lastSyncedAt: lastSyncedAt ?? this.lastSyncedAt,
    itemVersions: itemVersions ?? this.itemVersions,
    tombstones: tombstones ?? this.tombstones,
    dirtyEntryIds: dirtyEntryIds ?? this.dirtyEntryIds,
  );

  Map<String, Object?> toJson() => {
    'enabled': enabled,
    if (vaultId != null) 'vaultId': vaultId,
    if (localWriterSeed != null) 'localWriterSeed': localWriterSeed,
    'lastServerSeq': lastServerSeq,
    'lastSyncedAt': lastSyncedAt?.toUtc().toIso8601String(),
    'itemVersions': {
      for (final item in itemVersions.entries) item.key: item.value.toJson(),
    },
    'tombstones': {
      for (final item in tombstones.entries)
        item.key: item.value.toUtc().toIso8601String(),
    },
    'dirtyEntryIds': dirtyEntryIds.toList(),
  };

  String encode() => jsonEncode(toJson());

  factory CloudSyncMetadata.decode(String raw) =>
      CloudSyncMetadata.fromJson(jsonDecode(raw));

  factory CloudSyncMetadata.fromJson(Object? value) {
    final json = PersonalWorkspace.map(
      value,
      {
        'enabled',
        'lastServerSeq',
        'lastSyncedAt',
        'itemVersions',
        'tombstones',
        'dirtyEntryIds',
      },
      optionalKeys: {'vaultId', 'localWriterSeed'},
    );
    final enabled = json['enabled'];
    final vaultId = json['vaultId'];
    final writerSeed = json['localWriterSeed'];
    final seq = json['lastServerSeq'];
    final versions = json['itemVersions'];
    final deletions = json['tombstones'];
    final dirty = json['dirtyEntryIds'];
    if (enabled is! bool ||
        (vaultId != null &&
            (vaultId is! String || !_sha256Hex.hasMatch(vaultId))) ||
        (json.containsKey('localWriterSeed') &&
            (writerSeed is! String || !_sha256Hex.hasMatch(writerSeed))) ||
        seq is! int ||
        seq < 0 ||
        versions is! Map<String, Object?> ||
        deletions is! Map<String, Object?> ||
        dirty is! List ||
        !versions.keys.every(isCloudSyncEntryId) ||
        !deletions.keys.every(isCloudSyncEntryId) ||
        dirty.any((id) => id is! String || !isCloudSyncEntryId(id))) {
      PersonalWorkspace.bad();
    }
    return CloudSyncMetadata(
      enabled: enabled,
      vaultId: vaultId as String?,
      localWriterSeed: writerSeed as String?,
      lastServerSeq: seq,
      lastSyncedAt: notebookDate(json['lastSyncedAt'])?.toUtc(),
      itemVersions: versions.map(
        (id, item) => MapEntry(id, CloudSyncItemState.fromJson(item)),
      ),
      tombstones: deletions.map((id, date) {
        final time = notebookDate(date);
        if (time == null) PersonalWorkspace.bad();
        return MapEntry(id, time.toUtc());
      }),
      dirtyEntryIds: dirty.cast<String>().toSet(),
    );
  }
}

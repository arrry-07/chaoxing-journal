import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../models/cloud_sync_state.dart';
import '../models/manual_entry_hash.dart';
import '../models/study_notebook.dart';
import 'cloud_sync_crypto.dart';
import 'cloud_sync_transport.dart';

/// Persists both values together, or throws before acknowledging the commit.
/// Recheck account ownership inside the caller's write lock.
typedef CloudSyncCommit = Future<void> Function(
  StudyNotebook notebook,
  CloudSyncMetadata metadata,
);

/// In-memory synchronization. The caller owns single-flight execution, the
/// final atomic commit, account ownership at write time, and local side effects.
class ManualCloudSyncEngine {
  ManualCloudSyncEngine({
    required this.transport,
    this.crypto = const CloudSyncCrypto(),
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final CloudSyncTransport transport;
  final CloudSyncCrypto crypto;
  final DateTime Function() _clock;

  static const _pullLimit = cloudSyncPullLimit;
  static const _pushLimit = cloudSyncPushLimit;
  static const _conflictRetries = 2;
  static const _invalidRemote =
      CloudSyncTransportException(CloudSyncStatus.invalidRemoteData);
  static const _invalidLocal =
      CloudSyncTransportException(CloudSyncStatus.invalidLocalData);
  static final _writeProofFormat = RegExp(r'^[0-9a-f]{32}$');

  // The payload includes the entry ID, CAS version, and all synced fields.
  // The writer seed is local; knowing the vault key cannot forge this proof.
  static String _writeProof(
    Hmac writer,
    String vaultId,
    Map<String, Object?> payload,
  ) =>
      writer
          .convert(utf8
              .encode(jsonEncode(['cxj-manual-write-v1', vaultId, payload])))
          .toString()
          .substring(0, 32);

  /// Also used by the Store to distinguish local edits from attachment-only
  /// changes and timestamp changes.
  static String payloadHash(ManualEntry entry) =>
      ManualEntryHash.payloadHash(entry);

  /// Recovery starts at cursor zero. A vault exists after its first committed
  /// item, even when the device did not receive its acknowledgment.
  Future<CloudSyncResult> sync({
    required StudyNotebook notebook,
    required CloudSyncMetadata metadata,
    required CloudSyncKeyMaterial keys,
    required bool Function() ownsSession,
    required CloudSyncCommit commit,
    Future<void> Function()? beforePush,
    bool requireExistingVault = false,
    Future<bool> Function()? probeSettingsVault,
  }) async {
    var local = notebook;
    var state = metadata;
    var conflictCount = 0;
    var deleteConflictCount = 0;
    CloudSyncResult unchanged(CloudSyncStatus status) => CloudSyncResult(
          status,
          pendingCount: metadata.dirtyEntryIds.length,
        );

    void checkSession() {
      if (!ownsSession()) {
        throw const CloudSyncTransportException(CloudSyncStatus.sessionChanged);
      }
    }

    if (!metadata.enabled) return unchanged(CloudSyncStatus.disabled);
    if (!transport.isConfigured) {
      return unchanged(CloudSyncStatus.notConfigured);
    }
    if (requireExistingVault && metadata.lastServerSeq != 0) {
      return unchanged(CloudSyncStatus.invalidLocalData);
    }
    // First import, changing vaults and legacy recovery must durably bind the
    // validated vault, writer and dirty queue before any upload can reach it.
    final bindWriter = metadata.localWriterSeed == null;
    if (bindWriter && !requireExistingVault) {
      return unchanged(CloudSyncStatus.invalidLocalData);
    }
    state = state.withLocalWriter();
    final writer = Hmac(sha256, utf8.encode(state.localWriterSeed!));

    try {
      for (var round = 0; round <= _conflictRetries; round++) {
        final (records, cursor) =
            await _pull(keys, writer, state.lastServerSeq, checkSession);
        if (requireExistingVault && round == 0 && records.isEmpty) {
          if (probeSettingsVault == null || !await probeSettingsVault()) {
            return unchanged(CloudSyncStatus.vaultNotFound);
          }
          checkSession();
        }

        final merge = _Merge(local, state)..apply(records);

        final next = merge.entriesChanged
            ? local.withEntries(merge.entries.values.toList())
            : local;
        if (merge.entriesChanged || merge.dirty.isNotEmpty) {
          try {
            // Shares both limits with the Store and portable backup. Validate
            // after all pages so additions and removals can offset each other.
            StudyNotebook.decode(next.encode());
          } on FormatException {
            return unchanged(CloudSyncStatus.capacityExceeded);
          }
        }

        // Check even deferred entries against the real envelope limits before
        // replacing the old local binding. The next sync will encrypt afresh.
        final prepared = await _preparePush(merge, keys, writer, checkSession);
        final pushCount = bindWriter ? 0 : prepared.length;
        var sawConflict = false;
        for (var start = 0; start < pushCount; start += _pushLimit) {
          final batch = prepared.skip(start).take(_pushLimit).toList();
          checkSession();
          await beforePush?.call();
          checkSession();
          final response = await transport.push(
            keys: keys,
            operations: [for (final item in batch) item.$1],
          );
          checkSession();
          final expected = {
            for (final (op, version) in batch) op.entryId: version,
          };
          for (final ack in response.applied) {
            final version = expected.remove(ack.entryId);
            if (version == null ||
                ack.version != version.version ||
                ack.seq <= cursor) {
              throw _invalidRemote;
            }
            merge.dirty.remove(ack.entryId);
            merge.versions[ack.entryId] = version;
          }
          for (final conflict in response.conflicts) {
            if (expected.remove(conflict.entryId) == null) throw _invalidRemote;
          }
          if (expected.isNotEmpty) throw _invalidRemote;

          if (response.conflicts.isNotEmpty) {
            sawConflict = true;
            break;
          }
        }
        // Retain partial 409 ACKs for the next merge. The cursor only advances
        // over pulled records because other writes may precede those ACKs.
        local = next;
        state = state.copyWith(
          lastServerSeq: cursor,
          itemVersions: merge.versions,
          tombstones: merge.tombstones,
          dirtyEntryIds: merge.dirty,
        );
        conflictCount += merge.conflictCount;
        deleteConflictCount += merge.deleteConflictCount;
        if (!sawConflict) break;
      }

      final synced = state.dirtyEntryIds.isEmpty;
      if (synced) state = state.copyWith(lastSyncedAt: _clock().toUtc());
      checkSession();
      await commit(local, state);
      checkSession();
      return CloudSyncResult(
        synced
            ? CloudSyncStatus.synced
            : bindWriter
                ? CloudSyncStatus.recoveredPending
                : CloudSyncStatus.conflictsPending,
        pendingCount: state.dirtyEntryIds.length,
        conflictCount: conflictCount,
        deleteConflictCount: deleteConflictCount,
      );
    } on CloudSyncTransportException catch (error) {
      return unchanged(
        ownsSession() ? error.status : CloudSyncStatus.sessionChanged,
      );
    }
  }

  Future<(List<_RemoteChange>, int)> _pull(
    CloudSyncKeyMaterial keys,
    Hmac writer,
    int cursor,
    void Function() checkSession,
  ) async {
    final records = <_RemoteChange>[];
    while (true) {
      checkSession();
      final page = await transport.pull(
        keys: keys,
        sinceSeq: cursor,
        limit: _pullLimit,
      );
      checkSession();
      if (page.items.length > _pullLimit ||
          (page.hasMore && page.items.length != _pullLimit)) {
        throw _invalidRemote;
      }
      for (final item in page.items) {
        if (item.seq <= cursor) throw _invalidRemote;
        cursor = item.seq;
        try {
          final payload = await crypto.decryptManualPayload(
            keys: keys,
            entryId: item.entryId,
            deleted: item.deleted,
            envelope: item.envelope,
          );
          if (payload['version'] is! int ||
              payload['version'] != item.version) {
            throw _invalidRemote;
          }
          if (item.deleted) {
            final tombstone = ManualTombstone.fromJson(payload);
            if (tombstone.entryId != item.entryId) throw _invalidRemote;
            records.add((
              id: item.entryId,
              version: item.version,
              entry: null,
              deletedAt: tombstone.deletedAt,
              ownWrite: false,
            ));
          } else {
            if (payload.containsKey('attachments')) throw _invalidRemote;
            var ownWrite = false;
            if (payload.containsKey(CloudSyncCrypto.writeProofField)) {
              final proof = payload.remove(CloudSyncCrypto.writeProofField);
              if (proof is! String || !_writeProofFormat.hasMatch(proof)) {
                throw _invalidRemote;
              }
              ownWrite = _writeProof(writer, keys.vaultId, payload) == proof;
            }
            final entry = ManualEntry.fromJson(payload..remove('version'));
            if (entry.id != item.entryId) throw _invalidRemote;
            records.add((
              id: item.entryId,
              version: item.version,
              entry: entry,
              deletedAt: null,
              ownWrite: ownWrite,
            ));
          }
        } on CloudSyncCryptoException {
          throw _invalidRemote;
        } on FormatException {
          throw _invalidRemote;
        }
      }
      if (page.nextSinceSeq != cursor) throw _invalidRemote;
      checkSession();
      if (!page.hasMore) return (records, cursor);
    }
  }

  Future<List<(CloudSyncPushOperation, CloudSyncItemState)>> _preparePush(
    _Merge merge,
    CloudSyncKeyMaterial keys,
    Hmac writer,
    void Function() checkSession,
  ) async {
    final prepared = <(CloudSyncPushOperation, CloudSyncItemState)>[];
    for (final id in merge.dirty) {
      checkSession();
      final entry = merge.entries[id];
      final deletedAt = merge.tombstones[id];
      final expected = merge.versions[id]?.version ?? 0;
      if (!isCloudSyncEntryId(id) ||
          (entry == null) == (deletedAt == null) ||
          expected > cloudSyncMaxExpectedVersion) {
        throw _invalidLocal;
      }
      final version = expected + 1;
      final payload = entry == null
          ? ManualTombstone(
              entryId: id,
              deletedAt: deletedAt!,
              version: version,
            ).toJson()
          : {
              ...entry.toJson(portable: true),
              if (entry.updatedAt case final time?)
                'updatedAt': time.toUtc().toIso8601String(),
              'version': version,
            };
      try {
        final envelope = await crypto.encryptManualPayload(
          keys: keys,
          entryId: id,
          deleted: entry == null,
          payload: payload,
          writeProof:
              entry == null ? null : _writeProof(writer, keys.vaultId, payload),
        );
        prepared.add((
          CloudSyncPushOperation(
            entryId: id,
            expectedVersion: expected,
            deleted: entry == null,
            envelope: envelope,
          ),
          CloudSyncItemState(
            version: version,
            payloadHash: entry == null ? _deletedHash : payloadHash(entry),
            deleted: entry == null,
          ),
        ));
      } on CloudSyncCryptoException {
        throw _invalidLocal;
      }
    }
    return prepared;
  }
}

typedef _RemoteChange = ({
  String id,
  int version,
  ManualEntry? entry,
  DateTime? deletedAt,
  bool ownWrite,
});

String _hash(Object json) =>
    sha256.convert(utf8.encode(jsonEncode(json))).toString();

final _deletedHash = _hash('deleted');

class _Merge {
  _Merge(StudyNotebook notebook, CloudSyncMetadata state)
      : entries = {for (final entry in notebook.entries) entry.id: entry},
        versions = {...state.itemVersions},
        tombstones = {...state.tombstones},
        dirty = {...state.dirtyEntryIds};

  final Map<String, ManualEntry> entries;
  final Map<String, CloudSyncItemState> versions;
  final Map<String, DateTime> tombstones;
  final Set<String> dirty;
  var conflictCount = 0;
  var deleteConflictCount = 0;
  var entriesChanged = false;

  void apply(List<_RemoteChange> records) {
    final conflictingEdits = <(ManualEntry, int)>[];
    for (final record in records) {
      _applyRecord(record, conflictingEdits);
    }
    // A restored backup may contain an original whose tombstone was already
    // consumed. Preserve its edit under the same rule as a newly pulled delete.
    for (final id in dirty.toList()) {
      if (entries[id] case final ManualEntry entry
          when versions[id]?.deleted == true) {
        conflictingEdits.add((entry, versions[id]!.version));
        entries.remove(id);
        dirty.remove(id);
        entriesChanged = true;
      }
    }
    // A copy from a previous attempt can sort on either side of its original.
    // Resolve drafts against the final pulled state, including copy tombstones.
    for (final (entry, baseVersion) in conflictingEdits) {
      _copyLocalEdit(entry, baseVersion);
    }
  }

  void _applyRecord(
    _RemoteChange record,
    List<(ManualEntry, int)> conflictingEdits,
  ) {
    final (:id, :version, :entry, :deletedAt, :ownWrite) = record;
    final known = versions[id];
    final remoteHash =
        entry == null ? _deletedHash : ManualCloudSyncEngine.payloadHash(entry);
    if (known != null && version <= known.version) {
      if (version == known.version &&
          (known.deleted != (entry == null) ||
              known.payloadHash != remoteHash)) {
        throw ManualCloudSyncEngine._invalidRemote;
      }
      // A previous push ACK may be newer than this page's snapshot.
      return;
    }

    final local = entries[id];
    final remoteState = CloudSyncItemState(
      version: version,
      payloadHash: remoteHash,
      deleted: entry == null,
    );
    if (dirty.contains(id)) {
      final localHash = local == null
          ? _deletedHash
          : ManualCloudSyncEngine.payloadHash(local);
      if (ownWrite && localHash != remoteHash) {
        // The server has an earlier write of ours. Use its version for CAS
        // and keep the newer local edit or deletion queued.
        versions[id] = remoteState;
        return;
      }
      dirty.remove(id);
      if (local != null && localHash != remoteHash) {
        conflictingEdits.add((local, known?.version ?? 0));
      } else if (local == null && entry != null) {
        deleteConflictCount++;
      }
    }
    if (entry == null) {
      entriesChanged |= entries.remove(id) != null;
      tombstones[id] = deletedAt!;
    } else {
      tombstones.remove(id);
      final localTime = local?.updatedAt;
      final remoteTime = entry.updatedAt;
      entries[id] = entry.copyWith(
        attachments: local?.attachments,
        updatedAt: localTime != null &&
                (remoteTime == null || localTime.isAfter(remoteTime))
            ? localTime
            : remoteTime,
      );
      entriesChanged = true;
    }
    versions[id] = remoteState;
  }

  void _copyLocalEdit(ManualEntry entry, int baseVersion) {
    // Retries start with the same local base and edit even if the winning
    // remote row advances. Use one ID for that edit across those attempts.
    final hash = ManualCloudSyncEngine.payloadHash(entry);
    final id = 'm-conflict-${_hash([entry.id, baseVersion, hash])}';
    final existing = entries[id];
    if (existing != null) {
      // Only attachments are local to this device. Keep any edit to the copy
      // and reattach files still held by the original, even if it was deleted.
      final attachments = [...existing.attachments];
      for (final attachment in entry.attachments) {
        if (!attachments.any((item) =>
            item.id == attachment.id ||
            item.relativePath == attachment.relativePath)) {
          attachments.add(attachment);
        }
      }
      if (attachments.length != existing.attachments.length) {
        entries[id] = existing.copyWith(attachments: attachments);
        entriesChanged = true;
      }
      return;
    }
    if (tombstones.containsKey(id)) return;

    const prefix = '[冲突副本] ';
    final title = StringBuffer(prefix);
    for (final rune in entry.title.runes) {
      final character = String.fromCharCode(rune);
      if (title.length + character.length > 200) break;
      title.write(character);
    }
    entries[id] = entry.copyWith(id: id, title: title.toString());
    dirty.add(id);
    entriesChanged = true;
    conflictCount++;
  }
}

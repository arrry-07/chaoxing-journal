import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../models/cloud_sync_state.dart';
import '../models/study_notebook.dart';
import 'cloud_sync_crypto.dart';
import 'cloud_sync_transport.dart';

/// Persists both values together, or throws before acknowledging the commit.
/// Recheck account ownership inside the caller's write lock.
typedef CloudSyncCommit = Future<void> Function(
  StudyNotebook notebook,
  CloudSyncMetadata metadata,
);

/// In-memory synchronization. The caller owns single-flight execution, atomic
/// checkpoints, account ownership at write time, and local side effects.
class ManualCloudSyncEngine {
  ManualCloudSyncEngine({
    required this.transport,
    this.crypto = const CloudSyncCrypto(),
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final CloudSyncTransport transport;
  final CloudSyncCrypto crypto;
  final DateTime Function() _clock;

  static const _pullLimit = 100;
  static const _pushLimit = 50;
  static const _conflictRetries = 2;
  static const _invalidRemote =
      CloudSyncTransportException(CloudSyncStatus.invalidRemoteData);
  static const _invalidLocal =
      CloudSyncTransportException(CloudSyncStatus.invalidLocalData);

  /// Also used by the Store to distinguish local edits from attachment-only
  /// changes and timestamp changes.
  static String payloadHash(ManualEntry entry) =>
      _hash(entry.toJson(portable: true));

  /// Recovery must start with fresh metadata (cursor zero). A vault only
  /// exists after its first acknowledged item, including a tombstone.
  Future<CloudSyncResult> sync({
    required StudyNotebook notebook,
    required CloudSyncMetadata metadata,
    required CloudSyncKeyMaterial keys,
    required bool Function() ownsSession,
    required CloudSyncCommit commit,
    bool requireExistingVault = false,
  }) async {
    var local = notebook;
    var state = metadata;
    var conflictCount = 0;
    var deleteConflictCount = 0;
    CloudSyncResult result(CloudSyncStatus status) => CloudSyncResult(
          status,
          pendingCount: state.dirtyEntryIds.length,
          conflictCount: conflictCount,
          deleteConflictCount: deleteConflictCount,
        );

    void checkSession() {
      if (!ownsSession()) {
        throw const CloudSyncTransportException(CloudSyncStatus.sessionChanged);
      }
    }

    Future<void> checkpoint(StudyNotebook next, CloudSyncMetadata meta) async {
      checkSession();
      await commit(next, meta);
      local = next;
      state = meta;
      checkSession();
    }

    if (!metadata.enabled) return result(CloudSyncStatus.disabled);
    if (!transport.isConfigured) return result(CloudSyncStatus.notConfigured);
    if (requireExistingVault && metadata.lastServerSeq != 0) {
      return result(CloudSyncStatus.invalidLocalData);
    }

    try {
      for (var round = 0; round <= _conflictRetries; round++) {
        final (records, cursor) =
            await _pull(keys, state.lastServerSeq, checkSession);
        if (requireExistingVault && round == 0 && records.isEmpty) {
          return result(CloudSyncStatus.vaultNotFound);
        }

        final merge = _Merge(local, state);
        for (final record in records) {
          merge.apply(record);
        }
        // A restored local backup may reintroduce an ID whose remote tombstone
        // was consumed on an earlier pull. The server never revives that ID.
        for (final id in merge.dirty.toList()) {
          if (merge.entries[id] case final ManualEntry entry
              when merge.versions[id]?.deleted == true) {
            merge.copyLocalEdit(entry, merge.versions[id]!.version);
            merge.entries.remove(id);
            merge.dirty.remove(id);
          }
        }

        final next = merge.entriesChanged
            ? local.withEntries(merge.entries.values.toList())
            : local;
        if (merge.entriesChanged || merge.dirty.isNotEmpty) {
          try {
            // Shares both limits with the Store and portable backup. Validate
            // after all pages so additions and removals can offset each other.
            StudyNotebook.decode(next.encode());
          } on FormatException {
            return result(CloudSyncStatus.capacityExceeded);
          }
        }

        final prepared = await _preparePush(merge, keys, checkSession);
        final merged = state.copyWith(
          lastServerSeq: cursor,
          itemVersions: merge.versions,
          tombstones: merge.tombstones,
          dirtyEntryIds: merge.dirty,
        );
        if (prepared.isEmpty) {
          await checkpoint(
            next,
            merged.copyWith(lastSyncedAt: _clock().toUtc()),
          );
        } else if (cursor != state.lastServerSeq || merge.entriesChanged) {
          await checkpoint(next, merged);
        }

        conflictCount += merge.conflictCount;
        deleteConflictCount += merge.deleteConflictCount;
        if (prepared.isEmpty) return result(CloudSyncStatus.synced);

        final (pending, versions) = (
          {...merged.dirtyEntryIds},
          {...merged.itemVersions},
        );
        var sawConflict = false;
        for (var start = 0; start < prepared.length; start += _pushLimit) {
          final batch = prepared.skip(start).take(_pushLimit).toList();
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
            pending.remove(ack.entryId);
            versions[ack.entryId] = version;
          }
          for (final conflict in response.conflicts) {
            if (expected.remove(conflict.entryId) == null) throw _invalidRemote;
          }
          if (expected.isNotEmpty) throw _invalidRemote;

          if (response.applied.isNotEmpty) {
            await checkpoint(
              next,
              merged.copyWith(
                itemVersions: versions,
                dirtyEntryIds: pending,
                lastSyncedAt: pending.isEmpty ? _clock().toUtc() : null,
              ),
            );
          }
          // A 409 may also contain successful writes. Record those ACKs before
          // pulling again, and leave the global cursor at the consumed pull.
          if (response.conflicts.isNotEmpty) {
            sawConflict = true;
            break;
          }
        }
        if (!sawConflict) return result(CloudSyncStatus.synced);
      }
      return result(CloudSyncStatus.conflictsPending);
    } on CloudSyncTransportException catch (error) {
      return result(
        ownsSession() ? error.status : CloudSyncStatus.sessionChanged,
      );
    }
  }

  Future<(List<_RemoteChange>, int)> _pull(
    CloudSyncKeyMaterial keys,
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
            ));
          } else {
            if (payload.containsKey('attachments')) throw _invalidRemote;
            final entry = ManualEntry.fromJson({...payload}..remove('version'));
            if (entry.id != item.entryId) throw _invalidRemote;
            records.add((
              id: item.entryId,
              version: item.version,
              entry: entry,
              deletedAt: null,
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
          expected > 2147483646) {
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

  void apply(_RemoteChange record) {
    final (:id, :version, :entry, :deletedAt) = record;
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
    if (dirty.remove(id)) {
      if (local != null &&
          ManualCloudSyncEngine.payloadHash(local) != remoteHash) {
        copyLocalEdit(local, version);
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
    versions[id] = CloudSyncItemState(
      version: version,
      payloadHash: remoteHash,
      deleted: entry == null,
    );
  }

  void copyLocalEdit(ManualEntry entry, int remoteVersion) {
    final hash = ManualCloudSyncEngine.payloadHash(entry);
    var attempt = 0;
    String id;
    do {
      id = 'm-conflict-${_hash([entry.id, remoteVersion, hash, attempt++])}';
    } while (entries.containsKey(id) ||
        versions.containsKey(id) ||
        tombstones.containsKey(id));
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

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:journal_core/journal_core.dart';
import 'package:study_assistant_mobile/src/services/cloud_sync_transport.dart';

const _crypto = CloudSyncCrypto();

class FakeCloudSyncServer implements CloudSyncTransport {
  final _vaults = <String, Map<String, CloudSyncRemoteItem>>{};
  var _nextSeq = 1;
  var pushCalls = 0;
  var pullCalls = 0;
  String? rejectEntryId;
  var omitPushAcks = false;
  Future<void> Function()? beforePush;
  void Function(int call)? afterPush;
  void Function()? afterPull;

  Iterable<CloudSyncRemoteItem> items(CloudSyncKeyMaterial keys) =>
      _vaults[keys.vaultId]!.values;

  void replace(CloudSyncKeyMaterial keys, CloudSyncRemoteItem row) {
    _vaults[keys.vaultId]![row.entryId] = row;
  }

  @override
  bool get isConfigured => true;

  @override
  Future<CloudSyncPullPage> pull({
    required CloudSyncKeyMaterial keys,
    required int sinceSeq,
    required int limit,
  }) async {
    pullCalls++;
    final vault = _vaults[keys.vaultId];
    final rows =
        (vault?.values ?? const <CloudSyncRemoteItem>[])
            .where((item) => item.seq > sinceSeq)
            .toList()
          ..sort((a, b) => a.seq.compareTo(b.seq));
    afterPull?.call();
    return CloudSyncPullPage(
      items: rows.take(limit).toList(),
      nextSinceSeq: rows.isEmpty ? sinceSeq : rows.take(limit).last.seq,
      hasMore: rows.length > limit,
    );
  }

  @override
  Future<CloudSyncPushResult> push({
    required CloudSyncKeyMaterial keys,
    required List<CloudSyncPushOperation> operations,
  }) async {
    final call = ++pushCalls;
    await beforePush?.call();
    expect(operations.length, inInclusiveRange(1, 50));
    final vault = _vaults.putIfAbsent(keys.vaultId, () => {});
    final applied = <CloudSyncPushAck>[];
    final conflicts = <CloudSyncPushConflict>[];
    for (final op in operations) {
      final current = vault[op.entryId];
      final version = current?.version ?? 0;
      if (op.entryId == rejectEntryId ||
          version != op.expectedVersion ||
          (current?.deleted == true && !op.deleted)) {
        conflicts.add(
          CloudSyncPushConflict(entryId: op.entryId, current: current),
        );
        continue;
      }
      final next = CloudSyncRemoteItem(
        entryId: op.entryId,
        version: version + 1,
        seq: _nextSeq++,
        deleted: op.deleted,
        envelope: op.envelope,
      );
      vault[op.entryId] = next;
      applied.add(
        CloudSyncPushAck(
          entryId: op.entryId,
          version: next.version,
          seq: next.seq,
        ),
      );
    }
    afterPush?.call(call);
    return CloudSyncPushResult(
      applied: omitPushAcks ? [] : applied,
      conflicts: conflicts,
    );
  }
}

class SettingsServer implements CloudSyncTransport {
  final _vaults = <String, Map<String, CloudSyncRemoteItem>>{};
  final _history = <String, Map<String, List<String>>>{};
  Map<String, CloudSyncRemoteItem> get rows =>
      _vaults.isEmpty ? {} : _vaults.values.first;
  final batches = <List<CloudSyncPushOperation>>[];
  final events = <String>[];
  final pullCursors = <int>[];
  Future<void> Function()? beforePull;
  Future<void> Function()? beforePush;
  void Function()? afterPush;
  CloudSyncPushResult Function(CloudSyncPushResult)? mapPushResult;
  CloudSyncStatus? pullFailure;
  var _seq = 0;

  @override
  bool get isConfigured => true;

  Future<void> seedEmptyCoursework(
    CloudSyncKeyMaterial keys,
    String key,
  ) async {
    final id = keys.workEntryId(key);
    final vault = _vaults.putIfAbsent(keys.vaultId, () => {});
    vault[id] = CloudSyncRemoteItem(
      entryId: id,
      version: 1,
      seq: ++_seq,
      deleted: false,
      envelope: await _crypto.encryptSettingsPayload(
        keys: keys,
        entryId: id,
        recordVersion: 1,
        payload: {'key': key},
      ),
    );
  }

  Future<void> seedCourse(
    CloudSyncKeyMaterial keys,
    String courseKey,
    CourseTermOverride override, {
    int? version,
    String? entryId,
  }) async {
    final id = entryId ?? keys.courseEntryId(courseKey);
    final vault = _vaults.putIfAbsent(keys.vaultId, () => {});
    _retain(keys.vaultId, id, vault[id]);
    final recordVersion = version ?? (vault[id]?.version ?? 0) + 1;
    vault[id] = CloudSyncRemoteItem(
      entryId: id,
      version: recordVersion,
      seq: ++_seq,
      deleted: false,
      envelope: await _crypto.encryptSettingsPayload(
        keys: keys,
        entryId: id,
        recordVersion: recordVersion,
        payload: {'courseKey': courseKey, 'override': override.toJson()},
      ),
    );
  }

  Future<void> seedPins(
    CloudSyncKeyMaterial keys,
    PinnedAssignments pins, {
    int? version,
  }) async {
    final vault = _vaults.putIfAbsent(keys.vaultId, () => {});
    final firstId = cloudSettingsPinId(0);
    final recordVersion = version ?? (vault[firstId]?.version ?? 0) + 1;
    for (var slot = 0; slot < cloudSettingsPinShardCount; slot++) {
      final id = cloudSettingsPinId(slot);
      _retain(keys.vaultId, id, vault[id]);
      final shard = PinnedAssignments(
        keys: pins.keys.skip(slot * 13).take(13),
        manuallyOrdered: pins.manuallyOrdered,
      );
      vault[id] = CloudSyncRemoteItem(
        entryId: id,
        version: recordVersion,
        seq: ++_seq,
        deleted: false,
        envelope: await _crypto.encryptSettingsPayload(
          keys: keys,
          entryId: id,
          recordVersion: recordVersion,
          payload: shard.toJson(),
        ),
      );
    }
  }

  @override
  Future<CloudSyncPullPage> pull({
    required CloudSyncKeyMaterial keys,
    required int sinceSeq,
    required int limit,
  }) async {
    events.add('pull');
    pullCursors.add(sinceSeq);
    await beforePull?.call();
    if (pullFailure case final status?) {
      throw CloudSyncTransportException(status);
    }
    final records =
        (_vaults[keys.vaultId]?.values ?? const <CloudSyncRemoteItem>[])
            .where((item) => item.seq > sinceSeq)
            .toList()
          ..sort((a, b) => a.seq.compareTo(b.seq));
    final page = records.take(limit).toList();
    return CloudSyncPullPage(
      items: page,
      nextSinceSeq: page.isEmpty ? sinceSeq : page.last.seq,
      hasMore: records.length > limit,
    );
  }

  @override
  Future<CloudSyncPushResult> push({
    required CloudSyncKeyMaterial keys,
    required List<CloudSyncPushOperation> operations,
  }) async {
    events.add('push');
    batches.add(operations);
    await beforePush?.call();
    final vault = _vaults.putIfAbsent(keys.vaultId, () => {});
    final acks = <CloudSyncPushAck>[];
    final conflicts = <CloudSyncPushConflict>[];
    bool replay(CloudSyncPushOperation op, CloudSyncRemoteItem? existing) =>
        existing != null &&
        existing.version == op.expectedVersion + 1 &&
        jsonEncode(existing.envelope) == jsonEncode(op.envelope);
    CloudSyncPushConflict conflict(CloudSyncPushOperation op) {
      final current = vault[op.entryId];
      final earlier =
          current != null &&
          current.version > op.expectedVersion + 1 &&
          (_history[keys.vaultId]?[op.entryId]?.contains(
                jsonEncode(op.envelope),
              ) ??
              false);
      return CloudSyncPushConflict(
        entryId: op.entryId,
        current: current,
        appliedEarlier: earlier,
      );
    }

    if (operations.any(
      (op) =>
          CloudSettingsEntryKind.of(op.entryId) == CloudSettingsEntryKind.pins,
    )) {
      expect(operations.map((op) => op.entryId).toSet(), {
        for (var slot = 0; slot < cloudSettingsPinShardCount; slot++)
          cloudSettingsPinId(slot),
      });
      expect(operations.map((op) => op.expectedVersion).toSet(), hasLength(1));
      if (operations.any(
        (op) =>
            (vault[op.entryId]?.version ?? 0) != op.expectedVersion &&
            !replay(op, vault[op.entryId]),
      )) {
        return CloudSyncPushResult(
          applied: [],
          conflicts: [for (final op in operations) conflict(op)],
        );
      }
    }
    for (final op in operations) {
      final existing = vault[op.entryId];
      final expected = op.expectedVersion;
      if (replay(op, existing)) {
        acks.add(
          CloudSyncPushAck(
            entryId: op.entryId,
            version: existing!.version,
            seq: existing.seq,
          ),
        );
        continue;
      }
      if ((existing?.version ?? 0) != expected) {
        conflicts.add(conflict(op));
        continue;
      }
      final updated = CloudSyncRemoteItem(
        entryId: op.entryId,
        version: expected + 1,
        seq: ++_seq,
        deleted: false,
        envelope: op.envelope,
      );
      _retain(keys.vaultId, op.entryId, existing);
      vault[op.entryId] = updated;
      acks.add(
        CloudSyncPushAck(
          entryId: op.entryId,
          version: updated.version,
          seq: updated.seq,
        ),
      );
    }
    afterPush?.call();
    final receipt = CloudSyncPushResult(applied: acks, conflicts: conflicts);
    return mapPushResult?.call(receipt) ?? receipt;
  }

  void _retain(String vault, String id, CloudSyncRemoteItem? previous) {
    if (previous == null) return;
    final history = _history
        .putIfAbsent(vault, () => {})
        .putIfAbsent(id, () => []);
    history.insert(0, jsonEncode(previous.envelope));
    if (history.length > 16) history.removeLast();
  }
}

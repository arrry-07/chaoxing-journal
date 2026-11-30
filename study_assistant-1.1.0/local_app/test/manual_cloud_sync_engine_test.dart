import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:study_assistant_mobile/src/models/cloud_sync_state.dart';
import 'package:study_assistant_mobile/src/models/manual_attachment.dart';
import 'package:study_assistant_mobile/src/models/study_notebook.dart';
import 'package:study_assistant_mobile/src/services/cloud_sync_crypto.dart';
import 'package:study_assistant_mobile/src/services/cloud_sync_transport.dart';
import 'package:study_assistant_mobile/src/services/manual_cloud_sync_engine.dart';

final _now = DateTime.utc(2026, 12, 1);
final _attachment = ManualAttachment(
  id: 'test-file',
  kind: ManualAttachment.kindFile,
  name: '本机文件.pdf',
  relativePath: 'manual_attachments/test-file.pdf',
  mimeType: 'application/pdf',
  sizeBytes: 5,
  addedAt: _now,
);

ManualEntry _entry(String id, {String? title, String note = ''}) => ManualEntry(
      id: id,
      title: title ?? id,
      kind: ManualEntry.kindTodo,
      course: '课程测试',
      location: '地点测试',
      note: note,
      at: _now.add(const Duration(days: 1)),
      remind: true,
      minutes: 10,
      updatedAt: _now,
    );

Future<CloudSyncKeyMaterial> _keys({int seed = 7, String account = 'a'}) =>
    CloudSyncKeyMaterial.derive(
      masterKey: Uint8List.fromList(List.filled(32, seed)),
      accountHash: List.filled(64, account).join(),
    );

void main() {
  late FakeCloudSyncServer server;
  late _Device a;
  late _Device b;

  setUp(() async {
    server = FakeCloudSyncServer();
    a = _Device(server, await _keys());
    b = _Device(server, await _keys());
  });

  test('two isolated notebooks exchange entries and completion', () async {
    final entry = _entry(List.filled(100, '项').join(), note: '本机测试备注')
        .copyWith(clearUpdatedAt: true);
    a.edit(entry);
    expect((await a.sync()).status, CloudSyncStatus.synced);
    expect(a.metadata.lastServerSeq, 0);
    expect((await b.sync()).status, CloudSyncStatus.synced);
    expect(b.notebook.entries.single.toJson(), entry.toJson());
    expect(b.metadata.lastServerSeq, 1);

    b.edit(b.notebook.entries.single.completed(true, now: _now));
    await b.sync();
    await a.sync();
    expect(a.notebook.entries.single.done, isTrue);
    expect(a.metadata.lastServerSeq, 2);
  });

  test('capacity failure commits no pull and sends no push', () async {
    a.edit(_entry('remote'));
    await a.sync();
    for (var i = 0; i < 500; i++) {
      b.edit(_entry('local-$i'));
    }
    final before = b.notebook;
    final meta = b.metadata;
    final writes = server.pushCalls;
    expect((await b.sync()).status, CloudSyncStatus.capacityExceeded);
    expect(b.notebook, same(before));
    expect(b.metadata, same(meta));
    expect(b.commits, 0);
    expect(server.pushCalls, writes);
  });

  test('an oversized local snapshot cannot push even with an empty pull',
      () async {
    b.notebook = StudyNotebook(
      entries: List.generate(500, (i) => _entry('local-$i')),
    );
    b.edit(_entry('too-many'));
    expect((await b.sync()).status, CloudSyncStatus.capacityExceeded);
    expect(b.notebook.entries.length, 501);
    expect(b.metadata.dirtyEntryIds, {'too-many'});
    expect(b.commits, 0);
    expect(server.pushCalls, 0);
  });

  test('offline additions and deletes converge without reviving a tombstone',
      () async {
    a.edit(_entry('only-a'));
    b.edit(_entry('only-b'));
    await a.sync();
    await b.sync();
    await a.sync();
    expect(a.notebook.entries.map((e) => e.id), ['only-a', 'only-b']);
    expect(b.notebook.entries.map((e) => e.id).toSet(), {'only-a', 'only-b'});

    a.delete('only-a');
    await a.sync();
    await b.sync();
    expect(b.notebook.entries.map((e) => e.id), ['only-b']);
    expect(b.metadata.itemVersions['only-a']!.deleted, isTrue);
    expect(b.metadata.tombstones['only-a'], _now);
    final writes = server.pushCalls;
    await b.sync();
    expect(server.pushCalls, writes);

    // A local import of the old ID has content to preserve, but the consumed
    // tombstone stays at the original ID.
    b.edit(_entry('only-a', title: '备份里的待办'));
    expect((await b.sync()).conflictCount, 1);
    expect(b.notebook.entries.last.title, '[冲突副本] 备份里的待办');
    expect(b.notebook.entries.last.id, isNot('only-a'));
    expect(b.metadata.tombstones['only-a'], _now);
  });

  test('equal edits absorb the remote version despite clock and attachments',
      () async {
    final initial = _entry('same');
    a.edit(initial);
    await a.sync();
    await b.sync();
    a.edit(initial.copyWith(title: '相同内容'));
    b.edit(initial.copyWith(
      title: '相同内容',
      updatedAt: _now.add(const Duration(minutes: 3)),
      attachments: [_attachment],
    ));
    await a.sync();
    final writes = server.pushCalls;
    final result = await b.sync();
    expect(result.conflictCount, 0);
    expect(result.pendingCount, 0);
    expect(server.pushCalls, writes);
    expect(b.metadata.lastServerSeq, 2);
    expect(b.metadata.itemVersions['same']!.version, 2);
    expect(b.notebook.entries.single.attachments, [_attachment]);
    expect(b.notebook.entries.single.updatedAt,
        _now.add(const Duration(minutes: 3)));
  });

  test('a clean remote update preserves local attachments until deletion',
      () async {
    final local = _entry('attached').copyWith(
      kind: ManualEntry.kindExam,
      attachments: [_attachment],
    );
    b.edit(local);
    await b.sync();
    await a.sync();
    expect(a.notebook.entries.single.kind, ManualEntry.kindExam);
    expect(a.notebook.entries.single.attachments, isEmpty);
    a.edit(a.notebook.entries.single.copyWith(title: '远端更新'));
    await a.sync();
    await b.sync();
    expect(b.notebook.entries.single.title, '远端更新');
    expect(b.notebook.entries.single.attachments, [_attachment]);
    a.delete(local.id);
    await a.sync();
    await b.sync();
    expect(b.notebook.entries, isEmpty);
  });

  test('an offline edit retains its attachment when the original is deleted',
      () async {
    a.edit(_entry('deleted-remotely'));
    await a.sync();
    await b.sync();
    b.edit(b.notebook.entries.single.copyWith(
      title: List.filled(100, '📘').join(),
      done: true,
      note: '本地修改',
      attachments: [_attachment],
    ));
    a.delete('deleted-remotely');
    await a.sync();

    final result = await b.sync();
    expect(result.conflictCount, 1);
    expect(b.metadata.tombstones['deleted-remotely'], _now);
    final copy = b.notebook.entries.single;
    expect(copy.id, isNot('deleted-remotely'));
    expect(copy.title, startsWith('[冲突副本] '));
    expect(copy.title.length, 199);
    expect(copy.title.runes.last, 0x1f4d8);
    expect(copy.done, isTrue);
    expect(copy.note, '本地修改');
    expect(copy.at!.toUtc(), _now.add(const Duration(days: 1)));
    expect(copy.attachments, [_attachment]);
    await a.sync();
    expect(a.notebook.entries.single.title, copy.title);
    expect(a.notebook.entries.single.attachments, isEmpty);
  });

  test('a pending local deletion yields to a newer edit and reports it',
      () async {
    a.edit(_entry('delete-conflict'));
    await a.sync();
    await b.sync();
    b.delete('delete-conflict');
    a.edit(a.notebook.entries.single.copyWith(title: '远端改动'));
    await a.sync();

    final writes = server.pushCalls;
    final result = await b.sync();
    expect(result.deleteConflictCount, 1);
    expect(result.conflictCount, 0);
    expect(b.notebook.entries.single.title, '远端改动');
    expect(b.metadata.tombstones, isEmpty);
    expect(b.metadata.dirtyEntryIds, isEmpty);
    expect(server.pushCalls, writes);
  });

  test('lost conflict-copy ACK is absorbed by content without a second copy',
      () async {
    a.edit(_entry('shared'));
    await a.sync();
    await b.sync();
    b.edit(b.notebook.entries.single.copyWith(title: '设备 B 修改'));
    a.edit(a.notebook.entries.single.copyWith(title: '设备 A 修改'));
    await a.sync();

    server.afterPush = (_) {
      throw const CloudSyncTransportException(CloudSyncStatus.unavailable);
    };
    final failed = await b.sync();
    expect(failed.status, CloudSyncStatus.unavailable);
    expect(failed.conflictCount, 1);
    expect(b.notebook.entries.first.title, '设备 A 修改');
    final copy = b.notebook.entries.last;
    expect(copy.title, '[冲突副本] 设备 B 修改');
    expect(b.metadata.dirtyEntryIds, {copy.id});
    expect(b.metadata.lastServerSeq, 2);

    server.afterPush = null;
    final writes = server.pushCalls;
    final retried = await b.sync();
    expect(retried.status, CloudSyncStatus.synced);
    expect(retried.conflictCount, 0);
    expect(b.metadata.lastServerSeq, 3);
    expect(b.metadata.dirtyEntryIds, isEmpty);
    expect(b.notebook.entries.map((e) => e.id), ['shared', copy.id]);
    expect(server.pushCalls, writes);
    await a.sync();
    expect(a.notebook.entries.last.id, copy.id);
  });

  test('partial 409 confirms writes and still consumes earlier concurrent seq',
      () async {
    a.edit(_entry('shared'));
    await a.sync();
    await b.sync();
    b.edit(b.notebook.entries.single.copyWith(title: '设备 B 修改'));
    b.edit(_entry('b-only'));
    b.checkpoints.clear();
    server.beforePush = () async {
      server.beforePush = null;
      a.edit(a.notebook.entries.single.copyWith(title: '设备 A 修改'));
      a.edit(_entry('a-only'));
      await a.sync();
    };

    expect((await b.sync()).conflictCount, 1);
    final partial = b.checkpoints.first;
    expect(partial.itemVersions['b-only']!.version, 1);
    expect(partial.lastServerSeq, 1);
    expect(partial.dirtyEntryIds, {'shared'});
    expect(b.metadata.lastServerSeq, 4);
    expect(b.notebook.entries.map((e) => e.title).toSet(), {
      '设备 A 修改',
      'a-only',
      'b-only',
      '[冲突副本] 设备 B 修改',
    });
    await a.sync();
    expect(a.notebook.entries.map((e) => e.id).toSet(),
        b.notebook.entries.map((e) => e.id).toSet());
  });

  test('push retries a version conflict at most twice and keeps pending work',
      () async {
    a.edit(_entry('contested'));
    server.rejectWrites = true;
    final result = await a.sync();
    expect(result.status, CloudSyncStatus.conflictsPending);
    expect(result.pendingCount, 1);
    expect(server.pushCalls, 3);
    expect(a.metadata.lastServerSeq, 0);
    expect(a.notebook.entries.single.id, 'contested');
  });

  test('failed second push batch preserves ACKs and absorbs the lost batch',
      () async {
    for (var i = 0; i < 52; i++) {
      a.edit(_entry('batch-$i'));
    }
    server.afterPush = (call) {
      if (call == 2) {
        throw const CloudSyncTransportException(CloudSyncStatus.unavailable);
      }
    };
    final result = await a.sync();
    expect(result.pendingCount, 2);
    expect(a.metadata.itemVersions.length, 50);
    expect(a.metadata.lastServerSeq, 0);

    expect((await a.sync()).status, CloudSyncStatus.synced);
    expect(a.metadata.lastServerSeq, 52);
    expect(a.metadata.dirtyEntryIds, isEmpty);
    expect(server.pushCalls, 2);
    await b.sync();
    expect(b.notebook.entries.length, 52);
  });

  for (final status in [
    CloudSyncStatus.unavailable,
    CloudSyncStatus.rateLimited
  ]) {
    test('$status leaves the dirty batch available for a later sync', () async {
      a.edit(_entry('offline'));
      final before = a.metadata;
      server.beforePush = () async => throw CloudSyncTransportException(status);
      expect((await a.sync()).status, status);
      expect(a.metadata, same(before));
      expect(a.commits, 0);
      server.beforePush = null;
      expect((await a.sync()).status, CloudSyncStatus.synced);
      await b.sync();
      expect(b.notebook.entries.single.id, 'offline');
    });
  }

  test('rejects a zero-cursor empty vault on recovery before any local write',
      () async {
    a.edit(_entry('private'));
    await a.sync();
    final wrongCodeDevice = _Device(server, await _keys(seed: 8));
    final otherAccountDevice = _Device(server, await _keys(account: 'b'));
    for (final device in [wrongCodeDevice, otherAccountDevice]) {
      device.edit(_entry('existing-local'));
      final before = device.metadata;
      final result = await device.sync(requireExistingVault: true);
      expect(result.status, CloudSyncStatus.vaultNotFound);
      expect(device.metadata, same(before));
      expect(device.commits, 0);
    }
    expect(server.pushCalls, 1);
    expect((await b.sync(requireExistingVault: true)).status,
        CloudSyncStatus.synced);
    expect(b.notebook.entries.single.id, 'private');
    a.delete('private');
    await a.sync();
    final tombstoneOnly = _Device(server, await _keys());
    expect((await tombstoneOnly.sync(requireExistingVault: true)).status,
        CloudSyncStatus.synced);
    expect(tombstoneOnly.metadata.tombstones.keys, ['private']);
  });

  test('server observes ciphertext only and the decrypted payload has no files',
      () async {
    final entry = _entry('wire-id', title: '标题测试', note: '备注测试')
        .copyWith(attachments: [_attachment]);
    a.edit(entry);
    await a.sync();
    final row = server.items(a.keys).single;
    final wire = jsonEncode(row.envelope);
    for (final clear in [
      entry.title,
      entry.note,
      entry.course,
      _attachment.name
    ]) {
      expect(wire, isNot(contains(clear)));
    }
    final payload = await const CloudSyncCrypto().decryptManualPayload(
      keys: a.keys,
      entryId: row.entryId,
      deleted: row.deleted,
      envelope: row.envelope,
    );
    final expected = entry.toJson()..remove('attachments');
    expect(payload, {...expected, 'version': 1});
  });

  test('a corrupt second page causes zero checkpoints and no push', () async {
    for (var i = 0; i < 101; i++) {
      a.edit(_entry('paged-$i'));
    }
    await a.sync();
    b.edit(_entry('local-draft'));
    final before = b.metadata;
    final writes = server.pushCalls;
    final last = server.items(a.keys).last;
    server.replace(a.keys, last.withEnvelope({'v': 44}));

    expect((await b.sync()).status, CloudSyncStatus.invalidRemoteData);
    expect(b.metadata, same(before));
    expect(b.notebook.entries.single.id, 'local-draft');
    expect(b.commits, 0);
    expect(server.pushCalls, writes);
    server.replace(a.keys, last);
    await b.sync();
    expect(b.metadata.lastServerSeq, 101);
    expect(b.notebook.entries.length, 102);
  });

  for (final change in ['aad', 'id', 'version', 'attachment', 'wrong-key']) {
    test('authenticated payload cannot bypass $change validation', () async {
      final entry = _entry('protected');
      a.edit(entry);
      await a.sync();
      final row = server.items(a.keys).single;
      final invalid = switch (change) {
        'id' => {'id': 'other-entry'},
        'version' => {'version': 2},
        'attachment' => {
            'attachments': [_attachment.toJson()]
          },
        _ => <String, Object?>{},
      };
      final envelope = await const CloudSyncCrypto().encryptManualPayload(
        keys: change == 'wrong-key' ? await _keys(seed: 8) : a.keys,
        entryId: change == 'aad' ? 'wrong-aad' : row.entryId,
        deleted: false,
        payload: {...entry.toJson(), 'version': 1, ...invalid},
      );
      server.replace(a.keys, row.withEnvelope(envelope));
      expect((await b.sync()).status, CloudSyncStatus.invalidRemoteData);
      expect(b.commits, 0);
      expect(b.metadata.lastServerSeq, 0);
    });
  }

  test('session change in flight prevents a late pull or push checkpoint',
      () async {
    a.edit(_entry('late-push'));
    server.afterPush = (_) => a.ownsSession = false;
    expect((await a.sync()).status, CloudSyncStatus.sessionChanged);
    expect(a.metadata.lastServerSeq, 0);
    expect(a.metadata.dirtyEntryIds, {'late-push'});
    expect(a.commits, 0);

    server.afterPull = () => b.ownsSession = false;
    expect((await b.sync()).status, CloudSyncStatus.sessionChanged);
    expect(b.commits, 0);
    expect(b.notebook.entries, isEmpty);
    final reads = server.pullCalls;
    expect((await b.sync()).status, CloudSyncStatus.sessionChanged);
    expect(server.pullCalls, reads);
  });

  test('500 entries are accepted when a peer removes and adds in one pull',
      () async {
    a.edit(_entry('to-remove'));
    await a.sync();
    await b.sync();
    for (var i = 0; i < 499; i++) {
      b.edit(_entry('at-limit-$i'));
    }
    a.edit(_entry('add-before-remove'));
    a.delete('to-remove');
    await a.sync();

    expect((await b.sync()).status, CloudSyncStatus.synced);
    expect(b.notebook.entries.length, 500);
    expect(b.notebook.entries.any((e) => e.id == 'to-remove'), isFalse);
    expect(b.notebook.entries.last.id, 'add-before-remove');
    expect(b.metadata.dirtyEntryIds, isEmpty);
  });

  test('the notebook UTF-8 byte limit is checked before checkpoint and push',
      () async {
    for (var i = 0; i < 3; i++) {
      a.edit(_entry('large-remote-$i', note: List.filled(7500, '界').join()));
    }
    await a.sync();
    final note = List.filled(8000, '界').join();
    b.notebook = StudyNotebook(
      entries: List.generate(172, (i) => _entry('large-local-$i', note: note)),
    );
    b.edit(_entry('small-dirty'));
    final original = b.notebook;
    final meta = b.metadata;
    final writes = server.pushCalls;
    expect(StudyNotebook.decode(original.encode()).entries.length, 173);
    final combined =
        original.withEntries([...original.entries, ...a.notebook.entries]);
    expect(combined.encode().length, lessThan(4 * 1024 * 1024));
    expect(
        () => StudyNotebook.decode(combined.encode()), throwsFormatException);
    expect((await b.sync()).status, CloudSyncStatus.capacityExceeded);
    expect(b.commits, 0);
    expect(b.notebook, same(original));
    expect(b.metadata, same(meta));
    expect(server.pushCalls, writes);
  });

  test('account metadata round-trips and keeps the acknowledged version',
      () async {
    a.edit(_entry('tracked'));
    await a.sync();
    a.delete('tracked');
    final restored = CloudSyncMetadata.decode(a.metadata.encode());
    expect(restored.toJson(), a.metadata.toJson());
    expect(restored.itemVersions['tracked']!.version, 1);
    expect(restored.lastServerSeq, 0);
    expect(restored.tombstones, {'tracked': _now});
    expect(restored.dirtyEntryIds, {'tracked'});
  });
}

class _Device {
  _Device(this.server, this.keys);

  final FakeCloudSyncServer server;
  final CloudSyncKeyMaterial keys;
  late final engine =
      ManualCloudSyncEngine(transport: server, clock: () => _now);
  StudyNotebook notebook = StudyNotebook();
  CloudSyncMetadata metadata = CloudSyncMetadata(enabled: true);
  final checkpoints = <CloudSyncMetadata>[];
  int get commits => checkpoints.length;
  var ownsSession = true;

  void edit(ManualEntry entry) {
    final entries = {for (final e in notebook.entries) e.id: e};
    entries[entry.id] = entry;
    notebook = notebook.withEntries(entries.values.toList());
    final tombstones = {...metadata.tombstones};
    if (metadata.itemVersions[entry.id]?.deleted != true) {
      tombstones.remove(entry.id);
    }
    metadata = metadata.copyWith(
      dirtyEntryIds: {...metadata.dirtyEntryIds, entry.id},
      tombstones: tombstones,
    );
  }

  void delete(String id) {
    notebook = notebook
        .withEntries(notebook.entries.where((e) => e.id != id).toList());
    metadata = metadata.copyWith(
      dirtyEntryIds: {...metadata.dirtyEntryIds, id},
      tombstones: {...metadata.tombstones, id: _now},
    );
  }

  Future<CloudSyncResult> sync({bool requireExistingVault = false}) =>
      engine.sync(
        notebook: notebook,
        metadata: metadata,
        keys: keys,
        ownsSession: () => ownsSession,
        requireExistingVault: requireExistingVault,
        commit: (notebook, metadata) async {
          checkpoints.add(metadata);
          this.notebook = notebook;
          this.metadata = metadata;
        },
      );
}

class FakeCloudSyncServer implements CloudSyncTransport {
  final _vaults = <String, Map<String, CloudSyncRemoteItem>>{};
  var _nextSeq = 1;
  var pushCalls = 0;
  var pullCalls = 0;
  var rejectWrites = false;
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
    final rows = (vault?.values ?? const <CloudSyncRemoteItem>[])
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
      if (rejectWrites ||
          version != op.expectedVersion ||
          (current?.deleted == true && !op.deleted)) {
        conflicts
            .add(CloudSyncPushConflict(entryId: op.entryId, current: current));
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
      applied.add(CloudSyncPushAck(
        entryId: op.entryId,
        version: next.version,
        seq: next.seq,
      ));
    }
    afterPush?.call(call);
    return CloudSyncPushResult(applied: applied, conflicts: conflicts);
  }
}

extension on CloudSyncRemoteItem {
  CloudSyncRemoteItem withEnvelope(Object? envelope) => CloudSyncRemoteItem(
        entryId: entryId,
        version: version,
        seq: seq,
        deleted: deleted,
        envelope: envelope,
      );
}

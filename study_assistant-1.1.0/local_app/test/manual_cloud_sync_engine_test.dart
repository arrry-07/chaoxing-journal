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
    expect(a.metadata.lastSyncedAt, _now);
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

  test('a proof copied to a new version does not authenticate a peer edit',
      () async {
    a.edit(_entry('proof-bound'));
    server.afterPush = (_) {
      throw const CloudSyncTransportException(CloudSyncStatus.unavailable);
    };
    expect((await a.sync()).status, CloudSyncStatus.unavailable);
    server.afterPush = null;
    final row = server.items(a.keys).single;
    const crypto = CloudSyncCrypto();
    final payload = await crypto.decryptManualPayload(
      keys: a.keys,
      entryId: row.entryId,
      deleted: false,
      envelope: row.envelope,
    );
    expect(payload[CloudSyncCrypto.writeProofField], isA<String>());
    final version = row.version + 1;
    final envelope = await crypto.encryptManualPayload(
      keys: a.keys,
      entryId: row.entryId,
      deleted: false,
      payload: {...payload, 'version': version, 'title': 'peer edit'},
    );
    final remote = await server.push(keys: a.keys, operations: [
      CloudSyncPushOperation(
        entryId: row.entryId,
        expectedVersion: row.version,
        deleted: false,
        envelope: envelope,
      ),
    ]);
    expect(remote.applied.single.version, version);

    a.delete(row.entryId);
    final result = await a.sync();
    expect(result.status, CloudSyncStatus.synced);
    expect(result.deleteConflictCount, 1);
    expect(a.notebook.entries.single.title, 'peer edit');
    expect(server.items(a.keys).single.version, version);
  });

  for (final action in ['unchanged', 'edited', 'deleted']) {
    test('lost conflict-copy ACK respects the $action remote copy', () async {
      a.edit(_entry('shared'));
      await a.sync();
      await b.sync();
      b.edit(b.notebook.entries.single.copyWith(
        title: '设备 B 修改',
        attachments: [_attachment],
      ));
      a.edit(a.notebook.entries.single.copyWith(title: '设备 A 修改'));
      await a.sync();
      final notebookBefore = b.notebook;
      final metadataBefore = b.metadata;
      final commitsBefore = b.commits;

      server.afterPush = (_) {
        throw const CloudSyncTransportException(CloudSyncStatus.unavailable);
      };
      final failed = await b.sync();
      expect(failed.status, CloudSyncStatus.unavailable);
      expect(failed.pendingCount, 1);
      expect(failed.conflictCount, 0);
      expect(b.notebook, same(notebookBefore));
      expect(b.metadata, same(metadataBefore));
      expect(b.commits, commitsBefore);
      final copyId = server
          .items(b.keys)
          .singleWhere((row) => row.entryId != 'shared')
          .entryId;

      server.afterPush = null;
      if (action != 'unchanged') {
        await a.sync();
        final copy = a.notebook.entries.singleWhere((e) => e.id == copyId);
        if (action == 'edited') {
          a.edit(copy.copyWith(title: '副本在远端改名'));
        } else {
          a.delete(copy.id);
        }
        // The server returns the latest row per ID. The copy now sorts
        // before an original whose version has advanced since the lost ACK.
        a.delete('shared');
        expect((await a.sync()).status, CloudSyncStatus.synced);
      }

      final writes = server.pushCalls;
      final retried = await b.sync();
      expect(retried.status, CloudSyncStatus.synced);
      expect(retried.conflictCount, 0);
      expect(b.commits, commitsBefore + 1);
      expect(b.metadata.lastServerSeq, action == 'unchanged' ? 3 : 5);
      expect(b.metadata.dirtyEntryIds, isEmpty);
      expect(b.notebook.entries.map((e) => e.id).toSet(), {
        if (action == 'unchanged') 'shared',
        if (action != 'deleted') copyId,
      });
      if (action == 'deleted') {
        expect(b.metadata.tombstones.keys, unorderedEquals(['shared', copyId]));
      } else {
        final copy = b.notebook.entries.singleWhere((e) => e.id == copyId);
        expect(copy.title, action == 'edited' ? '副本在远端改名' : '[冲突副本] 设备 B 修改');
        expect(copy.attachments, [_attachment]);
      }
      expect(server.pushCalls, writes);
      expect(server.items(b.keys).length, 2);
    });
  }

  test('partial 409 confirms writes and still consumes earlier concurrent seq',
      () async {
    a.edit(_entry('shared'));
    await a.sync();
    await b.sync();
    b.edit(b.notebook.entries.single.copyWith(title: '设备 B 修改'));
    b.edit(_entry('b-only'));
    final commitsBefore = b.commits;
    server.beforePush = () async {
      server.beforePush = null;
      a.edit(a.notebook.entries.single.copyWith(title: '设备 A 修改'));
      a.edit(_entry('a-only'));
      await a.sync();
    };

    expect((await b.sync()).conflictCount, 1);
    expect(b.commits, commitsBefore + 1);
    expect(b.metadata.itemVersions['b-only']!.version, 1);
    expect(b.metadata.dirtyEntryIds, isEmpty);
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

  test('a failed re-pull after partial 409 leaves both local snapshots intact',
      () async {
    a.edit(_entry('contested'));
    await a.sync();
    await b.sync();
    b.edit(_entry('contested', title: '本机离线修改'));
    b.edit(_entry('b-only'));
    final notebookBefore = b.notebook;
    final metadataBefore = b.metadata;
    final commitsBefore = b.commits;
    server.beforePush = () async {
      server.beforePush = null;
      a.edit(_entry('contested', title: '远端并发修改'));
      await a.sync();
      server.afterPull = () {
        throw const CloudSyncTransportException(CloudSyncStatus.unavailable);
      };
    };

    final failed = await b.sync();
    expect(failed.status, CloudSyncStatus.unavailable);
    expect(failed.pendingCount, 2);
    expect(failed.conflictCount, 0);
    expect(b.notebook, same(notebookBefore));
    expect(b.metadata, same(metadataBefore));
    expect(b.commits, commitsBefore);
    expect(server.items(b.keys).any((row) => row.entryId == 'b-only'), isTrue);

    server.afterPull = null;
    expect((await b.sync()).conflictCount, 1);
    expect(b.commits, commitsBefore + 1);
    expect(b.metadata.dirtyEntryIds, isEmpty);
    expect(b.notebook.entries.map((e) => e.title).toSet(), {
      '远端并发修改',
      'b-only',
      '[冲突副本] 本机离线修改',
    });
  });

  test('push retries a version conflict at most twice and keeps pending work',
      () async {
    await a.sync();
    final priorSync = _now.subtract(const Duration(days: 1));
    a.metadata = a.metadata.copyWith(lastSyncedAt: priorSync);
    final commitsBefore = a.commits;
    b.edit(_entry('remote'));
    await b.sync();
    a.edit(_entry('contested'));
    a.edit(_entry('acknowledged'));
    server.rejectEntryId = 'contested';
    final result = await a.sync();
    expect(result.status, CloudSyncStatus.conflictsPending);
    expect(result.pendingCount, 1);
    expect(server.pushCalls, 4);
    expect(a.commits, commitsBefore + 1);
    expect(a.metadata.lastSyncedAt, priorSync);
    expect(a.metadata.lastServerSeq, 2);
    expect(a.metadata.itemVersions['acknowledged']!.version, 1);
    expect(a.metadata.dirtyEntryIds, {'contested'});
    expect(a.notebook.entries.map((entry) => entry.id),
        ['contested', 'acknowledged', 'remote']);
  });

  test(
      'lost second batch ACK rolls back all local progress and retries cleanly',
      () async {
    a.edit(_entry('remote'));
    await a.sync();
    for (var i = 0; i < 52; i++) {
      b.edit(_entry('batch-$i'));
    }
    final notebookBefore = b.notebook;
    final metadataBefore = b.metadata;
    final secondBatch = server.pushCalls + 2;
    server.afterPush = (call) {
      if (call == secondBatch) {
        throw const CloudSyncTransportException(CloudSyncStatus.unavailable);
      }
    };
    final result = await b.sync();
    expect(result.status, CloudSyncStatus.unavailable);
    expect(result.pendingCount, 52);
    expect(b.notebook, same(notebookBefore));
    expect(b.metadata, same(metadataBefore));
    expect(b.commits, 0);
    expect(server.items(b.keys).length, 53);

    expect((await b.sync()).status, CloudSyncStatus.synced);
    expect(b.metadata.lastServerSeq, 53);
    expect(b.metadata.dirtyEntryIds, isEmpty);
    expect(b.notebook.entries.length, 53);
    expect(b.commits, 1);
    expect(server.pushCalls, secondBatch);
    await a.sync();
    expect(a.notebook.entries.length, 53);
  });

  for (final status in [
    CloudSyncStatus.unavailable,
    CloudSyncStatus.rateLimited,
    CloudSyncStatus.invalidRemoteData,
  ]) {
    test(
        '$status on the first push leaves pulled updates and deletes uncommitted',
        () async {
      a.edit(_entry('remote-edit'));
      a.edit(_entry('remote-delete'));
      await a.sync();
      await b.sync();
      b.notebook = b.notebook.withEntries([
        for (final entry in b.notebook.entries)
          entry.copyWith(attachments: [_attachment]),
      ]);
      b.edit(_entry('offline'));
      a.edit(_entry('remote-edit', title: '远端修改'));
      a.delete('remote-delete');
      await a.sync();
      final notebookBefore = b.notebook;
      final metadataBefore = b.metadata;
      final commitsBefore = b.commits;
      if (status == CloudSyncStatus.invalidRemoteData) {
        server.omitPushAcks = true;
      } else {
        server.beforePush =
            () async => throw CloudSyncTransportException(status);
      }

      final failed = await b.sync();
      expect(failed.status, status);
      expect(failed.pendingCount, 1);
      expect(b.notebook, same(notebookBefore));
      expect(b.metadata, same(metadataBefore));
      expect(b.commits, commitsBefore);

      server.beforePush = null;
      server.omitPushAcks = false;
      expect((await b.sync()).status, CloudSyncStatus.synced);
      expect(b.commits, commitsBefore + 1);
      expect(b.notebook.entries.map((e) => e.title), ['远端修改', 'offline']);
      expect(b.notebook.entries.first.attachments, [_attachment]);
      expect(b.metadata.tombstones.keys, ['remote-delete']);
      expect(b.metadata.dirtyEntryIds, isEmpty);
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
    expect(payload.remove(CloudSyncCrypto.writeProofField),
        matches(r'^[0-9a-f]{32}$'));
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
    final peer = _Device(server, a.keys)..edit(_entry('remote-change'));
    await peer.sync();
    a.edit(_entry('late-push'));
    server.afterPush = (_) => a.ownsSession = false;
    expect((await a.sync()).status, CloudSyncStatus.sessionChanged);
    expect(a.metadata.lastServerSeq, 0);
    expect(a.metadata.dirtyEntryIds, {'late-push'});
    expect(a.notebook.entries.single.id, 'late-push');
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

    final commitsBefore = b.commits;
    expect((await b.sync()).status, CloudSyncStatus.synced);
    expect(b.commits, commitsBefore + 1);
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
  CloudSyncMetadata metadata =
      CloudSyncMetadata(enabled: true).withLocalWriter();
  var commits = 0;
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
          commits++;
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
      if (op.entryId == rejectEntryId ||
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
    return CloudSyncPushResult(
      applied: omitPushAcks ? [] : applied,
      conflicts: conflicts,
    );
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

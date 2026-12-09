import '../support/cloud_sync_test_servers.dart';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:journal_core/journal_core.dart';
import 'package:study_assistant_mobile/src/local/account_switch_recovery_codec.dart';
import 'package:study_assistant_mobile/src/services/cloud_sync_transport.dart';
import 'package:study_assistant_mobile/src/services/settings_cloud_sync_engine.dart';

const _archived = CourseTermOverride(archiveMode: CourseArchiveMode.archived);
const _allowed = CourseTermOverride(blockMode: CourseBlockMode.allowed);
const _restored = CourseTermOverride(archiveMode: CourseArchiveMode.restored);
const _empty = CourseTermOverride();
const _crypto = CloudSyncCrypto();

void main() {
  late SettingsServer server;
  late CloudSyncKeyMaterial keys;
  late _Device a;
  late _Device b;

  setUp(() async {
    keys = await CloudSyncKeyMaterial.derive(
      masterKey: Uint8List(32),
      accountHash: 'a' * 64,
    );
    server = SettingsServer();
    a = _Device(server, keys);
    b = _Device(server, keys);
  });

  test(
    'ASTRA conflicting delayed aliases must not freeze a trusted canonical row',
    () async {
      const w = 'cx:work:1:2:82', old = 'old-82', older = 'older-82';
      final deadline = DateTime.utc(2030, 1, 2);
      a.coursework = a.coursework.withManualDeadline(w, const [], deadline);
      expect(await a.sync(), CloudSyncStatus.synced);
      final id = keys.workEntryId(w);
      expect(jsonDecode(a.raw!)['ancestors'], contains(id));
      expect(await b.sync(), CloudSyncStatus.synced);
      b.coursework = b.coursework.withManualDeadline(w, const [], null);
      expect(await b.sync(), CloudSyncStatus.synced);
      a.courseworkAliases = {
        w: {old, older},
      };
      a.coursework = a.coursework
          .withManualDeadline(
            old,
            const [],
            deadline.add(const Duration(days: 1)),
          )
          .withManualDeadline(
            older,
            const [],
            deadline.add(const Duration(days: 2)),
          );
      server.pullCursors.clear();
      for (var i = 0; i < 3; i++) {
        expect(await a.sync(), CloudSyncStatus.synced);
      }
      final state = jsonDecode(a.raw!);
      expect(a.coursework.entries[w]?.manualDeadlineAt, isNull);
      expect(a.coursework.entries[w]?.manualDeadlineCleared, isTrue);
      expect(state['cursor'], greaterThan(0));
      expect(state['ancestors'], contains(id));
      expect(server.pullCursors.skip(1), everyElement(greaterThan(0)));
      expect(a.aliasConflicts, 0);
    },
  );
  test(
    'alias migration preserves a removal made by the other device',
    () async {
      a.pins = PinnedAssignments(keys: ['alias', 'b']);
      await a.sync();
      await b.sync();
      a.aliases = {'alias': 'a'};
      a.pins = PinnedAssignments(keys: ['a', 'b']);
      b.pins = PinnedAssignments(keys: ['b']);
      await b.sync();
      expect(await a.sync(), CloudSyncStatus.synced);
      expect(a.pins.keys, ['b']);
      expect(await b.sync(), CloudSyncStatus.synced);
      expect(b.pins.keys, ['b']);
    },
  );

  test(
    'reordering common survivors preserves an insertion and the order bit',
    () async {
      a.pins = PinnedAssignments(keys: ['a', 'b']);
      await a.sync();
      await b.sync();
      b.pins = PinnedAssignments(keys: ['a', 'b', 'c']);
      await b.sync();
      a.pins = PinnedAssignments(keys: ['b', 'a'], manuallyOrdered: true);
      expect(await a.sync(), CloudSyncStatus.synced);
      expect(a.pins.keys, ['b', 'a', 'c']);
      expect(a.pins.manuallyOrdered, isTrue);
      await b.sync();
      expect(b.pins, a.pins);
    },
  );

  test('pin union over 500 commits nothing and retains both devices', () async {
    a.pins = PinnedAssignments(keys: List.generate(499, (i) => 'pin-$i'));
    await a.sync();
    await b.sync();
    a.pins = PinnedAssignments(keys: [...a.pins.keys, 'local']);
    b.pins = PinnedAssignments(keys: [...b.pins.keys, 'remote']);
    await b.sync();
    final before = (a.raw, a.pins, server.batches.length);
    expect(await a.sync(), CloudSyncStatus.capacityExceeded);
    expect((a.raw, a.pins, server.batches.length), before);
    expect(b.pins.keys.last, 'remote');
  });

  for (final manual in [false, true]) {
    test('round trips 500 longest legal keys (manual: $manual)', () async {
      final random = Random(15015);
      a.pins = PinnedAssignments(
        keys: List.generate(
          500,
          (i) =>
              (manual ? 'manual:' : 'cx:work:1:1:') +
              String.fromCharCodes(
                List.generate(
                  manual ? 100 : 288,
                  (_) => 0x4e00 + random.nextInt(0x51ff),
                ),
              ),
        ),
        manuallyOrdered: true,
      );
      expect(await a.sync(), CloudSyncStatus.synced);
      expect(await b.sync(), CloudSyncStatus.synced);
      expect(b.pins, a.pins);
      for (final batch in server.batches) {
        expect(batch.length, lessThanOrEqualTo(50));
        for (final op in batch) {
          expect(
            utf8.encode(jsonEncode(op.envelope)).length + 9,
            lessThanOrEqualTo(32768),
          );
          expect(jsonEncode(op.envelope), isNot(contains(a.pins.keys.first)));
        }
      }
    });
  }

  test(
    'different course fields merge and the same field prefers remote',
    () async {
      a.setCourse('1:1', _archived);
      await a.sync();
      await b.sync();
      a.setCourse('1:1', _allowed);
      b.setCourse('1:1', _restored);
      await b.sync();
      expect(await a.sync(), CloudSyncStatus.synced);
      expect(
        a.courses.entryFor('1:1'),
        _restored.copyWith(blockMode: CourseBlockMode.allowed),
      );
      await b.sync();
      expect(b.courses, a.courses);
    },
  );

  test(
    'recall cursor takes the later time and remote clear wins a conflict',
    () async {
      a.setCourse(
        '1:1',
        _archived.copyWith(dismissedRecallCursorUtc: DateTime.utc(2026, 1)),
      );
      await a.sync();
      await b.sync();
      a.setCourse(
        '1:1',
        _archived.copyWith(dismissedRecallCursorUtc: DateTime.utc(2026, 3)),
      );
      b.setCourse(
        '1:1',
        _archived.copyWith(dismissedRecallCursorUtc: DateTime.utc(2026, 2)),
      );
      await b.sync();
      await a.sync();
      expect(
        a.courses.entryFor('1:1')!.dismissedRecallCursorUtc,
        DateTime.utc(2026, 3),
      );
      await b.sync();
      a.setCourse(
        '1:1',
        _archived.copyWith(dismissedRecallCursorUtc: DateTime.utc(2026, 4)),
      );
      b.setCourse('1:1', _archived);
      await b.sync();
      await a.sync();
      expect(a.courses.entryFor('1:1'), _archived);
    },
  );

  test(
    'an actual clear is versioned and a missing course creates no row',
    () async {
      await a.sync();
      expect(server.rows, isEmpty);
      a.setCourse('1:1', _archived);
      await a.sync();
      a.setCourse('1:1', _empty);
      await a.sync();
      final row = server.rows.values.single;
      expect(row.version, 2);
      expect(
        await _crypto.decryptSettingsPayload(
          keys: keys,
          entryId: row.entryId,
          recordVersion: 2,
          envelope: row.envelope,
        ),
        {'courseKey': '1:1', 'override': <String, Object?>{}},
      );
      final count = server.batches.length;
      await b.sync();
      expect(b.courses.isEmpty, isTrue);
      expect(server.batches, hasLength(count));
    },
  );

  test(
    'lost ACK replays exact bytes before a later local reset after restart',
    () async {
      a.setCourse('1:1', _archived);
      server.afterPush = () {
        expect(
          jsonEncode(jsonDecode(a.raw!)['outbox']),
          contains(server.batches.single.single.envelope['c']),
        );
        throw const CloudSyncTransportException(CloudSyncStatus.unavailable);
      };
      expect(await a.sync(), CloudSyncStatus.unavailable);
      server.afterPush = null;
      final restarted = _Device(server, keys)..raw = a.raw;
      expect(await restarted.sync(), CloudSyncStatus.synced);
      expect(server.batches, hasLength(3));
      expect(
        jsonEncode(server.batches[1].single.toJson()),
        jsonEncode(server.batches.first.single.toJson()),
      );
      expect(server.events.take(3), ['pull', 'push', 'push']);
      expect(server.rows.values.single.version, 2);
      await b.sync();
      expect(b.courses.isEmpty, isTrue);
    },
  );

  test(
    'replay retains remote contributions absent from the pre-push disk',
    () async {
      a.setCourse('1:1', _archived);
      await a.sync();
      await b.sync();
      b.setCourse(
        '1:1',
        _archived.copyWith(blockMode: CourseBlockMode.allowed),
      );
      await b.sync();
      a.setCourse('1:1', _restored);
      server.afterPush = () {
        throw const CloudSyncTransportException(CloudSyncStatus.unavailable);
      };
      expect(await a.sync(), CloudSyncStatus.unavailable);
      server.afterPush = null;
      final restarted = _Device(server, keys)
        ..raw = a.raw
        ..courses = a.courses;
      expect(await restarted.sync(), CloudSyncStatus.synced);
      expect(
        restarted.courses.entryFor('1:1'),
        _restored.copyWith(blockMode: CourseBlockMode.allowed),
      );
    },
  );

  test(
    'restart replays all 39 pin envelopes byte for byte after a lost receipt',
    () async {
      a.pins = PinnedAssignments(keys: ['base', 'peer']);
      await a.sync();
      await b.sync();
      a.pins = PinnedAssignments(
        keys: ['peer', 'base', 'local'],
        manuallyOrdered: true,
      );
      final lostBatchIndex = server.batches.length;
      server.afterPush = () {
        expect(jsonDecode(a.raw!)['outbox']['items'], hasLength(39));
        throw const CloudSyncTransportException(CloudSyncStatus.unavailable);
      };
      expect(await a.sync(), CloudSyncStatus.unavailable);
      final versionAfterWrite = server.rows['pins']!.version;
      final lostBatch = utf8.encode(
        jsonEncode(
          server.batches[lostBatchIndex].map((op) => op.toJson()).toList(),
        ),
      );

      server.afterPush = null;
      final restarted = _Device(server, keys)
        ..raw = a.raw
        ..pins = a.pins;
      final beforeRestart = server.events.length;
      expect(await restarted.sync(), CloudSyncStatus.synced);
      expect(server.events[beforeRestart], 'push');
      expect(server.batches, hasLength(lostBatchIndex + 2));
      expect(
        utf8.encode(
          jsonEncode(server.batches.last.map((op) => op.toJson()).toList()),
        ),
        lostBatch,
      );
      expect(server.rows, hasLength(39));
      expect(server.rows.values.map((row) => row.version).toSet(), {
        versionAfterWrite,
      });
      expect(restarted.pins.keys, ['peer', 'base', 'local']);
      expect(restarted.pins.manuallyOrdered, isTrue);
      expect(await b.sync(), CloudSyncStatus.synced);
      expect(b.pins, restarted.pins);
    },
  );

  test(
    'mixed 409 preserves ACKs and reapplies the newest actual local intent',
    () async {
      final rejected = keys.courseEntryId('2:2');
      a.setCourse('1:1', _archived);
      a.setCourse('2:2', _allowed);
      server.beforePush = () async {
        server.beforePush = null;
        await server.seedCourse(keys, '2:2', _restored);
        expect(server.rows[rejected]!.version, 1);
      };
      expect(await a.sync(), CloudSyncStatus.synced);
      expect(server.rows[keys.courseEntryId('1:1')]!.version, 1);
      expect(server.rows[rejected]!.version, 2);
      expect(
        a.courses.entryFor('2:2'),
        _restored.copyWith(blockMode: CourseBlockMode.allowed),
      );
    },
  );

  test(
    'a peer advancing a lost write still preserves a later local reset',
    () async {
      a.setCourse('1:1', _archived);
      server.afterPush = () {
        throw const CloudSyncTransportException(CloudSyncStatus.unavailable);
      };
      expect(await a.sync(), CloudSyncStatus.unavailable);
      server.afterPush = null;
      await b.sync();
      b.setCourse(
        '1:1',
        _archived.copyWith(blockMode: CourseBlockMode.allowed),
      );
      await b.sync();
      final restarted = _Device(server, keys)..raw = a.raw;
      expect(await restarted.sync(), CloudSyncStatus.synced);
      expect(restarted.courses.entryFor('1:1'), _allowed);
      await b.sync();
      expect(b.courses, restarted.courses);
    },
  );

  test(
    'overwritten lost course receipt does not undo a peer reset to the ancestor',
    () async {
      a.setCourse('1:1', _archived);
      expect(await a.sync(), CloudSyncStatus.synced);
      expect(await b.sync(), CloudSyncStatus.synced);
      a.setCourse('1:1', _restored);
      server.afterPush = () {
        throw const CloudSyncTransportException(CloudSyncStatus.unavailable);
      };
      expect(await a.sync(), CloudSyncStatus.unavailable);
      server.afterPush = null;
      expect(await b.sync(), CloudSyncStatus.synced);
      b.setCourse('1:1', _archived);
      expect(await b.sync(), CloudSyncStatus.synced);
      final restarted = _Device(server, keys)
        ..raw = a.raw
        ..courses = a.courses;
      final before = server.batches.length;
      expect(await restarted.sync(), CloudSyncStatus.synced);
      expect(restarted.courses.entryFor('1:1'), _archived);
      expect(server.rows[keys.courseEntryId('1:1')]!.version, 3);
      expect(server.batches.length, before + 1);
    },
  );

  test(
    'a formerly applied pin group is recognized only once as a group',
    () async {
      a.pins = PinnedAssignments(keys: ['alpha']);
      expect(await a.sync(), CloudSyncStatus.synced);
      expect(await b.sync(), CloudSyncStatus.synced);
      a.pins = PinnedAssignments(keys: ['alpha', 'beta']);
      server.afterPush = () {
        throw const CloudSyncTransportException(CloudSyncStatus.unavailable);
      };
      expect(await a.sync(), CloudSyncStatus.unavailable);
      server.afterPush = null;
      expect(await b.sync(), CloudSyncStatus.synced);
      b.pins = PinnedAssignments(keys: ['alpha']);
      expect(await b.sync(), CloudSyncStatus.synced);
      final restarted = _Device(server, keys)
        ..raw = a.raw
        ..pins = a.pins;
      final before = server.batches.length;
      expect(await restarted.sync(), CloudSyncStatus.synced);
      expect(restarted.pins.keys, ['alpha']);
      expect(server.rows.values.map((row) => row.version).toSet(), {3});
      expect(server.batches.length, before + 1);
    },
  );

  test(
    'a new peer gets homework clears while exams and notice aliases stay local',
    () async {
      const work = 'cx:work:1:2:3';
      const exam = 'exam:1:2:4';
      final want = DateTime.utc(2030, 1, 2);
      a.coursework = a.coursework
          .withManualDeadline(work, const [], want)
          .withLocallyCompleted(work, const [], true)
          .withLocallyCompleted(exam, const [], true)
          .withLocallyCompleted(
            'cx:examNotice:inbox:unrelated',
            const [],
            true,
          );
      expect(await a.sync(), CloudSyncStatus.synced);
      expect(server.rows.keys, {keys.workEntryId(work)});
      expect(a.coursework.entries[exam]!.locallyCompleted, isTrue);
      expect(await b.sync(), CloudSyncStatus.synced);
      expect(b.coursework.entries[work]!.manualDeadlineAt!.toUtc(), want);
      expect(b.coursework.entries.keys, {work});

      a.coursework = a.coursework
          .withManualDeadline(work, const [], null)
          .withLocallyCompleted(work, const [], false);
      expect(await a.sync(), CloudSyncStatus.synced);
      final fresh = _Device(server, keys)..coursework = b.coursework;
      expect(await fresh.sync(), CloudSyncStatus.synced);
      expect(fresh.coursework.entries[work]!.locallyCompleted, isFalse);
      expect(fresh.coursework.entries[work]!.manualDeadlineCleared, isTrue);
      expect(fresh.coursework.entries.keys, {work});
      expect(a.coursework.entries[exam]!.locallyCompleted, isTrue);
    },
  );

  test(
    'an absent state key never clears its remote row after upgrading the cursor',
    () async {
      const work = 'cx:activity:1:2:3';
      a.coursework = a.coursework.withLocallyCompleted(work, const [], true);
      expect(await a.sync(), CloudSyncStatus.synced);
      final workRow = server.rows[keys.workEntryId(work)]!;
      await server.seedCourse(keys, '1:2', _allowed);
      final courseRow = server.rows[keys.courseEntryId('1:2')]!;
      b.raw = jsonEncode({
        'binding': 'a' * 64,
        'cursor': courseRow.seq,
        'ancestors': {},
        'applied': {},
      });
      final priorBatches = server.batches.length;
      expect(await b.sync(), CloudSyncStatus.synced);
      expect(b.coursework.entries[work]!.locallyCompleted, isTrue);
      expect(server.batches.length, priorBatches);
      expect(server.rows[keys.workEntryId(work)]!.version, workRow.version);
      expect(jsonDecode(b.raw!)['v2Pulled'], isTrue);
    },
  );

  test(
    'an unfinished first v2 pull starts from zero again after restart',
    () async {
      const work = 'cx:work:1:2:88';
      a.coursework = a.coursework.withLocallyCompleted(work, const [], true);
      expect(await a.sync(), CloudSyncStatus.synced);
      await server.seedCourse(keys, '1:2', _allowed);
      final legacy = jsonEncode({
        'binding': 'a' * 64,
        'cursor': server.rows[keys.courseEntryId('1:2')]!.seq,
        'ancestors': {},
        'applied': {},
      });
      b
        ..raw = legacy
        ..rejectCommit = true;
      server.pullCursors.clear();
      expect(await b.sync(), CloudSyncStatus.conflictsPending);
      expect(b.raw, legacy);
      expect(b.coursework.entries[work], isNull);
      expect(server.pullCursors.first, 0);
      server.pullCursors.clear();
      final restarted = _Device(server, keys)..raw = b.raw;
      expect(await restarted.sync(), CloudSyncStatus.synced);
      expect(server.pullCursors.first, 0);
      expect(restarted.coursework.entries[work]?.locallyCompleted, isTrue);
      expect(jsonDecode(restarted.raw!)['v2Pulled'], isTrue);
    },
  );

  test(
    'untrusted lineage keeps the only local deadline when joining a cloud row',
    () async {
      const work = 'cx:activity:1:2:81';
      const alias = 'old-activity-81';
      final deadline = DateTime.utc(2030, 1, 3);
      a.coursework = a.coursework.withLocallyCompleted(work, const [], true);
      expect(await a.sync(), CloudSyncStatus.synced);
      b
        ..raw = '{damaged lineage'
        ..courseworkAliases = {
          work: {alias},
        }
        ..coursework = b.coursework.withManualDeadline(
          alias,
          const [],
          deadline,
        );

      expect(await b.sync(), CloudSyncStatus.synced);
      expect(b.coursework.entries[work]?.locallyCompleted, isTrue);
      expect(b.coursework.entries[work]?.manualDeadlineAt?.toUtc(), deadline);
      expect(b.coursework.entries, isNot(contains(alias)));
      final restarted = _Device(server, keys)..raw = b.raw;
      expect(await restarted.sync(), CloudSyncStatus.synced);
      expect(await a.sync(), CloudSyncStatus.synced);
      expect(a.coursework.entries[work]?.manualDeadlineAt?.toUtc(), deadline);
    },
  );

  test(
    'conflicting coursework stays local while pins and courses sync',
    () async {
      const work = 'cx:work:1:2:82';
      const first = 'old-work-82';
      const second = 'older-work-82';
      a.coursework = a.coursework.withManualDeadline(
        work,
        const [],
        DateTime.utc(2030, 1, 2),
      );
      expect(await a.sync(), CloudSyncStatus.synced);
      final local = LocalCourseworkState()
          .withManualDeadline(first, const [], DateTime.utc(2030, 1, 3))
          .withManualDeadline(second, const [], DateTime.utc(2030, 1, 4));
      b
        ..courseworkAliases = {
          work: {first, second},
        }
        ..coursework = local;
      b.pins = PinnedAssignments(keys: ['test-pin']);
      b.setCourse('1:2', _archived);
      final originalWork = server.rows[keys.workEntryId(work)];
      expect(await b.sync(), CloudSyncStatus.synced);
      expect(b.coursework, local);
      expect(b.aliasConflicts, 1);
      expect(server.rows[keys.workEntryId(work)], same(originalWork));
      expect(await a.sync(), CloudSyncStatus.synced);
      expect(a.pins.keys, ['test-pin']);
      expect(a.courses.entryFor('1:2'), _archived);
    },
  );

  test(
    'deferred coursework advances the cursor and merges its latest version',
    () async {
      const work = 'cx:work:1:2:83', first = 'old-83', second = 'older-83';
      final id = keys.workEntryId(work);
      final deadline = DateTime.utc(2030, 1, 2);
      a.coursework = a.coursework.withManualDeadline(work, const [], deadline);
      expect(await a.sync(), CloudSyncStatus.synced);
      b
        ..courseworkAliases = {
          work: {first, second},
        }
        ..coursework = b.coursework
            .withManualDeadline(
              first,
              const [],
              deadline.add(const Duration(days: 1)),
            )
            .withManualDeadline(
              second,
              const [],
              deadline.add(const Duration(days: 2)),
            );
      expect(await b.sync(), CloudSyncStatus.synced);
      final firstCursor = (jsonDecode(b.raw!) as Map)['cursor'] as int;
      expect(firstCursor, greaterThan(0));
      expect(jsonDecode(b.raw!)['ancestors'], isNot(contains(id)));
      expect(jsonDecode(b.raw!)['deferred'], contains(id));
      a.coursework = a.coursework.withLocallyCompleted(work, const [], true);
      expect(await a.sync(), CloudSyncStatus.synced);
      server.pullCursors.clear();
      expect(await b.sync(), CloudSyncStatus.synced);
      final laterCursor = (jsonDecode(b.raw!) as Map)['cursor'] as int;
      expect(laterCursor, greaterThan(firstCursor));
      expect(await b.sync(), CloudSyncStatus.synced);
      expect(server.pullCursors, [firstCursor, laterCursor]);
      expect(b.aliasConflicts, 1);

      final restarted = _Device(server, keys)
        ..raw = b.raw
        ..coursework = b.coursework.withEntry(second, const [], null)
        ..courseworkAliases = b.courseworkAliases;
      server.pullCursors.clear();
      expect(await restarted.sync(), CloudSyncStatus.synced);
      expect(server.pullCursors, [laterCursor]);
      expect(restarted.coursework.entries[work]?.locallyCompleted, isTrue);
      expect(
        restarted.coursework.entries[work]?.manualDeadlineAt?.toUtc(),
        deadline,
      );
      expect(jsonDecode(restarted.raw!)['ancestors'], contains(id));
      expect(jsonDecode(restarted.raw!)['deferred'] ?? {}, isEmpty);
    },
  );

  test(
    'completion on a trusted coursework row reaches the other device',
    () async {
      const work = 'cx:work:1:2:84', first = 'old-84', second = 'older-84';
      final deadline = DateTime.utc(2030, 1, 2);
      b.coursework = b.coursework.withManualDeadline(work, const [], deadline);
      expect(await b.sync(), CloudSyncStatus.synced);
      expect(await a.sync(), CloudSyncStatus.synced);
      b
        ..courseworkAliases = {
          work: {first, second},
        }
        ..coursework = b.coursework
            .withManualDeadline(
              first,
              const [],
              deadline.add(const Duration(days: 1)),
            )
            .withManualDeadline(
              second,
              const [],
              deadline.add(const Duration(days: 2)),
            )
            .withLocallyCompleted(work, const [], true);
      expect(await b.sync(), CloudSyncStatus.synced);
      expect(await a.sync(), CloudSyncStatus.synced);
      expect(a.coursework.entries[work]?.locallyCompleted, isTrue);
      expect(b.aliasConflicts, 0);
    },
  );

  test(
    'first v2 replays the verified outbox and keeps its ancestors',
    () async {
      const work = 'cx:work:1:2:90';
      a.setCourse('1:2', _archived);
      expect(await a.sync(), CloudSyncStatus.synced);
      expect(await b.sync(), CloudSyncStatus.synced);
      a.setCourse('1:2', _restored);
      server.beforePush = () async {
        throw const CloudSyncTransportException(CloudSyncStatus.unavailable);
      };
      expect(await a.sync(), CloudSyncStatus.unavailable);
      final batch = server.batches.last.map((op) => op.toJson()).toList();
      final legacy = jsonDecode(a.raw!) as Map<String, dynamic>;
      legacy.remove('v2Pulled');
      expect(legacy['ancestors'], contains(keys.courseEntryId('1:2')));
      expect(legacy['outbox'], isNotNull);
      server.beforePush = null;
      b.coursework = b.coursework.withLocallyCompleted(work, const [], true);
      expect(await b.sync(), CloudSyncStatus.synced);
      final index = server.batches.length;
      server.events.clear();
      server.pullCursors.clear();
      final restarted = _Device(server, keys)
        ..raw = jsonEncode(legacy)
        ..courses = CourseTermPreferences.decode(a.courses.encode());
      expect(await restarted.sync(), CloudSyncStatus.synced);
      expect(server.events.first, 'push');
      expect(server.batches[index].map((op) => op.toJson()), batch);
      expect(server.pullCursors.first, 0);
      expect(restarted.courses.entryFor('1:2'), _restored);
      expect(restarted.coursework.entries[work]?.locallyCompleted, isTrue);
    },
  );

  test(
    'same-minute takeover leaves peer reminders until explicit clear',
    () async {
      const id = 'cx:work:1:2:91';
      final now = DateTime.utc(2030, 1, 1, 12);
      final manual = now.add(const Duration(days: 1));
      final unknown = Assignment(
        id: id,
        courseName: 'Fixture',
        title: 'Homework',
        deadlineAt: null,
        deadlineTrusted: false,
        requirementsText: '',
        status: 'pending',
        lastSyncedAt: now,
      );
      List<AssignmentReminderEvent> peerReminders() =>
          AssignmentReminderPlanner.planAfterSync(
            accountHash: 'a' * 64,
            sessionEpoch: 1,
            assignments: [unknown],
            hiddenAssignmentIds: const {},
            unfollowedCourseKeys: const {},
            knownAssignmentIds: const {},
            sentNewAssignmentIds: const {},
            baselineCompleted: true,
            completeSync: true,
            detectNewAssignments: false,
            newAssignmentReminderEnabled: false,
            reminderOffsetsMinutes: const [60],
            now: now,
            courseworkState: b.coursework,
          ).deadlineEvents;
      a.coursework = a.coursework.withManualDeadline(id, const [], manual);
      expect(await a.sync(), CloudSyncStatus.synced);
      expect(await b.sync(), CloudSyncStatus.synced);
      expect(peerReminders(), isNotEmpty);
      a.coursework = CourseworkDeadline.reconcileWithAssignments(
        a.coursework,
        [
          unknown.copyWith(
            deadlineAt: manual.add(const Duration(seconds: 30)),
            deadlineTrusted: true,
          ),
        ],
        syncedCanonicalKeys: {id},
      );
      expect(a.coursework.entries[id]?.officialTakenOver, isTrue);
      final initialBatches = server.batches.length;
      expect(await a.sync(), CloudSyncStatus.synced);
      expect(server.batches, hasLength(initialBatches));
      expect(await b.sync(), CloudSyncStatus.synced);
      expect(peerReminders(), isNotEmpty);
      a.coursework = a.coursework.withManualDeadline(id, const [], null);
      expect(await a.sync(), CloudSyncStatus.synced);
      expect(await b.sync(), CloudSyncStatus.synced);
      expect(b.coursework.entries[id]?.manualDeadlineCleared, isTrue);
      expect(peerReminders(), isEmpty);
    },
  );

  for (final kind in CloudSettingsEntryKind.values) {
    test(
      '${kind.name} covers pull, ACK, conflict and exact outbox replay',
      () async {
        const work = 'cx:work:1:2:92';
        const course = '1:2';
        final id = switch (kind) {
          CloudSettingsEntryKind.pins => 'pins',
          CloudSettingsEntryKind.course => keys.courseEntryId(course),
          CloudSettingsEntryKind.coursework => keys.workEntryId(work),
        };
        void edit(_Device device, int index) {
          switch (kind) {
            case CloudSettingsEntryKind.pins:
              device.pins = PinnedAssignments(keys: ['pin-$index']);
            case CloudSettingsEntryKind.course:
              device.setCourse(course, [_archived, _restored, _allowed][index]);
            case CloudSettingsEntryKind.coursework:
              device.coursework = device.coursework.withManualDeadline(
                work,
                const [],
                DateTime.utc(2030, 1, index + 1),
              );
          }
        }

        edit(a, 0);
        expect(await a.sync(), CloudSyncStatus.synced);
        expect(await b.sync(), CloudSyncStatus.synced);
        edit(a, 1);
        server.beforePush = () async {
          throw const CloudSyncTransportException(CloudSyncStatus.unavailable);
        };
        expect(await a.sync(), CloudSyncStatus.unavailable);
        final batch = server.batches.last.map((op) => op.toJson()).toList();
        server.beforePush = null;
        edit(b, 2);
        expect(await b.sync(), CloudSyncStatus.synced);
        final index = server.batches.length;
        final restarted = _Device(server, keys)
          ..raw = a.raw
          ..pins = PinnedAssignments.decode(a.pins.encode())
          ..courses = CourseTermPreferences.decode(a.courses.encode())
          ..coursework = LocalCourseworkState.decode(a.coursework.encode());
        expect(await restarted.sync(), CloudSyncStatus.synced);
        expect(server.batches[index].map((op) => op.toJson()), batch);
        expect(await b.sync(), CloudSyncStatus.synced);
        expect(restarted.pins, b.pins);
        expect(restarted.courses, b.courses);
        expect(restarted.coursework, b.coursework);
        final metadata = jsonDecode(restarted.raw!) as Map<String, dynamic>;
        expect(metadata['outbox'], isNull);
        expect(metadata['ancestors'], contains(id));
      },
    );
  }

  test(
    'quota chooses new coursework by key and still syncs existing clears',
    () async {
      const existing = 'cx:work:1:2:0';
      for (var index = 0; index < 1999; index++) {
        await server.seedEmptyCoursework(keys, 'cx:work:1:2:$index');
      }
      a.coursework = a.coursework
          .withLocallyCompleted(existing, const [], true)
          .withManualDeadline(existing, const [], DateTime.utc(2030, 1, 2));
      expect(await a.sync(), CloudSyncStatus.synced);
      const first = 'cx:activity:1:2:a';
      const second = 'cx:activity:1:2:z';
      a.coursework = a.coursework
          .withLocallyCompleted(second, const [], true)
          .withLocallyCompleted(first, const [], true)
          .withLocallyCompleted(existing, const [], false)
          .withManualDeadline(existing, const [], null);
      expect(await a.sync(), CloudSyncStatus.synced);
      expect(a.dropped, 1);
      expect(a.coursework.entries[second]?.locallyCompleted, isTrue);
      expect(server.rows.containsKey(keys.workEntryId(first)), isTrue);
      expect(server.rows.containsKey(keys.workEntryId(second)), isFalse);
      expect(await b.sync(), CloudSyncStatus.synced);
      expect(b.coursework.entries[existing]?.completionCleared, isTrue);
      expect(b.coursework.entries[existing]?.manualDeadlineCleared, isTrue);
    },
  );

  test(
    'full local coursework skips new remote keys and retries them after capacity is freed',
    () async {
      const work = 'cx:work:1:2:4';
      a.coursework = a.coursework.withLocallyCompleted(work, const [], true);
      expect(await a.sync(), CloudSyncStatus.synced);
      b.coursework = LocalCourseworkState(
        entries: {
          for (var index = 0; index < LocalCourseworkState.maxEntries; index++)
            'local-fixture-$index': const LocalCourseworkEntry(
              locallyCompleted: true,
            ),
        },
      );
      expect(await b.sync(), CloudSyncStatus.synced);
      expect(b.dropped, 1);
      expect(b.coursework.entries, hasLength(LocalCourseworkState.maxEntries));
      expect(
        (jsonDecode(b.raw!)['ancestors'] as Map<String, dynamic>).containsKey(
          keys.workEntryId(work),
        ),
        isFalse,
      );
      b.coursework = b.coursework.withEntry('local-fixture-1', const [], null);
      expect(await b.sync(), CloudSyncStatus.synced);
      expect(b.dropped, 0);
      expect(b.coursework.entries[work]?.locallyCompleted, isTrue);
    },
  );

  test(
    'a coursework capacity error clears a replayed batch and preserves later edits',
    () async {
      const work = 'cx:work:1:2:5';
      a.coursework = a.coursework.withLocallyCompleted(work, const [], true);
      server.beforePush = () async {
        throw const CloudSyncTransportException(CloudSyncStatus.unavailable);
      };
      expect(await a.sync(), CloudSyncStatus.unavailable);
      expect(jsonDecode(a.raw!)['outbox'], isNotNull);
      server.beforePush = () async {
        server.beforePush = null;
        throw const CloudSyncTransportException.courseworkCapacity();
      };
      final restarted = _Device(server, keys)
        ..raw = a.raw
        ..coursework = a.coursework;
      expect(await restarted.sync(), CloudSyncStatus.synced);
      expect(jsonDecode(restarted.raw!)['outbox'], isNull);
      expect(server.rows[keys.workEntryId(work)]?.version, 1);
    },
  );

  test(
    'two devices contending for the last coursework slot retain local edits',
    () async {
      const previous = 'cx:work:1:2:0';
      const left = 'cx:activity:1:2:left';
      const right = 'cx:activity:1:2:right';
      for (var index = 0; index < 1999; index++) {
        await server.seedEmptyCoursework(keys, 'cx:work:1:2:$index');
      }
      a.coursework = a.coursework.withLocallyCompleted(
        previous,
        const [],
        true,
      );
      expect(await a.sync(), CloudSyncStatus.synced);
      expect(await b.sync(), CloudSyncStatus.synced);
      a.coursework = a.coursework
          .withLocallyCompleted(previous, const [], false)
          .withLocallyCompleted(left, const [], true);
      b.coursework = b.coursework.withLocallyCompleted(right, const [], true);
      server.beforePush = () async {
        server.beforePush = null;
        expect(await b.sync(), CloudSyncStatus.synced);
        throw const CloudSyncTransportException.courseworkCapacity();
      };
      expect(await a.sync(), CloudSyncStatus.synced);
      expect(a.dropped, 1);
      expect(a.coursework.entries[left]?.locallyCompleted, isTrue);
      expect(server.rows.containsKey(keys.workEntryId(left)), isFalse);
      expect(server.rows.containsKey(keys.workEntryId(right)), isTrue);
      expect(await b.sync(), CloudSyncStatus.synced);
      expect(b.coursework.entries[previous]?.completionCleared, isTrue);
    },
  );

  test(
    '429 after first batch keeps disk values and retries both batches',
    () async {
      for (var i = 1; i <= 51; i++) {
        a.setCourse('$i:1', _archived);
      }
      server.beforePush = () async {
        if (server.batches.length == 2) {
          throw const CloudSyncTransportException(CloudSyncStatus.rateLimited);
        }
      };
      expect(await a.sync(), CloudSyncStatus.rateLimited);
      expect(a.commits, 0);
      expect(server.rows, hasLength(50));
      server.beforePush = null;
      final restarted = _Device(server, keys)
        ..raw = a.raw
        ..courses = a.courses.withArchiveMode('1:1', CourseArchiveMode.auto);
      expect(await restarted.sync(), CloudSyncStatus.synced);
      expect(
        jsonEncode(server.batches[2].first.toJson()),
        jsonEncode(server.batches[1].first.toJson()),
      );
      await b.sync();
      expect(b.courses, restarted.courses);
      expect(b.courses.entryFor('1:1'), isNull);
      expect(b.courses.entries, hasLength(50));
    },
  );

  test(
    'a rejected new course cannot block other edits after a restart',
    () async {
      const work = 'cx:work:1:2:9';
      await server.seedCourse(keys, '1:1', _archived);
      for (var index = 2; index < CourseTermPreferences.maxEntries; index++) {
        await server.seedCourse(keys, '$index:1', const CourseTermOverride());
      }
      a.coursework = a.coursework.withLocallyCompleted(work, const [], true);
      expect(await a.sync(), CloudSyncStatus.synced);
      a.setCourse('2:2', _allowed);
      a.coursework = a.coursework.withLocallyCompleted(work, const [], false);
      final newCourse = keys.courseEntryId('2:2');
      server.beforePush = () async {
        if (server.batches.last.any((op) => op.entryId == newCourse)) {
          server.beforePush = null;
          await server.seedCourse(keys, '9999:1', const CourseTermOverride());
          throw const CloudSyncTransportException(
            CloudSyncStatus.capacityExceeded,
          );
        }
      };
      expect(await a.sync(), CloudSyncStatus.synced);
      expect(server.rows[keys.workEntryId(work)]?.version, 2);
      final restarted = _Device(server, keys)
        ..raw = a.raw
        ..courses = CourseTermPreferences.decode(a.courses.encode())
        ..coursework = LocalCourseworkState.decode(a.coursework.encode())
        ..pins = PinnedAssignments(keys: ['retained-pin'])
        ..setCourse('1:1', _restored);
      expect(await restarted.sync(), CloudSyncStatus.synced);
      expect(server.rows[keys.courseEntryId('1:1')]?.version, 2);
      expect(server.rows[newCourse], isNull);
      expect(restarted.courses.entryFor('2:2'), _allowed);
      expect(restarted.pins.keys, ['retained-pin']);
    },
  );

  test(
    'an intervening seq between pull and ACK is consumed on the next sync',
    () async {
      a.setCourse('1:1', _archived);
      server.beforePush = () async {
        server.beforePush = null;
        await server.seedCourse(keys, '2:2', _allowed);
      };
      expect(await a.sync(), CloudSyncStatus.synced);
      expect(a.courses.entryFor('2:2'), isNull);
      expect(await a.sync(), CloudSyncStatus.synced);
      expect(a.courses.entryFor('2:2'), _allowed);
    },
  );

  test(
    'an invalid ancestor falls back to a first join without dropping values',
    () async {
      a.pins = PinnedAssignments(keys: ['remote']);
      a.setCourse('1:1', _archived);
      await a.sync();
      await b.sync();
      final raw = jsonDecode(b.raw!) as Map<String, dynamic>;
      raw['ancestors'] = {'pins': 'damaged'};
      b.raw = jsonEncode(raw);
      b.pins = PinnedAssignments(keys: ['local']);
      b.setCourse('1:1', _allowed);
      expect(await b.sync(), CloudSyncStatus.synced);
      expect(b.pins.keys.toSet(), {'remote', 'local'});
      expect(
        b.courses.entryFor('1:1'),
        _archived.copyWith(blockMode: CourseBlockMode.allowed),
      );
    },
  );

  for (final corruption in [
    'malformed JSON',
    'non-object JSON',
    'applied shape',
    'superseded shape',
    'applied foreign account ID',
    'superseded foreign key ID',
  ]) {
    test(
      'damaged lineage ($corruption) falls back to a first-join union',
      () async {
        a.pins = PinnedAssignments(keys: ['remote']);
        a.setCourse('1:1', _archived);
        await a.sync();
        await b.sync();
        await b.sync();
        final raw = jsonDecode(b.raw!) as Map<String, dynamic>;
        expect(raw['cursor'], greaterThan(0));
        final field = corruption.split(' ').first;
        if (corruption.endsWith('shape')) raw[field] = ['wrong type'];
        if (corruption.endsWith('ID')) {
          final foreign = await CloudSyncKeyMaterial.derive(
            masterKey: corruption.contains('account')
                ? Uint8List(32)
                : Uint8List.fromList(List.filled(32, 1)),
            accountHash: (corruption.contains('account') ? 'b' : 'a') * 64,
          );
          final oldId = foreign.courseEntryId('1:1');
          final current = raw['ancestors'][keys.courseEntryId('1:1')] as Map;
          expect(oldId, isNot(keys.courseEntryId('1:1')));
          raw[field] = {
            oldId: {'record': current, 'source': current['payload']},
          };
        }
        b.raw = switch (corruption) {
          'malformed JSON' => '{"ances',
          'non-object JSON' => '[]',
          _ => jsonEncode(raw),
        };
        b.pins = PinnedAssignments(keys: ['local']);
        b.setCourse('1:1', _allowed);
        expect(await b.sync(), CloudSyncStatus.synced);
        expect(b.pins.keys, ['remote', 'local']);
        expect(
          b.courses.entryFor('1:1'),
          _archived.copyWith(blockMode: CourseBlockMode.allowed),
        );
        expect(await a.sync(), CloudSyncStatus.synced);
        expect(a.pins, b.pins);
        expect(a.courses, b.courses);
      },
    );
  }

  for (final corruption in ['shape', 'envelope']) {
    test(
      'damaged outbox ($corruption) stops sync and keeps its evidence',
      () async {
        a.setCourse('1:1', _archived);
        server.afterPush = () {
          throw const CloudSyncTransportException(CloudSyncStatus.unavailable);
        };
        expect(await a.sync(), CloudSyncStatus.unavailable);
        final raw = jsonDecode(a.raw!) as Map<String, dynamic>;
        raw['applied'] = 'also damaged';
        if (corruption == 'shape') {
          raw['outbox'] = 'damaged';
        } else {
          raw['outbox']['items'][0]['envelope']['c'] = 'AAAA';
        }
        final damaged = jsonEncode(raw);
        a.raw = damaged;
        server.afterPush = null;
        server.events.clear();
        expect(await a.sync(), CloudSyncStatus.settingsOutboxDamaged);
        expect(server.events, isEmpty);
        expect(a.raw, damaged);
        expect(a.commits, 0);
      },
    );
  }

  test('damaged lineage still replays a validated pending outbox', () async {
    a.setCourse('1:1', _archived);
    server.afterPush = () {
      throw const CloudSyncTransportException(CloudSyncStatus.unavailable);
    };
    expect(await a.sync(), CloudSyncStatus.unavailable);
    final raw = jsonDecode(a.raw!) as Map<String, dynamic>;
    raw['superseded'] = 'damaged';
    final restarted = _Device(server, keys)..raw = jsonEncode(raw);
    server.afterPush = null;
    expect(await restarted.sync(), CloudSyncStatus.synced);
    expect(
      jsonEncode(server.batches[1].single.toJson()),
      jsonEncode(server.batches.first.single.toJson()),
    );
    expect(server.rows.values.single.version, 2);
    expect(await b.sync(), CloudSyncStatus.synced);
    expect(b.courses.isEmpty, isTrue);
  });

  test(
    'same-version altered contents and a lower authenticated version fail',
    () async {
      await server.seedCourse(keys, '1:1', _archived);
      await a.sync();
      final id = keys.courseEntryId('1:1');
      final old = server.rows[id]!;
      await server.seedCourse(keys, '1:1', _allowed, version: old.version);
      expect(await a.sync(), CloudSyncStatus.invalidRemoteData);
      await server.seedCourse(keys, '1:1', _archived, version: 2);
      expect(await a.sync(), CloudSyncStatus.synced);
      await server.seedCourse(keys, '1:1', _archived, version: 1);
      expect(await a.sync(), CloudSyncStatus.invalidRemoteData);
      expect(a.courses.entryFor('1:1'), _archived);
    },
  );

  test(
    'settings authentication binds version, ID, account and AAD domain',
    () async {
      const record = {
        'courseKey': '1:1',
        'override': {'archiveMode': 'archived'},
      };
      final id = keys.courseEntryId('1:1');
      final other = await CloudSyncKeyMaterial.derive(
        masterKey: Uint8List(32),
        accountHash: 'b' * 64,
      );
      expect(other.courseEntryId('1:1'), isNot(id));
      final sealed = await _crypto.encryptSettingsPayload(
        keys: keys,
        entryId: id,
        recordVersion: 1,
        payload: record,
      );
      final manual = await _crypto.encryptManualPayload(
        keys: keys,
        entryId: id,
        deleted: false,
        payload: record,
      );
      for (final (entryId, version, envelope) in [
        (id, 2, sealed),
        (keys.courseEntryId('1:2'), 1, sealed),
        (id, 1, manual),
      ]) {
        await expectLater(
          _crypto.decryptSettingsPayload(
            keys: keys,
            entryId: entryId,
            recordVersion: version,
            envelope: envelope,
          ),
          throwsA(isA<CloudSyncCryptoException>()),
        );
      }
      await server.seedCourse(
        keys,
        '1:1',
        _archived,
        entryId: keys.courseEntryId('1:2'),
      );
      expect(await b.sync(), CloudSyncStatus.invalidRemoteData);
      expect(b.commits, 0);
    },
  );

  test(
    'rejects local edits past max 32-bit item version before pushing',
    () async {
      await server.seedCourse(
        keys,
        '1:1',
        _allowed,
        version: cloudSyncMaxExpectedVersion + 1,
      );
      expect(await a.sync(), CloudSyncStatus.synced);
      a.setCourse('1:1', _archived);
      expect(await a.sync(), CloudSyncStatus.invalidLocalData);
      expect(server.batches, isEmpty);
    },
  );

  group('Issue-b Step 4 rollback baseline merge', () {
    test(
      'M17 engine: preserves same-version cloud pins not unpinned after recovery and merges post-recovery course edits per field',
      () async {
        // T0: cloud has pins v1={w1} and course 1:1 v1=auto.
        a.pins = PinnedAssignments(keys: ['w1']);
        a.setCourse('1:1', const CourseTermOverride());
        expect(await a.sync(), CloudSyncStatus.synced);
        expect(await b.sync(), CloudSyncStatus.synced);

        // T2 on peer B: course 1:1 goes archived (v2) then back to auto (v3),
        // while cloud pins stay at v1={w1}.
        b.setCourse('1:1', _archived);
        expect(await b.sync(), CloudSyncStatus.synced);
        b.setCourse('1:1', const CourseTermOverride());
        expect(await b.sync(), CloudSyncStatus.synced);

        // T1 rollback snapshot on A had local pins={} and course 1:1=archived.
        final baseline = SettingsRollbackBaseline(
          pinsRaw: const PinnedAssignments.empty().encode(),
          coursesRaw: CourseTermPreferences(
            entries: {'1:1': _archived},
          ).encode(),
        );
        // After recovery, user explicitly adds p_new and sets 1:1 blockMode=allowed
        // (leaving 1:1 archiveMode untouched at T1's archived).
        a.pins = PinnedAssignments(keys: ['p_new']);
        a.setCourse(
          '1:1',
          _archived.copyWith(blockMode: CourseBlockMode.allowed),
        );
        final capturedProtected = <String>{};
        final status = await a.syncWithBaseline(
          baseline,
          onProtectedPins: capturedProtected.addAll,
        );
        expect(status, CloudSyncStatus.synced);
        expect(capturedProtected, {'w1'});
        expect(a.pins.keys, ['w1', 'p_new']);
        // archiveMode yielded to newer cloud v3 (auto); blockMode kept user's post-recovery edit!
        expect(
          a.courses.entryFor('1:1'),
          const CourseTermOverride(blockMode: CourseBlockMode.allowed),
        );
      },
    );

    test(
      'M17 engine: respects explicit post-recovery unpin and does not revive pins deleted on newer cloud version',
      () async {
        a.pins = PinnedAssignments(keys: ['p_unpin', 'p_cloud_del']);
        expect(await a.sync(), CloudSyncStatus.synced);
        expect(await b.sync(), CloudSyncStatus.synced);

        // Cloud v2 removes p_cloud_del, keeps p_unpin.
        b.pins = PinnedAssignments(keys: ['p_unpin']);
        expect(await b.sync(), CloudSyncStatus.synced);

        // T1 had both p_unpin and p_cloud_del. After recovery user explicitly unpinned p_unpin.
        final baseline = SettingsRollbackBaseline(
          pinsRaw: PinnedAssignments(keys: ['p_unpin', 'p_cloud_del']).encode(),
        );
        a.pins = PinnedAssignments(keys: ['p_cloud_del']);
        final status = await a.syncWithBaseline(baseline);
        expect(status, CloudSyncStatus.synced);
        expect(a.pins.keys, isEmpty);
      },
    );

    test(
      'R1-P2-1 (P2-1): preserves explicit post-recovery manual pin reordering when cloud order did not change',
      () async {
        a.pins = PinnedAssignments(keys: ['x', 'y'], manuallyOrdered: true);
        expect(await a.sync(), CloudSyncStatus.synced);
        expect(await b.sync(), CloudSyncStatus.synced);

        // T1 and remote are both [x, y]; user reorders to [y, x] after recovery.
        final baseline = SettingsRollbackBaseline(
          pinsRaw: PinnedAssignments(
            keys: ['x', 'y'],
            manuallyOrdered: true,
          ).encode(),
        );
        a.pins = PinnedAssignments(keys: ['y', 'x'], manuallyOrdered: true);
        final status = await a.syncWithBaseline(baseline);
        expect(status, CloudSyncStatus.synced);
        expect(a.pins.keys, ['y', 'x']);
      },
    );

    test(
      'R2-P2-1 (P2-1): preserves explicit post-recovery pin reordering when unpushed T1 local additions coexist with same-version cloud pins',
      () async {
        a.pins = PinnedAssignments(keys: ['x'], manuallyOrdered: true);
        expect(await a.sync(), CloudSyncStatus.synced);

        // Ancestor = cloud = [x] (version 1); T1 had unpushed addition [x, a];
        // user reorders after recovery to [a, x].
        final baseline = SettingsRollbackBaseline(
          pinsRaw: PinnedAssignments(
            keys: ['x', 'a'],
            manuallyOrdered: true,
          ).encode(),
        );
        a.pins = PinnedAssignments(keys: ['a', 'x'], manuallyOrdered: true);
        final status = await a.syncWithBaseline(baseline);
        expect(status, CloudSyncStatus.synced);
        expect(a.pins.keys, ['a', 'x']);
      },
    );

    test(
      'R3-P1-5-engine (P1-05): V1-only pinned_assignment_ids_v1 baseline preserves explicit post-recovery unpin',
      () async {
        a.pins = PinnedAssignments(keys: ['w1']);
        expect(await a.sync(), CloudSyncStatus.synced);

        final baseline = AccountSwitchRecoveryCodec.extractRollbackBaseline(
          <String, dynamic>{
            'pinned_assignment_ids_v1': <String>['w1'],
          },
        );
        // User explicitly unpins w1 after recovery before first sync.
        a.pins = const PinnedAssignments.empty();
        final status = await a.syncWithBaseline(baseline);
        expect(status, CloudSyncStatus.synced);
        expect(a.pins.keys, isEmpty);
      },
    );
  });
}

class _Device {
  _Device(this.server, this.keys);

  final SettingsServer server;
  final CloudSyncKeyMaterial keys;
  var pins = const PinnedAssignments.empty();
  var courses = const CourseTermPreferences.empty();
  var coursework = const LocalCourseworkState.empty();
  Map<String, Set<String>> courseworkAliases = {};
  Map<String, String> aliases = {};
  String? raw;
  int commits = 0;
  int dropped = 0;
  int aliasConflicts = 0;
  final reportedAliasConflicts = <String>{};
  bool rejectCommit = false;

  void setCourse(String key, CourseTermOverride value) {
    courses = CourseTermPreferences(entries: {...courses.entries, key: value});
  }

  Future<CloudSyncStatus> sync() => syncWithBaseline(null);

  Future<CloudSyncStatus> syncWithBaseline(
    SettingsRollbackBaseline? rollbackBaseline, {
    void Function(Set<String> protectedPins)? onProtectedPins,
  }) => SettingsCloudSyncEngine(server).sync(
    keys: keys,
    binding: 'a' * 64,
    pins: pins,
    courses: courses,
    metadataRaw: raw,
    aliasToCanonical: aliases,
    rollbackBaseline: rollbackBaseline,
    beforeCommit: onProtectedPins == null
        ? null
        : (protected, _) async => onProtectedPins(protected),
    canCommit: () async => true,
    saveProgress: (metadata) async => raw = metadata,
    readCoursework: () async => coursework,
    courseworkAliases: courseworkAliases,
    onConflictingCourseworkAliases: (count) => aliasConflicts += count,
    reportedCourseworkAliasConflicts: reportedAliasConflicts,
    onCourseworkLimit: (limits) =>
        dropped = limits.cloudDropped + limits.localUnabsorbed,
    commit: (pins, courses, changes, metadata) async {
      if (rejectCommit) return false;
      final entries = {...coursework.entries};
      for (final entry in changes.entries) {
        expect(entries[entry.key], entry.value.before);
        if (entry.value.after case final after?) {
          entries[entry.key] = after;
        } else {
          entries.remove(entry.key);
        }
      }
      coursework = LocalCourseworkState(entries: entries);
      commits++;
      this.pins = pins;
      this.courses = courses;
      raw = metadata;
      return true;
    },
  );
}

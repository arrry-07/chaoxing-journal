import 'dart:convert';
import 'dart:math';

import '../models/cloud_sync_state.dart';
import '../models/course_term_preferences.dart';
import '../models/personal_workspace.dart';
import '../models/pinned_assignments.dart';
import 'cloud_sync_crypto.dart';
import 'cloud_sync_transport.dart';

typedef _Course = ({String courseKey, CourseTermOverride override});
typedef _Record = ({int version, Object value});
typedef _Edit = ({_Record record, Object source});
typedef _Batch = ({
  String opId,
  List<CloudSyncPushOperation> operations,
  Map<String, _Edit> edits,
});

class CloudSettingsPull {
  const CloudSettingsPull._(this._records, this._cursor);
  final Map<String, _Record> _records;
  final int _cursor;
  bool get isNotEmpty => _records.isNotEmpty;
}

class SettingsCloudSyncEngine {
  const SettingsCloudSyncEngine(this.transport);

  final CloudSyncTransport transport;
  static const _crypto = CloudSyncCrypto();
  static const _pullLimit = cloudSyncPullLimit;
  static const _pushLimit = cloudSyncPushLimit;
  static const _maxPins = 500;
  static const _pinsPerShard = 13;
  static const _pinsId = 'pins';
  static const _emptyCourse = CourseTermOverride();
  static const _invalidRemote =
      CloudSyncTransportException(CloudSyncStatus.invalidRemoteData);
  static const _capacity =
      CloudSyncTransportException(CloudSyncStatus.capacityExceeded);
  static const _invalidOutbox =
      CloudSyncTransportException(CloudSyncStatus.settingsOutboxDamaged);

  /// Recovery only treats an authenticated, completely validated pull as proof.
  Future<CloudSettingsPull> probe({
    required CloudSyncKeyMaterial keys,
    required Future<bool> Function() canCommit,
  }) =>
      _pull(keys, 0, canCommit);

  Future<CloudSyncStatus> sync({
    required CloudSyncKeyMaterial keys,
    required String binding,
    required PinnedAssignments pins,
    required CourseTermPreferences courses,
    required String? metadataRaw,
    required Map<String, String> aliasToCanonical,
    required Future<bool> Function() canCommit,
    required Future<void> Function(String metadata) saveProgress,
    required Future<void> Function(
      PinnedAssignments pins,
      CourseTermPreferences courses,
      String metadata,
    ) commit,
    CloudSettingsPull? recoveryPull,
    PinnedAssignments Function(PinnedAssignments)? prunePins,
  }) async {
    try {
      await _check(canCommit);
      final metadata = await _loadMetadata(keys, binding, metadataRaw);
      Future<void> persistProgress() async {
        await _check(canCommit);
        await saveProgress(metadata.encode());
        await _check(canCommit);
      }

      final remote = Map<String, _Record>.of(metadata.ancestors);
      for (final edit in metadata.applied.entries) {
        remote[edit.key] = edit.value.record;
      }
      Future<bool> sendBatch(_Batch batch, {bool replaying = false}) async {
        try {
          return await _send(keys, batch, metadata, remote, canCommit,
              replaying: replaying);
        } on CloudSyncTransportException catch (error) {
          // Capacity is checked before any writes. A successful creation
          // cannot later be rejected as a new ID because rows are retained.
          if (error.status == CloudSyncStatus.capacityExceeded ||
              (!replaying &&
                  error.status == CloudSyncStatus.invalidLocalData)) {
            metadata.outbox = null;
            await persistProgress();
          }
          rethrow;
        }
      }

      var cursor = metadata.cursor;
      if (metadata.outbox case final batch?) {
        await sendBatch(batch, replaying: true);
        await persistProgress();
        // A recovery probe can predate a successful replay.
        recoveryPull = null;
      }

      final local = <String, Object>{
        _pinsId: PinnedAssignments.fromJson(pins.toJson(), strict: true),
        for (final item in courses.entries.entries)
          keys.courseEntryId(item.key): _courseValue(item.key, item.value),
      };
      for (var round = 0; round < 3; round++) {
        final pulled =
            recoveryPull ?? await _pull(keys, cursor, canCommit, known: remote);
        recoveryPull = null;
        if (pulled._cursor < cursor) throw _invalidRemote;
        cursor = pulled._cursor;
        for (final item in pulled._records.entries) {
          _checkVersion(remote[item.key], item.value);
          remote[item.key] = item.value;
        }

        final desired = <String, Object>{};
        final edits = <String, _Edit>{};
        for (final id in {_pinsId, ...local.keys, ...remote.keys}) {
          final cloud = remote[id];
          final applied = metadata.applied[id];
          final ancestor = applied?.record ?? metadata.ancestors[id];
          final identity = local[id] ?? cloud?.value ?? ancestor!.value;
          final empty = switch (identity) {
            final _Course course =>
              _courseValue(course.courseKey, _emptyCourse),
            _ => const PinnedAssignments.empty(),
          };
          final physical = local[id] ?? empty;
          final localValue = applied == null
              ? physical
              : _merge(
                  applied.source,
                  applied.record.value,
                  physical,
                  aliasToCanonical,
                );
          var next = _merge(ancestor?.value ?? empty, localValue,
              cloud?.value ?? empty, aliasToCanonical);
          if (metadata.superseded[id] case final attempted?
              when attempted.source != physical) {
            // A newer peer version can supersede our write before replay.
            // Retain edits made since the attempt without advancing ancestry.
            final afterAttempt = _merge(attempted.source,
                attempted.record.value, physical, aliasToCanonical);
            next = _merge(
                attempted.record.value, afterAttempt, next, aliasToCanonical);
          }
          if (next is PinnedAssignments) {
            next = prunePins?.call(next) ?? next;
            if (next.keys.length > _maxPins) {
              throw _capacity;
            }
            PinnedAssignments.fromJson(next.toJson(), strict: true);
          }
          desired[id] = next;
          // Compare against the decoded wire value so a known alias can be
          // migrated even if no other user edit occurred.
          if (next != (cloud?.value ?? empty)) {
            final expectedVersion = cloud?.version ?? 0;
            if (expectedVersion > cloudSyncMaxExpectedVersion) {
              throw const CloudSyncTransportException(
                CloudSyncStatus.invalidLocalData,
              );
            }
            edits[id] = (
              record: (version: expectedVersion + 1, value: next),
              source: physical,
            );
          }
        }
        if ({...remote.keys, ...edits.keys}
                .where((id) => id != _pinsId)
                .length >
            CourseTermPreferences.maxEntries) {
          throw _capacity;
        }
        final nextCourses = CourseTermPreferences.fromJson({
          'version': 1,
          'entries': {
            for (final value in desired.values.whereType<_Course>())
              if (!value.override.isEmpty)
                value.courseKey: value.override.toJson(),
          },
        }, strict: true);
        // Validate and seal all changes before sending the first batch.
        final batches = <_Batch>[];
        if (edits.remove(_pinsId) case final pinsEdit?) {
          batches.add(await _makeBatch(keys, {_pinsId: pinsEdit}));
        }
        final courseEdits = edits.entries.toList();
        for (var start = 0; start < courseEdits.length; start += _pushLimit) {
          batches.add(await _makeBatch(
              keys, Map.fromEntries(courseEdits.skip(start).take(_pushLimit))));
        }
        var hasConflict = false;
        for (final batch in batches) {
          metadata.outbox = batch;
          await persistProgress();
          hasConflict = await sendBatch(batch);
          await persistProgress();
          if (hasConflict) break;
        }
        if (hasConflict) continue;

        final next = _SettingsMetadata(binding)
          ..cursor = cursor
          ..ancestors.addAll(remote);
        await _check(canCommit);
        await commit(
            desired[_pinsId]! as PinnedAssignments, nextCourses, next.encode());
        await _check(canCommit);
        return CloudSyncStatus.synced;
      }
      return CloudSyncStatus.conflictsPending;
    } on CloudSyncTransportException catch (error) {
      return await canCommit() ? error.status : CloudSyncStatus.sessionChanged;
    } on FormatException {
      return CloudSyncStatus.invalidLocalData;
    } on CloudSyncCryptoException {
      return CloudSyncStatus.invalidLocalData;
    }
  }

  static Future<void> _check(Future<bool> Function() canCommit) async {
    if (!await canCommit()) {
      throw const CloudSyncTransportException(CloudSyncStatus.sessionChanged);
    }
  }

  Future<CloudSettingsPull> _pull(
    CloudSyncKeyMaterial keys,
    int sinceSeq,
    Future<bool> Function() canCommit, {
    Map<String, _Record> known = const {},
  }) async {
    if (!transport.isConfigured) {
      throw const CloudSyncTransportException(CloudSyncStatus.notConfigured);
    }
    try {
      // One atomic pin write can race a multi-page read. Retry that read
      // from the original cursor if it straddled two pin group versions.
      for (var attempt = 0; attempt < 3; attempt++) {
        var cursor = sinceSeq;
        final records = <String, _Record>{};
        final shards = <String, _Record>{};
        var hasMore = true;
        while (hasMore) {
          await _check(canCommit);
          final page = await transport.pull(
              keys: keys, sinceSeq: cursor, limit: _pullLimit);
          await _check(canCommit);
          for (final row in page.items) {
            if (row.deleted ||
                row.seq <= cursor ||
                row.version <= 0 ||
                !isCloudSettingsEntryId(row.entryId)) {
              throw _invalidRemote;
            }
            cursor = row.seq;
            final payload = await _crypto.decryptSettingsPayload(
                keys: keys,
                entryId: row.entryId,
                recordVersion: row.version,
                envelope: row.envelope);
            final pin = !row.entryId.startsWith('c-');
            final value = _decodeValue(keys, row.entryId, payload, shard: pin);
            final record = (version: row.version, value: value);
            _checkWireVersion(known, row.entryId, record);
            final target = pin ? shards : records;
            final previous = target[row.entryId];
            if (previous != null && row.version <= previous.version) {
              throw _invalidRemote;
            }
            target[row.entryId] = record;
          }
          if (page.nextSinceSeq != cursor ||
              page.items.length > _pullLimit ||
              (page.hasMore && page.items.length != _pullLimit) ||
              records.length > CourseTermPreferences.maxEntries) {
            throw _invalidRemote;
          }
          hasMore = page.hasMore;
        }
        if (shards.isNotEmpty) {
          final versions = shards.values.map((part) => part.version).toSet();
          if (versions.length != 1 ||
              shards.length != cloudSettingsPinShardCount) {
            continue;
          }
          records[_pinsId] = _joinPins(shards);
        }
        return CloudSettingsPull._(records, cursor);
      }
    } on FormatException {
      throw _invalidRemote;
    } on CloudSyncCryptoException {
      throw _invalidRemote;
    }
    throw _invalidRemote;
  }

  static _Record _joinPins(Map<String, _Record> shards) {
    final first = shards[_pinsId] ?? PersonalWorkspace.bad();
    final ordered = (first.value as PinnedAssignments).manuallyOrdered;
    final keys = <String>[];
    var end = false;
    for (var slot = 0; slot < cloudSettingsPinShardCount; slot++) {
      final shard = shards[cloudSettingsPinId(slot)] ?? PersonalWorkspace.bad();
      final value = shard.value as PinnedAssignments;
      if (shard.version != first.version ||
          value.manuallyOrdered != ordered ||
          (end && value.isNotEmpty)) {
        PersonalWorkspace.bad();
      }
      keys.addAll(value.keys);
      end = value.keys.length < _pinsPerShard;
    }
    return (
      version: first.version,
      value: PinnedAssignments.fromJson(
        {'keys': keys, 'manuallyOrdered': ordered},
        strict: true,
      )
    );
  }

  static PinnedAssignments _pinShard(PinnedAssignments pins, int slot) =>
      PinnedAssignments(
        keys: pins.keys.skip(slot * _pinsPerShard).take(_pinsPerShard),
        manuallyOrdered: pins.manuallyOrdered,
      );

  static void _checkWireVersion(
      Map<String, _Record> known, String entryId, _Record record) {
    if (entryId.startsWith('c-')) {
      _checkVersion(known[entryId], record);
    } else if (known[_pinsId] case final group?) {
      final slot = entryId == _pinsId ? 0 : int.parse(entryId.substring(5));
      _checkVersion((
        version: group.version,
        value: _pinShard(group.value as PinnedAssignments, slot),
      ), record);
    }
  }

  static void _checkVersion(_Record? known, _Record record) {
    if (known != null &&
        (known.version > record.version ||
            (known.version == record.version && known.value != record.value))) {
      throw _invalidRemote;
    }
  }

  Future<bool> _send(
    CloudSyncKeyMaterial keys,
    _Batch batch,
    _SettingsMetadata metadata,
    Map<String, _Record> remote,
    Future<bool> Function() canCommit, {
    bool replaying = false,
  }) async {
    await _check(canCommit);
    final response =
        await transport.push(keys: keys, operations: batch.operations);
    await _check(canCommit);
    final remaining = {
      for (final op in batch.operations) op.entryId: op.expectedVersion,
    };
    final applied = <String>{};
    for (final ack in response.applied) {
      if (remaining.remove(ack.entryId) != ack.version - 1 || ack.seq <= 0) {
        throw _invalidRemote;
      }
      applied.add(ack.entryId);
    }
    final superseded = <String>{};
    final historical = <String>{};
    for (final conflict in response.conflicts) {
      final expected = remaining.remove(conflict.entryId);
      if (expected == null) throw _invalidRemote;
      if (conflict.current case final current?) {
        if (current.entryId != conflict.entryId ||
            current.deleted ||
            current.seq <= 0 ||
            current.version <= 0) {
          throw _invalidRemote;
        }
        try {
          final clear = await _crypto.decryptSettingsPayload(
            keys: keys,
            entryId: current.entryId,
            recordVersion: current.version,
            envelope: current.envelope,
          );
          final value = _decodeValue(keys, current.entryId, clear,
              shard: !current.entryId.startsWith('c-'));
          _checkWireVersion(remote, current.entryId,
              (version: current.version, value: value));
        } on FormatException {
          throw _invalidRemote;
        } on CloudSyncCryptoException {
          throw _invalidRemote;
        }
        if (conflict.appliedEarlier) {
          if (current.version <= expected + 1) throw _invalidRemote;
          historical.add(current.entryId);
        }
        if (replaying && current.version > expected + 1) {
          superseded.add(
              current.entryId.startsWith('c-') ? current.entryId : _pinsId);
        }
      } else if (expected > 0 || conflict.appliedEarlier) {
        throw _invalidRemote;
      }
    }
    if (remaining.isNotEmpty ||
        (batch.edits.containsKey(_pinsId) &&
            applied.isNotEmpty &&
            response.conflicts.isNotEmpty)) {
      throw _invalidRemote;
    }
    for (final id in applied) {
      final logicalId = id.startsWith('c-') ? id : _pinsId;
      final edit = batch.edits[logicalId]!;
      metadata.applied[logicalId] = edit;
      metadata.superseded.remove(logicalId);
      remote[logicalId] = edit.record;
    }
    // A pin revision was atomic, so no individual shard can advance its ancestry.
    final appliedEarlier = batch.edits.containsKey(_pinsId)
        ? (historical.length == cloudSettingsPinShardCount
            ? const {_pinsId}
            : const <String>{})
        : historical;
    for (final id in appliedEarlier) {
      metadata.applied[id] = batch.edits[id]!;
      metadata.superseded.remove(id);
      superseded.remove(id);
    }
    for (final id in superseded) {
      metadata.superseded[id] = batch.edits[id]!;
    }
    metadata.outbox = null;
    return response.conflicts.isNotEmpty;
  }

  Future<_Batch> _makeBatch(
      CloudSyncKeyMaterial keys, Map<String, _Edit> edits) async {
    final operations = <CloudSyncPushOperation>[];
    Future<void> add(
        String id, int version, Map<String, Object?> payload) async {
      operations.add(CloudSyncPushOperation(
        entryId: id,
        expectedVersion: version - 1,
        deleted: false,
        envelope: await _crypto.encryptSettingsPayload(
            keys: keys, entryId: id, recordVersion: version, payload: payload),
      ));
    }

    for (final item in edits.entries) {
      final record = item.value.record;
      if (record.value case final PinnedAssignments pins) {
        for (var slot = 0; slot < cloudSettingsPinShardCount; slot++) {
          await add(cloudSettingsPinId(slot), record.version,
              _pinShard(pins, slot).toJson());
        }
      } else {
        await add(item.key, record.version, _encodeValue(record.value));
      }
    }
    final random = Random.secure();
    final opId = base64UrlEncode(List.generate(16, (_) => random.nextInt(256)));
    return (opId: opId, operations: operations, edits: edits);
  }

  static _Course _courseValue(String key, CourseTermOverride value) =>
      (courseKey: key, override: value);

  static Object _decodeValue(CloudSyncKeyMaterial keys, String id, Object? raw,
      {bool shard = false}) {
    if (!isCloudSettingsEntryId(id)) PersonalWorkspace.bad();
    if (!id.startsWith('c-')) {
      if (!shard && id != _pinsId) PersonalWorkspace.bad();
      final pins = PinnedAssignments.fromJson(raw, strict: true);
      if (shard && pins.keys.length > _pinsPerShard) PersonalWorkspace.bad();
      return pins;
    }
    final value = PersonalWorkspace.map(raw, {'courseKey', 'override'});
    final courseKey = value['courseKey'];
    final override = value['override'];
    if (courseKey is! String ||
        !CourseTermPreferences.isValidCourseKey(courseKey) ||
        keys.courseEntryId(courseKey) != id ||
        override is! Map<String, Object?>) {
      PersonalWorkspace.bad();
    }
    return _courseValue(
        courseKey,
        override.isEmpty
            ? _emptyCourse
            : CourseTermOverride.fromJson(override, strict: true));
  }

  static Map<String, Object?> _encodeValue(Object value) => switch (value) {
        final PinnedAssignments pins => pins.toJson(),
        final _Course course => {
            'courseKey': course.courseKey,
            'override': course.override.toJson()
          },
        _ => throw StateError('Unsupported settings value'),
      };

  static Object _merge(
      Object base, Object local, Object remote, Map<String, String> aliases) {
    if (local case final _Course course) {
      final a = (base as _Course).override;
      final l = course.override;
      final r = (remote as _Course).override;
      final leftCursor = l.dismissedRecallCursorUtc;
      final rightCursor = r.dismissedRecallCursorUtc;
      return _courseValue(
          course.courseKey,
          CourseTermOverride(
            manualTermKey:
                _choose(a.manualTermKey, l.manualTermKey, r.manualTermKey),
            archiveMode: _choose(a.archiveMode, l.archiveMode, r.archiveMode),
            blockMode: _choose(a.blockMode, l.blockMode, r.blockMode),
            dismissedRecallCursorUtc: leftCursor != null && rightCursor != null
                ? (leftCursor.isAfter(rightCursor) ? leftCursor : rightCursor)
                : _choose(a.dismissedRecallCursorUtc, leftCursor, rightCursor),
          ));
    }
    return _mergePins(base as PinnedAssignments, local as PinnedAssignments,
        remote as PinnedAssignments, aliases);
  }

  static T _choose<T>(T ancestor, T local, T remote) =>
      remote == ancestor ? local : remote;

  static PinnedAssignments _mergePins(
    PinnedAssignments base,
    PinnedAssignments local,
    PinnedAssignments remote,
    Map<String, String> aliases,
  ) {
    Set<String> canonical(PinnedAssignments pins) =>
        {for (final key in pins.keys) aliases[key] ?? key};
    final a = canonical(base);
    final l = canonical(local);
    final r = canonical(remote);
    final common = a.intersection(l).intersection(r);
    final baseOrder = a.where(common.contains).toList();
    final localOrder = l.where(common.contains).toList();
    final remoteOrder = r.where(common.contains).toList();
    var remoteReordered = false;
    for (var i = 0; i < baseOrder.length; i++) {
      if (remoteOrder[i] != baseOrder[i]) remoteReordered = true;
    }
    final anchors = remoteReordered ? remoteOrder : localOrder;
    final added = <String>{};
    final after = <String, List<String>>{};
    final tail = <String>[];
    for (final source in [r, l]) {
      String? anchor;
      var remaining = common.length;
      for (final key in source) {
        if (common.contains(key)) {
          anchor = key;
          remaining--;
        } else if (!a.contains(key) && added.add(key)) {
          // An insertion at the end of a source stays at the end when the
          // other device reorders the surviving ancestral keys.
          final bucket = anchor == null || remaining == 0
              ? tail
              : after.putIfAbsent(anchor, () => []);
          bucket.add(key);
        }
      }
    }
    return PinnedAssignments(
      keys: [
        for (final key in anchors) ...[key, ...?after[key]],
        ...tail
      ],
      manuallyOrdered: _choose(
          base.manuallyOrdered, local.manuallyOrdered, remote.manuallyOrdered),
    );
  }

  Future<_SettingsMetadata> _loadMetadata(
      CloudSyncKeyMaterial keys, String binding, String? raw) async {
    final metadata = _SettingsMetadata(binding);
    if (raw == null) return metadata;
    final Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } on FormatException {
      return metadata;
    }
    if (decoded is! Map<String, Object?> || decoded['binding'] != binding) {
      return metadata;
    }
    _Record readRecord(String id, Object? raw) {
      final item = PersonalWorkspace.map(raw, {'version', 'payload'});
      final version = item['version'];
      if (version is! int || version <= 0) PersonalWorkspace.bad();
      return (version: version, value: _decodeValue(keys, id, item['payload']));
    }

    Map<String, _Edit> readEdits(Object? raw) {
      if (raw is! Map<String, Object?> ||
          raw.length > CourseTermPreferences.maxEntries + 1) {
        PersonalWorkspace.bad();
      }
      return {
        for (final item in raw.entries)
          item.key: (
            record: readRecord(
                item.key,
                PersonalWorkspace.map(
                    item.value, {'record', 'source'})['record']),
            source: _decodeValue(keys, item.key, (item.value as Map)['source']),
          ),
      };
    }

    try {
      final cursor = decoded['cursor'];
      final ancestors = decoded['ancestors'];
      if (cursor is! int ||
          cursor < 0 ||
          ancestors is! Map<String, Object?> ||
          ancestors.length > CourseTermPreferences.maxEntries + 1) {
        PersonalWorkspace.bad();
      }
      final values = {
        for (final item in ancestors.entries)
          item.key: readRecord(item.key, item.value),
      };
      metadata.cursor = cursor;
      metadata.ancestors.addAll(values);
    } on FormatException {
      // Re-pull every row and use first-join semantics for the damaged ancestor.
      // The separately validated outbox remains replayable.
    }
    try {
      final applied = readEdits(decoded['applied']);
      final superseded = decoded.containsKey('superseded')
          ? readEdits(decoded['superseded'])
          : const <String, _Edit>{};
      metadata.applied.addAll(applied);
      metadata.superseded.addAll(superseded);
    } on FormatException {
      // An invalid write history cannot establish a trusted ancestor.
      metadata.cursor = 0;
      metadata.ancestors.clear();
    }
    if (!decoded.containsKey('outbox')) return metadata;
    try {
      final outbox =
          PersonalWorkspace.map(decoded['outbox'], {'opId', 'items', 'edits'});
      final opId = outbox['opId'];
      final items = outbox['items'];
      if (opId is! String ||
          opId.isEmpty ||
          items is! List ||
          items.isEmpty ||
          items.length > _pushLimit) {
        PersonalWorkspace.bad();
      }
      final edits = readEdits(outbox['edits']);
      final operations = <CloudSyncPushOperation>[];
      final ids = <String>{};
      final shards = <String, _Record>{};
      for (final item in items) {
        if (item
            case {
              'entry_id': final String id,
              'expected_version': final int version,
              'deleted': false,
              'envelope': final Map<String, Object?> envelope,
            }
            when isCloudSettingsEntryId(id) &&
                ids.add(id) &&
                version >= 0 &&
                version <= cloudSyncMaxExpectedVersion) {
          final clear = await _crypto.decryptSettingsPayload(
            keys: keys,
            entryId: id,
            recordVersion: version + 1,
            envelope: envelope,
          );
          final pin = !id.startsWith('c-');
          final record = (
            version: version + 1,
            value: _decodeValue(keys, id, clear, shard: pin)
          );
          if (pin) {
            shards[id] = record;
          } else if (edits[id]?.record != record) {
            PersonalWorkspace.bad();
          }
          operations.add(CloudSyncPushOperation(
            entryId: id,
            expectedVersion: version,
            deleted: false,
            envelope: envelope,
          ));
        } else {
          PersonalWorkspace.bad();
        }
      }
      if (shards.isNotEmpty) {
        if (shards.length != operations.length ||
            shards.length != cloudSettingsPinShardCount ||
            edits.length != 1 ||
            _joinPins(shards) != edits[_pinsId]?.record) {
          PersonalWorkspace.bad();
        }
      } else if (edits.length != operations.length) {
        PersonalWorkspace.bad();
      }
      metadata.outbox = (opId: opId, operations: operations, edits: edits);
    } on FormatException {
      throw _invalidOutbox;
    } on CloudSyncCryptoException {
      throw _invalidOutbox;
    }
    return metadata;
  }
}

class _SettingsMetadata {
  _SettingsMetadata(this.binding);

  final String binding;
  int cursor = 0;
  final ancestors = <String, _Record>{};
  final applied = <String, _Edit>{};
  final superseded = <String, _Edit>{};
  _Batch? outbox;

  String encode() {
    Map<String, Object?> record(_Record item) => {
          'version': item.version,
          'payload': SettingsCloudSyncEngine._encodeValue(item.value),
        };
    Map<String, Object?> edits(Map<String, _Edit> items) => {
          for (final item in items.entries)
            item.key: {
              'record': record(item.value.record),
              'source': SettingsCloudSyncEngine._encodeValue(item.value.source),
            },
        };
    final batch = outbox;
    return jsonEncode({
      'binding': binding,
      'cursor': cursor,
      'ancestors': {
        for (final item in ancestors.entries) item.key: record(item.value)
      },
      'applied': edits(applied),
      if (superseded.isNotEmpty) 'superseded': edits(superseded),
      if (batch != null)
        'outbox': {
          'opId': batch.opId,
          'items': batch.operations.map((op) => op.toJson()).toList(),
          'edits': edits(batch.edits),
        },
    });
  }
}

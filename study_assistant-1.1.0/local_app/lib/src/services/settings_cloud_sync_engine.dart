import 'dart:convert';
import 'dart:math';

import 'package:journal_core/journal_core.dart';
import 'cloud_sync_transport.dart';

typedef _Course = ({String courseKey, CourseTermOverride override});
typedef _DeadlineOpinion = ({DateTime? at});
typedef _Work = ({String key, bool? completed, _DeadlineOpinion? deadline});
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
  static const _maxCoursework = 2000;
  static const _pinsPerShard = 13;
  static const _pinsId = 'pins';
  static const _emptyCourse = CourseTermOverride();
  static const _invalidRemote = CloudSyncTransportException(
    CloudSyncStatus.invalidRemoteData,
  );
  static const _capacity = CloudSyncTransportException(
    CloudSyncStatus.capacityExceeded,
  );
  static const _invalidOutbox = CloudSyncTransportException(
    CloudSyncStatus.settingsOutboxDamaged,
  );

  static const _kind = CloudSettingsEntryKind.of;

  static bool _withinDomainLimits(Iterable<String> ids) {
    final counts = <CloudSettingsEntryKind, int>{};
    for (final id in ids) {
      final kind = _kind(id);
      counts.update(kind, (count) => count + 1, ifAbsent: () => 1);
    }
    return (counts[CloudSettingsEntryKind.course] ?? 0) <=
            CourseTermPreferences.maxEntries &&
        (counts[CloudSettingsEntryKind.coursework] ?? 0) <= _maxCoursework &&
        (counts[CloudSettingsEntryKind.pins] ?? 0) <= 1;
  }

  /// Recovery only treats an authenticated, completely validated pull as proof.
  Future<CloudSettingsPull> probe({
    required CloudSyncKeyMaterial keys,
    required Future<bool> Function() canCommit,
  }) => _pull(keys, 0, canCommit);

  Future<Set<String>?> syncedCourseworkKeys({
    required CloudSyncKeyMaterial keys,
    required String binding,
    required String metadataRaw,
  }) async {
    try {
      final metadata = await _loadMetadata(keys, binding, metadataRaw);
      if (!metadata.hasTrustedLineage) return null;
      return {
        for (final value in [
          ...metadata.ancestors.values.map((row) => row.value),
          ...metadata.applied.values.map((edit) => edit.record.value),
          ...?metadata.outbox?.edits.values.map((edit) => edit.record.value),
        ].whereType<_Work>())
          value.key,
      };
    } on CloudSyncTransportException {
      return null;
    }
  }

  Future<CloudSyncStatus> sync({
    required CloudSyncKeyMaterial keys,
    required String binding,
    required PinnedAssignments pins,
    required CourseTermPreferences courses,
    required String? metadataRaw,
    required Map<String, String> aliasToCanonical,
    required Future<bool> Function() canCommit,
    required Future<void> Function(String metadata) saveProgress,
    Future<void> Function()? beforePush,
    bool Function()? ownsSession,
    required Future<LocalCourseworkState> Function() readCoursework,
    required Future<bool> Function(
      PinnedAssignments pins,
      CourseTermPreferences courses,
      Map<String, CourseworkSyncChange> changes,
      String metadata,
    )
    commit,
    CloudSettingsPull? recoveryPull,
    SettingsRollbackBaseline? rollbackBaseline,
    PinnedAssignments Function(PinnedAssignments, LocalCourseworkState)?
    prunePins,
    PinnedAssignments Function(
      PinnedAssignments,
      LocalCourseworkState,
      Set<String>,
    )?
    prunePinsWithProtected,
    Future<void> Function(
      Set<String> protectedCloudPinKeys,
      String expectedCommitDigest,
    )?
    beforeCommit,
    Map<String, Set<String>> courseworkAliases = const {},
    void Function(({int cloudDropped, int localUnabsorbed}))? onCourseworkLimit,
    void Function(int count)? onConflictingCourseworkAliases,
    Set<String>? reportedCourseworkAliasConflicts,
  }) async {
    try {
      await _check(canCommit);
      final metadata = await _loadMetadata(keys, binding, metadataRaw);
      Future<void> persistProgress() async {
        await _check(canCommit);
        await saveProgress(metadata.encode());
        await _check(canCommit);
      }

      final remote = {...metadata.ancestors, ...metadata.deferred};
      for (final edit in metadata.applied.entries) {
        remote[edit.key] = edit.value.record;
      }
      Future<bool> sendBatch(_Batch batch, {bool replaying = false}) async {
        await _check(canCommit);
        await beforePush?.call();
        if (ownsSession == null) {
          await _check(canCommit);
        } else if (!ownsSession()) {
          throw const CloudSyncTransportException(
            CloudSyncStatus.sessionChanged,
          );
        }
        try {
          return await _send(
            keys,
            batch,
            metadata,
            remote,
            canCommit,
            replaying: replaying,
          );
        } on CloudSyncTransportException catch (error) {
          // Capacity is checked before any writes. A successful creation
          // cannot later be rejected as a new ID because rows are retained.
          if (error.status == CloudSyncStatus.capacityExceeded ||
              (!replaying &&
                  error.status == CloudSyncStatus.invalidLocalData)) {
            metadata.outbox = null;
            await persistProgress();
          }
          if (error.courseworkCapacity ||
              (error.status == CloudSyncStatus.capacityExceeded &&
                  _kind(batch.operations.first.entryId) ==
                      CloudSettingsEntryKind.course)) {
            return true;
          }
          rethrow;
        }
      }

      var cursor = metadata.v2Pulled ? metadata.cursor : 0;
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
      final t1Pins = _decodeBaselinePins(rollbackBaseline?.pinsRaw);
      final t1CourseById = _decodeBaselineCourses(
        keys,
        rollbackBaseline?.coursesRaw,
      );
      final t1WorkById = _decodeBaselineWork(
        keys,
        rollbackBaseline?.courseworkRaw,
      );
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
        final physicalWork = await readCoursework();
        LocalCourseworkState.decode(physicalWork.encode());
        final localWork = {
          for (final entry in physicalWork.entries.entries)
            if (LocalCourseworkState.isSyncedKey(entry.key))
              keys.workEntryId(entry.key): _workValue(entry.key, entry.value),
        };
        final conflictedAliases = <String, String>{};
        for (final id in {...localWork.keys, ...remote.keys}) {
          final cloud = remote[id]?.value;
          final localValue = localWork[id];
          final identity = localValue ?? cloud;
          if (identity is! _Work ||
              (metadata.hasTrustedLineage &&
                  (metadata.applied.containsKey(id) ||
                      metadata.ancestors.containsKey(id)))) {
            continue;
          }
          final aliases = [
            for (final key
                in courseworkAliases[identity.key] ?? const <String>{})
              if (physicalWork.entries[key] case final entry?
                  when LocalCourseworkState.canMergeAlias(identity.key, key))
                _workValue(identity.key, entry),
          ];
          if (aliases.isEmpty) continue;
          final completions = aliases
              .map((alias) => alias.completed)
              .nonNulls
              .toSet();
          final deadlines = aliases
              .map((alias) => alias.deadline)
              .nonNulls
              .toSet();
          if (completions.length > 1 || deadlines.length > 1) {
            conflictedAliases[id] = identity.key;
            continue;
          }
          final remoteWork = cloud as _Work?;
          final before =
              localValue ??
              _workValue(identity.key, const LocalCourseworkEntry());
          localWork[id] = (
            key: before.key,
            completed:
                before.completed ??
                (remoteWork?.completed == null
                    ? completions.firstOrNull
                    : null),
            deadline:
                before.deadline ??
                (remoteWork?.deadline == null ? deadlines.firstOrNull : null),
          );
        }

        final desired = <String, Object>{};
        final edits = <String, _Edit>{};
        var protectedCloudPinKeys = <String>{};
        for (final id in {
          _pinsId,
          ...local.keys,
          ...localWork.keys,
          ...remote.keys,
        }) {
          if (conflictedAliases.containsKey(id)) continue;
          final cloud = remote[id];
          final applied = metadata.applied[id];
          final ancestor = applied?.record ?? metadata.ancestors[id];
          final identity =
              local[id] ?? localWork[id] ?? cloud?.value ?? ancestor!.value;
          final Object empty = switch (identity) {
            final _Course course => _courseValue(
              course.courseKey,
              _emptyCourse,
            ),
            final _Work work => _workValue(
              work.key,
              const LocalCourseworkEntry(),
            ),
            _ => const PinnedAssignments.empty(),
          };
          final physical = local[id] ?? localWork[id] ?? empty;
          final localValue = applied == null
              ? physical
              : _merge(
                  applied.source,
                  applied.record.value,
                  physical,
                  aliasToCanonical,
                );
          Object next;
          if (rollbackBaseline != null) {
            final cloudAdvanced =
                cloud != null && cloud.version > (ancestor?.version ?? 0);
            if (id == _pinsId) {
              final mergedPinsResult = _mergePinsWithRollbackBaseline(
                base: (ancestor?.value ?? empty) as PinnedAssignments,
                t1Baseline: t1Pins,
                local: localValue as PinnedAssignments,
                remote: (cloud?.value ?? empty) as PinnedAssignments,
                aliases: aliasToCanonical,
                cloudAdvanced: cloudAdvanced,
              );
              next = mergedPinsResult.merged;
              protectedCloudPinKeys = mergedPinsResult.protectedCloudKeys;
            } else {
              next = _mergeWithRollbackBaseline(
                base: ancestor?.value ?? empty,
                t1Baseline: identity is _Course
                    ? (t1CourseById[id] ?? empty)
                    : (t1WorkById[id] ?? empty),
                local: localValue,
                remote: cloud?.value ?? empty,
                cloudAdvanced: cloudAdvanced,
                hasLocalWork:
                    identity is! _Work ||
                    localWork.containsKey(id) ||
                    t1WorkById.containsKey(id),
              );
            }
          } else {
            next = identity is _Work && !localWork.containsKey(id)
                ? cloud?.value ?? empty
                : _merge(
                    ancestor?.value ?? empty,
                    localValue,
                    cloud?.value ?? empty,
                    aliasToCanonical,
                  );
          }
          if (metadata.superseded[id] case final attempted?
              when attempted.source != physical &&
                  (identity is! _Work || localWork.containsKey(id))) {
            // A newer peer version can supersede our write before replay.
            // Retain edits made since the attempt without advancing ancestry.
            final afterAttempt = _merge(
              attempted.source,
              attempted.record.value,
              physical,
              aliasToCanonical,
            );
            next = _merge(
              attempted.record.value,
              afterAttempt,
              next,
              aliasToCanonical,
            );
          }
          desired[id] = next;
          // Compare against the decoded wire value so a known alias can be
          // migrated even if no other user edit occurred.
          if (id != _pinsId && next != (cloud?.value ?? empty)) {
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
        final orderedCourses =
            desired.entries.where((entry) => entry.value is _Course).toList()
              ..sort(
                (a, b) => (a.value as _Course).courseKey.compareTo(
                  (b.value as _Course).courseKey,
                ),
              );
        var courseSlots =
            CourseTermPreferences.maxEntries -
            remote.keys
                .where((id) => _kind(id) == CloudSettingsEntryKind.course)
                .length;
        for (final entry in orderedCourses) {
          if (remote.containsKey(entry.key) || !edits.containsKey(entry.key)) {
            continue;
          }
          if (courseSlots > 0) {
            courseSlots--;
          } else {
            edits.remove(entry.key);
          }
        }
        final dropped = <String>{};
        var available =
            _maxCoursework -
            remote.keys
                .where((id) => _kind(id) == CloudSettingsEntryKind.coursework)
                .length;
        final orderedWork =
            desired.entries.where((entry) => entry.value is _Work).toList()
              ..sort(
                (a, b) =>
                    (a.value as _Work).key.compareTo((b.value as _Work).key),
              );
        for (final entry in orderedWork) {
          if (remote.containsKey(entry.key) || !edits.containsKey(entry.key)) {
            continue;
          }
          if (available > 0) {
            available--;
          } else {
            dropped.add(entry.key);
            edits.remove(entry.key);
          }
        }
        final workEntries = {...physicalWork.entries};
        final unabsorbed = <String>{};
        for (final entry in orderedWork) {
          if (dropped.contains(entry.key)) continue;
          final value = entry.value as _Work;
          final before = physicalWork.entries[value.key];
          final deadline = value.deadline?.at;
          final candidate = LocalCourseworkEntry(
            locallyCompleted: value.completed == true,
            completionCleared: value.completed == false,
            manualDeadlineAt: deadline?.toLocal(),
            manualDeadlineCleared: value.deadline != null && deadline == null,
            officialTakenOver:
                deadline != null &&
                before?.manualDeadlineAt?.toUtc() == deadline &&
                before?.officialTakenOver == true,
          );
          final aliases = (courseworkAliases[value.key] ?? const <String>{})
              .where(
                (key) =>
                    LocalCourseworkState.canMergeAlias(value.key, key) &&
                    workEntries.containsKey(key),
              )
              .toList();
          final count =
              workEntries.length -
              aliases.length -
              (workEntries.containsKey(value.key) ? 1 : 0) +
              (candidate.isEmpty ? 0 : 1);
          if (count > LocalCourseworkState.maxEntries) {
            unabsorbed.add(entry.key);
            edits.remove(entry.key);
          } else {
            for (final alias in aliases) {
              workEntries.remove(alias);
            }
            if (candidate.isEmpty) {
              workEntries.remove(value.key);
            } else {
              workEntries[value.key] = candidate;
            }
          }
        }
        final projectedWork = LocalCourseworkState.decode(
          LocalCourseworkState(entries: workEntries).encode(),
        );
        final mergedPins = desired[_pinsId]! as PinnedAssignments;
        final nextPins =
            prunePinsWithProtected?.call(
              mergedPins,
              projectedWork,
              protectedCloudPinKeys,
            ) ??
            prunePins?.call(mergedPins, projectedWork) ??
            mergedPins;
        if (nextPins.keys.length > _maxPins) throw _capacity;
        PinnedAssignments.fromJson(nextPins.toJson(), strict: true);
        final cloudPins = remote[_pinsId];
        if (nextPins != (cloudPins?.value ?? const PinnedAssignments.empty())) {
          final version = cloudPins?.version ?? 0;
          if (version > cloudSyncMaxExpectedVersion) {
            throw const CloudSyncTransportException(
              CloudSyncStatus.invalidLocalData,
            );
          }
          edits[_pinsId] = (
            record: (version: version + 1, value: nextPins),
            source: local[_pinsId]!,
          );
        }
        final changes = <String, CourseworkSyncChange>{
          for (final key in {...physicalWork.entries.keys, ...workEntries.keys})
            if (physicalWork.entries[key] != workEntries[key])
              key: (before: physicalWork.entries[key], after: workEntries[key]),
          // Also compare locally edited rows that ended up unchanged on disk.
          for (final edit in edits.values)
            if (edit.record.value case final _Work work)
              work.key: (
                before: physicalWork.entries[work.key],
                after: workEntries[work.key],
              ),
        };
        final courseEntries = <String, CourseTermOverride>{
          for (final value in orderedCourses.map(
            (entry) => entry.value as _Course,
          ))
            if (!value.override.isEmpty &&
                courses.entries.containsKey(value.courseKey))
              value.courseKey: value.override,
        };
        final unabsorbedWorkCount = unabsorbed.length;
        for (final entry in orderedCourses) {
          final value = entry.value as _Course;
          if (value.override.isEmpty ||
              courseEntries.containsKey(value.courseKey)) {
            continue;
          }
          if (courseEntries.length < CourseTermPreferences.maxEntries) {
            courseEntries[value.courseKey] = value.override;
          } else {
            unabsorbed.add(entry.key);
            edits.remove(entry.key);
          }
        }
        final nextCourses = CourseTermPreferences.decode(
          CourseTermPreferences(entries: courseEntries).encode(),
        );
        // Validate and seal all changes before sending the first batch.
        final batches = <_Batch>[];
        if (edits.remove(_pinsId) case final pinsEdit?) {
          batches.add(await _makeBatch(keys, {_pinsId: pinsEdit}));
        }
        for (final kind in [
          CloudSettingsEntryKind.course,
          CloudSettingsEntryKind.coursework,
        ]) {
          final domainEdits = edits.entries
              .where((entry) => _kind(entry.key) == kind)
              .toList();
          for (var start = 0; start < domainEdits.length; start += _pushLimit) {
            batches.add(
              await _makeBatch(
                keys,
                Map.fromEntries(domainEdits.skip(start).take(_pushLimit)),
              ),
            );
          }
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
          // Revisit unabsorbed rows when local capacity becomes available.
          ..cursor = unabsorbed.isEmpty ? cursor : 0
          ..v2Pulled = true
          ..ancestors.addEntries(
            remote.entries.where(
              (entry) =>
                  !unabsorbed.contains(entry.key) &&
                  !conflictedAliases.containsKey(entry.key),
            ),
          );
        var deferredSlots =
            _maxCoursework -
            next.ancestors.keys
                .where((id) => _kind(id) == CloudSettingsEntryKind.coursework)
                .length;
        for (final id in conflictedAliases.keys) {
          final row = remote[id];
          if (row == null) continue;
          if (deferredSlots > 0) {
            next.deferred[id] = row;
            deferredSlots--;
          } else {
            // An uncached row must remain reachable on the next pull.
            next.cursor = 0;
          }
        }
        await _check(canCommit);
        if (beforeCommit != null && rollbackBaseline != null) {
          final prevSeq = int.tryParse(metadata.reconcileToken ?? '') ?? 0;
          next.reconcileToken = '${prevSeq + 1}';
        }
        final nextMetadataRaw = next.encode();
        if (beforeCommit != null && rollbackBaseline != null) {
          final expectedCommitDigest =
              PendingPinReconcileIntent.computeSettingsCommitDigest(
                pinsRaw: nextPins.encode(),
                coursesRaw: nextCourses.encode(),
                settingsMetaRaw: nextMetadataRaw,
              );
          await beforeCommit(protectedCloudPinKeys, expectedCommitDigest);
          await _check(canCommit);
        }
        if (!await commit(nextPins, nextCourses, changes, nextMetadataRaw)) {
          continue;
        }
        if (onConflictingCourseworkAliases != null) {
          final count = conflictedAliases.values
              .where(
                (key) => reportedCourseworkAliasConflicts?.add(key) ?? true,
              )
              .length;
          if (count > 0) onConflictingCourseworkAliases(count);
        }
        onCourseworkLimit?.call((
          cloudDropped: dropped.length,
          localUnabsorbed: unabsorbedWorkCount,
        ));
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
            keys: keys,
            sinceSeq: cursor,
            limit: _pullLimit,
          );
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
              envelope: row.envelope,
            );
            final pin = _kind(row.entryId) == CloudSettingsEntryKind.pins;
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
              !_withinDomainLimits(records.keys)) {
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
      value: PinnedAssignments.fromJson({
        'keys': keys,
        'manuallyOrdered': ordered,
      }, strict: true),
    );
  }

  static PinnedAssignments _pinShard(PinnedAssignments pins, int slot) =>
      PinnedAssignments(
        keys: pins.keys.skip(slot * _pinsPerShard).take(_pinsPerShard),
        manuallyOrdered: pins.manuallyOrdered,
      );

  static void _checkWireVersion(
    Map<String, _Record> known,
    String entryId,
    _Record record,
  ) {
    if (_kind(entryId) != CloudSettingsEntryKind.pins) {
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
    final response = await transport.push(
      keys: keys,
      operations: batch.operations,
    );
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
          final value = _decodeValue(
            keys,
            current.entryId,
            clear,
            shard: _kind(current.entryId) == CloudSettingsEntryKind.pins,
          );
          _checkWireVersion(remote, current.entryId, (
            version: current.version,
            value: value,
          ));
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
            _kind(current.entryId) == CloudSettingsEntryKind.pins
                ? _pinsId
                : current.entryId,
          );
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
      final logicalId = _kind(id) == CloudSettingsEntryKind.pins ? _pinsId : id;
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
    CloudSyncKeyMaterial keys,
    Map<String, _Edit> edits,
  ) async {
    final operations = <CloudSyncPushOperation>[];
    Future<void> add(
      String id,
      int version,
      Map<String, Object?> payload,
    ) async {
      operations.add(
        CloudSyncPushOperation(
          entryId: id,
          expectedVersion: version - 1,
          deleted: false,
          envelope: await _crypto.encryptSettingsPayload(
            keys: keys,
            entryId: id,
            recordVersion: version,
            payload: payload,
          ),
        ),
      );
    }

    for (final item in edits.entries) {
      final record = item.value.record;
      if (record.value case final PinnedAssignments pins) {
        for (var slot = 0; slot < cloudSettingsPinShardCount; slot++) {
          await add(
            cloudSettingsPinId(slot),
            record.version,
            _pinShard(pins, slot).toJson(),
          );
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

  static _Work _workValue(String key, LocalCourseworkEntry value) => (
    key: key,
    completed: value.locallyCompleted
        ? true
        : value.completionCleared
        ? false
        : null,
    deadline: value.manualDeadlineAt != null || value.manualDeadlineCleared
        ? (at: value.manualDeadlineAt?.toUtc())
        : null,
  );

  static Object _decodeValue(
    CloudSyncKeyMaterial keys,
    String id,
    Object? raw, {
    bool shard = false,
  }) {
    if (!isCloudSettingsEntryId(id)) PersonalWorkspace.bad();
    if (_kind(id) == CloudSettingsEntryKind.pins) {
      if (!shard && id != _pinsId) PersonalWorkspace.bad();
      final pins = PinnedAssignments.fromJson(raw, strict: true);
      if (shard && pins.keys.length > _pinsPerShard) PersonalWorkspace.bad();
      return pins;
    }
    if (_kind(id) == CloudSettingsEntryKind.coursework) {
      if (raw is! Map<String, Object?> ||
          raw.keys.any(
            (key) => !const {
              'key',
              'locallyCompleted',
              'manualDeadlineAt',
            }.contains(key),
          ) ||
          raw['key'] is! String) {
        PersonalWorkspace.bad();
      }
      final key = raw['key']! as String;
      final hasDeadline = raw.containsKey('manualDeadlineAt');
      if (!LocalCourseworkState.isSyncedKey(key) ||
          keys.workEntryId(key) != id ||
          (raw.containsKey('locallyCompleted') &&
              raw['locallyCompleted'] is! bool)) {
        PersonalWorkspace.bad();
      }
      final entry = LocalCourseworkEntry.fromJson({
        'manualDeadlineAt': raw['manualDeadlineAt'],
        'officialTakenOver': false,
        if (raw.containsKey('locallyCompleted'))
          'locallyCompleted': raw['locallyCompleted'],
        if (hasDeadline && raw['manualDeadlineAt'] == null)
          'manualDeadlineCleared': true,
      }, strict: true);
      return _workValue(key, entry);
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
          : CourseTermOverride.fromJson(override, strict: true),
    );
  }

  static Map<String, Object?> _encodeValue(Object value) => switch (value) {
    final PinnedAssignments pins => pins.toJson(),
    final _Course course => {
      'courseKey': course.courseKey,
      'override': course.override.toJson(),
    },
    final _Work work => {
      'key': work.key,
      if (work.completed != null) 'locallyCompleted': work.completed,
      if (work.deadline case final deadline?)
        'manualDeadlineAt': deadline.at?.toIso8601String(),
    },
    _ => throw StateError('Unsupported settings value'),
  };

  static Object _merge(
    Object base,
    Object local,
    Object remote,
    Map<String, String> aliases,
  ) {
    if (local case final _Work work) {
      final prior = base as _Work;
      final cloud = remote as _Work;
      return (
        key: work.key,
        completed: _choose(
          prior.completed,
          work.completed ?? prior.completed,
          cloud.completed ?? prior.completed,
        ),
        deadline: _choose(
          prior.deadline,
          work.deadline ?? prior.deadline,
          cloud.deadline ?? prior.deadline,
        ),
      );
    }
    if (local case final _Course course) {
      final a = (base as _Course).override;
      final l = course.override;
      final r = (remote as _Course).override;
      final leftCursor = l.dismissedRecallCursorUtc;
      final rightCursor = r.dismissedRecallCursorUtc;
      return _courseValue(
        course.courseKey,
        CourseTermOverride(
          manualTermKey: _choose(
            a.manualTermKey,
            l.manualTermKey,
            r.manualTermKey,
          ),
          archiveMode: _choose(a.archiveMode, l.archiveMode, r.archiveMode),
          blockMode: _choose(a.blockMode, l.blockMode, r.blockMode),
          dismissedRecallCursorUtc: leftCursor != null && rightCursor != null
              ? (leftCursor.isAfter(rightCursor) ? leftCursor : rightCursor)
              : _choose(a.dismissedRecallCursorUtc, leftCursor, rightCursor),
        ),
      );
    }
    return _mergePins(
      base as PinnedAssignments,
      local as PinnedAssignments,
      remote as PinnedAssignments,
      aliases,
    );
  }

  static T _choose<T>(T ancestor, T local, T remote) =>
      remote == ancestor ? local : remote;

  static PinnedAssignments _decodeBaselinePins(String? raw) {
    if (raw == null || raw.isEmpty) return const PinnedAssignments.empty();
    try {
      return PinnedAssignments.decode(raw);
    } on FormatException {
      return const PinnedAssignments.empty();
    }
  }

  static Map<String, _Course> _decodeBaselineCourses(
    CloudSyncKeyMaterial keys,
    String? raw,
  ) {
    if (raw == null || raw.isEmpty) return const <String, _Course>{};
    try {
      final decoded = CourseTermPreferences.decode(raw);
      return <String, _Course>{
        for (final entry in decoded.entries.entries)
          keys.courseEntryId(entry.key): _courseValue(entry.key, entry.value),
      };
    } on FormatException {
      return const <String, _Course>{};
    }
  }

  static Map<String, _Work> _decodeBaselineWork(
    CloudSyncKeyMaterial keys,
    String? raw,
  ) {
    if (raw == null || raw.isEmpty) return const <String, _Work>{};
    try {
      final decoded = LocalCourseworkState.decode(raw);
      return <String, _Work>{
        for (final entry in decoded.entries.entries)
          if (LocalCourseworkState.isSyncedKey(entry.key))
            keys.workEntryId(entry.key): _workValue(entry.key, entry.value),
      };
    } on FormatException {
      return const <String, _Work>{};
    }
  }

  static T _chooseWithRollbackBaseline<T>(
    T ancestor,
    T t1Value,
    T local,
    T remote, {
    required bool cloudAdvanced,
  }) {
    if (local != t1Value) return local;
    if (cloudAdvanced) return remote;
    return _choose(ancestor, local, remote);
  }

  static Object _mergeWithRollbackBaseline({
    required Object base,
    required Object t1Baseline,
    required Object local,
    required Object remote,
    required bool cloudAdvanced,
    required bool hasLocalWork,
  }) {
    if (local case final _Work work) {
      if (!hasLocalWork) return remote;
      final prior = base as _Work;
      final t1 = t1Baseline as _Work;
      final cloud = remote as _Work;
      final effectiveCompleted = work.completed ?? prior.completed;
      final t1Completed = t1.completed ?? prior.completed;
      final effectiveDeadline = work.deadline ?? prior.deadline;
      final t1Deadline = t1.deadline ?? prior.deadline;
      return (
        key: work.key,
        completed: _chooseWithRollbackBaseline(
          prior.completed,
          t1Completed,
          effectiveCompleted,
          cloud.completed ?? (cloudAdvanced ? null : prior.completed),
          cloudAdvanced: cloudAdvanced,
        ),
        deadline: _chooseWithRollbackBaseline(
          prior.deadline,
          t1Deadline,
          effectiveDeadline,
          cloud.deadline ?? (cloudAdvanced ? null : prior.deadline),
          cloudAdvanced: cloudAdvanced,
        ),
      );
    }
    final a = (base as _Course).override;
    final t1 = (t1Baseline as _Course).override;
    final l = (local as _Course).override;
    final r = (remote as _Course).override;
    final leftCursor = l.dismissedRecallCursorUtc;
    final rightCursor = r.dismissedRecallCursorUtc;
    final DateTime? mergedCursor;
    if (leftCursor != t1.dismissedRecallCursorUtc) {
      mergedCursor = leftCursor != null && rightCursor != null
          ? (leftCursor.isAfter(rightCursor) ? leftCursor : rightCursor)
          : leftCursor;
    } else if (cloudAdvanced) {
      mergedCursor = rightCursor;
    } else {
      mergedCursor = leftCursor != null && rightCursor != null
          ? (leftCursor.isAfter(rightCursor) ? leftCursor : rightCursor)
          : _choose(a.dismissedRecallCursorUtc, leftCursor, rightCursor);
    }
    return _courseValue(
      local.courseKey,
      CourseTermOverride(
        manualTermKey: _chooseWithRollbackBaseline(
          a.manualTermKey,
          t1.manualTermKey,
          l.manualTermKey,
          r.manualTermKey,
          cloudAdvanced: cloudAdvanced,
        ),
        archiveMode: _chooseWithRollbackBaseline(
          a.archiveMode,
          t1.archiveMode,
          l.archiveMode,
          r.archiveMode,
          cloudAdvanced: cloudAdvanced,
        ),
        blockMode: _chooseWithRollbackBaseline(
          a.blockMode,
          t1.blockMode,
          l.blockMode,
          r.blockMode,
          cloudAdvanced: cloudAdvanced,
        ),
        dismissedRecallCursorUtc: mergedCursor,
      ),
    );
  }

  static ({PinnedAssignments merged, Set<String> protectedCloudKeys})
  _mergePinsWithRollbackBaseline({
    required PinnedAssignments base,
    required PinnedAssignments t1Baseline,
    required PinnedAssignments local,
    required PinnedAssignments remote,
    required Map<String, String> aliases,
    required bool cloudAdvanced,
  }) {
    List<String> canonicalList(PinnedAssignments pins) {
      final seen = <String>{};
      return <String>[
        for (final key in pins.keys)
          if (seen.add(aliases[key] ?? key)) aliases[key] ?? key,
      ];
    }

    final aList = canonicalList(base);
    final aSet = aList.toSet();
    final t1List = canonicalList(t1Baseline);
    final t1Set = t1List.toSet();
    final lList = canonicalList(local);
    final lSet = lList.toSet();
    final rList = canonicalList(remote);
    final rSet = rList.toSet();

    final userUnpinnedAfterRecovery = t1Set.difference(lSet);
    final userPinnedAfterRecovery = lSet.difference(t1Set);
    final protectedCloudKeys = <String>{
      for (final key in rList)
        if (!userUnpinnedAfterRecovery.contains(key)) key,
    };

    // P2-1: Preserve explicit post-recovery local pin reordering when cloud
    // relative order did not change since base.
    bool sameOrder(List<String> x, List<String> y) {
      if (x.length != y.length) return false;
      for (var i = 0; i < x.length; i++) {
        if (x[i] != y[i]) return false;
      }
      return true;
    }

    final cloudBaseCommon = aSet.intersection(rSet);
    final baseCloudOrder = aList.where(cloudBaseCommon.contains).toList();
    final remoteCloudOrder = rList.where(cloudBaseCommon.contains).toList();
    final cloudReordered = !sameOrder(baseCloudOrder, remoteCloudOrder);

    final localT1Common = t1Set.intersection(lSet);
    final t1LocalOrder = t1List.where(localT1Common.contains).toList();
    final currentLocalOrder = lList.where(localT1Common.contains).toList();
    final localReordered = !sameOrder(t1LocalOrder, currentLocalOrder);

    final retainedUnpushedT1Keys = !cloudAdvanced
        ? <String>{
            for (final key in lList)
              if (t1Set.contains(key) &&
                  !rSet.contains(key) &&
                  !aSet.contains(key))
                key,
          }
        : const <String>{};

    final ordered = <String>[];
    final seen = <String>{};
    if (!cloudReordered &&
        (localReordered ||
            (!cloudAdvanced && retainedUnpushedT1Keys.isNotEmpty))) {
      // Honor user's post-recovery ordering for kept local keys (including
      // unpushed T1 local additions when cloud has not advanced) first, then
      // append remaining protected cloud keys in cloud order.
      for (final key in lList) {
        if ((protectedCloudKeys.contains(key) ||
                userPinnedAfterRecovery.contains(key) ||
                retainedUnpushedT1Keys.contains(key)) &&
            seen.add(key)) {
          ordered.add(key);
        }
      }
      for (final key in rList) {
        if (protectedCloudKeys.contains(key) && seen.add(key)) {
          ordered.add(key);
        }
      }
    } else {
      // 1. Preserve all cloud pins not explicitly unpinned by the user after recovery.
      for (final key in rList) {
        if (protectedCloudKeys.contains(key) && seen.add(key)) {
          ordered.add(key);
        }
      }
      // 2. Preserve user's explicit post-recovery pin additions.
      for (final key in lList) {
        if (userPinnedAfterRecovery.contains(key) && seen.add(key)) {
          ordered.add(key);
        }
      }
      // 3. Keep unpushed T1 local additions only if cloud version never advanced.
      for (final key in lList) {
        if (retainedUnpushedT1Keys.contains(key) && seen.add(key)) {
          ordered.add(key);
        }
      }
    }
    return (
      merged: PinnedAssignments(
        keys: ordered,
        manuallyOrdered: _chooseWithRollbackBaseline(
          base.manuallyOrdered,
          t1Baseline.manuallyOrdered,
          local.manuallyOrdered,
          remote.manuallyOrdered,
          cloudAdvanced: cloudAdvanced,
        ),
      ),
      protectedCloudKeys: protectedCloudKeys,
    );
  }

  static PinnedAssignments _mergePins(
    PinnedAssignments base,
    PinnedAssignments local,
    PinnedAssignments remote,
    Map<String, String> aliases,
  ) {
    Set<String> canonical(PinnedAssignments pins) => {
      for (final key in pins.keys) aliases[key] ?? key,
    };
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
        ...tail,
      ],
      manuallyOrdered: _choose(
        base.manuallyOrdered,
        local.manuallyOrdered,
        remote.manuallyOrdered,
      ),
    );
  }

  Future<_SettingsMetadata> _loadMetadata(
    CloudSyncKeyMaterial keys,
    String binding,
    String? raw,
  ) async {
    final metadata = _SettingsMetadata(binding);
    if (raw == null) return metadata;
    final Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } on FormatException {
      metadata.hasTrustedLineage = false;
      return metadata;
    }
    if (decoded is! Map<String, Object?> || decoded['binding'] != binding) {
      metadata.hasTrustedLineage = false;
      return metadata;
    }
    final rawReconcileToken = decoded['reconcileToken'];
    if (rawReconcileToken is String && rawReconcileToken.isNotEmpty) {
      metadata.reconcileToken = rawReconcileToken;
    }
    _Record readRecord(String id, Object? raw) {
      final item = PersonalWorkspace.map(raw, {'version', 'payload'});
      final version = item['version'];
      if (version is! int || version <= 0) PersonalWorkspace.bad();
      return (version: version, value: _decodeValue(keys, id, item['payload']));
    }

    Map<String, _Edit> readEdits(Object? raw) {
      if (raw is! Map<String, Object?> || !_withinDomainLimits(raw.keys)) {
        PersonalWorkspace.bad();
      }
      return {
        for (final item in raw.entries)
          item.key: (
            record: readRecord(
              item.key,
              PersonalWorkspace.map(item.value, {'record', 'source'})['record'],
            ),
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
          !_withinDomainLimits(ancestors.keys)) {
        PersonalWorkspace.bad();
      }
      final values = {
        for (final item in ancestors.entries)
          item.key: readRecord(item.key, item.value),
      };
      metadata.cursor = cursor;
      metadata.v2Pulled = decoded['v2Pulled'] == true;
      metadata.ancestors.addAll(values);
    } on FormatException {
      metadata.hasTrustedLineage = false;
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
      metadata.hasTrustedLineage = false;
      // An invalid write history cannot establish a trusted ancestor.
      metadata.cursor = 0;
      metadata.v2Pulled = false;
      metadata.ancestors.clear();
    }
    if (decoded.containsKey('deferred')) {
      try {
        final deferred = decoded['deferred'];
        if (deferred is! Map<String, Object?> ||
            deferred.keys.any(
              (id) =>
                  _kind(id) != CloudSettingsEntryKind.coursework ||
                  metadata.ancestors.containsKey(id),
            ) ||
            !_withinDomainLimits({
              ...metadata.ancestors.keys,
              ...deferred.keys,
            })) {
          PersonalWorkspace.bad();
        }
        metadata.deferred.addAll({
          for (final item in deferred.entries)
            item.key: readRecord(item.key, item.value),
        });
      } on FormatException {
        metadata.cursor = 0;
      }
    }
    if (!decoded.containsKey('outbox')) return metadata;
    try {
      final outbox = PersonalWorkspace.map(decoded['outbox'], {
        'opId',
        'items',
        'edits',
      });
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
          final pin = _kind(id) == CloudSettingsEntryKind.pins;
          final record = (
            version: version + 1,
            value: _decodeValue(keys, id, clear, shard: pin),
          );
          if (pin) {
            shards[id] = record;
          } else if (edits[id]?.record != record) {
            PersonalWorkspace.bad();
          }
          operations.add(
            CloudSyncPushOperation(
              entryId: id,
              expectedVersion: version,
              deleted: false,
              envelope: envelope,
            ),
          );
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
      } else if (edits.length != operations.length ||
          operations.map((op) => _kind(op.entryId)).toSet().length != 1) {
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
  bool v2Pulled = false;
  bool hasTrustedLineage = true;
  final ancestors = <String, _Record>{};
  final deferred = <String, _Record>{};
  final applied = <String, _Edit>{};
  final superseded = <String, _Edit>{};
  _Batch? outbox;
  String? reconcileToken;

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
      if (v2Pulled) 'v2Pulled': true,
      if (reconcileToken != null) 'reconcileToken': reconcileToken,
      'ancestors': {
        for (final item in ancestors.entries) item.key: record(item.value),
      },
      if (deferred.isNotEmpty)
        'deferred': {
          for (final item in deferred.entries) item.key: record(item.value),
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

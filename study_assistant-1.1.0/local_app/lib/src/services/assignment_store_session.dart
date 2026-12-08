// Keep explicit receivers on calls that dispatch through the store.
// ignore_for_file: unnecessary_this

part of 'assignment_store.dart';

class _PendingCloudPublication {
  _PendingCloudPublication(this.accountHash);

  final String accountHash;
  StudyNotebook? previousNotebook;
  bool refreshAll = false;
  bool reloadAccount = false;
  bool retryBackupReload = false;
}

// The entry point binds this per isolate. Store tests can run without logger IO.
void Function(String tag, String code, String message, StackTrace? stackTrace)?
assignmentStoreLogWarning;

extension _AssignmentStoreSession on AssignmentStore {
  static final _republishZone = Object();

  void _markCloudPublication(
    String? hash, {
    bool refreshAll = false,
    StudyNotebook? previousNotebook,
    bool reloadAccount = false,
    bool retryBackupReload = false,
  }) {
    if (hash == null || hash != _accountHash) return;
    if (_cloudPublication?.accountHash != hash) {
      _cloudPublication = _PendingCloudPublication(hash);
    }
    final pending = _cloudPublication!;
    pending.refreshAll |= refreshAll;
    pending.previousNotebook ??= previousNotebook;
    pending.reloadAccount |= reloadAccount;
    pending.retryBackupReload |= retryBackupReload;
  }

  bool _ownsCloudSession(_SessionSnapshot session, int revision) =>
      _ownsAuthenticatedSession(session.generation, session.account) &&
      !_loginRunning &&
      session.accountHash != null &&
      session.accountHash == _accountHash &&
      session.accountHash == _cloudSettingsAccountHash &&
      session.sessionEpoch == _nativeSessionEpoch &&
      revision == _cloudRevision;

  Future<bool> Function() _cloudWriteGate(
    _SessionSnapshot session,
    int revision,
  ) {
    final nativeGate = _scopedWriteGateFor(session);
    return () async =>
        _ownsCloudSession(session, revision) &&
        await nativeGate() &&
        _ownsCloudSession(session, revision);
  }

  CloudSyncResult _cloudResult(CloudSyncStatus status) =>
      CloudSyncResult(status, pendingCount: cloudSyncState.pendingCount);

  Set<String> _courseworkAliasConflictsForSession() =>
      _sessionController.courseworkAliasConflictsForSession();

  Future<void> _checkCloudPush(
    String account,
    Future<bool> Function() canCommit,
  ) async {
    final bool allowed;
    try {
      allowed = await repository.cloudPushIsAllowed(
        account,
        canCommit: canCommit,
      );
    } on StaleSessionWriteException {
      throw const CloudSyncTransportException(CloudSyncStatus.sessionChanged);
    }
    if (!allowed) {
      throw const CloudSyncTransportException(CloudSyncStatus.invalidLocalData);
    }
  }

  Future<({Uint8List masterKey, CloudSyncKeyMaterial material})?>
  _readCloudSyncKey(String accountHash, CloudSyncSettings settings) async {
    final masterKey = await sessionStore.readCloudSyncMasterKey(
      accountHash,
      alternate: settings.alternateKey,
    );
    if (masterKey == null) return null;
    final material = await CloudSyncKeyMaterial.derive(
      masterKey: masterKey,
      accountHash: accountHash,
    );
    final vaultId = settings.metadata?.vaultId;
    if (vaultId != null && vaultId != material.vaultId) {
      throw const FormatException(
        'Stored cloud sync key does not match its vault',
      );
    }
    return (masterKey: masterKey, material: material);
  }

  Future<CloudSyncResult> _queueCloudSync(
    _CloudSyncAction action, {
    CloudSyncRecoveryCode? recovery,
  }) {
    final session = _captureSession();
    final revision = _cloudRevision;
    final result = _enqueueCloudOperation(session, revision, () async {
      final requireExistingVault = action == _CloudSyncAction.recovery;
      if (!requireExistingVault && !await _republishCloudStateIfPending()) {
        return _cloudResult(CloudSyncStatus.invalidLocalData);
      }
      _lastCloudSettingsStatus = null;
      if (!_manualCloudSync.transport.isConfigured) {
        return _cloudResult(CloudSyncStatus.notConfigured);
      }
      final account = session.account!;
      final accountHash = session.accountHash!;
      final canCommit = _cloudWriteGate(session, revision);
      var local = await repository.loadCloudSyncSnapshot(
        account,
        canCommit: canCommit,
      );
      if (repository.syncCheckpointNeedsRecovery) {
        return _cloudResult(CloudSyncStatus.invalidLocalData);
      }
      final previous = local.settings.metadata;
      if (action == _CloudSyncAction.sync && previous?.enabled != true) {
        return _cloudResult(CloudSyncStatus.disabled);
      }
      var localIds = {for (final entry in local.notebook.entries) entry.id};
      if (!localIds.every(isCloudSyncEntryId)) {
        return _cloudResult(CloudSyncStatus.invalidLocalData);
      }
      var alternate = local.settings.alternateKey;
      CloudSyncKeyMaterial? storedKeys;
      if (previous != null) {
        try {
          storedKeys = (await _readCloudSyncKey(
            accountHash,
            local.settings,
          ))?.material;
        } on Exception catch (error) {
          if (!requireExistingVault ||
              (error is! PlatformException && error is! FormatException)) {
            if (_ownsCloudSession(session, revision)) _cloudHasKey = false;
            rethrow;
          }
        }
        if (_ownsCloudSession(session, revision)) {
          _cloudHasKey = storedKeys != null;
        }
      }
      Uint8List? replacementKey;
      final CloudSyncKeyMaterial keys;
      CloudSyncMetadata metadata;
      CloudSyncMetadata seedMetadata(String vaultId) => CloudSyncMetadata(
        enabled: true,
        vaultId: vaultId,
        dirtyEntryIds: localIds,
      );

      if (requireExistingVault) {
        final candidateKey = recovery!.masterKeyBytes;
        keys = await CloudSyncKeyMaterial.derive(
          masterKey: candidateKey,
          accountHash: accountHash,
        );
        final knownVault = previous?.vaultId ?? storedKeys?.vaultId;
        if (_cloudPublication != null) {
          // Only a code matching the durable vault can repair its key here.
          if (storedKeys == null && previous?.vaultId == keys.vaultId) {
            await repository.loadCloudPublication(
              account,
              canCommit: canCommit,
            );
            alternate = !alternate;
            await _commitCloudSnapshot(
              session,
              local,
              local.notebook,
              (metadata: previous, alternateKey: alternate),
              canCommit: canCommit,
              replacementKey: candidateKey,
            );
            local = await repository.loadCloudSyncSnapshot(
              account,
              canCommit: canCommit,
            );
            storedKeys = keys;
          }
          if (!await _republishCloudStateIfPending()) {
            return _cloudResult(CloudSyncStatus.invalidLocalData);
          }
          local = await repository.loadCloudSyncSnapshot(
            account,
            canCommit: canCommit,
          );
          if (local.settings.metadata?.vaultId != previous?.vaultId ||
              local.settings.alternateKey != alternate) {
            return _cloudResult(CloudSyncStatus.sessionChanged);
          }
          localIds = {for (final entry in local.notebook.entries) entry.id};
          if (!localIds.every(isCloudSyncEntryId)) {
            return _cloudResult(CloudSyncStatus.invalidLocalData);
          }
        }
        if (knownVault == null &&
            previous != null &&
            previous.dirtyEntryIds.any((id) => !localIds.contains(id))) {
          // In a legacy snapshot, a dirty ID absent from the notebook is a
          // pending delete. The entered code alone cannot identify its vault.
          return _cloudResult(CloudSyncStatus.vaultIdentityUnverified);
        }
        metadata = knownVault == keys.vaultId
            ? local.settings.metadata!.copyWith(
                enabled: true,
                lastServerSeq: 0,
                vaultId: keys.vaultId,
              )
            : seedMetadata(keys.vaultId);
        if (storedKeys?.vaultId != keys.vaultId) {
          replacementKey = candidateKey;
          alternate = previous != null && !alternate;
        }
      } else {
        Uint8List? newKey;
        if (previous == null) {
          if (action != _CloudSyncAction.newKey) {
            return _cloudResult(CloudSyncStatus.disabled);
          }
          newKey = CloudSyncRecoveryCode.generate().masterKeyBytes;
          keys = await CloudSyncKeyMaterial.derive(
            masterKey: newKey,
            accountHash: accountHash,
          );
          metadata = seedMetadata(keys.vaultId).withLocalWriter();
        } else {
          if (storedKeys == null) throw const CloudSyncStorageException();
          keys = storedKeys;
          metadata = previous.copyWith(enabled: true, vaultId: keys.vaultId);
        }
        if (previous?.enabled != true || previous?.vaultId == null) {
          // A new code must survive an ambiguous first push. A readable
          // legacy key can bind its vault even while the device is offline.
          // Persist the new vault's writer seed before any of its writes.
          await _commitCloudSnapshot(
            session,
            local,
            local.notebook,
            (metadata: metadata, alternateKey: alternate),
            canCommit: canCommit,
            replacementKey: newKey,
          );
          local = await repository.loadCloudSyncSnapshot(
            account,
            canCommit: canCommit,
          );
          final persisted = local.settings.metadata;
          if (persisted == null ||
              !persisted.enabled ||
              persisted.vaultId != keys.vaultId ||
              local.settings.alternateKey != alternate) {
            return _cloudResult(CloudSyncStatus.sessionChanged);
          }
          metadata = persisted;
        }
      }

      if (!await canCommit()) {
        return _cloudResult(CloudSyncStatus.sessionChanged);
      }
      CloudSettingsPull? recoveryPull;
      final manualResult = await _manualCloudSync.sync(
        notebook: local.notebook,
        metadata: metadata,
        keys: keys,
        ownsSession: () => _ownsCloudSession(session, revision),
        beforePush: () => _checkCloudPush(account, canCommit),
        requireExistingVault: requireExistingVault,
        probeSettingsVault: _settingsCloudSync.transport.isConfigured
            ? () async {
                final pulled = await _settingsCloudSync.probe(
                  keys: keys,
                  canCommit: canCommit,
                );
                recoveryPull = pulled;
                return pulled.isNotEmpty;
              }
            : null,
        commit: (notebook, next) => _commitCloudSnapshot(
          session,
          local,
          notebook,
          (metadata: next, alternateKey: alternate),
          canCommit: canCommit,
          replacementKey: replacementKey,
        ),
      );
      if (manualResult.status == CloudSyncStatus.synced ||
          manualResult.status == CloudSyncStatus.conflictsPending ||
          manualResult.status == CloudSyncStatus.recoveredPending) {
        final status = await _syncCloudSettings(
          session,
          keys,
          canCommit: canCommit,
          ownsSession: () => _ownsCloudSession(session, revision),
          recoveryPull: recoveryPull,
        );
        if (await canCommit()) {
          _lastCloudSettingsStatus = status;
          if (status == CloudSyncStatus.synced) {
            _cloudSettingsPendingEpoch = null;
          }
        }
      }
      return manualResult;
    });
    _cloudFlight = (
      accountEpoch: session.generation,
      revision: revision,
      result: result,
    );
    // The queue observes failures itself. Keep the caller's original result.
    unawaited(
      result.then<void>(
        (_) {
          if (identical(_cloudFlight?.result, result)) _cloudFlight = null;
        },
        onError: (Object _, StackTrace __) {
          if (identical(_cloudFlight?.result, result)) _cloudFlight = null;
        },
      ),
    );
    return result;
  }

  Future<CloudSyncStatus> _syncCloudSettings(
    _SessionSnapshot session,
    CloudSyncKeyMaterial keys, {
    required Future<bool> Function() canCommit,
    required bool Function() ownsSession,
    CloudSettingsPull? recoveryPull,
  }) async {
    if (!await canCommit()) return CloudSyncStatus.sessionChanged;
    if (!await _republishCloudStateIfPending()) {
      return CloudSyncStatus.invalidLocalData;
    }
    if (!await canCommit()) return CloudSyncStatus.sessionChanged;
    if (!_settingsCloudSync.transport.isConfigured) {
      return CloudSyncStatus.notConfigured;
    }
    final metadata = _cloudSettings.metadata;
    final writer = metadata?.localWriterSeed;
    if (metadata?.enabled != true || writer == null) {
      return CloudSyncStatus.disabled;
    }
    final account = session.account!;
    try {
      if (_journalRestoreFailed || repository.recoveryWarning != null) {
        return CloudSyncStatus.invalidLocalData;
      }
      await _reconcileCourseworkState();
      if (!await canCommit()) return CloudSyncStatus.sessionChanged;
      if (_pinsNeedSave) {
        final persisted = await _savePins(
          _pinned,
          account,
          session.generation,
          canCommit: () async =>
              await canCommit() && !repository.syncCheckpointNeedsRecovery,
          requireMirror: true,
        );
        if (!await canCommit()) return CloudSyncStatus.sessionChanged;
        if (!persisted) return CloudSyncStatus.invalidLocalData;
        _pinsNeedSave = false;
      }
      var snapshot = await repository.loadCloudSettingsSnapshot(
        account,
        canCommit: canCommit,
      );
      Future<LocalCourseworkState> readVerifiedCoursework() async {
        final local = await repository.loadCourseworkState(
          account,
          canCommit: canCommit,
        );
        if (repository.recoveryWarning != null) {
          throw const LocalStorageWriteException('个人课业状态待恢复，已跳过设置同步');
        }
        return local;
      }

      await readVerifiedCoursework();
      final binding = _cloudSettingsBinding(session.accountHash!, keys, writer);
      final groups = localRecordGroups;
      final aliases = AssignmentPersonalStateCoordinator.pinAliasMap(groups);
      final assignments = [..._assignments, ..._hiddenAssignments];
      final canonicalKeys = assignments.map(CourseworkDeadline.keyFor).toSet();
      final workAliases = <String, Set<String>>{};
      for (final assignment in assignments) {
        final key = CourseworkDeadline.keyFor(assignment);
        if (!LocalCourseworkState.isSyncedKey(key)) continue;
        workAliases
            .putIfAbsent(key, () => {})
            .addAll(
              CourseworkDeadline.aliasesFor(
                assignment,
              ).where((alias) => !canonicalKeys.contains(alias)),
            );
      }
      final deletions = metadata!.tombstones.keys.toSet();
      return await _settingsCloudSync.sync(
        keys: keys,
        binding: binding,
        pins: snapshot.pins,
        courses: snapshot.courses,
        metadataRaw: snapshot.metadataRaw,
        readCoursework: readVerifiedCoursework,
        courseworkAliases: workAliases,
        reportedCourseworkAliasConflicts: _courseworkAliasConflictsForSession(),
        onConflictingCourseworkAliases: (count) =>
            assignmentStoreLogWarning?.call(
              'sync',
              'coursework_alias_conflict',
              'Retained conflicting legacy aliases for $count coursework entries',
              null,
            ),
        onCourseworkLimit: (limits) {
          if (_isSessionCurrent(session)) {
            _courseworkCloudSyncDropped = limits.cloudDropped;
            _courseworkCloudSyncUnabsorbed = limits.localUnabsorbed;
          }
        },
        aliasToCanonical: aliases,
        canCommit: canCommit,
        recoveryPull: recoveryPull,
        prunePins: (pins, projectedWork) =>
            AssignmentPersonalStateCoordinator.computePrunedPins(
              current: pins,
              localRecordGroups: groups,
              notebook: notebook,
              now: _clock(),
              isLocallyCompleted: (assignment) =>
                  CourseworkDeadline.isLocallyCompleted(
                    assignment,
                    projectedWork,
                  ),
              knownManualDeletions: deletions,
              aliasToCanonical: aliases,
            ),
        saveProgress: (raw) async {
          snapshot = await repository.saveCloudSettingsProgress(
            account,
            snapshot,
            raw,
            canCommit: canCommit,
          );
        },
        beforePush: () => _checkCloudPush(account, canCommit),
        ownsSession: ownsSession,
        commit: (pins, courses, changes, raw) async {
          final coursesChanged = courses != _courseTermPreferences;
          if (coursesChanged || changes.isNotEmpty) {
            if (!await canCommit()) return false;
            await _markReminderMutationPending();
          }
          var committed = false;
          var published = false;
          var courseworkChanged = false;
          try {
            final written = await repository.commitCloudSettingsSnapshot(
              account,
              snapshot,
              pins,
              courses,
              raw,
              canCommit: canCommit,
              courseworkChanges: changes,
              didCommit: (coursework) {
                committed = true;
                if (coursesChanged || coursework != _courseworkState) {
                  _markCloudPublication(session.accountHash, refreshAll: true);
                }
                // Disk already holds the merged values and their ancestors.
                // A pause or reset that bumped the cloud revision meanwhile
                // must not leave memory behind, or the next local write would
                // overwrite disk with stale values and sync them as deletions.
                if (!_isSessionCurrent(session) ||
                    _accountHash != session.accountHash) {
                  _markCloudPublication(session.accountHash);
                  return;
                }
                _pinned = pins;
                _pinsNeedSave = false;
                courseworkChanged = coursework != _courseworkState;
                _courseworkState = coursework;
                if (coursesChanged) {
                  _courseTermPreferences = courses;
                }
                if (coursesChanged || courseworkChanged) {
                  _invalidateHomeDisplayIndex();
                }
                published = true;
              },
            );
            if (!written) return false;
          } on LocalStorageLeaseReleaseException catch (_, stack) {
            if (!committed) rethrow;
            assignmentStoreLogWarning?.call(
              'storage',
              'cloud_settings_lease',
              'Settings committed; release was not confirmed',
              stack,
            );
            if (await canCommit()) {
              const warning = '云同步设置已保存，本机写入通道释放未确认';
              if (!_recoveryWarnings.contains(warning)) {
                _sessionController.addRecoveryWarning(warning);
              }
            }
          }
          if (published &&
              (coursesChanged || courseworkChanged) &&
              _isSessionCurrent(session)) {
            if (await _republishCloudStateIfPending() &&
                _isSessionCurrent(session)) {
              await _reconcileCourseworkState();
            }
          }
          return true;
        },
      );
    } on StaleSessionWriteException {
      return CloudSyncStatus.sessionChanged;
    } on Exception catch (_, stack) {
      assignmentStoreLogWarning?.call(
        'storage',
        'cloud_settings',
        'Local settings synchronization failed',
        stack,
      );
      return CloudSyncStatus.invalidLocalData;
    } on StateError catch (_, stack) {
      assignmentStoreLogWarning?.call(
        'storage',
        'cloud_settings',
        'Local settings synchronization failed',
        stack,
      );
      return CloudSyncStatus.invalidLocalData;
    }
  }

  Future<CloudSyncResult> _enqueueCloudOperation(
    _SessionSnapshot session,
    int revision,
    Future<CloudSyncResult> Function() action,
  ) => _enqueueOperation(() async {
    if (!_ownsCloudSession(session, revision)) {
      return _cloudResult(CloudSyncStatus.sessionChanged);
    }
    _cloudBusy = true;
    this._notify();
    try {
      final result = await action();
      if (!_ownsCloudSession(session, revision)) {
        return _cloudResult(CloudSyncStatus.sessionChanged);
      }
      _lastCloudResult = result;
      _cloudStorageFailed = !_cloudHasKey && _cloudSettings.metadata != null;
      return result;
    } on StaleSessionWriteException {
      return _cloudResult(CloudSyncStatus.sessionChanged);
    } on CloudSyncStorageException {
      _cloudStorageFailed = true;
      rethrow;
    } on Exception catch (_, stack) {
      _cloudStorageFailed = true;
      Error.throwWithStackTrace(const CloudSyncStorageException(), stack);
    } on StateError catch (_, stack) {
      _cloudStorageFailed = true;
      Error.throwWithStackTrace(const CloudSyncStorageException(), stack);
    } finally {
      _cloudBusy = false;
      if (!_disposed) this._notify();
    }
  });

  Future<void> _commitCloudSnapshot(
    _SessionSnapshot session,
    CloudSyncLocalSnapshot local,
    StudyNotebook next,
    CloudSyncSettings settings, {
    required Future<bool> Function() canCommit,
    Uint8List? replacementKey,
    bool clearKeys = false,
  }) async {
    final accountHash = session.accountHash!;
    var committed = false;
    final changed =
        !identical(local.notebook, next) || notebook.encode() != next.encode();
    try {
      await repository.commitCloudSyncSnapshot(
        session.account!,
        local,
        next,
        settings,
        canCommit: canCommit,
        stageKey: replacementKey == null && !clearKeys
            ? null
            : () async {
                if (clearKeys) {
                  await sessionStore.deleteCloudSyncMasterKey(
                    accountHash,
                    alternate: !local.settings.alternateKey,
                  );
                  await sessionStore.deleteCloudSyncMasterKey(
                    accountHash,
                    alternate: local.settings.alternateKey,
                  );
                  if (_isSessionCurrent(session)) _cloudHasKey = false;
                  return;
                }
                // The durable metadata selects the slot. Until commit, a
                // crash leaves the old vault's key and cursor paired.
                await sessionStore.saveCloudSyncMasterKey(
                  accountHash,
                  replacementKey!,
                  alternate: settings.alternateKey,
                );
              },
        didCommit: () {
          committed = true;
          if (changed) {
            _markCloudPublication(
              accountHash,
              previousNotebook: local.notebook,
            );
          }
          if (!_isSessionCurrent(session) || _accountHash != accountHash) {
            _markCloudPublication(accountHash);
            return;
          }
          _cloudSettings = settings;
          if (replacementKey != null) _cloudHasKey = true;
          if (changed) {
            notebook = next;
            _invalidatePinnableKeys();
          }
        },
      );
    } finally {
      try {
        if (committed && changed && await _scopedWriteGateFor(session)()) {
          await _republishCloudStateIfPending();
        }
      } finally {
        // An uncertain write can leave either slot selected. Reset and logout
        // clear both slots, and a subsequent replacement reuses the inactive one.
        if (committed &&
            replacementKey != null &&
            local.settings.metadata != null) {
          try {
            await sessionStore.deleteCloudSyncMasterKey(
              accountHash,
              alternate: local.settings.alternateKey,
            );
          } catch (_, stack) {
            Error.throwWithStackTrace(
              const _RetiredCloudSyncKeyCleanupException(),
              stack,
            );
          }
        }
      }
    }
  }

  String _cloudSettingsBinding(
    String accountHash,
    CloudSyncKeyMaterial keys,
    String writer,
  ) => sha256
      .convert(utf8.encode(jsonEncode([accountHash, keys.vaultId, writer])))
      .toString();

  Future<Set<String>?> _syncedCourseworkKeys(
    _SessionSnapshot session,
    Object? raw,
  ) async {
    if (raw == null) return const {};
    if (raw is! String) return null;
    final hash = session.accountHash;
    final writer = _cloudSettings.metadata?.localWriterSeed;
    if (hash == null || writer == null || !_isSessionCurrent(session)) {
      return null;
    }
    final ({Uint8List masterKey, CloudSyncKeyMaterial material})? key;
    try {
      key = await _readCloudSyncKey(hash, _cloudSettings);
    } on CloudSyncTransportException {
      return null;
    } on FormatException {
      return null;
    } on PlatformException {
      return null;
    }
    if (key == null || !_isSessionCurrent(session)) return null;
    return _settingsCloudSync.syncedCourseworkKeys(
      keys: key.material,
      binding: _cloudSettingsBinding(hash, key.material, writer),
      metadataRaw: raw,
    );
  }

  /// Runs inside the Store operation queue and before a caller takes a write lease.
  Future<bool> _republishCloudStateIfPending() {
    if (identical(Zone.current[_republishZone], this)) {
      return Future.value(true);
    }
    final running = _republishInFlight;
    if (running != null) return running;
    final pending = _cloudPublication;
    if (pending == null) return Future.value(true);
    final session = _captureSession();
    if (pending.accountHash != session.accountHash || session.account == null) {
      _cloudPublication = null;
      return Future.value(true);
    }
    final flight = runZoned(
      () => _publishCloudState(session, pending),
      zoneValues: {_republishZone: this},
    );
    _republishInFlight = flight;
    return flight.whenComplete(() {
      if (identical(_republishInFlight, flight)) _republishInFlight = null;
    });
  }

  Future<bool> _publishCloudState(
    _SessionSnapshot session,
    _PendingCloudPublication pending,
  ) async {
    final gate = _scopedWriteGateFor(session);
    try {
      if (pending.reloadAccount) {
        if (!await _restoreAccountData(
              pendingPublication: pending,
              afterBackupImport: pending.retryBackupReload,
            ) ||
            !await gate()) {
          return false;
        }
        pending.reloadAccount = false;
      }
      final snapshot = await repository.loadCloudPublication(
        session.account!,
        canCommit: gate,
      );
      final settings = snapshot.cloud.settings;
      final key = settings.metadata == null
          ? null
          : await _readCloudSyncKey(pending.accountHash, settings);
      if (!await gate()) return false;
      if (settings.metadata != null && key == null) {
        _cloudStorageFailed = true;
        return false;
      }
      _pinned = snapshot.pins;
      _pinsNeedSave = false;
      _courseTermPreferences = snapshot.courses;
      _courseworkState = snapshot.coursework;
      notebook = snapshot.cloud.notebook;
      _cloudSettings = settings;
      _cloudHasKey = key != null;
      _cloudStorageFailed = settings.metadata != null && key == null;
      _invalidateHomeDisplayIndex();
      _invalidatePinnableKeys();
      if (identical(_cloudPublication, pending)) {
        _cloudPublication = null;
      }
    } on StaleSessionWriteException {
      return false;
    } catch (_, stack) {
      assignmentStoreLogWarning?.call(
        'storage',
        'cloud_republish',
        'Cloud state could not be reloaded',
        stack,
      );
      return false;
    }
    if (pending.refreshAll || pending.previousNotebook != null) {
      _reminderReplanAccountHash = pending.accountHash;
    }
    try {
      if (pending.previousNotebook case final previous?) {
        await _afterManualNotebookSaved(
          previous,
          session,
          refreshAll: pending.refreshAll,
        );
      } else if (pending.refreshAll && _isSessionCurrent(session)) {
        await _afterAssignmentsChanged();
      }
    } catch (_, stack) {
      assignmentStoreLogWarning?.call(
        'reminder',
        'cloud_publication_refresh',
        'Cloud state refresh failed',
        stack,
      );
      if (_isSessionCurrent(session)) {
        _warningBuckets.addServiceWarning('云同步记录已载入，提醒或小组件未能更新');
      }
    }
    if (_isSessionCurrent(session) &&
        _reminderReplanAccountHash == pending.accountHash) {
      _reminderReplanAccountHash = null;
    }
    return true;
  }

  Future<CloudSyncResult> _disableCloudSync({required bool forgetKey}) {
    final session = _captureSession();
    final revision = ++_cloudRevision;
    _cancelForegroundCloudRequest();
    _cloudPauseRequested = true;
    final operation = _enqueueCloudOperation(session, revision, () async {
      if (!await _republishCloudStateIfPending()) {
        return _cloudResult(CloudSyncStatus.invalidLocalData);
      }
      final account = session.account!;
      final canCommit = _cloudWriteGate(session, revision);
      var local = await repository.loadCloudSyncSnapshot(
        account,
        canCommit: canCommit,
      );
      final metadata = local.settings.metadata;
      if (metadata?.enabled == true) {
        await _commitCloudSnapshot(session, local, local.notebook, (
          metadata: metadata!.copyWith(enabled: false),
          alternateKey: local.settings.alternateKey,
        ), canCommit: canCommit);
        local = await repository.loadCloudSyncSnapshot(
          account,
          canCommit: canCommit,
        );
      }
      if (forgetKey) {
        await repository.clearCloudSettingsMetadata(
          account,
          canCommit: canCommit,
        );
        await _commitCloudSnapshot(
          session,
          local,
          local.notebook,
          (metadata: null, alternateKey: false),
          canCommit: canCommit,
          clearKeys: true,
        );
      }
      _lastCloudSettingsStatus = null;
      return _cloudResult(CloudSyncStatus.disabled);
    });
    if (!_disposed) this._notify();
    return operation.whenComplete(() {
      if (revision == _cloudRevision) {
        _cloudPauseRequested = false;
        if (!_disposed) this._notify();
      }
    });
  }

  Future<String?> _exportCloudSyncRecoveryCode() {
    final session = _captureSession();
    final revision = _cloudRevision;
    return _enqueueOperation(() async {
      if (!_ownsCloudSession(session, revision)) return null;
      if (!await _republishCloudStateIfPending() ||
          !_ownsCloudSession(session, revision)) {
        return null;
      }
      final canCommit = _cloudWriteGate(session, revision);
      try {
        return await repository.runSerializedSideEffect(
          () async {
            if (!_cloudHasKey) return null;
            final key = await _readCloudSyncKey(
              session.accountHash!,
              _cloudSettings,
            );
            if (!await canCommit()) return null;
            if (key == null) throw const CloudSyncStorageException();
            return CloudSyncRecoveryCode.fromMasterKey(key.masterKey).format();
          },
          account: session.account,
          canCommit: canCommit,
        );
      } on StaleSessionWriteException {
        return null;
      } on Exception catch (_, stack) {
        _cloudStorageFailed = true;
        if (!_disposed) this._notify();
        Error.throwWithStackTrace(const CloudSyncStorageException(), stack);
      } on StateError catch (_, stack) {
        _cloudStorageFailed = true;
        if (!_disposed) this._notify();
        Error.throwWithStackTrace(const CloudSyncStorageException(), stack);
      }
    });
  }

  void _resetAccountMemoryState({bool preserveQueuedPins = false}) {
    if (_reminderReplanAccountHash != _accountHash) {
      _reminderReplanAccountHash = null;
    }
    _clearHomePreview();
    homeFilters = const HomeFilters();
    notebook = StudyNotebook();
    personal = PersonalWorkspace();
    _courseNotices = CourseNoticeCollection();
    _courseChapters = CourseChapterCatalog();
    _isChapterSyncing = false;
    _chapterSyncProgressText = null;
    changes = const [];
    _acknowledgedDeadlineChangeIds = <String>{};
    _assignments.clear();
    _hiddenAssignments = [];
    _courses = const [];
    _unfollowed.clear();
    if (!preserveQueuedPins) _pendingPinChanges.clear();
    _pinned = const PinnedAssignments.empty();
    _courseworkState = const LocalCourseworkState.empty();
    _courseTermPreferences = const CourseTermPreferences.empty();
    _verificationRetry = null;
    _lastQuickRefreshDiscovery = null;
    _lastSyncSourceResults = const [];
    _lastSyncEvidence = const SyncEvidenceProbes.empty();
    _cloudPublication = null;
    _courseworkCloudSyncDropped = 0;
    _courseworkCloudSyncUnabsorbed = 0;
    _termCatalogCache = null;
    _visitedAssignment = null;
    _activeVisitTicket = null;
    _visitLeftApp = false;
    _pendingReturnConfirmation = null;
    returnCheckMessage = null;
    _pinsNeedSave = false;
    _journalRestoreFailed = false;
    _reminderOffsetsMinutes = ReminderRulePolicy.defaultOffsetsMinutes;
    _allowUrgentDeadlineNightBreakthrough = false;
    _deadlineChannelId = LocalNotificationService.assignmentV3Channel;
    _migratedDeadlineChannelToV3ThisRestore = false;
    notificationService.activeDeadlineChannelId =
        LocalNotificationService.assignmentV3Channel;
    _lastSyncAt = null;
    _lastSyncAttemptAt = null;
    _serverBackoffUntil = null;
    _pendingVersionUpgradeRefresh = false;
    syncReport = const SyncReport();
    _invalidateHomeDisplayIndex();
  }

  Future<bool> _restoreAccountData({
    _PendingCloudPublication? pendingPublication,
    bool afterBackupImport = false,
  }) async {
    _resetAccountMemoryState(
      preserveQueuedPins:
          pendingPublication != null &&
          pendingPublication.accountHash == _accountHash,
    );
    _cloudPublication = pendingPublication;
    var stageNumber = 0;
    var allRead = true;
    Future<void> stage(
      String name,
      Future<void> Function() action, {
      bool critical = false,
    }) async {
      stageNumber++;
      final recoveryRevision = repository.accountReloadRecoveryRevision;
      try {
        await action();
        if (critical &&
            afterBackupImport &&
            repository.accountReloadRecoveryRevision != recoveryRevision) {
          allRead = false;
        }
      } catch (error) {
        if (critical) allRead = false;
        debugPrint(
          '[AssignmentStore] restoreStage$stageNumber: ${error.runtimeType}',
        );
        _sessionController.addRecoveryWarning('$name恢复未完成，请重新同步或保存设置');
      }
    }

    Future<void> requiredStage(String name, Future<void> Function() action) =>
        stage(name, action, critical: true);

    await stage('通知隐私', () async {
      final privacy = await _deviceSettings.loadPrivacyState();
      final details = privacy.showDetails;
      final cleanupPending = privacy.privacyCleanupPending;
      final verifiedHidden = privacy.verifiedHidden;
      _pendingNativeCleanupAccounts
        ..clear()
        ..addAll(privacy.pendingNativeCleanupAccounts);
      notificationService.showDetails = details;
      _privacyCleanupPending =
          (_manageBackgroundSchedule && !details && !verifiedHidden) ||
          cleanupPending ||
          _pendingNativeCleanupAccounts.isNotEmpty;
      if (_privacyCleanupPending) {
        try {
          await _cancelPrivateNotifications(
            hideCampusDetails: !details && !verifiedHidden,
          );
        } catch (error) {
          _sessionController.addRecoveryWarning(_privacyCleanupMessage(error));
        }
      }
    });
    await stage('显示设置', () async {
      display = await _deviceSettings.loadDisplayPreferences();
      if (_manageBackgroundSchedule) {
        try {
          await widgetSnapshotService.syncThemeMode(display.themeMode);
          _widgetThemeSyncPending = false;
        } on MissingPluginException {
          _widgetThemeSyncPending = false;
        } catch (widgetError) {
          _widgetThemeSyncPending = true;
          debugPrint(
            '[WidgetSnapshot] restore_theme: ${widgetError.runtimeType}',
          );
        }
      }
    });
    await stage('首页筛选', () async {
      if (_authenticated) homeFilters = await repository.loadHomeFilters();
    });
    await requiredStage('置顶课业', () async {
      final account = _account;
      if (_manageBackgroundSchedule && _authenticated && account != null) {
        _pinned = await repository.loadPinnedAssignments(account);
      }
    });
    await requiredStage('个人课业状态', () async {
      final account = _account;
      if (_authenticated && account != null) {
        _courseworkState = await repository.loadCourseworkState(account);
      }
    });
    await requiredStage('课程学期设置', () async {
      final account = _account;
      if (_authenticated && account != null) {
        _courseTermPreferences = await repository.loadCourseTermPreferences(
          account,
        );
      }
    });
    await stage('提醒设置', () async {
      _reminderOffsetsMinutes = await _reminderSettingsDirectWrites
          .loadOffsetsMinutes();
      final account = _account;
      _allowUrgentDeadlineNightBreakthrough =
          (_authenticated && account != null)
          ? await repository.loadAllowUrgentNightBreakthrough(account)
          : false;
      final savedDeadlineChannel = (_authenticated && account != null)
          ? await repository.loadDeadlineChannelId(account)
          : null;
      if (_authenticated && account != null) {
        final alreadyAutoMigrated = await _reminderSettingsDirectWrites
            .loadDeadlineChannelV3AutoMigrated(account);
        final isLegacyChannel =
            savedDeadlineChannel ==
                LocalNotificationService.assignmentChannel ||
            savedDeadlineChannel ==
                LocalNotificationService.assignmentV2Channel;
        if (isLegacyChannel && !alreadyAutoMigrated) {
          final snap = _captureSession();
          try {
            await _reminderSettingsDirectWrites.saveDeadlineChannelSelection(
              LocalNotificationService.assignmentV3Channel,
              snap.authenticated ? snap.account : null,
              markV3AutoMigrated: true,
              canCommit: _scopedWriteGateFor(snap),
            );
            _migratedDeadlineChannelToV3ThisRestore = true;
          } on StaleSessionWriteException {
            // Session changed mid-restore; leave persisted state untouched.
          } catch (_) {
            // Keep running restore using the upgraded in-memory default below.
          }
          _deadlineChannelId = LocalNotificationService.assignmentV3Channel;
        } else {
          _deadlineChannelId = await notificationService
              .resolveDefaultDeadlineChannel(
                storedChannelId: savedDeadlineChannel,
              );
          if (_deadlineChannelId ==
                  LocalNotificationService.assignmentV3Channel &&
              !alreadyAutoMigrated) {
            final snap = _captureSession();
            try {
              await _reminderSettingsDirectWrites
                  .markDeadlineChannelV3AutoMigrated(
                    snap.authenticated ? snap.account : null,
                    canCommit: _scopedWriteGateFor(snap),
                  );
            } on StaleSessionWriteException {
              // Session changed mid-restore; leave persisted state untouched.
            } catch (_) {
              // Keep running restore using the upgraded in-memory default.
            }
          }
        }
      } else {
        _deadlineChannelId = LocalNotificationService.assignmentV3Channel;
      }
      notificationService.activeDeadlineChannelId = _authenticated
          ? _deadlineChannelId
          : LocalNotificationService.assignmentV3Channel;
    });
    await stage('自动同步设置', () async {
      final snap = _captureSession();
      _backgroundCheckSettings = await _reminderSettingsDirectWrites
          .loadAndMigrateBackgroundCheck(
            account: snap.authenticated ? snap.account : null,
            canCommit: _scopedWriteGateFor(snap),
          );
      _serverBackoffUntil = await _syncMetadata.reloadServerBackoff();
    });
    await stage('同步记录', () async {
      final snapshot = await _syncMetadata.loadSyncMetadata(_account);
      _lastSyncAttemptAt = snapshot.lastSyncAttemptAt;
      final dataAt = snapshot.rawSyncDataAt;
      final reportDamaged = snapshot.reportDamaged;
      if (reportDamaged) {
        _sessionController.addRecoveryWarning(
          '同步记录恢复未完成：原同步报告损坏，已依据可验证的本机时间重建部分状态',
        );
      }
      var reportNeedsRepair = reportDamaged;
      if (snapshot.report != null) {
        final rawPhase = snapshot.rawReportPhase;
        syncReport = snapshot.report!;
        final reportAttempt = syncReport.attemptedAt;
        if (reportAttempt != null &&
            (_lastSyncAttemptAt == null ||
                reportAttempt.isAfter(_lastSyncAttemptAt!))) {
          // The v1 report is the canonical attempt timestamp. The legacy
          // mirror may be missing if its SharedPreferences write failed.
          _lastSyncAttemptAt = reportAttempt;
        }
        if (dataAt != null &&
            (syncReport.lastDataSuccessAt == null ||
                dataAt.isAfter(syncReport.lastDataSuccessAt!))) {
          // sync_data_at is written only after mergeAndSave has completed.
          // If it is newer than the report, the report is stale even when its
          // old phase says success/failed; do not present that attempt as a
          // fully successful sync whose final status was never persisted.
          final interruptedAfterDataSave =
              rawPhase == 'running' ||
              syncReport.attemptedAt == null ||
              dataAt.isAfter(syncReport.attemptedAt!);
          syncReport = syncReport.copyWith(
            phase: interruptedAfterDataSave ? SyncPhase.partial : null,
            lastDataSuccessAt: dataAt.toLocal(),
            issues: interruptedAfterDataSave
                ? [
                    ...syncReport.issues,
                    const SyncIssue(
                      SyncIssueKind.storage,
                      '上次同步已写入作业数据，但在保存最终同步报告前中断；请重新同步核对',
                      stage: 'persistence',
                    ),
                  ]
                : null,
          );
          // Persist the mirror reconciliation even when the existing phase
          // remains failed (for example, a newer failed attempt after older
          // durable data). The timestamps are still independently useful.
          reportNeedsRepair = true;
        }
      } else {
        DateTime? durableFullAt;
        try {
          durableFullAt = await repository.lastSyncAt();
        } catch (error) {
          // The independent data timestamp is still useful if the journal
          // cannot currently be read. Do not let a damaged repository hide
          // evidence that a partial sync had already saved records.
          _sessionController.addRecoveryWarning('完整同步时间暂时无法从作业仓库读取：$error');
        }
        syncReport = AssignmentSessionCoordinator.recoverMissingSyncReport(
          attemptedAt: _lastSyncAttemptAt,
          dataAt: dataAt,
          durableFullAt: durableFullAt,
          reportDamaged: reportDamaged,
        );
        reportNeedsRepair = syncReport.phase != SyncPhase.idle;
      }
      if (reportNeedsRepair) {
        await _persistSyncReport();
      }
    });
    await stage('课程关注', () async {
      _unfollowed.addAll(
        await _personalStateDirectWrites.loadUnfollowedCourses(_account),
      );
    });
    await requiredStage('课程资料', () async {
      _courses = List.unmodifiable(
        await repository.loadCourses(account: _account),
      );
    });
    await requiredStage('个人计划与记录', () async {
      personal = await repository.loadPersonalWorkspace();
    });
    await requiredStage('个人待办与学期归档', () async {
      notebook = await repository.loadNotebook();
      _invalidatePinnableKeys();
    });
    await requiredStage('待办云同步', () async {
      final session = _captureSession();
      if (_cloudSettingsAccountHash != session.accountHash) {
        _lastCloudResult = null;
        _lastCloudSettingsStatus = null;
      }
      _cloudSettingsAccountHash = session.authenticated
          ? session.accountHash
          : null;
      _cloudSettings = (metadata: null, alternateKey: false);
      _cloudHasKey = false;
      _cloudStorageFailed = false;
      if (!session.authenticated ||
          session.account == null ||
          session.accountHash == null) {
        return;
      }
      try {
        final account = session.account!;
        final canCommit = _scopedWriteGateFor(session);
        var settings = await repository.loadCloudSyncSettings(
          account,
          canCommit: canCommit,
        );
        if (!_isSessionCurrent(session)) return;
        _cloudSettings = settings;
        if (settings.metadata == null) return;
        // Upgrade old metadata during local session loading so a failed
        // network round does not need to checkpoint a new writer seed.
        final legacy =
            settings.metadata!.vaultId == null ||
                settings.metadata!.localWriterSeed == null
            ? await repository.loadCloudSyncSnapshot(
                account,
                canCommit: canCommit,
              )
            : null;
        if (legacy != null) settings = legacy.settings;
        final metadata = settings.metadata;
        final key = metadata == null
            ? null
            : await _readCloudSyncKey(session.accountHash!, settings);
        if (!_isSessionCurrent(session)) return;
        _cloudSettings = settings;
        _cloudHasKey = key != null;
        _cloudStorageFailed = metadata != null && !_cloudHasKey;
        if (legacy != null &&
            metadata != null &&
            (metadata.localWriterSeed == null ||
                (metadata.vaultId == null && key != null))) {
          await _commitCloudSnapshot(session, legacy, legacy.notebook, (
            metadata: metadata.withLocalWriter().copyWith(
              vaultId: key?.material.vaultId,
            ),
            alternateKey: settings.alternateKey,
          ), canCommit: canCommit);
        }
      } on Exception {
        if (_isSessionCurrent(session)) _cloudStorageFailed = true;
        rethrow;
      }
    });
    await stage('课程通知', () async {
      _courseNotices = await repository.loadCourseNotices();
    });
    await stage('章节进度', () async {
      _courseChapters = await repository.loadCourseChapters();
    });
    await requiredStage('作业记录', () async {
      try {
        await _reloadJournal(updateDependents: pendingPublication == null);
        _journalRestoreFailed = false;
      } catch (_) {
        _journalRestoreFailed = true;
        rethrow;
      }
      _hadCacheBeforeLastSync =
          _assignments.isNotEmpty || _hiddenAssignments.isNotEmpty;
    });
    await stage('作业变化', () async {
      changes = await _syncMetadata.loadAssignmentChanges(_account);
      _termCatalogCache = null;
    });
    await stage('时间变更确认状态', () async {
      final account = _account;
      if (_authenticated && account != null) {
        _acknowledgedDeadlineChangeIds = await repository
            .loadAcknowledgedDeadlineChangeIds(account);
      }
    });
    await _sessionController.purgeLegacyHistoricalSweepKeysIfAuthenticated();
    return allRead &&
        (afterBackupImport || !repository.accountReloadDataNeedsRecovery);
  }
}

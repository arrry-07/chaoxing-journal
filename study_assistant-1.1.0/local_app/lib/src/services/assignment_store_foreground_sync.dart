part of 'assignment_store.dart';

extension _ForegroundCloudSync on AssignmentStore {
  bool get _canRunForegroundCloudSync {
    final state = cloudSyncState;
    return !_disposed &&
        _manageBackgroundSchedule &&
        state.isConfigured &&
        state.enabled &&
        state.hasRecoveryCode &&
        !repository.syncCheckpointNeedsRecovery;
  }

  void _setCloudForegroundActive(bool active) {
    if (active == _cloudForeground || _disposed) return;
    _cloudForeground = active;
    if (!active) {
      _cancelForegroundCloudRequest();
      return;
    }
    _scheduleForegroundCloudPull();
  }

  void _scheduleForegroundCloudPull() {
    if (!_cloudForeground || !_canRunForegroundCloudSync) return;
    final last = _lastForegroundCloudRequest;
    if (last == null ||
        last.epoch != _generation ||
        _clock().difference(last.at).abs() >= const Duration(seconds: 90)) {
      _scheduleForegroundCloudSync(Duration.zero);
    } else if (cloudSyncState.pendingCount != 0 ||
        _cloudSettingsPendingEpoch == _generation) {
      _scheduleForegroundCloudSync(const Duration(seconds: 4));
    }
  }

  void _scheduleCloudEdit({bool settings = false}) {
    if (settings &&
        _cloudSettings.metadata != null &&
        _settingsCloudSync.transport.isConfigured) {
      _cloudSettingsPendingEpoch = _generation;
    }
    if (_cloudForeground && _canRunForegroundCloudSync) {
      _scheduleForegroundCloudSync(const Duration(seconds: 4));
    }
  }

  void _cancelForegroundCloudRequest() {
    _cloudAutoRequest++;
    _cloudAutoTimer?.cancel();
    _cloudAutoTimer = null;
  }

  void _scheduleForegroundCloudSync(Duration delay) {
    _cancelForegroundCloudRequest();
    final request = _cloudAutoRequest;
    final epoch = _generation;
    final revision = _cloudRevision;
    // The timer is outside the Store queue. A busy flight gets one trailing
    // request, which a later edit may supersede with a new quiet period.
    _cloudAutoTimer = Timer(delay, () {
      _cloudAutoTimer = null;
      unawaited(() async {
        bool ownsRequest() =>
            request == _cloudAutoRequest &&
            epoch == _generation &&
            revision == _cloudRevision &&
            _cloudForeground &&
            _canRunForegroundCloudSync;
        if (!ownsRequest()) return;
        final active = _cloudFlight;
        if (active != null &&
            active.accountEpoch == epoch &&
            active.revision == revision) {
          try {
            await active.result;
          } on CloudSyncStorageException {
            // The active operation already recorded its storage error.
          }
        }
        if (ownsRequest()) await _refreshCloudFromHome();
      }());
    });
  }

  Future<CloudSyncStatus?> _refreshCloudFromHome() async {
    if (!_canRunForegroundCloudSync) return null;
    _lastForegroundCloudRequest = (epoch: _generation, at: _clock());
    try {
      final result = await syncManualEntriesNow();
      if (result.status == CloudSyncStatus.synced &&
          hasUnconfirmedCloudSettings) {
        return _lastCloudSettingsStatus ?? CloudSyncStatus.invalidLocalData;
      }
      return result.status;
    } on CloudSyncStorageException {
      return CloudSyncStatus.invalidLocalData;
    }
  }
}

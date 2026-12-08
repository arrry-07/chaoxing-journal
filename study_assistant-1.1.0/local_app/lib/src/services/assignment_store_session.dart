part of 'assignment_store.dart';

// The entry point binds this per isolate. Store tests can run without logger IO.
void Function(String tag, String code, String message, StackTrace? stackTrace)?
assignmentStoreLogWarning;

/// Transitional C3.4 part bridge orchestrating multi-domain account memory
/// reset and the 19-stage cold-start / login / backup account restoration
/// sequence across domain controllers until `AssignmentStore` is deleted in
/// `C3.5`.
extension _AssignmentStoreSession on AssignmentStore {
  void _resetAccountMemoryState({bool preserveQueuedPins = false}) {
    if (_sessionController.reminderReplanAccountHash != _accountHash) {
      _sessionController.setReminderReplanAccountHash(null);
    }
    _personalController.resetAccountMemoryState(
      preserveQueuedPins: preserveQueuedPins,
    );
    _cloudSyncController.resetAccountMemoryState();
    _sessionController.setJournalRestoreFailed(false);
    _reminderController.resetAccountMemoryState();
    _syncController.resetAccountMemoryState();
  }

  Future<bool> _restoreAccountData({
    PendingCloudPublication? pendingPublication,
    bool afterBackupImport = false,
  }) async {
    _resetAccountMemoryState(
      preserveQueuedPins:
          pendingPublication != null &&
          pendingPublication.accountHash == _accountHash,
    );
    _cloudSyncController.setPendingPublication(pendingPublication);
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
      } on Object catch (error) {
        if (critical) allRead = false;
        debugPrint(
          '[AssignmentStore] restoreStage$stageNumber: ${error.runtimeType}',
        );
        _sessionController.addRecoveryWarning('$name恢复未完成，请重新同步或保存设置');
      }
    }

    Future<void> requiredStage(String name, Future<void> Function() action) =>
        stage(name, action, critical: true);

    await stage(
      '通知隐私',
      () => _reminderController.restorePrivacyStage(
        onPrivacyCleanupWarning: _sessionController.addRecoveryWarning,
      ),
    );
    await stage('显示设置', _displayController.restoreDisplayPreferencesStage);
    await stage('首页筛选', _personalController.restoreHomeFiltersStage);
    await requiredStage(
      '置顶课业',
      _personalController.restorePinnedAssignmentsStage,
    );
    await requiredStage(
      '个人课业状态',
      _personalController.restoreCourseworkStateStage,
    );
    await requiredStage(
      '课程学期设置',
      _personalController.restoreCourseTermPreferencesStage,
    );
    await stage('提醒设置', _reminderController.restoreReminderSettingsStage);
    await stage('自动同步设置', () async {
      await _reminderController.restoreBackgroundCheckSettingsStage();
      await _syncController.reloadServerBackoffDuringRestore();
    });
    await stage('同步记录', _syncController.restoreSyncMetadataStage);
    await stage('课程关注', _personalController.restoreUnfollowedCoursesStage);
    await requiredStage('课程资料', _syncController.restoreCoursesStage);
    await requiredStage(
      '个人计划与记录',
      _personalController.restorePersonalWorkspaceStage,
    );
    await requiredStage('个人待办与学期归档', _personalController.restoreNotebookStage);
    await requiredStage('待办云同步', _cloudSyncController.restoreCloudSyncStage);
    await stage('课程通知', _personalController.restoreCourseNoticesStage);
    await stage('章节进度', _personalController.restoreCourseChaptersStage);
    await requiredStage('作业记录', () async {
      await _syncController.restoreJournalStage(
        updateDependents: pendingPublication == null,
      );
    });
    await stage('作业变化', _syncController.restoreAssignmentChangesStage);
    await stage(
      '时间变更确认状态',
      _personalController.restoreAcknowledgedDeadlineChangesStage,
    );
    await _sessionController.purgeLegacyHistoricalSweepKeysIfAuthenticated();
    return allRead &&
        (afterBackupImport || !repository.accountReloadDataNeedsRecovery);
  }
}

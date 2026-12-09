/// Physical value representation stored under a `SharedPreferences` entry.
enum StorageValueKind { string, integer, boolean, stringList, dynamicMapPrefix }

/// Logical lifecycle & isolation scope of a persisted preference entry.
enum StorageScope {
  accountScoped,
  repoControl,
  deviceGlobal,
  notificationLedger,
  nativeShared,
}

/// Owning domain repository contract or boundary port for a storage entry.
enum RepositoryOwner {
  accountSession,
  coursework,
  personalState,
  cloudSync,
  reminderSettings,
  syncMetadata,
  personalStateDirectWrites,
  reminderSettingsDirectWrites,
  deviceSettingsAndFence,
  campusCache,
  notificationLedger,
  nativeSharedAdapter,
}

/// Companion corruption-backup slots automatically expanded alongside a
/// primary persisted entry.
enum RecoveryCompanionKind { none, singleBackupOnly, singleAndHistoryBackups }

/// Declarative specification of a persisted storage slot or dynamic prefix.
class StorageKeySpec {
  const StorageKeySpec(
    this.key, {
    required this.valueKind,
    required this.scope,
    required this.owner,
    this.companionKind = RecoveryCompanionKind.none,
    this.scopedOrder,
    this.singleBackupScopedOrder,
    this.historyBackupsScopedOrder,
    this.notebookCheckpointOrder,
    this.settingsCheckpointOrder,
    this.inPublicationFence = false,
    this.inAccountReloadFence = false,
    this.isRetired = false,
    this.isCompanion = false,
  });

  final String key;
  final StorageValueKind valueKind;
  final StorageScope scope;
  final RepositoryOwner owner;
  final RecoveryCompanionKind companionKind;
  final int? scopedOrder;
  final int? singleBackupScopedOrder;
  final int? historyBackupsScopedOrder;
  final int? notebookCheckpointOrder;
  final int? settingsCheckpointOrder;
  final bool inPublicationFence;
  final bool inAccountReloadFence;
  final bool isRetired;
  final bool isCompanion;
}

/// Authoritative declarative registry of all `SharedPreferences` physical slot
/// names and prefixes across the workspace, from which the five repository
/// inventories are deterministically derived (master plan 13.1 #5, ruling P2-1).
final class StorageKeyRegistry {
  StorageKeyRegistry._();

  static const String singleRecoverySuffix = '_recovery_backup';
  static const String historyRecoverySuffix = '_recovery_backups';

  static String singleRecoveryBackupOf(String primary) {
    assert(
      _singleRecoveryPrimaries.contains(primary),
      'StorageKeyRegistry.singleRecoveryBackupOf requires a primary key with '
      'a registered single recovery backup companion, got "$primary".',
    );
    return '$primary$singleRecoverySuffix';
  }

  static String historyRecoveryBackupsOf(String primary) {
    assert(
      _historyRecoveryPrimaries.contains(primary),
      'StorageKeyRegistry.historyRecoveryBackupsOf requires a primary key with '
      'registered history recovery backup companions, got "$primary".',
    );
    return '$primary$historyRecoverySuffix';
  }

  static final Set<String> _singleRecoveryPrimaries = Set<String>.unmodifiable(
    <String>{
      for (final StorageKeySpec spec in primarySpecs)
        if (spec.companionKind == RecoveryCompanionKind.singleBackupOnly ||
            spec.companionKind == RecoveryCompanionKind.singleAndHistoryBackups)
          spec.key,
    },
  );

  static final Set<String> _historyRecoveryPrimaries = Set<String>.unmodifiable(
    <String>{
      for (final StorageKeySpec spec in primarySpecs)
        if (spec.companionKind == RecoveryCompanionKind.singleAndHistoryBackups)
          spec.key,
    },
  );

  // --- Account-scoped primary slots ---
  static const String chaoxingJournalV2 = 'chaoxing_journal_v2';
  static const String localAssignments = 'local_assignments';
  static const String localLastSyncAt = 'local_last_sync_at';
  static const String localHiddenCompletedAssignmentIds =
      'local_hidden_completed_assignment_ids';
  static const String courseRefs = 'course_refs';
  static const String unfollowedCourses = 'unfollowed_courses';
  static const String reminderOffsetsMinutes = 'reminder_offsets_minutes';
  static const String autoSyncIntervalMinutes = 'auto_sync_interval_minutes';
  static const String backgroundCheckEnabledV1 = 'background_check_enabled_v1';
  static const String backgroundCheckIntervalMinutesV1 =
      'background_check_interval_minutes_v1';
  static const String notificationListenerEnabledV1 =
      'notification_listener_enabled_v1';
  static const String newAssignmentReminderEnabledV1 =
      'new_assignment_reminder_enabled_v1';
  static const String backgroundCheckLegacyMigrationV1 =
      'background_check_legacy_migration_v1';
  static const String backgroundServerBackoffUntilV1 =
      'background_server_backoff_until_v1';
  static const String syncAttemptAt = 'sync_attempt_at';
  static const String syncDataAt = 'sync_data_at';
  static const String syncReportV1 = 'sync_report_v1';
  static const String assignmentChangesV1 = 'assignment_changes_v1';
  static const String personalWorkspaceV1 = 'personal_workspace_v1';
  static const String notebookV1 = 'notebook_v1';
  static const String cloudSyncMetaV1 = 'cloud_sync_meta_v1';
  static const String cloudSyncSettingsMetaV1 = 'cloud_sync_settings_meta_v1';
  static const String homeFiltersV1 = 'home_filters_v1';
  static const String pinnedAssignmentIdsV1 = 'pinned_assignment_ids_v1';
  static const String pinnedAssignmentsV2 = 'pinned_assignments_v2';
  static const String localCourseworkStateV1 = 'local_coursework_state_v1';
  static const String courseNoticesV1 = 'course_notices_v1';
  static const String courseChaptersV1 = 'course_chapters_v1';
  static const String courseTermPreferencesV1 = 'course_term_preferences_v1';
  static const String syncWatermarksV1 = 'sync_watermarks_v1';
  static const String historicalSweepStateV1 = 'historical_sweep_state_v1';
  static const String acknowledgedDeadlineChangesV1 =
      'acknowledged_deadline_changes_v1';
  static const String allowUrgentNightBreakthroughV1 =
      'allow_urgent_deadline_night_breakthrough_v1';
  static const String deadlineNotificationChannelV1 =
      'deadline_notification_channel_v1';
  static const String deadlineChannelV2AutoMigratedV1 =
      'deadline_channel_v2_auto_migrated_v1';
  static const String deadlineChannelV3AutoMigratedV1 =
      'deadline_channel_v3_auto_migrated_v1';

  // --- Account-scoped companion constants referenced directly ---
  static const String chaoxingJournalV2RecoveryBackup =
      'chaoxing_journal_v2_recovery_backup';
  static const String chaoxingJournalV2RecoveryBackups =
      'chaoxing_journal_v2_recovery_backups';
  static const String courseRefsRecoveryBackup = 'course_refs_recovery_backup';

  // --- Repository account-isolation & checkpoint control slots ---
  static const String journalAccountOwner = 'journal_account_owner';
  static const String journalAccountSwitch = 'journal_account_switch';
  static const String journalAccountSwitchRecoveryBackup =
      'journal_account_switch_recovery_backup';
  static const String journalAccountSwitchRecoveryBackups =
      'journal_account_switch_recovery_backups';
  static const String journalAccountSwitchRecoveryOwner =
      'journal_account_switch_recovery_owner';
  static const String journalAccountSwitchRecoveryScopes =
      'journal_account_switch_recovery_scopes';
  static const String journalAccountSwitchRecoveryStateV1 =
      'journal_account_switch_recovery_state_v1';
  static const String journalAccountArchivePrefix = 'journal_account_archive_';
  static const String journalAccountUnverifiedActivePrefix =
      'journal_account_unverified_active_';
  static const String journalAccountUnverifiedHistoryPrefix =
      'journal_account_unverified_history_';

  // --- Device-global preference & cleanup fence slots ---
  static const String displayPreferencesV1 = 'display_preferences_v1';
  static const String lastLaunchedAppVersionCodeV1 =
      'last_launched_app_version_code_v1';
  static const String notificationDetailsV1 = 'notification_details_v1';
  static const String notificationPrivacyVerifiedHiddenV1 =
      'notification_privacy_verified_hidden_v1';
  static const String notificationPrivacyCleanupPendingV1 =
      'notification_privacy_cleanup_pending_v1';
  static const String nativeAccountCleanupPendingV1 =
      'native_account_cleanup_pending_v1';
  static const String legacyAssignmentScheduleCleanupV2 =
      'legacy_assignment_schedule_cleanup_v2';
  static const String reminderHistoryPurgeRequestV1 =
      'reminder_history_purge_request_v1';
  static const String reminderHistoryPurgeGenerationV1 =
      'reminder_history_purge_generation_v1';
  static const String updateIgnoredVersion = 'update.ignoredVersion';
  static const String csustCampusLocalV1 = 'csust_campus_local_v1';

  // --- Notification two-phase ledger & summary evidence slots ---
  static const String notificationScheduleV2JournalPrefix =
      'notification_schedule_v2_journal_';
  static const String notificationScheduleV2ActivePrefix =
      'notification_schedule_v2_active_';
  static const String notificationSummaryEvidenceV1 =
      'notification_summary_evidence_v1';

  // --- Cross-engine native shared slot ---
  static const String notificationClickMissingV1 =
      'notification_click_missing_v1';

  /// Declarative primary specifications; companion recovery slots expand
  /// automatically in [allSpecs].
  static const List<StorageKeySpec> primarySpecs = <StorageKeySpec>[
    StorageKeySpec(
      chaoxingJournalV2,
      valueKind: StorageValueKind.string,
      scope: StorageScope.accountScoped,
      owner: RepositoryOwner.coursework,
      companionKind: RecoveryCompanionKind.singleAndHistoryBackups,
      scopedOrder: 0,
      singleBackupScopedOrder: 28,
      historyBackupsScopedOrder: 29,
      inAccountReloadFence: true,
    ),
    StorageKeySpec(
      localAssignments,
      valueKind: StorageValueKind.string,
      scope: StorageScope.accountScoped,
      owner: RepositoryOwner.coursework,
      scopedOrder: 1,
    ),
    StorageKeySpec(
      localLastSyncAt,
      valueKind: StorageValueKind.string,
      scope: StorageScope.accountScoped,
      owner: RepositoryOwner.coursework,
      scopedOrder: 2,
    ),
    StorageKeySpec(
      localHiddenCompletedAssignmentIds,
      valueKind: StorageValueKind.stringList,
      scope: StorageScope.accountScoped,
      owner: RepositoryOwner.coursework,
      scopedOrder: 3,
    ),
    StorageKeySpec(
      courseRefs,
      valueKind: StorageValueKind.string,
      scope: StorageScope.accountScoped,
      owner: RepositoryOwner.coursework,
      companionKind: RecoveryCompanionKind.singleBackupOnly,
      scopedOrder: 4,
      singleBackupScopedOrder: 30,
      inAccountReloadFence: true,
    ),
    StorageKeySpec(
      unfollowedCourses,
      valueKind: StorageValueKind.stringList,
      scope: StorageScope.accountScoped,
      owner: RepositoryOwner.personalStateDirectWrites,
      scopedOrder: 5,
    ),
    StorageKeySpec(
      reminderOffsetsMinutes,
      valueKind: StorageValueKind.stringList,
      scope: StorageScope.accountScoped,
      owner: RepositoryOwner.reminderSettingsDirectWrites,
      scopedOrder: 6,
    ),
    StorageKeySpec(
      autoSyncIntervalMinutes,
      valueKind: StorageValueKind.integer,
      scope: StorageScope.accountScoped,
      owner: RepositoryOwner.reminderSettingsDirectWrites,
      scopedOrder: 7,
    ),
    StorageKeySpec(
      backgroundCheckEnabledV1,
      valueKind: StorageValueKind.boolean,
      scope: StorageScope.accountScoped,
      owner: RepositoryOwner.reminderSettingsDirectWrites,
      scopedOrder: 8,
    ),
    StorageKeySpec(
      backgroundCheckIntervalMinutesV1,
      valueKind: StorageValueKind.integer,
      scope: StorageScope.accountScoped,
      owner: RepositoryOwner.reminderSettingsDirectWrites,
      scopedOrder: 9,
    ),
    StorageKeySpec(
      notificationListenerEnabledV1,
      valueKind: StorageValueKind.boolean,
      scope: StorageScope.accountScoped,
      owner: RepositoryOwner.reminderSettingsDirectWrites,
      scopedOrder: 10,
    ),
    StorageKeySpec(
      newAssignmentReminderEnabledV1,
      valueKind: StorageValueKind.boolean,
      scope: StorageScope.accountScoped,
      owner: RepositoryOwner.reminderSettingsDirectWrites,
      scopedOrder: 11,
    ),
    StorageKeySpec(
      backgroundCheckLegacyMigrationV1,
      valueKind: StorageValueKind.boolean,
      scope: StorageScope.accountScoped,
      owner: RepositoryOwner.reminderSettingsDirectWrites,
      scopedOrder: 12,
    ),
    StorageKeySpec(
      backgroundServerBackoffUntilV1,
      valueKind: StorageValueKind.integer,
      scope: StorageScope.accountScoped,
      owner: RepositoryOwner.syncMetadata,
      scopedOrder: 13,
    ),
    StorageKeySpec(
      syncAttemptAt,
      valueKind: StorageValueKind.string,
      scope: StorageScope.accountScoped,
      owner: RepositoryOwner.syncMetadata,
      scopedOrder: 14,
    ),
    StorageKeySpec(
      syncDataAt,
      valueKind: StorageValueKind.string,
      scope: StorageScope.accountScoped,
      owner: RepositoryOwner.syncMetadata,
      scopedOrder: 15,
    ),
    StorageKeySpec(
      syncReportV1,
      valueKind: StorageValueKind.string,
      scope: StorageScope.accountScoped,
      owner: RepositoryOwner.syncMetadata,
      scopedOrder: 16,
    ),
    StorageKeySpec(
      assignmentChangesV1,
      valueKind: StorageValueKind.string,
      scope: StorageScope.accountScoped,
      owner: RepositoryOwner.syncMetadata,
      scopedOrder: 17,
    ),
    StorageKeySpec(
      personalWorkspaceV1,
      valueKind: StorageValueKind.string,
      scope: StorageScope.accountScoped,
      owner: RepositoryOwner.personalState,
      companionKind: RecoveryCompanionKind.singleAndHistoryBackups,
      scopedOrder: 18,
      singleBackupScopedOrder: 31,
      historyBackupsScopedOrder: 32,
      inAccountReloadFence: true,
    ),
    StorageKeySpec(
      notebookV1,
      valueKind: StorageValueKind.string,
      scope: StorageScope.accountScoped,
      owner: RepositoryOwner.personalState,
      companionKind: RecoveryCompanionKind.singleAndHistoryBackups,
      scopedOrder: 19,
      singleBackupScopedOrder: 33,
      historyBackupsScopedOrder: 34,
      notebookCheckpointOrder: 0,
      inPublicationFence: true,
      inAccountReloadFence: true,
    ),
    StorageKeySpec(
      cloudSyncMetaV1,
      valueKind: StorageValueKind.string,
      scope: StorageScope.accountScoped,
      owner: RepositoryOwner.cloudSync,
      scopedOrder: 20,
      notebookCheckpointOrder: 1,
      inPublicationFence: true,
      inAccountReloadFence: true,
    ),
    StorageKeySpec(
      cloudSyncSettingsMetaV1,
      valueKind: StorageValueKind.string,
      scope: StorageScope.accountScoped,
      owner: RepositoryOwner.cloudSync,
      scopedOrder: 21,
      settingsCheckpointOrder: 3,
      inAccountReloadFence: true,
    ),
    StorageKeySpec(
      homeFiltersV1,
      valueKind: StorageValueKind.string,
      scope: StorageScope.accountScoped,
      owner: RepositoryOwner.personalState,
      scopedOrder: 22,
    ),
    StorageKeySpec(
      pinnedAssignmentIdsV1,
      valueKind: StorageValueKind.stringList,
      scope: StorageScope.accountScoped,
      owner: RepositoryOwner.personalState,
      scopedOrder: 23,
      settingsCheckpointOrder: 1,
      inPublicationFence: true,
      inAccountReloadFence: true,
    ),
    StorageKeySpec(
      pinnedAssignmentsV2,
      valueKind: StorageValueKind.string,
      scope: StorageScope.accountScoped,
      owner: RepositoryOwner.personalState,
      companionKind: RecoveryCompanionKind.singleAndHistoryBackups,
      scopedOrder: 24,
      singleBackupScopedOrder: 35,
      historyBackupsScopedOrder: 36,
      settingsCheckpointOrder: 0,
      inPublicationFence: true,
      inAccountReloadFence: true,
    ),
    StorageKeySpec(
      localCourseworkStateV1,
      valueKind: StorageValueKind.string,
      scope: StorageScope.accountScoped,
      owner: RepositoryOwner.personalState,
      companionKind: RecoveryCompanionKind.singleAndHistoryBackups,
      scopedOrder: 25,
      singleBackupScopedOrder: 37,
      historyBackupsScopedOrder: 38,
      inPublicationFence: true,
      inAccountReloadFence: true,
    ),
    StorageKeySpec(
      courseNoticesV1,
      valueKind: StorageValueKind.string,
      scope: StorageScope.accountScoped,
      owner: RepositoryOwner.coursework,
      companionKind: RecoveryCompanionKind.singleAndHistoryBackups,
      scopedOrder: 26,
      singleBackupScopedOrder: 53,
      historyBackupsScopedOrder: 54,
    ),
    StorageKeySpec(
      courseChaptersV1,
      valueKind: StorageValueKind.string,
      scope: StorageScope.accountScoped,
      owner: RepositoryOwner.coursework,
      companionKind: RecoveryCompanionKind.singleAndHistoryBackups,
      scopedOrder: 27,
      singleBackupScopedOrder: 55,
      historyBackupsScopedOrder: 56,
    ),
    StorageKeySpec(
      courseTermPreferencesV1,
      valueKind: StorageValueKind.string,
      scope: StorageScope.accountScoped,
      owner: RepositoryOwner.personalState,
      companionKind: RecoveryCompanionKind.singleAndHistoryBackups,
      scopedOrder: 39,
      singleBackupScopedOrder: 40,
      historyBackupsScopedOrder: 41,
      settingsCheckpointOrder: 2,
      inPublicationFence: true,
      inAccountReloadFence: true,
    ),
    StorageKeySpec(
      syncWatermarksV1,
      valueKind: StorageValueKind.string,
      scope: StorageScope.accountScoped,
      owner: RepositoryOwner.coursework,
      scopedOrder: 42,
    ),
    StorageKeySpec(
      historicalSweepStateV1,
      valueKind: StorageValueKind.string,
      scope: StorageScope.accountScoped,
      owner: RepositoryOwner.coursework,
      companionKind: RecoveryCompanionKind.singleAndHistoryBackups,
      scopedOrder: 43,
      singleBackupScopedOrder: 44,
      historyBackupsScopedOrder: 45,
      isRetired: true,
    ),
    StorageKeySpec(
      acknowledgedDeadlineChangesV1,
      valueKind: StorageValueKind.stringList,
      scope: StorageScope.accountScoped,
      owner: RepositoryOwner.personalStateDirectWrites,
      companionKind: RecoveryCompanionKind.singleAndHistoryBackups,
      scopedOrder: 46,
      singleBackupScopedOrder: 47,
      historyBackupsScopedOrder: 48,
    ),
    StorageKeySpec(
      allowUrgentNightBreakthroughV1,
      valueKind: StorageValueKind.boolean,
      scope: StorageScope.accountScoped,
      owner: RepositoryOwner.reminderSettings,
      scopedOrder: 49,
    ),
    StorageKeySpec(
      deadlineNotificationChannelV1,
      valueKind: StorageValueKind.string,
      scope: StorageScope.accountScoped,
      owner: RepositoryOwner.reminderSettings,
      scopedOrder: 50,
    ),
    StorageKeySpec(
      deadlineChannelV2AutoMigratedV1,
      valueKind: StorageValueKind.boolean,
      scope: StorageScope.accountScoped,
      owner: RepositoryOwner.reminderSettings,
      scopedOrder: 51,
    ),
    StorageKeySpec(
      deadlineChannelV3AutoMigratedV1,
      valueKind: StorageValueKind.boolean,
      scope: StorageScope.accountScoped,
      owner: RepositoryOwner.reminderSettingsDirectWrites,
      scopedOrder: 52,
    ),

    // --- Repository account-isolation & checkpoint control ---
    StorageKeySpec(
      journalAccountOwner,
      valueKind: StorageValueKind.string,
      scope: StorageScope.repoControl,
      owner: RepositoryOwner.accountSession,
    ),
    StorageKeySpec(
      journalAccountSwitch,
      valueKind: StorageValueKind.string,
      scope: StorageScope.repoControl,
      owner: RepositoryOwner.accountSession,
      companionKind: RecoveryCompanionKind.singleAndHistoryBackups,
    ),
    StorageKeySpec(
      journalAccountSwitchRecoveryOwner,
      valueKind: StorageValueKind.string,
      scope: StorageScope.repoControl,
      owner: RepositoryOwner.accountSession,
    ),
    StorageKeySpec(
      journalAccountSwitchRecoveryScopes,
      valueKind: StorageValueKind.string,
      scope: StorageScope.repoControl,
      owner: RepositoryOwner.accountSession,
      isRetired: true,
    ),
    StorageKeySpec(
      journalAccountSwitchRecoveryStateV1,
      valueKind: StorageValueKind.string,
      scope: StorageScope.repoControl,
      owner: RepositoryOwner.accountSession,
    ),
    StorageKeySpec(
      journalAccountArchivePrefix,
      valueKind: StorageValueKind.dynamicMapPrefix,
      scope: StorageScope.repoControl,
      owner: RepositoryOwner.accountSession,
    ),
    StorageKeySpec(
      journalAccountUnverifiedActivePrefix,
      valueKind: StorageValueKind.dynamicMapPrefix,
      scope: StorageScope.repoControl,
      owner: RepositoryOwner.accountSession,
    ),
    StorageKeySpec(
      journalAccountUnverifiedHistoryPrefix,
      valueKind: StorageValueKind.dynamicMapPrefix,
      scope: StorageScope.repoControl,
      owner: RepositoryOwner.accountSession,
    ),

    // --- Device-global preferences & fences ---
    StorageKeySpec(
      displayPreferencesV1,
      valueKind: StorageValueKind.string,
      scope: StorageScope.deviceGlobal,
      owner: RepositoryOwner.deviceSettingsAndFence,
    ),
    StorageKeySpec(
      lastLaunchedAppVersionCodeV1,
      valueKind: StorageValueKind.integer,
      scope: StorageScope.deviceGlobal,
      owner: RepositoryOwner.deviceSettingsAndFence,
    ),
    StorageKeySpec(
      notificationDetailsV1,
      valueKind: StorageValueKind.boolean,
      scope: StorageScope.deviceGlobal,
      owner: RepositoryOwner.deviceSettingsAndFence,
    ),
    StorageKeySpec(
      notificationPrivacyVerifiedHiddenV1,
      valueKind: StorageValueKind.boolean,
      scope: StorageScope.deviceGlobal,
      owner: RepositoryOwner.deviceSettingsAndFence,
    ),
    StorageKeySpec(
      notificationPrivacyCleanupPendingV1,
      valueKind: StorageValueKind.boolean,
      scope: StorageScope.deviceGlobal,
      owner: RepositoryOwner.deviceSettingsAndFence,
    ),
    StorageKeySpec(
      nativeAccountCleanupPendingV1,
      valueKind: StorageValueKind.stringList,
      scope: StorageScope.deviceGlobal,
      owner: RepositoryOwner.deviceSettingsAndFence,
    ),
    StorageKeySpec(
      legacyAssignmentScheduleCleanupV2,
      valueKind: StorageValueKind.boolean,
      scope: StorageScope.deviceGlobal,
      owner: RepositoryOwner.deviceSettingsAndFence,
    ),
    StorageKeySpec(
      reminderHistoryPurgeRequestV1,
      valueKind: StorageValueKind.string,
      scope: StorageScope.deviceGlobal,
      owner: RepositoryOwner.deviceSettingsAndFence,
    ),
    StorageKeySpec(
      reminderHistoryPurgeGenerationV1,
      valueKind: StorageValueKind.integer,
      scope: StorageScope.deviceGlobal,
      owner: RepositoryOwner.deviceSettingsAndFence,
    ),
    StorageKeySpec(
      updateIgnoredVersion,
      valueKind: StorageValueKind.string,
      scope: StorageScope.deviceGlobal,
      owner: RepositoryOwner.deviceSettingsAndFence,
    ),
    StorageKeySpec(
      csustCampusLocalV1,
      valueKind: StorageValueKind.string,
      scope: StorageScope.deviceGlobal,
      owner: RepositoryOwner.campusCache,
    ),

    // --- Notification ledger ---
    StorageKeySpec(
      notificationScheduleV2JournalPrefix,
      valueKind: StorageValueKind.dynamicMapPrefix,
      scope: StorageScope.notificationLedger,
      owner: RepositoryOwner.notificationLedger,
    ),
    StorageKeySpec(
      notificationScheduleV2ActivePrefix,
      valueKind: StorageValueKind.dynamicMapPrefix,
      scope: StorageScope.notificationLedger,
      owner: RepositoryOwner.notificationLedger,
    ),
    StorageKeySpec(
      notificationSummaryEvidenceV1,
      valueKind: StorageValueKind.string,
      scope: StorageScope.notificationLedger,
      owner: RepositoryOwner.notificationLedger,
    ),

    // --- Cross-engine native shared ---
    StorageKeySpec(
      notificationClickMissingV1,
      valueKind: StorageValueKind.string,
      scope: StorageScope.nativeShared,
      owner: RepositoryOwner.nativeSharedAdapter,
    ),
  ];

  /// Full expanded specification table including companion recovery slots.
  static final List<StorageKeySpec> allSpecs = _expandAndValidateSpecs();

  /// Derived 57-item ordered account-scoped inventory (`_scopedKeys`).
  static final List<String> scopedKeys = _deriveOrderedKeys(
    allSpecs,
    (StorageKeySpec spec) => spec.scopedOrder,
    label: 'scopedOrder',
  );

  /// Derived 2-item ordered notebook sync checkpoint inventory.
  static final List<String> notebookCheckpointKeys = _deriveOrderedKeys(
    allSpecs,
    (StorageKeySpec spec) => spec.notebookCheckpointOrder,
    label: 'notebookCheckpointOrder',
  );

  /// Derived 4-item ordered settings sync checkpoint inventory.
  static final List<String> settingsCheckpointKeys = _deriveOrderedKeys(
    allSpecs,
    (StorageKeySpec spec) => spec.settingsCheckpointOrder,
    label: 'settingsCheckpointOrder',
  );

  /// Derived 6-member publication recovery fence set (`_publicationKeys`).
  static final Set<String> publicationKeys = Set<String>.unmodifiable(<String>{
    for (final spec in allSpecs)
      if (spec.inPublicationFence) spec.key,
  });

  /// Derived 10-member account reload recovery fence set (`_accountReloadKeys`).
  static final Set<String> accountReloadKeys = Set<String>.unmodifiable(
    <String>{
      for (final spec in allSpecs)
        if (spec.inAccountReloadFence) spec.key,
    },
  );

  /// Derived retired account-scoped keys actively purged during restore/read.
  static final List<String> retiredAccountScopedKeys =
      List<String>.unmodifiable(<String>[
        for (final spec in allSpecs)
          if (spec.isRetired && spec.scope == StorageScope.accountScoped)
            spec.key,
      ]);

  /// All registered physical key names and dynamic prefixes (for guard scans).
  static final Set<String> allRegisteredKeysAndPrefixes =
      Set<String>.unmodifiable(<String>{for (final spec in allSpecs) spec.key});

  static List<StorageKeySpec> _expandAndValidateSpecs() {
    final expanded = <StorageKeySpec>[];
    final seen = <String>{};
    for (final spec in primarySpecs) {
      if (spec.key.isEmpty) {
        throw StateError('Empty storage key in StorageKeyRegistry');
      }
      if (spec.inPublicationFence && !spec.inAccountReloadFence) {
        throw StateError(
          'Publication fence member ${spec.key} must also set inAccountReloadFence',
        );
      }
      if (!seen.add(spec.key)) {
        throw StateError(
          'Duplicate storage key in StorageKeyRegistry: ${spec.key}',
        );
      }
      expanded.add(spec);

      switch (spec.companionKind) {
        case RecoveryCompanionKind.none:
          if (spec.singleBackupScopedOrder != null ||
              spec.historyBackupsScopedOrder != null) {
            throw StateError('Unexpected companion scopedOrder on ${spec.key}');
          }
        case RecoveryCompanionKind.singleBackupOnly:
          if (spec.historyBackupsScopedOrder != null) {
            throw StateError(
              'Unexpected historyBackupsScopedOrder on ${spec.key}',
            );
          }
          final single = StorageKeySpec(
            singleRecoveryBackupOf(spec.key),
            valueKind: StorageValueKind.string,
            scope: spec.scope,
            owner: spec.owner,
            scopedOrder: spec.singleBackupScopedOrder,
            isRetired: spec.isRetired,
            isCompanion: true,
          );
          if (!seen.add(single.key)) {
            throw StateError('Duplicate companion key: ${single.key}');
          }
          expanded.add(single);
        case RecoveryCompanionKind.singleAndHistoryBackups:
          final single = StorageKeySpec(
            singleRecoveryBackupOf(spec.key),
            valueKind: StorageValueKind.string,
            scope: spec.scope,
            owner: spec.owner,
            scopedOrder: spec.singleBackupScopedOrder,
            isRetired: spec.isRetired,
            isCompanion: true,
          );
          final history = StorageKeySpec(
            historyRecoveryBackupsOf(spec.key),
            valueKind: StorageValueKind.stringList,
            scope: spec.scope,
            owner: spec.owner,
            scopedOrder: spec.historyBackupsScopedOrder,
            isRetired: spec.isRetired,
            isCompanion: true,
          );
          if (!seen.add(single.key)) {
            throw StateError('Duplicate companion key: ${single.key}');
          }
          if (!seen.add(history.key)) {
            throw StateError('Duplicate companion key: ${history.key}');
          }
          expanded.add(single);
          expanded.add(history);
      }
    }
    return List<StorageKeySpec>.unmodifiable(expanded);
  }

  static List<String> _deriveOrderedKeys(
    List<StorageKeySpec> specs,
    int? Function(StorageKeySpec spec) orderOf, {
    required String label,
  }) {
    final matching = <({int order, String key})>[
      for (final spec in specs)
        if (orderOf(spec) case final int order) (order: order, key: spec.key),
    ]..sort((a, b) => a.order.compareTo(b.order));
    for (var i = 0; i < matching.length; i++) {
      if (matching[i].order != i) {
        throw StateError(
          'StorageKeyRegistry $label expected contiguous index $i, '
          'found ${matching[i].order} (${matching[i].key})',
        );
      }
    }
    return List<String>.unmodifiable(
      matching.map((({String key, int order}) e) => e.key),
    );
  }
}

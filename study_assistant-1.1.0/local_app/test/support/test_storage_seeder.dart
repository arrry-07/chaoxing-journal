part of 'test_assembler.dart';

/// Centralized storage seeder for business and UI tests.
///
/// Every method maps transparently and field-for-field to the exact in-memory
/// preference or secure-storage entries requested—never injecting hidden keys
/// unless explicitly asked (for example via [autoSyncDisabled]).
abstract final class TestStorageSeeder {
  static const String autoSyncIntervalMinutesPref =
      'auto_sync_interval_minutes';
  static const String reminderOffsetsMinutesPref = 'reminder_offsets_minutes';
  static const String notificationDetailsPref = 'notification_details_v1';
  static const String homeFiltersPref = 'home_filters_v1';
  static const String syncReportPref = 'sync_report_v1';
  static const String unfollowedCoursesPref = 'unfollowed_courses';
  static const String courseRefsPref = 'course_refs';
  static const String lastLaunchedAppVersionCodePref =
      'last_launched_app_version_code_v1';
  static const String backgroundCheckEnabledPref =
      'background_check_enabled_v1';
  static const String backgroundCheckIntervalMinutesPref =
      'background_check_interval_minutes_v1';
  static const String notificationListenerEnabledPref =
      'notification_listener_enabled_v1';
  static const String newAssignmentReminderEnabledPref =
      'new_assignment_reminder_enabled_v1';

  /// Seeds an empty in-memory [SharedPreferences] store (`{}`).
  static void empty() => seedRaw(const <String, Object>{});

  /// Seeds [SharedPreferences] with `auto_sync_interval_minutes: 0` (exact
  /// equivalent of disabling background/auto polling in UI/service tests),
  /// merged with optional [extra] entries.
  static void autoSyncDisabled([
    Map<String, Object> extra = const <String, Object>{},
  ]) {
    seedRaw(<String, Object>{autoSyncIntervalMinutesPref: 0, ...extra});
  }

  /// Seeds [SharedPreferences] via typed semantic options plus optional [extra]
  /// entries. Only non-null arguments are written so callers never get hidden
  /// defaults that could mask production behavior.
  static void seed({
    int? autoSyncIntervalMinutes,
    List<String>? reminderOffsetsMinutes,
    bool? showNotificationDetails,
    String? homeFiltersJson,
    String? syncReportJson,
    List<String>? unfollowedCourses,
    String? courseRefsJson,
    int? lastLaunchedAppVersionCode,
    bool? backgroundCheckEnabled,
    int? backgroundCheckIntervalMinutes,
    bool? notificationListenerEnabled,
    bool? newAssignmentReminderEnabled,
    Map<String, Object> extra = const <String, Object>{},
  }) {
    final values = <String, Object>{
      if (autoSyncIntervalMinutes != null)
        autoSyncIntervalMinutesPref: autoSyncIntervalMinutes,
      if (reminderOffsetsMinutes != null)
        reminderOffsetsMinutesPref: reminderOffsetsMinutes,
      if (showNotificationDetails != null)
        notificationDetailsPref: showNotificationDetails,
      if (homeFiltersJson != null) homeFiltersPref: homeFiltersJson,
      if (syncReportJson != null) syncReportPref: syncReportJson,
      if (unfollowedCourses != null) unfollowedCoursesPref: unfollowedCourses,
      if (courseRefsJson != null) courseRefsPref: courseRefsJson,
      if (lastLaunchedAppVersionCode != null)
        lastLaunchedAppVersionCodePref: lastLaunchedAppVersionCode,
      if (backgroundCheckEnabled != null)
        backgroundCheckEnabledPref: backgroundCheckEnabled,
      if (backgroundCheckIntervalMinutes != null)
        backgroundCheckIntervalMinutesPref: backgroundCheckIntervalMinutes,
      if (notificationListenerEnabled != null)
        notificationListenerEnabledPref: notificationListenerEnabled,
      if (newAssignmentReminderEnabled != null)
        newAssignmentReminderEnabledPref: newAssignmentReminderEnabled,
      ...extra,
    };
    seedRaw(values);
  }

  /// Resets in-memory [SharedPreferences] to empty and populates domain state
  /// strictly through production repository interfaces (zero raw key maps).
  static Future<void> seedThroughRepositories({
    String? activeAccount,
    StudyNotebook? notebook,
    List<CourseRef>? courses,
    Set<String>? unfollowedCourses,
    BackgroundCheckSettings? backgroundCheck,
    int? autoSyncIntervalMinutes,
    List<int>? reminderOffsetsMinutes,
    String? deadlineChannelId,
    bool markDeadlineChannelV3AutoMigrated = false,
    bool? showNotificationDetails,
    bool notificationPrivacyVerifiedHidden = false,
    bool? privacyCleanupPending,
    bool legacyScheduleCleanupDone = false,
    int? lastLaunchedAppVersionCode,
    DateTime? syncAttemptAt,
    DateTime? syncDataAt,
    SyncReport? syncReport,
    DateTime? serverBackoffUntil,
    bool initializeEmptyAssignmentChanges = false,
    CampusLocalSnapshot? campusSnapshot,
    Map<String, List<int>>? notificationActiveIds,
    Map<String, NotificationScheduleJournal>? notificationJournals,
  }) async {
    empty();
    final repo = LocalAssignmentRepository();
    if (activeAccount != null) {
      await repo.activateAccount(activeAccount);
    }
    if (notebook != null) {
      if (activeAccount == null) {
        throw ArgumentError('activeAccount is required when seeding notebook');
      }
      await repo.saveNotebook(notebook, activeAccount);
    }
    if (courses != null) {
      await repo.saveCourses(courses);
    }
    if (unfollowedCourses != null) {
      final personal = SharedPrefsPersonalStateDirectWritesRepository(
        repository: repo,
      );
      await personal.saveUnfollowedCourses(unfollowedCourses, null);
    }
    final reminderDirect = SharedPrefsReminderSettingsDirectWritesRepository(
      repository: repo,
    );
    if (backgroundCheck != null) {
      await reminderDirect.saveBackgroundCheck(backgroundCheck);
    } else if (autoSyncIntervalMinutes != null) {
      await reminderDirect.saveBackgroundCheck(
        BackgroundCheckSettings(
          enabled: autoSyncIntervalMinutes != 0,
          intervalMinutes: autoSyncIntervalMinutes == 0
              ? DaytimeCheckPolicy.defaultIntervalMinutes
              : autoSyncIntervalMinutes,
          notificationListenerEnabled: false,
          newAssignmentReminderEnabled: true,
          migratedFromLegacy: true,
        ),
      );
    }
    if (reminderOffsetsMinutes != null) {
      await reminderDirect.saveOffsetsMinutes(reminderOffsetsMinutes);
    }
    if (deadlineChannelId != null) {
      await reminderDirect.saveDeadlineChannelSelection(
        deadlineChannelId,
        null,
        markV3AutoMigrated: markDeadlineChannelV3AutoMigrated,
      );
    }
    final device = SharedPrefsDeviceSettingsRepository(repository: repo);
    if (showNotificationDetails != null) {
      await device.saveNotificationDetailsSetting(
        showDetails: showNotificationDetails,
        verifiedHidden: notificationPrivacyVerifiedHidden,
      );
    }
    if (privacyCleanupPending != null) {
      await device.setPrivacyCleanupPending(privacyCleanupPending);
    }
    if (legacyScheduleCleanupDone) {
      await device.markLegacyScheduleCleanupDone();
    }
    if (lastLaunchedAppVersionCode != null) {
      await device.saveLastLaunchedVersionCode(lastLaunchedAppVersionCode);
    }
    final syncMeta = SharedPrefsSyncMetadataRepository(repository: repo);
    if (syncAttemptAt != null) {
      await syncMeta.saveSyncAttemptAt(syncAttemptAt);
    }
    if (syncDataAt != null) {
      await syncMeta.saveSyncDataAt(syncDataAt);
    }
    if (syncReport != null) {
      await syncMeta.saveSyncReport(syncReport);
    }
    if (serverBackoffUntil != null) {
      await syncMeta.updateServerBackoff(
        candidateUntil: serverBackoffUntil,
        inMemoryBackoffUntil: () => null,
        clock: () => serverBackoffUntil.subtract(const Duration(seconds: 1)),
      );
    }
    if (initializeEmptyAssignmentChanges) {
      await syncMeta.recordAndLoadAssignmentChanges(
        const <Assignment>[],
        const <Assignment>[],
        const <String>{},
        completeSync: true,
      );
    }
    if (campusSnapshot != null) {
      await const SharedPrefsCampusCacheRepository().saveCampusLocalSnapshot(
        campusSnapshot,
      );
    }
    if (notificationActiveIds != null || notificationJournals != null) {
      const ledger = SharedPrefsNotificationLedgerRepository();
      if (notificationActiveIds != null) {
        for (final entry in notificationActiveIds.entries) {
          await ledger.writeActiveIds(entry.key, entry.value);
        }
      }
      if (notificationJournals != null) {
        for (final entry in notificationJournals.entries) {
          await ledger.writeJournal(entry.key, entry.value);
        }
      }
    }
  }

  /// Single sanctioned entrypoint for seeding raw in-memory [SharedPreferences]
  /// maps from tests that require explicit pre-seeded payloads.
  static void seedRaw(Map<String, Object> values) {
    SharedPreferences.setMockInitialValues(Map<String, Object>.of(values));
  }

  /// Single sanctioned entrypoint for seeding in-memory [FlutterSecureStorage]
  /// values in business and UI tests.
  ///
  /// Copies [values] into a mutable map because
  /// `FlutterSecureStorage.setMockInitialValues` mutates the backing map
  /// directly on subsequent `write`/`delete` calls.
  static void seedSecureStorage([
    Map<String, String> values = const <String, String>{},
  ]) {
    FlutterSecureStorage.setMockInitialValues(Map<String, String>.of(values));
  }
}

import 'package:journal_core/journal_core.dart';
import 'package:journal_data/journal_data.dart';

export 'package:journal_data/journal_data.dart'
    show
        DeviceSettingsAndFenceRepository,
        DisplayPreferencesSaveResult,
        LaunchVersionState,
        NotificationPrivacyFenceState;

export '../../services/app_log_recorder.dart' show AppLogBundle, AppLogRecorder;
export '../../services/app_update_service.dart'
    show
        ApkSourceUnavailableException,
        ApkVerificationException,
        AppUpdateInfo,
        AppUpdateService,
        UpdateCheckResult,
        UpdateCheckStatus;
export '../../services/background_reminder_gateway.dart'
    show BackgroundReminderHealth, BackgroundSyncTrigger;
export '../../services/backup_service.dart' show BackupService;
export '../../services/external_link_service.dart'
    show AssignmentLaunchTarget, ExternalLinkService;
export '../../services/feedback_submission_service.dart'
    show
        FeedbackEndpointConfig,
        FeedbackSubmissionResult,
        FeedbackSubmissionService;
export '../../services/local_notification_service.dart'
    show NotificationChimePreviewResult;
export '../../services/manual_attachment_service.dart'
    show
        AttachmentBatchResult,
        AttachmentOpenStatus,
        AttachmentPickIssue,
        AttachmentSingleResult,
        ManualAttachmentService;
export '../../services/permission_settings_service.dart'
    show PermissionSettingsService, SettingsOpenResult;
export '../../services/personal_file_service.dart' show PersonalFileService;

/// Pure in-memory [DeviceSettingsAndFenceRepository] used when a widget (such
/// as standalone [UpdateDialog] tests) mounts outside [JournalScope] without an
/// explicit persistent device-settings repository.
class InMemoryDeviceSettingsRepository
    implements DeviceSettingsAndFenceRepository {
  InMemoryDeviceSettingsRepository({
    DisplayPreferences initialDisplay = const DisplayPreferences(),
    String? initialIgnoredVersion,
  }) : _display = initialDisplay,
       _ignoredVersion = initialIgnoredVersion;

  DisplayPreferences _display;
  int? _lastVersionCode;
  bool _hasPersistedSyncReport = false;
  bool _showDetails = true;
  bool _verifiedHidden = false;
  bool _privacyCleanupPending = false;
  Set<String> _pendingNativeCleanupAccounts = <String>{};
  String? _purgeRequestId;
  int? _purgeGeneration;
  String? _ignoredVersion;

  @override
  Future<DisplayPreferences> loadDisplayPreferences() async => _display;

  @override
  Future<DisplayPreferencesSaveResult> saveDisplayPreferences(
    DisplayPreferences preferences,
  ) async {
    final prev = _display;
    _display = preferences;
    return (
      rangeChanged: prev.widgetRange != preferences.widgetRange,
      themeChanged: prev.themeMode != preferences.themeMode,
    );
  }

  @override
  Future<LaunchVersionState> loadLaunchVersionState() async => (
    versionCode: _lastVersionCode,
    hasPersistedSyncReport: _hasPersistedSyncReport,
  );

  @override
  Future<void> saveLastLaunchedVersionCode(int versionCode) async {
    _lastVersionCode = versionCode;
    _hasPersistedSyncReport = true;
  }

  @override
  Future<NotificationPrivacyFenceState> loadPrivacyState() async => (
    showDetails: _showDetails,
    verifiedHidden: _verifiedHidden,
    privacyCleanupPending: _privacyCleanupPending,
    pendingNativeCleanupAccounts: Set<String>.unmodifiable(
      _pendingNativeCleanupAccounts,
    ),
  );

  @override
  Future<void> saveNotificationDetailsSetting({
    required bool showDetails,
    required bool verifiedHidden,
    String? account,
    Future<bool> Function()? canCommit,
  }) async {
    if (canCommit != null && !await canCommit()) return;
    _showDetails = showDetails;
    _verifiedHidden = verifiedHidden;
  }

  @override
  Future<void> markPrivacyVerifiedHiddenIfDetailsDisabled() async {
    if (!_showDetails) {
      _verifiedHidden = true;
    }
  }

  @override
  Future<void> setPrivacyCleanupPending(bool pending) async {
    _privacyCleanupPending = pending;
  }

  @override
  Future<void> savePendingNativeCleanupAccounts(
    Set<String> accountHashes,
  ) async {
    _pendingNativeCleanupAccounts = Set<String>.of(accountHashes);
  }

  @override
  Future<bool> markLegacyScheduleCleanupDone() async => true;

  @override
  Future<({String? requestId, int? generation})>
  loadHistoryPurgeIntent() async =>
      (requestId: _purgeRequestId, generation: _purgeGeneration);

  @override
  Future<void> saveHistoryPurgeIntent({
    required String requestId,
    required int generation,
  }) async {
    _purgeRequestId = requestId;
    _purgeGeneration = generation;
  }

  @override
  Future<void> clearHistoryPurgeIntent() async {
    _purgeRequestId = null;
    _purgeGeneration = null;
  }

  @override
  Future<String?> loadIgnoredUpdateVersion() async => _ignoredVersion;

  @override
  Future<bool> saveIgnoredUpdateVersion(String version) async {
    _ignoredVersion = version;
    return true;
  }
}

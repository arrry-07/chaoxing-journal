// 提醒规则、后台检查配置、渠道健康度与小组件联动领域控制器。
//
// 调用方必须遵守的不变量：
// 1. 不可变投影与版本化提交：提醒设置与健康度仅以不可变视图（`ReminderSettingsView` /
//    `ReminderHealthView`）暴露；原生计划提交必须携带读取期 `sessionEpoch` 与 `mutationVersion`，
//    防止跨引擎覆写。
// 2. 逐路径写守卫：规则、静音穿透、渠道迁移与后台开关写入必须通过 `SessionReadPort`
//    校验当前账号归属与代次，并在共享 `SerialOperationQueue` 上串行执行。
// 3. 密封错误边界：失败归口 `ReminderError`，渠道迁移严禁覆写破坏 Android 8.0+ 既有用户通道配置。

import 'dart:async';

import 'package:chaoxing_client/chaoxing_client.dart' show SyncTimingRecorder;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show MissingPluginException;
import 'package:journal_core/journal_core.dart';
import 'package:journal_data/journal_data.dart';

import '../../services/app_log_recorder.dart';
import '../../services/background_reminder_gateway.dart';
import '../../services/local_notification_service.dart';
import '../../services/widget_snapshot_service.dart';
import '../serial_operation_queue.dart';
import '../session/session_context.dart';
import '../session/session_controller.dart' show LoginInterruptedException;
import '../session/session_read_port.dart';
import '../sync/return_check_tracker.dart' show BackgroundCheckResult;
import 'reminder_error.dart';
import 'reminder_health_view.dart';
import 'reminder_settings_view.dart';

export 'reminder_error.dart';
export 'reminder_health_view.dart';
export 'reminder_settings_view.dart';

class _ReminderDomainFailure implements Exception {
  const _ReminderDomainFailure(this.error);

  final ReminderError error;
}

/// Cross-domain collaboration callbacks bridging [ReminderController] with
/// sibling domains (`SessionController`, `SyncController`,
/// `PersonalController`, `DisplayPreferencesController`,
/// `CloudSyncController`).
///
/// Every callback is optional with a safe standalone default so unit tests for
/// [ReminderController] construct only reminder dependencies without
/// instantiating `AssignmentStore` or unrelated controllers.
@immutable
class ReminderCollaborationHooks {
  const ReminderCollaborationHooks({
    this.republishCloudStateIfPending,
    this.prunePins,
    this.readCourseAssignments,
    this.readAllAccountAssignments,
    this.readEffectiveHiddenAssignmentIds,
    this.readUnfollowedCourseKeys,
    this.readCourseworkState,
    this.readDailyPlanAssignmentLookup,
    this.readPersonalWorkspace,
    this.readNotebook,
    this.readDisplayPreferences,
    this.readTermCatalog,
    this.readLastSyncAt,
    this.readCompletedSyncSourceResults,
    this.courseworkGroupFor,
    this.findAssignment,
    this.inspectReminderSubjects,
    this.nextBackgroundTarget,
    this.onReminderErrorUpdated,
    this.onQueuedOperationStart,
    this.onQueuedOperationFinally,
    this.onPublish,
  });

  final Future<bool> Function()? republishCloudStateIfPending;
  final Future<void> Function()? prunePins;
  final List<Assignment> Function()? readCourseAssignments;
  final List<Assignment> Function()? readAllAccountAssignments;
  final Set<String> Function()? readEffectiveHiddenAssignmentIds;
  final Set<String> Function()? readUnfollowedCourseKeys;
  final LocalCourseworkState Function()? readCourseworkState;
  final Map<String, Assignment> Function()? readDailyPlanAssignmentLookup;
  final PersonalWorkspace Function()? readPersonalWorkspace;
  final StudyNotebook Function()? readNotebook;
  final DisplayPreferences Function()? readDisplayPreferences;
  final CourseTermCatalog? Function()? readTermCatalog;
  final DateTime? Function()? readLastSyncAt;
  final List<SyncSourceResult> Function()? readCompletedSyncSourceResults;
  final CourseworkGroup? Function(String assignmentId)? courseworkGroupFor;
  final Assignment? Function(String assignmentId)? findAssignment;
  final Future<ReminderSubjectEvidence> Function(List<ReminderSubjectRef> refs)?
  inspectReminderSubjects;
  final DateTime? Function(DateTime now)? nextBackgroundTarget;
  final void Function(ReminderError? error)? onReminderErrorUpdated;
  final VoidCallback? onQueuedOperationStart;
  final VoidCallback? onQueuedOperationFinally;
  final VoidCallback? onPublish;
}

/// Domain controller owning reminder offset rules, deadline notification
/// channel & urgent night-breakthrough controls, background check settings,
/// optimistic native reminder replan (`expectedMutationVersion`), reminder
/// history pagination & per-subject explanation, notification privacy cleanup
/// fences, and home-widget snapshot/theme synchronization (`C3.3`).
class ReminderController extends ChangeNotifier {
  static const int defaultAutoSyncIntervalMinutes =
      DaytimeCheckPolicy.defaultIntervalMinutes;

  ReminderController({
    required SessionReadPort session,
    required this.reminderSettingsRepository,
    required this.reminderSettingsDirectWrites,
    required this.deviceSettings,
    required this.notificationService,
    required this.widgetSnapshotService,
    this.backgroundReminderGateway = const BackgroundReminderGateway(),
    this.cancelCampusDetails,
    this.manageBackgroundSchedule = true,
    this.nativeReminderDeliveryEnabled = false,
    this.nativeLeaseOwner,
    this.notificationRemoteStart,
    this.backgroundSignalVersion,
    this.reminderHistoryEnabled = false,
    AppLogRecorder? logRecorder,
    DateTime Function()? clock,
    SerialOperationQueue? operationQueue,
    ReminderCollaborationHooks hooks = const ReminderCollaborationHooks(),
  }) : _session = session,
       _logRecorder = logRecorder ?? AppLogRecorder.foreground,
       _clock = clock ?? DateTime.now,
       _operationQueue = operationQueue ?? SerialOperationQueue(),
       _ownsOperationQueue = operationQueue == null,
       _hooks = hooks,
       _lastObservedEpoch = session.epoch,
       _lastObservedAccountHash = session.accountHash {
    _session.contextListenable.addListener(_onSessionContextChanged);
    syncNotifiersOnly();
  }

  final SessionReadPort _session;
  final ReminderSettingsRepository reminderSettingsRepository;
  final ReminderSettingsDirectWritesRepository reminderSettingsDirectWrites;
  final DeviceSettingsAndFenceRepository deviceSettings;
  final LocalNotificationService notificationService;
  final WidgetSnapshotService widgetSnapshotService;
  final BackgroundReminderGateway backgroundReminderGateway;
  final Future<void> Function()? cancelCampusDetails;
  final bool manageBackgroundSchedule;
  final bool nativeReminderDeliveryEnabled;
  final String? nativeLeaseOwner;
  final NotificationRemoteStartContext? notificationRemoteStart;
  final int? backgroundSignalVersion;
  final bool reminderHistoryEnabled;
  final AppLogRecorder _logRecorder;
  final DateTime Function() _clock;
  final SerialOperationQueue _operationQueue;
  final bool _ownsOperationQueue;
  ReminderCollaborationHooks _hooks;

  late final ValueNotifier<ReminderSettingsView> _settingsNotifier =
      ValueNotifier<ReminderSettingsView>(_buildSettingsView());
  late final ValueNotifier<ReminderHealthView> _healthNotifier =
      ValueNotifier<ReminderHealthView>(_buildHealthView());

  int _lastObservedEpoch;
  String? _lastObservedAccountHash;

  List<int> _reminderOffsetsMinutes = ReminderRulePolicy.defaultOffsetsMinutes;
  bool _allowUrgentDeadlineNightBreakthrough = false;
  String _deadlineChannelId = DeadlineChannelIds.assignmentV3;
  bool _migratedDeadlineChannelToV3ThisRestore = false;
  bool _reminderSettingsRestoreFailed = false;
  bool _backgroundSettingsRestoreFailed = false;
  BackgroundCheckSettings _backgroundCheckSettings =
      ReminderSettingsView.defaultBackgroundCheckSettings;

  bool _reminderHistoryReady = false;
  int _reminderHistoryGeneration = 0;
  String? _backgroundWarning;
  final ReminderWarningBuckets _warningBuckets = ReminderWarningBuckets();

  bool _privacyCleanupPending = false;
  bool _privacyIdentityUncertain = false;
  int _campusPrivacyCleanupRevision = 0;
  final Set<String> _pendingNativeCleanupAccounts = <String>{};
  bool _widgetThemeSyncPending = false;

  ReminderError? _error;
  bool _disposed = false;

  void bindHooks(ReminderCollaborationHooks hooks) {
    _hooks = hooks;
    syncNotifiersOnly();
  }

  // --- Reactive listenables & current immutable views ---
  ValueListenable<ReminderSettingsView> get settingsListenable =>
      _settingsNotifier;

  ReminderSettingsView get settings => _settingsNotifier.value;

  ValueListenable<ReminderHealthView> get healthListenable => _healthNotifier;

  ReminderHealthView get health => _healthNotifier.value;

  SerialOperationQueue get operationQueue => _operationQueue;

  bool get isBusy => _operationQueue.isBusy;

  bool get isDisposed => _disposed || _session.isDisposed;

  ReminderError? get error => _error;

  String? get errorMessage =>
      _error == null ? null : DomainErrorMessages.describe(_error!);

  void setError(ReminderError? next) {
    _error = next;
    _hooks.onReminderErrorUpdated?.call(next);
    syncNotifiersOnly();
  }

  void clearError() {
    setError(null);
  }

  // --- Synchronous accessors ---
  List<int> get reminderOffsetsMinutes => _reminderOffsetsMinutes;

  bool get allowUrgentDeadlineNightBreakthrough =>
      _allowUrgentDeadlineNightBreakthrough;

  String get activeDeadlineChannelId => _deadlineChannelId;

  bool get isUsingV3DeadlineChannel =>
      _deadlineChannelId == DeadlineChannelIds.assignmentV3;

  bool get isUsingV2DeadlineChannel =>
      _deadlineChannelId == DeadlineChannelIds.assignmentV2;

  BackgroundCheckSettings get backgroundCheckSettings =>
      _backgroundCheckSettings;

  int get autoSyncIntervalMinutes => _backgroundCheckSettings.enabled
      ? _backgroundCheckSettings.intervalMinutes
      : 0;

  int get backgroundCheckIntervalMinutes =>
      _backgroundCheckSettings.intervalMinutes;

  bool get backgroundCheckEnabled => _backgroundCheckSettings.enabled;

  bool get notificationListenerEnabled =>
      _backgroundCheckSettings.notificationListenerEnabled;

  bool get newAssignmentReminderEnabled =>
      _backgroundCheckSettings.newAssignmentReminderEnabled;

  bool get notificationDetails => notificationService.showDetails;

  bool get notificationPrivacyPending => _privacyCleanupPending;

  int get campusPrivacyCleanupRevision => _campusPrivacyCleanupRevision;

  bool get hasPendingNativeCleanupAccounts =>
      _pendingNativeCleanupAccounts.isNotEmpty;

  bool get widgetThemeSyncPending => _widgetThemeSyncPending;

  bool get reminderHistoryReady => _reminderHistoryReady;

  int get reminderHistoryGeneration => _reminderHistoryGeneration;

  String? get backgroundWarning => _backgroundWarning;

  DateTime? get nextBackgroundCheckAt {
    if (!_session.isAuthenticated || !_backgroundCheckSettings.enabled) {
      return null;
    }
    return _nextBackgroundTarget(_clock());
  }

  List<String> get serviceWarnings => _warningBuckets.serviceWarnings;

  List<String> get manualSaveWarnings => _warningBuckets.manualSaveWarnings;

  bool get hasAnyWarningBuckets => _warningBuckets.isNotEmpty;

  bool hasWidgetWarningOnly({
    required bool hasRecoveryWarnings,
    required bool hasOperationError,
    required bool hasRepositoryRecoveryWarning,
  }) => _warningBuckets.hasWidgetWarningOnly(
    hasRecoveryWarnings: hasRecoveryWarnings,
    hasOperationError: hasOperationError,
    hasRepositoryRecoveryWarning: hasRepositoryRecoveryWarning,
  );

  bool hasNonQuietServiceWarning({
    required bool hasRecoveryWarnings,
    required bool hasOperationError,
    required bool hasRepositoryRecoveryWarning,
  }) => _warningBuckets.hasNonQuietServiceWarning(
    hasRecoveryWarnings: hasRecoveryWarnings,
    hasOperationError: hasOperationError,
    hasRepositoryRecoveryWarning: hasRepositoryRecoveryWarning,
  );

  // --- Cross-domain warning & fence helpers ---
  void clearServiceWarnings() {
    _warningBuckets.clearAll();
    syncNotifiersOnly();
  }

  void addServiceWarning(String warning) {
    _warningBuckets.addServiceWarning(warning);
    syncNotifiersOnly();
  }

  void setBackgroundWarning(
    String? warning, {
    bool addToServiceBucket = false,
  }) {
    _backgroundWarning = warning;
    if (addToServiceBucket && warning != null) {
      _warningBuckets.addServiceWarning(warning);
    }
    syncNotifiersOnly();
  }

  void clearReminderHistorySessionState() {
    _reminderHistoryReady = false;
    _reminderHistoryGeneration = 0;
    syncNotifiersOnly();
  }

  void markPrivacyCleanupPending() {
    _privacyCleanupPending = true;
    syncNotifiersOnly();
  }

  Future<void> recordFailedNativeLogoutCleanup(
    String outgoingAccountHash,
  ) async {
    final snap = _session.captureSnapshot();
    bool isCurrent() => _privacySessionCurrent(snap);
    final targets = await deviceSettings.addPendingNativeCleanupAccount(
      outgoingAccountHash,
      isCurrent: isCurrent,
    );
    if (!isCurrent()) return;
    _pendingNativeCleanupAccounts
      ..add(outgoingAccountHash)
      ..retainAll(targets);
    _privacyCleanupPending = true;
    syncNotifiersOnly();
  }

  // --- Account lifecycle & restore stages ---
  void resetAccountMemoryState() {
    _lastObservedEpoch = _session.epoch;
    _lastObservedAccountHash = _session.accountHash;
    _reminderOffsetsMinutes = ReminderRulePolicy.defaultOffsetsMinutes;
    _allowUrgentDeadlineNightBreakthrough = false;
    _deadlineChannelId = DeadlineChannelIds.assignmentV3;
    _migratedDeadlineChannelToV3ThisRestore = false;
    _reminderSettingsRestoreFailed = _session.isAuthenticated;
    _backgroundSettingsRestoreFailed = _session.isAuthenticated;
    _backgroundCheckSettings =
        ReminderSettingsView.defaultBackgroundCheckSettings;
    if (!_session.isAuthenticated) {
      notificationService.activeDeadlineChannelId =
          DeadlineChannelIds.assignmentV3;
    }
    _error = null;
    _hooks.onReminderErrorUpdated?.call(null);
    syncNotifiersOnly();
  }

  void handleLoginStarting() {
    _lastObservedEpoch = _session.epoch;
    _lastObservedAccountHash = _session.accountHash;
    _error = null;
    _hooks.onReminderErrorUpdated?.call(null);
    syncNotifiersOnly();
  }

  void handleLogoutImmediateReset() {
    _lastObservedEpoch = _session.epoch;
    _lastObservedAccountHash = _session.accountHash;
    _error = null;
    _hooks.onReminderErrorUpdated?.call(null);
    syncNotifiersOnly();
  }

  bool get _reminderSettingsReady =>
      !_reminderSettingsRestoreFailed && !_backgroundSettingsRestoreFailed;

  void markRestoreSettingsHealth({
    required bool reminderSettingsRead,
    required bool backgroundSettingsRead,
  }) {
    _reminderSettingsRestoreFailed = !reminderSettingsRead;
    _backgroundSettingsRestoreFailed = !backgroundSettingsRead;
  }

  Future<void> restorePrivacyStage({
    void Function(String warning)? onPrivacyCleanupWarning,
    bool deviceGlobalOnly = false,
  }) async {
    final snap = _session.captureSnapshot();
    final NotificationPrivacyFenceState privacy;
    try {
      privacy = await deviceSettings.loadPrivacyState(reload: true);
    } on Object {
      if (_privacySessionCurrent(snap)) {
        _privacyIdentityUncertain = true;
        _privacyCleanupPending = true;
        syncNotifiersOnly();
      }
      rethrow;
    }
    if (!_privacySessionCurrent(snap)) return;
    _privacyIdentityUncertain = deviceGlobalOnly;
    final details = privacy.showDetails;
    final cleanupPending = privacy.privacyCleanupPending;
    final verifiedHidden = privacy.verifiedHidden;
    _pendingNativeCleanupAccounts
      ..clear()
      ..addAll(privacy.pendingNativeCleanupAccounts);
    notificationService.showDetails = details;
    _privacyCleanupPending =
        (manageBackgroundSchedule && !details && !verifiedHidden) ||
        cleanupPending ||
        _pendingNativeCleanupAccounts.isNotEmpty;
    syncNotifiersOnly();
    if (_privacyCleanupPending) {
      try {
        if (deviceGlobalOnly) {
          await deviceSettings.setPrivacyCleanupPending(
            true,
            isCurrent: () => _privacySessionCurrent(snap),
          );
          if (manageBackgroundSchedule && _privacySessionCurrent(snap)) {
            await _cancelLocalPrivacyDelivery(
              snap,
              hideCampus: !details,
              identityKnown: false,
            );
          }
        } else {
          await _retryPrivacyCleanup(snap);
        }
      } on Object catch (error) {
        if (_privacySessionCurrent(snap)) {
          onPrivacyCleanupWarning?.call(privacyCleanupMessage(error));
        }
      }
    }
  }

  Future<void> syncWidgetThemeOnRestore(JournalThemeMode themeMode) async {
    if (!manageBackgroundSchedule) return;
    try {
      await widgetSnapshotService.syncThemeMode(themeMode);
      if (!isDisposed) _widgetThemeSyncPending = false;
    } on MissingPluginException {
      if (!isDisposed) _widgetThemeSyncPending = false;
    } on Object catch (widgetError) {
      if (!isDisposed) _widgetThemeSyncPending = true;
      debugPrint('[WidgetSnapshot] restore_theme: ${widgetError.runtimeType}');
    }
  }

  Future<String?> syncWidgetThemeOnDisplayChange(
    JournalThemeMode themeMode, {
    bool Function()? isCurrentTheme,
  }) async {
    if (!manageBackgroundSchedule ||
        isDisposed ||
        !(isCurrentTheme?.call() ?? true)) {
      return null;
    }
    try {
      await widgetSnapshotService.syncThemeMode(themeMode);
      if (!isDisposed && (isCurrentTheme?.call() ?? true)) {
        _widgetThemeSyncPending = false;
      }
      return null;
    } on MissingPluginException {
      if (!isDisposed && (isCurrentTheme?.call() ?? true)) {
        _widgetThemeSyncPending = false;
      }
      return null;
    } on Object {
      if (!isDisposed && (isCurrentTheme?.call() ?? true)) {
        _widgetThemeSyncPending = true;
      }
      return '显示设置已保存，小组件更新失败，请稍后刷新';
    }
  }

  Future<void> restoreReminderSettingsStage() async {
    final snap = _session.captureSnapshot();
    final loadedOffsets = await reminderSettingsDirectWrites
        .loadOffsetsMinutes();
    if (!_session.isSessionCurrent(snap)) return;
    _reminderOffsetsMinutes = List<int>.unmodifiable(loadedOffsets);
    final account = snap.account;
    final loadedBreakthrough = (snap.authenticated && account != null)
        ? await reminderSettingsRepository.loadAllowUrgentNightBreakthrough(
            account,
          )
        : false;
    if (!_session.isSessionCurrent(snap)) return;
    _allowUrgentDeadlineNightBreakthrough = loadedBreakthrough;
    final savedDeadlineChannel = (snap.authenticated && account != null)
        ? await reminderSettingsRepository.loadDeadlineChannelId(account)
        : null;
    if (!_session.isSessionCurrent(snap)) return;
    if (snap.authenticated && account != null) {
      final alreadyAutoMigrated = await reminderSettingsDirectWrites
          .loadDeadlineChannelV3AutoMigrated(account);
      if (!_session.isSessionCurrent(snap)) return;
      final isLegacyChannel =
          savedDeadlineChannel == DeadlineChannelIds.assignment ||
          savedDeadlineChannel == DeadlineChannelIds.assignmentV2;
      if (isLegacyChannel && !alreadyAutoMigrated) {
        var migratedPersisted = false;
        try {
          await reminderSettingsDirectWrites.saveDeadlineChannelSelection(
            DeadlineChannelIds.assignmentV3,
            snap.authenticated ? snap.account : null,
            markV3AutoMigrated: true,
            canCommit: _session.scopedWriteGateFor(snap),
          );
          migratedPersisted = true;
        } on StaleSessionWriteException {
          // Session changed mid-restore; leave persisted state untouched.
        } on Object {
          // Keep running restore using the upgraded in-memory default below.
        }
        if (!_session.isSessionCurrent(snap)) return;
        if (migratedPersisted) {
          _migratedDeadlineChannelToV3ThisRestore = true;
        }
        _deadlineChannelId = DeadlineChannelIds.assignmentV3;
      } else {
        final resolvedChannel = await notificationService
            .resolveDefaultDeadlineChannel(
              storedChannelId: savedDeadlineChannel,
            );
        if (!_session.isSessionCurrent(snap)) return;
        _deadlineChannelId = resolvedChannel;
        if (_deadlineChannelId == DeadlineChannelIds.assignmentV3 &&
            !alreadyAutoMigrated) {
          try {
            await reminderSettingsDirectWrites
                .markDeadlineChannelV3AutoMigrated(
                  snap.authenticated ? snap.account : null,
                  canCommit: _session.scopedWriteGateFor(snap),
                );
          } on StaleSessionWriteException {
            // Session changed mid-restore; leave persisted state untouched.
          } on Object {
            // Keep running restore using the upgraded in-memory default.
          }
          if (!_session.isSessionCurrent(snap)) return;
        }
      }
    } else {
      _deadlineChannelId = DeadlineChannelIds.assignmentV3;
    }
    notificationService.activeDeadlineChannelId = snap.authenticated
        ? _deadlineChannelId
        : DeadlineChannelIds.assignmentV3;
    _reminderSettingsRestoreFailed = false;
    syncNotifiersOnly();
  }

  Future<void> restoreBackgroundCheckSettingsStage() async {
    final snap = _session.captureSnapshot();
    if (!snap.authenticated || snap.account == null) {
      _backgroundCheckSettings =
          ReminderSettingsView.defaultBackgroundCheckSettings;
      _backgroundSettingsRestoreFailed = false;
      syncNotifiersOnly();
      return;
    }
    final loaded = await reminderSettingsDirectWrites
        .loadAndMigrateBackgroundCheck(
          account: snap.account,
          canCommit: _session.scopedWriteGateFor(snap),
        );
    if (!_session.isSessionCurrent(snap)) return;
    _backgroundCheckSettings = loaded;
    _backgroundSettingsRestoreFailed = false;
    syncNotifiersOnly();
  }

  Future<void> clearWidgetOnAccountRestoreFailed() async {
    widgetSnapshotService.clock = _clock;
    widgetSnapshotService.courseworkState = const LocalCourseworkState.empty();
    widgetSnapshotService.termCatalog = null;
    if (manageBackgroundSchedule) {
      try {
        final range =
            (_hooks.readDisplayPreferences?.call() ??
                    const DisplayPreferences())
                .widgetRange;
        await widgetSnapshotService.saveAssignmentsForContext(
          const <Assignment>[],
          authenticated: false,
          range: range,
        );
      } on Object catch (widgetError) {
        debugPrint(
          '[WidgetSnapshot] restore_clear: ${widgetError.runtimeType}',
        );
      }
    }
  }

  Future<void> clearWidgetForAccountTransition() async {
    widgetSnapshotService.clock = _clock;
    widgetSnapshotService.courseworkState = const LocalCourseworkState.empty();
    widgetSnapshotService.termCatalog = null;
    final range =
        (_hooks.readDisplayPreferences?.call() ?? const DisplayPreferences())
            .widgetRange;
    await widgetSnapshotService.saveAssignmentsForContext(
      const <Assignment>[],
      authenticated: false,
      range: range,
    );
  }

  // --- Reminder settings & privacy mutations ---
  Future<bool> saveBackgroundCheckEnabled(bool enabled) =>
      _saveBackgroundCheckSettings(
        (current) => current.copyWith(enabled: enabled),
      );

  Future<bool> saveBackgroundCheckIntervalMinutes(int minutes) =>
      _saveBackgroundCheckSettings(
        (current) => current.copyWith(
          enabled: true,
          intervalMinutes: DaytimeCheckPolicy.normalizeIntervalMinutes(minutes),
        ),
      );

  Future<bool> saveNotificationListenerEnabled(bool enabled) =>
      _saveBackgroundCheckSettings(
        (current) => current.copyWith(notificationListenerEnabled: enabled),
      );

  Future<bool> saveNewAssignmentReminderEnabled(bool enabled) =>
      _saveBackgroundCheckSettings(
        (current) => current.copyWith(newAssignmentReminderEnabled: enabled),
      );

  Future<BackgroundReminderHealth?> inspectBackgroundReminderHealth() async {
    final accountHash = _session.accountHash;
    if (!_session.nativeReminderAvailable ||
        !_session.isAuthenticated ||
        accountHash == null) {
      return null;
    }
    // Once the bridge is expected, a failed read is not "zero reminders"; let
    // the caller surface the failure instead of fabricating a healthy state.
    return backgroundReminderGateway.inspectHealth(
      accountHash: accountHash,
      sessionEpoch: _session.nativeSessionEpoch,
    );
  }

  Future<void> saveNotificationDetails(bool value) {
    final snap = _session.captureSnapshot();
    return _runReminderOperation(snap, () async {
      if (!_privacySessionCurrent(snap)) return;
      await markReminderMutationPending();
      if (!_privacySessionCurrent(snap)) return;
      if (!value) {
        if (_privacyIdentityUncertain) {
          throw const _ReminderDomainFailure(
            ReminderPrivacyCleanupIncompleteError(),
          );
        }
        final previousDetails = notificationService.showDetails;
        notificationService.showDetails = false;
        try {
          await _retryPrivacyCleanup(snap, explicitHide: true);
        } on Object {
          if (!_privacySessionCurrent(snap)) return;
          notificationService.showDetails = previousDetails;
          syncNotifiersOnly();
          throw const _ReminderDomainFailure(
            ReminderPrivacyCleanupIncompleteError(),
          );
        }
        if (!_privacySessionCurrent(snap)) return;
      }
      try {
        await deviceSettings.saveNotificationDetailsSetting(
          showDetails: value,
          verifiedHidden: !value,
          account: snap.authenticated ? snap.account : null,
          canCommit: _session.scopedWriteGateFor(
            snap,
            domainPredicate: () => _privacySessionCurrent(snap),
          ),
        );
        if (!value) {
          await _finishPrivacyCleanup(snap, clearedTargets: const {});
        } else {
          final privacy = await deviceSettings.loadPrivacyState(reload: true);
          if (!_privacySessionCurrent(snap)) return;
          _publishPrivacyState(privacy);
        }
      } on Object catch (error) {
        if (!_privacySessionCurrent(snap)) return;
        final privacy = await deviceSettings.loadPrivacyState(reload: true);
        if (!_privacySessionCurrent(snap)) return;
        _publishPrivacyState(privacy);
        if (error is StaleSessionWriteException) {
          throw StateError('通知隐私设置保存结果未确认，请重试');
        }
        rethrow;
      }
      if (!_privacySessionCurrent(snap)) return;
      await reconcileBackgroundControls();
      if (!_privacySessionCurrent(snap)) return;
      await afterAssignmentsChanged();
      if (!_privacySessionCurrent(snap)) return;
      if (_warningBuckets.isNotEmpty) {
        throw const _ReminderDomainFailure(
          ReminderPrivacySavedPartialUpdateError(),
        );
      }
    });
  }

  Future<bool> saveReminderRule(List<int> offsetsMinutes) async {
    final inputOffsets = List<int>.of(offsetsMinutes);
    final snap = _session.captureSnapshot();
    var saved = false;
    await _runReminderOperation(snap, () async {
      if (!_session.isSessionCurrent(snap)) return;
      await markReminderMutationPending();
      if (!_session.isSessionCurrent(snap)) return;
      final List<int> normalized;
      try {
        normalized = await reminderSettingsDirectWrites.saveOffsetsMinutes(
          inputOffsets,
          account: snap.authenticated ? snap.account : null,
          canCommit: _session.scopedWriteGateFor(snap),
        );
      } on StaleSessionWriteException {
        return;
      }
      if (!_session.isSessionCurrent(snap)) return;
      _reminderOffsetsMinutes = List<int>.unmodifiable(normalized);
      syncNotifiersOnly();
      saved = true;
      await afterAssignmentsChanged();
    });
    return saved;
  }

  Future<bool> _saveBackgroundCheckSettings(
    BackgroundCheckSettings Function(BackgroundCheckSettings current) transform,
  ) async {
    final snap = _session.captureSnapshot();
    var saved = false;
    await _runReminderOperation(snap, () async {
      if (!_session.isSessionCurrent(snap)) return;
      final next = transform(_backgroundCheckSettings);
      try {
        await reminderSettingsDirectWrites.saveBackgroundCheck(
          next,
          account: snap.authenticated ? snap.account : null,
          canCommit: _session.scopedWriteGateFor(snap),
        );
      } on StaleSessionWriteException {
        return;
      }
      if (!_session.isSessionCurrent(snap)) return;
      _backgroundCheckSettings = next;
      syncNotifiersOnly();
      final confirmed = await reconcileBackgroundControls();
      if (!_session.isSessionCurrent(snap)) return;
      if (!confirmed) {
        throw const _ReminderDomainFailure(
          ReminderBackgroundControlsUnconfirmedError(),
        );
      }
      saved = true;
    });
    return saved;
  }

  Future<bool> saveAllowUrgentDeadlineNightBreakthrough(bool enabled) async {
    final snap = _session.captureSnapshot();
    var saved = false;
    await _runReminderOperation(snap, () async {
      if (!_session.isSessionCurrent(snap)) return;
      await markReminderMutationPending();
      if (!_session.isSessionCurrent(snap)) return;
      try {
        await reminderSettingsDirectWrites.saveAllowUrgentNightBreakthrough(
          enabled,
          snap.authenticated ? snap.account : null,
          canCommit: _session.scopedWriteGateFor(snap),
        );
      } on StaleSessionWriteException {
        return;
      }
      if (!_session.isSessionCurrent(snap)) return;
      _allowUrgentDeadlineNightBreakthrough = enabled;
      notificationService.allowUrgentNightBreakthrough =
          snap.authenticated && enabled;
      syncNotifiersOnly();
      saved = true;
      await afterAssignmentsChanged(updateSummary: false);
    });
    return saved;
  }

  Future<bool> saveDeadlineChannelId(String channelId) async {
    final normalized = DeadlineChannelIds.normalizeDeadlineChannelId(channelId);
    if (normalized == null) {
      setError(const ReminderUnknownDeadlineChannelError());
      _publish();
      return false;
    }
    final snap = _session.captureSnapshot();
    var saved = false;
    await _runReminderOperation(snap, () async {
      if (!_session.isSessionCurrent(snap)) return;
      await markReminderMutationPending();
      if (!_session.isSessionCurrent(snap)) return;
      try {
        await reminderSettingsDirectWrites.saveDeadlineChannelSelection(
          normalized,
          snap.authenticated ? snap.account : null,
          markV3AutoMigrated: true,
          canCommit: _session.scopedWriteGateFor(snap),
        );
      } on StaleSessionWriteException {
        return;
      }
      if (!_session.isSessionCurrent(snap)) return;
      _deadlineChannelId = normalized;
      notificationService.activeDeadlineChannelId = snap.authenticated
          ? normalized
          : DeadlineChannelIds.assignmentV3;
      syncNotifiersOnly();
      saved = true;
      await afterAssignmentsChanged(updateSummary: false);
    });
    return saved;
  }

  Future<TestDeadlineNotificationOutcome> sendTestDeadlineNotification({
    int delayMillis = 3000,
  }) async {
    final decision =
        AssignmentReminderCoordinator.evaluateTestDeadlineNotification(
          now: _clock(),
          authenticated: _session.isAuthenticated,
          deadlineChannelId: _deadlineChannelId,
          activeDeadlineChannelId: activeDeadlineChannelId,
        );
    if (decision.quietHoursOutcome != null) {
      return decision.quietHoursOutcome!;
    }
    final targetChannel = decision.targetChannelId;
    notificationService.activeDeadlineChannelId = targetChannel;
    if (_session.nativeReminderAvailable) {
      try {
        return await backgroundReminderGateway.sendTestDeadlineNotification(
          accountHash: _session.isAuthenticated ? _session.accountHash : null,
          channelId: targetChannel,
          delayMillis: delayMillis,
        );
      } on Object catch (error) {
        return TestDeadlineNotificationOutcome(
          status: TestDeadlineNotificationStatus.blocked,
          channelId: targetChannel,
          warning: '发送测试提醒失败：$error',
        );
      }
    }
    try {
      final ok = await notificationService.showTestNotification();
      return ok
          ? TestDeadlineNotificationOutcome(
              status: TestDeadlineNotificationStatus.posted,
              channelId: targetChannel,
            )
          : TestDeadlineNotificationOutcome(
              status: TestDeadlineNotificationStatus.blocked,
              channelId: targetChannel,
              warning:
                  notificationService.lastWarning ?? '未能请求测试通知，请检查通知权限与渠道。',
            );
    } on Object catch (error) {
      return TestDeadlineNotificationOutcome(
        status: TestDeadlineNotificationStatus.blocked,
        channelId: targetChannel,
        warning: '发送测试提醒失败：$error',
      );
    }
  }

  Future<bool> showTestManualNotification({Duration delay = Duration.zero}) =>
      notificationService.showTestManualNotification(delay: delay);

  Future<NotificationChimePreviewResult> previewNotificationChime() =>
      notificationService.previewNotificationChime();

  Future<ReminderHealth> inspectNotificationHealth() =>
      notificationService.inspectHealth();

  Future<bool> requestNotificationsPermission() =>
      notificationService.requestNotificationsPermission();

  // --- Reminder history & observations ---
  Future<void> recordBackgroundCheckObservation(
    BackgroundSyncTrigger trigger,
    BackgroundCheckResult result,
  ) async {
    if (!_session.nativeReminderAvailable || !_reminderHistoryReady) return;
    if (trigger == BackgroundSyncTrigger.daytime &&
        result.skipped &&
        result.success &&
        result.skipReason == null) {
      return;
    }
    final snap = _session.captureSnapshot();
    final accountHash = snap.accountHash;
    final epoch = snap.sessionEpoch;
    if (accountHash == null || epoch <= 0) return;
    final isOutsideWindow =
        result.skipReason == BackgroundCheckResult.outsideWindowSkipReason;
    final stage = isOutsideWindow
        ? 'deferred'
        : result.skipped
        ? 'blocked'
        : result.success
        ? 'scheduled'
        : 'unconfirmed';
    final reasonCode =
        result.skipReason ?? (result.success ? null : 'backgroundCheckFailed');
    final logicalKey = trigger == BackgroundSyncTrigger.notificationSignal
        ? 'background:notificationSignal:${backgroundSignalVersion ?? 0}'
        : 'background:${trigger.name}';
    final owner = notificationRemoteStart?.workerId ?? nativeLeaseOwner;
    final observationId = (owner != null && owner.isNotEmpty)
        ? 'bg:${trigger.name}:${backgroundSignalVersion ?? 0}:$owner:$stage:${reasonCode ?? ''}'
        : null;
    try {
      final context = await backgroundReminderGateway
          .acquireReminderObservationContext(
            accountHash: accountHash,
            sessionEpoch: epoch,
          );
      if (!_session.isSessionCurrent(snap)) return;
      await backgroundReminderGateway.appendReminderObservation(
        context: context,
        observation: ReminderObservation(
          observationId: observationId,
          subjectKind: 'account',
          logicalKey: logicalKey,
          category: 'backgroundCheck',
          stage: stage,
          reasonCode: reasonCode,
          observedAt: _clock(),
          scheduledAt: result.nextTargetAt,
        ),
      );
    } on ReminderHistoryException catch (error) {
      if (!_session.isSessionCurrent(snap)) return;
      _warningBuckets.addServiceWarning('提醒记录未能写入：${error.message}');
      syncNotifiersOnly();
    } on Object catch (error) {
      if (!_session.isSessionCurrent(snap)) return;
      _warningBuckets.addServiceWarning('提醒记录未能写入：$error');
      syncNotifiersOnly();
    }
  }

  Future<void> prepareReminderHistorySession() async {
    if (!reminderHistoryEnabled) return;
    final snap = _session.captureSnapshot();
    final accountHash = snap.accountHash;
    final epoch = snap.sessionEpoch;
    if (!_session.nativeReminderAvailable ||
        !snap.authenticated ||
        accountHash == null ||
        epoch <= 0) {
      return;
    }
    try {
      final control = await backgroundReminderGateway.getReminderHistoryControl(
        accountHash: accountHash,
        sessionEpoch: epoch,
      );
      if (!_session.isSessionCurrent(snap)) return;
      var generation = control.historyGeneration;
      if (control.purgePending) {
        final token = control.purgeToken;
        if (token == null) {
          _reminderHistoryReady = false;
          _warningBuckets.addServiceWarning('提醒记录仍在清理，当前记录功能暂不可用');
          syncNotifiersOnly();
          return;
        }
        final finished = await backgroundReminderGateway
            .finishReminderHistoryLogout(token);
        if (!_session.isSessionCurrent(snap)) return;
        generation = finished.historyGeneration;
      }
      final pendingPurge = await deviceSettings.loadHistoryPurgeIntent();
      if (!_session.isSessionCurrent(snap)) return;
      final pendingRequest = pendingPurge.requestId;
      final pendingGeneration = pendingPurge.generation;
      if (pendingRequest != null && pendingRequest.isNotEmpty) {
        final expected = pendingGeneration == null || pendingGeneration <= 0
            ? generation
            : pendingGeneration;
        try {
          final started = await backgroundReminderGateway
              .beginReminderHistoryLogout(
                expectedHistoryGeneration: expected,
                requestId: pendingRequest,
                accountHash: accountHash,
                sessionEpoch: epoch,
              );
          if (!_session.isSessionCurrent(snap)) return;
          final finished = await backgroundReminderGateway
              .finishReminderHistoryLogout(started.purgeToken);
          if (!_session.isSessionCurrent(snap)) return;
          generation = finished.historyGeneration;
        } on ReminderHistoryException catch (error) {
          if (error.code != 'stale_history_generation') rethrow;
          if (!_session.isSessionCurrent(snap)) return;
          generation =
              (await backgroundReminderGateway.getReminderHistoryControl(
                accountHash: accountHash,
                sessionEpoch: epoch,
              )).historyGeneration;
          if (!_session.isSessionCurrent(snap)) return;
        }
        await deviceSettings.clearHistoryPurgeIntent();
        if (!_session.isSessionCurrent(snap)) return;
      }
      generation = await backgroundReminderGateway.enableReminderHistorySession(
        accountHash: accountHash,
        sessionEpoch: epoch,
        expectedHistoryGeneration: generation,
      );
      if (!_session.isSessionCurrent(snap)) return;
      _reminderHistoryGeneration = generation;
      _reminderHistoryReady = true;
      syncNotifiersOnly();
    } on ReminderHistoryException catch (error) {
      if (!_session.isSessionCurrent(snap)) return;
      _reminderHistoryReady = false;
      _warningBuckets.addServiceWarning('提醒记录暂不可用：${error.message}');
      syncNotifiersOnly();
    } on Object catch (error) {
      if (!_session.isSessionCurrent(snap)) return;
      _reminderHistoryReady = false;
      _warningBuckets.addServiceWarning('提醒记录暂不可用：$error');
      syncNotifiersOnly();
    }
  }

  Future<String?> retireReminderHistoryBeforeLogout(
    String accountHash,
    int sessionEpoch,
  ) async {
    if (!reminderHistoryEnabled) return null;
    final startEpoch = _session.epoch;
    final currentGeneration = _reminderHistoryGeneration;
    if (!_session.nativeReminderAvailable) {
      await _persistHistoryPurgeIntent(
        requestEpoch: startEpoch,
        generation: currentGeneration,
      );
      return null;
    }
    final requestId = 'logout-${_clock().microsecondsSinceEpoch}-$startEpoch';
    try {
      final control = await backgroundReminderGateway.getReminderHistoryControl(
        accountHash: accountHash,
        sessionEpoch: sessionEpoch,
      );
      var generation = control.historyGeneration;
      if (control.purgePending && control.purgeToken != null) {
        final finished = await backgroundReminderGateway
            .finishReminderHistoryLogout(control.purgeToken!);
        generation = finished.historyGeneration;
      } else if (control.purgePending) {
        await deviceSettings.saveHistoryPurgeIntent(
          requestId: requestId,
          generation: generation,
        );
        return null;
      }
      final started = await backgroundReminderGateway
          .beginReminderHistoryLogout(
            expectedHistoryGeneration: generation,
            requestId: requestId,
            accountHash: accountHash,
            sessionEpoch: sessionEpoch,
          );
      await backgroundReminderGateway.finishReminderHistoryLogout(
        started.purgeToken,
      );
      if (_session.epoch != startEpoch || isDisposed) return null;
      _reminderHistoryReady = false;
      _reminderHistoryGeneration = 0;
      syncNotifiersOnly();
      return null;
    } on Object catch (error) {
      await _persistHistoryPurgeIntent(
        requestId: requestId,
        requestEpoch: startEpoch,
        generation: currentGeneration,
      );
      if (_session.epoch != startEpoch || isDisposed) return null;
      _reminderHistoryReady = false;
      final warning = '退出时提醒记录清理未确认：$error';
      _warningBuckets.addServiceWarning(warning);
      syncNotifiersOnly();
      return warning;
    }
  }

  Future<void> _persistHistoryPurgeIntent({
    String? requestId,
    int? requestEpoch,
    int? generation,
  }) async {
    try {
      final epoch = requestEpoch ?? _session.epoch;
      await deviceSettings.saveHistoryPurgeIntent(
        requestId:
            requestId ?? 'logout-${_clock().microsecondsSinceEpoch}-$epoch',
        generation: generation ?? _reminderHistoryGeneration,
      );
    } on Object {
      // The logout path already reports the unconfirmed native cleanup.
    }
  }

  // --- Post-mutation rescheduling & widget projection ---
  Future<bool> afterAssignmentsChanged({
    bool completeSync = false,
    bool detectNewAssignments = false,
    bool syncCompleted = false,
    bool allowSourceBaselineUpdate = true,
    String? syncFailure,
    DateTime? completedAt,
    bool updateAssignmentReminders = true,
    bool updateSummary = true,
    bool updateManual = true,
    bool updateWidget = true,
  }) async {
    final snap = _session.captureSnapshot();
    final republishOk =
        await (_hooks.republishCloudStateIfPending?.call() ??
            Future<bool>.value(true));
    if (!republishOk || !_session.isSessionCurrent(snap)) {
      return false;
    }
    if (updateAssignmentReminders) {
      await _hooks.prunePins?.call();
      if (!_session.isSessionCurrent(snap)) {
        return false;
      }
    }
    final settingsReady = !snap.authenticated || _reminderSettingsReady;
    final effectiveUpdateAssignmentReminders =
        updateAssignmentReminders && settingsReady;
    final effectiveUpdateManual = updateManual && settingsReady;
    final effectiveUpdateSummary =
        updateSummary && !_reminderSettingsRestoreFailed;
    var manualRescheduleSucceeded = false;
    final fullRefresh =
        effectiveUpdateAssignmentReminders &&
        effectiveUpdateSummary &&
        effectiveUpdateManual &&
        updateWidget;
    if (fullRefresh) {
      _warningBuckets.clearAll();
    } else {
      _warningBuckets.clearSelectedBuckets(
        deadline: effectiveUpdateAssignmentReminders,
        summary: effectiveUpdateSummary,
        manual: effectiveUpdateManual,
        widget: updateWidget,
      );
    }
    syncNotifiersOnly();
    // Restored app preferences can outlive excluded/nonportable credentials.
    // Do not publish their private content to lockscreen or widget before login.
    final scoped = snap.authenticated
        ? (_hooks.readCourseAssignments?.call() ?? const <Assignment>[])
        : <Assignment>[];
    if (_privacyCleanupPending && !_privacyIdentityUncertain) {
      try {
        await _retryPrivacyCleanup(snap);
      } on StaleSessionWriteException {
        return false;
      } on Object catch (error) {
        if (!_privacySessionCurrent(snap)) return false;
        _warningBuckets.addBucketWarning(
          ReminderWarningBucket.privacy,
          privacyCleanupMessage(error),
        );
        syncNotifiersOnly();
      }
      if (!_privacySessionCurrent(snap)) return false;
    }
    final effectiveCoursework = snap.authenticated
        ? (_hooks.readCourseworkState?.call() ??
              const LocalCourseworkState.empty())
        : const LocalCourseworkState.empty();
    notificationService.courseworkState = effectiveCoursework;
    notificationService.planAssignmentsById = snap.authenticated
        ? (_hooks.readDailyPlanAssignmentLookup?.call() ??
              const <String, Assignment>{})
        : const <String, Assignment>{};
    if (settingsReady) {
      notificationService.allowUrgentNightBreakthrough =
          snap.authenticated && _allowUrgentDeadlineNightBreakthrough;
      notificationService.activeDeadlineChannelId = snap.authenticated
          ? _deadlineChannelId
          : DeadlineChannelIds.assignmentV3;
    }
    if (!_privacyCleanupPending) {
      if (effectiveUpdateAssignmentReminders) {
        if (_session.nativeReminderAvailable && snap.authenticated) {
          final controlsApplied = await SyncTimingRecorder.measure(
            SyncTimingStage.remindersNative,
            reconcileBackgroundControls,
          );
          if (!_session.isSessionCurrent(snap)) return false;
          if (!controlsApplied) {
            // Fail closed: publishing a plan while showDetails/schedule settings
            // were not applied would activate the previous native settings.
            unawaited(
              _logRecorder.recordWarning(
                tag: 'reminder',
                code: 'deadline_schedule_failed',
                message: 'Background reminder controls were not applied',
              ),
            );
            _warningBuckets.addBucketWarning(
              ReminderWarningBucket.deadline,
              _backgroundWarning ?? '后台提醒设置未能应用，本次未更新提醒计划',
            );
            syncNotifiersOnly();
          } else {
            try {
              if (await _ensureLegacyAssignmentVerified(snap) &&
                  _session.isSessionCurrent(snap)) {
                await SyncTimingRecorder.measure(
                  SyncTimingStage.remindersNative,
                  () => _applyNativeReminderPlan(
                    snap: snap,
                    completeSync: completeSync,
                    detectNewAssignments: detectNewAssignments,
                    syncCompleted: syncCompleted,
                    allowSourceBaselineUpdate: allowSourceBaselineUpdate,
                    failure: syncFailure,
                    completedAt: completedAt,
                  ),
                );
              }
            } on Object catch (error, stack) {
              if (!_session.isSessionCurrent(snap)) return false;
              unawaited(
                _logRecorder.recordError(
                  tag: 'reminder',
                  code: 'deadline_schedule_failed',
                  message: 'Native deadline reminder scheduling failed',
                  stackTrace: stack,
                ),
              );
              _warningBuckets.addBucketWarning(
                ReminderWarningBucket.deadline,
                '后台作业提醒状态未能更新：$error',
              );
              syncNotifiersOnly();
            }
          }
        } else {
          try {
            await SyncTimingRecorder.measure(
              SyncTimingStage.remindersPlugin,
              () => notificationService.rescheduleAssignments(
                scoped,
                offsetsMinutes: _reminderOffsetsMinutes,
              ),
            );
          } on Object catch (_, stack) {
            if (!_session.isSessionCurrent(snap)) return false;
            unawaited(
              _logRecorder.recordError(
                tag: 'reminder',
                code: 'deadline_schedule_failed',
                message: 'Deadline reminder scheduling failed',
                stackTrace: stack,
              ),
            );
            _warningBuckets.addBucketWarning(
              ReminderWarningBucket.deadline,
              '提醒安排失败，请检查通知权限后重试',
            );
          }
          if (!_session.isSessionCurrent(snap)) return false;
          if (notificationService.lastWarning != null) {
            unawaited(
              _logRecorder.recordWarning(
                tag: 'reminder',
                code: 'deadline_schedule_failed',
                message: 'Deadline reminder scheduling returned warning',
              ),
            );
            _warningBuckets.addBucketWarning(
              ReminderWarningBucket.deadline,
              notificationService.lastWarning!,
            );
          }
          syncNotifiersOnly();
        }
      }
      if (!_session.isSessionCurrent(snap)) return false;
      if (manageBackgroundSchedule && effectiveUpdateSummary) {
        final personal = snap.authenticated
            ? (_hooks.readPersonalWorkspace?.call() ?? PersonalWorkspace())
            : PersonalWorkspace();
        final lastSyncAt = _hooks.readLastSyncAt?.call();
        try {
          await SyncTimingRecorder.measure(
            SyncTimingStage.remindersPlugin,
            () => notificationService.rescheduleSummary(
              scoped,
              personal,
              lastSyncAt,
            ),
          );
          if (!_session.isSessionCurrent(snap)) return false;
          if (notificationService.lastWarning != null) {
            unawaited(
              _logRecorder.recordWarning(
                tag: 'reminder',
                code: 'summary_schedule_failed',
                message: 'Summary reminder scheduling returned warning',
              ),
            );
            _warningBuckets.addBucketWarning(
              ReminderWarningBucket.summary,
              notificationService.lastWarning!,
            );
          }
        } on Object catch (error, stack) {
          if (!_session.isSessionCurrent(snap)) return false;
          unawaited(
            _logRecorder.recordError(
              tag: 'reminder',
              code: 'summary_schedule_failed',
              message: 'Summary reminder scheduling failed',
              stackTrace: stack,
            ),
          );
          final detail = notificationService.lastWarning ?? error.toString();
          _warningBuckets.addBucketWarning(
            ReminderWarningBucket.summary,
            snap.authenticated && personal.summaryEnabled
                ? '每日摘要未能更新：$detail'
                : '旧摘要未能清理：$detail',
          );
        }
        syncNotifiersOnly();
        if (!_session.isSessionCurrent(snap)) return false;
        await _recordPluginScheduleOutcomes(
          notificationService.lastScheduleOutcomes,
          snap: snap,
        );
        if (!_session.isSessionCurrent(snap)) return false;
      }
      if (manageBackgroundSchedule && effectiveUpdateManual) {
        final entries = snap.authenticated
            ? (_hooks.readNotebook?.call().entries ?? const <ManualEntry>[])
            : const <ManualEntry>[];
        try {
          await SyncTimingRecorder.measure(
            SyncTimingStage.remindersPlugin,
            () => notificationService.rescheduleManual(entries),
          );
          if (!_session.isSessionCurrent(snap)) return false;
          manualRescheduleSucceeded = !notificationService.lastScheduleOutcomes
              .any((item) => item.stage == 'scheduleFailed');
          if (notificationService.lastWarning != null) {
            unawaited(
              _logRecorder.recordWarning(
                tag: 'reminder',
                code: 'manual_schedule_failed',
                message: 'Personal reminder scheduling returned warning',
              ),
            );
            _warningBuckets.addBucketWarning(
              ReminderWarningBucket.manual,
              '个人日程：${notificationService.lastWarning!}',
            );
          }
        } on Object catch (error, stack) {
          if (!_session.isSessionCurrent(snap)) return false;
          unawaited(
            _logRecorder.recordError(
              tag: 'reminder',
              code: 'manual_schedule_failed',
              message: 'Personal reminder scheduling failed',
              stackTrace: stack,
            ),
          );
          manualRescheduleSucceeded = false;
          final detail = notificationService.lastWarning ?? error.toString();
          _warningBuckets.addBucketWarning(
            ReminderWarningBucket.manual,
            '个人日程提醒未能更新或清理：$detail',
          );
        }
        syncNotifiersOnly();
        if (!_session.isSessionCurrent(snap)) return false;
        await _recordPluginScheduleOutcomes(
          notificationService.lastScheduleOutcomes,
          snap: snap,
        );
      }
    }
    if (!_session.isSessionCurrent(snap) || !updateWidget) {
      syncNotifiersOnly();
      return manualRescheduleSucceeded;
    }
    final now = _clock();
    final currentDisplay =
        _hooks.readDisplayPreferences?.call() ?? const DisplayPreferences();
    final activeCatalog = snap.authenticated
        ? _hooks.readTermCatalog?.call()
        : null;
    final widgetItems = currentDisplay.forWidget(
      scoped,
      now,
      coursework: effectiveCoursework,
    );
    if (manageBackgroundSchedule) {
      try {
        await SyncTimingRecorder.measure(
          SyncTimingStage.widgetAndChanges,
          () => _session.runSerializedSideEffect(snap, () async {
            widgetSnapshotService.clock = _clock;
            widgetSnapshotService.courseworkState = effectiveCoursework;
            widgetSnapshotService.termCatalog = activeCatalog;
            await widgetSnapshotService.saveAssignmentsForContext(
              widgetItems,
              authenticated: snap.authenticated,
              range: currentDisplay.widgetRange,
            );
            if (_widgetThemeSyncPending && !isDisposed) {
              try {
                final latestDisplay =
                    _hooks.readDisplayPreferences?.call() ?? currentDisplay;
                await widgetSnapshotService.syncThemeMode(
                  latestDisplay.themeMode,
                );
                _widgetThemeSyncPending = false;
              } on MissingPluginException {
                _widgetThemeSyncPending = false;
              }
            }
          }),
        );
      } on StaleSessionWriteException {
        syncNotifiersOnly();
        return manualRescheduleSucceeded;
      } on Object {
        if (snap.generation == _session.epoch && !isDisposed) {
          _warningBuckets.addBucketWarning(
            ReminderWarningBucket.widget,
            '作业已保存在本机，小组件更新失败，请稍后刷新',
          );
        }
      }
    } else if (snap.authenticated && !_privacyCleanupPending) {
      try {
        await SyncTimingRecorder.measure(
          SyncTimingStage.widgetAndChanges,
          () => _session.runSerializedSideEffect(snap, () {
            widgetSnapshotService.clock = _clock;
            widgetSnapshotService.courseworkState = effectiveCoursework;
            widgetSnapshotService.termCatalog = activeCatalog;
            return widgetSnapshotService.saveAssignmentsForContext(
              widgetItems,
              authenticated: true,
              range: currentDisplay.widgetRange,
            );
          }),
        );
      } on StaleSessionWriteException {
        syncNotifiersOnly();
        return manualRescheduleSucceeded;
      } on Object catch (error) {
        debugPrint('[WidgetSnapshot] background_refresh_skipped: $error');
      }
    }
    syncNotifiersOnly();
    return manualRescheduleSucceeded;
  }

  Future<void> markReminderMutationPending() async {
    final accountHash = _session.accountHash;
    if (!_session.nativeReminderAvailable ||
        !_session.isAuthenticated ||
        accountHash == null) {
      return;
    }
    await backgroundReminderGateway.markPendingUpdate(
      accountHash: accountHash,
      sessionEpoch: _session.nativeSessionEpoch,
    );
  }

  Future<void> _recordPluginScheduleOutcomes(
    List<ReminderScheduleOutcome> outcomes, {
    SessionSnapshot? snap,
  }) async {
    if (!_session.nativeReminderAvailable ||
        !_reminderHistoryReady ||
        outcomes.isEmpty) {
      return;
    }
    final captured = snap ?? _session.captureSnapshot();
    final accountHash = captured.accountHash;
    final epoch = captured.sessionEpoch;
    if (accountHash == null || epoch <= 0) return;
    try {
      final context = await backgroundReminderGateway
          .acquireReminderObservationContext(
            accountHash: accountHash,
            sessionEpoch: epoch,
          );
      if (!_session.isSessionCurrent(captured)) return;
      final result = await backgroundReminderGateway
          .recordReminderScheduleOutcome(context: context, outcomes: outcomes);
      if (!_session.isSessionCurrent(captured)) return;
      if (result.warning != null) {
        _warningBuckets.addServiceWarning(result.warning!);
        syncNotifiersOnly();
      }
    } on ReminderHistoryException catch (error) {
      if (!_session.isSessionCurrent(captured)) return;
      _warningBuckets.addServiceWarning('提醒记录未能写入：${error.message}');
      syncNotifiersOnly();
    } on Object catch (error) {
      if (!_session.isSessionCurrent(captured)) return;
      _warningBuckets.addServiceWarning('提醒记录未能写入：$error');
      syncNotifiersOnly();
    }
  }

  Future<void> recordManualCancellationOutcomes(
    StudyNotebook previous,
    StudyNotebook current, {
    required bool rescheduleSucceeded,
  }) async {
    if (!_session.nativeReminderAvailable ||
        !_reminderHistoryReady ||
        !_session.isAuthenticated) {
      return;
    }
    final outcomes =
        AssignmentReminderCoordinator.buildManualCancellationOutcomes(
          previous: previous,
          current: current,
          rescheduleSucceeded: rescheduleSucceeded,
          now: _clock(),
        );
    await _recordPluginScheduleOutcomes(outcomes);
  }

  // --- History reads, subject inspection & explanation ---
  ReminderObservationContext _historyReadContext() {
    final accountHash = _session.accountHash;
    if (!_session.nativeReminderAvailable ||
        !_reminderHistoryReady ||
        accountHash == null ||
        _session.nativeSessionEpoch <= 0 ||
        _reminderHistoryGeneration <= 0) {
      throw const ReminderHistoryException('history_unavailable', '提醒记录当前不可用');
    }
    return ReminderObservationContext(
      accountHash: accountHash,
      sessionEpoch: _session.nativeSessionEpoch,
      historyGeneration: _reminderHistoryGeneration,
      operationSequence: 0,
    );
  }

  Future<ReminderHistoryPage> loadReminderHistory({
    int? snapshotMaxId,
    int? beforeId,
    String? category,
    List<ReminderSubjectRef> subjectRefs = const <ReminderSubjectRef>[],
  }) => backgroundReminderGateway.listReminderHistory(
    context: _historyReadContext(),
    snapshotMaxId: snapshotMaxId,
    beforeId: beforeId,
    category: category,
    subjectRefs: subjectRefs,
  );

  Future<ReminderSubjectEvidence> inspectReminderSubjects(
    List<ReminderSubjectRef> refs,
  ) async {
    final context = _historyReadContext();
    if (refs.length <= 50) {
      return backgroundReminderGateway.inspectReminderSubjects(
        context: context,
        subjectRefs: refs,
      );
    }
    final nativeEvents = <ReminderNativeSubjectEvidence>[];
    final pluginEvidence = <ReminderPluginSubjectEvidence>[];
    final warnings = <String>[];
    var checkedAt = _clock();
    var generation = context.historyGeneration;
    for (var start = 0; start < refs.length; start += 50) {
      final end = (start + 50).clamp(0, refs.length);
      final page = await backgroundReminderGateway.inspectReminderSubjects(
        context: context,
        subjectRefs: refs.sublist(start, end),
      );
      checkedAt = page.checkedAt;
      generation = page.historyGeneration;
      nativeEvents.addAll(page.nativeEvents);
      pluginEvidence.addAll(page.pluginEvidence);
      warnings.addAll(page.queryWarnings);
    }
    return ReminderSubjectEvidence(
      checkedAt: checkedAt,
      nativeEvents: nativeEvents,
      pluginEvidence: pluginEvidence,
      queryWarnings: warnings,
      historyGeneration: generation,
    );
  }

  Future<ReminderExplanation> explainReminder({
    required String kind,
    required String id,
  }) => AssignmentReminderCoordinator.explainReminder(
    kind: kind,
    id: id,
    now: _clock(),
    authenticated: _session.isAuthenticated,
    nativeReminderAvailable: _session.nativeReminderAvailable,
    accountHash: _session.accountHash,
    nativeSessionEpoch: _session.nativeSessionEpoch,
    personal: _hooks.readPersonalWorkspace?.call() ?? PersonalWorkspace(),
    notebook: _hooks.readNotebook?.call() ?? StudyNotebook(),
    lastSyncAt: _hooks.readLastSyncAt?.call(),
    courseAssignments:
        _hooks.readCourseAssignments?.call() ?? const <Assignment>[],
    hiddenAssignmentIds:
        _hooks.readEffectiveHiddenAssignmentIds?.call() ?? const <String>{},
    unfollowedCourseKeys:
        _hooks.readUnfollowedCourseKeys?.call() ?? const <String>{},
    reminderOffsetsMinutes: _reminderOffsetsMinutes,
    newAssignmentReminderEnabled:
        _backgroundCheckSettings.newAssignmentReminderEnabled,
    courseworkState:
        _hooks.readCourseworkState?.call() ??
        const LocalCourseworkState.empty(),
    allowUrgentNightBreakthrough: _allowUrgentDeadlineNightBreakthrough,
    courseworkGroupFor: _hooks.courseworkGroupFor ?? ((_) => null),
    findAssignment: _hooks.findAssignment ?? ((_) => null),
    inspectHealth: notificationService.inspectHealth,
    readScheduleEvidence: notificationService.readScheduleEvidence,
    inspectSubjects: _hooks.inspectReminderSubjects ?? inspectReminderSubjects,
    loadPlanState: (accountHash, sessionEpoch) => backgroundReminderGateway
        .loadPlanState(accountHash: accountHash, sessionEpoch: sessionEpoch),
  );

  Future<void> retryReminderRecovery() {
    final snap = _session.captureSnapshot();
    return _runReminderOperation(snap, () async {
      if (isDisposed || snap.generation != _session.epoch) return;
      await notificationService.recoverPendingSchedules();
      if (isDisposed || snap.generation != _session.epoch) return;
      await afterAssignmentsChanged();
    });
  }

  // --- Legacy channel migration & verification ---
  Future<bool> maybeMigrateLegacyAssignmentSchedules() async {
    return await _ensureLegacyAssignmentVerified(_session.captureSnapshot());
  }

  Future<void> maybeMigrateLegacyManualSchedules({
    bool? legacyAssignmentVerified,
  }) async {
    if (!_session.isAuthenticated ||
        !_reminderSettingsReady ||
        !manageBackgroundSchedule ||
        _privacyCleanupPending ||
        isDisposed) {
      return;
    }
    final snap = _session.captureSnapshot();
    notificationService.allowUrgentNightBreakthrough =
        _allowUrgentDeadlineNightBreakthrough;
    notificationService.courseworkState =
        _hooks.readCourseworkState?.call() ??
        const LocalCourseworkState.empty();
    try {
      await notificationService.migrateLegacyManualChannelIfNeeded(
        _hooks.readNotebook?.call().entries ?? const <ManualEntry>[],
      );
    } on Object catch (error) {
      if (!_session.isSessionCurrent(snap)) return;
      _warningBuckets.addBucketWarning(
        ReminderWarningBucket.manual,
        '个人日程提醒渠道迁移未完成：$error',
      );
      syncNotifiersOnly();
    }
    if (!_session.isSessionCurrent(snap)) return;
    try {
      await notificationService.migrateLegacySummaryChannelIfNeeded(
        _hooks.readCourseAssignments?.call() ?? const <Assignment>[],
        _hooks.readPersonalWorkspace?.call() ?? PersonalWorkspace(),
        _hooks.readLastSyncAt?.call(),
      );
    } on Object catch (error) {
      if (!_session.isSessionCurrent(snap)) return;
      _warningBuckets.addBucketWarning(
        ReminderWarningBucket.summary,
        '每日摘要提醒渠道迁移未完成：$error',
      );
      syncNotifiersOnly();
    }
    if (!_session.isSessionCurrent(snap)) return;
    var canRetireLegacyDeadline =
        _deadlineChannelId == DeadlineChannelIds.assignmentV3;
    if (canRetireLegacyDeadline && _session.nativeReminderAvailable) {
      if (legacyAssignmentVerified != null) {
        canRetireLegacyDeadline = legacyAssignmentVerified;
      } else {
        try {
          canRetireLegacyDeadline = await notificationService
              .isLegacyAssignmentMigrationComplete();
        } on Object {
          canRetireLegacyDeadline = false;
        }
      }
    }
    if (!_session.isSessionCurrent(snap)) return;
    var deadlineRescheduledForV3 = false;
    try {
      await notificationService.retireLegacyUpdatesAndDeadlineChannelsIfNeeded(
        retireDeadlineV1: canRetireLegacyDeadline,
        beforeRetireDeadlineV1: !_session.nativeReminderAvailable
            ? () async {
                if (!_session.isSessionCurrent(snap)) return false;
                deadlineRescheduledForV3 = true;
                await notificationService.rescheduleAssignments(
                  _hooks.readCourseAssignments?.call() ?? const <Assignment>[],
                  offsetsMinutes: _reminderOffsetsMinutes,
                );
                if (!_session.isSessionCurrent(snap)) return false;
                if (notificationService.lastDeadlineScheduleFailed) {
                  unawaited(
                    _logRecorder.recordWarning(
                      tag: 'reminder',
                      code: 'deadline_schedule_failed',
                      message:
                          'Legacy channel upgrade deadline reschedule incomplete',
                    ),
                  );
                  final reason = notificationService.lastWarning ?? '截止提醒重排未完成';
                  _warningBuckets.addBucketWarning(
                    ReminderWarningBucket.deadline,
                    '截止提醒渠道升级重排未完成：$reason',
                  );
                  syncNotifiersOnly();
                  return false;
                }
                return true;
              }
            : null,
      );
    } on Object catch (error, stack) {
      if (!_session.isSessionCurrent(snap)) return;
      if (deadlineRescheduledForV3) {
        unawaited(
          _logRecorder.recordError(
            tag: 'reminder',
            code: 'deadline_schedule_failed',
            message: 'Legacy channel upgrade deadline reschedule failed',
            stackTrace: stack,
          ),
        );
        _warningBuckets.addBucketWarning(
          ReminderWarningBucket.deadline,
          '截止提醒渠道升级重排未完成：$error',
        );
        syncNotifiersOnly();
      }
      // Best-effort legacy v1/v2 channel cleanup.
    }
    if (!_session.isSessionCurrent(snap)) return;
    if (_migratedDeadlineChannelToV3ThisRestore &&
        !_session.nativeReminderAvailable) {
      _migratedDeadlineChannelToV3ThisRestore = false;
      if (!deadlineRescheduledForV3) {
        try {
          await notificationService.rescheduleAssignments(
            _hooks.readCourseAssignments?.call() ?? const <Assignment>[],
            offsetsMinutes: _reminderOffsetsMinutes,
          );
          if (!_session.isSessionCurrent(snap)) return;
          if (notificationService.lastWarning != null) {
            unawaited(
              _logRecorder.recordWarning(
                tag: 'reminder',
                code: 'deadline_schedule_failed',
                message: 'Legacy channel upgrade deadline reschedule warning',
              ),
            );
          }
        } on Object catch (error, stack) {
          if (!_session.isSessionCurrent(snap)) return;
          unawaited(
            _logRecorder.recordError(
              tag: 'reminder',
              code: 'deadline_schedule_failed',
              message: 'Legacy channel upgrade deadline reschedule failed',
              stackTrace: stack,
            ),
          );
          _warningBuckets.addBucketWarning(
            ReminderWarningBucket.deadline,
            '截止提醒渠道升级重排未完成：$error',
          );
          syncNotifiersOnly();
        }
      }
    }
  }

  /// The native migration revision is the only activation fact. The Flutter
  /// boolean is mirrored for diagnostics/tests but never authorizes delivery.
  Future<bool> _ensureLegacyAssignmentVerified(SessionSnapshot snap) async {
    if (!_session.nativeReminderAvailable) return true;
    try {
      if (await notificationService.isLegacyAssignmentMigrationComplete()) {
        if (!_session.isSessionCurrent(snap)) return false;
        await _mirrorLegacyCleanupMarker(snap);
        return _session.isSessionCurrent(snap);
      }
      if (!_session.isSessionCurrent(snap)) return false;
      await notificationService.removeLegacyAssignmentSchedules();
      if (!_session.isSessionCurrent(snap)) return false;
      if (!await notificationService.isLegacyAssignmentMigrationComplete()) {
        if (!_session.isSessionCurrent(snap)) return false;
        unawaited(
          _logRecorder.recordWarning(
            tag: 'reminder',
            code: 'deadline_schedule_failed',
            message:
                'Legacy assignment migration verification remained incomplete',
          ),
        );
        _warningBuckets.addServiceWarning('旧作业提醒迁移未完成，已暂缓原生提醒计划');
        syncNotifiersOnly();
        return false;
      }
      if (!_session.isSessionCurrent(snap)) return false;
      await _mirrorLegacyCleanupMarker(snap);
      return _session.isSessionCurrent(snap);
    } on Object catch (error, stack) {
      if (!_session.isSessionCurrent(snap)) return false;
      unawaited(
        _logRecorder.recordError(
          tag: 'reminder',
          code: 'deadline_schedule_failed',
          message: 'Legacy assignment migration verification failed',
          stackTrace: stack,
        ),
      );
      _warningBuckets.addServiceWarning('旧作业提醒迁移尚未完成：$error');
      syncNotifiersOnly();
      return false;
    }
  }

  Future<void> _mirrorLegacyCleanupMarker(SessionSnapshot snap) async {
    final saved = await deviceSettings.markLegacyScheduleCleanupDone();
    if (!saved && _session.isSessionCurrent(snap)) {
      _warningBuckets.addServiceWarning('旧作业提醒已清理，但本机完成标记未能保存；不影响原生迁移状态');
      syncNotifiersOnly();
    }
  }

  Future<void> _applyNativeReminderPlan({
    required SessionSnapshot snap,
    required bool completeSync,
    required bool detectNewAssignments,
    required bool syncCompleted,
    bool allowSourceBaselineUpdate = true,
    String? failure,
    DateTime? completedAt,
  }) async {
    final accountHash = snap.accountHash;
    if (!snap.authenticated || accountHash == null) return;
    final sessionEpoch = snap.sessionEpoch;
    final state = await backgroundReminderGateway.loadPlanState(
      accountHash: accountHash,
      sessionEpoch: sessionEpoch,
    );
    if (!_session.isSessionCurrent(snap)) return;
    final now = completedAt ?? _clock();
    final allAssignments =
        _hooks.readAllAccountAssignments?.call() ??
        _hooks.readCourseAssignments?.call() ??
        const <Assignment>[];
    final sourceResults =
        _hooks.readCompletedSyncSourceResults?.call() ??
        const <SyncSourceResult>[];
    final plan = AssignmentReminderPlanner.planAfterSync(
      accountHash: accountHash,
      sessionEpoch: sessionEpoch,
      assignments: allAssignments,
      hiddenAssignmentIds:
          _hooks.readEffectiveHiddenAssignmentIds?.call() ?? const <String>{},
      unfollowedCourseKeys:
          _hooks.readUnfollowedCourseKeys?.call() ?? const <String>{},
      knownAssignmentIds: state.knownAssignmentIds,
      sentNewAssignmentIds: state.sentNewAssignmentIds,
      baselineCompleted: state.baselineCompleted,
      baselinedSources: state.baselinedSources,
      completedSourceKeys: (syncCompleted && allowSourceBaselineUpdate)
          ? <String>{
              for (final source in sourceResults)
                if (source.phase == SyncSourcePhase.success) source.source,
            }
          : const <String>{},
      completeSync: completeSync,
      detectNewAssignments: detectNewAssignments,
      newAssignmentReminderEnabled:
          _backgroundCheckSettings.newAssignmentReminderEnabled,
      reminderOffsetsMinutes: _reminderOffsetsMinutes,
      now: now,
      courseworkState:
          _hooks.readCourseworkState?.call() ??
          const LocalCourseworkState.empty(),
      archivedCourseKeys: _archivedReminderCourseKeys(),
      allowUrgentNightBreakthrough: _allowUrgentDeadlineNightBreakthrough,
    );
    final result = await backgroundReminderGateway.applyPlan(
      accountHash: accountHash,
      sessionEpoch: sessionEpoch,
      plan: plan,
      completedAt: now,
      failure: failure,
      syncCompleted: syncCompleted,
      expectedMutationVersion: state.mutationVersion,
    );
    if (!_session.isSessionCurrent(snap)) return;
    _backgroundWarning = result.warning;
    if (result.warning != null) {
      unawaited(
        _logRecorder.recordWarning(
          tag: 'reminder',
          code: 'deadline_schedule_failed',
          message: 'Native reminder plan returned warning',
        ),
      );
      _warningBuckets.addServiceWarning(result.warning!);
    }
    syncNotifiersOnly();
  }

  DateTime? _nextBackgroundTarget(DateTime now) {
    if (_hooks.nextBackgroundTarget != null) {
      return _hooks.nextBackgroundTarget!(now);
    }
    if (!_backgroundCheckSettings.enabled) return null;
    return DaytimeCheckPolicy.nextTarget(
      localNow: now,
      lastAttemptAt: null,
      intervalMinutes: _backgroundCheckSettings.intervalMinutes,
    );
  }

  Set<String> _archivedReminderCourseKeys() {
    final catalog = _hooks.readTermCatalog?.call();
    if (catalog == null) return const <String>{};
    return <String>{
      for (final entry in catalog.entries)
        if (entry.state == CourseCatalogState.archived || entry.isBlocked)
          entry.courseKey,
    };
  }

  /// Applies settings/schedule to the native side. Returns `false` only when a
  /// control write was not confirmed, so callers can refuse to activate a plan
  /// under stale settings. Health is diagnostic and never blocks that result.
  Future<bool> reconcileBackgroundControls({DateTime? now}) async {
    if (!_session.nativeReminderAvailable) return true;
    final snap = _session.captureSnapshot();
    if (snap.authenticated && !_reminderSettingsReady) {
      return false;
    }
    final current = now ?? _clock();
    final accountHash = snap.accountHash;
    try {
      if (snap.authenticated && accountHash != null) {
        await backgroundReminderGateway.updateSettings(
          accountHash,
          snap.sessionEpoch,
          _backgroundCheckSettings,
          showDetails: notificationService.showDetails,
          reconcileSchedules: manageBackgroundSchedule,
          allowUrgentNightBreakthrough: _allowUrgentDeadlineNightBreakthrough,
          deadlineChannelId: _deadlineChannelId,
        );
        if (!_session.isSessionCurrent(snap)) return false;
      }
      if (manageBackgroundSchedule) {
        await backgroundReminderGateway.reconcileDaytimeSchedule(
          targetAt: snap.authenticated ? _nextBackgroundTarget(current) : null,
          enabled: snap.authenticated && _backgroundCheckSettings.enabled,
          intervalMinutes: _backgroundCheckSettings.intervalMinutes,
        );
        if (!_session.isSessionCurrent(snap)) return false;
      }
    } on Object catch (error) {
      if (_session.isSessionCurrent(snap)) {
        _backgroundWarning =
            '后台提醒设置未确认：${error.toString().replaceFirst('PlatformException', '后台提醒')}';
        syncNotifiersOnly();
      }
      return false;
    }
    try {
      if (accountHash != null) {
        final health = await backgroundReminderGateway.inspectHealth(
          accountHash: accountHash,
          sessionEpoch: snap.sessionEpoch,
        );
        if (_session.isSessionCurrent(snap)) {
          _backgroundWarning = health.lastFailure;
          syncNotifiersOnly();
        }
      }
    } on Object catch (error) {
      if (_session.isSessionCurrent(snap)) {
        _backgroundWarning = '后台提醒体检读取失败：$error';
        syncNotifiersOnly();
      }
    }
    return true;
  }

  // --- Notification privacy barrier ---
  Future<void> cancelPrivateNotifications() async {
    final snap = _session.captureSnapshot();
    bool isCurrent() => _privacySessionCurrent(snap);
    try {
      if (manageBackgroundSchedule) {
        await notificationService.cancelPrivateSchedules();
        if (!isCurrent()) return;
      }
      // The lifecycle caller may have switched the native identity before it
      // commits the Dart account. Only act on its captured native identity.
      if (_session.nativeReminderAvailable &&
          snap.accountHash != null &&
          snap.sessionEpoch > 0) {
        await backgroundReminderGateway.cancelAssignmentDeliveryKeepEvents(
          snap.accountHash!,
          activeHash: snap.accountHash,
          activeEpoch: snap.sessionEpoch,
          clearOldAccount: false,
        );
      }
    } on Object catch (error) {
      if (!isCurrent()) return;
      _privacyCleanupPending = true;
      syncNotifiersOnly();
      await deviceSettings.setPrivacyCleanupPending(true, isCurrent: isCurrent);
      throw StateError(privacyCleanupMessage(error));
    }
  }

  bool _privacySessionCurrent(SessionSnapshot snap) =>
      !isDisposed &&
      _session.isSessionCurrent(snap) &&
      _session.accountHash == snap.accountHash &&
      _session.nativeSessionEpoch == snap.sessionEpoch;

  Future<void> _requirePrivacySession(SessionSnapshot snap) async {
    final current = await _session.scopedWriteGateFor(
      snap,
      domainPredicate: () => _privacySessionCurrent(snap),
    )();
    if (!current) {
      throw StaleSessionWriteException('账号会话已变化，旧隐私清理已停止');
    }
  }

  Future<void> _cancelLocalPrivacyDelivery(
    SessionSnapshot snap, {
    required bool hideCampus,
    bool identityKnown = true,
  }) async {
    Future<void> checkCurrent() async {
      if (!_privacySessionCurrent(snap)) {
        throw StaleSessionWriteException('账号会话已变化，旧隐私清理已停止');
      }
      if (identityKnown) await _requirePrivacySession(snap);
    }

    if (hideCampus) {
      final cancelCampus = cancelCampusDetails;
      if (cancelCampus == null) {
        throw StateError('校园通知清理能力未确认');
      }
      await cancelCampus();
      await checkCurrent();
      _campusPrivacyCleanupRevision++;
      syncNotifiersOnly();
    }
    await notificationService.cancelPrivateSchedules();
    await checkCurrent();
  }

  Future<void> _retryPrivacyCleanup(
    SessionSnapshot snap, {
    bool explicitHide = false,
  }) async {
    bool isCurrent() => _privacySessionCurrent(snap);
    final activeHash = snap.accountHash;
    // A later read can revoke a known anonymous target. Only a fresh restore
    // or this controller's own logout can authorize a new one.
    final knownAnonymousTargets = activeHash == null
        ? _pendingNativeCleanupAccounts.toSet()
        : null;
    await _requirePrivacySession(snap);
    final initial = await deviceSettings.loadPrivacyState(reload: true);
    if (!isCurrent()) return;
    final nativeAvailable = _session.nativeReminderAvailable;
    final persistedTargets = initial.pendingNativeCleanupAccounts;
    final oldTargets = knownAnonymousTargets == null
        ? persistedTargets
        : persistedTargets.intersection(knownAnonymousTargets);
    if (knownAnonymousTargets != null) {
      _pendingNativeCleanupAccounts.retainAll(persistedTargets);
    }
    final clearedTargets = <String>{};
    if (manageBackgroundSchedule) {
      _privacyCleanupPending = true;
      syncNotifiersOnly();
      await deviceSettings.setPrivacyCleanupPending(true, isCurrent: isCurrent);
    }
    await _requirePrivacySession(snap);
    try {
      if (manageBackgroundSchedule) {
        await _cancelLocalPrivacyDelivery(
          snap,
          hideCampus: explicitHide || !initial.showDetails,
        );
      }
      if (!nativeAvailable &&
          (oldTargets.isNotEmpty ||
              (nativeReminderDeliveryEnabled && manageBackgroundSchedule))) {
        throw StateError('原生提醒通道不可用，提醒清理状态未确认');
      }
      if (nativeAvailable &&
          snap.authenticated &&
          (activeHash == null || snap.sessionEpoch <= 0)) {
        throw StateError('原生提醒身份未确认');
      }
      if (manageBackgroundSchedule &&
          nativeAvailable &&
          activeHash != null &&
          (explicitHide ||
              !initial.showDetails ||
              !oldTargets.contains(activeHash))) {
        await backgroundReminderGateway.cancelAssignmentDeliveryKeepEvents(
          activeHash,
          activeHash: activeHash,
          activeEpoch: snap.sessionEpoch,
          clearOldAccount: false,
        );
        await _requirePrivacySession(snap);
      }
      for (final target in oldTargets) {
        if (target == activeHash) continue;
        await backgroundReminderGateway.cancelAssignmentDeliveryKeepEvents(
          target,
          activeHash: activeHash,
          activeEpoch: snap.sessionEpoch,
          clearOldAccount: true,
        );
        await _requirePrivacySession(snap);
        clearedTargets.add(target);
      }
      if (manageBackgroundSchedule && nativeAvailable && activeHash == null) {
        await backgroundReminderGateway.verifyAnonymousReminderPrivacy();
        await _requirePrivacySession(snap);
      }
    } on StaleSessionWriteException {
      rethrow;
    } on Object {
      await _requirePrivacySession(snap);
      if (clearedTargets.isNotEmpty) {
        await _finishPrivacyCleanup(
          snap,
          clearedTargets: clearedTargets,
          complete: false,
          publishDetails: !explicitHide,
        );
      }
      rethrow;
    }
    if (manageBackgroundSchedule || clearedTargets.isNotEmpty) {
      await _finishPrivacyCleanup(
        snap,
        clearedTargets: clearedTargets,
        complete: manageBackgroundSchedule && !explicitHide,
        requireEmptyTargets: manageBackgroundSchedule,
        publishDetails: !explicitHide,
      );
    }
  }

  Future<void> _finishPrivacyCleanup(
    SessionSnapshot snap, {
    required Set<String> clearedTargets,
    bool complete = true,
    bool requireEmptyTargets = true,
    bool publishDetails = true,
  }) async {
    bool isCurrent() => _privacySessionCurrent(snap);
    await _session.runSerializedSideEffect(snap, () async {
      final latest = await deviceSettings.loadPrivacyState();
      await _requirePrivacySession(snap);
      final remaining = latest.pendingNativeCleanupAccounts.difference(
        clearedTargets,
      );
      if (remaining.length != latest.pendingNativeCleanupAccounts.length) {
        await deviceSettings.savePendingNativeCleanupAccounts(
          remaining,
          isCurrent: isCurrent,
        );
        await _requirePrivacySession(snap);
      }
      if (remaining.isEmpty && complete) {
        if (!latest.showDetails) {
          await deviceSettings.markPrivacyVerifiedHiddenIfDetailsDisabled(
            isCurrent: isCurrent,
          );
          await _requirePrivacySession(snap);
        }
        await deviceSettings.setPrivacyCleanupPending(
          false,
          isCurrent: isCurrent,
        );
      }
      final persisted = await deviceSettings.loadPrivacyState();
      if (!isCurrent()) return;
      _publishPrivacyState(persisted, publishDetails: publishDetails);
      if (requireEmptyTargets && remaining.isNotEmpty) {
        throw StateError('旧账号原生提醒清理状态未确认');
      }
    });
  }

  void _publishPrivacyState(
    NotificationPrivacyFenceState privacy, {
    bool publishDetails = true,
  }) {
    if (publishDetails) notificationService.showDetails = privacy.showDetails;
    final persistedTargets = privacy.pendingNativeCleanupAccounts;
    if (_session.accountHash == null) {
      _pendingNativeCleanupAccounts.retainAll(persistedTargets);
    } else {
      _pendingNativeCleanupAccounts
        ..clear()
        ..addAll(persistedTargets);
    }
    _privacyCleanupPending =
        privacy.privacyCleanupPending || persistedTargets.isNotEmpty;
    syncNotifiersOnly();
  }

  String privacyCleanupMessage(Object error) =>
      notificationService.lastWarning ??
      error
          .toString()
          .replaceFirst('Bad state: ', '')
          .replaceFirst('旧账号私人通知未能完整清理：', '');

  // --- Shared serial operation runner & view publication ---
  Future<void> _runReminderOperation(
    SessionSnapshot? sessionSnapshot,
    Future<void> Function() action,
  ) => _operationQueue.run(
    action,
    isDisposed: () => isDisposed,
    onStart: () {
      clearError();
      _hooks.onQueuedOperationStart?.call();
      _publish();
    },
    onError: (error, _) async {
      if (error is LoginInterruptedException ||
          error is StaleSessionWriteException) {
        return;
      }
      if (sessionSnapshot != null &&
          (sessionSnapshot.generation != _session.epoch ||
              sessionSnapshot.account != _session.account ||
              isDisposed)) {
        return;
      }
      if (error is _ReminderDomainFailure) {
        setError(error.error);
        return;
      }
      setError(ReminderError.fromException(error));
    },
    onFinally: () {
      _hooks.onQueuedOperationFinally?.call();
      if (!isDisposed) _publish();
    },
  );

  void _onSessionContextChanged() {
    if (_disposed) return;
    final ctx = _session.contextListenable.value;
    final identityChanged =
        ctx.epoch != _lastObservedEpoch ||
        ctx.accountHash != _lastObservedAccountHash;
    _lastObservedEpoch = ctx.epoch;
    _lastObservedAccountHash = ctx.accountHash;
    if (identityChanged && _error != null) {
      _error = null;
      _hooks.onReminderErrorUpdated?.call(null);
    }
    syncNotifiersOnly();
  }

  ReminderSettingsView _buildSettingsView() => ReminderSettingsView(
    reminderOffsetsMinutes: _reminderOffsetsMinutes,
    allowUrgentDeadlineNightBreakthrough: _allowUrgentDeadlineNightBreakthrough,
    activeDeadlineChannelId: _deadlineChannelId,
    backgroundCheckSettings: _backgroundCheckSettings,
    notificationDetails: notificationService.showDetails,
    notificationPrivacyPending: _privacyCleanupPending,
    campusPrivacyCleanupRevision: _campusPrivacyCleanupRevision,
    nextBackgroundCheckAt: nextBackgroundCheckAt,
    error: _error,
  );

  ReminderHealthView _buildHealthView() => ReminderHealthView(
    backgroundWarning: _backgroundWarning,
    serviceWarnings: _warningBuckets.serviceWarnings,
    manualSaveWarnings: _warningBuckets.manualSaveWarnings,
    hasAnyWarningBuckets: _warningBuckets.isNotEmpty,
    reminderHistoryReady: _reminderHistoryReady,
    reminderHistoryGeneration: _reminderHistoryGeneration,
    notificationPrivacyPending: _privacyCleanupPending,
  );

  void syncNotifiersOnly() {
    if (_disposed) return;
    _settingsNotifier.value = _buildSettingsView();
    _healthNotifier.value = _buildHealthView();
  }

  void _publish() {
    if (isDisposed) return;
    syncNotifiersOnly();
    super.notifyListeners();
    _hooks.onPublish?.call();
  }

  void markDisposing() {
    _disposed = true;
  }

  @override
  void dispose() {
    _disposed = true;
    if (!_session.isDisposed) {
      _session.contextListenable.removeListener(_onSessionContextChanged);
    }
    _settingsNotifier.dispose();
    _healthNotifier.dispose();
    if (_ownsOperationQueue) {
      _operationQueue.dispose();
    }
    super.dispose();
  }
}

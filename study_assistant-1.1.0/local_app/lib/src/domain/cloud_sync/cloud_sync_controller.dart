// 待办与设置端到端加密云同步领域控制器。
//
// 调用方必须遵守的不变量：
// 1. 按 `_cloudRevision` 独立修订号守卫：暂停或重置云同步时先自增 `_cloudRevision` 作废更早的
//    在途同步，同时放行本次新 `revision` 的禁用/暂停态落盘，避免自我阻塞。
// 2. 账号代次与延迟发布：所有密文拉取、恢复与推送提交前必须校验 `SessionReadPort.isSessionCurrent`；
//    若在账号切换/恢复窗口内落盘，通过 `PendingCloudPublication` 延后内存投影刷新。
// 3. 不可变快照与密封错误：仅通过 `CloudSyncViewSnapshot` 暴露状态，错误统一归口 `CloudSyncError`，
//    恢复码与主密钥严禁写入日志或普通备份。

import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart' show sha256;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:journal_core/journal_core.dart';
import 'package:journal_data/journal_data.dart';

import '../../services/cloud_sync_transport.dart';
import '../../services/manual_cloud_sync_engine.dart';
import '../../services/secure_session_store.dart';
import '../../services/settings_cloud_sync_engine.dart';
import '../serial_operation_queue.dart';
import '../session/session_context.dart';
import '../session/session_read_port.dart';
import 'cloud_sync_error.dart';
import 'cloud_sync_view_snapshot.dart';

export 'cloud_sync_error.dart';
export 'cloud_sync_view_snapshot.dart';

typedef CloudSyncWarningLogger =
    void Function(
      String tag,
      String code,
      String message,
      StackTrace? stackTrace,
    );

enum _CloudSyncAction { sync, newKey, recovery, resume }

/// Tracks deferred in-memory publication and reminder replan side effects
/// queued when a cloud-sync commit lands while another account transition or
/// recovery operation is pending.
class PendingCloudPublication {
  PendingCloudPublication(this.accountHash);

  final String accountHash;
  StudyNotebook? previousNotebook;
  bool refreshAll = false;
  bool reloadAccount = false;
  bool retryBackupReload = false;
}

/// Cross-domain collaboration callbacks bridging [CloudSyncController] with
/// `SessionController`, `PersonalController`, `SyncController`, and
/// `ReminderController`.
///
/// Every callback is optional with a safe standalone default so unit tests for
/// [CloudSyncController] construct only cloud-sync dependencies without
/// instantiating `AssignmentStore` or unrelated controllers.
@immutable
class CloudSyncCollaborationHooks {
  const CloudSyncCollaborationHooks({
    this.readNotebook,
    this.readLocalRecordGroups,
    this.readAllAccountAssignments,
    this.readCourseworkState,
    this.readCourseTermPreferences,
    this.readPinsNeedSave,
    this.savePendingPinsForCloudSettings,
    this.reconcileCourseworkState,
    this.completePendingPinUnhideIntent,
    this.applyCommittedNotebook,
    this.applyCommittedCloudSettings,
    this.applyPublishedCloudState,
    this.restoreAccountDataForPendingPublication,
    this.afterManualNotebookSaved,
    this.afterAssignmentsChanged,
    this.markReminderMutationPending,
    this.readReminderReplanAccountHash,
    this.setReminderReplanAccountHash,
    this.courseworkAliasConflictsForSession,
    this.addRecoveryWarning,
    this.addServiceWarning,
    this.onPublish,
  });

  final StudyNotebook Function()? readNotebook;
  final List<CourseworkGroup> Function()? readLocalRecordGroups;
  final List<Assignment> Function()? readAllAccountAssignments;
  final LocalCourseworkState Function()? readCourseworkState;
  final CourseTermPreferences Function()? readCourseTermPreferences;
  final bool Function()? readPinsNeedSave;
  final Future<bool> Function(
    String account,
    int generation, {
    required Future<bool> Function() canCommit,
  })?
  savePendingPinsForCloudSettings;
  final Future<void> Function()? reconcileCourseworkState;
  final Future<void> Function(
    SessionSnapshot session, {
    required Future<bool> Function() canCommit,
    bool refreshDependents,
  })?
  completePendingPinUnhideIntent;
  final void Function(StudyNotebook next)? applyCommittedNotebook;
  final void Function({
    required PinnedAssignments pins,
    required LocalCourseworkState coursework,
    CourseTermPreferences? courses,
  })?
  applyCommittedCloudSettings;
  final void Function({
    required PinnedAssignments pins,
    required CourseTermPreferences courses,
    required LocalCourseworkState coursework,
    required StudyNotebook notebook,
  })?
  applyPublishedCloudState;
  final Future<bool> Function(
    PendingCloudPublication pending, {
    required bool afterBackupImport,
  })?
  restoreAccountDataForPendingPublication;
  final Future<void> Function(
    StudyNotebook previous,
    SessionSnapshot session, {
    required bool refreshAll,
  })?
  afterManualNotebookSaved;
  final Future<bool> Function()? afterAssignmentsChanged;
  final Future<void> Function()? markReminderMutationPending;
  final String? Function()? readReminderReplanAccountHash;
  final void Function(String? accountHash)? setReminderReplanAccountHash;
  final Set<String> Function()? courseworkAliasConflictsForSession;
  final void Function(String warning)? addRecoveryWarning;
  final void Function(String warning)? addServiceWarning;
  final VoidCallback? onPublish;
}

/// Domain controller owning end-to-end encrypted manual-entry (`ManualCloudSyncEngine`)
/// & settings (`SettingsCloudSyncEngine`) synchronization, recovery-code
/// enable/rotate/export, pause/reset write gates (`_cloudRevision`), foreground
/// debounced auto-sync, and deferred local publication (`C3.4`).
class CloudSyncController extends ChangeNotifier {
  static final Object _republishZone = Object();

  CloudSyncController({
    required SessionReadPort session,
    required this.cloudSyncRepository,
    required this.personalStateRepository,
    required this.accountSessionRepository,
    required this.sessionStore,
    CloudSyncTransport? cloudSyncTransport,
    CloudSyncTransport? cloudSettingsTransport,
    ManualCloudSyncEngine? manualCloudSyncEngine,
    SettingsCloudSyncEngine? settingsCloudSyncEngine,
    this.manageBackgroundSchedule = true,
    DateTime Function()? clock,
    SerialOperationQueue? operationQueue,
    CloudSyncWarningLogger? warningLogger,
    CloudSyncCollaborationHooks hooks = const CloudSyncCollaborationHooks(),
  }) : _session = session,
       _clock = clock ?? DateTime.now,
       _manualCloudSync =
           manualCloudSyncEngine ??
           ManualCloudSyncEngine(
             transport: cloudSyncTransport ?? SupabaseCloudSyncTransport(),
             clock: clock,
           ),
       _settingsCloudSync =
           settingsCloudSyncEngine ??
           SettingsCloudSyncEngine(
             cloudSettingsTransport ?? SupabaseCloudSettingsTransport(),
           ),
       _operationQueue = operationQueue ?? SerialOperationQueue(),
       _ownsOperationQueue = operationQueue == null,
       _warningLogger = warningLogger,
       _hooks = hooks,
       _lastObservedEpoch = session.epoch,
       _lastObservedAccountHash = session.accountHash {
    _session.contextListenable.addListener(_onSessionContextChanged);
    syncNotifiersOnly();
  }

  final SessionReadPort _session;
  final CloudSyncRepository cloudSyncRepository;
  final PersonalStateRepository personalStateRepository;
  final AccountSessionRepository accountSessionRepository;
  final SecureSessionStore sessionStore;
  final ManualCloudSyncEngine _manualCloudSync;
  final SettingsCloudSyncEngine _settingsCloudSync;
  final bool manageBackgroundSchedule;
  final DateTime Function() _clock;
  final SerialOperationQueue _operationQueue;
  final bool _ownsOperationQueue;
  final CloudSyncWarningLogger? _warningLogger;
  CloudSyncCollaborationHooks _hooks;

  late final ValueNotifier<CloudSyncViewSnapshot> _stateNotifier =
      ValueNotifier<CloudSyncViewSnapshot>(_buildSnapshot());

  int _lastObservedEpoch;
  String? _lastObservedAccountHash;

  CloudSyncSettings _cloudSettings = (metadata: null, alternateKey: false);
  String? _cloudSettingsAccountHash;
  bool _cloudHasKey = false;
  bool _cloudBusy = false;
  bool _cloudStorageFailed = false;
  bool _cloudPauseRequested = false;
  int _cloudRevision = 0;
  bool _cloudForeground = false;
  Timer? _cloudAutoTimer;
  int _cloudAutoRequest = 0;
  int? _cloudSettingsPendingEpoch;
  ({int epoch, DateTime at})? _lastForegroundCloudRequest;
  CloudSyncResult? _lastCloudResult;
  CloudSyncStatus? _lastCloudSettingsStatus;
  int _courseworkCloudSyncDropped = 0;
  int _courseworkCloudSyncUnabsorbed = 0;
  PendingCloudPublication? _cloudPublication;
  Future<bool>? _republishInFlight;
  ({int accountEpoch, int revision, Future<CloudSyncResult> result})?
  _cloudFlight;

  final Set<String> _fallbackAliasConflicts = <String>{};
  String? _fallbackReplanAccountHash;
  CloudSyncError? _error;
  bool _disposed = false;

  void bindHooks(CloudSyncCollaborationHooks hooks) {
    _hooks = hooks;
    syncNotifiersOnly();
  }

  ValueListenable<CloudSyncViewSnapshot> get stateListenable => _stateNotifier;

  CloudSyncViewSnapshot get state => _stateNotifier.value;

  bool get isDisposed => _disposed || _session.isDisposed;

  CloudSyncSettings get cloudSettings => _cloudSettings;

  int get cloudRevision => _cloudRevision;

  bool get isPauseRequested => _cloudPauseRequested;

  int get courseworkCloudSyncDropped => _courseworkCloudSyncDropped;

  int get courseworkCloudSyncUnabsorbed => _courseworkCloudSyncUnabsorbed;

  CloudSyncError? get error => _error;

  String? get errorMessage =>
      _error == null ? null : DomainErrorMessages.describe(_error!);

  PendingCloudPublication? get pendingPublication => _cloudPublication;

  void setPendingPublication(PendingCloudPublication? pending) {
    _cloudPublication = pending;
  }

  bool get hasPendingCloudPublication => _cloudPublication != null;

  Future<bool>? get republishInFlight => _republishInFlight;

  bool deferRestoreToPendingCloudPublication(String newAccountHash) {
    final pending = _cloudPublication;
    if (pending?.accountHash == newAccountHash) {
      pending!.reloadAccount = true;
      return true;
    }
    return false;
  }

  ManualCloudSyncState get cloudSyncState => state.toManualCloudSyncState();

  bool get hasUnsyncedCloudChanges => state.hasUnsyncedCloudChanges;

  bool get hasUnconfirmedCloudSettings =>
      _session.isAuthenticated &&
      _cloudSettingsAccountHash == _session.accountHash &&
      _cloudSettings.metadata != null &&
      _settingsCloudSync.transport.isConfigured &&
      (_cloudSettingsPendingEpoch == _session.epoch ||
          _lastCloudSettingsStatus != CloudSyncStatus.synced);

  // --- Session lifecycle & restore stage ---
  void resetAccountMemoryState() {
    _cloudPublication = null;
    _cloudSettings = (metadata: null, alternateKey: false);
    _cloudHasKey = false;
    _cloudStorageFailed = false;
    _cloudSettingsAccountHash = null;
    _lastCloudResult = null;
    _lastCloudSettingsStatus = null;
    _courseworkCloudSyncDropped = 0;
    _courseworkCloudSyncUnabsorbed = 0;
    _error = null;
    syncNotifiersOnly();
  }

  void handleLogoutImmediateReset() {
    cancelForegroundCloudRequest();
    _cloudSettingsAccountHash = null;
    _cloudPauseRequested = false;
    _lastCloudResult = null;
    _lastCloudSettingsStatus = null;
    _error = null;
    syncNotifiersOnly();
  }

  void handleCloudCheckpointRecoveryCleared() {
    _lastCloudResult = null;
    _lastCloudSettingsStatus = null;
    _error = null;
    syncNotifiersOnly();
  }

  void applyTrackedNotebookSettings(
    CloudSyncSettings settings, {
    required CloudSyncMetadata? previousMetadata,
  }) {
    _cloudSettings = settings;
    final pending = settings.metadata?.dirtyEntryIds;
    if (pending != null &&
        pending.isNotEmpty &&
        !identical(previousMetadata, settings.metadata)) {
      scheduleCloudEdit();
    }
    syncNotifiersOnly();
  }

  Future<void> restoreCloudSyncStage() async {
    final session = _session.captureSnapshot();
    if (_cloudSettingsAccountHash != session.accountHash) {
      _lastCloudResult = null;
      _lastCloudSettingsStatus = null;
      _error = null;
    }
    _cloudSettingsAccountHash = session.authenticated
        ? session.accountHash
        : null;
    _cloudSettings = (metadata: null, alternateKey: false);
    _cloudHasKey = false;
    _cloudStorageFailed = false;
    syncNotifiersOnly();
    if (!session.authenticated ||
        session.account == null ||
        session.accountHash == null) {
      return;
    }
    try {
      final account = session.account!;
      final canCommit = _session.scopedWriteGateFor(session);
      var settings = await cloudSyncRepository.loadCloudSyncSettings(
        account,
        canCommit: canCommit,
      );
      if (!_session.isSessionCurrent(session)) return;
      _cloudSettings = settings;
      syncNotifiersOnly();
      if (settings.metadata == null) return;
      // Upgrade old metadata during local session loading so a failed
      // network round does not need to checkpoint a new writer seed.
      final legacy =
          settings.metadata!.vaultId == null ||
              settings.metadata!.localWriterSeed == null
          ? await cloudSyncRepository.loadCloudSyncSnapshot(
              account,
              canCommit: canCommit,
            )
          : null;
      if (legacy != null) settings = legacy.settings;
      final metadata = settings.metadata;
      final key = metadata == null
          ? null
          : await _readCloudSyncKey(session.accountHash!, settings);
      if (!_session.isSessionCurrent(session)) return;
      _cloudSettings = settings;
      _cloudHasKey = key != null;
      _cloudStorageFailed = metadata != null && !_cloudHasKey;
      if (_cloudStorageFailed) {
        _error = const CloudSyncLocalStorageError();
      }
      syncNotifiersOnly();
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
      if (_session.isSessionCurrent(session)) {
        _cloudStorageFailed = true;
        _error = const CloudSyncLocalStorageError();
        syncNotifiersOnly();
      }
      rethrow;
    }
  }

  // --- Foreground auto-sync scheduling ---
  bool get _canRunForegroundCloudSync {
    final current = cloudSyncState;
    return !isDisposed &&
        manageBackgroundSchedule &&
        current.isConfigured &&
        current.enabled &&
        current.hasRecoveryCode &&
        !accountSessionRepository.syncCheckpointNeedsRecovery;
  }

  void setCloudForegroundActive(bool active) {
    if (active == _cloudForeground || isDisposed) return;
    _cloudForeground = active;
    if (!active) {
      cancelForegroundCloudRequest();
      return;
    }
    _scheduleForegroundCloudPull();
  }

  void _scheduleForegroundCloudPull() {
    if (!_cloudForeground || !_canRunForegroundCloudSync) return;
    final last = _lastForegroundCloudRequest;
    if (last == null ||
        last.epoch != _session.epoch ||
        _clock().difference(last.at).abs() >= const Duration(seconds: 90)) {
      _scheduleForegroundCloudSync(Duration.zero);
    } else if (cloudSyncState.pendingCount != 0 ||
        _cloudSettingsPendingEpoch == _session.epoch) {
      _scheduleForegroundCloudSync(const Duration(seconds: 4));
    }
  }

  void scheduleCloudEdit({bool settings = false}) {
    if (settings &&
        _cloudSettings.metadata != null &&
        _settingsCloudSync.transport.isConfigured) {
      _cloudSettingsPendingEpoch = _session.epoch;
      syncNotifiersOnly();
    }
    if (_cloudForeground && _canRunForegroundCloudSync) {
      _scheduleForegroundCloudSync(const Duration(seconds: 4));
    }
  }

  void cancelForegroundCloudRequest() {
    _cloudAutoRequest++;
    _cloudAutoTimer?.cancel();
    _cloudAutoTimer = null;
  }

  void _scheduleForegroundCloudSync(Duration delay) {
    cancelForegroundCloudRequest();
    final request = _cloudAutoRequest;
    final epoch = _session.epoch;
    final revision = _cloudRevision;
    // The timer is outside the Store queue. A busy flight gets one trailing
    // request, which a later edit may supersede with a new quiet period.
    _cloudAutoTimer = Timer(delay, () {
      _cloudAutoTimer = null;
      unawaited(() async {
        bool ownsRequest() =>
            request == _cloudAutoRequest &&
            epoch == _session.epoch &&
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
        if (ownsRequest()) await refreshCloudFromHome();
      }());
    });
  }

  /// The home refresh uses the same queue and account gate as settings sync.
  Future<CloudSyncStatus?> refreshCloudFromHome() async {
    if (!_canRunForegroundCloudSync) return null;
    _lastForegroundCloudRequest = (epoch: _session.epoch, at: _clock());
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

  // --- Public cloud sync commands ---
  Future<CloudSyncResult> enableCloudSyncWithNewKey() =>
      _queueCloudSync(_CloudSyncAction.newKey);

  Future<CloudSyncResult> enableCloudSyncWithRecoveryCode(String code) {
    final CloudSyncRecoveryCode parsed;
    try {
      parsed = CloudSyncRecoveryCode.parse(code);
    } on CloudSyncCryptoException {
      return Future<CloudSyncResult>.value(
        _cloudResult(CloudSyncStatus.invalidLocalData),
      );
    }
    return _queueCloudSync(_CloudSyncAction.recovery, recovery: parsed);
  }

  Future<CloudSyncResult> resumeCloudSync() =>
      _queueCloudSync(_CloudSyncAction.resume);

  Future<CloudSyncResult> syncManualEntriesNow() {
    final flight = _cloudFlight;
    if (flight != null &&
        flight.accountEpoch == _session.epoch &&
        flight.revision == _cloudRevision) {
      return flight.result;
    }
    return _queueCloudSync(_CloudSyncAction.sync);
  }

  /// Pauses or resets cloud synchronization.
  ///
  /// Invariant (`exec_P3_P5.md` §2.2 Row 2 & §3 Step 4):
  /// 1. Increments `++_cloudRevision` FIRST so any earlier in-flight cloud
  ///    request carrying an older `revision` fails `_ownsCloudSession` and
  ///    `_cloudWriteGate` and cannot commit late responses.
  /// 2. Sets `_cloudPauseRequested = true` for immediate UI feedback.
  /// 3. Commits the disabled metadata (and optional `forgetKey` key/settings
  ///    erasure) through `_cloudWriteGate(session, revision)` using the **new
  ///    `revision`** — `_cloudPauseRequested` is NEVER part of the write gate.
  Future<CloudSyncResult> disableCloudSync({bool forgetKey = false}) {
    final session = _session.captureSnapshot();
    final revision = ++_cloudRevision;
    cancelForegroundCloudRequest();
    _cloudPauseRequested = true;
    syncNotifiersOnly();
    final operation = _enqueueCloudOperation(session, revision, () async {
      if (!await republishCloudStateIfPending()) {
        return _cloudResult(CloudSyncStatus.invalidLocalData);
      }
      final account = session.account!;
      final canCommit = _cloudWriteGate(session, revision);
      var local = await cloudSyncRepository.loadCloudSyncSnapshot(
        account,
        canCommit: canCommit,
      );
      final metadata = local.settings.metadata;
      if (metadata?.enabled == true) {
        await _commitCloudSnapshot(session, local, local.notebook, (
          metadata: metadata!.copyWith(enabled: false),
          alternateKey: local.settings.alternateKey,
        ), canCommit: canCommit);
        local = await cloudSyncRepository.loadCloudSyncSnapshot(
          account,
          canCommit: canCommit,
        );
      }
      if (forgetKey) {
        await cloudSyncRepository.clearCloudSettingsMetadata(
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
    if (!isDisposed) _publish();
    return operation.whenComplete(() {
      if (revision == _cloudRevision) {
        _cloudPauseRequested = false;
        if (!isDisposed) _publish();
      }
    });
  }

  Future<String?> exportCloudSyncRecoveryCode() {
    final session = _session.captureSnapshot();
    final revision = _cloudRevision;
    return _operationQueue.enqueue<String?>(() async {
      if (!_ownsCloudSession(session, revision)) return null;
      if (!await republishCloudStateIfPending() ||
          !_ownsCloudSession(session, revision)) {
        return null;
      }
      final canCommit = _cloudWriteGate(session, revision);
      try {
        return await accountSessionRepository.runSerializedSideEffect<String?>(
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
      } on Exception catch (err, stack) {
        _cloudStorageFailed = true;
        _error = CloudSyncError.fromException(err);
        if (!isDisposed) _publish();
        Error.throwWithStackTrace(const CloudSyncStorageException(), stack);
      } on StateError catch (_, stack) {
        _cloudStorageFailed = true;
        _error = const CloudSyncLocalStorageError();
        if (!isDisposed) _publish();
        Error.throwWithStackTrace(const CloudSyncStorageException(), stack);
      }
    });
  }

  // --- Cloud session ownership, write gate & publication ---
  void markCloudPublication(
    String? hash, {
    bool refreshAll = false,
    StudyNotebook? previousNotebook,
    bool reloadAccount = false,
    bool retryBackupReload = false,
  }) {
    if (hash == null || hash != _session.accountHash) return;
    if (_cloudPublication?.accountHash != hash) {
      _cloudPublication = PendingCloudPublication(hash);
    }
    final pending = _cloudPublication!;
    pending.refreshAll |= refreshAll;
    pending.previousNotebook ??= previousNotebook;
    pending.reloadAccount |= reloadAccount;
    pending.retryBackupReload |= retryBackupReload;
  }

  /// Validates that [session] and [revision] still own the active cloud-sync
  /// scope.
  ///
  /// CRITICAL INVARIANT (`exec_P3_P5.md` §2.2 Row 2): `_cloudPauseRequested` is
  /// deliberately NOT checked here or in [_cloudWriteGate]—[disableCloudSync]
  /// invalidates prior flights by incrementing `++_cloudRevision` and commits
  /// its own disabled metadata using the new `revision` while
  /// `_cloudPauseRequested` is `true`.
  bool _ownsCloudSession(SessionSnapshot session, int revision) =>
      _session.ownsAuthenticatedSession(session.generation, session.account) &&
      !_session.isLoginRunning &&
      session.accountHash != null &&
      session.accountHash == _session.accountHash &&
      session.accountHash == _cloudSettingsAccountHash &&
      session.sessionEpoch == _session.nativeSessionEpoch &&
      revision == _cloudRevision;

  Future<bool> Function() _cloudWriteGate(
    SessionSnapshot session,
    int revision,
  ) {
    final nativeGate = _session.scopedWriteGateFor(session);
    return () async =>
        _ownsCloudSession(session, revision) &&
        await nativeGate() &&
        _ownsCloudSession(session, revision);
  }

  CloudSyncResult _cloudResult(CloudSyncStatus status) =>
      CloudSyncResult(status, pendingCount: cloudSyncState.pendingCount);

  Set<String> _courseworkAliasConflictsForSession() =>
      _hooks.courseworkAliasConflictsForSession?.call() ??
      _fallbackAliasConflicts;

  String? _readReplanAccountHash() =>
      _hooks.readReminderReplanAccountHash != null
      ? _hooks.readReminderReplanAccountHash!()
      : _fallbackReplanAccountHash;

  void _writeReplanAccountHash(String? value) {
    if (_hooks.setReminderReplanAccountHash != null) {
      _hooks.setReminderReplanAccountHash!(value);
    } else {
      _fallbackReplanAccountHash = value;
    }
  }

  Future<void> _checkCloudPush(
    String account,
    Future<bool> Function() canCommit,
  ) async {
    final bool allowed;
    try {
      allowed = await cloudSyncRepository.cloudPushIsAllowed(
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
    final session = _session.captureSnapshot();
    final revision = _cloudRevision;
    final result = _enqueueCloudOperation(session, revision, () async {
      final requireExistingVault = action == _CloudSyncAction.recovery;
      if (!requireExistingVault && !await republishCloudStateIfPending()) {
        return _cloudResult(CloudSyncStatus.invalidLocalData);
      }
      _lastCloudSettingsStatus = null;
      if (!_manualCloudSync.transport.isConfigured) {
        return _cloudResult(CloudSyncStatus.notConfigured);
      }
      final account = session.account!;
      final accountHash = session.accountHash!;
      final canCommit = _cloudWriteGate(session, revision);
      var local = await cloudSyncRepository.loadCloudSyncSnapshot(
        account,
        canCommit: canCommit,
      );
      if (accountSessionRepository.syncCheckpointNeedsRecovery) {
        return _cloudResult(CloudSyncStatus.invalidLocalData);
      }
      final previous = local.settings.metadata;
      if (action == _CloudSyncAction.sync && previous?.enabled != true) {
        return _cloudResult(CloudSyncStatus.disabled);
      }
      var localIds = <String>{
        for (final entry in local.notebook.entries) entry.id,
      };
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
        } on Exception catch (err) {
          if (!requireExistingVault ||
              (err is! PlatformException && err is! FormatException)) {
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
            await cloudSyncRepository.loadCloudPublication(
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
            local = await cloudSyncRepository.loadCloudSyncSnapshot(
              account,
              canCommit: canCommit,
            );
            storedKeys = keys;
          }
          if (!await republishCloudStateIfPending()) {
            return _cloudResult(CloudSyncStatus.invalidLocalData);
          }
          local = await cloudSyncRepository.loadCloudSyncSnapshot(
            account,
            canCommit: canCommit,
          );
          if (local.settings.metadata?.vaultId != previous?.vaultId ||
              local.settings.alternateKey != alternate) {
            return _cloudResult(CloudSyncStatus.sessionChanged);
          }
          localIds = <String>{
            for (final entry in local.notebook.entries) entry.id,
          };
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
          local = await cloudSyncRepository.loadCloudSyncSnapshot(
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
    SessionSnapshot session,
    CloudSyncKeyMaterial keys, {
    required Future<bool> Function() canCommit,
    required bool Function() ownsSession,
    CloudSettingsPull? recoveryPull,
  }) async {
    if (!await canCommit()) return CloudSyncStatus.sessionChanged;
    if (!await republishCloudStateIfPending()) {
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
      if (_session.journalRestoreFailed ||
          accountSessionRepository.recoveryWarning != null) {
        return CloudSyncStatus.invalidLocalData;
      }
      await _hooks.completePendingPinUnhideIntent?.call(
        session,
        canCommit: canCommit,
        refreshDependents: false,
      );
      if (!await canCommit()) return CloudSyncStatus.sessionChanged;
      await _hooks.reconcileCourseworkState?.call();
      if (!await canCommit()) return CloudSyncStatus.sessionChanged;
      if (_hooks.readPinsNeedSave?.call() == true) {
        final persisted =
            await (_hooks.savePendingPinsForCloudSettings?.call(
                  account,
                  session.generation,
                  canCommit: canCommit,
                ) ??
                Future<bool>.value(true));
        if (!await canCommit()) return CloudSyncStatus.sessionChanged;
        if (!persisted) return CloudSyncStatus.invalidLocalData;
      }
      final rollbackBaseline = await accountSessionRepository
          .readPendingSettingsRollbackBaseline(account);
      final existingPinIntent = await accountSessionRepository
          .readPendingPinReconcileIntent(account);
      var snapshot = await cloudSyncRepository.loadCloudSettingsSnapshot(
        account,
        canCommit: canCommit,
      );
      Future<LocalCourseworkState> readVerifiedCoursework() async {
        final local = await (_readPersonalCourseworkFromDisk(
          account,
          canCommit: canCommit,
        ));
        if (accountSessionRepository.recoveryWarning != null) {
          throw const LocalStorageWriteException('个人课业状态待恢复，已跳过设置同步');
        }
        return local;
      }

      await readVerifiedCoursework();
      final binding = _cloudSettingsBinding(session.accountHash!, keys, writer);
      final groups =
          _hooks.readLocalRecordGroups?.call() ?? const <CourseworkGroup>[];
      final aliases = AssignmentPersonalStateCoordinator.pinAliasMap(groups);
      final assignments =
          _hooks.readAllAccountAssignments?.call() ?? const <Assignment>[];
      final canonicalKeys = assignments.map(CourseworkDeadline.keyFor).toSet();
      final workAliases = <String, Set<String>>{};
      for (final assignment in assignments) {
        final key = CourseworkDeadline.keyFor(assignment);
        if (!LocalCourseworkState.isSyncedKey(key)) continue;
        workAliases
            .putIfAbsent(key, () => <String>{})
            .addAll(
              CourseworkDeadline.aliasesFor(
                assignment,
              ).where((alias) => !canonicalKeys.contains(alias)),
            );
      }
      final deletions = metadata!.tombstones.keys.toSet();
      final currentNotebook = _hooks.readNotebook?.call() ?? StudyNotebook();
      final t1HiddenPinAliases = <String>{
        ...?rollbackBaseline?.hiddenIds,
        if (rollbackBaseline != null && rollbackBaseline.hiddenIds.isNotEmpty)
          for (final group in groups)
            if (rollbackBaseline.hiddenIds.contains(group.primary.id) ||
                group.sources.any(
                  (source) => rollbackBaseline.hiddenIds.contains(source.id),
                )) ...<String>[
              ...AssignmentPersonalStateCoordinator.pinAliases(group.primary),
              for (final source in group.sources)
                ...AssignmentPersonalStateCoordinator.pinAliases(source),
            ],
      };
      Set<String> unhideKeysFor(Set<String> protectedCloudPinKeys) =>
          rollbackBaseline == null
          ? const <String>{}
          : <String>{
              for (final key in protectedCloudPinKeys)
                if (t1HiddenPinAliases.contains(key)) key,
            };
      final syncStatus = await _settingsCloudSync.sync(
        keys: keys,
        binding: binding,
        pins: snapshot.pins,
        courses: snapshot.courses,
        metadataRaw: snapshot.metadataRaw,
        readCoursework: readVerifiedCoursework,
        courseworkAliases: workAliases,
        reportedCourseworkAliasConflicts: _courseworkAliasConflictsForSession(),
        onConflictingCourseworkAliases: (count) => _warningLogger?.call(
          'sync',
          'coursework_alias_conflict',
          'Retained conflicting legacy aliases for $count coursework entries',
          null,
        ),
        onCourseworkLimit: (limits) {
          if (_session.isSessionCurrent(session)) {
            _courseworkCloudSyncDropped = limits.cloudDropped;
            _courseworkCloudSyncUnabsorbed = limits.localUnabsorbed;
            syncNotifiersOnly();
          }
        },
        aliasToCanonical: aliases,
        canCommit: canCommit,
        recoveryPull: recoveryPull,
        rollbackBaseline: rollbackBaseline,
        prunePinsWithProtected: (pins, projectedWork, protectedCloudPinKeys) {
          final roundUnhide = unhideKeysFor(protectedCloudPinKeys);
          final protectedUnobserved = <String>{
            ...?existingPinIntent?.awaitingObservationPinKeys,
            for (final key in protectedCloudPinKeys)
              if (!ManualEntry.isManualKey(key)) key,
          };
          final protectedUnhide = <String>{
            ...?existingPinIntent?.unhidePinKeys,
            ...roundUnhide,
          };
          return AssignmentPersonalStateCoordinator.computePrunedPins(
            current: pins,
            localRecordGroups: groups,
            notebook: currentNotebook,
            now: _clock(),
            isLocallyCompleted: (assignment) =>
                CourseworkDeadline.isLocallyCompleted(
                  assignment,
                  projectedWork,
                ),
            knownManualDeletions: deletions,
            aliasToCanonical: aliases,
            protectedUnobservedPinKeys: protectedUnobserved,
            protectedUnhidePinKeys: protectedUnhide,
          );
        },
        saveProgress: (raw) async {
          snapshot = await cloudSyncRepository.saveCloudSettingsProgress(
            account,
            snapshot,
            raw,
            canCommit: canCommit,
          );
        },
        beforePush: () => _checkCloudPush(account, canCommit),
        ownsSession: ownsSession,
        beforeCommit: (protectedCloudPinKeys) async {
          if (rollbackBaseline == null) return;
          final roundUnhide = unhideKeysFor(protectedCloudPinKeys);
          final roundAwaiting = <String>{
            for (final key in protectedCloudPinKeys)
              if (!ManualEntry.isManualKey(key)) key,
          };
          if (roundUnhide.isEmpty && roundAwaiting.isEmpty) {
            await accountSessionRepository.clearStagedPinReconcileIntent(
              account,
              canCommit: canCommit,
            );
            return;
          }
          final stagedIntent = PendingPinReconcileIntent(
            gen: existingPinIntent?.gen ?? 1,
            stagedUnhidePinKeys: roundUnhide,
            stagedAwaitingObservationPinKeys: roundAwaiting,
          );
          await accountSessionRepository.savePendingPinReconcileIntent(
            account,
            stagedIntent,
            canCommit: canCommit,
          );
        },
        commit: (pins, courses, changes, raw) async {
          final currentCourses =
              _hooks.readCourseTermPreferences?.call() ??
              const CourseTermPreferences.empty();
          final coursesChanged = courses != currentCourses;
          if (coursesChanged || changes.isNotEmpty) {
            if (!await canCommit()) return false;
            await _hooks.markReminderMutationPending?.call();
          }
          var committed = false;
          var published = false;
          var courseworkChanged = false;
          try {
            final written = await cloudSyncRepository
                .commitCloudSettingsSnapshot(
                  account,
                  snapshot,
                  pins,
                  courses,
                  raw,
                  canCommit: canCommit,
                  courseworkChanges: changes,
                  promoteStagedPinReconcile: rollbackBaseline != null,
                  didCommit: (coursework) {
                    committed = true;
                    final currentCoursework =
                        _hooks.readCourseworkState?.call() ??
                        const LocalCourseworkState.empty();
                    if (coursesChanged || coursework != currentCoursework) {
                      markCloudPublication(
                        session.accountHash,
                        refreshAll: true,
                      );
                    }
                    // Disk already holds the merged values and their ancestors.
                    // A pause or reset that bumped the cloud revision meanwhile
                    // must not leave memory behind, or the next local write
                    // would overwrite disk with stale values and sync them as
                    // deletions.
                    if (!_session.isSessionCurrent(session) ||
                        _session.accountHash != session.accountHash) {
                      markCloudPublication(session.accountHash);
                      return;
                    }
                    courseworkChanged = coursework != currentCoursework;
                    _hooks.applyCommittedCloudSettings?.call(
                      pins: pins,
                      coursework: coursework,
                      courses: coursesChanged ? courses : null,
                    );
                    published = true;
                  },
                );
            if (!written) {
              if (rollbackBaseline != null) {
                await accountSessionRepository.clearStagedPinReconcileIntent(
                  account,
                  canCommit: canCommit,
                );
              }
              return false;
            }
          } on LocalStorageLeaseReleaseException catch (_, stack) {
            if (!committed) rethrow;
            _warningLogger?.call(
              'storage',
              'cloud_settings_lease',
              'Settings committed; release was not confirmed',
              stack,
            );
            if (await canCommit()) {
              const warning = '云同步设置已保存，本机写入通道释放未确认';
              if (!_session.recoveryWarnings.contains(warning)) {
                _hooks.addRecoveryWarning?.call(warning);
              }
            }
          }
          if (published &&
              (coursesChanged || courseworkChanged) &&
              _session.isSessionCurrent(session)) {
            if (await republishCloudStateIfPending() &&
                _session.isSessionCurrent(session)) {
              await _hooks.reconcileCourseworkState?.call();
            }
          }
          return true;
        },
      );
      if (syncStatus == CloudSyncStatus.synced && await canCommit()) {
        await _hooks.completePendingPinUnhideIntent?.call(
          session,
          canCommit: canCommit,
          refreshDependents: true,
        );
      }
      return syncStatus;
    } on StaleSessionWriteException {
      return CloudSyncStatus.sessionChanged;
    } on Exception catch (_, stack) {
      _warningLogger?.call(
        'storage',
        'cloud_settings',
        'Local settings synchronization failed',
        stack,
      );
      return CloudSyncStatus.invalidLocalData;
    } on StateError catch (_, stack) {
      _warningLogger?.call(
        'storage',
        'cloud_settings',
        'Local settings synchronization failed',
        stack,
      );
      return CloudSyncStatus.invalidLocalData;
    }
  }

  Future<LocalCourseworkState> _readPersonalCourseworkFromDisk(
    String account, {
    required Future<bool> Function() canCommit,
  }) => personalStateRepository.loadCourseworkState(
    account,
    canCommit: canCommit,
  );

  Future<CloudSyncResult> _enqueueCloudOperation(
    SessionSnapshot session,
    int revision,
    Future<CloudSyncResult> Function() action,
  ) => _operationQueue.enqueue<CloudSyncResult>(() async {
    if (!_ownsCloudSession(session, revision)) {
      return _cloudResult(CloudSyncStatus.sessionChanged);
    }
    _cloudBusy = true;
    _publish();
    try {
      final result = await action();
      if (!_ownsCloudSession(session, revision)) {
        return _cloudResult(CloudSyncStatus.sessionChanged);
      }
      _lastCloudResult = result;
      _cloudStorageFailed = !_cloudHasKey && _cloudSettings.metadata != null;
      if (_cloudStorageFailed) {
        _error = const CloudSyncLocalStorageError();
      } else if (result.status != CloudSyncStatus.synced &&
          result.status != CloudSyncStatus.disabled) {
        _error = CloudSyncStatusFailureError(result.status);
      } else {
        _error = null;
      }
      return result;
    } on StaleSessionWriteException {
      return _cloudResult(CloudSyncStatus.sessionChanged);
    } on CloudSyncStorageException catch (err) {
      _cloudStorageFailed = true;
      _error = CloudSyncError.fromException(err);
      rethrow;
    } on Exception catch (_, stack) {
      _cloudStorageFailed = true;
      _error = const CloudSyncLocalStorageError();
      Error.throwWithStackTrace(const CloudSyncStorageException(), stack);
    } on StateError catch (_, stack) {
      _cloudStorageFailed = true;
      _error = const CloudSyncLocalStorageError();
      Error.throwWithStackTrace(const CloudSyncStorageException(), stack);
    } finally {
      _cloudBusy = false;
      if (!isDisposed) _publish();
    }
  });

  Future<void> _commitCloudSnapshot(
    SessionSnapshot session,
    CloudSyncSnapshot local,
    StudyNotebook next,
    CloudSyncSettings settings, {
    required Future<bool> Function() canCommit,
    Uint8List? replacementKey,
    bool clearKeys = false,
  }) async {
    final accountHash = session.accountHash!;
    var committed = false;
    final currentNotebook = _hooks.readNotebook?.call() ?? local.notebook;
    final changed =
        !identical(local.notebook, next) ||
        currentNotebook.encode() != next.encode();
    try {
      await cloudSyncRepository.commitCloudSyncSnapshot(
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
                  if (_session.isSessionCurrent(session)) _cloudHasKey = false;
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
            markCloudPublication(accountHash, previousNotebook: local.notebook);
          }
          if (!_session.isSessionCurrent(session) ||
              _session.accountHash != accountHash) {
            markCloudPublication(accountHash);
            return;
          }
          _cloudSettings = settings;
          if (replacementKey != null) _cloudHasKey = true;
          if (changed) {
            _hooks.applyCommittedNotebook?.call(next);
          }
          syncNotifiersOnly();
        },
      );
    } finally {
      try {
        if (committed &&
            changed &&
            await _session.scopedWriteGateFor(session)()) {
          await republishCloudStateIfPending();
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
          } on Object catch (_, stack) {
            Error.throwWithStackTrace(
              const RetiredCloudSyncKeyCleanupException(),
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
      .convert(
        utf8.encode(jsonEncode(<String>[accountHash, keys.vaultId, writer])),
      )
      .toString();

  Future<Set<String>?> syncedCourseworkKeys(
    SessionSnapshot session,
    Object? raw,
  ) async {
    if (raw == null) return const <String>{};
    if (raw is! String) return null;
    final hash = session.accountHash;
    final writer = _cloudSettings.metadata?.localWriterSeed;
    if (hash == null || writer == null || !_session.isSessionCurrent(session)) {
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
    if (key == null || !_session.isSessionCurrent(session)) return null;
    return _settingsCloudSync.syncedCourseworkKeys(
      keys: key.material,
      binding: _cloudSettingsBinding(hash, key.material, writer),
      metadataRaw: raw,
    );
  }

  /// Runs inside the shared operation queue and before a caller takes a write
  /// lease. Re-entrant calls within the active [_republishZone] short-circuit
  /// immediately to `true` without stacking extra locks.
  Future<bool> republishCloudStateIfPending() {
    if (identical(Zone.current[_republishZone], this)) {
      return Future<bool>.value(true);
    }
    final running = _republishInFlight;
    if (running != null) return running;
    final pending = _cloudPublication;
    if (pending == null) return Future<bool>.value(true);
    final session = _session.captureSnapshot();
    if (pending.accountHash != session.accountHash || session.account == null) {
      _cloudPublication = null;
      return Future<bool>.value(true);
    }
    final flight = runZoned(
      () => _publishCloudState(session, pending),
      zoneValues: <Object?, Object?>{_republishZone: this},
    );
    _republishInFlight = flight;
    return flight.whenComplete(() {
      if (identical(_republishInFlight, flight)) _republishInFlight = null;
    });
  }

  Future<bool> _publishCloudState(
    SessionSnapshot session,
    PendingCloudPublication pending,
  ) async {
    final gate = _session.scopedWriteGateFor(session);
    try {
      if (pending.reloadAccount) {
        final restored =
            await (_hooks.restoreAccountDataForPendingPublication?.call(
                  pending,
                  afterBackupImport: pending.retryBackupReload,
                ) ??
                Future<bool>.value(true));
        if (!restored || !await gate()) {
          return false;
        }
        pending.reloadAccount = false;
      }
      final snapshot = await cloudSyncRepository.loadCloudPublication(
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
        _error = const CloudSyncLocalStorageError();
        syncNotifiersOnly();
        return false;
      }
      _hooks.applyPublishedCloudState?.call(
        pins: snapshot.pins,
        courses: snapshot.courses,
        coursework: snapshot.coursework,
        notebook: snapshot.cloud.notebook,
      );
      _cloudSettings = settings;
      _cloudHasKey = key != null;
      _cloudStorageFailed = settings.metadata != null && key == null;
      if (!_cloudStorageFailed && _error is CloudSyncLocalStorageError) {
        _error = null;
      }
      syncNotifiersOnly();
      if (identical(_cloudPublication, pending)) {
        _cloudPublication = null;
      }
    } on StaleSessionWriteException {
      return false;
    } on Object catch (_, stack) {
      _warningLogger?.call(
        'storage',
        'cloud_republish',
        'Cloud state could not be reloaded',
        stack,
      );
      return false;
    }
    if (pending.refreshAll || pending.previousNotebook != null) {
      _writeReplanAccountHash(pending.accountHash);
    }
    try {
      if (pending.previousNotebook case final previous?) {
        await _hooks.afterManualNotebookSaved?.call(
          previous,
          session,
          refreshAll: pending.refreshAll,
        );
      } else if (pending.refreshAll && _session.isSessionCurrent(session)) {
        await _hooks.afterAssignmentsChanged?.call();
      }
    } on Object catch (_, stack) {
      _warningLogger?.call(
        'reminder',
        'cloud_publication_refresh',
        'Cloud state refresh failed',
        stack,
      );
      if (_session.isSessionCurrent(session)) {
        _hooks.addServiceWarning?.call('云同步记录已载入，提醒或小组件未能更新');
      }
    }
    if (_session.isSessionCurrent(session) &&
        _readReplanAccountHash() == pending.accountHash) {
      _writeReplanAccountHash(null);
    }
    return true;
  }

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
    }
    syncNotifiersOnly();
  }

  CloudSyncViewSnapshot _buildSnapshot() {
    final active =
        _session.isAuthenticated &&
        !_session.isLoginRunning &&
        _cloudSettingsAccountHash != null &&
        _cloudSettingsAccountHash == _session.accountHash;
    final metadata = active ? _cloudSettings.metadata : null;
    final dirtyIds = metadata?.dirtyEntryIds ?? const <String>{};
    return CloudSyncViewSnapshot(
      isConfigured: _manualCloudSync.transport.isConfigured,
      enabled: !_cloudPauseRequested && (metadata?.enabled ?? false),
      hasRecoveryCode: active && _cloudHasKey,
      isSyncing: active && _cloudBusy,
      hasStorageError: active && _cloudStorageFailed,
      dirtyEntryIds: dirtyIds,
      pendingCount: dirtyIds.length,
      lastSyncedAt: metadata?.lastSyncedAt,
      lastResult: active ? _lastCloudResult : null,
      settingsStatus: active ? _lastCloudSettingsStatus : null,
      hasUnconfirmedCloudSettings: hasUnconfirmedCloudSettings,
      courseworkCloudSyncDropped: _courseworkCloudSyncDropped,
      courseworkCloudSyncUnabsorbed: _courseworkCloudSyncUnabsorbed,
      cloudRevision: _cloudRevision,
      pauseRequested: _cloudPauseRequested,
      error: active ? _error : null,
    );
  }

  void syncNotifiersOnly() {
    if (_disposed) return;
    _stateNotifier.value = _buildSnapshot();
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
    cancelForegroundCloudRequest();
    if (!_session.isDisposed) {
      _session.contextListenable.removeListener(_onSessionContextChanged);
    }
    _stateNotifier.dispose();
    if (_ownsOperationQueue) {
      _operationQueue.dispose();
    }
    super.dispose();
  }
}

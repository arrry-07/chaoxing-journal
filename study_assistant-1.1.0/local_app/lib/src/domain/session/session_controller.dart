// 账号会话生命周期领域控制器（恢复、登录、切换、备份恢复与退出清理）。
//
// 调用方必须遵守的不变量：
// 1. 串行写队列与单点代次真相：会话切换、恢复与清理必须经共享 `SerialOperationQueue` 串行化，
//    并通过 `SessionReadPort` 向其他控制器暴露只读会话快照。
// 2. 四前置条件原生会话校验：`scopedWriteGateFor` 在内存代次仍有效的前提下，
//    当且仅当原生提醒桥可用、已认证、`accountHash != null` 且 `sessionEpoch > 0` 四条件同时成立时，
//    调用原生 `isSessionCurrent` 二次核验，拒绝跨代或跨号脏写。
// 3. 密封错误与登录中断回滚：会话错误归口 `SessionError` 密封层级；并发代次切换触发
//    `LoginInterruptedException` 静默回滚，不得覆盖为误导性错误提示。

import 'dart:async';

import 'package:chaoxing_client/chaoxing_client.dart';
import 'package:flutter/foundation.dart';
import 'package:journal_core/journal_core.dart';
import 'package:journal_data/journal_data.dart';

import '../../services/app_log_recorder.dart';
import '../../services/background_reminder_gateway.dart';
import '../../services/backup_service.dart';
import '../../services/manual_attachment_service.dart';
import '../../services/personal_file_service.dart';
import '../../services/secure_session_store.dart';
import '../../services/widget_snapshot_service.dart';
import '../serial_operation_queue.dart';
import 'session_context.dart';
import 'session_error.dart';
import 'session_read_port.dart';

export 'package:journal_core/journal_core.dart'
    show
        AssignmentSessionCoordinator,
        AssignmentSessionTransition,
        NativeLoginRollback;
export 'session_context.dart';
export 'session_error.dart';
export 'session_read_port.dart';

typedef SessionWarningLogger =
    void Function(
      String tag,
      String code,
      String message,
      StackTrace? stackTrace,
    );

/// Thrown internally during login commit when a newer session epoch or disposal
/// supersedes the in-flight login attempt, triggering clean rollback without
/// surfacing a user-facing failure message.
class LoginInterruptedException implements Exception {
  const LoginInterruptedException();
}

/// Structured per-stage restoration outcome used to gate post-restore and
/// post-login side effects without introducing extra controller fields.
@immutable
class AccountRestoreOutcome {
  const AccountRestoreOutcome({
    required this.allCriticalRead,
    required this.reminderSettingsRead,
    required this.backgroundSettingsRead,
    required this.notebookRead,
    required this.journalRead,
    required this.dataHealthy,
    this.backgroundControlsReconciled = false,
  });

  static const AccountRestoreOutcome allFailed = AccountRestoreOutcome(
    allCriticalRead: false,
    reminderSettingsRead: false,
    backgroundSettingsRead: false,
    notebookRead: false,
    journalRead: false,
    dataHealthy: false,
  );

  static const AccountRestoreOutcome allHealthy = AccountRestoreOutcome(
    allCriticalRead: true,
    reminderSettingsRead: true,
    backgroundSettingsRead: true,
    notebookRead: true,
    journalRead: true,
    dataHealthy: true,
  );

  final bool allCriticalRead;
  final bool reminderSettingsRead;
  final bool backgroundSettingsRead;
  final bool notebookRead;
  final bool journalRead;
  final bool dataHealthy;
  final bool backgroundControlsReconciled;
}

/// Narrow cross-domain collaboration callbacks invoked by [SessionController]
/// during cold-start session recovery, login/account switching, whole-account
/// backup restore, and logout cleanup.
///
/// Every callback is optional with a safe standalone default so unit tests for
/// [SessionController] only construct session dependencies without instantiating
/// unrelated domain controllers.
@immutable
class SessionCollaborationHooks {
  const SessionCollaborationHooks({
    this.isSyncOperationActive,
    this.clearServiceWarnings,
    this.addServiceWarning,
    this.readServiceWarnings,
    this.prepareReminderHistorySession,
    this.clearReminderHistorySessionState,
    this.retireReminderHistoryBeforeLogout,
    this.restoreAccountData,
    this.restoreAccountDataWithOutcome,
    this.resetAccountMemoryState,
    this.onAccountRestoreFailed,
    this.afterSessionRestored,
    this.afterSessionRestoredWithOutcome,
    this.cancelPrivateNotifications,
    this.clearWidgetForAccountTransition,
    this.readWidgetRange,
    this.onLoginStarting,
    this.deferRestoreToPendingCloudPublication,
    this.hasPendingCloudPublication,
    this.republishCloudStateIfPending,
    this.hasLocalAssignments,
    this.afterLoginCommitted,
    this.afterLoginCommittedWithOutcome,
    this.startPostLoginSync,
    this.shouldSkipPostLoginProfileHydration,
    this.afterAssignmentsChanged,
    this.markReminderMutationPending,
    this.syncedCourseworkKeys,
    this.readCurrentNotebook,
    this.markCloudPublication,
    this.clearReturnCheckAfterBackupRestore,
    this.onLogoutImmediateReset,
    this.recordFailedNativeLogoutCleanup,
    this.markPrivacyCleanupPending,
    this.hasPendingNativeCleanupAccounts,
    this.reconcileBackgroundControls,
    this.onCloudCheckpointRecoveryCleared,
    this.onSessionErrorUpdated,
    this.onQueuedOperationStart,
    this.onQueuedOperationFinally,
    this.onPublish,
  });

  final bool Function(int syncOperation)? isSyncOperationActive;
  final VoidCallback? clearServiceWarnings;
  final void Function(String warning)? addServiceWarning;
  final List<String> Function()? readServiceWarnings;
  final Future<void> Function()? prepareReminderHistorySession;
  final VoidCallback? clearReminderHistorySessionState;
  final Future<String?> Function(String accountHash, int sessionEpoch)?
  retireReminderHistoryBeforeLogout;
  final Future<bool> Function({bool afterBackupImport})? restoreAccountData;
  final Future<AccountRestoreOutcome> Function({
    bool afterBackupImport,
    bool deviceGlobalOnly,
  })?
  restoreAccountDataWithOutcome;
  final VoidCallback? resetAccountMemoryState;
  final Future<void> Function()? onAccountRestoreFailed;
  final Future<void> Function()? afterSessionRestored;
  final Future<void> Function(AccountRestoreOutcome outcome, bool fenced)?
  afterSessionRestoredWithOutcome;
  final Future<void> Function()? cancelPrivateNotifications;
  final Future<void> Function()? clearWidgetForAccountTransition;
  final WidgetRange Function()? readWidgetRange;
  final VoidCallback? onLoginStarting;
  final bool Function(String newAccountHash)?
  deferRestoreToPendingCloudPublication;
  final bool Function()? hasPendingCloudPublication;
  final Future<bool> Function()? republishCloudStateIfPending;
  final bool Function()? hasLocalAssignments;
  final Future<void> Function()? afterLoginCommitted;
  final Future<void> Function(AccountRestoreOutcome outcome, bool fenced)?
  afterLoginCommittedWithOutcome;
  final Future<void> Function({
    required AssignmentSyncScope scope,
    required bool preferIncrementalDetails,
    required SyncTimingRecorder loginTiming,
    required bool initialAllTerms,
  })?
  startPostLoginSync;
  final bool Function()? shouldSkipPostLoginProfileHydration;
  final Future<void> Function({bool updateWidget})? afterAssignmentsChanged;
  final Future<void> Function()? markReminderMutationPending;
  final Future<Set<String>?> Function(SessionSnapshot session, Object? raw)?
  syncedCourseworkKeys;
  final StudyNotebook Function()? readCurrentNotebook;
  final void Function(
    String? accountHash, {
    bool refreshAll,
    bool reloadAccount,
    bool retryBackupReload,
    StudyNotebook? previousNotebook,
  })?
  markCloudPublication;
  final VoidCallback? clearReturnCheckAfterBackupRestore;
  final VoidCallback? onLogoutImmediateReset;
  final Future<void> Function(String accountHash)?
  recordFailedNativeLogoutCleanup;
  final VoidCallback? markPrivacyCleanupPending;
  final bool Function()? hasPendingNativeCleanupAccounts;
  final Future<void> Function()? reconcileBackgroundControls;
  final VoidCallback? onCloudCheckpointRecoveryCleared;
  final void Function(SessionError? error)? onSessionErrorUpdated;
  final VoidCallback? onQueuedOperationStart;
  final VoidCallback? onQueuedOperationFinally;
  final VoidCallback? onPublish;
}

/// Domain controller owning multi-account session identity, monotonic session
/// epochs, account-scoped write gates, checkpoint recovery copy inspection /
/// `.xxtrecovery` export, cold-start session recovery, login/logout transitions,
/// and whole-account backup restore.
class SessionController extends ChangeNotifier implements SessionReadPort {
  SessionController({
    required this.sessionStore,
    required AccountSessionRepository accountSessionRepository,
    required ReminderSettingsDirectWritesRepository
    reminderSettingsDirectWrites,
    required ChaoxingLocalClient chaoxingClient,
    required this.widgetSnapshotService,
    required NativeSharedPrefsPort nativeSharedPrefs,
    BackgroundReminderGateway backgroundReminderGateway =
        const BackgroundReminderGateway(),
    this.personalFileService = const PersonalFileService(),
    ManualAttachmentService? manualAttachmentService,
    BackupService? backupService,
    AppLogRecorder? logRecorder,
    DateTime Function()? clock,
    SerialOperationQueue? operationQueue,
    this.manageBackgroundSchedule = true,
    this.nativeReminderDeliveryEnabled = false,
    SessionWarningLogger? warningLogger,
    SessionCollaborationHooks hooks = const SessionCollaborationHooks(),
  }) : _accountSessionRepository = accountSessionRepository,
       _reminderSettingsDirectWrites = reminderSettingsDirectWrites,
       _chaoxingClient = chaoxingClient,
       _backgroundReminderGateway = backgroundReminderGateway,
       _nativeSharedPrefs = nativeSharedPrefs,
       manualAttachmentService =
           manualAttachmentService ?? ManualAttachmentService(),
       _backupService = backupService ?? BackupService(),
       _logRecorder = logRecorder ?? AppLogRecorder.foreground,
       _clock = clock ?? DateTime.now,
       _operationQueue = operationQueue ?? SerialOperationQueue(),
       _ownsOperationQueue = operationQueue == null,
       _warningLogger = warningLogger,
       _hooks = hooks;

  final SecureSessionStore sessionStore;
  final AccountSessionRepository _accountSessionRepository;
  final ReminderSettingsDirectWritesRepository _reminderSettingsDirectWrites;
  final ChaoxingLocalClient _chaoxingClient;
  final BackgroundReminderGateway _backgroundReminderGateway;
  final NativeSharedPrefsPort _nativeSharedPrefs;
  final WidgetSnapshotService widgetSnapshotService;
  final PersonalFileService personalFileService;
  final ManualAttachmentService manualAttachmentService;
  final BackupService _backupService;
  final AppLogRecorder _logRecorder;
  final DateTime Function() _clock;
  final SerialOperationQueue _operationQueue;
  final bool _ownsOperationQueue;
  final bool manageBackgroundSchedule;
  final bool nativeReminderDeliveryEnabled;
  final SessionWarningLogger? _warningLogger;
  SessionCollaborationHooks _hooks;

  final ValueNotifier<SessionContext> _contextNotifier =
      ValueNotifier<SessionContext>(SessionContext.empty);
  final ValueNotifier<int> _authNotifier = ValueNotifier<int>(0);
  bool _lastNotifiedAuth = false;
  int _lastNotifiedEpoch = 0;
  String? _lastNotifiedHash;

  int _epoch = 0;
  bool _disposed = false;
  bool _loginRunning = false;
  bool _authenticated = false;
  bool _agreementAccepted = false;
  String? _account;
  String? _accountHash;
  int _nativeSessionEpoch = 0;
  String? _displayName;
  String? _avatarUrl;
  bool _nativeReminderAvailable = false;
  bool _journalRestoreFailed = false;
  bool _needsProfileRecovery = false;
  String? _reminderReplanAccountHash;
  (int, Set<String>)? _reportedCourseworkAliasConflicts;
  final Set<String> _recoveryWarnings = <String>{};
  SessionError? _error;

  void bindHooks(SessionCollaborationHooks hooks) {
    _hooks = hooks;
  }

  SerialOperationQueue get operationQueue => _operationQueue;

  ValueListenable<bool> get isBusyListenable =>
      _operationQueue.isBusyListenable;

  bool get isBusy => _operationQueue.isBusy;

  @override
  ValueListenable<SessionContext> get contextListenable => _contextNotifier;

  @override
  Listenable get authListenable => _authNotifier;

  @override
  SessionContext get context => _buildContext();

  @override
  int get epoch => _epoch;

  @override
  bool get isDisposed => _disposed;

  @override
  bool get isAuthenticated => _authenticated;

  @override
  bool get isLoginRunning => _loginRunning;

  @override
  bool get agreementAccepted => _agreementAccepted;

  @override
  String? get account => _account;

  @override
  String? get accountHash => _accountHash;

  @override
  int get nativeSessionEpoch => _nativeSessionEpoch;

  @override
  String? get displayName => _displayName;

  @override
  String? get avatarUrl => _avatarUrl;

  @override
  String get profileDisplayName => context.profileDisplayName;

  @override
  bool get nativeReminderAvailable => _nativeReminderAvailable;

  @override
  bool get journalRestoreFailed => _journalRestoreFailed;

  @override
  List<String> get recoveryWarnings =>
      List<String>.unmodifiable(_recoveryWarnings);

  @override
  SessionError? get error => _error;

  @override
  String? get errorMessage =>
      _error == null ? null : DomainErrorMessages.describe(_error!);

  bool get needsProfileRecovery => _needsProfileRecovery;

  String? get reminderReplanAccountHash => _reminderReplanAccountHash;

  String? get repositoryRecoveryWarning =>
      _accountSessionRepository.recoveryWarning;

  bool get hasCloudCheckpointRecoveryBackup =>
      _authenticated && _accountSessionRepository.syncCheckpointNeedsRecovery;

  bool get hasUnverifiedCheckpointCopy =>
      _authenticated &&
      _account != null &&
      _accountSessionRepository.hasUnverifiedCheckpointCopy(_account!);

  String? get cloudCheckpointRecoveryFingerprint =>
      _accountSessionRepository.checkpointRecoveryFingerprint;

  void setJournalRestoreFailed(bool value) {
    _journalRestoreFailed = value;
  }

  void setNeedsProfileRecovery(bool value) {
    _needsProfileRecovery = value;
  }

  void setReminderReplanAccountHash(String? accountHash) {
    _reminderReplanAccountHash = accountHash;
  }

  void clearReminderReplanIfunrelatedAccount() {
    if (_reminderReplanAccountHash != _accountHash) {
      _reminderReplanAccountHash = null;
    }
  }

  void addRecoveryWarning(String warning) {
    _recoveryWarnings.add(warning);
  }

  void clearRecoveryWarnings() {
    _recoveryWarnings.clear();
  }

  void setError(SessionError? next) {
    _error = next;
    syncContextNotifierOnly();
    _hooks.onSessionErrorUpdated?.call(next);
  }

  void clearError() {
    _error = null;
    syncContextNotifierOnly();
    _hooks.onSessionErrorUpdated?.call(null);
  }

  Set<String> courseworkAliasConflictsForSession() {
    final previous = _reportedCourseworkAliasConflicts;
    if (previous != null && previous.$1 == _epoch) return previous.$2;
    final keys = <String>{};
    _reportedCourseworkAliasConflicts = (_epoch, keys);
    return keys;
  }

  @override
  SessionSnapshot captureSnapshot({int? syncOperation}) => SessionSnapshot(
    generation: _epoch,
    account: _account,
    authenticated: _authenticated,
    accountHash: _accountHash,
    sessionEpoch: _nativeSessionEpoch,
    syncOperation: syncOperation,
  );

  @override
  bool isSessionStateCurrent({
    required int epoch,
    String? account,
    bool checkAccount = false,
    String? accountHash,
    bool checkAccountHash = false,
    bool? expectedAuthenticated = true,
    bool requireNotDisposed = true,
    int? syncOperation,
  }) {
    if (requireNotDisposed && _disposed) return false;
    if (epoch != _epoch) return false;
    if (expectedAuthenticated != null &&
        _authenticated != expectedAuthenticated) {
      return false;
    }
    if (checkAccount && account != _account) return false;
    if (checkAccountHash && accountHash != _accountHash) return false;
    if (syncOperation != null) {
      final syncCheck = _hooks.isSyncOperationActive;
      if (syncCheck == null || !syncCheck(syncOperation)) {
        return false;
      }
    }
    return true;
  }

  @override
  bool isSessionCurrent(SessionSnapshot snap) => isSessionStateCurrent(
    epoch: snap.generation,
    account: snap.account,
    checkAccount: true,
    expectedAuthenticated: snap.authenticated,
    syncOperation: snap.syncOperation,
  );

  @override
  bool ownsAuthenticatedSession(int epoch, String? account) =>
      account != null &&
      isSessionStateCurrent(epoch: epoch, account: account, checkAccount: true);

  @override
  Future<bool> Function() scopedWriteGateFor(
    SessionSnapshot snap, {
    bool Function()? domainPredicate,
  }) {
    bool checkMemory() =>
        isSessionCurrent(snap) &&
        (domainPredicate == null || domainPredicate());

    return () async {
      if (!checkMemory()) return false;
      if (_nativeReminderAvailable &&
          snap.authenticated &&
          snap.accountHash != null &&
          snap.sessionEpoch > 0) {
        final current = await _backgroundReminderGateway.isSessionCurrent(
          snap.accountHash!,
          snap.sessionEpoch,
        );
        if (!current || !checkMemory()) {
          return false;
        }
      }
      return true;
    };
  }

  @override
  Future<T> runSerializedSideEffect<T>(
    SessionSnapshot snap,
    Future<T> Function() action, {
    String rejectedMessage = '账号会话已变化，旧写入已拒绝提交',
  }) => _accountSessionRepository.runSerializedSideEffect(
    action,
    account: snap.authenticated ? snap.account : null,
    canCommit: scopedWriteGateFor(snap),
    rejectedMessage: rejectedMessage,
  );

  Future<CheckpointRecoveryCopies?> readCheckpointRecoveryCopies() {
    final session = captureSnapshot();
    if (!session.authenticated || session.account == null) {
      return Future<CheckpointRecoveryCopies?>.value(null);
    }
    return _accountSessionRepository.readCheckpointRecoveryCopies(
      session.account!,
      canCommit: scopedWriteGateFor(session),
    );
  }

  Future<bool> exportCheckpointRecoveryCopy({
    required int epoch,
    required String bundleFingerprint,
    required CheckpointRecoverySource source,
    required int slot,
    required String password,
  }) async {
    final session = captureSnapshot();
    final account = session.account;
    if (account == null ||
        !session.authenticated ||
        session.generation != epoch) {
      return false;
    }
    final canCommit = scopedWriteGateFor(session);
    Future<CheckpointRecoveryCopies?> read() => _accountSessionRepository
        .readCheckpointRecoveryCopies(account, canCommit: canCommit);
    final initial = await read();
    if (initial == null || initial.fingerprint != bundleFingerprint) {
      return false;
    }
    final copy = initial.copies
        .where((copy) => copy.source == source && copy.slot == slot)
        .firstOrNull;
    if (copy == null || copy.data == null || !await canCommit()) return false;
    final envelope = await _backupService.encryptRecoveryCopy(<String, Object?>{
      'format': 'recovery_export_v1',
      'owner': session.accountHash,
      'source': source.name,
      'slot': slot,
      'fingerprint': copy.fingerprint,
      'state': copy.state.name,
      'values': copy.data,
    }, password);
    if ((await read())?.fingerprint != bundleFingerprint ||
        !await canCommit()) {
      return false;
    }
    final saved = await _backupService.save(
      envelope,
      suggestedName: '课业手记恢复副本-${source.name}-$slot.xxtrecovery',
    );
    return saved &&
        (await read())?.fingerprint == bundleFingerprint &&
        await canCommit();
  }

  Future<bool> clearCloudCheckpointRecoveryBackup(
    int expectedEpoch,
    String fingerprint,
  ) async {
    final session = captureSnapshot();
    if (session.generation != expectedEpoch ||
        !session.authenticated ||
        session.account == null) {
      return false;
    }
    var cleared = false;
    await _runSessionOperation(() async {
      final canCommit = scopedWriteGateFor(session);
      if (!await canCommit()) return;
      final removed = await _accountSessionRepository
          .clearCloudCheckpointRecoveryBackup(
            session.account!,
            fingerprint: fingerprint,
            canCommit: canCommit,
          );
      if (!removed || !isSessionCurrent(session)) return;
      _hooks.onCloudCheckpointRecoveryCleared?.call();
      cleared = true;
    });
    return cleared;
  }

  Future<bool> dismissUnverifiedRecoveryCopy({
    required int expectedEpoch,
    required String bundleFingerprint,
    required int slot,
  }) async {
    final session = captureSnapshot();
    if (session.generation != expectedEpoch ||
        !session.authenticated ||
        session.account == null) {
      return false;
    }
    var dismissed = false;
    await _runSessionOperation(() async {
      final canCommit = scopedWriteGateFor(session);
      if (!await canCommit()) return;
      final wasFenced = await _accountSessionRepository.checkActiveScopeFence();
      final removed = await _accountSessionRepository
          .dismissUnverifiedRecoveryCopy(
            session.account!,
            slot: slot,
            bundleFingerprint: bundleFingerprint,
            canCommit: canCommit,
          );
      if (!removed || !isSessionCurrent(session)) return;
      dismissed = true;
      if (wasFenced) {
        try {
          await _accountSessionRepository.activateAccount(
            session.account!,
            previousAccount: session.account,
          );
          if (!isSessionCurrent(session)) return;
          final stillFenced = await _accountSessionRepository
              .checkActiveScopeFence();
          if (!stillFenced) {
            _recoveryWarnings.remove('账号本机记录待恢复或已冻结，请先核对恢复副本后再重试');
            _recoveryWarnings.remove('账号本机记录待恢复或已冻结，已暂缓同步与提醒迁移');
            setJournalRestoreFailed(false);
          }
          if (_hooks.restoreAccountDataWithOutcome != null) {
            final outcome = await _hooks.restoreAccountDataWithOutcome!(
              afterBackupImport: false,
              deviceGlobalOnly: stillFenced,
            );
            if (!isSessionCurrent(session)) return;
            if (!stillFenced) {
              if (!outcome.dataHealthy ||
                  !outcome.allCriticalRead ||
                  !outcome.journalRead) {
                setJournalRestoreFailed(true);
              }
              await _hooks.afterSessionRestoredWithOutcome?.call(
                outcome,
                stillFenced,
              );
            }
          }
        } on Object catch (error) {
          debugPrint(
            '[AssignmentStore] unfreezeAfterDismiss: ${error.runtimeType}',
          );
        }
      }
      _hooks.onCloudCheckpointRecoveryCleared?.call();
    });
    _publish();
    return dismissed;
  }

  Future<void> restoreSession() async {
    final previousAccount = _account;
    final previousAuthenticated = _authenticated;
    _hooks.clearServiceWarnings?.call();
    _recoveryWarnings.clear();
    _nativeReminderAvailable =
        nativeReminderDeliveryEnabled &&
        await _backgroundReminderGateway.isAvailable();
    _accountSessionRepository.crossEngineLockEnabled = _nativeReminderAvailable;
    var restoreOutcome = AccountRestoreOutcome.allFailed;
    var nativeOrIdentityFailed = false;
    var activationFailed = false;
    try {
      _account = await sessionStore.readChaoxingAccount();
      _authenticated = _account?.trim().isNotEmpty == true;
      _accountHash = _authenticated ? AccountIdentity.hash(_account!) : null;
      if ((previousAccount != null || previousAuthenticated) &&
          (previousAccount != _account ||
              previousAuthenticated != _authenticated)) {
        _epoch++;
      }
    } catch (error, stack) {
      nativeOrIdentityFailed = true;
      _account = null;
      _accountHash = null;
      _authenticated = false;
      _nativeSessionEpoch = 0;
      if (previousAccount != null || previousAuthenticated) {
        _epoch++;
      }
      _hooks.resetAccountMemoryState?.call();
      _warningLogger?.call(
        'session',
        'restore_identity',
        'Local login state could not be read',
        stack,
      );
      debugPrint('[AssignmentStore] restoreIdentity: ${error.runtimeType}');
      _recoveryWarnings.add('本机数据恢复未完成：登录信息暂时无法读取，请重新登录');
      if (_hooks.onAccountRestoreFailed != null) {
        await _hooks.onAccountRestoreFailed!();
      } else {
        await _clearWidgetOnRestoreFailureFallback();
      }
      if (_hooks.restoreAccountDataWithOutcome != null) {
        restoreOutcome = await _hooks.restoreAccountDataWithOutcome!(
          afterBackupImport: false,
          deviceGlobalOnly: true,
        );
      }
    }
    try {
      await _nativeSharedPrefs.consumeNotificationClickMissingMessage(
        onMessageRead: (message) {
          setError(SessionNotificationClickMissingError(message));
        },
      );
    } catch (error) {
      debugPrint(
        '[AssignmentStore] restoreNotificationClickMissing: ${error.runtimeType}',
      );
    }
    try {
      if (_authenticated && !nativeOrIdentityFailed) {
        if (_nativeReminderAvailable) {
          _nativeSessionEpoch = await _backgroundReminderGateway
              .ensureActiveAccount(_accountHash!);
          await _hooks.prepareReminderHistorySession?.call();
        }
      }
    } catch (error, stack) {
      nativeOrIdentityFailed = true;
      _warningLogger?.call(
        'session',
        'restore_account',
        'Local account recovery failed',
        stack,
      );
      debugPrint('[AssignmentStore] restoreAccount: ${error.runtimeType}');
      _authenticated = false;
      _recoveryWarnings.add('账号本机记录暂时无法恢复，请重新登录后重试');
      if (_hooks.onAccountRestoreFailed != null) {
        await _hooks.onAccountRestoreFailed!();
      } else {
        await _clearWidgetOnRestoreFailureFallback();
      }
      if (_hooks.restoreAccountDataWithOutcome != null) {
        restoreOutcome = await _hooks.restoreAccountDataWithOutcome!(
          afterBackupImport: false,
          deviceGlobalOnly: true,
        );
      }
    }
    if (_authenticated && !nativeOrIdentityFailed) {
      try {
        await _accountSessionRepository.activateAccount(
          _account!,
          previousAccount: _account,
        );
      } catch (error, stack) {
        activationFailed = true;
        _warningLogger?.call(
          'session',
          'restore_account_activation',
          'Local account activation fenced during restore',
          stack,
        );
        debugPrint(
          '[AssignmentStore] restoreAccountActivation: ${error.runtimeType}',
        );
        _hooks.resetAccountMemoryState?.call();
        _recoveryWarnings.add('账号本机记录待恢复或已冻结，请先核对恢复副本后再重试');
        if (_hooks.restoreAccountDataWithOutcome != null) {
          restoreOutcome = await _hooks.restoreAccountDataWithOutcome!(
            afterBackupImport: false,
            deviceGlobalOnly: true,
          );
        }
        setJournalRestoreFailed(true);
      }
    }
    final fenced =
        !nativeOrIdentityFailed &&
        await _accountSessionRepository.checkActiveScopeFence();
    if (!nativeOrIdentityFailed && !activationFailed) {
      try {
        if (_hooks.restoreAccountDataWithOutcome != null) {
          restoreOutcome = await _hooks.restoreAccountDataWithOutcome!(
            afterBackupImport: false,
            deviceGlobalOnly: fenced,
          );
        } else if (!fenced && _hooks.restoreAccountData != null) {
          final healthy = await _hooks.restoreAccountData!(
            afterBackupImport: false,
          );
          restoreOutcome = AccountRestoreOutcome(
            allCriticalRead: healthy,
            reminderSettingsRead: healthy,
            backgroundSettingsRead: healthy,
            notebookRead: healthy,
            journalRead: healthy,
            dataHealthy: healthy,
          );
        } else if (!fenced) {
          restoreOutcome = AccountRestoreOutcome.allHealthy;
        }
        if (fenced && _authenticated) {
          _recoveryWarnings.add('账号本机记录待恢复或已冻结，请先核对恢复副本后再重试');
          setJournalRestoreFailed(true);
        }
      } catch (error, stack) {
        _warningLogger?.call(
          'session',
          'restore_account',
          'Local account recovery failed',
          stack,
        );
        debugPrint('[AssignmentStore] restoreAccount: ${error.runtimeType}');
        _authenticated = false;
        _recoveryWarnings.add('账号本机记录暂时无法恢复，请重新登录后重试');
        if (_hooks.onAccountRestoreFailed != null) {
          await _hooks.onAccountRestoreFailed!();
        } else {
          await _clearWidgetOnRestoreFailureFallback();
        }
      }
    }
    try {
      _displayName = await sessionStore.readChaoxingDisplayName();
      _avatarUrl = await sessionStore.readChaoxingAvatarUrl();
      _needsProfileRecovery =
          _authenticated && (_displayName == null || _avatarUrl == null);
    } catch (error) {
      debugPrint('[AssignmentStore] restoreProfile: ${error.runtimeType}');
      _recoveryWarnings.add('个人资料暂时无法恢复，不影响重新登录和读取作业');
    }
    final finalFenced = !_authenticated ? false : fenced;
    if (_hooks.afterSessionRestoredWithOutcome != null) {
      await _hooks.afterSessionRestoredWithOutcome!(
        restoreOutcome,
        finalFenced,
      );
    } else if (!finalFenced) {
      await _hooks.afterSessionRestored?.call();
    }
    _publish();
  }

  Future<void> _clearWidgetOnRestoreFailureFallback() async {
    widgetSnapshotService.clock = _clock;
    widgetSnapshotService.courseworkState = const LocalCourseworkState.empty();
    widgetSnapshotService.termCatalog = null;
    if (manageBackgroundSchedule) {
      try {
        final range =
            _hooks.readWidgetRange?.call() ??
            const DisplayPreferences().widgetRange;
        await widgetSnapshotService.saveAssignmentsForContext(
          const <Assignment>[],
          authenticated: false,
          range: range,
        );
      } catch (widgetError) {
        debugPrint(
          '[WidgetSnapshot] restore_clear: ${widgetError.runtimeType}',
        );
      }
    }
  }

  Future<void> loginChaoxing({
    required String account,
    required String password,
    required bool agreementAccepted,
  }) async {
    if (_loginRunning) return;
    if (!agreementAccepted) {
      setError(const SessionAgreementRequiredError());
      _publish();
      return;
    }
    final loginTiming = SyncTimingRecorder(SyncTimingMode.postLoginAll);
    _loginRunning = true;
    final generation = ++_epoch;
    syncContextNotifierOnly();
    _hooks.onLoginStarting?.call();
    ({AssignmentSyncScope scope, bool preferIncrementalDetails})? syncPlan;
    _chaoxingClient.deferProfile = true;
    try {
      await _runSessionOperation(() async {
        if (generation != _epoch || _disposed) return;
        final ChaoxingLoginResult result;
        try {
          result = await loginTiming.run(
            () => _chaoxingClient.login(account: account, password: password),
          );
        } on Object catch (_, stack) {
          if (generation == _epoch && !_disposed) {
            _warningLogger?.call(
              'session',
              'login_request',
              'Login request failed',
              stack,
            );
          }
          rethrow;
        }
        if (generation != _epoch || _disposed) {
          _chaoxingClient.clearSession();
          return;
        }
        if (!result.success) {
          _warningLogger?.call(
            'session',
            'login_rejected',
            'Login was rejected',
            null,
          );
          _chaoxingClient.clearSession();
          throw StateError(result.message ?? '登录失败');
        }
        final oldAccount = _account;
        final oldAccountHash = _accountHash;
        final oldNativeEpoch = _nativeSessionEpoch;
        final transition = AssignmentSessionTransition(
          account: account,
          previousAccount: oldAccount,
          previousAccountHash: oldAccountHash,
          previousNativeEpoch: oldNativeEpoch,
        );
        final normalizedAccount = transition.account;
        final newAccountHash = transition.accountHash;
        String? oldPassword;
        if (oldAccount != null) {
          try {
            oldPassword = await sessionStore.readChaoxingPassword();
          } on Object {
            /* A damaged old credential must not block reauthentication. */
          }
          if (generation != _epoch || _disposed) {
            _chaoxingClient.clearSession();
            return;
          }
        }
        final oldName = _displayName;
        final oldAvatar = _avatarUrl;
        var nativeSwitched = false;
        var repositoryActivated = false;
        var repositoryActivationAttempted = false;
        try {
          if (_nativeReminderAvailable) {
            try {
              final nativeEpoch = transition.keepsNativeAccount
                  ? await _backgroundReminderGateway.rotateSessionEpoch(
                      newAccountHash,
                    )
                  : await _backgroundReminderGateway.switchAccount(
                      previousAccountHash: transition.nativeSwitchSourceHash,
                      accountHash: newAccountHash,
                    );
              if (nativeEpoch <= 0) {
                throw StateError('原生会话代次无效');
              }
              _nativeSessionEpoch = nativeEpoch;
              _accountHash = newAccountHash;
              nativeSwitched = true;
            } on Object catch (error) {
              // The server accepted the login, but native reminder state did not
              // follow. Do not commit the new local identity with split ownership.
              _chaoxingClient.clearSession();
              throw StateError('原生提醒账号切换失败，登录未完成：$error');
            }
            if (generation != _epoch || _disposed) {
              throw const LoginInterruptedException();
            }
          }
          if (transition.changesLocalAccount) {
            // Full privacy cleanup also removes delivered notifications that
            // are no longer pending and have no v2 active-ID manifest.
            await _hooks.cancelPrivateNotifications?.call();
            if (generation != _epoch || _disposed) {
              throw const LoginInterruptedException();
            }
            if (_hooks.clearWidgetForAccountTransition != null) {
              await _hooks.clearWidgetForAccountTransition!();
            } else {
              widgetSnapshotService.clock = _clock;
              widgetSnapshotService.courseworkState =
                  const LocalCourseworkState.empty();
              widgetSnapshotService.termCatalog = null;
              final range =
                  _hooks.readWidgetRange?.call() ??
                  const DisplayPreferences().widgetRange;
              await widgetSnapshotService.saveAssignmentsForContext(
                const <Assignment>[],
                authenticated: false,
                range: range,
              );
            }
            if (generation != _epoch || _disposed) {
              throw const LoginInterruptedException();
            }
          }
          var enteredTargetBlockedFence = false;
          repositoryActivationAttempted = true;
          try {
            await _accountSessionRepository.activateAccount(
              normalizedAccount,
              previousAccount: oldAccount,
            );
            repositoryActivated = true;
          } on QuarantineSlotFullException catch (error) {
            if (error.blockedOwnerHash != newAccountHash) rethrow;
            enteredTargetBlockedFence = true;
          }
          if (generation != _epoch || _disposed) {
            throw const LoginInterruptedException();
          }
          await sessionStore.saveChaoxingAccount(
            account: normalizedAccount,
            password: password,
            displayName: result.displayName,
            avatarUrl: result.avatarUrl,
          );
          if (enteredTargetBlockedFence) {
            await _accountSessionRepository
                .deactivateActiveScopePreservingRecords();
          }
        } on Object catch (error, stack) {
          if (error is! LoginInterruptedException) {
            _warningLogger?.call(
              'session',
              'login_commit',
              'Local account activation failed',
              stack,
            );
          }
          // The server has already authenticated the new account. A local
          // rollback must also invalidate those cookies before any old-account sync.
          _chaoxingClient.clearSession();
          try {
            final rollback = transition.rollback(
              nativeSwitched: _nativeReminderAvailable && nativeSwitched,
              previousPassword: oldPassword,
            );
            switch (rollback.native) {
              case NativeLoginRollback.none:
                break;
              case NativeLoginRollback.keepRotatedEpoch:
                _accountHash = oldAccountHash;
              case NativeLoginRollback.switchBack:
                _nativeSessionEpoch = await _backgroundReminderGateway
                    .switchAccount(
                      previousAccountHash: newAccountHash,
                      accountHash: oldAccountHash!,
                    );
                _accountHash = oldAccountHash;
              case NativeLoginRollback.clearNewAccount:
                await _backgroundReminderGateway.clearActiveAccount(
                  newAccountHash,
                  expectedSessionEpoch: _nativeSessionEpoch,
                );
                _accountHash = null;
                _nativeSessionEpoch = 0;
            }
            if (repositoryActivated ||
                (repositoryActivationAttempted &&
                    !await _accountSessionRepository.checkActiveScopeFence())) {
              if (oldAccount != null) {
                await _accountSessionRepository.activateAccount(oldAccount);
              } else {
                await _accountSessionRepository
                    .deactivateActiveScopePreservingRecords();
              }
            }
            final credentials = rollback.credentials;
            if (credentials != null) {
              await sessionStore.saveChaoxingAccount(
                account: credentials.account,
                password: credentials.password,
                displayName: oldName,
                avatarUrl: oldAvatar,
              );
            } else {
              await sessionStore.clearAuthentication();
            }
            if (!_disposed &&
                _nativeReminderAvailable &&
                nativeSwitched &&
                _authenticated &&
                _accountHash != null &&
                _nativeSessionEpoch > 0) {
              await _hooks.prepareReminderHistorySession?.call();
            } else if (_nativeReminderAvailable && nativeSwitched) {
              _hooks.clearReminderHistorySessionState?.call();
            }
          } on Object {
            _authenticated = false;
            _account = null;
            _hooks.clearReminderHistorySessionState?.call();
            _hooks.resetAccountMemoryState?.call();
            try {
              await sessionStore.clearAuthentication();
            } on Object {
              /* Already failed closed. */
            }
            if (!_disposed) {
              await _hooks.afterAssignmentsChanged?.call(updateWidget: true);
            }
          }
          if (error is LoginInterruptedException) return;
          rethrow;
        }
        // The account and credentials are committed at this point.
        if (transition.releasesPreviousFiles) {
          await personalFileService.releaseAll();
          try {
            await manualAttachmentService.deleteAllAttachments();
          } catch (error) {
            debugPrint(
              '[ManualAttachment] switch_cleanup: ${error.runtimeType}',
            );
          }
        }
        if (generation != _epoch || _disposed) {
          _chaoxingClient.clearSession();
          return;
        }
        if (transition.changesLocalAccount) {
          await sessionStore.clearWebSession();
          if (generation != _epoch || _disposed) {
            _chaoxingClient.clearSession();
            return;
          }
          _chaoxingClient.previousAssignments = <String, Assignment>{};
          _chaoxingClient.trackedActivityIds = <String>{};
        }
        _recoveryWarnings.clear();
        _account = normalizedAccount;
        _accountHash = newAccountHash;
        _authenticated = true;
        String? historyRetireWarning;
        if (_nativeReminderAvailable) {
          if (transition.retiresPreviousHistory &&
              _hooks.retireReminderHistoryBeforeLogout != null) {
            historyRetireWarning =
                await _hooks.retireReminderHistoryBeforeLogout!(
                  oldAccountHash!,
                  oldNativeEpoch,
                );
            if (generation != _epoch || _disposed) {
              _chaoxingClient.clearSession();
              return;
            }
          }
          await _hooks.prepareReminderHistorySession?.call();
          if (generation != _epoch || _disposed) {
            _chaoxingClient.clearSession();
            return;
          }
        }
        final deferred =
            _hooks.deferRestoreToPendingCloudPublication?.call(
              newAccountHash,
            ) ??
            false;
        final fenced = await _accountSessionRepository.checkActiveScopeFence();
        var loginOutcome = AccountRestoreOutcome.allHealthy;
        if (!deferred) {
          if (_hooks.restoreAccountDataWithOutcome != null) {
            loginOutcome = await _hooks.restoreAccountDataWithOutcome!(
              afterBackupImport: false,
              deviceGlobalOnly: fenced,
            );
          } else if (!fenced && _hooks.restoreAccountData != null) {
            final healthy = await _hooks.restoreAccountData!(
              afterBackupImport: false,
            );
            loginOutcome = AccountRestoreOutcome(
              allCriticalRead: healthy,
              reminderSettingsRead: healthy,
              backgroundSettingsRead: healthy,
              notebookRead: healthy,
              journalRead: healthy,
              dataHealthy: healthy,
            );
          }
        }
        if (generation != _epoch || _disposed) {
          _chaoxingClient.clearSession();
          return;
        }
        if (historyRetireWarning != null) {
          _recoveryWarnings.add(historyRetireWarning);
        }
        _displayName = result.displayName;
        _avatarUrl = result.avatarUrl;
        _agreementAccepted = true;
        _authenticated = true;
        if (fenced) {
          setJournalRestoreFailed(true);
          _recoveryWarnings.add('账号本机记录待恢复或已冻结，已暂缓同步与提醒迁移');
        }
        if (_hooks.afterLoginCommittedWithOutcome != null) {
          await _hooks.afterLoginCommittedWithOutcome!(loginOutcome, fenced);
        } else if (!fenced) {
          await _hooks.afterLoginCommitted?.call();
        }
        syncPlan =
            (fenced || !loginOutcome.allCriticalRead || _journalRestoreFailed)
            ? null
            : AssignmentSessionCoordinator.planPostLoginSync(
                changesLocalAccount: transition.changesLocalAccount,
                hasLocalAssignments:
                    _hooks.hasLocalAssignments?.call() ?? false,
              );
      });
    } finally {
      _loginRunning = false;
      syncContextNotifierOnly();
      if (_hooks.hasPendingCloudPublication?.call() == true &&
          _hooks.republishCloudStateIfPending != null) {
        await _operationQueue.enqueue(_hooks.republishCloudStateIfPending!);
      }
      if (_reminderReplanAccountHash != null) {
        await _operationQueue.enqueue(() async {
          if (!_authenticated ||
              _accountHash != _reminderReplanAccountHash ||
              (_hooks.hasPendingCloudPublication?.call() == true) ||
              _loginRunning) {
            return;
          }
          final session = captureSnapshot();
          await _hooks.afterAssignmentsChanged?.call(updateWidget: true);
          if (isSessionCurrent(session)) _reminderReplanAccountHash = null;
        });
      }
    }
    final plan = syncPlan;
    if (plan != null &&
        _authenticated &&
        !_disposed &&
        generation == _epoch &&
        _hooks.startPostLoginSync != null) {
      if (plan.preferIncrementalDetails) {
        loginTiming.mode = SyncTimingMode.postLoginQuick;
      }
      loginTiming.milestone(SyncTimingMilestone.loginAuthMs);
      final initialAllTerms =
          plan.scope == AssignmentSyncScope.all &&
          !plan.preferIncrementalDetails;
      final sync = _hooks.startPostLoginSync!(
        scope: plan.scope,
        preferIncrementalDetails: plan.preferIncrementalDetails,
        loginTiming: loginTiming,
        initialAllTerms: initialAllTerms,
      );
      if (initialAllTerms) {
        // Profile/avatar I/O is outside the coursework read slots.
        unawaited(
          sync.then((_) async {
            if (!isSessionStateCurrent(epoch: generation) ||
                (_hooks.shouldSkipPostLoginProfileHydration?.call() ?? false)) {
              return;
            }
            await hydrateProfile(generation);
          }),
        );
      } else {
        unawaited(sync);
        unawaited(hydrateProfile(generation));
      }
    }
  }

  Future<void> hydrateProfile(int generation) async {
    if (!_chaoxingClient.canHydrateProfile) return;
    try {
      final profile = await _chaoxingClient.loadProfile();
      if (!isSessionStateCurrent(epoch: generation)) return;
      await _operationQueue.enqueue(() async {
        if (!isSessionStateCurrent(epoch: generation)) return;
        final password = await sessionStore.readChaoxingPassword();
        if (password == null || generation != _epoch) return;
        final name = profile.displayName ?? _displayName;
        final avatar = profile.avatarUrl ?? _avatarUrl;
        await sessionStore.saveChaoxingAccount(
          account: _account!,
          password: password,
          displayName: name,
          avatarUrl: avatar,
        );
        _displayName = name;
        _avatarUrl = avatar;
        if (!_disposed) _publish();
      });
    } on Object {
      /* Optional profile loading must not prevent homework access. */
    }
  }

  /// Re-authenticates the active account using stored credentials and persists
  /// recovered profile metadata without exposing [sessionStore] outside the
  /// session domain.
  Future<void> refreshChaoxingSession({int? syncOperation}) =>
      SyncTimingRecorder.measure(SyncTimingStage.reauth, () async {
        final generation = _epoch;
        bool sessionIsCurrent({String? account}) => isSessionStateCurrent(
          epoch: generation,
          account: account,
          checkAccount: account != null,
          expectedAuthenticated: null,
          syncOperation: syncOperation,
        );

        if (!sessionIsCurrent()) return;
        final resolvedAccount =
            _account ?? await sessionStore.readChaoxingAccount();
        if (!sessionIsCurrent()) return;
        final password = await sessionStore.readChaoxingPassword();
        if (!sessionIsCurrent()) return;
        if (resolvedAccount == null ||
            resolvedAccount.trim().isEmpty ||
            password == null ||
            password.isEmpty) {
          return;
        }
        // Restored sessions also skip optional profile/avatar requests. A
        // profile challenge must not prevent the authenticated course request
        // from running.
        _chaoxingClient.deferProfile = true;
        final ChaoxingLoginResult result;
        try {
          result = await _chaoxingClient.login(
            account: resolvedAccount,
            password: password,
          );
        } on Object {
          if (sessionIsCurrent()) rethrow;
          _chaoxingClient.clearSession();
          return;
        }
        if (!sessionIsCurrent()) {
          _chaoxingClient.clearSession();
          return;
        }
        if (!result.success) {
          if (result.issue case final issue?) {
            throw SyncReadException(issue);
          }
          throw StateError(result.message ?? '登录失败');
        }
        _account = resolvedAccount;
        if (result.displayName != null || result.avatarUrl != null) {
          final nextDisplayName =
              result.displayName ??
              _displayName ??
              await sessionStore.readChaoxingDisplayName();
          if (!sessionIsCurrent(account: resolvedAccount)) return;
          final nextAvatarUrl =
              result.avatarUrl ??
              _avatarUrl ??
              await sessionStore.readChaoxingAvatarUrl();
          if (!sessionIsCurrent(account: resolvedAccount)) return;
          await sessionStore.saveChaoxingAccount(
            account: resolvedAccount,
            password: password,
            displayName: nextDisplayName,
            avatarUrl: nextAvatarUrl,
          );
          if (!sessionIsCurrent(account: resolvedAccount)) return;
          _displayName = nextDisplayName;
          _avatarUrl = nextAvatarUrl;
        }
        syncContextNotifierOnly();
      });

  Future<BackupSnapshot> createBackupSnapshot(String account) =>
      _accountSessionRepository.createBackupSnapshot(account);

  Future<void> validateBackupOwner(BackupSnapshot snapshot, String account) =>
      _accountSessionRepository.validateBackupOwner(snapshot, account);

  Future<bool> restoreLocalBackup(BackupSnapshot snapshot) async {
    final generation = _epoch;
    final currentAccount = AssignmentSessionCoordinator.backupRestoreAccount(
      account: _account,
      authenticated: _authenticated,
    );
    if (currentAccount == null) return false;
    var restored = false;
    await _runSessionOperation(() async {
      if (!isSessionStateCurrent(
        epoch: generation,
        account: currentAccount,
        checkAccount: true,
      )) {
        return;
      }
      final session = captureSnapshot();
      final canCommit = scopedWriteGateFor(session);
      final republished =
          await (_hooks.republishCloudStateIfPending?.call() ??
              Future<bool>.value(true));
      if (!republished || !await canCommit()) return;
      await _hooks.markReminderMutationPending?.call();
      restored = await _accountSessionRepository.restoreBackupSnapshot(
        snapshot,
        currentAccount,
        canCommit: canCommit,
        syncedCourseworkKeys: _hooks.syncedCourseworkKeys == null
            ? null
            : (raw) => _hooks.syncedCourseworkKeys!(session, raw),
      );
      if (!restored) return;
      final previousNotebook = _hooks.readCurrentNotebook?.call();
      if (!isSessionStateCurrent(
        epoch: generation,
        account: currentAccount,
        checkAccount: true,
      )) {
        _hooks.markCloudPublication?.call(
          session.accountHash,
          refreshAll: true,
          reloadAccount: true,
          previousNotebook: previousNotebook,
        );
        return;
      }
      _hooks.clearReturnCheckAfterBackupRestore?.call();
      final reloaded =
          await (_hooks.restoreAccountData?.call(afterBackupImport: true) ??
              Future<bool>.value(true));
      if (!reloaded || !isSessionCurrent(session)) {
        _hooks.markCloudPublication?.call(
          session.accountHash,
          refreshAll: true,
          reloadAccount: true,
          retryBackupReload: isSessionCurrent(session),
          previousNotebook: previousNotebook,
        );
      }
    });
    return restored;
  }

  Future<void> logout() async {
    final logoutGen = ++_epoch;
    _hooks.onLogoutImmediateReset?.call();
    await _runSessionOperation(() async {
      if (logoutGen != _epoch || _disposed) return;
      final outgoingAccountHash = _accountHash;
      final outgoingSessionEpoch = _nativeSessionEpoch;
      String? historyLogoutWarning;
      String? widgetLogoutWarning;
      String? cloudLogoutWarning;
      if (_nativeReminderAvailable && outgoingAccountHash != null) {
        if (_hooks.retireReminderHistoryBeforeLogout != null) {
          historyLogoutWarning =
              await _hooks.retireReminderHistoryBeforeLogout!(
                outgoingAccountHash,
                outgoingSessionEpoch,
              );
        }
        if (logoutGen != _epoch || _disposed) return;
        try {
          await _backgroundReminderGateway.clearActiveAccount(
            outgoingAccountHash,
            expectedSessionEpoch: outgoingSessionEpoch,
          );
        } on Object {
          if (logoutGen != _epoch || _disposed) return;
          // Local identity removal must still complete. Keep the old account
          // hash so the native cleanup can be retried without account identity.
          try {
            await _hooks.recordFailedNativeLogoutCleanup?.call(
              outgoingAccountHash,
            );
          } catch (persistError) {
            if (logoutGen == _epoch && !_disposed) {
              setError(
                SessionNativeCleanupPersistError(persistError.toString()),
              );
            }
          }
          if (logoutGen != _epoch || _disposed) return;
          _hooks.markPrivacyCleanupPending?.call();
        }
        if (logoutGen != _epoch || _disposed) return;
      }
      _accountHash = null;
      _nativeSessionEpoch = 0;
      widgetSnapshotService.clock = _clock;
      widgetSnapshotService.courseworkState =
          const LocalCourseworkState.empty();
      widgetSnapshotService.termCatalog = null;
      try {
        final range =
            _hooks.readWidgetRange?.call() ??
            const DisplayPreferences().widgetRange;
        await _accountSessionRepository.runSerializedSideEffect(
          () => widgetSnapshotService.saveAssignmentsForContext(
            const <Assignment>[],
            authenticated: false,
            range: range,
          ),
          canCommit: () async => logoutGen == _epoch && !_disposed,
        );
      } on StaleSessionWriteException {
        if (logoutGen != _epoch || _disposed) return;
        widgetLogoutWarning = '退出时未能确认小组件内容已清除';
      } catch (error) {
        debugPrint('[WidgetSnapshot] logout: ${error.runtimeType}');
        widgetLogoutWarning = '退出时未能确认小组件内容已清除';
      }
      if (logoutGen != _epoch || _disposed) return;
      try {
        await _hooks.cancelPrivateNotifications?.call();
      } on Object {
        if (logoutGen != _epoch || _disposed) return;
        // Logout must still remove the local identity. Keep cleanup pending so
        // a later refresh or app start can retry cancellable notifications.
        _hooks.markPrivacyCleanupPending?.call();
      }
      if (logoutGen != _epoch || _disposed) return;
      await personalFileService.releaseAll();
      if (logoutGen != _epoch || _disposed) return;
      try {
        await manualAttachmentService.deleteAllAttachments();
      } catch (error) {
        debugPrint('[ManualAttachment] logout_cleanup: ${error.runtimeType}');
      }
      if (logoutGen != _epoch || _disposed) return;
      _chaoxingClient.clearSession();
      _chaoxingClient.previousAssignments = <String, Assignment>{};
      _chaoxingClient.trackedActivityIds = <String>{};
      await _accountSessionRepository.clearOnLogout(
        revokeCredentials: () async {
          if (logoutGen != _epoch || _disposed) return false;
          try {
            await sessionStore.clear();
          } on CloudSyncKeyCleanupException {
            // Retry only on explicit logout, while the same account is current.
            cloudLogoutWarning = '账号已退出，但云同步恢复码清理未完成。可在下次主动退出时重试。';
          }
          return logoutGen == _epoch && !_disposed;
        },
      );
      if (logoutGen != _epoch || _disposed) return;
      if (!_accountSessionRepository.hasActiveScopeFence) {
        try {
          await _reminderSettingsDirectWrites.clearOffsets(
            canCommit: () async => logoutGen == _epoch && !_disposed,
          );
        } on StaleSessionWriteException {
          if (logoutGen != _epoch || _disposed) return;
        }
      }
      if (logoutGen != _epoch || _disposed) return;
      _authenticated = false;
      _account = null;
      _agreementAccepted = false;
      _needsProfileRecovery = false;
      _displayName = null;
      _avatarUrl = null;
      clearError();
      _hooks.clearServiceWarnings?.call();
      _recoveryWarnings.clear();
      _accountSessionRepository.recoveryWarning = null;
      _hooks.resetAccountMemoryState?.call();
      await _hooks.reconcileBackgroundControls?.call();
      if (logoutGen != _epoch || _disposed) return;
      await _hooks.afterAssignmentsChanged?.call(updateWidget: false);
      if (logoutGen != _epoch || _disposed) return;
      if (widgetLogoutWarning != null) {
        _hooks.addServiceWarning?.call(widgetLogoutWarning);
      }
      if (historyLogoutWarning != null) {
        _hooks.addServiceWarning?.call(historyLogoutWarning);
      }
      var finalLogoutWarning = AssignmentSessionCoordinator.logoutError(
        serviceWarnings: _hooks.readServiceWarnings?.call() ?? const <String>[],
        historyWarning: historyLogoutWarning,
        nativeCleanupPending:
            _hooks.hasPendingNativeCleanupAccounts?.call() ?? false,
        currentError: errorMessage,
      );
      if (cloudLogoutWarning case final warning?) {
        finalLogoutWarning = <String>[
          if (finalLogoutWarning != null) finalLogoutWarning,
          warning,
        ].join('\n');
      }
      setError(
        finalLogoutWarning == null
            ? null
            : SessionLogoutWarningError(finalLogoutWarning),
      );
    });
  }

  Future<void> purgeLegacyHistoricalSweepKeysIfAuthenticated() async {
    final activeAccount = _account;
    if (_authenticated && activeAccount != null) {
      try {
        await _accountSessionRepository.purgeLegacyHistoricalSweepKeys(
          activeAccount,
        );
      } on Object catch (_, stack) {
        unawaited(
          _logRecorder.recordWarning(
            tag: 'session',
            code: 'purge_legacy_sweep',
            message: 'Retired sweep preferences could not be purged',
            stackTrace: stack,
          ),
        );
      }
    }
  }

  Future<void> _runSessionOperation(Future<void> Function() action) =>
      _operationQueue.run(
        action,
        isDisposed: () => _disposed,
        onStart: () {
          clearError();
          _hooks.onQueuedOperationStart?.call();
          _publish();
        },
        onError: (error, stackTrace) async {
          if (error is LoginInterruptedException ||
              error is StaleSessionWriteException) {
            return;
          }
          setError(SessionError.fromException(error));
        },
        onFinally: () {
          _hooks.onQueuedOperationFinally?.call();
          if (!_disposed) _publish();
        },
      );

  SessionContext _buildContext() => SessionContext(
    epoch: _epoch,
    isAuthenticated: _authenticated,
    isLoginRunning: _loginRunning,
    agreementAccepted: _agreementAccepted,
    account: _account,
    accountHash: _accountHash,
    nativeSessionEpoch: _nativeSessionEpoch,
    displayName: _displayName,
    avatarUrl: _avatarUrl,
    nativeReminderAvailable: _nativeReminderAvailable,
    journalRestoreFailed: _journalRestoreFailed,
    recoveryWarnings: List<String>.unmodifiable(_recoveryWarnings),
    error: _error,
  );

  /// Refreshes [contextListenable] to match current internal fields without
  /// triggering [ChangeNotifier] or [authListenable] callbacks.
  void syncContextNotifierOnly() {
    if (_disposed) return;
    _contextNotifier.value = _buildContext();
  }

  /// Evaluates the debounced `(isAuthenticated, epoch, accountHash)` triple and
  /// bumps [authListenable] only when at least one component changed.
  void notifyAuthIfChanged() {
    if (_disposed) return;
    if (_authenticated != _lastNotifiedAuth ||
        _epoch != _lastNotifiedEpoch ||
        _accountHash != _lastNotifiedHash) {
      _lastNotifiedAuth = _authenticated;
      _lastNotifiedEpoch = _epoch;
      _lastNotifiedHash = _accountHash;
      _authNotifier.value++;
    }
  }

  void _publish() {
    if (_disposed) return;
    _contextNotifier.value = _buildContext();
    super.notifyListeners();
    if (_hooks.onPublish != null) {
      try {
        _hooks.onPublish!();
      } finally {
        notifyAuthIfChanged();
      }
    } else {
      notifyAuthIfChanged();
    }
  }

  /// Marks this controller disposed prior to tearing down cross-domain timers
  /// or active requests during aggregate teardown.
  void markDisposing() {
    _disposed = true;
  }

  @override
  void dispose() {
    _disposed = true;
    _epoch++;
    _contextNotifier.dispose();
    _authNotifier.dispose();
    if (_ownsOperationQueue) {
      _operationQueue.dispose();
    }
    super.dispose();
  }
}

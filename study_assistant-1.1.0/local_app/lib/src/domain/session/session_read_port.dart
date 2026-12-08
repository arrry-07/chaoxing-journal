import 'package:flutter/foundation.dart';

import 'session_context.dart';
import 'session_error.dart';

/// Read-only session and write-guard port consumed by sibling domain
/// controllers (`SyncController`, `ReminderController`, `PersonalController`,
/// `CloudSyncController`) and UI scope readers.
///
/// Session identity (`epoch`, `isAuthenticated`, `account`, `accountHash`,
/// `nativeSessionEpoch`) is mutated exclusively by `SessionController`.
abstract interface class SessionReadPort {
  ValueListenable<SessionContext> get contextListenable;

  /// Fires only when `isAuthenticated`, `epoch`, or `accountHash` changes at a
  /// publication boundary so `GoRouter.refreshListenable` never re-evaluates
  /// redirects on filter, plan, or progress ticks.
  Listenable get authListenable;

  SessionContext get context;

  int get epoch;
  bool get isDisposed;
  bool get isAuthenticated;
  bool get isLoginRunning;
  bool get agreementAccepted;
  String? get account;
  String? get accountHash;
  int get nativeSessionEpoch;
  String? get displayName;
  String? get avatarUrl;
  String get profileDisplayName;
  bool get nativeReminderAvailable;
  bool get journalRestoreFailed;
  List<String> get recoveryWarnings;
  SessionError? get error;
  String? get errorMessage;

  SessionSnapshot captureSnapshot({int? syncOperation});

  bool isSessionStateCurrent({
    required int epoch,
    String? account,
    bool checkAccount = false,
    String? accountHash,
    bool checkAccountHash = false,
    bool? expectedAuthenticated = true,
    bool requireNotDisposed = true,
    int? syncOperation,
  });

  bool isSessionCurrent(SessionSnapshot snap);

  bool ownsAuthenticatedSession(int epoch, String? account);

  /// Account-scoped write gate enforcing P3 §2.2 Row 1:
  /// 1. Validates in-memory `isSessionCurrent(snap)` (and optional
  ///    [domainPredicate]).
  /// 2. Consults `BackgroundReminderGateway.isSessionCurrent` ONLY when ALL
  ///    four preconditions hold: `nativeReminderAvailable`,
  ///    `snap.authenticated`, `snap.accountHash != null`, and
  ///    `snap.sessionEpoch > 0`.
  /// 3. Re-validates `isSessionCurrent(snap)` (and [domainPredicate]) after
  ///    awaiting the native check.
  Future<bool> Function() scopedWriteGateFor(
    SessionSnapshot snap, {
    bool Function()? domainPredicate,
  });

  Future<T> runSerializedSideEffect<T>(
    SessionSnapshot snap,
    Future<T> Function() action, {
    String rejectedMessage = '账号会话已变化，旧写入已拒绝提交',
  });
}

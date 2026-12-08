import 'package:flutter/foundation.dart';

import 'session_error.dart';

/// Point-in-time session capture passed into async write guards so delayed I/O
/// or cross-engine callbacks reject stale account / epoch / sync writes.
@immutable
class SessionSnapshot {
  const SessionSnapshot({
    required this.generation,
    required this.account,
    required this.authenticated,
    required this.accountHash,
    required this.sessionEpoch,
    this.syncOperation,
  });

  /// Monotonic local session epoch (`_generation` in pre-P3 baseline).
  final int generation;
  final String? account;
  final bool authenticated;
  final String? accountHash;
  final int sessionEpoch;
  final int? syncOperation;

  int get epoch => generation;

  SessionSnapshot withoutSyncOperation() => SessionSnapshot(
    generation: generation,
    account: account,
    authenticated: authenticated,
    accountHash: accountHash,
    sessionEpoch: sessionEpoch,
  );

  @override
  bool operator ==(Object other) =>
      other is SessionSnapshot &&
      other.generation == generation &&
      other.account == account &&
      other.authenticated == authenticated &&
      other.accountHash == accountHash &&
      other.sessionEpoch == sessionEpoch &&
      other.syncOperation == syncOperation;

  @override
  int get hashCode => Object.hash(
    generation,
    account,
    authenticated,
    accountHash,
    sessionEpoch,
    syncOperation,
  );
}

/// Immutable read-only projection of the current account session state.
@immutable
class SessionContext {
  SessionContext({
    this.epoch = 0,
    this.isAuthenticated = false,
    this.isLoginRunning = false,
    this.agreementAccepted = false,
    this.account,
    this.accountHash,
    this.nativeSessionEpoch = 0,
    this.displayName,
    this.avatarUrl,
    this.nativeReminderAvailable = false,
    this.journalRestoreFailed = false,
    List<String> recoveryWarnings = const <String>[],
    this.error,
  }) : recoveryWarnings = recoveryWarnings.isEmpty
           ? const <String>[]
           : List<String>.unmodifiable(recoveryWarnings);

  const SessionContext._()
    : epoch = 0,
      isAuthenticated = false,
      isLoginRunning = false,
      agreementAccepted = false,
      account = null,
      accountHash = null,
      nativeSessionEpoch = 0,
      displayName = null,
      avatarUrl = null,
      nativeReminderAvailable = false,
      journalRestoreFailed = false,
      recoveryWarnings = const <String>[],
      error = null;

  static const SessionContext empty = SessionContext._();

  final int epoch;
  final bool isAuthenticated;
  final bool isLoginRunning;
  final bool agreementAccepted;
  final String? account;
  final String? accountHash;
  final int nativeSessionEpoch;
  final String? displayName;
  final String? avatarUrl;
  final bool nativeReminderAvailable;
  final bool journalRestoreFailed;
  final List<String> recoveryWarnings;
  final SessionError? error;

  String get profileDisplayName {
    final trimmedName = displayName?.trim();
    if (trimmedName != null && trimmedName.isNotEmpty) {
      return trimmedName;
    }
    final trimmedAccount = account?.trim();
    if (trimmedAccount != null && trimmedAccount.isNotEmpty) {
      return trimmedAccount;
    }
    return '同学';
  }

  String? get errorMessage =>
      error == null ? null : DomainErrorMessages.describe(error!);

  @override
  bool operator ==(Object other) =>
      other is SessionContext &&
      other.epoch == epoch &&
      other.isAuthenticated == isAuthenticated &&
      other.isLoginRunning == isLoginRunning &&
      other.agreementAccepted == agreementAccepted &&
      other.account == account &&
      other.accountHash == accountHash &&
      other.nativeSessionEpoch == nativeSessionEpoch &&
      other.displayName == displayName &&
      other.avatarUrl == avatarUrl &&
      other.nativeReminderAvailable == nativeReminderAvailable &&
      other.journalRestoreFailed == journalRestoreFailed &&
      listEquals(other.recoveryWarnings, recoveryWarnings) &&
      other.error == error;

  @override
  int get hashCode => Object.hash(
    epoch,
    isAuthenticated,
    isLoginRunning,
    agreementAccepted,
    account,
    accountHash,
    nativeSessionEpoch,
    displayName,
    avatarUrl,
    nativeReminderAvailable,
    journalRestoreFailed,
    Object.hashAll(recoveryWarnings),
    error,
  );
}

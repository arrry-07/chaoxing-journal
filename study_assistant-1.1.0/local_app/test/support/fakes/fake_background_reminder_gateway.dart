import 'dart:async';

import 'package:journal_core/journal_core.dart';
import 'package:study_assistant_mobile/src/services/background_reminder_gateway.dart';

/// Configurable in-memory fake for [BackgroundReminderGateway] retaining
/// lease/session state and fault-injection hooks (including `writeLeaseGate`).
class FakeBackgroundReminderGateway extends BackgroundReminderGateway {
  FakeBackgroundReminderGateway({
    this.available = true,
    int activeEpoch = 1,
    this.writeLeaseGranted = true,
    this.writeLeaseGate,
    this.onAcquireWriteLease,
    this.onReleaseWriteLease,
    this.onIsSessionCurrent,
    this.onApplyPlan,
    this.onInspectHealth,
  }) : _initialEpoch = activeEpoch;

  bool available;
  final int _initialEpoch;
  final _accountEpochs = <String, int>{};
  bool writeLeaseGranted;
  Completer<void>? writeLeaseGate;

  FutureOr<bool> Function(String owner)? onAcquireWriteLease;
  FutureOr<void> Function(String owner)? onReleaseWriteLease;
  FutureOr<bool> Function(String accountHash, int sessionEpoch)?
  onIsSessionCurrent;
  int isSessionCurrentCalls = 0;
  FutureOr<ReminderPlanApplyResult> Function({
    required String accountHash,
    required int sessionEpoch,
    required AssignmentReminderPlan plan,
    required DateTime completedAt,
    required String? failure,
    required bool syncCompleted,
    required int expectedMutationVersion,
  })?
  onApplyPlan;
  FutureOr<BackgroundReminderHealth> Function({
    required String accountHash,
    required int sessionEpoch,
  })?
  onInspectHealth;

  String? activeAccountHash;
  int mutationVersion = 0;
  bool pendingUpdate = false;
  final List<String> acquiredWriteLeaseOwners = [];
  final List<String> releasedWriteLeaseOwners = [];
  final List<AssignmentReminderPlan> appliedPlans = [];
  final List<String> cancelledAccounts = [];

  @override
  Future<bool> isAvailable() async => available;

  bool _matchesIdentity(String? hash, int epoch) =>
      hash != null &&
      activeAccountHash == hash &&
      epoch > 0 &&
      _accountEpochs[hash] == epoch;

  int get activeEpoch => _accountEpochs[activeAccountHash] ?? _initialEpoch;

  set activeEpoch(int value) => _accountEpochs[activeAccountHash!] = value;

  int _epochFor(String hash) =>
      _accountEpochs.putIfAbsent(hash, () => _initialEpoch);

  @override
  Future<int> ensureActiveAccount(String accountHash) async {
    activeAccountHash = accountHash;
    return _epochFor(accountHash);
  }

  @override
  Future<int> switchAccount({
    required String? previousAccountHash,
    required String accountHash,
  }) async {
    final active = activeAccountHash;
    final previous = active != null && active != accountHash
        ? active
        : previousAccountHash;
    if (previous != null && previous != accountHash) {
      _accountEpochs[previous] = _epochFor(previous) + 1;
      _accountEpochs[accountHash] = _epochFor(accountHash) + 1;
    }
    return ensureActiveAccount(accountHash);
  }

  @override
  Future<int> rotateSessionEpoch(String accountHash) async =>
      _accountEpochs[accountHash] = _epochFor(accountHash) + 1;

  @override
  Future<int> clearActiveAccount(
    String accountHash, {
    required int expectedSessionEpoch,
  }) async {
    if (!_matchesIdentity(accountHash, expectedSessionEpoch)) {
      throw StateError('stale_session');
    }
    return clearNativeAccount(accountHash);
  }

  Future<int> clearNativeAccount(String accountHash) async {
    if (activeAccountHash == accountHash) activeAccountHash = null;
    return _accountEpochs[accountHash] = _epochFor(accountHash) + 1;
  }

  @override
  Future<bool> isSessionCurrent(String accountHash, int sessionEpoch) async {
    isSessionCurrentCalls++;
    if (!_matchesIdentity(accountHash, sessionEpoch)) return false;
    return await onIsSessionCurrent?.call(accountHash, sessionEpoch) ?? true;
  }

  @override
  Future<bool> acquireWriteLease(String owner) async {
    acquiredWriteLeaseOwners.add(owner);
    final gate = writeLeaseGate;
    if (gate != null) {
      await gate.future;
    }
    if (onAcquireWriteLease != null) {
      return await onAcquireWriteLease!(owner);
    }
    return writeLeaseGranted;
  }

  @override
  Future<void> releaseWriteLease(String owner) async {
    releasedWriteLeaseOwners.add(owner);
    if (onReleaseWriteLease != null) {
      await onReleaseWriteLease!(owner);
    }
  }

  @override
  Future<void> updateSettings(
    String accountHash,
    int sessionEpoch,
    BackgroundCheckSettings settings, {
    required bool showDetails,
    bool reconcileSchedules = true,
    bool allowUrgentNightBreakthrough = false,
    String? deadlineChannelId,
  }) async {}

  @override
  Future<void> reconcileDaytimeSchedule({
    required DateTime? targetAt,
    required bool enabled,
    required int intervalMinutes,
  }) async {}

  @override
  Future<SyncLeaseResult> acquireSyncLease({
    required String accountHash,
    required String requestId,
    required DateTime requestedAt,
  }) async => const SyncLeaseResult(
    acquired: true,
    waited: false,
    lastAttemptAt: null,
    lastFullSuccessAt: null,
  );

  @override
  Future<void> releaseSyncLease({
    required String accountHash,
    required String requestId,
  }) async {}

  @override
  Future<ReminderPlanState> loadPlanState({
    required String accountHash,
    required int sessionEpoch,
  }) async => ReminderPlanState(
    accountHash: accountHash,
    sessionEpoch: sessionEpoch,
    baselineCompleted: true,
    baselinedSources: const {'official'},
    knownAssignmentIds: const {},
    sentNewAssignmentIds: const {},
    lastAttemptAt: null,
    lastFullSuccessAt: null,
    pendingUpdate: pendingUpdate,
    mutationVersion: mutationVersion,
  );

  @override
  Future<void> markPendingUpdate({
    required String accountHash,
    required int sessionEpoch,
  }) async {
    pendingUpdate = true;
    mutationVersion++;
  }

  @override
  Future<ReminderPlanApplyResult> applyPlan({
    required String accountHash,
    required int sessionEpoch,
    required AssignmentReminderPlan plan,
    required DateTime completedAt,
    required String? failure,
    required bool syncCompleted,
    required int expectedMutationVersion,
  }) async {
    appliedPlans.add(plan);
    if (onApplyPlan != null) {
      return await onApplyPlan!(
        accountHash: accountHash,
        sessionEpoch: sessionEpoch,
        plan: plan,
        completedAt: completedAt,
        failure: failure,
        syncCompleted: syncCompleted,
        expectedMutationVersion: expectedMutationVersion,
      );
    }
    pendingUpdate = false;
    return ReminderPlanApplyResult(
      scheduledDeadlineCount: plan.deadlineEvents.length,
      pendingNewCount: plan.newEvents.length,
      warning: null,
    );
  }

  @override
  Future<void> recordAttempt({
    required String accountHash,
    required int sessionEpoch,
    required DateTime attemptedAt,
    required bool dataSucceeded,
    required bool fullSucceeded,
    required String? failure,
  }) async {}

  @override
  Future<BackgroundReminderHealth> inspectHealth({
    required String accountHash,
    required int sessionEpoch,
  }) async {
    if (onInspectHealth != null) {
      return await onInspectHealth!(
        accountHash: accountHash,
        sessionEpoch: sessionEpoch,
      );
    }
    return const BackgroundReminderHealth(
      backgroundEnabled: false,
      intervalMinutes: DaytimeCheckPolicy.defaultIntervalMinutes,
      newAssignmentReminderEnabled: false,
      notificationListenerEnabled: false,
      notificationListenerGranted: false,
      nextCheckAt: null,
      pendingNewCount: 0,
      pendingDeadlineCount: 0,
      baselineCompleted: true,
      pendingSignalCount: 0,
      migrationPending: false,
      lastFailure: null,
    );
  }

  @override
  Future<void> cancelAssignmentReminders(String accountHash) async {
    cancelledAccounts.add(accountHash);
  }

  @override
  Future<void> verifyAnonymousReminderPrivacy() async {
    if (activeAccountHash != null) throw StateError('stale_session');
  }

  @override
  Future<void> cancelAssignmentDeliveryKeepEvents(
    String accountHash, {
    required String? activeHash,
    required int activeEpoch,
    required bool clearOldAccount,
  }) async {
    final matches = activeHash == null
        ? activeEpoch == 0
        : _matchesIdentity(activeHash, activeEpoch);
    if (!matches ||
        accountHash.trim().isEmpty ||
        (accountHash != activeHash) != clearOldAccount) {
      throw StateError('stale_session');
    }
    if (clearOldAccount) await clearNativeAccount(accountHash);
    await cancelPrivacyDelivery(accountHash);
  }

  Future<void> cancelPrivacyDelivery(String accountHash) async {
    cancelledAccounts.add(accountHash);
  }
}

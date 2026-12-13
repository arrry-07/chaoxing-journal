import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'package:journal_core/journal_core.dart';
import 'package:journal_data/journal_data.dart';

import '../platform/generated/background_reminders.g.dart';

export 'package:journal_core/journal_core.dart'
    show
        ReminderPlanState,
        TestDeadlineNotificationOutcome,
        TestDeadlineNotificationStatus;

/// A native reminder operation failed after the bridge was reported available.
/// Critical callers must surface this instead of treating a missing result as
/// success (notably [BackgroundReminderGateway.isSessionCurrent] and
/// [BackgroundReminderGateway.applyPlan]).
class BackgroundReminderGatewayException implements Exception {
  const BackgroundReminderGatewayException(this.method, this.cause);

  final String method;
  final Object cause;

  @override
  String toString() => '后台提醒操作失败（$method）：$cause';
}

enum BackgroundSyncTrigger {
  manual,
  daytime,
  notificationSignal,
  foregroundDue,
}

enum NotificationRemoteAuthorization { granted, outsideWindow, stale }

class NotificationRemoteStartContext {
  const NotificationRemoteStartContext({
    required this.accountHash,
    required this.sessionEpoch,
    required this.claimToken,
    required this.workerId,
  });

  final String accountHash;
  final int sessionEpoch;
  final String claimToken;
  final String workerId;
}

class SyncLeaseResult {
  const SyncLeaseResult({
    required this.acquired,
    required this.waited,
    required this.lastAttemptAt,
    required this.lastFullSuccessAt,
  });

  final bool acquired;
  final bool waited;
  final DateTime? lastAttemptAt;
  final DateTime? lastFullSuccessAt;
}

class ReminderPlanApplyResult {
  const ReminderPlanApplyResult({
    required this.scheduledDeadlineCount,
    required this.pendingNewCount,
    required this.warning,
  });

  final int scheduledDeadlineCount;
  final int pendingNewCount;
  final String? warning;
}

class BackgroundReminderHealth {
  const BackgroundReminderHealth({
    required this.backgroundEnabled,
    required this.intervalMinutes,
    required this.newAssignmentReminderEnabled,
    required this.notificationListenerEnabled,
    required this.notificationListenerGranted,
    required this.nextCheckAt,
    required this.pendingNewCount,
    required this.pendingDeadlineCount,
    required this.baselineCompleted,
    required this.pendingSignalCount,
    required this.migrationPending,
    required this.lastFailure,
    this.queryErrors = const [],
  });

  final bool backgroundEnabled;
  final int intervalMinutes;
  final bool newAssignmentReminderEnabled;
  final bool notificationListenerEnabled;
  final bool notificationListenerGranted;
  final DateTime? nextCheckAt;
  final int pendingNewCount;
  final int pendingDeadlineCount;
  final bool baselineCompleted;
  final int pendingSignalCount;
  final bool migrationPending;
  final String? lastFailure;
  final List<String> queryErrors;
}

class BackgroundReminderGateway implements WriteLeasePort {
  const BackgroundReminderGateway({
    BackgroundRemindersHostApi? api,
    this.operationTimeout = const Duration(seconds: 10),
    this.syncLeaseTimeout = const Duration(seconds: 130),
    this.writeLeaseTimeout = const Duration(seconds: 65),
    this.writeLeaseRetryDelay,
  }) : _api = api;

  static final BackgroundRemindersHostApi _defaultApi =
      BackgroundRemindersHostApi();

  final BackgroundRemindersHostApi? _api;
  final Duration operationTimeout;
  final Duration syncLeaseTimeout;
  final Duration writeLeaseTimeout;
  final Duration? writeLeaseRetryDelay;

  BackgroundRemindersHostApi get _hostApi => _api ?? _defaultApi;

  // Keep the const gateway usable in default arguments. Active confirmed write
  // grants stay in [_confirmedWrites]; releases that failed to confirm move to
  // [_pendingReleases] so subsequent releases or bounded retries drain them.
  static final _writeRequests = Expando<Map<String, List<String>>>();
  static final _pendingWriteReleases = Expando<Map<String, List<String>>>();
  static final _drainingWriteReleases = Expando<Map<String, int>>();
  static final _writeReleaseRetryTimers = Expando<Map<String, Timer>>();
  static final _writeReleaseRetryAttempts = Expando<Map<String, int>>();
  static int _requestSequence = 0;
  Map<String, List<String>> get _confirmedWrites =>
      _writeRequests[this] ??= <String, List<String>>{};
  Map<String, List<String>> get _pendingReleases =>
      _pendingWriteReleases[this] ??= <String, List<String>>{};
  Map<String, int> get _drainDepth =>
      _drainingWriteReleases[this] ??= <String, int>{};
  Map<String, Timer> get _retryTimers =>
      _writeReleaseRetryTimers[this] ??= <String, Timer>{};
  Map<String, int> get _retryAttempts =>
      _writeReleaseRetryAttempts[this] ??= <String, int>{};

  Future<bool> isAvailable() async =>
      await _invokeTimed<bool>(
        'ping',
        () => _hostApi.ping(),
        const Duration(seconds: 2),
      ) ??
      false;

  Future<int> ensureActiveAccount(String accountHash) => _epoch(
    'ensureActiveAccount',
    () => _hostApi.ensureActiveAccount(accountHash),
  );

  Future<int> switchAccount({
    required String? previousAccountHash,
    required String accountHash,
  }) => _epoch(
    'switchAccount',
    () => _hostApi.switchAccount(accountHash, previousAccountHash),
  );

  Future<int> rotateSessionEpoch(String accountHash) => _epoch(
    'rotateSessionEpoch',
    () => _hostApi.rotateSessionEpoch(accountHash),
  );

  Future<int> clearActiveAccount(
    String accountHash, {
    required int expectedSessionEpoch,
  }) => _epoch(
    'clearActiveAccount',
    () => _hostApi.clearActiveAccount(accountHash, expectedSessionEpoch),
  );

  Future<int> _epoch(String method, Future<int> Function() action) async {
    final epoch = await _invokeStrict<int>(method, action);
    if (epoch <= 0) {
      throw BackgroundReminderGatewayException(method, '原生会话代次无效');
    }
    return epoch;
  }

  Future<bool> isSessionCurrent(String accountHash, int sessionEpoch) async =>
      await _invokeTimed<bool>(
        'isSessionCurrent',
        () => _hostApi.isSessionCurrent(accountHash, sessionEpoch),
        const Duration(seconds: 10),
      ) ??
      false;

  Future<void> updateSettings(
    String accountHash,
    int sessionEpoch,
    BackgroundCheckSettings settings, {
    required bool showDetails,
    bool reconcileSchedules = true,
    bool allowUrgentNightBreakthrough = false,
    String? deadlineChannelId,
  }) async {
    await _invokeStrictVoid(
      'updateSettings',
      () => _hostApi.updateSettings(
        ReminderSettingsUpdateDto(
          accountHash: accountHash,
          sessionEpoch: sessionEpoch,
          enabled: settings.enabled,
          intervalMinutes: settings.intervalMinutes,
          notificationListenerEnabled: settings.notificationListenerEnabled,
          newAssignmentReminderEnabled: settings.newAssignmentReminderEnabled,
          showDetails: showDetails,
          reconcileSchedules: reconcileSchedules,
          allowUrgentNightBreakthrough: allowUrgentNightBreakthrough,
          deadlineChannelId: deadlineChannelId,
        ),
      ),
    );
  }

  Future<void> reconcileDaytimeSchedule({
    required DateTime? targetAt,
    required bool enabled,
    required int intervalMinutes,
  }) async {
    await _invokeStrictVoid(
      'reconcileDaytimeSchedule',
      () => _hostApi.reconcileDaytimeSchedule(
        targetAt?.toUtc().toIso8601String(),
        enabled,
        intervalMinutes,
      ),
    );
  }

  Future<SyncLeaseResult> acquireSyncLease({
    required String accountHash,
    required String requestId,
    required DateTime requestedAt,
  }) async {
    final requestedAtIso = requestedAt.toUtc().toIso8601String();
    try {
      final value = await _invokeStrict<SyncLeaseAcquisitionDto>(
        'acquireSyncLease',
        () => _hostApi.acquireSyncLease(accountHash, requestId, requestedAtIso),
        timeout: syncLeaseTimeout,
      );
      if (value.acquired &&
          !await _invokeStrict<bool>(
            'confirmSyncLease',
            () => _hostApi.confirmSyncLease(accountHash, requestId),
          )) {
        throw const BackgroundReminderGatewayException(
          'confirmSyncLease',
          '原生租约未确认',
        );
      }
      return SyncLeaseResult(
        acquired: value.acquired,
        waited: value.waited,
        lastAttemptAt: _date(value.lastAttemptAt),
        lastFullSuccessAt: _date(value.lastFullSuccessAt),
      );
    } catch (error, stack) {
      await _cancelUncertainAcquisition(
        'cancelSyncLeaseAcquisition',
        () => _hostApi.cancelSyncLeaseAcquisition(accountHash, requestId),
        error,
      );
      Error.throwWithStackTrace(error, stack);
    }
  }

  Future<void> releaseSyncLease({
    required String accountHash,
    required String requestId,
  }) async {
    await _invokeStrictVoid(
      'releaseSyncLease',
      () => _hostApi.releaseSyncLease(accountHash, requestId),
    );
  }

  @override
  Future<bool> acquireWriteLease(String owner) async {
    final requestId =
        'dart-${DateTime.now().microsecondsSinceEpoch}-'
        '${_requestSequence++}';
    try {
      final acquired = await _invokeStrict<bool>(
        'acquireWriteLease',
        () => _hostApi.acquireWriteLease(owner, requestId),
        timeout: writeLeaseTimeout,
      );
      if (!acquired) return false;
      if (!await _invokeStrict<bool>(
        'confirmWriteLease',
        () => _hostApi.confirmWriteLease(owner, requestId),
      )) {
        throw const BackgroundReminderGatewayException(
          'confirmWriteLease',
          '原生租约未确认',
        );
      }
      (_confirmedWrites[owner] ??= []).add(requestId);
      return true;
    } catch (error, stack) {
      await _cancelUncertainAcquisition(
        'cancelWriteLeaseAcquisition',
        () => _hostApi.cancelWriteLeaseAcquisition(owner, requestId),
        error,
      );
      Error.throwWithStackTrace(error, stack);
    }
  }

  @override
  Future<void> releaseWriteLease(String owner) async {
    final active = _confirmedWrites[owner];
    final pending = _pendingReleases[owner];
    final hasActive = active != null && active.isNotEmpty;
    final hasPending = pending != null && pending.isNotEmpty;
    if (!hasActive && !hasPending) {
      throw const BackgroundReminderGatewayException(
        'releaseWriteLease',
        '没有可释放的已确认写租约',
      );
    }
    final queue = _pendingReleases.putIfAbsent(owner, () => <String>[]);
    if (hasActive) {
      queue.add(active.removeLast());
      if (active.isEmpty) _confirmedWrites.remove(owner);
    }
    Object? firstError;
    StackTrace? firstStack;
    _drainDepth[owner] = (_drainDepth[owner] ?? 0) + 1;
    try {
      // Drain the current lease and any previously failed releases in LIFO order
      // so an earlier transient failure can never leave native writeGate depth > 0.
      for (final requestId in List<String>.of(queue.reversed)) {
        try {
          await _invokeStrictVoid(
            'releaseWriteLease',
            () => _hostApi.releaseWriteLease(owner, requestId),
          );
          queue.remove(requestId);
        } catch (error, stack) {
          firstError ??= error;
          firstStack ??= stack;
        }
      }
    } finally {
      final remainingDepth = (_drainDepth[owner] ?? 1) - 1;
      if (remainingDepth <= 0) {
        _drainDepth.remove(owner);
        if (queue.isEmpty && identical(_pendingReleases[owner], queue)) {
          _pendingReleases.remove(owner);
        }
      } else {
        _drainDepth[owner] = remainingDepth;
      }
    }
    if (queue.isEmpty) {
      cancelPendingWriteReleaseRetry(owner);
    } else if (writeLeaseRetryDelay != null) {
      schedulePendingWriteReleaseRetry(owner, delay: writeLeaseRetryDelay!);
    }
    if (firstError != null) {
      Error.throwWithStackTrace(firstError, firstStack!);
    }
  }

  /// Schedules a bounded background retry to drain unconfirmed write-lease
  /// releases for [owner] even if no subsequent repository write occurs.
  @override
  void schedulePendingWriteReleaseRetry(
    String owner, {
    Duration delay = const Duration(seconds: 2),
    int maxAttempts = 3,
  }) {
    final pending = _pendingReleases[owner];
    if (pending == null || pending.isEmpty) {
      cancelPendingWriteReleaseRetry(owner);
      return;
    }
    final attempts = _retryAttempts[owner] ?? 0;
    if (attempts >= maxAttempts) return;
    _retryTimers[owner]?.cancel();
    _retryTimers[owner] = Timer(delay, () {
      _retryTimers.remove(owner);
      final currentPending = _pendingReleases[owner];
      if (currentPending == null || currentPending.isEmpty) {
        _retryAttempts.remove(owner);
        return;
      }
      _retryAttempts[owner] = attempts + 1;
      unawaited(
        releaseWriteLease(owner).then<void>(
          (_) {},
          onError: (Object _) {
            final stillPending = _pendingReleases[owner];
            if (stillPending != null && stillPending.isNotEmpty) {
              schedulePendingWriteReleaseRetry(
                owner,
                delay: delay,
                maxAttempts: maxAttempts,
              );
            }
          },
        ),
      );
    });
  }

  @override
  void cancelPendingWriteReleaseRetry(String owner) {
    _retryTimers.remove(owner)?.cancel();
    _retryAttempts.remove(owner);
  }

  Future<void> _cancelUncertainAcquisition(
    String method,
    Future<void> Function() action,
    Object primaryError,
  ) async {
    try {
      await _invokeStrictVoid(method, action);
    } catch (cleanupError) {
      throw BackgroundReminderGatewayException(
        method,
        '租约状态未确认；取得失败：$primaryError；取消失败：$cleanupError',
      );
    }
  }

  Future<ReminderPlanState> loadPlanState({
    required String accountHash,
    required int sessionEpoch,
  }) async {
    final value = await _invokeStrict<ReminderPlanStateDto>(
      'loadPlanState',
      () => _hostApi.loadPlanState(accountHash, sessionEpoch),
    );
    return ReminderPlanState(
      accountHash: accountHash,
      sessionEpoch: sessionEpoch,
      baselineCompleted: value.baselineCompleted,
      baselinedSources: value.baselinedSources?.toSet(),
      knownAssignmentIds: value.knownAssignmentIds.toSet(),
      sentNewAssignmentIds: value.sentNewAssignmentIds.toSet(),
      lastAttemptAt: _date(value.lastAttemptAt),
      lastFullSuccessAt: _date(value.lastFullSuccessAt),
      pendingUpdate: value.pendingUpdate,
      mutationVersion: value.mutationVersion,
    );
  }

  Future<void> markPendingUpdate({
    required String accountHash,
    required int sessionEpoch,
  }) async {
    await _invokeStrictVoid(
      'markPendingUpdate',
      () => _hostApi.markPendingUpdate(accountHash, sessionEpoch),
    );
  }

  Future<NotificationRemoteAuthorization> authorizeNotificationRemoteStart(
    NotificationRemoteStartContext context,
  ) async {
    final value = await _invokeStrict<String>(
      'authorizeNotificationRemoteStart',
      () => _hostApi.authorizeNotificationRemoteStart(
        context.accountHash,
        context.sessionEpoch,
        context.claimToken,
        context.workerId,
      ),
    );
    return switch (value) {
      'granted' => NotificationRemoteAuthorization.granted,
      'outsideWindow' => NotificationRemoteAuthorization.outsideWindow,
      'stale' => NotificationRemoteAuthorization.stale,
      _ => throw const BackgroundReminderGatewayException(
        'authorizeNotificationRemoteStart',
        '原生授权结果无效',
      ),
    };
  }

  Future<ReminderHistoryControl> getReminderHistoryControl({
    String? accountHash,
    int? sessionEpoch,
  }) async {
    final value = await _invokeHistory<ReminderHistoryControlDto>(
      'getReminderHistoryControl',
      () => _hostApi.getReminderHistoryControl(accountHash, sessionEpoch),
    );
    return ReminderHistoryControl(
      historyGeneration: _requiredNonNegativeInt(
        value.historyGeneration,
        'historyGeneration',
      ),
      recordingEnabled: value.recordingEnabled,
      ownerMatches: value.ownerMatches,
      purgePending: value.purgePending,
      purgeToken: value.purgeToken,
    );
  }

  Future<ReminderObservationContext> acquireReminderObservationContext({
    required String accountHash,
    required int sessionEpoch,
  }) async {
    final value = await _invokeHistory<ReminderObservationContextDto>(
      'acquireReminderObservationContext',
      () =>
          _hostApi.acquireReminderObservationContext(accountHash, sessionEpoch),
    );
    if (value.accountHash.isEmpty) {
      throw const ReminderHistoryException(
        'invalid_history_argument',
        '提醒记录上下文缺少账号',
      );
    }
    return ReminderObservationContext(
      accountHash: value.accountHash,
      sessionEpoch: _requiredNonNegativeInt(value.sessionEpoch, 'sessionEpoch'),
      historyGeneration: _requiredNonNegativeInt(
        value.historyGeneration,
        'historyGeneration',
      ),
      operationSequence: _requiredNonNegativeInt(
        value.operationSequence,
        'operationSequence',
      ),
    );
  }

  Future<String> appendReminderObservation({
    required ReminderObservationContext context,
    required ReminderObservation observation,
  }) async {
    final value = await _invokeHistory<String>(
      'appendReminderObservation',
      () => _hostApi.appendReminderObservation(
        _contextDto(context),
        ReminderObservationDto(
          observationId: observation.observationId,
          ordinal: observation.ordinal,
          subjectKind: observation.subjectKind,
          subjectId: observation.subjectId,
          logicalKey: observation.logicalKey,
          category: observation.category,
          stage: observation.stage,
          reasonCode: observation.reasonCode,
          observedAt: observation.observedAt?.toUtc().toIso8601String(),
          scheduledAt: observation.scheduledAt?.toUtc().toIso8601String(),
          notificationId: observation.notificationId,
          batchKey: observation.batchKey,
        ),
      ),
    );
    if (!const {
      'inserted',
      'duplicate',
      'expired',
      'stale',
      'unavailable',
    }.contains(value)) {
      throw const ReminderHistoryException(
        'invalid_history_argument',
        '原生提醒记录写入结果无效',
      );
    }
    return value;
  }

  Future<ReminderScheduleOutcomeResult> recordReminderScheduleOutcome({
    required ReminderObservationContext context,
    required List<ReminderScheduleOutcome> outcomes,
  }) async {
    final value = await _invokeHistory<ReminderScheduleOutcomeResultDto>(
      'recordReminderScheduleOutcome',
      () => _hostApi.recordReminderScheduleOutcome(
        _contextDto(context),
        outcomes
            .map(
              (item) => ReminderScheduleOutcomeDto(
                subjectKind: item.subjectKind,
                subjectId: item.subjectId,
                logicalKey: item.logicalKey,
                category: item.category,
                stage: item.stage,
                reasonCode: item.reasonCode,
                observedAt: item.observedAt?.toUtc().toIso8601String(),
                scheduledAt: item.scheduledAt?.toUtc().toIso8601String(),
                notificationId: item.notificationId,
                expectedPayload: item.expectedPayload,
                evidenceState: item.evidenceState,
                batchKey: item.batchKey,
              ),
            )
            .toList(),
      ),
    );
    return ReminderScheduleOutcomeResult(
      evidenceUpdated: _requiredNonNegativeInt(
        value.evidenceUpdated,
        'evidenceUpdated',
      ),
      evidenceIgnored: _requiredNonNegativeInt(
        value.evidenceIgnored,
        'evidenceIgnored',
      ),
      inserted: _requiredNonNegativeInt(value.inserted, 'inserted'),
      duplicate: _requiredNonNegativeInt(value.duplicate, 'duplicate'),
      expired: _requiredNonNegativeInt(value.expired, 'expired'),
      warning: value.warning,
    );
  }

  Future<ReminderHistoryPage> listReminderHistory({
    required ReminderObservationContext context,
    int? snapshotMaxId,
    int? beforeId,
    String? category,
    List<ReminderSubjectRef> subjectRefs = const [],
  }) async {
    if ((snapshotMaxId != null && snapshotMaxId <= 0) ||
        (beforeId != null && beforeId <= 0)) {
      throw const ReminderHistoryException(
        'invalid_history_argument',
        '提醒记录游标必须为正整数',
      );
    }
    final value = await _invokeHistory<ReminderHistoryPageDto>(
      'listReminderHistory',
      () => _hostApi.listReminderHistory(
        _contextDto(context),
        snapshotMaxId,
        beforeId,
        category,
        subjectRefs
            .map((item) => ReminderSubjectRefDto(kind: item.kind, id: item.id))
            .toList(),
      ),
    );
    return ReminderHistoryPage(
      items: value.items.map(_readHistoryItemDto).toList(),
      snapshotMaxId: _requiredNonNegativeInt(
        value.snapshotMaxId,
        'snapshotMaxId',
      ),
      nextBeforeId: value.nextBeforeId,
      checkedAt: _requiredDate(value.checkedAt, 'checkedAt'),
      historyGeneration: _requiredNonNegativeInt(
        value.historyGeneration,
        'historyGeneration',
      ),
    );
  }

  Future<ReminderSubjectEvidence> inspectReminderSubjects({
    required ReminderObservationContext context,
    required List<ReminderSubjectRef> subjectRefs,
  }) async {
    final value = await _invokeHistory<ReminderSubjectEvidenceDto>(
      'inspectReminderSubjects',
      () => _hostApi.inspectReminderSubjects(
        _contextDto(context),
        subjectRefs
            .map((item) => ReminderSubjectRefDto(kind: item.kind, id: item.id))
            .toList(),
      ),
    );
    return ReminderSubjectEvidence(
      checkedAt: _requiredDate(value.checkedAt, 'checkedAt'),
      nativeEvents: value.nativeEvents.map(_readNativeEvidenceDto).toList(),
      pluginEvidence: value.pluginEvidence.map(_readPluginEvidenceDto).toList(),
      queryWarnings: List<String>.of(value.queryWarnings),
      historyGeneration: _requiredNonNegativeInt(
        value.historyGeneration,
        'historyGeneration',
      ),
    );
  }

  Future<ReminderHistoryLogoutStart> beginReminderHistoryLogout({
    required int expectedHistoryGeneration,
    required String requestId,
    required String accountHash,
    required int sessionEpoch,
  }) async {
    final value = await _invokeHistory<ReminderHistoryLogoutStartDto>(
      'beginReminderHistoryLogout',
      () => _hostApi.beginReminderHistoryLogout(
        expectedHistoryGeneration,
        requestId,
        accountHash,
        sessionEpoch,
      ),
    );
    final token = value.purgeToken;
    if (value.state != 'pending' || token == null || token.isEmpty) {
      throw const ReminderHistoryException(
        'invalid_history_argument',
        '原生提醒历史退出结果无效',
      );
    }
    return ReminderHistoryLogoutStart(
      historyGeneration: _requiredNonNegativeInt(
        value.historyGeneration,
        'historyGeneration',
      ),
      purgeToken: token,
    );
  }

  Future<ReminderHistoryLogoutFinish> finishReminderHistoryLogout(
    String purgeToken,
  ) async {
    final value = await _invokeHistory<ReminderHistoryLogoutFinishDto>(
      'finishReminderHistoryLogout',
      () => _hostApi.finishReminderHistoryLogout(purgeToken),
    );
    if (!value.cleared) {
      throw const ReminderHistoryException(
        'invalid_history_argument',
        '原生提醒历史清理结果无效',
      );
    }
    return ReminderHistoryLogoutFinish(
      cleared: true,
      historyGeneration: _requiredNonNegativeInt(
        value.historyGeneration,
        'historyGeneration',
      ),
    );
  }

  Future<int> enableReminderHistorySession({
    required String accountHash,
    required int sessionEpoch,
    required int expectedHistoryGeneration,
  }) async {
    final value = await _invokeHistory<ReminderHistorySessionEnableDto>(
      'enableReminderHistorySession',
      () => _hostApi.enableReminderHistorySession(
        accountHash,
        sessionEpoch,
        expectedHistoryGeneration,
      ),
    );
    if (!value.recordingEnabled) {
      throw const ReminderHistoryException(
        'invalid_history_argument',
        '原生提醒历史启用结果无效',
      );
    }
    return _requiredNonNegativeInt(
      value.historyGeneration,
      'historyGeneration',
    );
  }

  Future<ReminderPlanApplyResult> applyPlan({
    required String accountHash,
    required int sessionEpoch,
    required AssignmentReminderPlan plan,
    required DateTime completedAt,
    required String? failure,
    required bool syncCompleted,
    required int expectedMutationVersion,
  }) async {
    final snapshots = plan.snapshots.map((snapshot) {
      final json = snapshot.toJson();
      return ReminderSnapshotDto(
        assignmentId: json['assignmentId'] as String,
        courseName: json['courseName'] as String,
        title: json['title'] as String,
        eventKind: json['eventKind'] as String,
        deadlineAt: json['deadlineAt'] as String?,
        deadlineSource: json['deadlineSource'] as String,
        deadlineTrusted: json['deadlineTrusted'] as bool,
        deadlineReadFailed: json['deadlineReadFailed'] as bool,
        status: json['status'] as String,
        completed: json['completed'] as bool,
        hidden: json['hidden'] as bool,
        followed: json['followed'] as bool,
        formal: json['formal'] as bool,
        inAssignmentScope: json['inAssignmentScope'] as bool,
      );
    }).toList();
    final events = [...plan.newEvents, ...plan.deadlineEvents]
        .map(
          (event) => ReminderEventDto(
            eventId: event.eventId,
            type: event.type.name,
            eventKind: event.eventKind,
            assignmentId: event.assignmentId,
            courseName: event.courseName,
            title: event.title,
            notifyAt: event.notifyAt.toUtc().toIso8601String(),
            deadlineAt: event.deadlineAt?.toUtc().toIso8601String(),
            deadlineSource: event.deadlineSource.wireValue,
            offsets: event.offsetMinutes,
            slotKind: event.slotKind,
            batchId: event.batchId,
          ),
        )
        .toList();
    final value = await _invokeStrict<ReminderPlanApplyResultDto>(
      'applyPlan',
      () => _hostApi.applyPlan(
        ApplyReminderPlanRequestDto(
          accountHash: accountHash,
          sessionEpoch: sessionEpoch,
          completedAt: completedAt.toUtc().toIso8601String(),
          failure: failure,
          syncCompleted: syncCompleted,
          expectedMutationVersion: expectedMutationVersion,
          baselineCompleted: plan.baselineCompleted,
          baselinedSources: plan.baselinedSources.toList(),
          knownAssignmentIds: plan.knownAssignmentIds.toList(),
          snapshots: snapshots,
          events: events,
        ),
      ),
    );
    return ReminderPlanApplyResult(
      scheduledDeadlineCount: value.scheduledDeadlineCount,
      pendingNewCount: value.pendingNewCount,
      warning: value.warning,
    );
  }

  Future<void> recordAttempt({
    required String accountHash,
    required int sessionEpoch,
    required DateTime attemptedAt,
    required bool dataSucceeded,
    required bool fullSucceeded,
    required String? failure,
  }) async {
    await _invokeStrictVoid(
      'recordAttempt',
      () => _hostApi.recordAttempt(
        RecordReminderAttemptDto(
          accountHash: accountHash,
          sessionEpoch: sessionEpoch,
          attemptedAt: attemptedAt.toUtc().toIso8601String(),
          dataSucceeded: dataSucceeded,
          fullSucceeded: fullSucceeded,
          failure: failure,
        ),
      ),
    );
  }

  Future<BackgroundReminderHealth> inspectHealth({
    required String accountHash,
    required int sessionEpoch,
  }) async {
    final value = await _invokeStrict<BackgroundReminderHealthDto>(
      'inspectHealth',
      () => _hostApi.inspectHealth(accountHash, sessionEpoch),
    );
    if (value.intervalMinutes < 0 ||
        value.pendingNewCount < 0 ||
        value.pendingDeadlineCount < 0 ||
        value.pendingSignalCount < 0) {
      throw const BackgroundReminderGatewayException(
        'inspectHealth',
        '原生体检计数无效',
      );
    }
    return BackgroundReminderHealth(
      backgroundEnabled: value.backgroundEnabled,
      intervalMinutes: value.intervalMinutes,
      newAssignmentReminderEnabled: value.newAssignmentReminderEnabled,
      notificationListenerEnabled: value.notificationListenerEnabled,
      notificationListenerGranted: value.notificationListenerGranted,
      nextCheckAt: _date(value.nextCheckAt),
      pendingNewCount: value.pendingNewCount,
      pendingDeadlineCount: value.pendingDeadlineCount,
      baselineCompleted: value.baselineCompleted,
      pendingSignalCount: value.pendingSignalCount,
      migrationPending: value.migrationPending,
      lastFailure: value.lastFailure,
      queryErrors: List<String>.unmodifiable(value.queryErrors),
    );
  }

  Future<void> cancelAssignmentReminders(String accountHash) async {
    await _invokeStrictVoid(
      'cancelAssignmentReminders',
      () => _hostApi.cancelAssignmentReminders(accountHash),
    );
  }

  Future<void> cancelAssignmentDeliveryKeepEvents(
    String accountHash, {
    required String? activeHash,
    required int activeEpoch,
    required bool clearOldAccount,
  }) async {
    await _invokeStrictVoid(
      'cancelAssignmentDeliveryKeepEvents',
      () => _hostApi.cancelAssignmentDeliveryKeepEvents(
        accountHash,
        activeHash,
        activeEpoch,
        clearOldAccount,
      ),
    );
  }

  Future<void> verifyAnonymousReminderPrivacy() => _invokeStrictVoid(
    'verifyAnonymousReminderPrivacy',
    () => _hostApi.cancelAssignmentDeliveryKeepEvents(null, null, 0, false),
  );

  Future<TestDeadlineNotificationOutcome> sendTestDeadlineNotification({
    String? accountHash,
    String? channelId,
    int delayMillis = 3000,
  }) async {
    final value = await _invokeStrict<TestDeadlineNotificationOutcomeDto>(
      'sendTestDeadlineNotification',
      () => _hostApi.sendTestDeadlineNotification(
        accountHash,
        channelId,
        delayMillis,
      ),
    );
    final status = switch (value.status) {
      'posted' => TestDeadlineNotificationStatus.posted,
      'scheduled' => TestDeadlineNotificationStatus.scheduled,
      'quietHours' => TestDeadlineNotificationStatus.quietHours,
      'blocked' => TestDeadlineNotificationStatus.blocked,
      _ => throw const BackgroundReminderGatewayException(
        'sendTestDeadlineNotification',
        '原生测试提醒结果无效',
      ),
    };
    return TestDeadlineNotificationOutcome(
      status: status,
      channelId: value.channelId,
      warning: value.warning,
      retryAfterAt: _optionalDate(value.retryAfterAt),
    );
  }

  /// Critical reminder operations must not degrade a failed platform call into
  /// a successful-looking empty result. Callers gate this method behind
  /// [isAvailable]; once the bridge is expected, any failure (including a
  /// missing plugin) is surfaced as [BackgroundReminderGatewayException].
  Future<T> _invokeStrict<T>(
    String method,
    Future<T> Function() action, {
    Duration? timeout,
  }) async {
    try {
      return await action().timeout(timeout ?? operationTimeout);
    } on BackgroundReminderGatewayException {
      rethrow;
    } on MissingPluginException catch (error) {
      throw BackgroundReminderGatewayException(method, error);
    } on PlatformException catch (error) {
      throw BackgroundReminderGatewayException(
        method,
        error.message ?? error.code,
      );
    } on TimeoutException catch (error) {
      throw BackgroundReminderGatewayException(method, error);
    } catch (error) {
      throw BackgroundReminderGatewayException(method, error);
    }
  }

  // A void Pigeon operation normally succeeds with a null reply. Only
  // transport completion is evidence here; data operations use _invokeStrict.
  Future<void> _invokeStrictVoid(
    String method,
    Future<void> Function() action,
  ) async {
    try {
      await action().timeout(operationTimeout);
    } catch (error) {
      throw BackgroundReminderGatewayException(method, error);
    }
  }

  Future<T?> _invokeTimed<T>(
    String method,
    Future<T> Function() action,
    Duration timeout,
  ) async {
    // An unavailable binding is expected in pure Dart callers.
    if (kDebugMode && BindingBase.debugBindingType() == null) return null;
    try {
      return await action().timeout(timeout);
    } on MissingPluginException {
      return null;
    } on PlatformException catch (error) {
      debugPrint('[BackgroundReminder] $method: ${error.runtimeType}');
      return null;
    } on TimeoutException catch (error) {
      debugPrint('[BackgroundReminder] $method: ${error.runtimeType}');
      return null;
    } on TypeError catch (error) {
      debugPrint('[BackgroundReminder] $method: ${error.runtimeType}');
      return null;
    }
  }

  Future<T> _invokeHistory<T>(
    String method,
    Future<T> Function() action,
  ) async {
    try {
      return await action().timeout(operationTimeout);
    } on ReminderHistoryException {
      rethrow;
    } on MissingPluginException catch (error) {
      throw ReminderHistoryException('history_unavailable', '$error');
    } on PlatformException catch (error) {
      if (error.code == 'channel-error') {
        throw ReminderHistoryException(
          'history_unavailable',
          error.message ?? error.code,
        );
      }
      throw ReminderHistoryException(error.code, error.message ?? error.code);
    } on TimeoutException catch (error) {
      throw ReminderHistoryException('history_unavailable', '$error');
    } catch (error) {
      throw ReminderHistoryException('history_unavailable', '$error');
    }
  }

  static ReminderObservationContextDto _contextDto(
    ReminderObservationContext context,
  ) => ReminderObservationContextDto(
    accountHash: context.accountHash,
    sessionEpoch: context.sessionEpoch,
    historyGeneration: context.historyGeneration,
    operationSequence: context.operationSequence,
  );

  static ReminderHistoryItem _readHistoryItemDto(ReminderHistoryItemDto value) {
    return ReminderHistoryItem(
      id: _requiredNonNegativeInt(value.id, 'id'),
      observationId: value.observationId,
      operationSequence: _requiredNonNegativeInt(
        value.operationSequence,
        'operationSequence',
      ),
      subjectKind: value.subjectKind,
      subjectId: value.subjectId,
      logicalKey: value.logicalKey,
      category: value.category,
      stage: value.stage,
      reasonCode: value.reasonCode,
      observedAt: _requiredDate(value.observedAt, 'observedAt'),
      scheduledAt: _optionalDate(value.scheduledAt),
      notificationId: value.notificationId,
      batchKey: value.batchKey,
    );
  }

  static ReminderNativeSubjectEvidence _readNativeEvidenceDto(
    ReminderNativeSubjectEvidenceDto value,
  ) {
    return ReminderNativeSubjectEvidence(
      subjectKind: value.subjectKind,
      subjectId: value.subjectId,
      eventId: value.eventId,
      category: value.category,
      logicalKey: value.logicalKey,
      state: value.state,
      scheduledAt: _optionalDate(value.scheduledAt),
      notificationId: value.notificationId,
      evidenceAt: _optionalDate(value.evidenceAt),
      alarmScheduled: value.alarmScheduled,
    );
  }

  static ReminderPluginSubjectEvidence _readPluginEvidenceDto(
    ReminderPluginSubjectEvidenceDto value,
  ) {
    return ReminderPluginSubjectEvidence(
      subjectKind: value.subjectKind,
      subjectId: value.subjectId ?? '',
      logicalKey: value.logicalKey,
      category: value.category,
      state: value.state,
      scheduledAt: _optionalDate(value.scheduledAt),
      notificationId: value.notificationId,
      expectedPayload: value.expectedPayload,
      evidenceAt: _optionalDate(value.evidenceAt),
    );
  }

  static int _requiredNonNegativeInt(int value, String field) {
    if (value >= 0) return value;
    throw ReminderHistoryException(
      'invalid_history_argument',
      '提醒记录字段 $field 无效',
    );
  }

  static DateTime _requiredDate(int value, String field) {
    final date = _optionalDate(value);
    if (date == null) {
      throw ReminderHistoryException(
        'invalid_history_argument',
        '提醒记录时间 $field 无效',
      );
    }
    return date;
  }

  static DateTime? _optionalDate(int? value) {
    if (value == null) return null;
    return DateTime.fromMillisecondsSinceEpoch(value, isUtc: true).toLocal();
  }

  static DateTime? _date(String? value) =>
      value != null ? DateTime.tryParse(value)?.toLocal() : null;
}

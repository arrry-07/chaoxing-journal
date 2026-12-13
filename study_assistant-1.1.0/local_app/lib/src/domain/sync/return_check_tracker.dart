import 'package:flutter/foundation.dart';
import 'package:journal_core/journal_core.dart';

/// Confirmation emitted when an assignment visited in Chaoxing transitions from
/// incomplete to completed upon returning to the app.
@immutable
class ReturnCheckConfirmation {
  const ReturnCheckConfirmation({
    required this.id,
    required this.accountEpoch,
    required this.assignmentId,
    required this.title,
    required this.message,
    required this.confirmedAt,
  });

  final int id;
  final int accountEpoch;
  final String assignmentId;
  final String title;
  final String message;
  final DateTime confirmedAt;

  @override
  bool operator ==(Object other) =>
      other is ReturnCheckConfirmation &&
      other.id == id &&
      other.accountEpoch == accountEpoch &&
      other.assignmentId == assignmentId &&
      other.title == title &&
      other.message == message &&
      other.confirmedAt == confirmedAt;

  @override
  int get hashCode =>
      Object.hash(id, accountEpoch, assignmentId, title, message, confirmedAt);
}

/// Outcome returned to headless background check runners (`FlutterCheckWorker`).
@immutable
class BackgroundCheckResult {
  const BackgroundCheckResult({
    required this.success,
    required this.skipped,
    required this.nextTargetAt,
    this.message,
    this.skipReason,
    this.remoteReadInvoked = false,
  });

  static const outsideWindowSkipReason = 'outsideWindow';
  static const checkpointRecoveryFenceSkipReason = 'checkpoint_recovery_fence';

  final bool success;
  final bool skipped;
  final DateTime? nextTargetAt;
  final String? message;
  final String? skipReason;
  final bool remoteReadInvoked;
}

/// Immutable snapshot of the return-check ticket state machine.
@immutable
class ReturnCheckState {
  const ReturnCheckState({
    this.message,
    this.pendingConfirmation,
    this.visitedAssignmentId,
    this.visitGeneration,
    this.activeVisitTicket,
    this.visitLeftApp = false,
  });

  static const ReturnCheckState empty = ReturnCheckState();

  final String? message;
  final ReturnCheckConfirmation? pendingConfirmation;
  final String? visitedAssignmentId;
  final int? visitGeneration;
  final int? activeVisitTicket;
  final bool visitLeftApp;

  @override
  bool operator ==(Object other) =>
      other is ReturnCheckState &&
      other.message == message &&
      other.pendingConfirmation == pendingConfirmation &&
      other.visitedAssignmentId == visitedAssignmentId &&
      other.visitGeneration == visitGeneration &&
      other.activeVisitTicket == activeVisitTicket &&
      other.visitLeftApp == visitLeftApp;

  @override
  int get hashCode => Object.hash(
    message,
    pendingConfirmation,
    visitedAssignmentId,
    visitGeneration,
    activeVisitTicket,
    visitLeftApp,
  );
}

/// Captured ticket consumed at the start of [SyncController.checkReturnedAssignment].
typedef ClaimedReturnVisit = ({
  String assignmentId,
  int? generation,
  int ticket,
});

/// Ticketed state machine tracking external assignment jumps and post-return
/// submission verification (inventory §5.2 L500–L507).
class ReturnCheckTracker {
  ReturnCheckTracker({DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  final DateTime Function() _clock;
  final ValueNotifier<ReturnCheckState> _stateNotifier =
      ValueNotifier<ReturnCheckState>(ReturnCheckState.empty);

  String? _returnCheckMessage;
  String? _visitedAssignment;
  int? _visitGeneration;
  int _nextVisitTicket = 0;
  int? _activeVisitTicket;
  bool _visitLeftApp = false;
  int _nextConfirmationId = 0;
  ReturnCheckConfirmation? _pendingReturnConfirmation;
  bool _disposed = false;

  ValueListenable<ReturnCheckState> get stateListenable => _stateNotifier;

  ReturnCheckState get state => _stateNotifier.value;

  String? get returnCheckMessage => _returnCheckMessage;

  set returnCheckMessage(String? value) {
    _returnCheckMessage = value;
    _syncNotifier();
  }

  ReturnCheckConfirmation? get pendingReturnConfirmation =>
      _pendingReturnConfirmation;

  String? get visitedAssignmentId => _visitedAssignment;

  bool get visitLeftApp => _visitLeftApp;

  void beginAssignmentVisit({
    required String assignmentId,
    required bool isAuthenticated,
    required int epoch,
    required bool targetExists,
  }) {
    if (!isAuthenticated || !targetExists) return;
    _visitedAssignment = assignmentId;
    _visitGeneration = epoch;
    _activeVisitTicket = ++_nextVisitTicket;
    _visitLeftApp = false;
    _pendingReturnConfirmation = null;
    _returnCheckMessage = null;
    _syncNotifier();
  }

  void cancelAssignmentVisit(String assignmentId) {
    if (_visitedAssignment == assignmentId) {
      _visitedAssignment = null;
      _activeVisitTicket = null;
      _visitLeftApp = false;
      _syncNotifier();
    }
  }

  void markAssignmentVisitLeftApp() {
    if (_visitedAssignment != null && _activeVisitTicket != null) {
      _visitLeftApp = true;
      _syncNotifier();
    }
  }

  void dismissReturnCheck() {
    _returnCheckMessage = null;
    _syncNotifier();
  }

  ReturnCheckConfirmation? consumeReturnCheckConfirmation() {
    final current = _pendingReturnConfirmation;
    _pendingReturnConfirmation = null;
    _syncNotifier();
    return current;
  }

  /// Claims the active visit if the user actually left the app after tapping an
  /// assignment link; clears the active ticket immediately as in baseline.
  ClaimedReturnVisit? claimReadyVisit() {
    final id = _visitedAssignment;
    final generation = _visitGeneration;
    final ticket = _activeVisitTicket;
    if (id == null || ticket == null || !_visitLeftApp) return null;
    _visitedAssignment = null;
    _activeVisitTicket = null;
    _visitLeftApp = false;
    _pendingReturnConfirmation = null;
    _syncNotifier();
    return (assignmentId: id, generation: generation, ticket: ticket);
  }

  /// Evaluates the post-return observation against [latestBefore] and updates
  /// [returnCheckMessage] and [pendingReturnConfirmation] using the exact
  /// baseline copy and conflict rules.
  void applyReturnObservation({
    required Assignment latestBefore,
    required Assignment? observed,
    required int identityConflictCount,
    required int accountEpoch,
  }) {
    if (identityConflictCount > 0) {
      _returnCheckMessage = '已读取最新状态，部分旧记录存在重复关联，已暂停其提醒；请查看本地记录。';
      _syncNotifier();
      return;
    }
    final conflictsWithConfirmation =
        latestBefore.isCompleted &&
        !latestBefore.isExam &&
        !latestBefore.isSupportedClassroomTask &&
        observed != null &&
        !observed.isCompleted &&
        observed.status != 'returned';
    final isAccountExam =
        latestBefore.hasExamIdentity &&
        latestBefore.reminderSourceKey == 'examAccount' &&
        latestBefore.courseId == null &&
        latestBefore.clazzId == null;
    if (isAccountExam) {
      if (observed == null) {
        _returnCheckMessage = '本次未能确认提交状态，已保留原记录；请稍后刷新核对。';
      } else if (observed.status == 'unknown' ||
          observed.availability == AssignmentAvailability.unknown) {
        _returnCheckMessage = '本次未能确认提交状态，已更新为待确认；确认前暂停提醒。';
      } else if (observed.isCompleted) {
        if (!latestBefore.isCompleted) {
          final event = ReturnCheckConfirmation(
            id: ++_nextConfirmationId,
            accountEpoch: accountEpoch,
            assignmentId: observed.id,
            title: observed.title,
            message: '《${observed.title}》已确认提交',
            confirmedAt: _clock(),
          );
          _pendingReturnConfirmation = event;
          _returnCheckMessage = event.message;
        } else {
          _returnCheckMessage =
              '已确认提交：${observed.title}（${observed.statusLabel}）';
        }
      } else {
        final lifecycle = observed.exam?.lifecycle;
        final keepsReminder =
            lifecycle == 'scheduled' || lifecycle == 'inProgress';
        _returnCheckMessage = keepsReminder
            ? '刚才的考试仍为${observed.statusLabel}，提醒继续保留。'
            : '刚才的考试状态为${observed.statusLabel}。';
      }
      _syncNotifier();
      return;
    }
    final unconfirmed =
        observed == null ||
        observed.status == 'unknown' ||
        observed.statusLabel == '提交状态未知' ||
        conflictsWithConfirmation;
    if (unconfirmed) {
      _returnCheckMessage = observed?.isSupportedClassroomTask == true
          ? '本次未能确认提交状态，已更新为待确认；确认前暂停提醒。'
          : '本次未能确认提交状态，已保留原记录；请稍后刷新核对。';
    } else if (observed.isCompleted) {
      if (!latestBefore.isCompleted) {
        final event = ReturnCheckConfirmation(
          id: ++_nextConfirmationId,
          accountEpoch: accountEpoch,
          assignmentId: observed.id,
          title: observed.title,
          message: '《${observed.title}》已确认提交',
          confirmedAt: _clock(),
        );
        _pendingReturnConfirmation = event;
        _returnCheckMessage = event.message;
      } else {
        _returnCheckMessage =
            '已确认提交：${observed.title}（${observed.statusLabel}）';
      }
    } else {
      _returnCheckMessage = '刚才的作业仍为${observed.statusLabel}，提醒继续保留。';
    }
    _syncNotifier();
  }

  void clearAfterBackupRestore() {
    _visitedAssignment = null;
    _returnCheckMessage = null;
    _syncNotifier();
  }

  void resetForAccountOrLogout() {
    _visitedAssignment = null;
    _activeVisitTicket = null;
    _visitLeftApp = false;
    _pendingReturnConfirmation = null;
    _returnCheckMessage = null;
    _syncNotifier();
  }

  void _syncNotifier() {
    if (_disposed) return;
    _stateNotifier.value = ReturnCheckState(
      message: _returnCheckMessage,
      pendingConfirmation: _pendingReturnConfirmation,
      visitedAssignmentId: _visitedAssignment,
      visitGeneration: _visitGeneration,
      activeVisitTicket: _activeVisitTicket,
      visitLeftApp: _visitLeftApp,
    );
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _stateNotifier.dispose();
  }
}

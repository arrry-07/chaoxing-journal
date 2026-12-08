import 'package:flutter/foundation.dart';
import 'package:journal_data/journal_data.dart';

/// Root sealed hierarchy for domain-scoped errors across controllers.
///
/// UI surfaces convert instances via [DomainErrorMessages.describe] so error
/// copy stays character-for-character identical to the pre-refactor baseline
/// while preventing cross-domain error overwrites.
@immutable
sealed class DomainError {
  const DomainError();
}

/// Sealed error hierarchy for authentication, session recovery, backup import,
/// and logout cleanup operations owned by `SessionController`.
@immutable
sealed class SessionError extends DomainError {
  const SessionError();

  /// Maps an arbitrary operational exception into a typed [SessionError] using
  /// the exact baseline classification rules.
  factory SessionError.fromException(Object error) {
    if (error is LocalStorageWriteException) {
      return SessionStorageWriteError(error.message);
    }
    final raw = error.toString().replaceFirst('Bad state: ', '');
    if (raw.contains('SocketException') ||
        raw.contains('Failed host lookup') ||
        raw.contains('Connection') ||
        raw.contains('timeout')) {
      return const SessionNetworkError();
    }
    if (raw.contains('没有获取到作业')) {
      return const SessionEmptyFetchError();
    }
    if (raw.contains('同步失败')) {
      return const SessionSyncFailedError();
    }
    return SessionOperationFailedError(raw);
  }
}

final class SessionAgreementRequiredError extends SessionError {
  const SessionAgreementRequiredError();

  @override
  bool operator ==(Object other) => other is SessionAgreementRequiredError;

  @override
  int get hashCode => (SessionAgreementRequiredError).hashCode;
}

final class SessionNotificationClickMissingError extends SessionError {
  const SessionNotificationClickMissingError(this.message);

  final String message;

  @override
  bool operator ==(Object other) =>
      other is SessionNotificationClickMissingError && other.message == message;

  @override
  int get hashCode =>
      Object.hash(SessionNotificationClickMissingError, message);
}

final class SessionNativeCleanupPersistError extends SessionError {
  const SessionNativeCleanupPersistError(this.causeMessage);

  final String causeMessage;

  @override
  bool operator ==(Object other) =>
      other is SessionNativeCleanupPersistError &&
      other.causeMessage == causeMessage;

  @override
  int get hashCode =>
      Object.hash(SessionNativeCleanupPersistError, causeMessage);
}

final class SessionLogoutWarningError extends SessionError {
  const SessionLogoutWarningError(this.message);

  final String message;

  @override
  bool operator ==(Object other) =>
      other is SessionLogoutWarningError && other.message == message;

  @override
  int get hashCode => Object.hash(SessionLogoutWarningError, message);
}

final class SessionStorageWriteError extends SessionError {
  const SessionStorageWriteError(this.message);

  final String message;

  @override
  bool operator ==(Object other) =>
      other is SessionStorageWriteError && other.message == message;

  @override
  int get hashCode => Object.hash(SessionStorageWriteError, message);
}

final class SessionNetworkError extends SessionError {
  const SessionNetworkError();

  @override
  bool operator ==(Object other) => other is SessionNetworkError;

  @override
  int get hashCode => (SessionNetworkError).hashCode;
}

final class SessionEmptyFetchError extends SessionError {
  const SessionEmptyFetchError();

  @override
  bool operator ==(Object other) => other is SessionEmptyFetchError;

  @override
  int get hashCode => (SessionEmptyFetchError).hashCode;
}

final class SessionSyncFailedError extends SessionError {
  const SessionSyncFailedError();

  @override
  bool operator ==(Object other) => other is SessionSyncFailedError;

  @override
  int get hashCode => (SessionSyncFailedError).hashCode;
}

final class SessionOperationFailedError extends SessionError {
  const SessionOperationFailedError(this.message);

  final String message;

  @override
  bool operator ==(Object other) =>
      other is SessionOperationFailedError && other.message == message;

  @override
  int get hashCode => Object.hash(SessionOperationFailedError, message);
}

/// Sealed error hierarchy for coursework sync, chapter sync, external sync
/// reconciliation, and return-check operations owned by `SyncController`.
@immutable
sealed class SyncError extends DomainError {
  const SyncError();

  /// Maps an arbitrary sync operational exception into a typed [SyncError]
  /// preserving exact baseline classification and report-save suffix rules.
  factory SyncError.fromException(
    Object error, {
    bool reportPersistFailed = false,
  }) {
    if (error is LocalStorageWriteException) {
      return SyncStorageWriteError(
        error.message,
        reportPersistFailed: reportPersistFailed,
      );
    }
    final raw = error.toString().replaceFirst('Bad state: ', '');
    if (raw.contains('SocketException') ||
        raw.contains('Failed host lookup') ||
        raw.contains('Connection') ||
        raw.contains('timeout')) {
      return SyncNetworkError(reportPersistFailed: reportPersistFailed);
    }
    if (raw.contains('没有获取到作业')) {
      return SyncEmptyFetchError(reportPersistFailed: reportPersistFailed);
    }
    if (raw.contains('同步失败')) {
      return SyncRemoteFailedError(reportPersistFailed: reportPersistFailed);
    }
    return SyncOperationFailedError(
      raw,
      reportPersistFailed: reportPersistFailed,
    );
  }

  /// Returns a copy of this error appending the baseline failure-report
  /// persistence suffix (`；同步结果未能保存，请重试`).
  SyncError withReportPersistFailure() => switch (this) {
    SyncStorageWriteError(:final message) => SyncStorageWriteError(
      message,
      reportPersistFailed: true,
    ),
    SyncNetworkError() => const SyncNetworkError(reportPersistFailed: true),
    SyncEmptyFetchError() => const SyncEmptyFetchError(
      reportPersistFailed: true,
    ),
    SyncRemoteFailedError() => const SyncRemoteFailedError(
      reportPersistFailed: true,
    ),
    SyncOperationFailedError(:final message) => SyncOperationFailedError(
      message,
      reportPersistFailed: true,
    ),
    final other => SyncOperationFailedError(
      DomainErrorMessages.describe(other),
      reportPersistFailed: true,
    ),
  };
}

final class SyncCancelledError extends SyncError {
  const SyncCancelledError();

  @override
  bool operator ==(Object other) => other is SyncCancelledError;

  @override
  int get hashCode => (SyncCancelledError).hashCode;
}

final class SyncChapterTargetNotFoundError extends SyncError {
  const SyncChapterTargetNotFoundError({required this.hasCourseKey});

  final bool hasCourseKey;

  @override
  bool operator ==(Object other) =>
      other is SyncChapterTargetNotFoundError &&
      other.hasCourseKey == hasCourseKey;

  @override
  int get hashCode => Object.hash(SyncChapterTargetNotFoundError, hasCourseKey);
}

final class SyncChapterCancelledError extends SyncError {
  const SyncChapterCancelledError({this.updatedCount = 0});

  final int updatedCount;

  @override
  bool operator ==(Object other) =>
      other is SyncChapterCancelledError && other.updatedCount == updatedCount;

  @override
  int get hashCode => Object.hash(SyncChapterCancelledError, updatedCount);
}

final class SyncChapterPartialOrFailedError extends SyncError {
  const SyncChapterPartialOrFailedError(this.message);

  final String message;

  @override
  bool operator ==(Object other) =>
      other is SyncChapterPartialOrFailedError && other.message == message;

  @override
  int get hashCode => Object.hash(SyncChapterPartialOrFailedError, message);
}

final class SyncPeerCheckFailedCoalescedError extends SyncError {
  const SyncPeerCheckFailedCoalescedError();

  @override
  bool operator ==(Object other) => other is SyncPeerCheckFailedCoalescedError;

  @override
  int get hashCode => (SyncPeerCheckFailedCoalescedError).hashCode;
}

final class SyncCloudPublicationPendingError extends SyncError {
  const SyncCloudPublicationPendingError();

  @override
  bool operator ==(Object other) => other is SyncCloudPublicationPendingError;

  @override
  int get hashCode => (SyncCloudPublicationPendingError).hashCode;
}

final class SyncRemoteAuthorizationChangedError extends SyncError {
  const SyncRemoteAuthorizationChangedError();

  @override
  bool operator ==(Object other) =>
      other is SyncRemoteAuthorizationChangedError;

  @override
  int get hashCode => (SyncRemoteAuthorizationChangedError).hashCode;
}

final class SyncReportPersistFailedError extends SyncError {
  const SyncReportPersistFailedError();

  @override
  bool operator ==(Object other) => other is SyncReportPersistFailedError;

  @override
  int get hashCode => (SyncReportPersistFailedError).hashCode;
}

final class SyncLocalRefreshFailedError extends SyncError {
  const SyncLocalRefreshFailedError({this.reportPersistAlsoFailed = false});

  final bool reportPersistAlsoFailed;

  @override
  bool operator ==(Object other) =>
      other is SyncLocalRefreshFailedError &&
      other.reportPersistAlsoFailed == reportPersistAlsoFailed;

  @override
  int get hashCode =>
      Object.hash(SyncLocalRefreshFailedError, reportPersistAlsoFailed);
}

final class SyncPartialWarningsError extends SyncError {
  const SyncPartialWarningsError(this.message);

  final String message;

  @override
  bool operator ==(Object other) =>
      other is SyncPartialWarningsError && other.message == message;

  @override
  int get hashCode => Object.hash(SyncPartialWarningsError, message);
}

final class SyncStorageWriteError extends SyncError {
  const SyncStorageWriteError(this.message, {this.reportPersistFailed = false});

  final String message;
  final bool reportPersistFailed;

  @override
  bool operator ==(Object other) =>
      other is SyncStorageWriteError &&
      other.message == message &&
      other.reportPersistFailed == reportPersistFailed;

  @override
  int get hashCode =>
      Object.hash(SyncStorageWriteError, message, reportPersistFailed);
}

final class SyncNetworkError extends SyncError {
  const SyncNetworkError({this.reportPersistFailed = false});

  final bool reportPersistFailed;

  @override
  bool operator ==(Object other) =>
      other is SyncNetworkError &&
      other.reportPersistFailed == reportPersistFailed;

  @override
  int get hashCode => Object.hash(SyncNetworkError, reportPersistFailed);
}

final class SyncEmptyFetchError extends SyncError {
  const SyncEmptyFetchError({this.reportPersistFailed = false});

  final bool reportPersistFailed;

  @override
  bool operator ==(Object other) =>
      other is SyncEmptyFetchError &&
      other.reportPersistFailed == reportPersistFailed;

  @override
  int get hashCode => Object.hash(SyncEmptyFetchError, reportPersistFailed);
}

final class SyncRemoteFailedError extends SyncError {
  const SyncRemoteFailedError({this.reportPersistFailed = false});

  final bool reportPersistFailed;

  @override
  bool operator ==(Object other) =>
      other is SyncRemoteFailedError &&
      other.reportPersistFailed == reportPersistFailed;

  @override
  int get hashCode => Object.hash(SyncRemoteFailedError, reportPersistFailed);
}

final class SyncOperationFailedError extends SyncError {
  const SyncOperationFailedError(
    this.message, {
    this.reportPersistFailed = false,
  });

  final String message;
  final bool reportPersistFailed;

  @override
  bool operator ==(Object other) =>
      other is SyncOperationFailedError &&
      other.message == message &&
      other.reportPersistFailed == reportPersistFailed;

  @override
  int get hashCode =>
      Object.hash(SyncOperationFailedError, message, reportPersistFailed);
}

/// Sealed error hierarchy for reminder rules, deadline notification channels,
/// background check controls, and notification privacy operations owned by
/// `ReminderController`.
@immutable
sealed class ReminderError extends DomainError {
  const ReminderError();

  /// Maps an arbitrary reminder operational exception into a typed
  /// [ReminderError] using the exact baseline classification rules.
  factory ReminderError.fromException(Object error) {
    if (error is ReminderError) {
      return error;
    }
    if (error is LocalStorageWriteException) {
      return ReminderStorageWriteError(error.message);
    }
    final raw = error.toString().replaceFirst('Bad state: ', '');
    if (raw == '未知的截止提醒通知渠道') {
      return const ReminderUnknownDeadlineChannelError();
    }
    if (raw == '旧提醒未能清理，通知详情尚未关闭，请在提醒体检重试') {
      return const ReminderPrivacyCleanupIncompleteError();
    }
    if (raw == '隐私设置已保存，部分旧提醒未更新，请在提醒体检重试') {
      return const ReminderPrivacySavedPartialUpdateError();
    }
    if (raw == '设置已保存，但后台提醒设置未确认，请重试') {
      return const ReminderBackgroundControlsUnconfirmedError();
    }
    if (raw.contains('SocketException') ||
        raw.contains('Failed host lookup') ||
        raw.contains('Connection') ||
        raw.contains('timeout')) {
      return const ReminderNetworkError();
    }
    if (raw.contains('没有获取到作业')) {
      return const ReminderEmptyFetchError();
    }
    if (raw.contains('同步失败')) {
      return const ReminderSyncFailedError();
    }
    return ReminderOperationFailedError(raw);
  }
}

final class ReminderUnknownDeadlineChannelError extends ReminderError {
  const ReminderUnknownDeadlineChannelError();

  @override
  bool operator ==(Object other) =>
      other is ReminderUnknownDeadlineChannelError;

  @override
  int get hashCode => (ReminderUnknownDeadlineChannelError).hashCode;
}

final class ReminderPrivacyCleanupIncompleteError extends ReminderError {
  const ReminderPrivacyCleanupIncompleteError();

  @override
  bool operator ==(Object other) =>
      other is ReminderPrivacyCleanupIncompleteError;

  @override
  int get hashCode => (ReminderPrivacyCleanupIncompleteError).hashCode;
}

final class ReminderPrivacySavedPartialUpdateError extends ReminderError {
  const ReminderPrivacySavedPartialUpdateError();

  @override
  bool operator ==(Object other) =>
      other is ReminderPrivacySavedPartialUpdateError;

  @override
  int get hashCode => (ReminderPrivacySavedPartialUpdateError).hashCode;
}

final class ReminderBackgroundControlsUnconfirmedError extends ReminderError {
  const ReminderBackgroundControlsUnconfirmedError();

  @override
  bool operator ==(Object other) =>
      other is ReminderBackgroundControlsUnconfirmedError;

  @override
  int get hashCode => (ReminderBackgroundControlsUnconfirmedError).hashCode;
}

final class ReminderStorageWriteError extends ReminderError {
  const ReminderStorageWriteError(this.message);

  final String message;

  @override
  bool operator ==(Object other) =>
      other is ReminderStorageWriteError && other.message == message;

  @override
  int get hashCode => Object.hash(ReminderStorageWriteError, message);
}

final class ReminderNetworkError extends ReminderError {
  const ReminderNetworkError();

  @override
  bool operator ==(Object other) => other is ReminderNetworkError;

  @override
  int get hashCode => (ReminderNetworkError).hashCode;
}

final class ReminderEmptyFetchError extends ReminderError {
  const ReminderEmptyFetchError();

  @override
  bool operator ==(Object other) => other is ReminderEmptyFetchError;

  @override
  int get hashCode => (ReminderEmptyFetchError).hashCode;
}

final class ReminderSyncFailedError extends ReminderError {
  const ReminderSyncFailedError();

  @override
  bool operator ==(Object other) => other is ReminderSyncFailedError;

  @override
  int get hashCode => (ReminderSyncFailedError).hashCode;
}

final class ReminderOperationFailedError extends ReminderError {
  const ReminderOperationFailedError(this.message);

  final String message;

  @override
  bool operator ==(Object other) =>
      other is ReminderOperationFailedError && other.message == message;

  @override
  int get hashCode => Object.hash(ReminderOperationFailedError, message);
}

/// Pure formatter mapping typed [DomainError] values to user-facing Chinese
/// messages identical to the pre-refactor baseline.
abstract final class DomainErrorMessages {
  static String _appendReportSuffix(String base, bool reportPersistFailed) =>
      reportPersistFailed ? '$base；同步结果未能保存，请重试' : base;

  static String describe(DomainError error) => switch (error) {
    SessionAgreementRequiredError() => '请先阅读并同意服务协议和隐私协议',
    SessionNotificationClickMissingError(:final message) => message,
    SessionNativeCleanupPersistError(:final causeMessage) =>
      '退出后原生提醒清理未确认，且清理目标未能保存：$causeMessage',
    SessionLogoutWarningError(:final message) => message,
    SessionStorageWriteError(:final message) => message,
    SessionNetworkError() => '作业刷新失败，请检查网络后再试。',
    SessionEmptyFetchError() => '暂时没有刷新到作业。如果你确认学习通里有未完成作业，请稍后再试。',
    SessionSyncFailedError() => '学习通作业同步失败，请稍后再试。',
    SessionOperationFailedError(:final message) =>
      message.isEmpty ? '操作没有完成，请稍后再试。' : message,
    SyncCancelledError() => '本次同步已取消',
    SyncChapterTargetNotFoundError(:final hasCourseKey) =>
      hasCourseKey ? '未找到目标课程，请先同步课程列表' : '当前没有已关注的课程',
    SyncChapterCancelledError(:final updatedCount) =>
      updatedCount > 0 ? '已取消读取，已保存前 $updatedCount 门课的章节进度' : '已取消读取章节进度',
    SyncChapterPartialOrFailedError(:final message) => message,
    SyncPeerCheckFailedCoalescedError() => '另一轮作业检查未成功，本次合并到现有节奏，不立即重试',
    SyncCloudPublicationPendingError() => '云同步已保存的数据暂未载入，请重试',
    SyncRemoteAuthorizationChangedError() => '提醒任务的会话已变化，已跳过本次后台读取',
    SyncReportPersistFailedError() => '作业数据已保存，但同步结果记录未能保存；请重新同步核对',
    SyncLocalRefreshFailedError(:final reportPersistAlsoFailed) =>
      reportPersistAlsoFailed
          ? '作业数据已保存，但同步后的本机状态刷新未完成；请重新打开或重新同步核对；同步状态记录也未能保存'
          : '作业数据已保存，但同步后的本机状态刷新未完成；请重新打开或重新同步核对',
    SyncPartialWarningsError(:final message) => message,
    SyncStorageWriteError(:final message, :final reportPersistFailed) =>
      _appendReportSuffix(message, reportPersistFailed),
    SyncNetworkError(:final reportPersistFailed) => _appendReportSuffix(
      '作业刷新失败，请检查网络后再试。',
      reportPersistFailed,
    ),
    SyncEmptyFetchError(:final reportPersistFailed) => _appendReportSuffix(
      '暂时没有刷新到作业。如果你确认学习通里有未完成作业，请稍后再试。',
      reportPersistFailed,
    ),
    SyncRemoteFailedError(:final reportPersistFailed) => _appendReportSuffix(
      '学习通作业同步失败，请稍后再试。',
      reportPersistFailed,
    ),
    SyncOperationFailedError(:final message, :final reportPersistFailed) =>
      _appendReportSuffix(
        message.isEmpty ? '操作没有完成，请稍后再试。' : message,
        reportPersistFailed,
      ),
    ReminderUnknownDeadlineChannelError() => '未知的截止提醒通知渠道',
    ReminderPrivacyCleanupIncompleteError() => '旧提醒未能清理，通知详情尚未关闭，请在提醒体检重试',
    ReminderPrivacySavedPartialUpdateError() => '隐私设置已保存，部分旧提醒未更新，请在提醒体检重试',
    ReminderBackgroundControlsUnconfirmedError() => '设置已保存，但后台提醒设置未确认，请重试',
    ReminderStorageWriteError(:final message) => message,
    ReminderNetworkError() => '作业刷新失败，请检查网络后再试。',
    ReminderEmptyFetchError() => '暂时没有刷新到作业。如果你确认学习通里有未完成作业，请稍后再试。',
    ReminderSyncFailedError() => '学习通作业同步失败，请稍后再试。',
    ReminderOperationFailedError(:final message) =>
      message.isEmpty ? '操作没有完成，请稍后再试。' : message,
  };

  /// Maps an arbitrary exception to its baseline user-facing Chinese message.
  static String friendlyMessageFromObject(Object error) =>
      describe(SessionError.fromException(error));
}

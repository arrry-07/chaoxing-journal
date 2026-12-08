import 'package:campus_client/campus_client.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:journal_core/journal_core.dart';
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

/// Sealed error hierarchy for personal workspace, manual study notebook, home
/// filters, optimistic pins, course notices/chapters, local coursework state,
/// course term preferences, and display preferences (`PersonalController` &
/// `DisplayPreferencesController`).
@immutable
sealed class PersonalError extends DomainError {
  const PersonalError();

  factory PersonalError.fromException(Object error) {
    if (error is PersonalError) {
      return error;
    }
    if (error is LocalStorageWriteException) {
      return PersonalStorageWriteError(error.message);
    }
    final raw = error.toString().replaceFirst('Bad state: ', '');
    if (raw == '待办已达 500 条上限，请清理后再添加') {
      return const PersonalManualEntryLimitReachedError();
    }
    if (raw == '置顶更改未保存，请稍后重试') {
      return const PersonalPinSaveError();
    }
    if (raw == '显示设置未能保存，当前调整仅在本次使用时生效') {
      return const DisplayPreferencesSaveFailedError();
    }
    if (raw == '显示设置已保存，小组件更新失败，请稍后刷新') {
      return const DisplayWidgetUpdateFailedError();
    }
    if (raw.contains('SocketException') ||
        raw.contains('Failed host lookup') ||
        raw.contains('Connection') ||
        raw.contains('timeout')) {
      return const PersonalNetworkError();
    }
    if (raw.contains('没有获取到作业')) {
      return const PersonalEmptyFetchError();
    }
    if (raw.contains('同步失败')) {
      return const PersonalSyncFailedError();
    }
    return PersonalOperationFailedError(raw);
  }
}

final class PersonalManualEntryLimitReachedError extends PersonalError {
  const PersonalManualEntryLimitReachedError();

  @override
  bool operator ==(Object other) =>
      other is PersonalManualEntryLimitReachedError;

  @override
  int get hashCode => (PersonalManualEntryLimitReachedError).hashCode;
}

final class PersonalPinSaveError extends PersonalError {
  const PersonalPinSaveError();

  @override
  bool operator ==(Object other) => other is PersonalPinSaveError;

  @override
  int get hashCode => (PersonalPinSaveError).hashCode;
}

final class DisplayPreferencesSaveFailedError extends PersonalError {
  const DisplayPreferencesSaveFailedError();

  @override
  bool operator ==(Object other) => other is DisplayPreferencesSaveFailedError;

  @override
  int get hashCode => (DisplayPreferencesSaveFailedError).hashCode;
}

final class DisplayWidgetUpdateFailedError extends PersonalError {
  const DisplayWidgetUpdateFailedError();

  @override
  bool operator ==(Object other) => other is DisplayWidgetUpdateFailedError;

  @override
  int get hashCode => (DisplayWidgetUpdateFailedError).hashCode;
}

final class PersonalStorageWriteError extends PersonalError {
  const PersonalStorageWriteError(this.message);

  final String message;

  @override
  bool operator ==(Object other) =>
      other is PersonalStorageWriteError && other.message == message;

  @override
  int get hashCode => Object.hash(PersonalStorageWriteError, message);
}

final class PersonalNetworkError extends PersonalError {
  const PersonalNetworkError();

  @override
  bool operator ==(Object other) => other is PersonalNetworkError;

  @override
  int get hashCode => (PersonalNetworkError).hashCode;
}

final class PersonalEmptyFetchError extends PersonalError {
  const PersonalEmptyFetchError();

  @override
  bool operator ==(Object other) => other is PersonalEmptyFetchError;

  @override
  int get hashCode => (PersonalEmptyFetchError).hashCode;
}

final class PersonalSyncFailedError extends PersonalError {
  const PersonalSyncFailedError();

  @override
  bool operator ==(Object other) => other is PersonalSyncFailedError;

  @override
  int get hashCode => (PersonalSyncFailedError).hashCode;
}

final class PersonalOperationFailedError extends PersonalError {
  const PersonalOperationFailedError(this.message);

  final String message;

  @override
  bool operator ==(Object other) =>
      other is PersonalOperationFailedError && other.message == message;

  @override
  int get hashCode => Object.hash(PersonalOperationFailedError, message);
}

/// Sanitized local persistence failure thrown by cloud-sync operations,
/// distinct from transport results.
class CloudSyncStorageException implements Exception {
  const CloudSyncStorageException();

  @override
  String toString() => '待办云同步本机存储操作失败，请重试';
}

/// Thrown after a replacement cloud-sync recovery code commits when deleting
/// the retired inactive key slot fails.
class RetiredCloudSyncKeyCleanupException extends CloudSyncStorageException {
  const RetiredCloudSyncKeyCleanupException();

  @override
  String toString() => '恢复已提交，旧云同步恢复码清理未完成';
}

/// Sealed error hierarchy for end-to-end encrypted manual-entry & settings
/// cloud synchronization (`CloudSyncController`).
@immutable
sealed class CloudSyncError extends DomainError {
  const CloudSyncError();

  factory CloudSyncError.fromException(Object error) {
    if (error is CloudSyncError) {
      return error;
    }
    if (error is RetiredCloudSyncKeyCleanupException) {
      return const CloudSyncRetiredKeyCleanupError();
    }
    if (error is CloudSyncStorageException) {
      return const CloudSyncLocalStorageError();
    }
    return const CloudSyncLocalStorageError();
  }
}

final class CloudSyncLocalStorageError extends CloudSyncError {
  const CloudSyncLocalStorageError();

  @override
  bool operator ==(Object other) => other is CloudSyncLocalStorageError;

  @override
  int get hashCode => (CloudSyncLocalStorageError).hashCode;
}

final class CloudSyncRetiredKeyCleanupError extends CloudSyncError {
  const CloudSyncRetiredKeyCleanupError();

  @override
  bool operator ==(Object other) => other is CloudSyncRetiredKeyCleanupError;

  @override
  int get hashCode => (CloudSyncRetiredKeyCleanupError).hashCode;
}

final class CloudSyncStatusFailureError extends CloudSyncError {
  const CloudSyncStatusFailureError(this.status);

  final CloudSyncStatus status;

  @override
  bool operator ==(Object other) =>
      other is CloudSyncStatusFailureError && other.status == status;

  @override
  int get hashCode => Object.hash(CloudSyncStatusFailureError, status);
}

/// Sealed error hierarchy for CSUST campus binding, refreshes, schedule
/// notification projection, and unbinding (`CampusController`).
@immutable
sealed class CampusError extends DomainError {
  const CampusError();

  factory CampusError.fromException(Object error) => switch (error) {
    final CampusError typed => typed,
    CampusAuthException(issue: CampusAuthIssue.credentials) =>
      const CampusInvalidCredentialsError(),
    CampusAuthException(issue: CampusAuthIssue.captcha) =>
      const CampusCaptchaChallengeError(),
    CampusAuthException(issue: CampusAuthIssue.profile) =>
      const CampusProfileIncompleteError(),
    CampusAuthException(issue: CampusAuthIssue.platformPassword) =>
      const CampusPhysicsPasswordRejectedError(),
    CampusAuthException() => const CampusAuthExpiredError(),
    CampusRequestException(code: CampusRequestFailure.configuration) =>
      const CampusQueryConfigurationError(),
    CampusRequestException(code: CampusRequestFailure.malformed) =>
      const CampusMalformedResponseError(),
    _ => const CampusServiceUnavailableError(),
  };
}

final class CampusBoundStudentIdMismatchError extends CampusError {
  const CampusBoundStudentIdMismatchError();

  @override
  bool operator ==(Object other) => other is CampusBoundStudentIdMismatchError;

  @override
  int get hashCode => (CampusBoundStudentIdMismatchError).hashCode;
}

final class CampusCaptchaInputRequiredError extends CampusError {
  const CampusCaptchaInputRequiredError();

  @override
  bool operator ==(Object other) => other is CampusCaptchaInputRequiredError;

  @override
  int get hashCode => (CampusCaptchaInputRequiredError).hashCode;
}

final class CampusInvalidCredentialsError extends CampusError {
  const CampusInvalidCredentialsError();

  @override
  bool operator ==(Object other) => other is CampusInvalidCredentialsError;

  @override
  int get hashCode => (CampusInvalidCredentialsError).hashCode;
}

final class CampusCaptchaChallengeError extends CampusError {
  const CampusCaptchaChallengeError();

  @override
  bool operator ==(Object other) => other is CampusCaptchaChallengeError;

  @override
  int get hashCode => (CampusCaptchaChallengeError).hashCode;
}

final class CampusProfileIncompleteError extends CampusError {
  const CampusProfileIncompleteError();

  @override
  bool operator ==(Object other) => other is CampusProfileIncompleteError;

  @override
  int get hashCode => (CampusProfileIncompleteError).hashCode;
}

final class CampusPhysicsPasswordRejectedError extends CampusError {
  const CampusPhysicsPasswordRejectedError();

  @override
  bool operator ==(Object other) => other is CampusPhysicsPasswordRejectedError;

  @override
  int get hashCode => (CampusPhysicsPasswordRejectedError).hashCode;
}

final class CampusAuthExpiredError extends CampusError {
  const CampusAuthExpiredError();

  @override
  bool operator ==(Object other) => other is CampusAuthExpiredError;

  @override
  int get hashCode => (CampusAuthExpiredError).hashCode;
}

final class CampusQueryConfigurationError extends CampusError {
  const CampusQueryConfigurationError();

  @override
  bool operator ==(Object other) => other is CampusQueryConfigurationError;

  @override
  int get hashCode => (CampusQueryConfigurationError).hashCode;
}

final class CampusMalformedResponseError extends CampusError {
  const CampusMalformedResponseError();

  @override
  bool operator ==(Object other) => other is CampusMalformedResponseError;

  @override
  int get hashCode => (CampusMalformedResponseError).hashCode;
}

final class CampusServiceUnavailableError extends CampusError {
  const CampusServiceUnavailableError();

  @override
  bool operator ==(Object other) => other is CampusServiceUnavailableError;

  @override
  int get hashCode => (CampusServiceUnavailableError).hashCode;
}

final class CampusCorruptedSourceCacheError extends CampusError {
  const CampusCorruptedSourceCacheError();

  @override
  bool operator ==(Object other) => other is CampusCorruptedSourceCacheError;

  @override
  int get hashCode => (CampusCorruptedSourceCacheError).hashCode;
}

final class CampusRestoreFailedError extends CampusError {
  const CampusRestoreFailedError();

  @override
  bool operator ==(Object other) => other is CampusRestoreFailedError;

  @override
  int get hashCode => (CampusRestoreFailedError).hashCode;
}

final class CampusNotificationScheduleError extends CampusError {
  const CampusNotificationScheduleError();

  @override
  bool operator ==(Object other) => other is CampusNotificationScheduleError;

  @override
  int get hashCode => (CampusNotificationScheduleError).hashCode;
}

final class CampusSaveFailedError extends CampusError {
  const CampusSaveFailedError();

  @override
  bool operator ==(Object other) => other is CampusSaveFailedError;

  @override
  int get hashCode => (CampusSaveFailedError).hashCode;
}

/// Sealed error hierarchy for dual-source release checks, APK transfer,
/// signature/identity inspection, and system installer handoff
/// (`AppUpdateController`).
@immutable
sealed class AppUpdateError extends DomainError {
  const AppUpdateError();

  factory AppUpdateError.fromTransferOrInstallException(
    Object error, {
    required String fallback,
    bool reverifyDuringInstall = false,
  }) => switch (error) {
    final AppUpdateError typed => typed,
    StateError(:final message) => AppUpdateVerificationError(
      message.toString(),
      reverifyDuringInstall: reverifyDuringInstall,
    ),
    DioException(type: DioExceptionType.connectionTimeout) =>
      AppUpdateConnectionTimeoutError(
        reverifyDuringInstall: reverifyDuringInstall,
      ),
    DioException(type: DioExceptionType.receiveTimeout) =>
      AppUpdateReceiveTimeoutError(
        reverifyDuringInstall: reverifyDuringInstall,
      ),
    _ =>
      reverifyDuringInstall
          ? AppUpdateVerificationError(fallback, reverifyDuringInstall: true)
          : AppUpdateOperationFailedError(fallback),
  };
}

final class AppUpdateIgnoreSaveFailedError extends AppUpdateError {
  const AppUpdateIgnoreSaveFailedError();

  @override
  bool operator ==(Object other) => other is AppUpdateIgnoreSaveFailedError;

  @override
  int get hashCode => (AppUpdateIgnoreSaveFailedError).hashCode;
}

final class AppUpdateNetworkCheckError extends AppUpdateError {
  const AppUpdateNetworkCheckError();

  @override
  bool operator ==(Object other) => other is AppUpdateNetworkCheckError;

  @override
  int get hashCode => (AppUpdateNetworkCheckError).hashCode;
}

final class AppUpdateConnectionTimeoutError extends AppUpdateError {
  const AppUpdateConnectionTimeoutError({this.reverifyDuringInstall = false});

  final bool reverifyDuringInstall;

  @override
  bool operator ==(Object other) =>
      other is AppUpdateConnectionTimeoutError &&
      other.reverifyDuringInstall == reverifyDuringInstall;

  @override
  int get hashCode =>
      Object.hash(AppUpdateConnectionTimeoutError, reverifyDuringInstall);
}

final class AppUpdateReceiveTimeoutError extends AppUpdateError {
  const AppUpdateReceiveTimeoutError({this.reverifyDuringInstall = false});

  final bool reverifyDuringInstall;

  @override
  bool operator ==(Object other) =>
      other is AppUpdateReceiveTimeoutError &&
      other.reverifyDuringInstall == reverifyDuringInstall;

  @override
  int get hashCode =>
      Object.hash(AppUpdateReceiveTimeoutError, reverifyDuringInstall);
}

final class AppUpdateVerificationError extends AppUpdateError {
  const AppUpdateVerificationError(
    this.reason, {
    this.reverifyDuringInstall = false,
  });

  final String reason;
  final bool reverifyDuringInstall;

  @override
  bool operator ==(Object other) =>
      other is AppUpdateVerificationError &&
      other.reason == reason &&
      other.reverifyDuringInstall == reverifyDuringInstall;

  @override
  int get hashCode =>
      Object.hash(AppUpdateVerificationError, reason, reverifyDuringInstall);
}

final class AppUpdateOperationFailedError extends AppUpdateError {
  const AppUpdateOperationFailedError(this.message);

  final String message;

  @override
  bool operator ==(Object other) =>
      other is AppUpdateOperationFailedError && other.message == message;

  @override
  int get hashCode => Object.hash(AppUpdateOperationFailedError, message);
}

/// Pure formatter mapping typed [DomainError] values to user-facing Chinese
/// messages identical to the pre-refactor baseline.
abstract final class DomainErrorMessages {
  static String _appendReportSuffix(String base, bool reportPersistFailed) =>
      reportPersistFailed ? '$base；同步结果未能保存，请重试' : base;

  static String _appendRedownloadSuffix(String base, bool duringInstall) =>
      duringInstall ? '$base，请重新下载' : base;

  static String describeCloudSyncStatus(CloudSyncStatus status) =>
      switch (status) {
        CloudSyncStatus.disabled => '待办云同步未开启',
        CloudSyncStatus.notConfigured => '待办云同步服务暂未配置',
        CloudSyncStatus.synced => '待办云同步已完成',
        CloudSyncStatus.recoveredPending => '已验证恢复码，仍有待上传的云同步变更',
        CloudSyncStatus.sessionChanged => '账号会话已变化，本次云同步已跳过',
        CloudSyncStatus.vaultNotFound => '未找到该恢复码对应的云同步空间',
        CloudSyncStatus.vaultIdentityUnverified => '本机存在待同步删除记录，恢复码无法核验原空间身份',
        CloudSyncStatus.authenticationFailed => '云同步恢复码鉴权未通过',
        CloudSyncStatus.unavailable => '云同步服务暂不可用，请稍后再试',
        CloudSyncStatus.rateLimited => '云同步请求过于频繁，请稍后再试',
        CloudSyncStatus.invalidRemoteData => '云端同步记录校验未通过，已保留本机数据',
        CloudSyncStatus.invalidLocalData => '本机待办或检查点状态异常，已跳过云同步',
        CloudSyncStatus.settingsOutboxDamaged => '云同步设置发件箱待恢复，请稍后重试',
        CloudSyncStatus.capacityExceeded => '云同步内容超出单条或空间容量上限',
        CloudSyncStatus.conflictsPending => '已保留冲突编辑副本，请核对后继续同步',
      };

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
    PersonalManualEntryLimitReachedError() => '待办已达 500 条上限，请清理后再添加',
    PersonalPinSaveError() => '置顶更改未保存，请稍后重试',
    DisplayPreferencesSaveFailedError() => '显示设置未能保存，当前调整仅在本次使用时生效',
    DisplayWidgetUpdateFailedError() => '显示设置已保存，小组件更新失败，请稍后刷新',
    PersonalStorageWriteError(:final message) => message,
    PersonalNetworkError() => '作业刷新失败，请检查网络后再试。',
    PersonalEmptyFetchError() => '暂时没有刷新到作业。如果你确认学习通里有未完成作业，请稍后再试。',
    PersonalSyncFailedError() => '学习通作业同步失败，请稍后再试。',
    PersonalOperationFailedError(:final message) =>
      message.isEmpty ? '操作没有完成，请稍后再试。' : message,
    CloudSyncLocalStorageError() => '待办云同步本机存储操作失败，请重试',
    CloudSyncRetiredKeyCleanupError() => '恢复已提交，旧云同步恢复码清理未完成',
    CloudSyncStatusFailureError(:final status) => describeCloudSyncStatus(
      status,
    ),
    CampusBoundStudentIdMismatchError() => '请使用已经绑定的校园学号',
    CampusCaptchaInputRequiredError() => '请输入图形验证码',
    CampusInvalidCredentialsError() => '统一认证账号或密码有误',
    CampusCaptchaChallengeError() => '学校要求图形验证码，请重新验证校园账号',
    CampusProfileIncompleteError() => '请先去学校统一认证页面完善资料',
    CampusPhysicsPasswordRejectedError() => '大物实验平台拒绝了密码',
    CampusAuthExpiredError() => '校园登录状态已过期，请重新验证',
    CampusQueryConfigurationError() => '这项校园查询还缺少配置',
    CampusMalformedResponseError() => '校园页面格式异常，已保留上次记录',
    CampusServiceUnavailableError() => '校园服务暂不可用，已保留上次记录',
    CampusCorruptedSourceCacheError() => '本机缓存无法读取，请刷新',
    CampusRestoreFailedError() => '校园记录暂时无法恢复',
    CampusNotificationScheduleError() => '校园提醒暂未排程，下次打开应用时重试',
    CampusSaveFailedError() => '校园记录未能保存',
    AppUpdateIgnoreSaveFailedError() => '未能保存忽略设置，请重试或直接关闭',
    AppUpdateNetworkCheckError() => '检查更新失败，请重试',
    AppUpdateConnectionTimeoutError(:final reverifyDuringInstall) =>
      _appendRedownloadSuffix('连接更新服务器超时，请检查网络后重试', reverifyDuringInstall),
    AppUpdateReceiveTimeoutError(:final reverifyDuringInstall) =>
      _appendRedownloadSuffix('下载响应超时，请稍后重试', reverifyDuringInstall),
    AppUpdateVerificationError(:final reason, :final reverifyDuringInstall) =>
      _appendRedownloadSuffix(reason, reverifyDuringInstall),
    AppUpdateOperationFailedError(:final message) => message,
  };

  /// Maps an arbitrary exception to its baseline user-facing Chinese message.
  static String friendlyMessageFromObject(Object error) =>
      describe(SessionError.fromException(error));
}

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

/// Pure formatter mapping typed [DomainError] values to user-facing Chinese
/// messages identical to the pre-refactor baseline.
abstract final class DomainErrorMessages {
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
  };

  /// Maps an arbitrary exception to its baseline user-facing Chinese message.
  static String friendlyMessageFromObject(Object error) =>
      describe(SessionError.fromException(error));
}

import 'package:journal_core/journal_core.dart';

/// A journal or course write could not be confirmed against durable storage.
///
/// The preference plugin updates its in-process cache before the platform
/// write completes, so a failed write must be verified with
/// SharedPreferences.reload before callers decide that nothing was stored.
class LocalStorageWriteException implements Exception {
  const LocalStorageWriteException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// The operation succeeded, but lease cleanup was not confirmed.
class LocalStorageLeaseReleaseException extends StateError {
  LocalStorageLeaseReleaseException(Object error)
    : super('本机数据已写入，但写租约释放未确认：$error');
}

/// The ordered v2 pins are durable, but their legacy mirror was not saved.
class LocalPinMirrorWriteException extends StateError {
  LocalPinMirrorWriteException(Object error)
    : super('置顶已保存，但旧版兼容记录写入未确认：$error');
}

/// A serialized write was aborted because the active account or native session
/// changed before the transaction could commit.
class StaleSessionWriteException extends StateError {
  StaleSessionWriteException(super.message);
}

typedef CloudSyncSettings = ({CloudSyncMetadata? metadata, bool alternateKey});

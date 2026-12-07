/// Narrow port abstracting the native cross-engine write lease used by
/// account-scoped repository serialization.
///
/// Invariant (master plan #3): foreground and headless background Flutter
/// engines serialize local persistence through this write lease and retry
/// unconfirmed lease releases without hiding primary persistence errors.
abstract interface class WriteLeasePort {
  const factory WriteLeasePort.unbound() = _UnboundWriteLeasePort;

  Future<bool> acquireWriteLease(String owner);

  Future<void> releaseWriteLease(String owner);

  void schedulePendingWriteReleaseRetry(
    String owner, {
    Duration delay = const Duration(seconds: 2),
  });

  void cancelPendingWriteReleaseRetry(String owner);
}

final class _UnboundWriteLeasePort implements WriteLeasePort {
  const _UnboundWriteLeasePort();

  @override
  Future<bool> acquireWriteLease(String owner) => throw StateError(
    'WriteLeasePort must be supplied when crossEngineLockEnabled is true',
  );

  @override
  Future<void> releaseWriteLease(String owner) => throw StateError(
    'WriteLeasePort must be supplied when crossEngineLockEnabled is true',
  );

  @override
  void schedulePendingWriteReleaseRetry(
    String owner, {
    Duration delay = const Duration(seconds: 2),
  }) {}

  @override
  void cancelPendingWriteReleaseRetry(String owner) {}
}

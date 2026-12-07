/// Narrow port abstracting the native cross-engine write lease used by
/// account-scoped repository serialization.
///
/// Invariant (master plan #3): foreground and headless background Flutter
/// engines serialize local persistence through this write lease and retry
/// unconfirmed lease releases without hiding primary persistence errors.
abstract interface class WriteLeasePort {
  Future<bool> acquireWriteLease(String owner);

  Future<void> releaseWriteLease(String owner);

  void schedulePendingWriteReleaseRetry(
    String owner, {
    Duration delay = const Duration(seconds: 2),
  });

  void cancelPendingWriteReleaseRetry(String owner);
}

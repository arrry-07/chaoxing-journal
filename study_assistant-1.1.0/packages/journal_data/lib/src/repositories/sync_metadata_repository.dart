import 'package:journal_core/journal_core.dart';

/// Persisted sync timestamps, report, and server backoff metadata loaded
/// during account restore.
typedef SyncMetadataSnapshot = ({
  DateTime? lastSyncAttemptAt,
  DateTime? lastSyncDataAt,
  SyncReport? report,
  DateTime? serverBackoffUntil,
});

/// Durable timestamps inspected during external cross-engine reconciliation.
typedef ExternalSyncTimestamps = ({
  bool switchCheckpointPresent,
  bool ownerMatches,
  DateTime? syncAttemptAt,
  DateTime? syncDataAt,
});

/// Reloaded sync report and backoff state observed during external sync
/// reconciliation.
typedef PersistedSyncReportReload = ({
  SyncReport? report,
  DateTime? syncAttemptAt,
  DateTime? syncDataAt,
  DateTime? serverBackoffUntil,
});

/// Narrow class-B contract for sync metadata, backoff, external reconciliation
/// reads, and change-log persistence (planned to merge into
/// `CourseworkRepository` in P2 part 2).
///
/// Invariants:
/// 1. Cross-engine freshness (ruling P2-6, master plan #3): external
///    reconciliation and backoff reads preserve the baseline reload ordering.
/// 2. Single-lease change log (ruling P2-6): [recordAndLoadAssignmentChanges]
///    records the delta and returns both the full list and current delta inside one
///    repository write lease so another engine cannot interleave between write
///    and reload.
/// 3. Report ordering (B7): final sync report persistence completes before
///    journal reload and native reminder plan application.
abstract interface class SyncMetadataRepository {
  Future<SyncMetadataSnapshot> loadSyncMetadata(
    String account, {
    Future<bool> Function()? canCommit,
  });

  Future<void> saveSyncReport(
    SyncReport report,
    String account, {
    Future<bool> Function()? canCommit,
  });

  Future<void> saveSyncAttemptAt(
    DateTime at,
    String account, {
    Future<bool> Function()? canCommit,
  });

  Future<void> saveSyncDataAt(
    DateTime at,
    String account, {
    Future<bool> Function()? canCommit,
  });

  Future<void> updateServerBackoff(
    DateTime? until,
    String account, {
    Future<bool> Function()? canCommit,
  });

  Future<ExternalSyncTimestamps> loadExternalSyncTimestamps(String account);

  Future<PersistedSyncReportReload?> reloadPersistedSyncReport(String account);

  Future<List<AssignmentChange>> loadAssignmentChanges(String account);

  Future<({List<AssignmentChange> all, List<AssignmentChange> delta})>
  recordAndLoadAssignmentChanges(
    List<Assignment> previous,
    List<Assignment> current,
    Set<String> observedIds,
    String account, {
    bool completeSync = true,
    DateTime? at,
    Future<bool> Function()? canCommit,
  });
}

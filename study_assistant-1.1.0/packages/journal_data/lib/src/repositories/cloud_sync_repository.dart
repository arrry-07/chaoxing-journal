import 'package:journal_core/journal_core.dart';

import '../cloud_sync_snapshots.dart';
import '../storage_exceptions.dart';

/// Account-scoped end-to-end encrypted cloud-sync local metadata and atomic
/// commit repository contract.
///
/// Invariants:
/// 1. Secret isolation (master plan #6): recovery codes and master keys are
///    never stored in this repository; only local sync metadata, outbox state,
///    and atomic domain commits live here.
/// 2. CAS zero-write rejection (ruling P2-8, R2-Q4): once pre-transaction
///    recovery has completed, a CAS mismatch in [commitCloudSyncSnapshot],
///    [saveCloudSettingsProgress], or [commitCloudSettingsSnapshot] aborts
///    with zero writes (and without invoking [stageKey]) so newer peer writes
///    are never rolled back or overwritten.
/// 3. Cross-domain transaction ownership (13.1 #1): [commitCloudSettingsSnapshot]
///    atomically commits pins, legacy pin mirror, course term preferences,
///    settings metadata, and conditional [LocalCourseworkState] changes inside
///    one checkpointed transaction.
/// 4. Recovery fence: pending checkpoint recovery blocks cloud push and
///    settings snapshot loading until explicitly cleared with the matching
///    recovery fingerprint.
/// 5. Snapshot ownership (`covariant`): the `expected` snapshot passed to
///    [commitCloudSyncSnapshot], [saveCloudSettingsProgress], and
///    [commitCloudSettingsSnapshot] must originate from the same repository
///    implementation. Implementations narrow `expected` with `covariant`; a
///    mismatched snapshot type throws [TypeError] before entering the method
///    body (before acquiring any lease or performing any read/write).
abstract interface class CloudSyncRepository {
  Future<CloudSyncSettings> loadCloudSyncSettings(
    String account, {
    required Future<bool> Function() canCommit,
  });

  Future<CloudSyncSnapshot> loadCloudSyncSnapshot(
    String account, {
    required Future<bool> Function() canCommit,
  });

  Future<
    ({
      CloudSyncSnapshot cloud,
      PinnedAssignments pins,
      CourseTermPreferences courses,
      LocalCourseworkState coursework,
    })
  >
  loadCloudPublication(
    String account, {
    required Future<bool> Function() canCommit,
  });

  Future<void> commitCloudSyncSnapshot(
    String account,
    covariant CloudSyncSnapshot expected,
    StudyNotebook notebook,
    CloudSyncSettings settings, {
    required Future<bool> Function() canCommit,
    Future<void> Function()? stageKey,
    void Function()? didCommit,
  });

  Future<CloudSettingsSnapshot> loadCloudSettingsSnapshot(
    String account, {
    required Future<bool> Function() canCommit,
  });

  Future<CloudSettingsSnapshot> saveCloudSettingsProgress(
    String account,
    covariant CloudSettingsSnapshot expected,
    String metadata, {
    required Future<bool> Function() canCommit,
  });

  Future<bool> commitCloudSettingsSnapshot(
    String account,
    covariant CloudSettingsSnapshot expected,
    PinnedAssignments pins,
    CourseTermPreferences courses,
    String metadata, {
    required Future<bool> Function() canCommit,
    Map<String, CourseworkSyncChange> courseworkChanges = const {},
    void Function(LocalCourseworkState)? didCommit,
    bool promoteStagedPinReconcile = false,
  });

  Future<void> clearCloudSettingsMetadata(
    String account, {
    required Future<bool> Function() canCommit,
  });

  Future<bool> cloudPushIsAllowed(
    String account, {
    required Future<bool> Function() canCommit,
  });
}

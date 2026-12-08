import 'package:journal_core/journal_core.dart';

import '../repositories/account_session_repository.dart';
import '../repositories/cloud_sync_repository.dart';
import '../repositories/coursework_repository.dart';
import '../repositories/notification_ledger_repository.dart';
import '../repositories/personal_state_repository.dart';

/// Callback used by host test suites (`flutter test` or `dart test`) to
/// register each behavioral contract case without making `journal_data` depend
/// on `package:test` at runtime.
typedef ContractTestRegistrar =
    void Function(String description, Future<void> Function() body);

/// Pure assignment merge signature matching `LocalAssignmentRepository.mergeAssignments`
/// for behavioral contract verification (CT-14).
typedef AssignmentPureMerger =
    List<Assignment> Function(
      List<Assignment> existing,
      List<Assignment> incoming, {
      Set<String> hiddenCompletedIds,
      bool includeCompleted,
    });

/// Logical storage slots addressable by behavioral contract tests without
/// leaking physical SharedPreferences key names (ruling P2-4, 13.1 #2).
enum LogicalStorageSlot {
  notebook,
  syncCheckpoint,
  unfollowedCourses,
  reminderOffsets,
}

/// Logical persistence write boundaries addressable by fault injection and
/// crash-interruption capture (ruling P2-4, P2-5).
enum LogicalWriteStep {
  /// Writing the damaged-value backup slot during notebook corruption recovery (CT-05).
  notebookRecoveryBackupWrite,

  /// Writing the legacy pin compatibility mirror after authoritative v2 pins
  /// succeed (CT-08 isolated mirror-key CAS verification).
  pinnedLegacyMirrorWrite,

  /// Writing cloud-sync metadata right after writing notebook in a two-key
  /// notebook sync transaction (P2-5 crash-restart recovery).
  notebookSyncMetadataWrite,

  /// Writing conditional coursework state during `commitCloudSettingsSnapshot` (CT-09).
  cloudSettingsCourseworkWrite,

  /// Writing the final `courseTermPreferences` segment in `restoreBackupSnapshot` (CT-10).
  backupCourseTermWrite,
}

/// Fault modes for notification two-phase `committed` journal write ACK loss
/// (ruling P2-4 / Astra B4 CT-13).
enum NotificationCommitWriteFault {
  none,

  /// Committed record reaches durable storage, platform write throws, the
  /// inner verification reload fails, and the outer recovery reload sees the
  /// exact committed batch record.
  ackLostInnerReloadFailsOuterSeesCommitted,

  /// Committed write fails and the outer reload observes a different batch
  /// record with the same phase (state ambiguous -> retain both batches).
  ackLostOuterSeesDifferentBatch,

  /// Committed write fails and the outer reload observes that the prior
  /// staging record has vanished (-> recreate staging before cancelling new).
  ackLostOuterSeesMissingStaging,
}

/// Opaque snapshot of the underlying durable storage image captured at a
/// simulated process crash boundary (ruling P2-5).
abstract interface class StorageStateImage {}

/// Second repository facade bound to the same backing store (CT-08, CT-09).
///
/// Boundary note (ruling P2-5): under `SharedPreferences` inside a single Dart
/// isolate, two repository objects share the plugin's in-process singleton
/// cache; this exercises CAS mismatch rejection but does not independently
/// prove cross-isolate / cross-engine cache invalidation.
abstract interface class StorageContractPeer {
  PersonalStateRepository get personal;

  CloudSyncRepository get cloudSync;
}

/// Logical pending OS notification record used by CT-12 / CT-13.
class ContractPendingNotification {
  const ContractPendingNotification({required this.id, this.payload});

  final int id;
  final String? payload;
}

/// Logical active (delivered) OS notification record used by CT-12 / CT-13.
class ContractActiveNotification {
  const ContractActiveNotification({
    required this.id,
    this.payload,
    this.channelId,
    this.tag,
  });

  final int id;
  final String? payload;
  final String? channelId;
  final String? tag;
}

/// Behavioral contract driver wrapping the real notification transaction
/// orchestrator and a controlled notification plugin double (CT-12, CT-13).
abstract interface class NotificationContractDriver {
  void seedPendingNotification(ContractPendingNotification notification);

  void seedActiveNotification(ContractActiveNotification notification);

  void configurePluginFailure({
    Set<int> failCancelIds = const <int>{},
    bool failCancelNewlyScheduled = false,
    bool failGetActiveNotifications = false,
  });

  Future<void> seedLedgerJournal(
    String category,
    NotificationScheduleJournal journal,
  );

  Future<void> seedLedgerActiveIds(String category, List<int> ids);

  void configureCommitWriteFault(NotificationCommitWriteFault fault);

  Future<void> recoverPendingSchedules();

  /// Runs real assignment rescheduling and returns the notification IDs newly
  /// passed to the plugin scheduler during this call.
  Future<List<int>> rescheduleAssignments(List<Assignment> assignments);

  List<int> get cancelledPluginIds;

  Set<int> get pendingPluginIds;

  String? get lastWarning;

  Future<NotificationScheduleJournal?> readJournal(String category);

  Future<List<int>> readActiveIds(String category);
}

/// Contract harness exposing strictly the capabilities required by behavioral
/// contract cases CT-01, CT-05, CT-06, CT-08, CT-09, CT-10, CT-12, CT-13,
/// CT-14, and P2-5 interrupted two-key notebook recovery (no speculative APIs
/// and no raw storage keys).
abstract interface class StorageContractHarness {
  AccountSessionRepository get session;

  CourseworkRepository get coursework;

  PersonalStateRepository get personal;

  CloudSyncRepository get cloudSync;

  NotificationContractDriver get notifications;

  AssignmentPureMerger get mergeAssignmentsPure;

  /// Reopens the repository against the same durable store after clearing
  /// in-memory repository and storage-plugin caches (cold restart simulation).
  Future<void> reopenRepository();

  /// Opens a peer repository bound to the same backing store (CT-08, CT-09).
  Future<StorageContractPeer> openPeerRepository();

  /// Seeds a corrupted payload into a logical storage slot (CT-05, CT-06).
  Future<void> seedCorruptedSlot(
    LogicalStorageSlot slot, {
    required String raw,
  });

  /// Returns an opaque digest of the raw value currently stored in [slot], or
  /// `null` if absent, so tests can prove an unrecoverable corrupted value was
  /// preserved byte-for-byte without naming physical keys (CT-05).
  Future<String?> inspectRawSlotDigest(LogicalStorageSlot slot);

  /// Returns whether [slot] is currently present in durable storage (CT-10).
  Future<bool> hasLogicalSlot(LogicalStorageSlot slot);

  /// Configures the next matching logical write boundary to fail (CT-05,
  /// CT-08, CT-09, CT-10) and resets the recorded fault hit count for [step].
  void failWritesOnStep(LogicalWriteStep step);

  /// Returns how many times the configured write fault for [step] actually
  /// triggered since the last [failWritesOnStep] / [clearWriteFaults], proving
  /// a failure reached the intended persistence boundary (CT-05d, CT-09, CT-10).
  int writeFaultHitCount(LogicalWriteStep step);

  /// Clears any active write-step fault injection and recorded hit counts.
  void clearWriteFaults();

  /// Number of durable logical mutations attempted since construction or the
  /// last [resetLogicalWriteCount] (CT-08, CT-09 zero-write proof).
  int get logicalWriteCount;

  void resetLogicalWriteCount();

  /// Runs [action] while capturing an independent copy of the durable store
  /// immediately before [step] executes, simulating an abrupt process crash
  /// before in-process catch-block rollback can run (ruling P2-5).
  Future<StorageStateImage> captureInterruptedStateAt(
    LogicalWriteStep step,
    Future<void> Function() action,
  );

  /// Replaces the backing store with an independent copy of [image] and
  /// reopens a fresh repository instance on top of it (ruling P2-5).
  Future<void> reopenFromImage(StorageStateImage image);

  Future<void> dispose();
}

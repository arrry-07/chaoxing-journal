import 'dart:async';

import 'package:journal_core/journal_core.dart';
import 'package:study_assistant_mobile/src/services/local_notification_service.dart';

/// Configurable in-memory fake for [LocalNotificationService] with call
/// recording and optional hooks (`onReschedule`, `onCancelPrivateSchedules`,
/// etc.) for fault injection and concurrency tests.
///
/// Only schedule/cancel side effects are stubbed by default; unconfigured
/// migration, channel-retirement, permission, and test-notification methods
/// delegate to [LocalNotificationService] so fakes never mask real channel
/// behavior unless explicitly requested.
class FakeNotificationService extends LocalNotificationService {
  FakeNotificationService({
    super.onPayload,
    super.clock,
    super.location,
    this.legacyAssignmentMigrationComplete,
    this.stubCancelPrivateSchedules = true,
    this.stubCancelCampusDetails = true,
    this.stubRemoveLegacyAssignmentSchedules = true,
    this.testNotificationResult,
    this.testManualNotificationResult,
    this.notificationsPermissionGranted,
    this.pendingScheduleRecovery,
    this.defaultDeadlineChannelId,
    this.healthSnapshot,
    this.onReschedule,
    this.onRescheduleManual,
    this.onRescheduleSummary,
    this.onRescheduleCampus,
    this.onCancelPrivateSchedules,
    this.onRemoveLegacyAssignmentSchedules,
  });

  bool? legacyAssignmentMigrationComplete;
  bool stubCancelPrivateSchedules;
  bool stubCancelCampusDetails;
  bool stubRemoveLegacyAssignmentSchedules;
  bool? testNotificationResult;
  bool? testManualNotificationResult;
  bool? notificationsPermissionGranted;
  bool? pendingScheduleRecovery;
  String? defaultDeadlineChannelId;
  ReminderHealth? healthSnapshot;

  FutureOr<void> Function(
    List<Assignment> assignments,
    List<int>? offsetsMinutes,
  )?
  onReschedule;
  FutureOr<void> Function(List<ManualEntry> entries)? onRescheduleManual;
  FutureOr<void> Function(
    List<Assignment> assignments,
    PersonalWorkspace personal,
    DateTime? lastSync,
  )?
  onRescheduleSummary;
  FutureOr<void> Function(
    List<CampusEntry> events,
    bool clearVisible,
    List<int>? courseworkOffsets,
  )?
  onRescheduleCampus;
  FutureOr<void> Function()? onCancelPrivateSchedules;
  FutureOr<void> Function()? onRemoveLegacyAssignmentSchedules;

  final List<List<Assignment>> rescheduledAssignmentBatches = [];
  final List<List<int>?> rescheduledOffsets = [];
  final List<List<ManualEntry>> rescheduledManualBatches = [];
  int cancelPrivateCount = 0;
  int cancelCampusDetailsCount = 0;
  int summaryRescheduleCount = 0;
  int removeLegacyAssignmentCount = 0;

  @override
  Future<bool> isLegacyAssignmentMigrationComplete() async =>
      legacyAssignmentMigrationComplete ??
      await super.isLegacyAssignmentMigrationComplete();

  @override
  Future<void> removeLegacyAssignmentSchedules() async {
    removeLegacyAssignmentCount++;
    if (onRemoveLegacyAssignmentSchedules != null) {
      await onRemoveLegacyAssignmentSchedules!();
      return;
    }
    if (!stubRemoveLegacyAssignmentSchedules) {
      await super.removeLegacyAssignmentSchedules();
    }
  }

  @override
  Future<void> cancelPrivateSchedules() async {
    cancelPrivateCount++;
    if (onCancelPrivateSchedules != null) {
      await onCancelPrivateSchedules!();
      return;
    }
    if (!stubCancelPrivateSchedules) {
      await super.cancelPrivateSchedules();
    }
  }

  @override
  Future<void> cancelCampusDetails() async {
    cancelCampusDetailsCount++;
    if (!stubCancelCampusDetails) {
      await super.cancelCampusDetails();
    }
  }

  @override
  Future<void> rescheduleAssignments(
    List<Assignment> assignments, {
    List<int>? offsetsMinutes,
  }) async {
    rescheduledAssignmentBatches.add(
      List<Assignment>.unmodifiable(assignments),
    );
    rescheduledOffsets.add(
      offsetsMinutes == null ? null : List<int>.unmodifiable(offsetsMinutes),
    );
    if (onReschedule != null) {
      await onReschedule!(assignments, offsetsMinutes);
    }
  }

  @override
  Future<void> rescheduleManual(List<ManualEntry> entries) async {
    rescheduledManualBatches.add(List<ManualEntry>.unmodifiable(entries));
    if (onRescheduleManual != null) {
      await onRescheduleManual!(entries);
    }
  }

  @override
  Future<void> rescheduleCampus(
    List<CampusEntry> events, {
    required bool clearVisible,
    List<int>? courseworkOffsets,
  }) async {
    if (onRescheduleCampus != null) {
      await onRescheduleCampus!(events, clearVisible, courseworkOffsets);
    }
  }

  @override
  Future<void> rescheduleSummary(
    List<Assignment> assignments,
    PersonalWorkspace personal,
    DateTime? lastSync,
  ) async {
    summaryRescheduleCount++;
    if (onRescheduleSummary != null) {
      await onRescheduleSummary!(assignments, personal, lastSync);
    }
  }

  @override
  Future<String> resolveDefaultDeadlineChannel({
    String? storedChannelId,
  }) async {
    if (defaultDeadlineChannelId != null) {
      return storedChannelId ?? defaultDeadlineChannelId!;
    }
    return super.resolveDefaultDeadlineChannel(
      storedChannelId: storedChannelId,
    );
  }

  @override
  Future<bool> showTestNotification() async =>
      testNotificationResult ?? await super.showTestNotification();

  @override
  Future<bool> showTestManualNotification({
    Duration delay = Duration.zero,
  }) async =>
      testManualNotificationResult ??
      await super.showTestManualNotification(delay: delay);

  @override
  Future<bool> requestNotificationsPermission() async =>
      notificationsPermissionGranted ??
      await super.requestNotificationsPermission();

  @override
  Future<ReminderHealth> inspectHealth() async =>
      healthSnapshot ?? await super.inspectHealth();

  @override
  Future<bool> hasPendingScheduleRecovery() async =>
      pendingScheduleRecovery ?? await super.hasPendingScheduleRecovery();
}

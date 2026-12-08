part of 'assignment_store.dart';

/// Transitional C3.3–C3.4 part bridge delegating internal reminder hooks used
/// by remaining `AssignmentStore` part files to [ReminderController] until
/// `AssignmentStore` and its 5 part files are removed in `C3.5`.
extension _AssignmentStoreReminders on AssignmentStore {
  Future<bool> _afterAssignmentsChanged({
    bool completeSync = false,
    bool detectNewAssignments = false,
    bool syncCompleted = false,
    bool allowSourceBaselineUpdate = true,
    String? syncFailure,
    DateTime? completedAt,
    bool updateAssignmentReminders = true,
    bool updateSummary = true,
    bool updateManual = true,
    bool updateWidget = true,
  }) => _reminderController.afterAssignmentsChanged(
    completeSync: completeSync,
    detectNewAssignments: detectNewAssignments,
    syncCompleted: syncCompleted,
    allowSourceBaselineUpdate: allowSourceBaselineUpdate,
    syncFailure: syncFailure,
    completedAt: completedAt,
    updateAssignmentReminders: updateAssignmentReminders,
    updateSummary: updateSummary,
    updateManual: updateManual,
    updateWidget: updateWidget,
  );

  Future<void> _markReminderMutationPending() =>
      _reminderController.markReminderMutationPending();

  Future<void> _recordManualCancellationOutcomes(
    StudyNotebook previous,
    StudyNotebook current, {
    required bool rescheduleSucceeded,
  }) => _reminderController.recordManualCancellationOutcomes(
    previous,
    current,
    rescheduleSucceeded: rescheduleSucceeded,
  );
}

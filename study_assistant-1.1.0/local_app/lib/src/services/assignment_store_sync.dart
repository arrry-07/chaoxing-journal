part of 'assignment_store.dart';

/// Transitional C3.2–C3.4 part bridge delegating sync reload calls to
/// [SyncController] until `AssignmentStore` and its part files are deleted in
/// `C3.5`.
extension _AssignmentStoreSync on AssignmentStore {
  Future<void> _reloadJournal({
    bool updateDependents = true,
    bool completeSync = false,
    bool detectNewAssignments = false,
    bool syncCompleted = false,
    bool allowSourceBaselineUpdate = true,
    String? syncFailure,
    DateTime? completedAt,
  }) => _syncController.reloadJournal(
    updateDependents: updateDependents,
    completeSync: completeSync,
    detectNewAssignments: detectNewAssignments,
    syncCompleted: syncCompleted,
    allowSourceBaselineUpdate: allowSourceBaselineUpdate,
    syncFailure: syncFailure,
    completedAt: completedAt,
  );
}

// ignore_for_file: unnecessary_this

part of 'assignment_store.dart';

/// Transitional C3.4 part bridge delegating composite feedback, profile display
/// name, and daily-plan lookup helpers until `AssignmentStore` and its 5 part
/// files are deleted in `C3.5`.
extension _AssignmentStorePersonal on AssignmentStore {
  String? get _combinedError {
    final messages = <String?>[
      _error,
      repository.recoveryWarning,
      ...this.serviceWarnings,
      ..._recoveryWarnings,
    ].whereType<String>().where((s) => s.isNotEmpty).toSet();
    return messages.isEmpty ? null : messages.join('；');
  }

  String _saveFeedback(
    bool saved, {
    required String successMessage,
    required String failureMessage,
    Iterable<String>? warnings,
  }) {
    final mergedWarnings = <String>{
      if (repository.recoveryWarning != null) repository.recoveryWarning!,
      ...(warnings ?? this.serviceWarnings),
    };
    return <String>[
      saved ? successMessage : failureMessage,
      ...mergedWarnings,
    ].join('；');
  }

  String get _profileDisplayName {
    final name = _chaoxingDisplayName?.trim();
    if (name != null && name.isNotEmpty) {
      return name;
    }
    final currentAccount = _account?.trim();
    if (currentAccount != null && currentAccount.isNotEmpty) {
      return currentAccount;
    }
    return '同学';
  }
}

/// Public read-only daily-plan snapshot helpers on [AssignmentStore].
extension AssignmentStoreDailyPlanLookup on AssignmentStore {
  Map<String, Assignment> get dailyPlanAssignmentLookup =>
      _personalController.dailyPlanAssignmentLookup;

  Assignment? assignmentForDailyPlan(String assignmentId) =>
      dailyPlanAssignmentLookup[assignmentId];
}

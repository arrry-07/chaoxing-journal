import 'package:flutter/foundation.dart';
import 'package:journal_core/journal_core.dart';

import '../personal/personal_state_view.dart';
import 'journal_platform_contracts.dart';

/// Immutable snapshot emitted by [ManualNotebookActions.listenable] when manual
/// study notebook entries, term archives, personal workspace, or manual-save
/// warnings change (`C3.5`).
@immutable
class ManualNotebookSnapshot {
  ManualNotebookSnapshot({
    this.revision = 0,
    this.accountEpoch = 0,
    this.account,
    this.accountHash,
    this.isAuthenticated = false,
    this.isLoading = false,
    StudyNotebook? notebook,
    PersonalWorkspace? personal,
    this.pinnedAssignments = const PinnedAssignments.empty(),
    this.allowUrgentDeadlineNightBreakthrough = false,
    List<String> manualSaveWarnings = const <String>[],
    List<String> serviceWarnings = const <String>[],
    this.pinSaveError,
    this.recoveryWarning,
    this.operationError,
    this.error,
  }) : notebook = PersonalStateView.freezeNotebook(notebook ?? StudyNotebook()),
       personal = PersonalStateView.freezeWorkspace(
         personal ?? PersonalWorkspace(),
       ),
       manualSaveWarnings = List<String>.unmodifiable(manualSaveWarnings),
       serviceWarnings = List<String>.unmodifiable(serviceWarnings);

  static final ManualNotebookSnapshot empty = ManualNotebookSnapshot();

  final int revision;
  final int accountEpoch;
  final String? account;
  final String? accountHash;
  final bool isAuthenticated;
  final bool isLoading;
  final StudyNotebook notebook;
  final PersonalWorkspace personal;
  final PinnedAssignments pinnedAssignments;
  final bool allowUrgentDeadlineNightBreakthrough;
  final List<String> manualSaveWarnings;
  final List<String> serviceWarnings;
  final String? pinSaveError;
  final String? recoveryWarning;
  final String? operationError;
  final String? error;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ManualNotebookSnapshot &&
          other.revision == revision &&
          other.accountEpoch == accountEpoch &&
          other.account == account &&
          other.accountHash == accountHash &&
          other.isAuthenticated == isAuthenticated &&
          other.isLoading == isLoading &&
          PersonalStateView.notebookEquals(other.notebook, notebook) &&
          PersonalStateView.workspaceEquals(other.personal, personal) &&
          other.pinnedAssignments == pinnedAssignments &&
          other.allowUrgentDeadlineNightBreakthrough ==
              allowUrgentDeadlineNightBreakthrough &&
          listEquals(other.manualSaveWarnings, manualSaveWarnings) &&
          listEquals(other.serviceWarnings, serviceWarnings) &&
          other.pinSaveError == pinSaveError &&
          other.recoveryWarning == recoveryWarning &&
          other.operationError == operationError &&
          other.error == error;

  @override
  int get hashCode => Object.hashAll(<Object?>[
    revision,
    accountEpoch,
    account,
    accountHash,
    isAuthenticated,
    isLoading,
    PersonalStateView.notebookHash(notebook),
    PersonalStateView.workspaceHash(personal),
    pinnedAssignments,
    allowUrgentDeadlineNightBreakthrough,
    Object.hashAll(manualSaveWarnings),
    Object.hashAll(serviceWarnings),
    pinSaveError,
    recoveryWarning,
    operationError,
    error,
  ]);
}

/// Narrow domain contract consumed by manual agenda, manual entry detail/editor,
/// personal file/attachment flows, and term archive screens (`C3.5`).
abstract interface class ManualNotebookActions {
  ValueListenable<ManualNotebookSnapshot> get listenable;

  ManualNotebookSnapshot get snapshot;

  int get accountEpoch;

  String? get account;

  String? get accountHash;

  bool get isAuthenticated;

  bool get isLoading;

  bool get allowUrgentDeadlineNightBreakthrough;

  List<String> get manualSaveWarnings;

  List<String> get serviceWarnings;

  String? get pinSaveError;

  String? get recoveryWarning;

  String? get operationError;

  String? get error;

  StudyNotebook get notebook;

  PersonalWorkspace get personal;

  List<CourseRef> get courses;

  List<Assignment> get assignments;

  List<Assignment> get hiddenAssignments;

  PinnedAssignments get pinnedAssignments;

  List<CourseworkGroup> get courseworkGroups;

  PersonalFileService get personalFileService;

  ManualAttachmentService get manualAttachmentService;

  bool follows(String courseKey);

  bool isManualPinned(ManualEntry entry);

  bool canToggleManualPin(ManualEntry entry);

  Future<bool> toggleManualPin(ManualEntry entry);

  CourseworkGroup? courseworkGroupFor(String assignmentId);

  Assignment? findAssignment(String assignmentId);

  String newManualEntryId();

  Future<bool> saveNotebook(
    StudyNotebook Function(StudyNotebook) update,
    int expectedEpoch,
  );

  Future<bool> savePersonal(
    PersonalWorkspace Function(PersonalWorkspace) update,
    int expectedEpoch,
  );

  String saveFeedback(
    bool saved, {
    required String successMessage,
    required String failureMessage,
    Iterable<String>? warnings,
  });
}

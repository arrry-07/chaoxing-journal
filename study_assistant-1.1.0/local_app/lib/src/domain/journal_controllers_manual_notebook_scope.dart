part of 'journal_controllers.dart';

class _ManualNotebookScopeAdapter implements ManualNotebookActions {
  const _ManualNotebookScopeAdapter(this._root);
  final JournalControllers _root;

  @override
  ValueListenable<ManualNotebookSnapshot> get listenable =>
      _root._notebookFeedNotifier;
  @override
  ManualNotebookSnapshot get snapshot => _root._notebookFeedNotifier.value;
  @override
  int get accountEpoch => _root.sessionController.epoch;
  @override
  String? get account => _root.sessionController.account;
  @override
  String? get accountHash => _root.sessionController.accountHash;
  @override
  bool get isAuthenticated => _root.sessionController.isAuthenticated;
  @override
  bool get isLoading => _root.operationQueue.isBusy;
  @override
  bool get allowUrgentDeadlineNightBreakthrough =>
      _root.reminderController.allowUrgentDeadlineNightBreakthrough;
  @override
  List<String> get manualSaveWarnings =>
      _root.reminderController.manualSaveWarnings;
  @override
  List<String> get serviceWarnings => _root.reminderController.serviceWarnings;
  @override
  String? get recoveryWarning => _root.accountSessionRepository.recoveryWarning;
  @override
  String? get pinSaveError => _root.personalController.pinSaveErrorMessage;
  @override
  String? get operationError => _root._operationError;
  @override
  String? get error => _root._combinedError;
  @override
  StudyNotebook get notebook => _root.personalController.notebook;
  @override
  PersonalWorkspace get personal => _root.personalController.personal;
  @override
  List<CourseRef> get courses => _root.syncController.courses;
  @override
  List<Assignment> get assignments => _root.syncController.visibleAssignments;
  @override
  List<Assignment> get hiddenAssignments =>
      _root.syncController.hiddenAssignments;
  @override
  PinnedAssignments get pinnedAssignments =>
      _root.personalController.pinnedAssignments;
  @override
  List<CourseworkGroup> get courseworkGroups =>
      _root.personalController.courseworkGroups;
  @override
  PersonalFileService get personalFileService =>
      _root.sessionController.personalFileService;
  @override
  ManualAttachmentService get manualAttachmentService =>
      _root.personalController.manualAttachmentService;

  @override
  bool follows(String courseKey) => _root.personalController.follows(courseKey);
  @override
  bool isManualPinned(ManualEntry entry) =>
      _root.personalController.isManualPinned(entry);
  @override
  bool canToggleManualPin(ManualEntry entry) =>
      _root.personalController.canToggleManualPin(entry);
  @override
  Future<bool> toggleManualPin(ManualEntry entry) =>
      _root.personalController.toggleManualPin(entry);
  @override
  CourseworkGroup? courseworkGroupFor(String assignmentId) =>
      _root.personalController.courseworkGroupFor(assignmentId);
  @override
  Assignment? findAssignment(String assignmentId) =>
      _root.personalController.findAssignment(assignmentId);
  @override
  String newManualEntryId() => _root.personalController.newManualEntryId();
  @override
  Future<bool> saveNotebook(
    StudyNotebook Function(StudyNotebook) update,
    int expectedEpoch,
  ) => _root.personalController.saveNotebook(update, expectedEpoch);
  @override
  Future<bool> savePersonal(
    PersonalWorkspace Function(PersonalWorkspace) update,
    int expectedEpoch,
  ) => _root.personalController.savePersonal(update, expectedEpoch);
  @override
  String saveFeedback(
    bool saved, {
    required String successMessage,
    required String failureMessage,
    Iterable<String>? warnings,
  }) => _root._formatSaveFeedback(
    saved,
    successMessage: successMessage,
    failureMessage: failureMessage,
    warnings: warnings,
  );
}

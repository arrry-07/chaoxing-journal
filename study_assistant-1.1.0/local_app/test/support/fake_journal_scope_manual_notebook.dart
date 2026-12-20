part of 'fake_journal_scope.dart';

class DelegatingManualNotebookActions implements ManualNotebookActions {
  DelegatingManualNotebookActions(this.base, {this.pulse});
  final ManualNotebookActions base;
  final Listenable? pulse;

  late final ValueListenable<ManualNotebookSnapshot> _listenable =
      PulseValueListenable<ManualNotebookSnapshot>(base.listenable, pulse);

  @override
  ValueListenable<ManualNotebookSnapshot> get listenable => _listenable;
  @override
  ManualNotebookSnapshot get snapshot => base.snapshot;
  @override
  int get accountEpoch => base.accountEpoch;
  @override
  String? get account => base.account;
  @override
  String? get accountHash => base.accountHash;
  @override
  bool get isAuthenticated => base.isAuthenticated;
  @override
  bool get isLoading => base.isLoading;
  @override
  bool get allowUrgentDeadlineNightBreakthrough =>
      base.allowUrgentDeadlineNightBreakthrough;
  @override
  List<String> get manualSaveWarnings => base.manualSaveWarnings;
  @override
  List<String> get serviceWarnings => base.serviceWarnings;
  @override
  String? get pinSaveError => base.pinSaveError;
  @override
  String? get recoveryWarning => base.recoveryWarning;
  @override
  String? get operationError => base.operationError;
  @override
  String? get error => base.error;
  @override
  StudyNotebook get notebook => base.notebook;
  @override
  PersonalWorkspace get personal => base.personal;
  @override
  List<CourseRef> get courses => base.courses;
  @override
  List<Assignment> get assignments => base.assignments;
  @override
  List<Assignment> get hiddenAssignments => base.hiddenAssignments;
  @override
  PinnedAssignments get pinnedAssignments => base.pinnedAssignments;
  @override
  List<CourseworkGroup> get courseworkGroups => base.courseworkGroups;
  @override
  PersonalFileService get personalFileService => base.personalFileService;
  @override
  ManualAttachmentService get manualAttachmentService =>
      base.manualAttachmentService;
  @override
  bool follows(String courseKey) => base.follows(courseKey);
  @override
  bool isManualPinned(ManualEntry entry) => base.isManualPinned(entry);
  @override
  bool canToggleManualPin(ManualEntry entry) => base.canToggleManualPin(entry);
  @override
  Future<bool> toggleManualPin(ManualEntry entry) =>
      base.toggleManualPin(entry);
  @override
  CourseworkGroup? courseworkGroupFor(String assignmentId) =>
      base.courseworkGroupFor(assignmentId);
  @override
  Assignment? findAssignment(String assignmentId) =>
      base.findAssignment(assignmentId);
  @override
  String newManualEntryId() => base.newManualEntryId();
  @override
  Future<bool> saveNotebook(
    StudyNotebook Function(StudyNotebook) update,
    int expectedEpoch,
  ) => base.saveNotebook(update, expectedEpoch);
  @override
  Future<bool> savePersonal(
    PersonalWorkspace Function(PersonalWorkspace) update,
    int expectedEpoch,
  ) => base.savePersonal(update, expectedEpoch);
  @override
  String saveFeedback(
    bool saved, {
    required String successMessage,
    required String failureMessage,
    Iterable<String>? warnings,
  }) => base.saveFeedback(
    saved,
    successMessage: successMessage,
    failureMessage: failureMessage,
    warnings: warnings,
  );
}

/// Pure in-memory [JournalScopeData] test double that constructs ZERO
/// [JournalControllers] and ZERO [LocalAssignmentRepository] / SharedPreferences
/// adapters (`C3.5` lightweight widget test harness).

class _StubNotebookActions implements ManualNotebookActions {
  const _StubNotebookActions(this._root);
  final StubJournalScope _root;

  static final PersonalFileService _fileService = const PersonalFileService();
  static final ManualAttachmentService _attachmentService =
      ManualAttachmentService();

  @override
  ValueListenable<ManualNotebookSnapshot> get listenable =>
      _root._notebookNotifier;
  @override
  ManualNotebookSnapshot get snapshot => _root._notebookNotifier.value;
  @override
  int get accountEpoch => snapshot.accountEpoch;
  @override
  String? get account => snapshot.account;
  @override
  String? get accountHash => snapshot.accountHash;
  @override
  bool get isAuthenticated => snapshot.isAuthenticated;
  @override
  bool get isLoading => false;
  @override
  bool get allowUrgentDeadlineNightBreakthrough => false;
  @override
  List<String> get manualSaveWarnings => const <String>[];
  @override
  List<String> get serviceWarnings => const <String>[];
  @override
  String? get pinSaveError => null;
  @override
  String? get recoveryWarning => null;
  @override
  String? get operationError => null;
  @override
  String? get error => null;
  @override
  StudyNotebook get notebook => snapshot.notebook;
  @override
  PersonalWorkspace get personal => snapshot.personal;
  @override
  List<CourseRef> get courses => _root._courses;
  @override
  List<Assignment> get assignments => _root._assignments;
  @override
  List<Assignment> get hiddenAssignments => const <Assignment>[];
  @override
  PinnedAssignments get pinnedAssignments => snapshot.pinnedAssignments;
  @override
  List<CourseworkGroup> get courseworkGroups => const <CourseworkGroup>[];
  @override
  PersonalFileService get personalFileService => _fileService;
  @override
  ManualAttachmentService get manualAttachmentService => _attachmentService;
  @override
  bool follows(String courseKey) => true;
  @override
  bool isManualPinned(ManualEntry entry) => false;
  @override
  bool canToggleManualPin(ManualEntry entry) => true;
  @override
  Future<bool> toggleManualPin(ManualEntry entry) async => true;
  @override
  CourseworkGroup? courseworkGroupFor(String assignmentId) => null;
  @override
  Assignment? findAssignment(String assignmentId) =>
      _root.home.findAssignment(assignmentId);
  @override
  String newManualEntryId() => 'stub-manual-1';
  @override
  Future<bool> saveNotebook(
    StudyNotebook Function(StudyNotebook) update,
    int expectedEpoch,
  ) async => true;
  @override
  Future<bool> savePersonal(
    PersonalWorkspace Function(PersonalWorkspace) update,
    int expectedEpoch,
  ) async => true;
  @override
  String saveFeedback(
    bool saved, {
    required String successMessage,
    required String failureMessage,
    Iterable<String>? warnings,
  }) => saved ? successMessage : failureMessage;
}

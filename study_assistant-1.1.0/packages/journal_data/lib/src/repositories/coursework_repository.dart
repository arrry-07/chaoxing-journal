import 'package:journal_core/journal_core.dart';

/// Account-scoped coursework journal, course catalog, and incremental sync
/// watermark repository contract.
///
/// Invariants:
/// 1. Sync failure & unknown deadline floor (master plan #1): failed fetches
///    must never overwrite the local journal with an empty list; unknown
///    deadlines must never be inferred as no-deadline; local hidden state must
///    never fabricate an online submission.
/// 2. Merge rules preservation (13.1 #1, R1-B4): legacy peer-review status
///    promotion, exam historical trusted-time retention, classroom multi-alias
///    conflict retention with [identityConflictCount]/[identityConflictSources],
///    failed-deadline and completed-deadline preservation (excluding epoch-0
///    backup observations), unique legacy alias hidden-flag migration, and
///    protection against ambiguous responses undoing completed status are
///    preserved verbatim.
/// 3. Cross-engine & session epoch guard (master plan #3): writes honor
///    [canCommit] and reject stale sessions without mutating durable state.
abstract interface class CourseworkRepository {
  int get identityConflictCount;

  Set<String> get identityConflictSources;

  Future<List<Assignment>> loadJournal();

  Future<List<Assignment>> loadAssignments();

  Future<List<Assignment>> loadHiddenAssignments();

  Future<DateTime?> lastSyncAt();

  Future<List<Assignment>> mergeAndSave(
    List<Assignment> incoming, {
    bool completeSync = true,
    Future<bool> Function()? canCommit,
  });

  Future<List<Assignment>> updateCompletion(String id, bool hidden);

  Future<List<Assignment>> updateCompletionMany(
    Iterable<String> ids,
    bool hidden, {
    Future<bool> Function()? canCommit,
  });

  Future<List<CourseRef>> loadCourses({String? account});

  Future<void> saveCourses(
    List<CourseRef> courses, {
    String? account,
    Future<bool> Function()? canCommit,
  });

  Future<SyncWatermarkState> loadSyncWatermarks(String account);

  Future<void> saveSyncWatermarks(
    SyncWatermarkState updates,
    String account, {
    Future<bool> Function()? canCommit,
  });
}

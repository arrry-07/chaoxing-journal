/// Account-scoped reminder settings read contract (class-A members currently
/// implemented directly on `LocalAssignmentRepository`).
///
/// Invariants:
/// 1. Account ownership & channel policy (master plan #3, #4): reads enforce
///    active account ownership; channel ID normalization stays a pure function
///    in `journal_core` (`DeadlineChannelIds.normalizeDeadlineChannelId`)
///    rather than an instance method (ruling P2-2).
/// 2. Direct-write & rule/background-check persistence methods live in
///    `ReminderSettingsDirectWritesRepository` during P2 part 1 so no new
///    timing-sensitive write logic is prematurely added before P2 part 2.
abstract interface class ReminderSettingsRepository {
  Future<bool> loadAllowUrgentNightBreakthrough(String account);

  Future<String?> loadDeadlineChannelId(String account);
}

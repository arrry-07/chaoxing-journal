/// Two-phase compensation journal record for a notification schedule category.
class NotificationScheduleJournal {
  const NotificationScheduleJournal({
    required this.version,
    this.category,
    required this.phase,
    required this.oldIds,
    required this.newIds,
  });

  final int version;
  final String? category;
  final String phase;
  final List<int> oldIds;
  final List<int> newIds;

  Map<String, Object> toJson() => <String, Object>{
    'version': version,
    if (category != null) 'category': category!,
    'phase': phase,
    'oldIds': oldIds,
    'newIds': newIds,
  };
}

/// Persisted daily-summary schedule evidence entry.
typedef SummaryScheduleEvidence = ({
  String logicalKey,
  int scheduledAtMs,
  int? notificationId,
});

/// Tolerantly extracted evidence from a raw notification journal snapshot in
/// memory (used when primary journal validation fails so cross-category orphan
/// cleanup stays blocked without adding an extra reload).
typedef ContaminatedJournalEvidence = ({
  String? ownerCategory,
  int? version,
  Set<int> legacyIds,
});

/// Notification two-phase compensation ledger and daily-summary evidence
/// repository contract (independent class-B domain interface).
///
/// Invariants:
/// 1. Compensating two-phase transaction (master plan #4): schedules follow
///    `staging` -> OS schedule -> `committed` -> cancel old -> `active` ->
///    remove journal and must never be simplified to clear-and-rebuild.
/// 2. Commit ACK verification (R1-A7, R2-Q3): when writing `committed` fails,
///    callers reload and compare the exact persisted record before cancelling
///    the new batch.
/// 3. Orphan category protection without reload (ruling P2-6, Astra B5):
///    [inspectJournalEvidenceWithoutReload] inspects raw cross-category
///    contamination without triggering an extra reload.
/// 4. Daily summary evidence ordering (Astra B5): prior evidence is read before
///    rescheduling and replaced/removed only after scheduling succeeds.
abstract interface class NotificationLedgerRepository {
  Future<bool> hasJournal(String category);

  Future<NotificationScheduleJournal?> readJournal(String category);

  Future<void> writeJournal(
    String category,
    NotificationScheduleJournal journal,
  );

  Future<String?> reloadAndReadJournalRaw(String category);

  Future<ContaminatedJournalEvidence?> inspectJournalEvidenceWithoutReload(
    String category,
  );

  Future<void> removeJournal(String category);

  Future<bool> hasActiveManifest(String category);

  Future<List<int>> readActiveIds(String category);

  Future<void> writeActiveIds(String category, List<int> ids);

  Future<List<SummaryScheduleEvidence>> readSummaryEvidence();

  Future<void> writeSummaryEvidence(List<SummaryScheduleEvidence> records);

  Future<void> clearSummaryEvidence();
}

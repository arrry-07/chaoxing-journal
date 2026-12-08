import 'package:journal_core/journal_core.dart';
import 'package:journal_data/journal_data.dart';

import '../local/shared_prefs_sync_metadata_repository.dart';

class AssignmentChangeLog {
  static const key = StorageKeyRegistry.assignmentChangesV1;

  Future<List<AssignmentChange>> load() =>
      SharedPrefsSyncMetadataRepository.loadAssignmentChangesUnlocked();

  Future<List<AssignmentChange>> record(
    List<Assignment> previous,
    List<Assignment> current,
    Set<String> observedIds, {
    bool completeSync = true,
    DateTime? at,
  }) => SharedPrefsSyncMetadataRepository.recordAssignmentChangesUnlocked(
    previous,
    current,
    observedIds,
    completeSync: completeSync,
    at: at,
  );
}

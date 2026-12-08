import 'package:journal_core/journal_core.dart';

/// Persisted CSUST campus local snapshot payload.
class CampusLocalSnapshot {
  const CampusLocalSnapshot({
    required this.epoch,
    required this.owner,
    required this.unbindingPending,
    required this.showSchedule,
    this.gradeDetails = const <String, Map<String, String>>{},
    this.dorm,
    this.datasets = const <CampusSource, ({DateTime at, CampusDataset data})>{},
  });

  final int epoch;
  final String? owner;
  final bool unbindingPending;
  final bool showSchedule;
  final Map<String, Map<String, String>> gradeDetails;
  final CampusDorm? dorm;
  final Map<CampusSource, ({DateTime at, CampusDataset data})> datasets;
}

/// CSUST campus local cache repository contract (independent class-B domain
/// interface; consolidated production implementation lands in P2 part 2).
///
/// Invariants:
/// 1. Unbind crash-recovery fence (master plan #3, #8): unbinding persists
///    `unbindingPending = true` and the incremented `epoch` before clearing
///    Keystore credentials and campus notifications, and clears the fence only
///    after cleanup finishes.
/// 2. Credentials isolation: campus passwords/cookies stay in Android Keystore
///    (`CampusCredentialStore`) and never enter this snapshot.
abstract interface class CampusCacheRepository {
  Future<CampusLocalSnapshot?> loadCampusLocalSnapshot();

  Future<bool> saveCampusLocalSnapshot(CampusLocalSnapshot snapshot);
}

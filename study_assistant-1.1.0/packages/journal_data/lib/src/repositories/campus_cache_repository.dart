import 'package:journal_core/journal_core.dart';

/// Opaque single-read payload token captured atomically with
/// [CampusBindingHeader] so [CampusCacheRepository.decodeCapturedSnapshot]
/// decodes the exact same storage read without a second I/O after awaiting
/// Keystore credentials.
abstract interface class CapturedCampusPayload {
  const CapturedCampusPayload();
}

/// Pure value header read before consulting Keystore credentials or decoding
/// cached campus datasets.
class CampusBindingHeader {
  const CampusBindingHeader({
    required this.epoch,
    required this.owner,
    required this.unbindingPending,
    required this.showSchedule,
  });

  final int epoch;
  final String? owner;
  final bool unbindingPending;
  final bool showSchedule;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is CampusBindingHeader &&
          other.epoch == epoch &&
          other.owner == owner &&
          other.unbindingPending == unbindingPending &&
          other.showSchedule == showSchedule;

  @override
  int get hashCode => Object.hash(epoch, owner, unbindingPending, showSchedule);
}

/// Single-read capture pairing [header] with the repository's opaque
/// [CapturedCampusPayload] handle from that exact read.
typedef CapturedCampusHeader = ({
  CampusBindingHeader header,
  CapturedCampusPayload payload,
});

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
    this.corruptedSources = const <CampusSource>{},
  });

  final int epoch;
  final String? owner;
  final bool unbindingPending;
  final bool showSchedule;
  final Map<String, Map<String, String>> gradeDetails;
  final CampusDorm? dorm;
  final Map<CampusSource, ({DateTime at, CampusDataset data})> datasets;
  final Set<CampusSource> corruptedSources;
}

/// CSUST campus local cache repository contract (independent class-B domain
/// interface).
///
/// Invariants:
/// 1. Unbind crash-recovery fence (master plan #3, #8): unbinding persists
///    `unbindingPending = true` and the incremented `epoch` before clearing
///    Keystore credentials and campus notifications, and clears the fence only
///    after cleanup finishes.
/// 2. Credentials isolation: campus passwords/cookies stay in Android Keystore
///    (`CampusCredentialStore`) and never enter this snapshot.
abstract interface class CampusCacheRepository {
  Future<CapturedCampusHeader> captureCampusHeader();

  CampusLocalSnapshot? decodeCapturedSnapshot(
    covariant CapturedCampusPayload payload,
  );

  Future<CampusBindingHeader> loadCampusHeader();

  Future<CampusLocalSnapshot?> loadCampusLocalSnapshot();

  Future<bool> saveCampusLocalSnapshot(CampusLocalSnapshot snapshot);
}

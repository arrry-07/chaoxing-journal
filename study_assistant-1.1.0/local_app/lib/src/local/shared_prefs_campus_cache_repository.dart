import 'dart:convert';

import 'package:journal_core/journal_core.dart';
import 'package:journal_data/journal_data.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _CapturedSharedPrefsCampusPayload implements CapturedCampusPayload {
  const _CapturedSharedPrefsCampusPayload(this.config);

  final Map<String, dynamic>? config;
}

/// [SharedPreferences]-backed implementation of [CampusCacheRepository].
class SharedPrefsCampusCacheRepository implements CampusCacheRepository {
  const SharedPrefsCampusCacheRepository();

  static const String _campusPref = StorageKeyRegistry.csustCampusLocalV1;

  static const CapturedCampusHeader _emptyCapture = (
    header: CampusBindingHeader(
      epoch: 0,
      owner: null,
      unbindingPending: false,
      showSchedule: true,
    ),
    payload: _CapturedSharedPrefsCampusPayload(null),
  );

  @override
  Future<CapturedCampusHeader> captureCampusHeader() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_campusPref);
    if (raw == null) {
      return _emptyCapture;
    }
    final config = jsonDecode(raw) as Map<String, dynamic>;
    return (
      header: CampusBindingHeader(
        epoch: config['epoch'] as int? ?? 0,
        owner: config['owner'] is String ? config['owner'] as String : null,
        unbindingPending: config['campusUnbindingPending'] == true,
        showSchedule: config['showSchedule'] != false,
      ),
      payload: _CapturedSharedPrefsCampusPayload(config),
    );
  }

  @override
  CampusLocalSnapshot? decodeCapturedSnapshot(CapturedCampusPayload payload) {
    if (payload is! _CapturedSharedPrefsCampusPayload) {
      throw ArgumentError.value(
        payload,
        'payload',
        'Expected payload captured by SharedPrefsCampusCacheRepository',
      );
    }
    final config = payload.config;
    return config == null ? null : _decodeConfigSnapshot(config);
  }

  @override
  Future<CampusBindingHeader> loadCampusHeader() async =>
      (await captureCampusHeader()).header;

  @override
  Future<CampusLocalSnapshot?> loadCampusLocalSnapshot() async {
    final captured = await captureCampusHeader();
    return decodeCapturedSnapshot(captured.payload);
  }

  CampusLocalSnapshot _decodeConfigSnapshot(Map<String, dynamic> config) {
    final cached =
        config['data'] as Map<String, dynamic>? ?? const <String, dynamic>{};
    final datasets = <CampusSource, ({DateTime at, CampusDataset data})>{};
    final corruptedSources = <CampusSource>{};
    for (final source in CampusSource.values) {
      final row = cached[source.name];
      if (row is! Map<String, dynamic>) continue;
      try {
        datasets[source] = (
          data: CampusDataset.fromJson(row['payload'] as Map<String, dynamic>),
          at: DateTime.fromMillisecondsSinceEpoch(
            row['at'] as int,
            isUtc: true,
          ),
        );
      } on Object {
        corruptedSources.add(source);
      }
    }
    final gradeDetails = <String, Map<String, String>>{};
    if (config['gradeDetails'] case final Map<String, dynamic> snapshots) {
      for (final entry in snapshots.entries) {
        final fields = entry.value;
        if (fields is Map<String, dynamic> &&
            fields.values.every((Object? value) => value is String)) {
          gradeDetails[entry.key] = Map<String, String>.unmodifiable(
            fields.cast<String, String>(),
          );
        }
      }
    }
    CampusDorm? parsedDorm;
    if (config['dorm'] case final Map<String, dynamic> dorm) {
      final site = CampusCardSite.values
          .where((CampusCardSite item) => item.name == dorm['site'])
          .firstOrNull;
      if (site != null &&
          dorm['building'] is String &&
          dorm['room'] is String &&
          dorm['buildingLabel'] is String &&
          dorm['roomLabel'] is String) {
        parsedDorm = (
          site: site,
          building: (
            id: dorm['building'] as String,
            label: dorm['buildingLabel'] as String,
          ),
          room: (
            id: dorm['room'] as String,
            label: dorm['roomLabel'] as String,
          ),
        );
      }
    }
    return CampusLocalSnapshot(
      epoch: config['epoch'] as int? ?? 0,
      owner: config['owner'] is String ? config['owner'] as String : null,
      unbindingPending: config['campusUnbindingPending'] == true,
      showSchedule: config['showSchedule'] != false,
      gradeDetails: gradeDetails,
      dorm: parsedDorm,
      datasets: datasets,
      corruptedSources: corruptedSources,
    );
  }

  @override
  Future<bool> saveCampusLocalSnapshot(CampusLocalSnapshot snapshot) async {
    final prefs = await SharedPreferences.getInstance();
    final dorm = snapshot.dorm;
    return prefs.setString(
      _campusPref,
      jsonEncode(<String, Object?>{
        'epoch': snapshot.epoch,
        'owner': snapshot.owner,
        'campusUnbindingPending': snapshot.unbindingPending,
        'showSchedule': snapshot.showSchedule,
        'gradeDetails': snapshot.gradeDetails,
        if (dorm != null)
          'dorm': <String, String>{
            'site': dorm.site.name,
            'building': dorm.building.id,
            'buildingLabel': dorm.building.label,
            'room': dorm.room.id,
            'roomLabel': dorm.room.label,
          },
        'data': <String, Object>{
          for (final item in snapshot.datasets.entries)
            item.key.name: <String, Object>{
              'at': item.value.at.millisecondsSinceEpoch,
              'payload': item.value.data.toJson(),
            },
        },
      }),
    );
  }
}

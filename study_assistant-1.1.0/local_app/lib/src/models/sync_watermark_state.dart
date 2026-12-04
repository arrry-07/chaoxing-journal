import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

/// A disposable optimization, stored alongside the active account's journal.
class SyncWatermarkState {
  SyncWatermarkState(
    Map<String, CourseSyncWatermark> courses, {
    this.v3FormalConfirmedAtUtc,
    this.v3FormalHintUpdated = false,
  }) : courses = Map.unmodifiable(courses);
  const SyncWatermarkState.empty()
      : courses = const {},
        v3FormalConfirmedAtUtc = null,
        v3FormalHintUpdated = false;

  final Map<String, CourseSyncWatermark> courses;
  final DateTime? v3FormalConfirmedAtUtc;
  final bool v3FormalHintUpdated;

  String encode() => jsonEncode({
        'version': 1,
        if (v3FormalConfirmedAtUtc case final confirmed?)
          'v3FormalConfirmedAtUtc': confirmed.toUtc().toIso8601String(),
        'courses': {
          for (final entry in courses.entries) entry.key: entry.value.toJson(),
        },
      });

  factory SyncWatermarkState.decode(String raw) {
    final value = jsonDecode(raw);
    if (value is! Map || value['version'] != 1 || value['courses'] is! Map) {
      throw const FormatException('同步水位格式无效');
    }
    final courses = <String, CourseSyncWatermark>{};
    for (final entry in (value['courses'] as Map).entries) {
      final courseKey = entry.key;
      if (courseKey is! String ||
          !RegExp(r'^[^:\s]+:[^:\s]+$').hasMatch(courseKey) ||
          entry.value is! Map) {
        throw const FormatException('同步水位课程格式无效');
      }
      courses[courseKey] =
          CourseSyncWatermark._fromJson(entry.value as Map, courseKey);
    }
    final rawHint = value['v3FormalConfirmedAtUtc'];
    final parsed = rawHint is String ? DateTime.tryParse(rawHint) : null;
    return SyncWatermarkState(
      courses,
      v3FormalConfirmedAtUtc: parsed?.isUtc == true ? parsed : null,
    );
  }
}

class CourseSyncWatermark {
  CourseSyncWatermark({
    required DateTime lastSyncedAtUtc,
    required Map<String, String> workListEntries,
    required Map<String, String> cachedDetails,
    this.validatorResource,
    String? etag,
    String? lastModified,
  })  : lastSyncedAtUtc = lastSyncedAtUtc.toUtc(),
        workListEntries = Map.unmodifiable(workListEntries),
        cachedDetails = Map.unmodifiable(cachedDetails),
        workListFingerprint = _listFingerprint(workListEntries),
        etag = _safeEtag(etag),
        lastModified = _safeLastModified(lastModified);

  static const detailTtl = Duration(hours: 6);

  /// Oldest validation time among the reusable details in this course.
  final DateTime lastSyncedAtUtc;
  final String workListFingerprint;
  final Map<String, String> workListEntries;
  final Map<String, String> cachedDetails;
  final String? validatorResource, etag, lastModified;

  bool isFreshAt(DateTime now) {
    final age = now.toUtc().difference(lastSyncedAtUtc);
    return !age.isNegative && age < detailTtl;
  }

  static String fingerprint(Object? value) =>
      sha256.convert(utf8.encode(jsonEncode(value))).toString();

  static String _listFingerprint(Map<String, String> rows) => fingerprint([
        for (final key in rows.keys.toList()..sort()) [key, rows[key]],
      ]);

  static final _digest = RegExp(r'^[0-9a-f]{64}$');
  static String? _safeEtag(String? value) {
    if (value == null || value.length > 256) return null;
    return RegExp(r'^(?:W/)?"[\x21\x23-\x7e]*"$').hasMatch(value) &&
            !value.endsWith('\n')
        ? value
        : null;
  }

  static String? _safeLastModified(String? value) {
    if (value == null || value.length > 64) return null;
    try {
      return HttpDate.format(HttpDate.parse(value));
    } on HttpException {
      return null;
    }
  }

  Map<String, dynamic> toJson() => {
        'lastSyncedAtUtc': lastSyncedAtUtc.toIso8601String(),
        'workListFingerprint': workListFingerprint,
        'workListEntries': workListEntries,
        'cachedDetails': cachedDetails,
        if (validatorResource != null) 'validatorResource': validatorResource,
        if (etag != null) 'etag': etag,
        if (lastModified != null) 'lastModified': lastModified,
      };

  factory CourseSyncWatermark._fromJson(
      Map<Object?, Object?> json, String courseKey) {
    final rawDate = json['lastSyncedAtUtc'];
    final date = rawDate is String ? DateTime.tryParse(rawDate) : null;
    final resource = json['validatorResource'];
    if (date == null ||
        !date.isUtc ||
        date.toIso8601String() != rawDate ||
        (resource != null &&
            (resource is! String || !_digest.hasMatch(resource)))) {
      throw const FormatException('同步水位时间或校验标识无效');
    }

    Map<String, String> readFingerprints(Object? raw) {
      if (raw is! Map) throw const FormatException('作业签名映射无效');
      final hashes = <String, String>{};
      final prefix = 'cx:work:$courseKey:';
      for (final entry in raw.entries) {
        if (entry.key is! String ||
            !(entry.key as String).startsWith(prefix) ||
            (entry.key as String).length <= prefix.length ||
            entry.value is! String ||
            !_digest.hasMatch(entry.value as String)) {
          throw const FormatException('作业签名条目无效');
        }
        hashes[entry.key as String] = entry.value as String;
      }
      return hashes;
    }

    final rows = readFingerprints(json['workListEntries']);
    final details = readFingerprints(json['cachedDetails']);
    if (json['workListFingerprint'] != _listFingerprint(rows) ||
        !details.keys.every(rows.containsKey)) {
      throw const FormatException('作业列表签名不一致');
    }
    return CourseSyncWatermark(
      lastSyncedAtUtc: date,
      workListEntries: rows,
      cachedDetails: details,
      validatorResource: resource as String?,
      etag: json['etag'] is String ? json['etag'] as String : null,
      lastModified: json['lastModified'] is String
          ? json['lastModified'] as String
          : null,
    );
  }
}

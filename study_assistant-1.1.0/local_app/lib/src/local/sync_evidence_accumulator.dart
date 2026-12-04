import '../models/sync_evidence_probes.dart';
import 'chaoxing_html_text.dart';

class SyncEvidenceAccumulator {
  final _groups = <String, Map<String, Object>>{};
  SyncEvidenceProbes get snapshot => SyncEvidenceProbes.fromJson(_groups);
  bool get hasVerification => _groups.containsKey('verify9010');
  bool hasGroup(String key) => _groups.containsKey(key);
  bool get awaitingVerificationRetry {
    final verification = _groups['verify9010'];
    return verification?['browser'] == 'ok' && verification?['retry'] == 'none';
  }

  void beginRound() => _groups.removeWhere((key, _) => key != 'verify9010');

  void clear() => _groups.clear();

  void setGroup(String group, Map<String, Object> values) {
    _groups[group] = {...values};
  }

  void noteVerification(Map<String, Object> fields) {
    if (hasVerification) _groups['verify9010']!.addAll(fields);
  }

  void add(String group, String field, {String? bucket, int count = 1}) {
    final values = _groups.putIfAbsent(group, () => {});
    if (bucket == null) {
      values[field] = (values[field] as int? ?? 0) + count;
    } else {
      final counts =
          values.putIfAbsent(field, () => <String, int>{}) as Map<String, int>;
      counts.update(bucket, (value) => value + count, ifAbsent: () => count);
    }
  }

  void addPage(SyncEvidenceProbes page) {
    for (final block in page.toJson().entries) {
      for (final field in block.value.entries) {
        final value = field.value;
        if (value is int) {
          add(block.key, field.key, count: value);
        } else if (value is Map<String, Object>) {
          for (final item in value.entries) {
            if (item.value case final int count) {
              add(block.key, field.key, bucket: item.key, count: count);
            }
          }
        }
      }
    }
  }

  void recordPublishKeys(
    Map<Object?, Object?> row, {
    required bool activity,
    required DateTime at,
  }) {
    final times = <String, DateTime>{};
    for (final key in SyncEvidenceProbes.publishKeys) {
      final time = ChaoxingHtmlText.parseAbsoluteTime(row[key]);
      if (time == null) continue;
      times[key] = time;
      add('publishTime', activity ? 'actKeys' : 'workKeys', bucket: key);
    }
    add('publishTime', activity ? 'actTotal' : 'workTotal');
    if (activity) return;
    final start = times['startTime'];
    final published = times['publishTime'] ??
        times['releaseTime'] ??
        times['createTime'] ??
        times['createtime'];
    final oldest = at.subtract(const Duration(days: 30));
    if (start != null && !start.isBefore(oldest) && !start.isAfter(at)) {
      add('publishTime', 'workRel', bucket: 'start30d');
    }
    if (published == null) return;
    if (!published.isBefore(oldest) && !published.isAfter(at)) {
      add('publishTime', 'workRel', bucket: 'pub30d');
    }
    if (start != null) {
      final bucket = published.isBefore(start)
          ? 'pubBeforeStart'
          : published.isAfter(start)
              ? 'pubAfterStart'
              : 'pubEqStart';
      add('publishTime', 'workRel', bucket: bucket);
    }
  }
}

enum VerificationRetryOutcome {
  ok,
  partial,
  verifyAgain,
  authExpired,
  failed,
  cancel,
}

enum VerificationProbeStep { challengeSeen, browserResult, retryResult }

/// Allowlisted, anonymous shape observations for the current sync session.
class SyncEvidenceProbes {
  const SyncEvidenceProbes.empty() : _groups = const {};

  const SyncEvidenceProbes._(this._groups);

  static const publishKeys = {
    'startTime',
    'endTime',
    'createTime',
    'createtime',
    'publishTime',
    'releaseTime',
    'updateTime',
    'addTime',
    'openTime',
  };
  static const attachmentKeys = {
    'att_web',
    'att_chat_course',
    'att_work',
    'att_active',
    'att_exam',
    'att_group',
    'att_notice',
  };
  static const _timeShapes = {
    'epoch': int,
    'dt': int,
    'date': int,
    'miss': int,
    'other': int,
  };
  static const _layout = <String, Map<String, Object>>{
    'catalog': {
      'container': {'channelList', 'data', 'courses', 'list', 'none'},
      'resultFlag': {'true', 'false', '1', '0', 'absent', 'other'},
      'rows': int,
      'nestedRows': int,
      'idShape': {
        'courseMap': int,
        'courseList': int,
        'clazzMap': int,
        'clazzList': int,
        'fromKey': int,
        'fromPrimary': int,
        'fromJoined': int,
        'fromContentId': int,
        'hasCpi': int,
      },
      'presence': {
        'teacherfactor': int,
        'teacherName': int,
        'teacherConflict': int,
        'stateAny': int,
        'state0': int,
        'state1': int,
        'stateOther': int,
        'isEndAny': int,
        'isEndTrue': int,
        'startAt': int,
        'endAt': int,
        'folder': int,
      },
    },
    'verify9010': {
      'stage': {
        'login',
        'courses',
        'coursePage',
        'workList',
        'detail',
        'exam',
        'examAccount',
        'examNotice',
        'courseNotice',
        'chapters',
        'taskEnginePlan',
        'classroom',
        'request',
      },
      'signal': {'code9010', 'jsonMsg', 'htmlText', 'antispider'},
      'http': int,
      'hadTarget': bool,
      'hadJar': bool,
      'browser': {'none', 'ok', 'cancel', 'noTarget', 'error', 'stale'},
      'origins': int,
      'rootRows': int,
      'subRows': int,
      'appliedJar': int,
      'badJar': int,
      'retry': {
        'none',
        'ok',
        'partial',
        'verifyAgain',
        'authExpired',
        'failed',
        'cancel',
      },
    },
    'reschedule': {
      'workAdv': int,
      'workPost': int,
      'workCrossYr': int,
      'listConflict': int,
      'startConflict': int,
      'missingYr': int,
      'examConflict': int,
      'examNewerKept': int,
      'examMultiYr': int,
    },
    'noticeTime': {
      'total': int,
      'send': _timeShapes,
      'comp': _timeShapes,
      'rel': {
        'eqMin': int,
        'afterSend': int,
        'beforeSend': int,
        'eqBodyEvt': int,
      },
    },
    'groupActivity': {
      'attachKinds': {
        'att_web': int,
        'att_chat_course': int,
        'att_work': int,
        'att_active': int,
        'att_exam': int,
        'att_group': int,
        'att_notice': int,
        'otherKnown': int,
      },
    },
    'publishTime': {
      'workTotal': int,
      'workRel': {
        'pubBeforeStart': int,
        'pubEqStart': int,
        'pubAfterStart': int,
        'pub30d': int,
        'start30d': int,
      },
      'actTotal': int,
      'ai77': {'total': int, 'hasDue': int, 'noLimit': int, 'uuidPresent': int},
    },
  };
  static final _numericType = RegExp(r'^\d{1,4}$');
  static final _publishLayout = {for (final key in publishKeys) key: int};

  final Map<String, Map<String, Object>> _groups;
  bool get isEmpty => _groups.isEmpty;

  factory SyncEvidenceProbes.fromJson(Object? raw) {
    if (raw is! Map<Object?, Object?>) return const SyncEvidenceProbes.empty();
    final groups = <String, Map<String, Object>>{};
    for (final entry in _layout.entries) {
      final group = raw[entry.key];
      if (group is! Map<Object?, Object?>) continue;
      final projected = _project(group, entry.value);
      if (entry.key == 'verify9010') {
        if (!projected.containsKey('signal')) continue;
        final status = projected['http'];
        if (status is int && (status < 100 || status > 599)) {
          projected.remove('http');
        }
      }
      if (group['untrackedTypes'] case final Map<Object?, Object?> types
          when entry.key == 'groupActivity') {
        final counts =
            types.entries
                .where(
                  (e) =>
                      e.key is String &&
                      _numericType.hasMatch(e.key! as String) &&
                      e.value is int &&
                      (e.value as int) > 0,
                )
                .toList()
              ..sort((a, b) {
                final byCount = (b.value as int).compareTo(a.value as int);
                return byCount == 0
                    ? (a.key! as String).compareTo(b.key! as String)
                    : byCount;
              });
        if (counts.isNotEmpty) {
          projected['untrackedTypes'] = Map<String, int>.unmodifiable({
            for (final e in counts.take(12))
              e.key! as String: (e.value as int).clamp(0, 999999),
          });
        }
      }
      if (entry.key == 'publishTime') {
        for (final field in ['workKeys', 'actKeys']) {
          if (group[field] case final Map<Object?, Object?> counts) {
            final keys = _project(counts, _publishLayout);
            if (keys.isNotEmpty) {
              projected[field] = Map<String, Object>.unmodifiable(keys);
            }
          }
        }
      }
      if (projected.isNotEmpty) groups[entry.key] = Map.unmodifiable(projected);
    }
    return SyncEvidenceProbes._(Map.unmodifiable(groups));
  }

  static Map<String, Object> _project(
    Map<Object?, Object?> raw,
    Map<String, Object> layout,
  ) {
    final result = <String, Object>{};
    for (final entry in layout.entries) {
      final value = raw[entry.key];
      final field = entry.value;
      if (field == int && value is int && value > 0) {
        result[entry.key] = value.clamp(0, 999999);
      } else if (field == bool && value is bool) {
        result[entry.key] = value;
      } else if (field is Set<String> && field.contains(value)) {
        result[entry.key] = value!;
      } else if (field is Map<String, Object> &&
          value is Map<Object?, Object?>) {
        final nested = _project(value, field);
        if (nested.isNotEmpty) {
          result[entry.key] = Map<String, Object>.unmodifiable(nested);
        }
      }
    }
    return result;
  }

  Map<String, Map<String, Object>> toJson() => _groups;
}

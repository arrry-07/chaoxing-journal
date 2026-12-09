import 'package:journal_core/journal_core.dart';

/// Pure in-memory merge and projection model for persisted coursework records.
class LocalJournalState {
  LocalJournalState(
    List<Assignment> records,
    this.hidden,
    this.lastSync, {
    Map<String, String> courseTaskKeys = const <String, String>{},
  }) : byId = <String, Assignment>{
         for (final a in records)
           a.id: _oldCompletedPeerReview(a)
               ? a.copyWith(status: 'submitted')
               : a,
       },
       courseTaskKeys = <String, String>{
         ...courseTaskKeys,
         for (final a in records)
           if (a.source == AssignmentSource.classroomActivity &&
               a.courseTaskKey != null)
             a.id: a.courseTaskKey!,
       };

  final Map<String, Assignment> byId;
  final Map<String, String> courseTaskKeys;
  final Set<String> hidden;
  DateTime? lastSync;
  int identityConflictCount = 0;
  final Set<String> identityConflictSources = <String>{};

  Map<String, dynamic> toJson() => <String, dynamic>{
    'schemaVersion': 2,
    'records': byId.values
        .map(
          (a) => <String, dynamic>{
            ...a.toJson(),
            if (courseTaskKeys[a.id] != null)
              'courseTaskKey': courseTaskKeys[a.id],
          },
        )
        .toList(),
    'hidden': hidden.toList()..sort(),
    'lastSync': lastSync?.toUtc().toIso8601String(),
  };

  List<Assignment> get journal =>
      byId.values.where((a) => !hidden.contains(a.id)).toList()
        ..sort(Assignment.compareByDeadline);

  List<Assignment> get pending => journal
      .where((a) => !a.isCompleted && !_oldCompletedPeerReview(a))
      .toList();

  static bool _oldCompletedPeerReview(Assignment a) =>
      !_isTypedClassroomTask(a) &&
      a.status == 'pending' &&
      RegExp(
        r'^互评作业\s+(已互评|已完成|已提交|已评价|评价完成|互评完成)$',
      ).hasMatch(a.requirementsText.trim());

  static bool _isTypedClassroomTask(Assignment a) =>
      a.source == AssignmentSource.classroomActivity &&
      const <int>{35, 42, 77}.contains(a.activityType);

  static String? _workKey(Assignment a) {
    if (a.source == AssignmentSource.classroomActivity &&
        a.activityType != null) {
      return null;
    }
    if (a.id.startsWith('cx:work:')) return a.id;
    final uri = Uri.tryParse(a.submitUrl ?? '');
    if (uri == null || !uri.host.endsWith('.chaoxing.com')) return null;
    final q = uri.queryParameters.map((k, v) => MapEntry(k.toLowerCase(), v));
    final course = q['courseid'],
        clazz = q['classid'] ?? q['clazzid'] ?? q['jclassid'];
    final work = q['workid'] ?? q['taskrefid'];
    if (<String?>[course, clazz, work].any((v) => v == null || v.isEmpty)) {
      return null;
    }
    return 'cx:work:$course:$clazz:$work';
  }

  static String? _activityKey(Assignment a) {
    if (a.source == AssignmentSource.classroomActivity &&
        a.courseTaskKey != null) {
      return a.courseTaskKey;
    }
    final uri = Uri.tryParse(a.submitUrl ?? '');
    if (uri == null || !uri.host.endsWith('.chaoxing.com')) return null;
    final q = uri.queryParameters.map((k, v) => MapEntry(k.toLowerCase(), v));
    final course = q['courseid'],
        clazz = q['classid'] ?? q['clazzid'] ?? q['jclassid'];
    final active = q['activeid'];
    if (<String?>[course, clazz, active].any((v) => v == null || v.isEmpty)) {
      return null;
    }
    return 'cx:${a.id.startsWith('cx:exam:') ? 'exam' : 'activity'}:$course:$clazz:$active';
  }

  static String? _classroomTaskKey(Assignment a) {
    if (a.activityType != null &&
        !const <int>{35, 42, 77}.contains(a.activityType)) {
      return null;
    }
    if (a.source == AssignmentSource.legacyUnknown) {
      return a
          .copyWith(source: AssignmentSource.classroomActivity)
          .courseTaskKey;
    }
    return a.source == AssignmentSource.classroomActivity
        ? _activityKey(a)
        : null;
  }

  void _mergeClassroomTask(Assignment item) {
    final key = item.courseTaskKey!;
    item = item.copyWith(persistedCourseTaskKey: key);
    final matches = byId.values
        .where((a) => (_classroomTaskKey(a) ?? courseTaskKeys[a.id]) == key)
        .toList();
    final incompatible = matches.any(
      (a) => a.activityType != null && a.activityType != item.activityType,
    );
    Assignment? prior;
    if (matches.length > 1 || incompatible) {
      identityConflictCount++;
      identityConflictSources.add(item.reminderSourceKey!);
      for (final alias in matches) {
        if (alias.id == item.id) continue;
        byId[alias.id] = alias.copyWith(
          status: 'unknown',
          availability: AssignmentAvailability.unknown,
          clearCompletedAt: true,
        );
      }
      prior = byId[item.id];
      if (prior != null &&
          ((_classroomTaskKey(prior) ?? courseTaskKeys[prior.id]) != key ||
              (prior.activityType != null &&
                  prior.activityType != item.activityType))) {
        return;
      }
    } else if (matches.isNotEmpty) {
      prior = matches.single;
    } else if (byId.containsKey(item.id)) {
      identityConflictCount++;
      identityConflictSources.add(item.reminderSourceKey!);
      return;
    }
    if (prior != null) {
      if (item.lastSyncedAt.isBefore(prior.lastSyncedAt)) return;
      item = item.copyWith(
        id: prior.id,
        submitUrl: item.submitUrl ?? prior.submitUrl,
        aiPracticePublishUuid: item.submitUrl == null
            ? prior.aiPracticePublishUuid
            : item.aiPracticePublishUuid,
      );
      if (item.submitUrl != null && item.linkedActivityKey != key) {
        item = item.copyWith(
          submitUrl: prior.submitUrl,
          aiPracticePublishUuid: prior.aiPracticePublishUuid,
          clearAiPracticePublishUuid: prior.aiPracticePublishUuid == null,
          clearSubmitUrl: prior.submitUrl == null,
        );
      }
      item = _preserveFailedDeadline(item, prior);
    }
    if (!item.isCompleted) item = item.copyWith(clearCompletedAt: true);
    byId[item.id] = item;
    courseTaskKeys[item.id] = key;
  }

  static Assignment _preserveFailedDeadline(Assignment item, Assignment prior) {
    var next = item;
    if (prior.lastSyncedAt.millisecondsSinceEpoch > 0) {
      if (next.publishedAt == null && prior.publishedAt != null) {
        next = next.copyWith(publishedAt: prior.publishedAt);
      }
      final hasIncomingStart =
          next.availableFromAt != null || next.availableFromText != null;
      if (!hasIncomingStart) {
        next = next.copyWith(
          availableFromAt: prior.availableFromAt,
          availableFromText: prior.availableFromText,
        );
      }
    }
    final preserveCompleted =
        next.isCompleted &&
        !next.deadlineTrusted &&
        prior.deadlineTrusted &&
        prior.deadlineAt != null;
    if (!next.deadlineReadFailed && !preserveCompleted) return next;
    return next.copyWith(
      deadlineAt: prior.deadlineAt,
      deadlineTrusted: prior.deadlineTrusted,
      deadlineRawText: prior.deadlineRawText,
      clearDeadlineRawText: prior.deadlineRawText == null,
      clearDeadlineAt: prior.deadlineAt == null,
    );
  }

  void merge(List<Assignment> incoming) {
    final oldIds = <String, List<String>>{};
    for (final a in byId.values) {
      if (_isTypedClassroomTask(a)) continue;
      for (final key in <String?>{_workKey(a), _activityKey(a)}) {
        if (key != null) (oldIds[key] ??= <String>[]).add(a.id);
      }
    }
    for (var item in incoming) {
      if (item.hasExamIdentity) {
        final prior = byId[item.id];
        if (prior == null || !item.lastSyncedAt.isBefore(prior.lastSyncedAt)) {
          if (prior?.hasExamIdentity == true) {
            final info = item.exam!.retainingHistoricalTimes(prior!.exam!);
            item = item.copyWith(
              exam: info,
              deadlineAt: info.endAt,
              deadlineTrusted: info.endTrusted,
              clearDeadlineAt: info.endAt == null,
            );
          }
          byId[item.id] = item.isCompleted
              ? item
              : item.copyWith(clearCompletedAt: true);
        }
        continue;
      }
      if (item.isSupportedClassroomTask) {
        _mergeClassroomTask(item);
        continue;
      }
      final classroomKey = _classroomTaskKey(item);
      if (classroomKey != null &&
          byId.values.any(
            (a) =>
                _isTypedClassroomTask(a) &&
                (_classroomTaskKey(a) ?? courseTaskKeys[a.id]) == classroomKey,
          )) {
        continue;
      }
      final key = _workKey(item) ?? _activityKey(item) ?? item.id;
      var prior = byId[key];
      if (prior != null && _isTypedClassroomTask(prior)) continue;
      final aliases =
          <String>{
            ...oldIds.remove(key) ?? const <String>[],
            ...oldIds.remove(_activityKey(item)) ?? const <String>[],
          }..removeWhere(
            (id) => byId[id] != null && _isTypedClassroomTask(byId[id]!),
          );
      final candidates = <String>{if (prior != null) key, ...aliases};
      if (candidates.length > 1) {
        identityConflictCount++;
        aliases.clear();
      }
      for (final alias in aliases) {
        if (alias == key) continue;
        final old = byId.remove(alias);
        courseTaskKeys.remove(alias);
        prior ??= old;
        if (hidden.remove(alias)) hidden.add(key);
      }
      if (item.id != key) item = item.copyWith(id: key);
      if (prior != null) {
        if (item.lastSyncedAt.isBefore(prior.lastSyncedAt)) {
          byId[key] = prior.copyWith(id: key);
          continue;
        }
        item = _preserveFailedDeadline(item, prior);
        if (prior.isCompleted &&
            !item.isCompleted &&
            item.status != 'returned') {
          item = item.copyWith(
            status: prior.status,
            completedAt: prior.completedAt,
          );
        }
      }
      if (_oldCompletedPeerReview(item)) {
        item = item.copyWith(status: 'submitted');
      }
      byId[key] = item;
    }
  }
}

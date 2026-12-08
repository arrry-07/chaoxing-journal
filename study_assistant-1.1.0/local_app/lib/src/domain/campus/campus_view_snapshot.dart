import 'package:flutter/foundation.dart';
import 'package:journal_core/journal_core.dart';

import 'campus_error.dart';

/// Immutable read-only projection of CSUST campus binding status, cached
/// datasets, in-flight refreshes, and typed per-source / global errors owned
/// by `CampusController`.
@immutable
class CampusViewSnapshot {
  CampusViewSnapshot({
    this.bindingEpoch = 0,
    this.revision = 0,
    this.isBound = false,
    this.unbindingPending = false,
    this.showScheduleOnHome = true,
    Uint8List? captcha,
    this.loginError,
    this.storageError,
    this.dorm,
    Map<CampusSource, CampusDataset> datasets =
        const <CampusSource, CampusDataset>{},
    Map<CampusSource, DateTime> updatedAt = const <CampusSource, DateTime>{},
    Set<CampusSource> refreshingSources = const <CampusSource>{},
    Map<CampusSource, CampusError> sourceErrors =
        const <CampusSource, CampusError>{},
    Map<String, Map<String, String>> gradeDetails =
        const <String, Map<String, String>>{},
    List<CampusEntry> events = const <CampusEntry>[],
  }) : captcha = captcha == null
           ? null
           : Uint8List.fromList(captcha).asUnmodifiableView(),
       datasets = Map<CampusSource, CampusDataset>.unmodifiable(
         <CampusSource, CampusDataset>{
           for (final entry in datasets.entries)
             entry.key: freezeDataset(entry.value),
         },
       ),
       updatedAt = Map<CampusSource, DateTime>.unmodifiable(updatedAt),
       refreshingSources = Set<CampusSource>.unmodifiable(refreshingSources),
       sourceErrors = Map<CampusSource, CampusError>.unmodifiable(sourceErrors),
       gradeDetails = Map<String, Map<String, String>>.unmodifiable(
         <String, Map<String, String>>{
           for (final entry in gradeDetails.entries)
             entry.key: Map<String, String>.unmodifiable(entry.value),
         },
       ),
       events = List<CampusEntry>.unmodifiable(<CampusEntry>[
         for (final item in events) freezeEntry(item),
       ]);

  const CampusViewSnapshot._()
    : bindingEpoch = 0,
      revision = 0,
      isBound = false,
      unbindingPending = false,
      showScheduleOnHome = true,
      captcha = null,
      loginError = null,
      storageError = null,
      dorm = null,
      datasets = const <CampusSource, CampusDataset>{},
      updatedAt = const <CampusSource, DateTime>{},
      refreshingSources = const <CampusSource>{},
      sourceErrors = const <CampusSource, CampusError>{},
      gradeDetails = const <String, Map<String, String>>{},
      events = const <CampusEntry>[];

  static const CampusViewSnapshot empty = CampusViewSnapshot._();

  final int bindingEpoch;
  final int revision;
  final bool isBound;
  final bool unbindingPending;
  final bool showScheduleOnHome;
  final Uint8List? captcha;
  final CampusError? loginError;
  final CampusError? storageError;
  final CampusDorm? dorm;
  final Map<CampusSource, CampusDataset> datasets;
  final Map<CampusSource, DateTime> updatedAt;
  final Set<CampusSource> refreshingSources;
  final Map<CampusSource, CampusError> sourceErrors;
  final Map<String, Map<String, String>> gradeDetails;
  final List<CampusEntry> events;

  String? get loginIssue =>
      loginError == null ? null : DomainErrorMessages.describe(loginError!);

  String? get storageIssue =>
      storageError == null ? null : DomainErrorMessages.describe(storageError!);

  String? errorMessageFor(CampusSource source) {
    final err = sourceErrors[source];
    return err == null ? null : DomainErrorMessages.describe(err);
  }

  static CampusEntry freezeEntry(CampusEntry item) => CampusEntry(
    id: item.id,
    title: item.title,
    subtitle: item.subtitle,
    details: Map<String, String>.unmodifiable(item.details),
    startAt: item.startAt,
    endAt: item.endAt,
    eventKind: item.eventKind,
    completed: item.completed,
  );

  static CampusMeeting freezeMeeting(CampusMeeting item) => CampusMeeting(
    title: item.title,
    weekday: item.weekday,
    weeks: Set<int>.unmodifiable(item.weeks),
    firstPeriod: item.firstPeriod,
    lastPeriod: item.lastPeriod,
    room: item.room,
    teacher: item.teacher,
  );

  static CampusDataset freezeDataset(CampusDataset dataset) => CampusDataset(
    entries: List<CampusEntry>.unmodifiable(<CampusEntry>[
      for (final item in dataset.entries) freezeEntry(item),
    ]),
    meetings: List<CampusMeeting>.unmodifiable(<CampusMeeting>[
      for (final item in dataset.meetings) freezeMeeting(item),
    ]),
    firstDay: dataset.firstDay,
    notes: List<String>.unmodifiable(dataset.notes),
    semesters: List<String>.unmodifiable(dataset.semesters),
    semester: dataset.semester,
    weekdaySchema: dataset.weekdaySchema,
  );

  static bool _entryEquals(CampusEntry a, CampusEntry b) =>
      a.id == b.id &&
      a.title == b.title &&
      a.subtitle == b.subtitle &&
      mapEquals(a.details, b.details) &&
      a.startAt == b.startAt &&
      a.endAt == b.endAt &&
      a.eventKind == b.eventKind &&
      a.completed == b.completed;

  static int _entryHash(CampusEntry item) => Object.hash(
    item.id,
    item.title,
    item.subtitle,
    Object.hashAllUnordered(
      item.details.entries.map((e) => Object.hash(e.key, e.value)),
    ),
    item.startAt,
    item.endAt,
    item.eventKind,
    item.completed,
  );

  static bool _meetingEquals(CampusMeeting a, CampusMeeting b) =>
      a.title == b.title &&
      a.weekday == b.weekday &&
      setEquals(a.weeks, b.weeks) &&
      a.firstPeriod == b.firstPeriod &&
      a.lastPeriod == b.lastPeriod &&
      a.room == b.room &&
      a.teacher == b.teacher;

  static int _meetingHash(CampusMeeting item) => Object.hash(
    item.title,
    item.weekday,
    Object.hashAllUnordered(item.weeks),
    item.firstPeriod,
    item.lastPeriod,
    item.room,
    item.teacher,
  );

  static bool _datasetEquals(CampusDataset a, CampusDataset b) {
    if (a.firstDay != b.firstDay ||
        a.semester != b.semester ||
        a.weekdaySchema != b.weekdaySchema ||
        !listEquals(a.notes, b.notes) ||
        !listEquals(a.semesters, b.semesters) ||
        a.entries.length != b.entries.length ||
        a.meetings.length != b.meetings.length) {
      return false;
    }
    for (var i = 0; i < a.entries.length; i++) {
      if (!_entryEquals(a.entries[i], b.entries[i])) return false;
    }
    for (var i = 0; i < a.meetings.length; i++) {
      if (!_meetingEquals(a.meetings[i], b.meetings[i])) return false;
    }
    return true;
  }

  static int _datasetHash(CampusDataset dataset) => Object.hash(
    Object.hashAll(dataset.entries.map(_entryHash)),
    Object.hashAll(dataset.meetings.map(_meetingHash)),
    dataset.firstDay,
    Object.hashAll(dataset.notes),
    Object.hashAll(dataset.semesters),
    dataset.semester,
    dataset.weekdaySchema,
  );

  static bool _datasetsMapEquals(
    Map<CampusSource, CampusDataset> left,
    Map<CampusSource, CampusDataset> right,
  ) {
    if (left.length != right.length) return false;
    for (final entry in left.entries) {
      final other = right[entry.key];
      if (other == null || !_datasetEquals(entry.value, other)) return false;
    }
    return true;
  }

  static bool _gradeDetailsEquals(
    Map<String, Map<String, String>> left,
    Map<String, Map<String, String>> right,
  ) {
    if (left.length != right.length) return false;
    for (final entry in left.entries) {
      final other = right[entry.key];
      if (other == null || !mapEquals(entry.value, other)) return false;
    }
    return true;
  }

  static bool _eventsEquals(List<CampusEntry> left, List<CampusEntry> right) {
    if (left.length != right.length) return false;
    for (var i = 0; i < left.length; i++) {
      if (!_entryEquals(left[i], right[i])) return false;
    }
    return true;
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is CampusViewSnapshot &&
          other.bindingEpoch == bindingEpoch &&
          other.revision == revision &&
          other.isBound == isBound &&
          other.unbindingPending == unbindingPending &&
          other.showScheduleOnHome == showScheduleOnHome &&
          listEquals(other.captcha, captcha) &&
          other.loginError == loginError &&
          other.storageError == storageError &&
          other.dorm == dorm &&
          _datasetsMapEquals(other.datasets, datasets) &&
          mapEquals(other.updatedAt, updatedAt) &&
          setEquals(other.refreshingSources, refreshingSources) &&
          mapEquals(other.sourceErrors, sourceErrors) &&
          _gradeDetailsEquals(other.gradeDetails, gradeDetails) &&
          _eventsEquals(other.events, events);

  @override
  int get hashCode => Object.hashAll(<Object?>[
    bindingEpoch,
    revision,
    isBound,
    unbindingPending,
    showScheduleOnHome,
    captcha == null ? null : Object.hashAll(captcha!),
    loginError,
    storageError,
    dorm,
    Object.hashAllUnordered(
      datasets.entries.map((e) => Object.hash(e.key, _datasetHash(e.value))),
    ),
    Object.hashAllUnordered(
      updatedAt.entries.map((e) => Object.hash(e.key, e.value)),
    ),
    Object.hashAllUnordered(refreshingSources),
    Object.hashAllUnordered(
      sourceErrors.entries.map((e) => Object.hash(e.key, e.value)),
    ),
    Object.hashAllUnordered(
      gradeDetails.entries.map(
        (e) => Object.hash(
          e.key,
          Object.hashAllUnordered(
            e.value.entries.map((kv) => Object.hash(kv.key, kv.value)),
          ),
        ),
      ),
    ),
    Object.hashAll(events.map(_entryHash)),
  ]);
}

import 'dart:convert';
import 'assignment.dart';
import 'manual_attachment.dart';
import 'personal_workspace.dart';

DateTime? notebookDate(dynamic value) {
  if (value == null) return null;
  final raw = PersonalWorkspace.text(value, 40);
  final date = DateTime.tryParse(raw);
  if (date == null ||
      date.year < 2000 ||
      date.year > 2200 ||
      date.toUtc().toIso8601String() != raw) {
    PersonalWorkspace.bad();
  }
  return date.toLocal();
}

class ManualEntry {
  /// Shared identity for manual entries outside assignment storage.
  static const pinPrefix = 'manual:';
  static const kindTodo = 'todo';
  static const kindExam = 'exam';
  static const _legacyKeys = {
    'id',
    'title',
    'kind',
    'course',
    'location',
    'note',
    'at',
    'done',
    'remind',
    'minutes',
  };
  static const _optionalKeys = {'updatedAt', 'attachments'};

  static bool isManualKey(String key) => key.startsWith(pinPrefix);

  String get pinKey => '$pinPrefix$id';

  const ManualEntry({
    required this.id,
    required this.title,
    required this.kind,
    this.course = '',
    this.location = '',
    this.note = '',
    this.at,
    this.done = false,
    this.remind = false,
    this.minutes = 0,
    this.updatedAt,
    this.attachments = const [],
  });

  final String id, title, kind, course, location, note;
  final DateTime? at;
  final bool done, remind;
  final int minutes;
  final DateTime? updatedAt;
  final List<ManualAttachment> attachments;

  ManualEntry copyWith({
    String? id,
    String? title,
    String? kind,
    String? course,
    String? location,
    String? note,
    DateTime? at,
    bool clearAt = false,
    bool? done,
    bool? remind,
    int? minutes,
    DateTime? updatedAt,
    bool clearUpdatedAt = false,
    List<ManualAttachment>? attachments,
  }) =>
      ManualEntry(
        id: id ?? this.id,
        title: title ?? this.title,
        kind: kind ?? this.kind,
        course: course ?? this.course,
        location: location ?? this.location,
        note: note ?? this.note,
        at: clearAt ? null : (at ?? this.at),
        done: done ?? this.done,
        remind: remind ?? this.remind,
        minutes: minutes ?? this.minutes,
        updatedAt: clearUpdatedAt ? null : (updatedAt ?? this.updatedAt),
        attachments: attachments == null
            ? this.attachments
            : List<ManualAttachment>.unmodifiable(attachments),
      );

  Map<String, dynamic> toJson({bool portable = false}) => {
        'id': id,
        'title': title,
        'kind': kind,
        'course': course,
        'location': location,
        'note': note,
        'at': at?.toUtc().toIso8601String(),
        'done': done,
        'remind': remind,
        'minutes': minutes,
        if (!portable && updatedAt != null)
          'updatedAt': updatedAt!.toUtc().toIso8601String(),
        if (!portable && attachments.isNotEmpty)
          'attachments': [for (final item in attachments) item.toJson()],
      };

  factory ManualEntry.fromJson(dynamic value, {bool portable = false}) {
    final j = PersonalWorkspace.map(
      value,
      _legacyKeys,
      optionalKeys: portable ? const {} : _optionalKeys,
    );
    final at = notebookDate(j['at']);
    final kind = j['kind'];
    final done = j['done'];
    final remind = j['remind'];
    final minutes = j['minutes'];
    if (kind is! String ||
        !{'todo', 'exam'}.contains(kind) ||
        done is! bool ||
        remind is! bool ||
        minutes is! int ||
        minutes < 0 ||
        minutes > 1440 ||
        (kind == 'exam' && at == null) ||
        (remind && at == null)) {
      PersonalWorkspace.bad();
    }
    final updatedAt = portable ? null : notebookDate(j['updatedAt']);
    final attachments = <ManualAttachment>[];
    if (!portable && j.containsKey('attachments') && j['attachments'] != null) {
      final rawList = PersonalWorkspace.list(
        j['attachments'],
        ManualAttachment.maxAttachmentsPerEntry,
      );
      final seenIds = <String>{};
      final seenPaths = <String>{};
      var imageCount = 0;
      for (final raw in rawList) {
        final attachment = ManualAttachment.fromJson(raw);
        if (!seenIds.add(attachment.id) ||
            !seenPaths.add(attachment.relativePath)) {
          PersonalWorkspace.bad();
        }
        if (attachment.isImage) {
          imageCount++;
          if (imageCount > ManualAttachment.maxImagesPerEntry) {
            PersonalWorkspace.bad();
          }
        }
        attachments.add(attachment);
      }
    }
    return ManualEntry(
      id: PersonalWorkspace.text(j['id'], 100),
      title: PersonalWorkspace.text(j['title'], 200),
      kind: kind,
      course: PersonalWorkspace.text(j['course'], 200, empty: true),
      location: PersonalWorkspace.text(j['location'], 200, empty: true),
      note: PersonalWorkspace.text(j['note'], 10000, empty: true),
      at: at,
      done: done,
      remind: remind,
      minutes: minutes,
      updatedAt: updatedAt,
      attachments: attachments.isEmpty
          ? const []
          : List<ManualAttachment>.unmodifiable(attachments),
    );
  }

  ManualEntry completed(bool value, {DateTime? now}) => ManualEntry(
        id: id,
        title: title,
        kind: kind,
        course: course,
        location: location,
        note: note,
        at: at,
        done: value,
        remind: remind,
        minutes: minutes,
        updatedAt: now ?? DateTime.now(),
        attachments: attachments,
      );
}

class ArchivedAssignment {
  const ArchivedAssignment(
      this.id, this.title, this.course, this.status, this.deadline, this.note);
  final String id, title, course, status;
  final DateTime? deadline;
  final PersonalWork note;
  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'course': course,
        'status': status,
        'deadline': deadline?.toUtc().toIso8601String(),
        'personal': note.toJson(portable: true)
      };
  factory ArchivedAssignment.fromJson(dynamic value) {
    final j = PersonalWorkspace.map(
        value, {'id', 'title', 'course', 'status', 'deadline', 'personal'});
    if (!{
      'pending',
      'overdue',
      'returned',
      'unknown',
      'submitted',
      'completed',
      'reviewing',
      'graded'
    }.contains(j['status'])) {
      PersonalWorkspace.bad();
    }
    final note = PersonalWork.fromJson(j['personal']);
    if (note.files.isNotEmpty) PersonalWorkspace.bad();
    return ArchivedAssignment(
        PersonalWorkspace.text(j['id'], 500),
        PersonalWorkspace.text(j['title'], 2000),
        PersonalWorkspace.text(j['course'], 500),
        j['status'] as String,
        notebookDate(j['deadline']),
        note);
  }
  bool get completed =>
      {'submitted', 'completed', 'reviewing', 'graded'}.contains(status);
}

class TermArchive {
  TermArchive(
      {required this.id,
      required this.label,
      required this.createdAt,
      required List<ArchivedAssignment> rows,
      required List<ManualEntry> entries,
      required List<DailyPlanItem> plans})
      : rows = List.unmodifiable(rows),
        entries = List.unmodifiable(entries),
        plans = List.unmodifiable(plans);
  final String id, label;
  final DateTime createdAt;
  final List<ArchivedAssignment> rows;
  final List<ManualEntry> entries;
  final List<DailyPlanItem> plans;
  factory TermArchive.capture(
          {required String id,
          required String label,
          required List<Assignment> rows,
          required PersonalWorkspace personal,
          required List<ManualEntry> entries}) =>
      TermArchive(
          id: id,
          label: label,
          createdAt: DateTime.now(),
          rows: [
            for (final a in rows)
              ArchivedAssignment(
                  a.id,
                  a.title,
                  a.courseName,
                  a.status,
                  a.deadlineTrusted && !a.deadlineReadFailed
                      ? a.deadlineAt
                      : null,
                  PersonalWork.fromJson(
                      (personal.work[a.id] ?? const PersonalWork())
                          .toJson(portable: true)))
          ],
          entries: [
            for (final entry in entries) entry.copyWith(attachments: const [])
          ],
          plans: personal.plans);
  Map<String, dynamic> toJson({bool portable = false}) => {
        'id': id,
        'label': label,
        'createdAt': createdAt.toUtc().toIso8601String(),
        'rows': rows.map((v) => v.toJson()).toList(),
        'entries': entries.map((v) => v.toJson(portable: portable)).toList(),
        'plans': plans.map((v) => v.toJson()).toList()
      };
  factory TermArchive.fromJson(dynamic value, {bool portable = false}) {
    final j = PersonalWorkspace.map(
        value, {'id', 'label', 'createdAt', 'rows', 'entries', 'plans'});
    final rows = PersonalWorkspace.list(j['rows'], 2000)
        .map(ArchivedAssignment.fromJson)
        .toList();
    final entries = PersonalWorkspace.list(j['entries'], 500)
        .map((v) => ManualEntry.fromJson(v, portable: portable))
        .toList();
    if (rows.map((v) => v.id).toSet().length != rows.length ||
        entries.map((v) => v.id).toSet().length != entries.length) {
      PersonalWorkspace.bad();
    }
    final plans = PersonalWorkspace.fromJson(
        {...PersonalWorkspace().toJson(), 'plans': j['plans']}).plans;
    final at = notebookDate(j['createdAt']);
    if (at == null) PersonalWorkspace.bad();
    return TermArchive(
        id: PersonalWorkspace.text(j['id'], 100),
        label: PersonalWorkspace.text(j['label'], 80),
        createdAt: at,
        rows: rows,
        entries: entries,
        plans: plans);
  }
}

class StudyNotebook {
  StudyNotebook(
      {List<ManualEntry> entries = const [],
      List<TermArchive> terms = const []})
      : entries = List.unmodifiable(entries),
        terms = List.unmodifiable(terms);
  final List<ManualEntry> entries;
  final List<TermArchive> terms;

  bool get _usesV2Format =>
      entries.any((e) => e.updatedAt != null || e.attachments.isNotEmpty) ||
      terms.any(
        (t) => t.entries.any(
          (e) => e.updatedAt != null || e.attachments.isNotEmpty,
        ),
      );

  bool hasActiveEntry(String id) =>
      entries.any((entry) => entry.id == id && !entry.done);
  Map<String, dynamic> toJson({bool portable = false}) => {
        'version': !portable && _usesV2Format ? 2 : 1,
        'entries': entries.map((v) => v.toJson(portable: portable)).toList(),
        'terms': terms.map((v) => v.toJson(portable: portable)).toList()
      };
  String encode({bool portable = false}) =>
      jsonEncode(toJson(portable: portable));
  static StudyNotebook decodePortable(String raw) =>
      _decode(raw, portable: true);
  factory StudyNotebook.decode(String raw) => _decode(raw, portable: false);
  static StudyNotebook _decode(String raw, {required bool portable}) {
    if (raw.length > 4 * 1024 * 1024 ||
        utf8.encode(raw).length > 4 * 1024 * 1024) {
      PersonalWorkspace.bad();
    }
    return StudyNotebook.fromJson(jsonDecode(raw), portable: portable);
  }

  factory StudyNotebook.fromJson(dynamic value, {bool portable = false}) {
    final j = PersonalWorkspace.map(value, {'version', 'entries', 'terms'});
    final version = j['version'];
    if (version is! int || (version != 1 && (portable || version != 2))) {
      PersonalWorkspace.bad();
    }
    final entryPortable = portable || version == 1;
    final entries = PersonalWorkspace.list(j['entries'], 500)
        .map((v) => ManualEntry.fromJson(v, portable: entryPortable))
        .toList();
    final terms = PersonalWorkspace.list(j['terms'], 12)
        .map((v) => TermArchive.fromJson(v, portable: entryPortable))
        .toList();
    if (entries.map((v) => v.id).toSet().length != entries.length ||
        terms.map((v) => v.id).toSet().length != terms.length) {
      PersonalWorkspace.bad();
    }
    return StudyNotebook(entries: entries, terms: terms);
  }
  StudyNotebook withEntries(List<ManualEntry> value) =>
      StudyNotebook(entries: value, terms: terms);
  StudyNotebook withTerms(List<TermArchive> value) =>
      StudyNotebook(entries: entries, terms: value);
  StudyNotebook mergeMissing(StudyNotebook imported) => StudyNotebook(entries: [
        ...entries,
        ...imported.entries.where((v) => !entries.any((e) => e.id == v.id))
      ], terms: [
        ...terms,
        ...imported.terms.where((v) => !terms.any((e) => e.id == v.id))
      ]);
}

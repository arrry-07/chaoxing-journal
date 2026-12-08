import 'package:flutter/foundation.dart';
import 'package:journal_core/journal_core.dart';

import 'personal_error.dart';

/// Immutable read-only projection of account-scoped personal workspace, manual
/// study notebook, home filters, optimistic pins, course notices & chapter
/// progress, unfollowed courses, local coursework overrides, course term
/// preferences, and isolated error slots owned by `PersonalController`.
@immutable
class PersonalStateView {
  PersonalStateView({
    PersonalWorkspace? personal,
    StudyNotebook? notebook,
    this.homeFilters = const HomeFilters(),
    CourseNoticeCollection? courseNotices,
    CourseChapterCatalog? courseChapters,
    Set<String> acknowledgedDeadlineChangeIds = const <String>{},
    Set<String> unfollowedCourseKeys = const <String>{},
    this.pinnedAssignments = const PinnedAssignments.empty(),
    this.pinsNeedSave = false,
    this.courseworkState = const LocalCourseworkState.empty(),
    this.courseTermPreferences = const CourseTermPreferences.empty(),
    this.error,
    this.pinSaveError,
  }) : personal = freezeWorkspace(personal ?? PersonalWorkspace()),
       notebook = freezeNotebook(notebook ?? StudyNotebook()),
       courseNotices = freezeCourseNotices(
         courseNotices ?? CourseNoticeCollection(),
       ),
       courseChapters = freezeCourseChapters(
         courseChapters ?? CourseChapterCatalog(),
       ),
       acknowledgedDeadlineChangeIds = Set<String>.unmodifiable(
         acknowledgedDeadlineChangeIds,
       ),
       unfollowedCourseKeys = Set<String>.unmodifiable(unfollowedCourseKeys);

  static final PersonalStateView empty = PersonalStateView();

  final PersonalWorkspace personal;
  final StudyNotebook notebook;
  final HomeFilters homeFilters;
  final CourseNoticeCollection courseNotices;
  final CourseChapterCatalog courseChapters;
  final Set<String> acknowledgedDeadlineChangeIds;
  final Set<String> unfollowedCourseKeys;
  final PinnedAssignments pinnedAssignments;
  final bool pinsNeedSave;
  final LocalCourseworkState courseworkState;
  final CourseTermPreferences courseTermPreferences;
  final PersonalError? error;
  final PersonalPinSaveError? pinSaveError;

  List<String> get pinnedKeys => pinnedAssignments.keys;

  bool get hasManualPinOrder => pinnedAssignments.manuallyOrdered;

  int get unreadCourseNoticeCount => courseNotices.primaryUnreadCount;

  int get pendingChapterSectionCount => courseChapters.totalPendingSections;

  String? get errorMessage =>
      error == null ? null : DomainErrorMessages.describe(error!);

  String? get pinSaveErrorMessage =>
      pinSaveError == null ? null : DomainErrorMessages.describe(pinSaveError!);

  static PersonalWork freezePersonalWork(PersonalWork work) => PersonalWork(
    note: work.note,
    steps: List<PersonalStep>.unmodifiable(work.steps),
    links: List<PersonalLink>.unmodifiable(work.links),
    files: List<PersonalLink>.unmodifiable(work.files),
  );

  static PersonalWorkspace freezeWorkspace(PersonalWorkspace ws) =>
      PersonalWorkspace(
        work: <String, PersonalWork>{
          for (final entry in ws.work.entries)
            entry.key: freezePersonalWork(entry.value),
        },
        plans: List<DailyPlanItem>.unmodifiable(ws.plans),
        summaryEnabled: ws.summaryEnabled,
        summaryHour: ws.summaryHour,
        summaryMinute: ws.summaryMinute,
      );

  static ManualEntry freezeManualEntry(ManualEntry entry) => ManualEntry(
    id: entry.id,
    title: entry.title,
    kind: entry.kind,
    course: entry.course,
    location: entry.location,
    note: entry.note,
    at: entry.at,
    done: entry.done,
    remind: entry.remind,
    minutes: entry.minutes,
    updatedAt: entry.updatedAt,
    attachments: List<ManualAttachment>.unmodifiable(entry.attachments),
  );

  static TermArchive freezeTermArchive(TermArchive archive) => TermArchive(
    id: archive.id,
    label: archive.label,
    createdAt: archive.createdAt,
    rows: <ArchivedAssignment>[
      for (final row in archive.rows)
        ArchivedAssignment(
          row.id,
          row.title,
          row.course,
          row.status,
          row.deadline,
          freezePersonalWork(row.note),
        ),
    ],
    entries: <ManualEntry>[
      for (final entry in archive.entries) freezeManualEntry(entry),
    ],
    plans: List<DailyPlanItem>.unmodifiable(archive.plans),
  );

  static StudyNotebook freezeNotebook(StudyNotebook nb) => StudyNotebook(
    entries: <ManualEntry>[
      for (final entry in nb.entries) freezeManualEntry(entry),
    ],
    terms: <TermArchive>[for (final term in nb.terms) freezeTermArchive(term)],
  );

  static CourseNoticeCollection freezeCourseNotices(
    CourseNoticeCollection notices,
  ) => CourseNoticeCollection(items: notices.items);

  static CourseChapterCatalog freezeCourseChapters(
    CourseChapterCatalog catalog,
  ) => CourseChapterCatalog(
    byCourse: <String, CourseChapterSnapshot>{
      for (final entry in catalog.byCourse.entries)
        entry.key: CourseChapterSnapshot(
          courseId: entry.value.courseId,
          clazzId: entry.value.clazzId,
          courseName: entry.value.courseName,
          completedPoints: entry.value.completedPoints,
          totalPoints: entry.value.totalPoints,
          progressTrusted: entry.value.progressTrusted,
          nodes: entry.value.nodes,
          lastSyncedAt: entry.value.lastSyncedAt,
        ),
    },
  );

  static bool _stepEquals(PersonalStep a, PersonalStep b) =>
      a.text == b.text && a.done == b.done;

  static int _stepHash(PersonalStep s) => Object.hash(s.text, s.done);

  static bool _linkEquals(PersonalLink a, PersonalLink b) =>
      a.label == b.label && a.url == b.url;

  static int _linkHash(PersonalLink l) => Object.hash(l.label, l.url);

  static bool _listEqualsBy<T>(
    List<T> left,
    List<T> right,
    bool Function(T a, T b) eq,
  ) {
    if (identical(left, right)) return true;
    if (left.length != right.length) return false;
    for (var i = 0; i < left.length; i++) {
      if (!eq(left[i], right[i])) return false;
    }
    return true;
  }

  static bool _workEquals(PersonalWork a, PersonalWork b) =>
      a.note == b.note &&
      _listEqualsBy(a.steps, b.steps, _stepEquals) &&
      _listEqualsBy(a.links, b.links, _linkEquals) &&
      _listEqualsBy(a.files, b.files, _linkEquals);

  static int _workHash(PersonalWork w) => Object.hash(
    w.note,
    Object.hashAll(w.steps.map(_stepHash)),
    Object.hashAll(w.links.map(_linkHash)),
    Object.hashAll(w.files.map(_linkHash)),
  );

  static bool _planEquals(DailyPlanItem a, DailyPlanItem b) =>
      a.assignmentId == b.assignmentId &&
      a.day == b.day &&
      a.minutes == b.minutes &&
      a.done == b.done;

  static int _planHash(DailyPlanItem p) =>
      Object.hash(p.assignmentId, p.day, p.minutes, p.done);

  static bool _workspaceEquals(PersonalWorkspace a, PersonalWorkspace b) {
    if (a.summaryEnabled != b.summaryEnabled ||
        a.summaryHour != b.summaryHour ||
        a.summaryMinute != b.summaryMinute ||
        a.work.length != b.work.length ||
        !_listEqualsBy(a.plans, b.plans, _planEquals)) {
      return false;
    }
    for (final entry in a.work.entries) {
      final other = b.work[entry.key];
      if (other == null || !_workEquals(entry.value, other)) return false;
    }
    return true;
  }

  static int _workspaceHash(PersonalWorkspace ws) => Object.hash(
    Object.hashAllUnordered(
      ws.work.entries.map((e) => Object.hash(e.key, _workHash(e.value))),
    ),
    Object.hashAll(ws.plans.map(_planHash)),
    ws.summaryEnabled,
    ws.summaryHour,
    ws.summaryMinute,
  );

  static bool _manualEntryEquals(ManualEntry a, ManualEntry b) =>
      a.id == b.id &&
      a.title == b.title &&
      a.kind == b.kind &&
      a.course == b.course &&
      a.location == b.location &&
      a.note == b.note &&
      a.at?.toUtc() == b.at?.toUtc() &&
      a.done == b.done &&
      a.remind == b.remind &&
      a.minutes == b.minutes &&
      a.updatedAt?.toUtc() == b.updatedAt?.toUtc() &&
      listEquals(a.attachments, b.attachments);

  static int _manualEntryHash(ManualEntry e) => Object.hashAll(<Object?>[
    e.id,
    e.title,
    e.kind,
    e.course,
    e.location,
    e.note,
    e.at?.toUtc(),
    e.done,
    e.remind,
    e.minutes,
    e.updatedAt?.toUtc(),
    Object.hashAll(e.attachments),
  ]);

  static bool _archivedAssignmentEquals(
    ArchivedAssignment a,
    ArchivedAssignment b,
  ) =>
      a.id == b.id &&
      a.title == b.title &&
      a.course == b.course &&
      a.status == b.status &&
      a.deadline?.toUtc() == b.deadline?.toUtc() &&
      _workEquals(a.note, b.note);

  static int _archivedAssignmentHash(ArchivedAssignment a) => Object.hash(
    a.id,
    a.title,
    a.course,
    a.status,
    a.deadline?.toUtc(),
    _workHash(a.note),
  );

  static bool _termArchiveEquals(TermArchive a, TermArchive b) =>
      a.id == b.id &&
      a.label == b.label &&
      a.createdAt.toUtc() == b.createdAt.toUtc() &&
      _listEqualsBy(a.rows, b.rows, _archivedAssignmentEquals) &&
      _listEqualsBy(a.entries, b.entries, _manualEntryEquals) &&
      _listEqualsBy(a.plans, b.plans, _planEquals);

  static int _termArchiveHash(TermArchive t) => Object.hash(
    t.id,
    t.label,
    t.createdAt.toUtc(),
    Object.hashAll(t.rows.map(_archivedAssignmentHash)),
    Object.hashAll(t.entries.map(_manualEntryHash)),
    Object.hashAll(t.plans.map(_planHash)),
  );

  static bool _notebookEquals(StudyNotebook a, StudyNotebook b) =>
      _listEqualsBy(a.entries, b.entries, _manualEntryEquals) &&
      _listEqualsBy(a.terms, b.terms, _termArchiveEquals);

  static int _notebookHash(StudyNotebook nb) => Object.hash(
    Object.hashAll(nb.entries.map(_manualEntryHash)),
    Object.hashAll(nb.terms.map(_termArchiveHash)),
  );

  static bool _noticeEquals(CourseNotice a, CourseNotice b) =>
      a.id == b.id &&
      a.courseId == b.courseId &&
      a.clazzId == b.clazzId &&
      a.courseName == b.courseName &&
      a.senderName == b.senderName &&
      a.title == b.title &&
      a.summary == b.summary &&
      a.publishedAt?.toUtc() == b.publishedAt?.toUtc() &&
      a.publishedTrusted == b.publishedTrusted &&
      a.extractedEventAt?.toUtc() == b.extractedEventAt?.toUtc() &&
      a.extractedEventTrusted == b.extractedEventTrusted &&
      a.platformUnread == b.platformUnread &&
      a.localRead == b.localRead &&
      a.linkedManualEntryId == b.linkedManualEntryId &&
      a.lastSyncedAt.toUtc() == b.lastSyncedAt.toUtc();

  static int _noticeHash(CourseNotice n) => Object.hashAll(<Object?>[
    n.id,
    n.courseId,
    n.clazzId,
    n.courseName,
    n.senderName,
    n.title,
    n.summary,
    n.publishedAt?.toUtc(),
    n.publishedTrusted,
    n.extractedEventAt?.toUtc(),
    n.extractedEventTrusted,
    n.platformUnread,
    n.localRead,
    n.linkedManualEntryId,
    n.lastSyncedAt.toUtc(),
  ]);

  static bool _chapterNodeEquals(ChapterNode a, ChapterNode b) =>
      a.sectionId == b.sectionId &&
      a.level == b.level &&
      a.code == b.code &&
      a.title == b.title &&
      a.state == b.state &&
      a.pendingPoints == b.pendingPoints &&
      a.linkedManualEntryId == b.linkedManualEntryId;

  static int _chapterNodeHash(ChapterNode n) => Object.hash(
    n.sectionId,
    n.level,
    n.code,
    n.title,
    n.state,
    n.pendingPoints,
    n.linkedManualEntryId,
  );

  static bool _chapterSnapshotEquals(
    CourseChapterSnapshot a,
    CourseChapterSnapshot b,
  ) =>
      a.courseId == b.courseId &&
      a.clazzId == b.clazzId &&
      a.courseName == b.courseName &&
      a.completedPoints == b.completedPoints &&
      a.totalPoints == b.totalPoints &&
      a.progressTrusted == b.progressTrusted &&
      a.lastSyncedAt.toUtc() == b.lastSyncedAt.toUtc() &&
      _listEqualsBy(a.nodes, b.nodes, _chapterNodeEquals);

  static int _chapterSnapshotHash(CourseChapterSnapshot s) => Object.hash(
    s.courseId,
    s.clazzId,
    s.courseName,
    s.completedPoints,
    s.totalPoints,
    s.progressTrusted,
    s.lastSyncedAt.toUtc(),
    Object.hashAll(s.nodes.map(_chapterNodeHash)),
  );

  static bool _chapterCatalogEquals(
    CourseChapterCatalog a,
    CourseChapterCatalog b,
  ) {
    if (a.byCourse.length != b.byCourse.length) return false;
    for (final entry in a.byCourse.entries) {
      final other = b.byCourse[entry.key];
      if (other == null || !_chapterSnapshotEquals(entry.value, other)) {
        return false;
      }
    }
    return true;
  }

  static int _chapterCatalogHash(CourseChapterCatalog c) =>
      Object.hashAllUnordered(
        c.byCourse.entries.map(
          (e) => Object.hash(e.key, _chapterSnapshotHash(e.value)),
        ),
      );

  static bool workspaceEquals(PersonalWorkspace a, PersonalWorkspace b) =>
      _workspaceEquals(a, b);

  static int workspaceHash(PersonalWorkspace ws) => _workspaceHash(ws);

  static bool notebookEquals(StudyNotebook a, StudyNotebook b) =>
      _notebookEquals(a, b);

  static int notebookHash(StudyNotebook nb) => _notebookHash(nb);

  static bool noticesEquals(
    CourseNoticeCollection a,
    CourseNoticeCollection b,
  ) => _listEqualsBy(a.items, b.items, _noticeEquals);

  static int noticesHash(CourseNoticeCollection c) =>
      Object.hashAll(c.items.map(_noticeHash));

  static bool chapterCatalogEquals(
    CourseChapterCatalog a,
    CourseChapterCatalog b,
  ) => _chapterCatalogEquals(a, b);

  static int chapterCatalogHash(CourseChapterCatalog c) =>
      _chapterCatalogHash(c);

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is PersonalStateView &&
          _workspaceEquals(other.personal, personal) &&
          _notebookEquals(other.notebook, notebook) &&
          other.homeFilters == homeFilters &&
          _listEqualsBy(
            other.courseNotices.items,
            courseNotices.items,
            _noticeEquals,
          ) &&
          _chapterCatalogEquals(other.courseChapters, courseChapters) &&
          setEquals(
            other.acknowledgedDeadlineChangeIds,
            acknowledgedDeadlineChangeIds,
          ) &&
          setEquals(other.unfollowedCourseKeys, unfollowedCourseKeys) &&
          other.pinnedAssignments == pinnedAssignments &&
          other.pinsNeedSave == pinsNeedSave &&
          other.courseworkState == courseworkState &&
          other.courseTermPreferences == courseTermPreferences &&
          other.error == error &&
          other.pinSaveError == pinSaveError;

  @override
  int get hashCode => Object.hashAll(<Object?>[
    _workspaceHash(personal),
    _notebookHash(notebook),
    homeFilters,
    Object.hashAll(courseNotices.items.map(_noticeHash)),
    _chapterCatalogHash(courseChapters),
    Object.hashAllUnordered(acknowledgedDeadlineChangeIds),
    Object.hashAllUnordered(unfollowedCourseKeys),
    pinnedAssignments,
    pinsNeedSave,
    courseworkState,
    courseTermPreferences,
    error,
    pinSaveError,
  ]);
}

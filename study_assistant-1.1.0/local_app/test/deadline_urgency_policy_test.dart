import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:study_assistant_mobile/src/app/app_shell.dart';
import 'package:study_assistant_mobile/src/app/journal.dart';
import 'package:study_assistant_mobile/src/features/assignment_list_screen.dart';
import 'package:study_assistant_mobile/src/features/calendar_screen.dart';
import 'package:study_assistant_mobile/src/features/widgets/assignment_card.dart';
import 'package:study_assistant_mobile/src/features/widgets/journal_bookmark_ribbon.dart';
import 'package:study_assistant_mobile/src/features/widgets/journal_grouped_card.dart';
import 'package:study_assistant_mobile/src/features/widgets/journal_sliver_grouped_card.dart';
import 'package:study_assistant_mobile/src/features/widgets/manual_home_card.dart';
import 'package:journal_core/journal_core.dart';
import 'package:study_assistant_mobile/src/services/assignment_store.dart';
import 'package:study_assistant_mobile/src/services/campus_store.dart';
import 'package:study_assistant_mobile/src/services/local_notification_service.dart';
import 'package:study_assistant_mobile/src/services/secure_session_store.dart';
import 'package:study_assistant_mobile/src/services/widget_snapshot_service.dart';
import 'package:timezone/data/latest.dart' as timezone_data;
import 'package:timezone/timezone.dart' as tz;

class _Notifications extends LocalNotificationService {
  @override
  Future<void> cancelPrivateSchedules() async {}

  @override
  Future<void> rescheduleAssignments(
    List<Assignment> assignments, {
    List<int>? offsetsMinutes,
  }) async {}

  @override
  Future<void> rescheduleManual(List<ManualEntry> items) async {}

  @override
  Future<void> rescheduleSummary(
    List<Assignment> assignments,
    PersonalWorkspace personal,
    DateTime? lastSync,
  ) async {}
}

class _Snapshot extends WidgetSnapshotService {
  @override
  Future<void> saveAssignments(List<Assignment> assignments) async {}
}

class _MemorySessionStore extends SecureSessionStore {
  @override
  Future<String?> readChaoxingAccount() async => 'student-urgency';

  @override
  Future<String?> readChaoxingPassword() async => 'secret';

  @override
  Future<String?> readChaoxingDisplayName() async => '测试同学';

  @override
  Future<String?> readChaoxingAvatarUrl() async => null;
}

class _TestStore extends AssignmentStore {
  _TestStore({super.clock})
    : super(
        sessionStore: _MemorySessionStore(),
        notificationService: _Notifications(),
        widgetSnapshotService: _Snapshot(),
      );

  @override
  Future<bool> saveHomeFilters(HomeFilters next, int expectedEpoch) async {
    homeFilters = next;
    notifyListeners();
    return true;
  }

  void notify() => notifyListeners();
}

class _TestCampusStore extends CampusStore {
  _TestCampusStore(this.events);

  @override
  final List<CampusEntry> events;
}

Assignment _work(
  String id, {
  String course = '高等数学',
  String title = '作业',
  DateTime? due,
  bool trusted = true,
  bool readFailed = false,
  String status = 'pending',
  required DateTime syncedAt,
}) => Assignment(
  id: 'cx:work:1:2:$id',
  courseName: course,
  title: title,
  deadlineAt: due,
  deadlineTrusted: trusted,
  deadlineReadFailed: readFailed,
  requirementsText: '',
  status: status,
  lastSyncedAt: syncedAt,
);

Assignment _exam(
  String id, {
  String course = '大学物理',
  String title = '期末考试',
  required DateTime? startAt,
  required DateTime? endAt,
  bool startTrusted = true,
  bool endTrusted = true,
  String lifecycle = 'scheduled',
  String status = 'pending',
  required DateTime syncedAt,
}) => Assignment(
  id: 'cx:exam:1:2:$id',
  courseName: course,
  title: title,
  deadlineAt: null,
  requirementsText: '',
  status: status,
  lastSyncedAt: syncedAt,
  source: AssignmentSource.exam,
  submitUrl: 'https://mooc1.chaoxing.com/exam/test',
  exam: ExamInfo(
    examId: id,
    courseId: '1',
    clazzId: '2',
    startAt: startAt,
    endAt: endAt,
    startTrusted: startTrusted,
    endTrusted: endTrusted,
    lifecycle: lifecycle,
  ),
);

ManualEntry _manual(
  String id, {
  String title = '待办',
  String kind = ManualEntry.kindTodo,
  DateTime? at,
  bool done = false,
}) => ManualEntry(
  id: id,
  title: title,
  kind: kind,
  course: '自习',
  at: at,
  done: done,
);

Color? _barColor(WidgetTester tester, Key key) {
  final box = tester.widget<DecoratedBox>(find.byKey(key));
  final decoration = box.decoration as BoxDecoration;
  return decoration.color;
}

Color? _barColorInside(WidgetTester tester, Key wrapperKey, Key barKey) {
  final box = tester.widget<DecoratedBox>(
    find.descendant(of: find.byKey(wrapperKey), matching: find.byKey(barKey)),
  );
  final decoration = box.decoration as BoxDecoration;
  return decoration.color;
}

void main() {
  setUpAll(() {
    timezone_data.initializeTimeZones();
    return initializeDateFormatting('zh_CN');
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('DeadlineUrgencyPolicy.tierFor', () {
    test('classifies 0..3 days, 4..14 days, >14 days and exclusions', () {
      // Beijing 2026-11-29 10:00
      final now = DateTime.utc(2026, 11, 29, 2, 0);

      expect(
        DeadlineUrgencyPolicy.tierFor(
          deadlineAt: now.add(const Duration(hours: 4)),
          now: now,
          isCompleted: false,
          isTrusted: true,
        ),
        DeadlineUrgencyTier.withinThreeDays,
      );
      // Day diff = 3 (Beijing 2026-12-02 23:59)
      expect(
        DeadlineUrgencyPolicy.tierFor(
          deadlineAt: DateTime.utc(2026, 12, 2, 15, 59),
          now: now,
          isCompleted: false,
          isTrusted: true,
        ),
        DeadlineUrgencyTier.withinThreeDays,
      );
      // Day diff = 4 (Beijing 2026-12-03 00:01)
      expect(
        DeadlineUrgencyPolicy.tierFor(
          deadlineAt: DateTime.utc(2026, 12, 2, 16, 1),
          now: now,
          isCompleted: false,
          isTrusted: true,
        ),
        DeadlineUrgencyTier.withinTwoWeeks,
      );
      // Day diff = 14 (Beijing 2026-12-13 23:59)
      expect(
        DeadlineUrgencyPolicy.tierFor(
          deadlineAt: DateTime.utc(2026, 12, 13, 15, 59),
          now: now,
          isCompleted: false,
          isTrusted: true,
        ),
        DeadlineUrgencyTier.withinTwoWeeks,
      );
      // Day diff = 15 (Beijing 2026-12-14 00:01)
      expect(
        DeadlineUrgencyPolicy.tierFor(
          deadlineAt: DateTime.utc(2026, 12, 13, 16, 1),
          now: now,
          isCompleted: false,
          isTrusted: true,
        ),
        DeadlineUrgencyTier.none,
      );

      // Exclusions: completed, untrusted, null, overdue / past
      expect(
        DeadlineUrgencyPolicy.tierFor(
          deadlineAt: now.add(const Duration(hours: 2)),
          now: now,
          isCompleted: true,
          isTrusted: true,
        ),
        DeadlineUrgencyTier.none,
      );
      expect(
        DeadlineUrgencyPolicy.tierFor(
          deadlineAt: now.add(const Duration(hours: 2)),
          now: now,
          isCompleted: false,
          isTrusted: false,
        ),
        DeadlineUrgencyTier.none,
      );
      expect(
        DeadlineUrgencyPolicy.tierFor(
          deadlineAt: null,
          now: now,
          isCompleted: false,
          isTrusted: true,
        ),
        DeadlineUrgencyTier.none,
      );
      expect(
        DeadlineUrgencyPolicy.tierFor(
          deadlineAt: now.subtract(const Duration(minutes: 1)),
          now: now,
          isCompleted: false,
          isTrusted: true,
        ),
        DeadlineUrgencyTier.none,
      );
      expect(
        DeadlineUrgencyPolicy.tierFor(
          deadlineAt: now.add(const Duration(hours: 2)),
          now: now,
          isCompleted: false,
          isTrusted: true,
          isOverdue: true,
        ),
        DeadlineUrgencyTier.none,
      );
    });
  });

  group('DeadlineUrgencyPolicy morning critical [00:00, 10:00)', () {
    test('detects [00:00, 10:00) across timezones including DST', () {
      for (final zoneId in ['UTC', 'Asia/Shanghai', 'America/Los_Angeles']) {
        final loc = tz.getLocation(zoneId);
        for (final (y, m, d) in [(2026, 3, 8), (2026, 11, 1)]) {
          expect(
            DeadlineUrgencyPolicy.isMorningCritical(
              tz.TZDateTime(loc, y, m, d, 0, 0),
              location: loc,
            ),
            isTrue,
            reason: '$zoneId $y-$m-$d 00:00',
          );
          expect(
            DeadlineUrgencyPolicy.isMorningCritical(
              tz.TZDateTime(loc, y, m, d, 9, 59),
              location: loc,
            ),
            isTrue,
            reason: '$zoneId $y-$m-$d 09:59',
          );
          expect(
            DeadlineUrgencyPolicy.isMorningCritical(
              tz.TZDateTime(loc, y, m, d, 10, 0),
              location: loc,
            ),
            isFalse,
            reason: '$zoneId $y-$m-$d 10:00',
          );
          expect(
            DeadlineUrgencyPolicy.isMorningCritical(
              tz.TZDateTime(loc, y, m, d, 23, 30),
              location: loc,
            ),
            isFalse,
            reason: '$zoneId $y-$m-$d 23:30',
          );
        }
      }
    });

    test('computes 22:30 previous evening only for coursework deadlines', () {
      final loc = tz.getLocation('Asia/Shanghai');
      final now = tz.TZDateTime(loc, 2026, 11, 20, 18, 0);
      final due0830 = tz.TZDateTime(loc, 2026, 11, 21, 8, 30);
      final due1000 = tz.TZDateTime(loc, 2026, 11, 21, 10, 0);

      expect(
        DeadlineUrgencyPolicy.morningCriticalWarningAt(
          deadlineAt: due0830,
          now: now,
          eventKind: 'deadline',
          location: loc,
        ),
        tz.TZDateTime(loc, 2026, 11, 20, 22, 30),
      );
      expect(
        DeadlineUrgencyPolicy.morningCriticalWarningAt(
          deadlineAt: due0830,
          now: now,
          eventKind: 'examStart',
          location: loc,
        ),
        isNull,
      );
      expect(
        DeadlineUrgencyPolicy.morningCriticalWarningAt(
          deadlineAt: due1000,
          now: now,
          eventKind: 'deadline',
          location: loc,
        ),
        isNull,
      );
      expect(
        DeadlineUrgencyPolicy.morningCriticalWarningAt(
          deadlineAt: due0830,
          now: tz.TZDateTime(loc, 2026, 11, 20, 22, 30),
          eventKind: 'deadline',
          location: loc,
        ),
        isNull,
      );
      expect(
        DeadlineUrgencyPolicy.isPreNightMorningCriticalActive(
          deadlineAt: due0830,
          now: tz.TZDateTime(loc, 2026, 11, 20, 22, 30),
          eventKind: 'deadline',
          location: loc,
        ),
        isTrue,
      );
      expect(
        DeadlineUrgencyPolicy.formatMorningCriticalWarning(
          due0830,
          location: loc,
        ),
        '明早 08:30 截止',
      );
      expect(
        DeadlineUrgencyPolicy.formatMorningCriticalWarning(
          tz.TZDateTime(loc, 2026, 11, 21, 0, 0),
          location: loc,
        ),
        '明早 00:00 截止',
      );
    });
  });

  group('Left urgency bars on AssignmentCard and ManualHomeCard', () {
    for (final theme in [StudyAssistantTheme.light, StudyAssistantTheme.dark]) {
      final palette = theme.brightness == Brightness.dark
          ? JournalPalette.dark
          : JournalPalette.light;
      final label = theme.brightness.name;

      testWidgets('AssignmentCard paints graded left bar in $label', (
        tester,
      ) async {
        final now = DateTime.utc(2026, 11, 29, 2, 0);
        final wSoon = _work(
          'soon',
          title: '3天内作业',
          due: now.add(const Duration(days: 2)),
          syncedAt: now,
        );
        final wUpcoming = _work(
          'upcoming',
          title: '两周内作业',
          due: now.add(const Duration(days: 7)),
          syncedAt: now,
        );
        final wFar = _work(
          'far',
          title: '远期作业',
          due: now.add(const Duration(days: 20)),
          syncedAt: now,
        );
        final wOverdue = _work(
          'overdue',
          title: '逾期作业',
          due: now.subtract(const Duration(hours: 2)),
          syncedAt: now,
        );
        final wNoDue = _work('nodue', title: '无截止作业', due: null, syncedAt: now);
        final wUntrusted = _work(
          'untrusted',
          title: '待确认作业',
          due: now.add(const Duration(days: 1)),
          trusted: false,
          syncedAt: now,
        );
        final wLocalDone = _work(
          'localdone',
          title: '本地已完成作业',
          due: now.add(const Duration(days: 1)),
          syncedAt: now,
        );
        final eSoon = _exam(
          'examsoon',
          startAt: now.add(const Duration(days: 1)),
          endAt: now.add(const Duration(days: 1, hours: 2)),
          syncedAt: now,
        );
        final eUnconfirmed = _exam(
          'examunconfirmed',
          startAt: null,
          endAt: null,
          startTrusted: false,
          endTrusted: false,
          lifecycle: 'unknown',
          status: 'unknown',
          syncedAt: now,
        );
        final eScheduledUntrusted = _exam(
          'examscheduleduntrusted',
          startAt: null,
          endAt: null,
          startTrusted: false,
          endTrusted: false,
          lifecycle: 'scheduled',
          status: 'pending',
          syncedAt: now,
        );
        final eSubmitted = _exam(
          'examsubmitted',
          startAt: now.add(const Duration(days: 1)),
          endAt: now.add(const Duration(days: 1, hours: 2)),
          status: 'submitted',
          syncedAt: now,
        );
        final eEndedLifecycle = _exam(
          'examended',
          startAt: now.subtract(const Duration(days: 1)),
          endAt: now.subtract(const Duration(hours: 22)),
          lifecycle: 'ended',
          status: 'pending',
          syncedAt: now,
        );
        final eEndedTime = _exam(
          'examendedtime',
          startAt: now.subtract(const Duration(hours: 4)),
          endAt: now.subtract(const Duration(hours: 1)),
          endTrusted: true,
          lifecycle: 'inProgress',
          status: 'pending',
          syncedAt: now,
        );
        final eCancelled = _exam(
          'examcancel',
          startAt: now.add(const Duration(days: 1)),
          endAt: now.add(const Duration(days: 1, hours: 2)),
          lifecycle: 'cancelled',
          syncedAt: now,
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: theme,
            home: Scaffold(
              body: SingleChildScrollView(
                child: Column(
                  children: [
                    KeyedSubtree(
                      key: const ValueKey('wrap-nonpinned-soon'),
                      child: AssignmentCard(
                        assignment: wSoon,
                        now: now,
                        homeTimelineBar: true,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 14,
                        ),
                        onTap: () {},
                      ),
                    ),
                    KeyedSubtree(
                      key: const ValueKey('wrap-pinned-soon'),
                      child: AssignmentCard(
                        assignment: wSoon,
                        now: now,
                        homeTimelineBar: true,
                        inPinnedSection: true,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 14,
                        ),
                        onTap: () {},
                      ),
                    ),
                    AssignmentCard(
                      assignment: wUpcoming,
                      now: now,
                      homeTimelineBar: true,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 14,
                      ),
                      onTap: () {},
                    ),
                    AssignmentCard(
                      assignment: wFar,
                      now: now,
                      homeTimelineBar: true,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 14,
                      ),
                      onTap: () {},
                    ),
                    KeyedSubtree(
                      key: const ValueKey('wrap-nonpinned-overdue'),
                      child: AssignmentCard(
                        assignment: wOverdue,
                        now: now,
                        homeTimelineBar: true,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 14,
                        ),
                        onTap: () {},
                      ),
                    ),
                    KeyedSubtree(
                      key: const ValueKey('wrap-pinned-overdue'),
                      child: AssignmentCard(
                        assignment: wOverdue,
                        now: now,
                        homeTimelineBar: true,
                        inPinnedSection: true,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 14,
                        ),
                        onTap: () {},
                      ),
                    ),
                    AssignmentCard(
                      assignment: wNoDue,
                      now: now,
                      homeTimelineBar: true,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 14,
                      ),
                      onTap: () {},
                    ),
                    AssignmentCard(
                      assignment: wUntrusted,
                      now: now,
                      homeTimelineBar: true,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 14,
                      ),
                      onTap: () {},
                    ),
                    AssignmentCard(
                      assignment: wLocalDone,
                      now: now,
                      homeTimelineBar: true,
                      courseworkEntry: const LocalCourseworkEntry(
                        locallyCompleted: true,
                      ),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 14,
                      ),
                      onTap: () {},
                    ),
                    AssignmentCard(
                      assignment: eSoon,
                      now: now,
                      homeTimelineBar: true,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 14,
                      ),
                      onTap: () {},
                    ),
                    AssignmentCard(
                      assignment: eUnconfirmed,
                      now: now,
                      homeTimelineBar: true,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 14,
                      ),
                      onTap: () {},
                    ),
                    AssignmentCard(
                      assignment: eScheduledUntrusted,
                      now: now,
                      homeTimelineBar: true,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 14,
                      ),
                      onTap: () {},
                    ),
                    AssignmentCard(
                      assignment: eSubmitted,
                      now: now,
                      homeTimelineBar: true,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 14,
                      ),
                      onTap: () {},
                    ),
                    AssignmentCard(
                      assignment: eEndedLifecycle,
                      now: now,
                      homeTimelineBar: true,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 14,
                      ),
                      onTap: () {},
                    ),
                    AssignmentCard(
                      assignment: eEndedTime,
                      now: now,
                      homeTimelineBar: true,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 14,
                      ),
                      onTap: () {},
                    ),
                    AssignmentCard(
                      assignment: eCancelled,
                      now: now,
                      homeTimelineBar: true,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 14,
                      ),
                      onTap: () {},
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
        expect(tester.takeException(), isNull);

        // Non-pinned vs pinned 3-day item must never be interchangeable.
        const soonBarKey = ValueKey('assignment-urgency-bar-cx:work:1:2:soon');
        expect(
          _barColorInside(
            tester,
            const ValueKey('wrap-nonpinned-soon'),
            soonBarKey,
          ),
          palette.urgencySoonBar,
        );
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('wrap-pinned-soon')),
            matching: find.byKey(soonBarKey),
          ),
          findsNothing,
        );
        expect(tester.getSize(find.byKey(soonBarKey).first).width, 3.0);

        expect(
          _barColor(
            tester,
            const ValueKey('assignment-urgency-bar-cx:work:1:2:upcoming'),
          ),
          palette.urgencyUpcomingBar,
        );
        expect(
          _barColor(
            tester,
            const ValueKey('assignment-urgency-bar-cx:exam:1:2:examsoon'),
          ),
          palette.examOrange,
        );

        for (final hiddenNeutralId in [
          'cx:work:1:2:far',
          'cx:work:1:2:nodue',
          'cx:work:1:2:untrusted',
          'cx:exam:1:2:examunconfirmed',
          'cx:exam:1:2:examscheduleduntrusted',
        ]) {
          expect(
            find.byKey(ValueKey('assignment-urgency-bar-$hiddenNeutralId')),
            findsNothing,
            reason: hiddenNeutralId,
          );
        }
        const overdueBarKey = ValueKey(
          'assignment-urgency-bar-cx:work:1:2:overdue',
        );
        expect(
          _barColorInside(
            tester,
            const ValueKey('wrap-nonpinned-overdue'),
            overdueBarKey,
          ),
          palette.overdueBar,
        );
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('wrap-pinned-overdue')),
            matching: find.byKey(overdueBarKey),
          ),
          findsNothing,
        );
        for (final hiddenId in [
          'cx:work:1:2:localdone',
          'cx:exam:1:2:examsubmitted',
          'cx:exam:1:2:examended',
          'cx:exam:1:2:examendedtime',
          'cx:exam:1:2:examcancel',
        ]) {
          expect(
            find.byKey(ValueKey('assignment-urgency-bar-$hiddenId')),
            findsNothing,
            reason: hiddenId,
          );
        }
      });

      testWidgets(
        'AssignmentCard defaults to 1.97.0 bar mapping when homeTimelineBar is false in $label',
        (tester) async {
          final now = DateTime.utc(2026, 11, 29, 2, 0);
          final wSoon = _work(
            'soon-default',
            due: now.add(const Duration(days: 2)),
            syncedAt: now,
          );
          final wUpcoming = _work(
            'upcoming-default',
            due: now.add(const Duration(days: 7)),
            syncedAt: now,
          );
          final wFar = _work(
            'far-default',
            due: now.add(const Duration(days: 20)),
            syncedAt: now,
          );
          final wOverdue = _work(
            'overdue-default',
            due: now.subtract(const Duration(hours: 2)),
            syncedAt: now,
          );
          final wNoDue = _work('nodue-default', due: null, syncedAt: now);
          final wUntrusted = _work(
            'untrusted-default',
            due: now.add(const Duration(days: 1)),
            trusted: false,
            syncedAt: now,
          );
          final eSoon = _exam(
            'examsoon-default',
            startAt: now.add(const Duration(days: 1)),
            endAt: now.add(const Duration(days: 1, hours: 2)),
            syncedAt: now,
          );
          final eUnconfirmed = _exam(
            'examunconfirmed-default',
            startAt: null,
            endAt: null,
            startTrusted: false,
            endTrusted: false,
            lifecycle: 'unknown',
            status: 'unknown',
            syncedAt: now,
          );
          final eEnded = _exam(
            'examended-default',
            startAt: now.subtract(const Duration(days: 1)),
            endAt: now.subtract(const Duration(hours: 22)),
            lifecycle: 'ended',
            syncedAt: now,
          );
          final eCancelled = _exam(
            'examcancel-default',
            startAt: now.add(const Duration(days: 1)),
            endAt: now.add(const Duration(days: 1, hours: 2)),
            lifecycle: 'cancelled',
            syncedAt: now,
          );

          await tester.pumpWidget(
            MaterialApp(
              theme: theme,
              home: Scaffold(
                body: SingleChildScrollView(
                  child: Column(
                    children: [
                      KeyedSubtree(
                        key: const ValueKey('default-nonpinned-soon'),
                        child: AssignmentCard(
                          assignment: wSoon,
                          now: now,
                          onTap: () {},
                        ),
                      ),
                      KeyedSubtree(
                        key: const ValueKey('default-pinned-soon'),
                        child: AssignmentCard(
                          assignment: wSoon,
                          now: now,
                          inPinnedSection: true,
                          onTap: () {},
                        ),
                      ),
                      AssignmentCard(
                        assignment: wUpcoming,
                        now: now,
                        onTap: () {},
                      ),
                      AssignmentCard(assignment: wFar, now: now, onTap: () {}),
                      AssignmentCard(
                        assignment: wOverdue,
                        now: now,
                        onTap: () {},
                      ),
                      AssignmentCard(
                        assignment: wNoDue,
                        now: now,
                        onTap: () {},
                      ),
                      AssignmentCard(
                        assignment: wUntrusted,
                        now: now,
                        onTap: () {},
                      ),
                      AssignmentCard(assignment: eSoon, now: now, onTap: () {}),
                      AssignmentCard(
                        assignment: eUnconfirmed,
                        now: now,
                        onTap: () {},
                      ),
                      AssignmentCard(
                        assignment: eEnded,
                        now: now,
                        onTap: () {},
                      ),
                      AssignmentCard(
                        assignment: eCancelled,
                        now: now,
                        onTap: () {},
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
          expect(tester.takeException(), isNull);

          const soonKey = ValueKey(
            'assignment-urgency-bar-cx:work:1:2:soon-default',
          );
          expect(
            _barColorInside(
              tester,
              const ValueKey('default-nonpinned-soon'),
              soonKey,
            ),
            palette.urgencySoonBar,
          );
          expect(
            find.descendant(
              of: find.byKey(const ValueKey('default-pinned-soon')),
              matching: find.byKey(soonKey),
            ),
            findsNothing,
          );
          expect(
            _barColor(
              tester,
              const ValueKey(
                'assignment-urgency-bar-cx:work:1:2:upcoming-default',
              ),
            ),
            palette.urgencyUpcomingBar,
          );
          expect(
            _barColor(
              tester,
              const ValueKey(
                'assignment-urgency-bar-cx:exam:1:2:examsoon-default',
              ),
            ),
            palette.urgencySoonBar,
          );
          for (final hiddenId in [
            'cx:work:1:2:far-default',
            'cx:work:1:2:overdue-default',
            'cx:work:1:2:nodue-default',
            'cx:work:1:2:untrusted-default',
            'cx:exam:1:2:examunconfirmed-default',
            'cx:exam:1:2:examended-default',
            'cx:exam:1:2:examcancel-default',
          ]) {
            expect(
              find.byKey(ValueKey('assignment-urgency-bar-$hiddenId')),
              findsNothing,
              reason: hiddenId,
            );
          }
        },
      );

      testWidgets('ManualHomeCard paints graded left bar in $label', (
        tester,
      ) async {
        final now = DateTime.utc(2026, 11, 29, 2, 0);
        final mSoon = _manual('m-soon', at: now.add(const Duration(days: 1)));
        final mUpcoming = _manual(
          'm-upcoming',
          at: now.add(const Duration(days: 10)),
        );
        final mFar = _manual('m-far', at: now.add(const Duration(days: 16)));
        final mOverdue = _manual(
          'm-overdue',
          at: now.subtract(const Duration(hours: 3)),
        );
        final mNone = _manual('m-none', at: null);
        final mDone = _manual(
          'm-done',
          at: now.add(const Duration(days: 1)),
          done: true,
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: theme,
            home: Scaffold(
              body: ListView(
                children: [
                  KeyedSubtree(
                    key: const ValueKey('wrap-manual-nonpinned-soon'),
                    child: ManualHomeCard(
                      entry: mSoon,
                      now: now,
                      onTap: () {},
                      onToggleDone: () {},
                    ),
                  ),
                  KeyedSubtree(
                    key: const ValueKey('wrap-manual-pinned-soon'),
                    child: ManualHomeCard(
                      entry: mSoon,
                      now: now,
                      inPinnedSection: true,
                      onTap: () {},
                      onToggleDone: () {},
                    ),
                  ),
                  ManualHomeCard(
                    entry: mUpcoming,
                    now: now,
                    onTap: () {},
                    onToggleDone: () {},
                  ),
                  ManualHomeCard(
                    entry: mFar,
                    now: now,
                    onTap: () {},
                    onToggleDone: () {},
                  ),
                  KeyedSubtree(
                    key: const ValueKey('wrap-manual-nonpinned-overdue'),
                    child: ManualHomeCard(
                      entry: mOverdue,
                      now: now,
                      onTap: () {},
                      onToggleDone: () {},
                    ),
                  ),
                  KeyedSubtree(
                    key: const ValueKey('wrap-manual-pinned-overdue'),
                    child: ManualHomeCard(
                      entry: mOverdue,
                      now: now,
                      inPinnedSection: true,
                      onTap: () {},
                      onToggleDone: () {},
                    ),
                  ),
                  ManualHomeCard(
                    entry: mNone,
                    now: now,
                    onTap: () {},
                    onToggleDone: () {},
                  ),
                  ManualHomeCard(
                    entry: mDone,
                    now: now,
                    onTap: () {},
                    onToggleDone: () {},
                  ),
                ],
              ),
            ),
          ),
        );
        expect(tester.takeException(), isNull);

        const soonManualKey = ValueKey('manual-urgency-bar-m-soon');
        expect(
          _barColorInside(
            tester,
            const ValueKey('wrap-manual-nonpinned-soon'),
            soonManualKey,
          ),
          palette.urgencySoonBar,
        );
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('wrap-manual-pinned-soon')),
            matching: find.byKey(soonManualKey),
          ),
          findsNothing,
        );
        expect(tester.getSize(find.byKey(soonManualKey).first).width, 3.0);
        expect(
          _barColor(tester, const ValueKey('manual-urgency-bar-m-upcoming')),
          palette.todoGreen,
        );
        for (final id in ['m-far', 'm-none']) {
          expect(
            find.byKey(ValueKey('manual-urgency-bar-$id')),
            findsNothing,
            reason: id,
          );
        }
        const overdueManualKey = ValueKey('manual-urgency-bar-m-overdue');
        expect(
          _barColorInside(
            tester,
            const ValueKey('wrap-manual-nonpinned-overdue'),
            overdueManualKey,
          ),
          palette.overdueBar,
        );
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('wrap-manual-pinned-overdue')),
            matching: find.byKey(overdueManualKey),
          ),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('manual-urgency-bar-m-done')),
          findsNothing,
        );
      });
    }

    testWidgets(
      'HomeTimelineList emphasizes only pinned section while course sort colors per item',
      (tester) async {
        final now = DateTime.utc(2026, 11, 29, 2, 0);
        final pinned = _work(
          'pinned',
          course: 'A课',
          title: '置顶任务',
          due: now.add(const Duration(days: 2)),
          syncedAt: now,
        );
        final today = _work(
          'today',
          course: 'B课',
          title: '今天任务',
          due: now.add(const Duration(hours: 5)),
          syncedAt: now,
        );
        final twoWeeks = _work(
          'twoweeks',
          course: 'B课',
          title: '两周内任务',
          due: now.add(const Duration(days: 10)),
          syncedAt: now,
        );
        final far = _work(
          'far',
          course: 'B课',
          title: '远期任务',
          due: now.add(const Duration(days: 20)),
          syncedAt: now,
        );

        FlutterSecureStorage.setMockInitialValues({});
        final store = _TestStore(clock: () => now);
        addTearDown(store.dispose);
        await store.restoreSession();
        await store.repository.mergeAndSave([pinned, today, twoWeeks, far]);
        await store.restoreSession();
        await store.togglePin(pinned);

        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(390, 1400);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);

        await tester.pumpWidget(
          MaterialApp(
            theme: StudyAssistantTheme.light,
            home: Scaffold(
              body: AssignmentListScreen(store: store, clock: () => now),
            ),
          ),
        );
        await tester.pumpAndSettle();

        bool sectionEmphasizedFor(String title) {
          final item = find.text(title);
          final grouped = find.ancestor(
            of: item,
            matching: find.byType(JournalGroupedCard),
          );
          if (grouped.evaluate().isNotEmpty) {
            return tester.widget<JournalGroupedCard>(grouped.first).emphasized;
          }
          final sliver = find.ancestor(
            of: item,
            matching: find.byType(JournalSliverGroupedCard),
          );
          return tester
              .widget<JournalSliverGroupedCard>(sliver.first)
              .emphasized;
        }

        // The group paints one continuous spine instead of painting per row.
        expect(sectionEmphasizedFor('置顶任务'), isTrue);
        final pinnedCard = find
            .ancestor(
              of: find.text('置顶任务'),
              matching: find.byType(JournalSliverGroupedCard),
            )
            .first;
        expect(
          tester.widget<JournalSliverGroupedCard>(pinnedCard).pinnedSpine,
          isTrue,
        );
        expect(
          find.byKey(
            const ValueKey('assignment-urgency-bar-cx:work:1:2:pinned'),
          ),
          findsNothing,
        );

        // Today non-pinned card no longer carries section-level emphasized: true.
        expect(sectionEmphasizedFor('今天任务'), isFalse);
        expect(
          _barColor(
            tester,
            const ValueKey('assignment-urgency-bar-cx:work:1:2:today'),
          ),
          JournalPalette.light.urgencySoonBar,
        );

        // Course sort shares a card for B课 while coloring items individually.
        store.homeFilters = const HomeFilters(
          sortOrder: HomeSortOrder.courseName,
        );
        store.notify();
        await tester.pumpAndSettle();

        expect(sectionEmphasizedFor('今天任务'), isFalse);
        expect(
          _barColor(
            tester,
            const ValueKey('assignment-urgency-bar-cx:work:1:2:today'),
          ),
          JournalPalette.light.urgencySoonBar,
        );
        expect(
          _barColor(
            tester,
            const ValueKey('assignment-urgency-bar-cx:work:1:2:twoweeks'),
          ),
          JournalPalette.light.urgencyUpcomingBar,
        );
        expect(
          find.byKey(const ValueKey('assignment-urgency-bar-cx:work:1:2:far')),
          findsNothing,
        );
      },
    );

    testWidgets('CalendarScreen agenda restores 1.97.0 urgency bar mapping', (
      tester,
    ) async {
      // Beijing 2026-11-29 10:00
      final now = DateTime.utc(2026, 11, 29, 2, 0);
      final wSoon = _work(
        'cal-soon',
        title: '日历3天内',
        due: now.add(const Duration(hours: 4)), // Beijing 2026-11-29 14:00
        syncedAt: now,
      );
      final wOverdue = _work(
        'cal-overdue',
        title: '日历已逾期',
        due: now.subtract(const Duration(hours: 2)), // Beijing 2026-11-29 08:00
        syncedAt: now,
      );
      final wUpcoming = _work(
        'cal-upcoming',
        title: '日历两周内',
        due: now.add(const Duration(days: 7)), // Beijing 2026-12-06 10:00
        syncedAt: now,
      );
      final wFar = _work(
        'cal-far',
        title: '日历远期',
        due: now.add(const Duration(days: 20)), // Beijing 2026-12-19 10:00
        syncedAt: now,
      );

      FlutterSecureStorage.setMockInitialValues({});
      final store = _TestStore(clock: () => now);
      addTearDown(store.dispose);
      await store.restoreSession();
      await store.repository.mergeAndSave([wSoon, wOverdue, wUpcoming, wFar]);
      await store.restoreSession();

      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 1200);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        MaterialApp(
          theme: StudyAssistantTheme.light,
          home: Scaffold(
            body: CalendarScreen(store: store, clock: () => now),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Today (2026-11-29): 3-day item gets urgencySoonBar; overdue has no bar.
      expect(
        _barColor(
          tester,
          const ValueKey('assignment-urgency-bar-cx:work:1:2:cal-soon'),
        ),
        JournalPalette.light.urgencySoonBar,
      );
      expect(find.text('日历已逾期'), findsOneWidget);
      expect(
        find.byKey(
          const ValueKey('assignment-urgency-bar-cx:work:1:2:cal-overdue'),
        ),
        findsNothing,
      );

      // Switch to 2026-12-06 (+7 days): 2-week item gets urgencyUpcomingBar.
      await tester.tap(find.byTooltip('下个月'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('calendar-day-2026-12-6')));
      await tester.pumpAndSettle();
      expect(
        _barColor(
          tester,
          const ValueKey('assignment-urgency-bar-cx:work:1:2:cal-upcoming'),
        ),
        JournalPalette.light.urgencyUpcomingBar,
      );

      // Switch to 2026-12-19 (+20 days): farther item has no bar.
      await tester.tap(find.byKey(const ValueKey('calendar-day-2026-12-19')));
      await tester.pumpAndSettle();
      expect(find.text('日历远期'), findsOneWidget);
      expect(
        find.byKey(
          const ValueKey('assignment-urgency-bar-cx:work:1:2:cal-far'),
        ),
        findsNothing,
      );
    });

    testWidgets(
      'home urgency bar uses inset geometry in standard and compact modes',
      (tester) async {
        final now = DateTime.utc(2026, 11, 29, 2, 0);
        final stdItem = _work(
          'inset-std',
          due: now.add(const Duration(days: 2)),
          syncedAt: now,
        );
        final compactItem = _work(
          'inset-compact',
          due: now.add(const Duration(days: 2)),
          syncedAt: now,
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: StudyAssistantTheme.light,
            home: Scaffold(
              body: ListView(
                children: [
                  KeyedSubtree(
                    key: const ValueKey('card-std'),
                    child: AssignmentCard(
                      assignment: stdItem,
                      now: now,
                      homeTimelineBar: true,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 14,
                      ),
                      onTap: () {},
                    ),
                  ),
                  KeyedSubtree(
                    key: const ValueKey('card-compact'),
                    child: AssignmentCard(
                      assignment: compactItem,
                      now: now,
                      compact: true,
                      homeTimelineBar: true,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 14,
                      ),
                      onTap: () {},
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pump();

        final stdCardRect = tester.getRect(
          find.byKey(const ValueKey('card-std')),
        );
        final stdBarRect = tester.getRect(
          find.byKey(
            const ValueKey('assignment-urgency-bar-cx:work:1:2:inset-std'),
          ),
        );
        expect(stdBarRect.width, 3.0);
        expect(stdBarRect.left - stdCardRect.left, 2.0);
        expect(stdBarRect.top - stdCardRect.top, 14.0);
        expect(stdCardRect.bottom - stdBarRect.bottom, 14.0);

        final compactCardRect = tester.getRect(
          find.byKey(const ValueKey('card-compact')),
        );
        final compactBarRect = tester.getRect(
          find.byKey(
            const ValueKey('assignment-urgency-bar-cx:work:1:2:inset-compact'),
          ),
        );
        expect(compactBarRect.width, 3.0);
        expect(compactBarRect.left - compactCardRect.left, 2.0);
        expect(compactBarRect.top - compactCardRect.top, 11.0);
        expect(compactCardRect.bottom - compactBarRect.bottom, 11.0);
      },
    );

    testWidgets('campus entries use the same capsule on home and calendar', (
      tester,
    ) async {
      final now = DateTime.utc(2026, 11, 29, 2);
      final campus = _TestCampusStore([
        CampusEntry(
          id: 'campus-exam',
          title: '校园考试',
          startAt: now.add(const Duration(hours: 4)),
          eventKind: CampusEventKind.exam,
        ),
      ]);
      addTearDown(campus.dispose);
      final store = _TestStore(clock: () => now);
      addTearDown(store.dispose);
      FlutterSecureStorage.setMockInitialValues({});
      await store.restoreSession();
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 1400);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);

      for (final page in [
        AssignmentListScreen(
          store: store,
          campusStore: campus,
          clock: () => now,
        ),
        CalendarScreen(store: store, campusStore: campus, clock: () => now),
      ]) {
        await tester.pumpWidget(
          MaterialApp(
            theme: StudyAssistantTheme.light,
            home: Scaffold(body: page),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('校园考试'), findsOneWidget);
        final ribbon = tester.widget<JournalBookmarkRibbon>(
          find.byType(JournalBookmarkRibbon),
        );
        expect(ribbon.color, JournalPalette.light.examOrange);
      }
    });
  });
}

import 'package:flutter_test/flutter_test.dart';
import 'package:journal_core/journal_core.dart';
import 'package:timezone/data/latest.dart' as timezone_data;
import 'package:timezone/timezone.dart' as tz;

void main() {
  setUpAll(() {
    timezone_data.initializeTimeZones();
  });

  group('DeadlineQuietHoursPolicy morning-critical pre-night integration', () {
    test(
      '[00:00, 10:00) coursework emits single deduplicated 22:30 slot across timezones',
      () {
        for (final zoneId in ['UTC', 'Asia/Shanghai', 'America/Los_Angeles']) {
          final loc = tz.getLocation(zoneId);
          // 2026-11-01 LA fall-back DST -> 2026-11-02 morning deadlines
          for (final (hour, minute) in [
            (0, 0),
            (3, 15),
            (7, 30),
            (8, 30),
            (9, 59),
          ]) {
            final deadline = tz.TZDateTime(loc, 2026, 11, 2, hour, minute);
            final now = tz.TZDateTime(loc, 2026, 11, 1, 18, 0);
            final expectedPreNight = tz.TZDateTime(loc, 2026, 11, 1, 22, 30);

            expect(
              DeadlineQuietHoursPolicy.preNightWarningAt(
                deadlineAt: deadline,
                now: now,
                eventKind: 'deadline',
                location: loc,
              ),
              expectedPreNight,
              reason: '$zoneId $hour:$minute',
            );

            final slots = DeadlineQuietHoursPolicy.planDeadlineSlots(
              deadlineAt: deadline,
              now: now,
              offsetsMinutes: const [30],
              source: DeadlineScheduleSource.official,
              eventKind: 'deadline',
              allowUrgentNightBreakthrough: false,
              location: loc,
            );
            final preNightCount = slots
                .where((s) => s.notifyAt.toUtc() == expectedPreNight.toUtc())
                .length;
            expect(preNightCount, 1, reason: '$zoneId $hour:$minute');
          }
        }
      },
    );

    test(
      'deduplicates when user offset lands on exact 22:30 for [00:00, 10:00)',
      () {
        final shanghai = tz.getLocation('Asia/Shanghai');
        final now = tz.TZDateTime(shanghai, 2026, 11, 20, 18, 0);
        // 08:30 minus 600m (10h) = 22:30 previous night
        final due0830 = tz.TZDateTime(shanghai, 2026, 11, 21, 8, 30);
        final slots = DeadlineQuietHoursPolicy.planDeadlineSlots(
          deadlineAt: due0830,
          now: now,
          offsetsMinutes: const [600, 30],
          source: DeadlineScheduleSource.manual,
          eventKind: 'deadline',
          allowUrgentNightBreakthrough: false,
          location: shanghai,
        );
        expect(slots.map((s) => s.notifyAt.toUtc()).toList(), [
          tz.TZDateTime(shanghai, 2026, 11, 20, 22, 30).toUtc(),
          tz.TZDateTime(shanghai, 2026, 11, 21, 8, 0).toUtc(),
        ]);
        final detailed = DeadlineQuietHoursPolicy.planDeadlineSlotsDetailed(
          deadlineAt: due0830,
          now: now,
          offsetsMinutes: const [600, 30],
          source: DeadlineScheduleSource.manual,
          eventKind: 'deadline',
          allowUrgentNightBreakthrough: false,
          location: shanghai,
        );
        expect(detailed.map((s) => s.isPreNight).toList(), [true, false]);
        expect(detailed.map((s) => s.slotKind).toList(), [
          'offsetAndPreNight',
          'offset',
        ]);

        // 01:00 minus 150m (2.5h) = 22:30 previous night
        final due0100 = tz.TZDateTime(shanghai, 2026, 11, 21, 1, 0);
        final nightSlots = DeadlineQuietHoursPolicy.planDeadlineSlots(
          deadlineAt: due0100,
          now: now,
          offsetsMinutes: const [150, 30],
          source: DeadlineScheduleSource.official,
          eventKind: 'deadline',
          allowUrgentNightBreakthrough: false,
          location: shanghai,
        );
        expect(nightSlots.map((s) => s.notifyAt.toUtc()).toList(), [
          tz.TZDateTime(shanghai, 2026, 11, 20, 22, 30).toUtc(),
        ]);
        final detailedNight =
            DeadlineQuietHoursPolicy.planDeadlineSlotsDetailed(
              deadlineAt: due0100,
              now: now,
              offsetsMinutes: const [150, 30],
              source: DeadlineScheduleSource.official,
              eventKind: 'deadline',
              allowUrgentNightBreakthrough: false,
              location: shanghai,
            );
        expect(detailedNight.map((s) => s.isPreNight).toList(), [true]);
        expect(detailedNight.map((s) => s.slotKind).toList(), [
          'offsetAndPreNight',
        ]);
      },
    );

    test('excludes 10:00 exact and examStart from pre-night warning', () {
      final shanghai = tz.getLocation('Asia/Shanghai');
      final now = tz.TZDateTime(shanghai, 2026, 11, 20, 18, 0);

      expect(
        DeadlineQuietHoursPolicy.preNightWarningAt(
          deadlineAt: tz.TZDateTime(shanghai, 2026, 11, 21, 10, 0),
          now: now,
          eventKind: 'deadline',
          location: shanghai,
        ),
        isNull,
      );
      expect(
        DeadlineQuietHoursPolicy.preNightWarningAt(
          deadlineAt: tz.TZDateTime(shanghai, 2026, 11, 21, 8, 30),
          now: now,
          eventKind: 'examStart',
          location: shanghai,
        ),
        isNull,
      );
    });
  });
}

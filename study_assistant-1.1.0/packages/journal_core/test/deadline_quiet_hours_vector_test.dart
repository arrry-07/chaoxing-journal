import 'dart:convert';
import 'dart:io';

import 'package:journal_core/journal_core.dart';
import 'package:test/test.dart';
import 'package:timezone/data/latest.dart' as timezone_data;
import 'package:timezone/timezone.dart' as tz;

Map<String, Object?> _loadVectorJson(String filename) {
  var dir = Directory.current.absolute;
  for (var i = 0; i < 8; i++) {
    final direct = File('${dir.path}/test_vectors/$filename');
    if (direct.existsSync()) {
      return jsonDecode(direct.readAsStringSync()) as Map<String, Object?>;
    }
    final fromWorkspace = File(
      '${dir.path}/packages/journal_core/test_vectors/$filename',
    );
    if (fromWorkspace.existsSync()) {
      return jsonDecode(fromWorkspace.readAsStringSync())
          as Map<String, Object?>;
    }
    final fromRepo = File(
      '${dir.path}/study_assistant-1.1.0/packages/journal_core/test_vectors/$filename',
    );
    if (fromRepo.existsSync()) {
      return jsonDecode(fromRepo.readAsStringSync()) as Map<String, Object?>;
    }
    final parent = dir.parent;
    if (parent.path == dir.path) break;
    dir = parent;
  }
  throw StateError(
    'Could not locate test_vectors/$filename from ${Directory.current.path}',
  );
}

DateTime _parseLocalWallTime(String raw) {
  final parts = raw.split('T');
  final dateParts = parts[0].split('-').map(int.parse).toList();
  final timeParts = parts[1].split(':').map(int.parse).toList();
  return DateTime(
    dateParts[0],
    dateParts[1],
    dateParts[2],
    timeParts[0],
    timeParts[1],
    timeParts[2],
  );
}

void main() {
  setUpAll(() {
    timezone_data.initializeTimeZones();
  });

  group('Shared cross-language deadline_quiet_hours_vectors.json', () {
    final doc = _loadVectorJson('deadline_quiet_hours_vectors.json');
    final quietWindowCases = (doc['quietWindowCases']! as List<Object?>)
        .cast<Map<String, Object?>>();
    final breakthroughCases = (doc['breakthroughCases']! as List<Object?>)
        .cast<Map<String, Object?>>();
    final preNightCases = (doc['preNightCases']! as List<Object?>)
        .cast<Map<String, Object?>>();
    final slotPlanningCases = (doc['slotPlanningCases']! as List<Object?>)
        .cast<Map<String, Object?>>();

    test('contains at least 30 cross-language quiet-hours vectors', () {
      final total =
          quietWindowCases.length +
          breakthroughCases.length +
          preNightCases.length +
          slotPlanningCases.length;
      expect(total, greaterThanOrEqualTo(30));
    });

    test(
      'quietWindowCases match isQuiet and nextQuietEnd across timezones and DST',
      () {
        for (final vector in quietWindowCases) {
          final id = vector['id']! as String;
          final location = tz.getLocation(vector['zone']! as String);
          final instant = DateTime.parse(
            vector['instantUtc']! as String,
          ).toUtc();
          final expectedQuiet = vector['expectedIsQuiet']! as bool;
          final expectedNextEnd = DateTime.parse(
            vector['expectedNextQuietEndUtc']! as String,
          ).toUtc();

          expect(
            DeadlineQuietHoursPolicy.isQuiet(instant, location: location),
            expectedQuiet,
            reason: '$id: isQuiet',
          );
          expect(
            DeadlineQuietHoursPolicy.nextQuietEnd(
              instant,
              location: location,
            ).toUtc(),
            expectedNextEnd,
            reason: '$id: nextQuietEnd',
          );
        }
      },
    );

    test('breakthroughCases match canBreakThroughQuiet rules', () {
      for (final vector in breakthroughCases) {
        final id = vector['id']! as String;
        final notifyAt = DateTime.parse(
          vector['notifyAtUtc']! as String,
        ).toUtc();
        final deadlineAt = DateTime.parse(
          vector['deadlineAtUtc']! as String,
        ).toUtc();
        final source = DeadlineScheduleSource.fromWire(
          vector['source']! as String,
        );
        final allow = vector['allowUrgentNightBreakthrough']! as bool;
        final expected = vector['expectedCanBreakThrough']! as bool;

        expect(
          DeadlineQuietHoursPolicy.canBreakThroughQuiet(
            notifyAt: notifyAt,
            deadlineAt: deadlineAt,
            source: source,
            allowUrgentNightBreakthrough: allow,
          ),
          expected,
          reason: '$id: canBreakThroughQuiet',
        );
      }
    });

    test(
      'preNightCases match morning-critical and pre-night warning rules',
      () {
        for (final vector in preNightCases) {
          final id = vector['id']! as String;
          final location = tz.getLocation(vector['zone']! as String);
          final deadlineAt = DateTime.parse(
            vector['deadlineAtUtc']! as String,
          ).toUtc();
          final now = DateTime.parse(vector['nowUtc']! as String).toUtc();
          final eventKind = vector['eventKind']! as String;
          final expectedMorningCritical =
              vector['expectedMorningCritical']! as bool;
          final expectedPreNightRaw = vector['expectedPreNightUtc'] as String?;
          final expectedPreNight = expectedPreNightRaw == null
              ? null
              : DateTime.parse(expectedPreNightRaw).toUtc();
          final expectedPreNightActive =
              vector['expectedPreNightActive']! as bool;

          expect(
            DeadlineUrgencyPolicy.isMorningCritical(
              deadlineAt,
              location: location,
            ),
            expectedMorningCritical,
            reason: '$id: isMorningCritical',
          );
          expect(
            DeadlineQuietHoursPolicy.preNightWarningAt(
              deadlineAt: deadlineAt,
              now: now,
              eventKind: eventKind,
              location: location,
            )?.toUtc(),
            expectedPreNight,
            reason: '$id: preNightWarningAt',
          );
          expect(
            DeadlineUrgencyPolicy.isPreNightMorningCriticalActive(
              deadlineAt: deadlineAt,
              now: now,
              eventKind: eventKind,
              location: location,
            ),
            expectedPreNightActive,
            reason: '$id: isPreNightMorningCriticalActive',
          );
        }
      },
    );

    test('slotPlanningCases match planned slots and earliest slot', () {
      for (final vector in slotPlanningCases) {
        final id = vector['id']! as String;
        final location = tz.getLocation(vector['zone']! as String);
        final deadlineAt = DateTime.parse(
          vector['deadlineAtUtc']! as String,
        ).toUtc();
        final now = DateTime.parse(vector['nowUtc']! as String).toUtc();
        final offsets = (vector['offsetsMinutes']! as List<Object?>)
            .map((e) => (e! as num).toInt())
            .toList();
        final source = DeadlineScheduleSource.fromWire(
          vector['source']! as String,
        );
        final eventKind = vector['eventKind']! as String;
        final allow = vector['allowUrgentNightBreakthrough']! as bool;
        final expectedEarliestRaw =
            vector['expectedEarliestSlotUtc'] as String?;
        final expectedEarliest = expectedEarliestRaw == null
            ? null
            : DateTime.parse(expectedEarliestRaw).toUtc();
        final expectedSlots = (vector['expectedSlotsUtc']! as List<Object?>)
            .map((e) => DateTime.parse(e! as String).toUtc())
            .toList();

        final slots = DeadlineQuietHoursPolicy.planDeadlineSlots(
          deadlineAt: deadlineAt,
          now: now,
          offsetsMinutes: offsets,
          source: source,
          eventKind: eventKind,
          allowUrgentNightBreakthrough: allow,
          location: location,
        );
        final actualSlots = slots.map((s) => s.notifyAt.toUtc()).toList();
        expect(actualSlots, expectedSlots, reason: '$id: expectedSlotsUtc');
        expect(
          actualSlots.isEmpty ? null : actualSlots.first,
          expectedEarliest,
          reason: '$id: expectedEarliestSlotUtc',
        );
      }
    });
  });

  group('Shared cross-language daytime_check_window_vectors.json', () {
    final doc = _loadVectorJson('daytime_check_window_vectors.json');
    final normalizationCases =
        (doc['intervalNormalizationCases']! as List<Object?>)
            .cast<Map<String, Object?>>();
    final windowCases = (doc['windowBoundaryCases']! as List<Object?>)
        .cast<Map<String, Object?>>();
    final nextAfterCases = (doc['nextAfterExecutionCases']! as List<Object?>)
        .cast<Map<String, Object?>>();

    test('contains comprehensive daytime window vectors', () {
      final total =
          normalizationCases.length +
          windowCases.length +
          nextAfterCases.length;
      expect(total, greaterThanOrEqualTo(30));
    });

    test('intervalNormalizationCases match DaytimeCheckPolicy', () {
      for (final vector in normalizationCases) {
        final id = vector['id']! as String;
        final input = (vector['inputMinutes']! as num).toInt();
        final expected = (vector['expectedMinutes']! as num).toInt();
        expect(
          DaytimeCheckPolicy.normalizeIntervalMinutes(input),
          expected,
          reason: '$id: normalizeIntervalMinutes',
        );
      }
    });

    test('windowBoundaryCases match isInWindow and nextWindowStart', () {
      for (final vector in windowCases) {
        final id = vector['id']! as String;
        final localNow = _parseLocalWallTime(vector['localTime']! as String);
        final expectedInWindow = vector['expectedInWindow']! as bool;
        final expectedNextStart = _parseLocalWallTime(
          vector['expectedNextWindowStartLocal']! as String,
        );

        expect(
          DaytimeCheckPolicy.isInWindow(localNow),
          expectedInWindow,
          reason: '$id: isInWindow',
        );
        expect(
          DaytimeCheckPolicy.nextWindowStart(localNow),
          expectedNextStart,
          reason: '$id: nextWindowStart',
        );
      }
    });

    test(
      'nextAfterExecutionCases match DaytimeCheckPolicy.nextAfterExecution',
      () {
        for (final vector in nextAfterCases) {
          final id = vector['id']! as String;
          final actualStart = _parseLocalWallTime(
            vector['actualStartLocal']! as String,
          );
          final interval = (vector['intervalMinutes']! as num).toInt();
          final expectedNext = _parseLocalWallTime(
            vector['expectedNextLocal']! as String,
          );

          expect(
            DaytimeCheckPolicy.nextAfterExecution(actualStart, interval),
            expectedNext,
            reason: '$id: nextAfterExecution',
          );
        }
      },
    );
  });
}

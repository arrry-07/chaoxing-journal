import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:journal_core/journal_core.dart';
import 'package:study_assistant_mobile/src/services/app_log_recorder.dart';

void main() {
  final now = DateTime.utc(2026, 11, 29, 12);
  late Directory directory;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('app_log_recorder_test');
    addTearDown(() => directory.delete(recursive: true));
  });

  test(
    'redacts on disk and merges foreground and background by UTC time',
    () async {
      final fg = AppLogRecorder(directory: directory, clock: () => now);
      final bg = AppLogRecorder(
        directory: directory,
        background: true,
        clock: () => now.subtract(const Duration(minutes: 5)),
      );
      final expired = AppLogRecorder(
        directory: directory,
        clock: () => now.subtract(const Duration(hours: 25)),
      );
      await expired.recordWarning(
        tag: 'sync',
        code: 'expired',
        message: 'expired',
      );
      await Future.wait([
        fg.recordError(
          tag: 'sync',
          code: 'failed',
          message: 'UID=synthetic new failure',
          stackTrace: StackTrace.fromString(
            '#0  f (package:study_assistant_mobile/src/sync.dart:10:4)\n'
            '#1  f (C:/private/course.dart:5:2)\n'
            '${List.filled(7, '#2  f (package:flutter/src/framework.dart:22:6)').join('\n')}',
          ),
        ),
        bg.recordWarning(
          tag: 'session',
          code: 'delayed',
          message: 'older warning',
        ),
      ]);
      final fgFile = File('${directory.path}/fg.jsonl');
      final raw = await fgFile.readAsLines();
      final stored = jsonDecode(raw.last) as Map<String, dynamic>;
      expect(stored.keys.toSet(), {
        'tsUtc',
        'level',
        'engine',
        'tag',
        'code',
        'message',
        'frames',
      });
      expect(stored['frames'], hasLength(6));
      expect(raw.last, isNot(contains('private')));
      expect(raw.last, isNot(contains('synthetic')));
      await fgFile.writeAsString('{partial\n', mode: FileMode.append);

      final bundle = await fg.exportRecentBundle(
        now: now,
        syncDiagnosticsJson: '{"syncPhase": "failed"}',
      );
      expect(bundle.text, contains('"syncPhase":"failed"'));
      expect(
        bundle.text.indexOf('new failure'),
        lessThan(bundle.text.indexOf('older warning')),
      );
      expect(bundle.text, isNot(contains('expired')));
      expect(bundle.logCount, 2);
      expect(bundle.byteLength, utf8.encode(bundle.text).length);
      expect(bundle.truncated, isFalse);
    },
  );

  test(
    'rotates bounded files and caps the number and size of exported logs',
    () async {
      final recorder = AppLogRecorder(directory: directory, clock: () => now);
      await Future.wait(
        List.generate(
          320,
          (i) => recorder.recordWarning(
            tag: 'sync',
            code: 'failure',
            message: 'message ${'字' * 200}',
          ),
        ),
      );
      final files = await directory.list().cast<File>().toList();
      expect(
        files.map((file) => file.uri.pathSegments.last),
        unorderedEquals(['fg.jsonl', 'fg.1.jsonl']),
      );
      for (final file in files) {
        expect(await file.length(), lessThanOrEqualTo(128 * 1024));
      }
      final bundle = await recorder.exportRecentBundle(
        now: now,
        syncDiagnosticsJson: '{"syncPhase":"partial"}',
      );
      expect(bundle.text, contains('message'));
      expect(bundle.text, contains('"syncPhase":"partial"'));
      expect(bundle.logCount, inInclusiveRange(1, 40));
      expect(bundle.text.length, lessThanOrEqualTo(4000));
      expect(bundle.truncated, isTrue);
      expect(PrivacyRedactor.hasSensitiveText(bundle.text), isFalse);
    },
  );

  test(
    'returns an empty bundle when the storage directory is unavailable',
    () async {
      final file = await File('${directory.path}/blocked').create();
      final recorder = AppLogRecorder(directory: Directory(file.path));
      await recorder.recordError(tag: 'app', code: 'error', message: 'warning');
      final bundle = await recorder.exportRecentBundle(now: now);
      expect(bundle.text, isEmpty);
      expect(bundle.logCount, 0);
    },
  );

  test(
    'caps short logs at 40 and exports only the structural sync fields',
    () async {
      final recorder = AppLogRecorder(directory: directory, clock: () => now);
      await Future.wait(
        List.generate(
          41,
          (i) =>
              recorder.recordWarning(tag: 'sync', code: 'retry', message: '$i'),
        ),
      );
      final bundle = await recorder.exportRecentBundle(
        now: now,
        syncDiagnosticsJson: '''
      {
        "syncPhase": "partial",
        "courseName": "超出摘要范围的课程",
        "courseListShape": {"topLevelKeys": ["data", "任意账号标识"]},
        "sources": [{"source": "courseWork", "title": "私人作业标题"}],
        "requestTimings": {"课程列表": {"count": 1}, "任意课程名": {"count": 2}}
      }
      ''',
      );
      expect(bundle.logCount, 40);
      expect(bundle.truncated, isTrue);
      expect(bundle.text, contains('"topLevelKeys":["data"]'));
      expect(bundle.text, contains('"source":"courseWork"'));
      expect(bundle.text, isNot(contains('requestTimings')));
      expect(bundle.text, isNot(contains('超出摘要范围的课程')));
      expect(bundle.text, isNot(contains('任意账号标识')));
      expect(bundle.text, isNot(contains('私人作业标题')));
      expect(bundle.text, isNot(contains('任意课程名')));
    },
  );

  test(
    'full shared probe fixture survives projection and budget trimming',
    () async {
      final raw = await File(
        'test/fixtures/sync_diagnostics_w8.json',
      ).readAsString();
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      final probes = SyncEvidenceProbes.fromJson(decoded['probes']);
      final expected = probes.toJson();
      final recorder = AppLogRecorder(directory: directory, clock: () => now);
      expect(
        PrivacyRedactor.hasSensitiveText(
          jsonEncode(decoded),
          forDiagnostics: true,
        ),
        isFalse,
      );

      final withoutLogs = await recorder.exportRecentBundle(
        syncDiagnosticsJson: raw,
        now: now,
      );
      final complete =
          jsonDecode(withoutLogs.text.split('\n')[1]) as Map<String, dynamic>;
      expect(complete['probes'], expected);
      expect(complete['syncTiming'], decoded['syncTiming']);

      await recorder.recordWarning(
        tag: 'sync',
        code: 'retry',
        message: 'Retry after reconnect',
      );
      final bundle = await recorder.exportRecentBundle(
        syncDiagnosticsJson: raw,
        now: now,
      );
      final jsonLine = bundle.text.split('\n')[1];
      expect(jsonLine.length, lessThanOrEqualTo(2400));
      expect(
        bundle.text.length,
        lessThanOrEqualTo(AppLogRecorder.maxBundleChars),
      );
      expect(bundle.truncated, isTrue);
      expect(bundle.logCount, 1);
      expect(
        PrivacyRedactor.hasSensitiveText(bundle.text, forDiagnostics: true),
        isFalse,
      );
      final clipped = jsonDecode(jsonLine) as Map<String, dynamic>;
      final keptProbes = clipped['probes'] as Map<String, dynamic>;
      expect(keptProbes['verify9010'], expected['verify9010']);
      expect(keptProbes['catalog'], expected['catalog']);
      final timing = clipped['syncTiming'] as Map<String, dynamic>;
      expect(timing.keys, containsAll(['m', 't', 's', 'ml']));
    },
  );

  test(
    'all verification enum values survive projection and Dart redaction',
    () async {
      final fields =
          jsonDecode(
                await File(
                  'test/fixtures/sync_diagnostics_verification_enums.json',
                ).readAsString(),
              )
              as Map<String, dynamic>;
      final fixture =
          jsonDecode(
                await File(
                  'test/fixtures/sync_diagnostics_w8.json',
                ).readAsString(),
              )
              as Map<String, dynamic>;
      final base = (fixture['probes'] as Map)['verify9010'] as Map;
      for (final field in fields.entries) {
        for (final value in field.value as List<dynamic>) {
          final raw = {
            'verify9010': {...base, field.key: value},
          };
          final projected = SyncEvidenceProbes.fromJson(raw).toJson();
          expect(projected, raw, reason: '${field.key}=$value');
          expect(
            PrivacyRedactor.hasSensitiveText(
              jsonEncode({'probes': projected}),
              forDiagnostics: true,
            ),
            isFalse,
            reason: '${field.key}=$value',
          );
        }
      }
    },
  );
}

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:study_assistant_mobile/src/models/sync_report.dart';
import 'package:study_assistant_mobile/src/models/sync_timing_summary.dart';
import 'package:study_assistant_mobile/src/services/privacy_redactor.dart';

void main() {
  test(
      'legacy report and malformed optional timing leave the sync result readable',
      () {
    for (final raw in [
      {'phase': 'success'},
      {
        'phase': 'success',
        'timingSummary': {'trigger': 'unknown'}
      },
    ]) {
      final report = SyncReport.fromJson(raw);
      expect(report.phase, SyncPhase.success);
      expect(report.timingSummary, isNull);
    }
  });

  test(
      'full timing survives report serialization and compact values are bounded',
      () {
    const high = 9999999999;
    final sample = SyncTimingSummary(
      mode: SyncTimingMode.postLoginAll,
      totalElapsedMs: high,
      stagesMs: {for (final stage in SyncTimingStage.values) stage: high},
      milestonesMs: {
        for (final milestone in SyncTimingMilestone.values) milestone: high,
      },
      journalChanged: true,
      v3PreConfirmed: true,
      reusedCourseDir: true,
      reusedClassroomTasks: high,
      httpCount: high,
      httpFailedCount: high,
      isolateCount: high,
      received: SyncByteBucket.atLeast4MiB,
      requests: {
        for (final category in SyncTimingRequest.values)
          category: const SyncRequestTiming(
            count: high,
            elapsedMs: high,
            p95Ms: high,
            parseMs: high,
            failures: high,
            received: SyncByteBucket.atLeast4MiB,
          ),
      },
    );
    final raw = jsonEncode(SyncReport(timingSummary: sample).toJson());
    final restored = SyncReport.fromJson(
      jsonDecode(raw) as Map<String, dynamic>,
    ).timingSummary!;
    expect(restored.toJson(), sample.toJson());

    final compact = restored.toDiagnosticJson();
    final encoded = jsonEncode(compact);
    expect(encoded.length, lessThanOrEqualTo(650));
    expect(compact['m'], 'la');
    expect(compact['t'], 999999);
    expect(compact['s'], hasLength(SyncTimingStage.values.length));
    expect(compact['ml'], hasLength(5));
    expect(compact['rq'], [999999, 999999]);
    expect(compact['top'], hasLength(5));
    expect(SyncTimingSummary.projectDiagnostic(compact), compact);
    expect(PrivacyRedactor.hasSensitiveText(encoded, forDiagnostics: true),
        isFalse);
  });
}

import 'dart:async';
import 'dart:isolate';

import '../models/sync_timing_summary.dart';
import 'sync_evidence_accumulator.dart';

/// Owns one sync's monotonic timings, including nested parser and repository
/// work. The async zone scopes counters to the operation that requested it.
class SyncTimingRecorder {
  SyncTimingRecorder(this.mode);

  static final _zoneKey = Object();
  static final _requestsByLabel = {
    for (final request in SyncTimingRequest.values)
      request.requestKind: request,
    '课程通知': SyncTimingRequest.noticePage,
  };

  static SyncTimingRecorder? get current =>
      Zone.current[_zoneKey] as SyncTimingRecorder?;

  static Future<T> runInIsolate<T>(FutureOr<T> Function() work) {
    final recorder = current;
    if (recorder != null) recorder.isolateCount++;
    return Isolate.run(work);
  }

  SyncTimingMode mode;
  final _watch = Stopwatch()..start();
  final _stages = <SyncTimingStage, int>{};
  final _milestones = <SyncTimingMilestone, int>{};
  final _requests = <SyncTimingRequest, _RequestSample>{};
  final acceptedChanges = SyncEvidenceAccumulator();
  final examReads = ExamReadTiming();
  var reportStarted = false;
  var reusedCourseDir = false;
  var v3PreConfirmed = false;
  var journalChanged = false;
  var reusedClassroomTasks = 0;
  var isolateCount = 0;

  int get elapsedMs => _watch.elapsedMilliseconds;

  T run<T>(T Function() action) =>
      runZoned(action, zoneValues: {_zoneKey: this});

  static Future<T> measure<T>(
      SyncTimingStage stage, Future<T> Function() action) {
    final recorder = current;
    if (recorder == null) return action();
    return recorder._measure(stage, action);
  }

  Future<T> _measure<T>(
      SyncTimingStage stage, Future<T> Function() action) async {
    final start = elapsedMs;
    try {
      return await action();
    } finally {
      recordStage(stage, elapsedMs - start);
    }
  }

  void recordStage(SyncTimingStage stage, int ms) =>
      _stages.update(stage, (prior) => prior + ms, ifAbsent: () => ms);

  void milestone(SyncTimingMilestone milestone) =>
      _milestones.putIfAbsent(milestone, () => elapsedMs);

  _RequestSample _request(String label) => _requests.putIfAbsent(
        _requestsByLabel[label] ?? SyncTimingRequest.other,
        _RequestSample.new,
      );

  void recordHttp(
    String label,
    int ms, {
    required bool failed,
    required int bytes,
  }) {
    final sample = _request(label);
    sample.times.add(ms);
    if (failed) sample.failures++;
    sample.bytes += bytes;
  }

  void recordParse(String label, int ms) {
    _request(label).parseMs += ms;
  }

  SyncTimingSummary settle() {
    milestone(SyncTimingMilestone.syncSettledMs);
    final requests = <SyncTimingRequest, SyncRequestTiming>{};
    var httpCount = 0;
    var httpFailedCount = 0;
    var bytes = 0;
    for (final entry in _requests.entries) {
      final sample = entry.value;
      if (sample.times.isEmpty) continue;
      final summary = sample.summary();
      requests[entry.key] = summary;
      httpCount += summary.count;
      httpFailedCount += summary.failures;
      bytes += sample.bytes;
    }
    return SyncTimingSummary(
      mode: mode,
      totalElapsedMs: _milestones[SyncTimingMilestone.syncSettledMs]!,
      stagesMs: _stages,
      milestonesMs: _milestones,
      requests: requests,
      reusedCourseDir: reusedCourseDir,
      v3PreConfirmed: v3PreConfirmed,
      journalChanged: journalChanged,
      reusedClassroomTasks: reusedClassroomTasks,
      httpCount: httpCount,
      httpFailedCount: httpFailedCount,
      isolateCount: isolateCount,
      received: SyncByteBucket.of(bytes),
    );
  }
}

enum ExamReadSource { phone, pc, account, notice }

enum ExamNoticeStop {
  notRead,
  cursorEnd,
  knownPage,
  pageCap,
  repeatedCursor,
  blocked,
  failed,
  stale
}

/// Per-source elapsed sums. Different sources can overlap in wall time.
class ExamReadTiming {
  final _sources = <ExamReadSource, _ExamReadSample>{};
  ExamNoticeStop noticeStop = ExamNoticeStop.notRead;
  int pcOrderWaitMs = 0;

  bool get hasObservations =>
      _sources.isNotEmpty || noticeStop != ExamNoticeStop.notRead;

  _ExamReadSample _sample(ExamReadSource source) =>
      _sources.putIfAbsent(source, _ExamReadSample.new);

  void page(ExamReadSource source) => _sample(source).pages++;

  void read(ExamReadSource source, int ms) => _sample(source).readMs += ms;

  void queue(ExamReadSource source, int ms) => _sample(source).queueMs += ms;

  Map<String, Object> toJson() => {
        // Each row contains [page attempts, read and parse ms, slot wait ms].
        for (final source in ExamReadSource.values)
          source.name: _sources[source]?.toJson() ?? const [0, 0, 0],
        'pcOrderWaitMs': pcOrderWaitMs,
        'noticeStop': noticeStop.name,
      };
}

class _ExamReadSample {
  int pages = 0;
  int readMs = 0;
  int queueMs = 0;

  List<int> toJson() => [pages, readMs, queueMs];
}

class _RequestSample {
  final times = <int>[];
  var failures = 0;
  var parseMs = 0;
  var bytes = 0;

  SyncRequestTiming summary() {
    final sorted = [...times]..sort();
    return SyncRequestTiming(
      count: sorted.length,
      elapsedMs: sorted.fold(0, (total, ms) => total + ms),
      p95Ms: sorted[(sorted.length * 0.95).ceil() - 1],
      parseMs: parseMs,
      failures: failures,
      received: SyncByteBucket.of(bytes),
    );
  }
}

import 'sync_scope.dart';
import 'sync_timing_summary.dart';

enum SyncPhase { idle, running, success, partial, failed, cancelled }

enum SyncSourcePhase { success, partial, failed, notEnabled }

class SyncSourceResult {
  const SyncSourceResult(
      {required this.source,
      required this.phase,
      this.succeededCourses = 0,
      this.failedCourses = 0,
      this.recordCount = 0,
      this.unconfirmedCount = 0,
      this.detailUnconfirmedCount = 0,
      this.reasonCodes = const []});

  static const nonDegradingReasonCodes = {
    'examPcSupplementUnavailable',
    'accountExamRowSkippedNoId',
    'unfinishedPlanDetected',
  };

  final String source;
  final SyncSourcePhase phase;
  final int succeededCourses,
      failedCourses,
      recordCount,
      unconfirmedCount,
      detailUnconfirmedCount;
  final List<String> reasonCodes;

  bool get isNormalDegradation =>
      failedCourses == 0 &&
      detailUnconfirmedCount == 0 &&
      reasonCodes.isNotEmpty &&
      reasonCodes.every(nonDegradingReasonCodes.contains);

  SyncSourceResult withIdentityConflict() => SyncSourceResult(
      source: source,
      phase: phase == SyncSourcePhase.success ? SyncSourcePhase.partial : phase,
      succeededCourses: succeededCourses,
      failedCourses: failedCourses,
      recordCount: recordCount,
      unconfirmedCount: unconfirmedCount,
      detailUnconfirmedCount: detailUnconfirmedCount,
      reasonCodes: {...reasonCodes, 'identityConflict'}.toList());
  Map<String, dynamic> toJson() => {
        'source': source,
        'phase': phase.name,
        'succeededCourses': succeededCourses,
        'failedCourses': failedCourses,
        'recordCount': recordCount,
        'unconfirmedCount': unconfirmedCount,
        'detailUnconfirmedCount': detailUnconfirmedCount,
        'reasonCodes': reasonCodes
      };
  factory SyncSourceResult.fromJson(Map<String, dynamic> j) {
    final rawPhase = SyncSourcePhase.values.byName(j['phase'] as String);
    final failedCourses = j['failedCourses'] as int? ?? 0;
    final detailUnconfirmedCount = j['detailUnconfirmedCount'] as int? ?? 0;
    final reasonCodes =
        List<String>.from(j['reasonCodes'] as List? ?? const []);
    final normalDegradation = rawPhase == SyncSourcePhase.partial &&
        failedCourses == 0 &&
        detailUnconfirmedCount == 0 &&
        reasonCodes.isNotEmpty &&
        reasonCodes.every(nonDegradingReasonCodes.contains);
    return SyncSourceResult(
        source: j['source'] as String,
        phase: normalDegradation ? SyncSourcePhase.success : rawPhase,
        succeededCourses: j['succeededCourses'] as int? ?? 0,
        failedCourses: failedCourses,
        recordCount: j['recordCount'] as int? ?? 0,
        unconfirmedCount: j['unconfirmedCount'] as int? ?? 0,
        detailUnconfirmedCount: detailUnconfirmedCount,
        reasonCodes: reasonCodes);
  }
}

enum SyncIssueKind {
  network,
  authExpired,
  verificationRequired,
  forbidden,
  notFound,
  rateLimited,
  serverError,
  schemaChanged,
  partial,
  storage,
  notification,
  widget,
  cancelled
}

class SyncIssue {
  const SyncIssue(this.kind, this.message,
      {this.courseKey,
      this.assignmentId,
      this.elapsedMs,
      this.httpStatus,
      this.retryAfter,
      this.retryAfterSeconds,
      this.circuitOpen = false,
      this.stage = 'courses'});
  final SyncIssueKind kind;
  final String message, stage;
  final String? courseKey;
  final String? assignmentId;
  final int? elapsedMs, httpStatus, retryAfterSeconds;

  /// Raw Retry-After header value when the server supplied one.
  final String? retryAfter;
  final bool circuitOpen;

  /// Conservative hint only. The client decides automatic retries from the
  /// status, exception type and retry budget instead of this getter.
  bool get retryable =>
      kind == SyncIssueKind.network || kind == SyncIssueKind.serverError;

  Map<String, dynamic> toJson() => {
        'kind': kind.name,
        'message': message,
        'stage': stage,
        if (courseKey != null) 'courseKey': courseKey,
        if (assignmentId != null) 'assignmentId': assignmentId,
        if (elapsedMs != null) 'elapsedMs': elapsedMs,
        if (httpStatus != null) 'httpStatus': httpStatus,
        if (retryAfter != null) 'retryAfter': retryAfter,
        if (retryAfterSeconds != null) 'retryAfterSeconds': retryAfterSeconds,
        if (circuitOpen) 'circuitOpen': true,
      };
  factory SyncIssue.fromJson(Map<String, dynamic> json) => SyncIssue(
      SyncIssueKind.values.byName(json['kind'] as String),
      json['message'] as String,
      stage: json['stage'] as String? ?? 'courses',
      courseKey: json['courseKey'] as String?,
      assignmentId: json['assignmentId'] as String?,
      elapsedMs: json['elapsedMs'] as int?,
      httpStatus: json['httpStatus'] as int?,
      retryAfter: json['retryAfter'] as String?,
      retryAfterSeconds: json['retryAfterSeconds'] as int?,
      circuitOpen: json['circuitOpen'] as bool? ?? false);
}

/// A structural description of the course directory. Keep the allowlists
/// fixed: even arbitrary JSON keys and MIME subtypes can carry opaque IDs.
class CourseListShape {
  CourseListShape.fromJson(Map<dynamic, dynamic> json)
      : httpStatus = _status(json['httpStatus']),
        contentType = _mimeType(json['contentType']),
        isRedirect = json['isRedirect'] == true,
        payloadType = _payloadTypes.contains(json['payloadType'])
            ? json['payloadType'] as String
            : 'unknown',
        topLevelKeys = List.unmodifiable({
          for (final key in (json['topLevelKeys'] is Iterable
              ? json['topLevelKeys'] as Iterable
              : const []))
            if (key is String && _knownKeys.contains(key)) key,
        }.take(16)),
        rawListLength = _count(json['rawListLength']),
        parsedCount = _count(json['parsedCount']) ?? 0,
        rejectedCount = _count(json['rejectedCount']) ?? 0,
        rejectReasons = Map.unmodifiable({
          if (json['rejectReasons'] case final Map<Object?, Object?> reasons)
            for (final key in _knownReasons)
              if (_count(reasons[key]) case final int count when count > 0)
                key: count,
        });

  static const _knownKeys = {
    'channelList',
    'data',
    'courses',
    'courseList',
    'result',
    'status',
    'success',
    'code',
    'errorCode',
    'msg',
    'message',
    'errorMsg',
    'total',
    'count',
    'page',
    'pageSize',
    'list',
    'rows',
  };
  static const _knownReasons = {
    'invalidRow',
    'idAliasConflict',
    'missingCourseId',
    'missingClazzId',
    'missingCourseName',
  };
  static const _payloadTypes = {
    'map',
    'list',
    'html',
    'text',
    'number',
    'boolean',
    'null',
    'unknown',
  };

  static int? _count(Object? value) =>
      value is int && value >= 0 ? value : null;
  static int? _status(Object? value) =>
      value is int && value >= 100 && value <= 599 ? value : null;

  static String? _mimeType(Object? value) {
    if (value is! String) return null;
    final mediaType = value.split(';').first.trim().toLowerCase();
    return const {
      'application/json',
      'text/html',
      'text/plain',
      'application/xhtml+xml',
      'application/xml',
      'text/xml',
      'application/octet-stream',
    }.contains(mediaType)
        ? mediaType
        : null;
  }

  final int? httpStatus, rawListLength;
  final String? contentType;
  final bool isRedirect;
  final String payloadType;
  final List<String> topLevelKeys;
  final int parsedCount, rejectedCount;
  final Map<String, int> rejectReasons;

  Map<String, dynamic> toJson() => {
        'httpStatus': httpStatus,
        'contentType': contentType,
        'isRedirect': isRedirect,
        'payloadType': payloadType,
        'topLevelKeys': topLevelKeys,
        'rawListLength': rawListLength,
        'parsedCount': parsedCount,
        'rejectedCount': rejectedCount,
        'rejectReasons': rejectReasons,
      };
}

class SyncReport {
  const SyncReport(
      {this.phase = SyncPhase.idle,
      this.attemptedAt,
      this.lastDataSuccessAt,
      this.lastCurrentSuccessAt,
      this.lastFullSuccessAt,
      this.syncScope = AssignmentSyncScope.all,
      this.plannedCourses = 0,
      this.skippedCourses = 0,
      this.skippedEndedCourses = 0,
      this.reusedWorkDetails = 0,
      this.reusedWorkLists = 0,
      this.courseListShape,
      this.timingSummary,
      this.succeededCourses = 0,
      this.failedCourses = 0,
      this.issues = const [],
      this.sourceResults = const []});
  final SyncPhase phase;
  final DateTime? attemptedAt,
      lastDataSuccessAt,
      lastCurrentSuccessAt,
      lastFullSuccessAt;
  final AssignmentSyncScope syncScope;
  final int plannedCourses, skippedCourses, succeededCourses, failedCourses;
  final int skippedEndedCourses;
  final int reusedWorkDetails, reusedWorkLists;
  final CourseListShape? courseListShape;
  final SyncTimingSummary? timingSummary;
  final List<SyncIssue> issues;
  final List<SyncSourceResult> sourceResults;

  int get incompleteExamSourceCount {
    const examSources = {'exam', 'examAccount', 'examNotice'};
    return sourceResults
        .where((source) =>
            examSources.contains(source.source) &&
            !source.isNormalDegradation &&
            const {
              SyncSourcePhase.partial,
              SyncSourcePhase.failed,
            }.contains(source.phase))
        .map((source) => source.source)
        .toSet()
        .length;
  }

  SyncReport copyWith({
    SyncPhase? phase,
    DateTime? attemptedAt,
    DateTime? lastDataSuccessAt,
    DateTime? lastCurrentSuccessAt,
    DateTime? lastFullSuccessAt,
    AssignmentSyncScope? syncScope,
    int? plannedCourses,
    int? skippedCourses,
    int? skippedEndedCourses,
    int? reusedWorkDetails,
    int? reusedWorkLists,
    CourseListShape? courseListShape,
    bool clearCourseListShape = false,
    SyncTimingSummary? timingSummary,
    int? succeededCourses,
    int? failedCourses,
    List<SyncIssue>? issues,
    List<SyncSourceResult>? sourceResults,
  }) =>
      SyncReport(
        phase: phase ?? this.phase,
        attemptedAt: attemptedAt ?? this.attemptedAt,
        lastDataSuccessAt: lastDataSuccessAt ?? this.lastDataSuccessAt,
        lastCurrentSuccessAt: lastCurrentSuccessAt ?? this.lastCurrentSuccessAt,
        lastFullSuccessAt: lastFullSuccessAt ?? this.lastFullSuccessAt,
        syncScope: syncScope ?? this.syncScope,
        plannedCourses: plannedCourses ?? this.plannedCourses,
        skippedCourses: skippedCourses ?? this.skippedCourses,
        skippedEndedCourses: skippedEndedCourses ?? this.skippedEndedCourses,
        reusedWorkDetails: reusedWorkDetails ?? this.reusedWorkDetails,
        reusedWorkLists: reusedWorkLists ?? this.reusedWorkLists,
        courseListShape: clearCourseListShape
            ? null
            : courseListShape ?? this.courseListShape,
        timingSummary: timingSummary ?? this.timingSummary,
        succeededCourses: succeededCourses ?? this.succeededCourses,
        failedCourses: failedCourses ?? this.failedCourses,
        issues: issues ?? this.issues,
        sourceResults: sourceResults ?? this.sourceResults,
      );

  Map<String, dynamic> toJson() => {
        'phase': phase.name,
        'attemptedAt': attemptedAt?.toUtc().toIso8601String(),
        'lastDataSuccessAt': lastDataSuccessAt?.toUtc().toIso8601String(),
        if (lastCurrentSuccessAt != null)
          'lastCurrentSuccessAt':
              lastCurrentSuccessAt!.toUtc().toIso8601String(),
        'lastFullSuccessAt': lastFullSuccessAt?.toUtc().toIso8601String(),
        'syncScope': syncScope.name,
        'plannedCourses': plannedCourses,
        'skippedCourses': skippedCourses,
        'skippedEndedCourses': skippedEndedCourses,
        'reusedWorkDetails': reusedWorkDetails,
        'reusedWorkLists': reusedWorkLists,
        if (courseListShape != null)
          'courseListShape': courseListShape!.toJson(),
        if (timingSummary case final timing?) 'timingSummary': timing.toJson(),
        'succeededCourses': succeededCourses,
        'failedCourses': failedCourses,
        'issues': issues.map((i) => i.toJson()).toList(),
        'sourceResults': sourceResults.map((s) => s.toJson()).toList(),
      };
  static const interruptedSyncMessage = '上次同步未完成，请重新读取作业';

  factory SyncReport.fromJson(Map<String, dynamic> json) {
    final phase = SyncPhase.values.byName(json['phase'] as String);
    final interrupted = phase == SyncPhase.running;
    DateTime? time(String key) =>
        DateTime.tryParse(json[key] as String? ?? '')?.toLocal();
    final sourceResults = (json['sourceResults'] as List? ?? const [])
        .map((s) => SyncSourceResult.fromJson(s as Map<String, dynamic>))
        .toList();
    final issues = interrupted
        ? const [SyncIssue(SyncIssueKind.network, interruptedSyncMessage)]
        : (json['issues'] as List? ?? [])
            .map((i) => SyncIssue.fromJson(i as Map<String, dynamic>))
            .toList();
    final failedCourses = json['failedCourses'] as int? ?? 0;
    final lastDataSuccessAt = time('lastDataSuccessAt');
    final syncScope =
        AssignmentSyncScope.tryParse(json['syncScope'] as String?) ??
            AssignmentSyncScope.all;
    final normalizedSuccess = phase == SyncPhase.partial &&
        failedCourses == 0 &&
        issues.isEmpty &&
        sourceResults.isNotEmpty &&
        sourceResults.every((s) =>
            (s.phase == SyncSourcePhase.success ||
                s.phase == SyncSourcePhase.notEnabled) &&
            s.detailUnconfirmedCount == 0);
    final lastFullSuccessAt = normalizedSuccess
        ? (time('lastFullSuccessAt') ?? lastDataSuccessAt)
        : time('lastFullSuccessAt');
    final lastCurrentSuccessAt =
        time('lastCurrentSuccessAt') ?? lastFullSuccessAt;
    return SyncReport(
        phase: interrupted
            ? SyncPhase.failed
            : normalizedSuccess
                ? SyncPhase.success
                : phase,
        attemptedAt: time('attemptedAt'),
        lastDataSuccessAt: lastDataSuccessAt,
        lastCurrentSuccessAt: lastCurrentSuccessAt,
        lastFullSuccessAt: lastFullSuccessAt,
        syncScope: syncScope,
        plannedCourses: json['plannedCourses'] as int? ?? 0,
        skippedCourses: json['skippedCourses'] as int? ?? 0,
        skippedEndedCourses: json['skippedEndedCourses'] as int? ?? 0,
        reusedWorkDetails: json['reusedWorkDetails'] as int? ?? 0,
        reusedWorkLists: json['reusedWorkLists'] as int? ?? 0,
        courseListShape: json['courseListShape'] is Map
            ? CourseListShape.fromJson(json['courseListShape'] as Map)
            : null,
        timingSummary: SyncTimingSummary.fromJson(json['timingSummary']),
        succeededCourses: json['succeededCourses'] as int? ?? 0,
        failedCourses: failedCourses,
        sourceResults: sourceResults,
        issues: issues);
  }
  String get summary {
    if (phase != SyncPhase.partial) {
      return switch (phase) {
        SyncPhase.running => '正在读取作业…',
        SyncPhase.partial => '',
        SyncPhase.failed => '本次未能读取作业',
        SyncPhase.cancelled => '本次同步已取消',
        SyncPhase.success => '作业记录已更新',
        SyncPhase.idle => '尚未获取作业',
      };
    }
    if (issues.any((issue) =>
        issue.kind == SyncIssueKind.storage && issue.stage == 'persistence')) {
      return '作业数据已保存，但同步状态记录需要处理';
    }
    final hasDetail = sourceResults.any((s) => s.detailUnconfirmedCount > 0);
    bool failed(SyncSourceResult source) =>
        !source.isNormalDegradation &&
        const {SyncSourcePhase.partial, SyncSourcePhase.failed}
            .contains(source.phase);
    final hasExam = incompleteExamSourceCount > 0;
    final hasClassroom = sourceResults
        .any((s) => s.source.startsWith('classroomActivity:') && failed(s));
    final hasCourseNotice =
        sourceResults.any((s) => s.source == 'courseNotice' && failed(s));
    final hasFormal =
        sourceResults.any((s) => s.source == 'courseWork' && failed(s)) ||
            (failedCourses > 0 && !hasClassroom);
    final hasOther = sourceResults.any((s) =>
        failed(s) &&
        s.source != 'courseWork' &&
        !s.source.startsWith('classroomActivity:') &&
        s.source != 'courseNotice' &&
        !const {'exam', 'examAccount', 'examNotice'}.contains(s.source));
    final categories = [
      hasFormal,
      hasDetail,
      hasExam,
      hasClassroom,
      hasCourseNotice,
      hasOther,
    ].where((value) => value).length;
    if (categories == 0 && failedCourses == 0 && issues.isEmpty) {
      return '作业记录已更新';
    }
    if (categories > 1) return '部分课业信息未更新';
    if (hasDetail) return '作业列表已更新，部分截止时间待确认';
    if (hasCourseNotice) return '部分课程通知未更新';
    if (hasExam) return '作业记录已更新，部分考试信息未更新';
    if (hasClassroom) return '作业记录已更新，部分课堂任务未更新';
    return '已更新 $succeededCourses 门课程，$failedCourses 门待重试';
  }
}

class SyncReadException implements Exception {
  const SyncReadException(this.issue, {this.relatedIssues = const []});
  final SyncIssue issue;
  final List<SyncIssue> relatedIssues;
  Iterable<SyncIssue> get allIssues sync* {
    yield issue;
    yield* relatedIssues;
  }

  @override
  String toString() => issue.message;
}

/// A synchronization was explicitly stopped (logout, Worker cancellation or
/// Store disposal). This is never a legitimate empty result and must not
/// advance the full-success time or be retried as a network failure.
class SyncCancelledException implements Exception {
  const SyncCancelledException();
  @override
  String toString() => '本次同步已取消';
}

/// Memory-only timings for one fixed request category. No URL, query, cookie,
/// account, course/work identifier or response body is retained.
class SyncRequestDiagnostics {
  SyncRequestDiagnostics({
    required this.count,
    required this.failures,
    required this.parseFailures,
    required List<int> httpSamples,
    required List<int> parseSamples,
  })  : httpSamples = List.unmodifiable(httpSamples),
        parseSamples = List.unmodifiable(parseSamples);

  final int count, failures, parseFailures;
  final List<int> httpSamples, parseSamples;

  int get averageHttpMs => _average(httpSamples);
  int get p50HttpMs => _percentile(httpSamples, 50);
  int get p95HttpMs => _percentile(httpSamples, 95);
  int get maxHttpMs =>
      httpSamples.isEmpty ? 0 : httpSamples.reduce((a, b) => a > b ? a : b);

  int get parseCount => parseSamples.length;
  int get averageParseMs => _average(parseSamples);
  int get p50ParseMs => _percentile(parseSamples, 50);
  int get p95ParseMs => _percentile(parseSamples, 95);
  int get maxParseMs =>
      parseSamples.isEmpty ? 0 : parseSamples.reduce((a, b) => a > b ? a : b);

  Map<String, dynamic> toJson() => {
        'count': count,
        'failures': failures,
        'parseFailures': parseFailures,
        'averageHttpMs': averageHttpMs,
        'p50HttpMs': p50HttpMs,
        'p95HttpMs': p95HttpMs,
        'maxHttpMs': maxHttpMs,
        'parseCount': parseCount,
        'averageParseMs': averageParseMs,
        'p50ParseMs': p50ParseMs,
        'p95ParseMs': p95ParseMs,
        'maxParseMs': maxParseMs,
      };

  static int _average(List<int> values) => values.isEmpty
      ? 0
      : (values.reduce((a, b) => a + b) / values.length).round();

  static int _percentile(List<int> values, int percentile) {
    if (values.isEmpty) return 0;
    final sorted = List<int>.of(values)..sort();
    final rank = ((percentile / 100) * sorted.length).ceil() - 1;
    return sorted[rank.clamp(0, sorted.length - 1)];
  }
}

class SyncDiagnostics {
  const SyncDiagnostics({
    this.fullSyncElapsedMs,
    this.phaseElapsedMs = const {},
    this.requests = const {},
  });

  final int? fullSyncElapsedMs;
  final Map<String, int> phaseElapsedMs;
  final Map<String, SyncRequestDiagnostics> requests;

  Map<String, dynamic> toJson() => {
        'fullSyncElapsedMs': fullSyncElapsedMs,
        'phaseElapsedMs': phaseElapsedMs,
        'requests': {
          for (final entry in requests.entries) entry.key: entry.value.toJson()
        },
      };
}

class VerificationTargetUnavailable implements Exception {
  const VerificationTargetUnavailable();
}

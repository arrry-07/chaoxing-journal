import 'dart:convert';

// The short codes are the feedback wire format. Keep them stable.
enum SyncTimingMode {
  quickManual('qm'),
  deepManual('dm'),
  allTermsManual('am'),
  targetedManual('tm'),
  postLoginAll('la'),
  postLoginQuick('lq'),
  foregroundDue('fg'),
  daytimeBg('db'),
  notificationBg('nb');

  const SyncTimingMode(this.code);
  final String code;
}

enum SyncTimingStage {
  leaseWait('lw', '同步租约'),
  preflightIo('pi', '同步准备'),
  reauth('ra', '重新登录'),
  fetchTotal('ft', '数据采集'),
  courseList('cl', '课程索引'),
  formalWork('fw', '正式作业'),
  classroomTasks('ct', '课堂任务'),
  examsAndNotices('en', '考试与通知'),
  taskProbe('tp', '任务引擎探测'),
  saveCourses('sc', '保存课程'),
  mergeAndSave('ms', '合并并保存课业'),
  saveSidecars('ss', '保存通知和缓存'),
  reloadJournal('rj', '重新读取本机记录'),
  remindersNative('rn', '原生提醒'),
  remindersPlugin('rp', '插件提醒'),
  widgetAndChanges('wc', '小组件与作业变化');

  const SyncTimingStage(this.code, this.label);
  final String code;
  final String label;
}

enum SyncTimingMilestone {
  loginAuthMs('la', '登录及恢复本机记录'),
  firstBatchVisibleMs('fv', '首批课业可见'),
  examsEnteredMs('ee', '开始读取考试'),
  savingEnteredMs('se', '开始写入本机'),
  syncSettledMs('st', '同步收尾');

  const SyncTimingMilestone(this.code, this.label);
  final String code;
  final String label;
}

enum SyncTimingRequest {
  courseDir('cd', '课程列表'),
  courseEntry('ce', '课程入口'),
  courseNav('cn', '课程导航'),
  workList('wl', '作业列表'),
  workDetail('wd', '作业详情'),
  workStartAnchor('ws', '截止时间佐证'),
  activeList('al', '课堂活动列表'),
  groupTask('gt', '个人分组任务'),
  quizTask('qt', '随堂练习'),
  aiPractice('ai', 'AI实践'),
  examPhone('ep', '课程考试'),
  examPc('ec', '课程考试补充'),
  accountExam('ae', '账号考试'),
  noticePage('np', '考试通知'),
  chapterPage('cp', '章节进度'),
  taskProbe('tp', '任务引擎探测'),
  authLogin('lg', '登录'),
  other('ot', '其他');

  const SyncTimingRequest(this.code, this.requestKind);
  final String code;
  final String requestKind;
}

enum SyncByteBucket {
  empty('0B'),
  below16KiB('<16KB'),
  below64KiB('16-64KB'),
  below256KiB('64-256KB'),
  below1MiB('256KB-1MB'),
  below4MiB('1-4MB'),
  atLeast4MiB('>=4MB');

  const SyncByteBucket(this.label);
  final String label;

  static SyncByteBucket of(int bytes) => switch (bytes) {
        <= 0 => empty,
        < 16 * 1024 => below16KiB,
        < 64 * 1024 => below64KiB,
        < 256 * 1024 => below256KiB,
        < 1024 * 1024 => below1MiB,
        < 4 * 1024 * 1024 => below4MiB,
        _ => atLeast4MiB,
      };
}

class SyncRequestTiming {
  const SyncRequestTiming({
    required this.count,
    required this.elapsedMs,
    required this.p95Ms,
    required this.parseMs,
    required this.failures,
    required this.received,
  });

  final int count;
  final int elapsedMs;
  final int p95Ms;
  final int parseMs;
  final int failures;
  final SyncByteBucket received;

  factory SyncRequestTiming.fromJson(Map<Object?, Object?> json) =>
      SyncRequestTiming(
        count: _nonNegative(json['count']),
        elapsedMs: _nonNegative(json['elapsedMs']),
        p95Ms: _nonNegative(json['p95Ms']),
        parseMs: _nonNegative(json['parseMs']),
        failures: _nonNegative(json['failures']),
        received: _readBucket(json['rx']),
      );

  Map<String, Object> toJson() => {
        'count': count,
        'elapsedMs': elapsedMs,
        'p95Ms': p95Ms,
        'parseMs': parseMs,
        'failures': failures,
        'rx': received.label,
      };
}

class SyncTimingSummary {
  SyncTimingSummary({
    required this.mode,
    required this.totalElapsedMs,
    required Map<SyncTimingStage, int> stagesMs,
    required Map<SyncTimingMilestone, int> milestonesMs,
    Map<SyncTimingRequest, SyncRequestTiming> requests = const {},
    this.reusedCourseDir = false,
    this.v3PreConfirmed = false,
    this.journalChanged = false,
    this.reusedClassroomTasks = 0,
    this.httpCount = 0,
    this.httpFailedCount = 0,
    this.isolateCount = 0,
    this.received = SyncByteBucket.empty,
  })  : stagesMs = Map.unmodifiable(stagesMs),
        milestonesMs = Map.unmodifiable(milestonesMs),
        requests = Map.unmodifiable(requests);

  static const maxDiagnosticChars = 650;
  static const maxDiagnosticValue = 999999;

  final SyncTimingMode mode;
  final int totalElapsedMs;
  final Map<SyncTimingStage, int> stagesMs;
  final Map<SyncTimingMilestone, int> milestonesMs;
  final Map<SyncTimingRequest, SyncRequestTiming> requests;
  final bool reusedCourseDir;
  final bool v3PreConfirmed;
  final bool journalChanged;
  final int reusedClassroomTasks;
  final int httpCount;
  final int httpFailedCount;
  final int isolateCount;
  final SyncByteBucket received;

  static SyncTimingSummary? fromJson(Object? raw) {
    if (raw is! Map<Object?, Object?>) return null;
    final mode = SyncTimingMode.values
        .where((value) => value.name == raw['trigger'])
        .firstOrNull;
    if (mode == null || raw['totalElapsedMs'] is! int) return null;
    final stages = raw['stagesMs'];
    final milestones = raw['milestonesMs'];
    final requests = raw['requestsByKind'];
    return SyncTimingSummary(
      mode: mode,
      totalElapsedMs: _nonNegative(raw['totalElapsedMs']),
      stagesMs: {
        if (stages is Map<Object?, Object?>)
          for (final stage in SyncTimingStage.values)
            if (stages[stage.name] case final int value when value >= 0)
              stage: value,
      },
      milestonesMs: {
        if (milestones is Map<Object?, Object?>)
          for (final milestone in SyncTimingMilestone.values)
            if (milestones[milestone.name] case final int value when value >= 0)
              milestone: value,
      },
      requests: {
        if (requests is Map<Object?, Object?>)
          for (final request in SyncTimingRequest.values)
            if (requests[request.name] case final Map<Object?, Object?> row)
              request: SyncRequestTiming.fromJson(row),
      },
      reusedCourseDir: raw['reusedCourseDir'] == true,
      v3PreConfirmed: raw['v3PreConfirmed'] == true,
      journalChanged: raw['journalChanged'] == true,
      reusedClassroomTasks: _nonNegative(raw['reusedClassroomTasks']),
      httpCount: _nonNegative(raw['httpCount']),
      httpFailedCount: _nonNegative(raw['httpFailedCount']),
      isolateCount: _nonNegative(raw['isolateCount']),
      received: _readBucket(raw['rxBytesBucket']),
    );
  }

  Map<String, Object> toJson() => {
        'trigger': mode.name,
        'totalElapsedMs': totalElapsedMs,
        'stagesMs': {for (final e in stagesMs.entries) e.key.name: e.value},
        'milestonesMs': {
          for (final e in milestonesMs.entries) e.key.name: e.value
        },
        'requestsByKind': {
          for (final e in requests.entries) e.key.name: e.value.toJson(),
        },
        'reusedCourseDir': reusedCourseDir,
        'v3PreConfirmed': v3PreConfirmed,
        'journalChanged': journalChanged,
        'reusedClassroomTasks': reusedClassroomTasks,
        'httpCount': httpCount,
        'httpFailedCount': httpFailedCount,
        'isolateCount': isolateCount,
        'rxBytesBucket': received.label,
      };

  Map<String, Object> toDiagnosticJson() {
    final sorted = requests.entries.where((e) => e.value.count > 0).toList()
      ..sort((a, b) {
        final byTime = b.value.elapsedMs.compareTo(a.value.elapsedMs);
        return byTime == 0 ? a.key.index.compareTo(b.key.index) : byTime;
      });
    return projectDiagnostic({
      'm': mode.code,
      't': totalElapsedMs,
      's': {for (final e in stagesMs.entries) e.key.code: e.value},
      'ml': {for (final e in milestonesMs.entries) e.key.code: e.value},
      'rq': [httpCount, httpFailedCount],
      'top': [
        for (final e in sorted.take(5))
          [e.key.code, e.value.count, e.value.elapsedMs],
      ],
    })!;
  }

  /// Rebuilds the compact form at the feedback bundle boundary.
  static Map<String, Object>? projectDiagnostic(Object? raw) {
    if (raw is! Map<Object?, Object?>) return null;
    final mode = raw['m'];
    if (mode is! String || !SyncTimingMode.values.any((e) => e.code == mode)) {
      return null;
    }
    int bounded(Object? value) =>
        _nonNegative(value).clamp(0, maxDiagnosticValue);
    final rawStages = raw['s'];
    final rawMilestones = raw['ml'];
    final stages = <String, int>{
      if (rawStages is Map<Object?, Object?>)
        for (final stage in SyncTimingStage.values)
          if (rawStages[stage.code] case final int value when value >= 0)
            stage.code: bounded(value),
    };
    final top = <List<Object>>[];
    final rawTop = raw['top'];
    if (rawTop is List<Object?>) {
      for (final row in rawTop) {
        if (row case [final String kind, final int count, final int ms]
            when count > 0 &&
                ms >= 0 &&
                SyncTimingRequest.values.any((e) => e.code == kind)) {
          top.add([kind, bounded(count), bounded(ms)]);
          if (top.length == 5) break;
        }
      }
    }
    final result = <String, Object>{
      'm': mode,
      't': bounded(raw['t']),
      's': stages,
      'ml': {
        if (rawMilestones is Map<Object?, Object?>)
          for (final milestone in SyncTimingMilestone.values)
            if (rawMilestones[milestone.code] case final int value
                when value >= 0)
              milestone.code: bounded(value),
      },
      if (raw['rq'] case [final int count, final int failed])
        'rq': [bounded(count), bounded(failed)],
      if (top.isNotEmpty) 'top': top,
    };
    while (top.isNotEmpty && jsonEncode(result).length > maxDiagnosticChars) {
      top.removeLast();
    }
    if (top.isEmpty) result.remove('top');
    if (jsonEncode(result).length > maxDiagnosticChars) {
      stages.removeWhere((_, value) => value == 0);
    }
    return result;
  }
}

int _nonNegative(Object? value) => value is int && value >= 0 ? value : 0;

SyncByteBucket _readBucket(Object? label) =>
    SyncByteBucket.values.firstWhere((bucket) => bucket.label == label,
        orElse: () => SyncByteBucket.empty);

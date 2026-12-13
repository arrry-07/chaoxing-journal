part of 'chaoxing_local_client.dart';

// The store supplies the sync mode while preserving the client's existing
// virtual fetch entry points for other callers.
extension ChaoxingScopedSync on ChaoxingLocalClient {
  Future<List<Assignment>> fetchAssignmentsForSync({
    required bool automatic,
    required bool forceDetailRevalidation,
    required bool collectCourseNotices,
    required bool enableTaskEngineProbe,
    required bool preferIncrementalDetails,
    required SyncWatermarkState watermarks,
    bool quickManual = false,
    bool initialAllTerms = false,
    Set<String> requiredCourseKeys = const {},
    Set<String>? knownNoticeIds,
  }) async {
    syncReadWasRestricted = false;
    final generation = _sessionGeneration;
    final options = _SyncReadOptions(
      automatic: automatic,
      forceDetailRevalidation: forceDetailRevalidation,
      quickManual: quickManual,
      initialAllTerms: initialAllTerms,
      requiredCourseKeys: requiredCourseKeys,
      knownNoticeIds: knownNoticeIds,
    );
    _syncReadOptions[this] = options;
    try {
      // Keep the virtual call explicit in the part implementation.
      // ignore: unnecessary_this
      return await this.fetchAssignmentsWithOptions(
        collectCourseNotices: collectCourseNotices,
        enableTaskEngineProbe: enableTaskEngineProbe,
        preferIncrementalDetails: preferIncrementalDetails,
        watermarks: watermarks,
      );
    } on ChaoxingAuthenticationException {
      if (generation == _sessionGeneration) options.throwIfRestricted();
      rethrow;
    } finally {
      if (identical(_syncReadOptions[this], options)) {
        if (generation == _sessionGeneration) {
          syncReadWasRestricted =
              (options.strictParallelRead || options.parallelAutomatic) &&
              options.restriction != null;
          if (syncReadWasRestricted) invalidateCourseDirectoryCache();
        }
        _syncReadOptions[this] = null;
      }
    }
  }
}

final _syncReadOptions = Expando<_SyncReadOptions>();

class _SyncReadOptions {
  _SyncReadOptions({
    required this.automatic,
    required this.forceDetailRevalidation,
    required this.quickManual,
    required this.initialAllTerms,
    required this.requiredCourseKeys,
    required this.knownNoticeIds,
  });

  final bool automatic;
  final bool forceDetailRevalidation;
  final bool quickManual;
  final bool initialAllTerms;
  final Set<String> requiredCourseKeys;
  final Set<String>? knownNoticeIds;
  Object? restriction;
  bool parallelAutomatic = false;
  final _authFailures = <String, ChaoxingAuthenticationException>{};

  bool get strictParallelRead => quickManual || initialAllTerms;

  bool get stopOnThrottling => automatic || strictParallelRead;

  bool get drainingAuth =>
      parallelAutomatic && restriction is ChaoxingAuthenticationException;

  void throwIfRestricted() {
    if (restriction case final error?) throw error;
  }

  void checkRequest(String kind) {
    throwIfRestricted();
    if (_authFailures[kind] case final error?) throw error;
  }

  void stopOnAuth(ChaoxingAuthenticationException error, String kind) {
    if (strictParallelRead) restriction ??= error;
    if (!parallelAutomatic) return;
    switch (kind) {
      case '课程入口' || '课程导航' || '作业列表':
        restriction ??= error;
      case '课程考试' || '课程考试补充':
        _authFailures['课程考试'] = _authFailures['课程考试补充'] = error;
      case '个人分组任务' || '随堂练习' || 'AI实践':
        _authFailures['个人分组任务'] = _authFailures['随堂练习'] =
            _authFailures['AI实践'] = error;
      case '课堂活动列表' || '作业详情':
        _authFailures[kind] = error;
    }
  }

  void stopOnRestriction(SyncIssue issue) {
    if ((stopOnThrottling &&
            (issue.kind == SyncIssueKind.rateLimited ||
                issue.kind == SyncIssueKind.verificationRequired)) ||
        (strictParallelRead && issue.circuitOpen)) {
      if (drainingAuth) restriction = null;
      throw (restriction ??= SyncReadException(issue));
    }
  }
}

/// Each slot admits a request or a sequential request chain. A released slot
/// transfers directly to the next waiter, including when a job fails.
class _QuickRefreshReads {
  _QuickRefreshReads(this.options);

  static const maxConcurrent = 3;
  final _SyncReadOptions options;
  final vueEntriesWithoutExamCredentials = <String>{};
  final _waiters = Queue<Completer<void>>();
  var _available = maxConcurrent;

  Future<T?> runForSession<T>(
    ChaoxingLocalClient client,
    int generation,
    Future<T?> Function() read,
  ) => run(() async => generation == client._sessionGeneration ? read() : null);

  Future<T> run<T>(Future<T> Function() read) async {
    if (_available > 0) {
      _available--;
    } else {
      final waiter = Completer<void>();
      _waiters.addLast(waiter);
      await waiter.future;
    }
    try {
      options.throwIfRestricted();
      return await read();
    } finally {
      if (_waiters.isEmpty) {
        _available++;
      } else {
        _waiters.removeFirst().complete();
      }
    }
  }
}

typedef _ClassroomRead = ({
  List<Assignment> rows,
  bool recognized,
  int failedCourses,
  Set<String> failedCourseKeys,
  List<SyncSourceResult> sources,
});

extension _CourseworkClient on ChaoxingLocalClient {
  Future<({List<ChaoxingCourseRef> refs, int rejected})?> _readCourseDirectory(
    int generation,
  ) async {
    Response<dynamic>? observed;
    Object? payload;
    int? rawListLength;
    var parsedCount = 0;
    var rejectedCount = 0;
    Map<String, int> rejectReasons = const {};
    int? httpStatus;

    CourseListShape shape() => CourseListShape.fromJson({
      'httpStatus': httpStatus,
      'contentType': observed?.headers['content-type']?.firstOrNull,
      'isRedirect':
          httpStatus != null &&
          httpStatus >= 300 &&
          httpStatus < 400 &&
          httpStatus != 304,
      'payloadType': switch (payload) {
        Map() => 'map',
        List() => 'list',
        String text => text.trimLeft().startsWith('<') ? 'html' : 'text',
        num() => 'number',
        bool() => 'boolean',
        null => 'null',
        _ => 'unknown',
      },
      'topLevelKeys': payload is Map
          ? (payload as Map).keys
          : const <Object?>[],
      'rawListLength':
          rawListLength ?? ChaoxingApiParser.rawCourseListLength(payload),
      'parsedCount': parsedCount,
      'rejectedCount': rejectedCount,
      'rejectReasons': rejectReasons,
    });

    _courseListShape = null;
    _courseDirectoryCache = null;
    try {
      final mcode =
          _readCookie('UID') ?? _readCookie('uid') ?? _readCookie('_uid');
      final response = await _safeGet<dynamic>(
        'https://mooc1-api.chaoxing.com/mycourse/backclazzdata',
        queryParameters: {'view': 'json', if (mcode != null) 'mcode': mcode},
        onResponse: (response) => observed = response,
      );
      if (generation != _sessionGeneration) return null;
      httpStatus = response?.statusCode;
      final parsed = _measureParse('课程列表', () {
        payload = ChaoxingRequestPolicy.decodeJsonPayload(response?.data);
        return ChaoxingApiParser.parseCourseRefsDetailed(payload);
      });
      _evidence.setGroup('catalog', parsed.probe);
      rawListLength = parsed.rawListLength;
      parsedCount = parsed.refs.length;
      rejectedCount = parsed.rejected;
      rejectReasons = parsed.rejectReasons;
      if (parsed.rawListLength == null ||
          (parsed.rawListLength! > 0 && parsedCount == 0) ||
          (payload is Map &&
              ChaoxingRequestPolicy.isNegativeCourseDirectoryResult(
                payload as Map,
              ))) {
        _noteParseFailure('课程列表');
        throw SyncReadException(
          SyncIssue(
            SyncIssueKind.schemaChanged,
            '课程列表结构无法识别，请查看详情并重试',
            httpStatus: httpStatus,
          ),
        );
      }
      if (rejectedCount > 0) {
        _courseListShape = shape();
      } else {
        _courseDirectoryCache = (
          refs: List.unmodifiable(parsed.refs),
          readAt: _clock().toUtc(),
          probe: parsed.probe,
        );
      }
      return (refs: parsed.refs, rejected: rejectedCount);
    } catch (error) {
      if (generation == _sessionGeneration) {
        httpStatus =
            observed?.statusCode ??
            (error is SyncReadException ? error.issue.httpStatus : null);
        payload ??= ChaoxingRequestPolicy.decodeJsonPayload(observed?.data);
        _courseListShape = shape();
        if (!_evidence.hasGroup('catalog')) {
          final raw = payload;
          final container = raw is List
              ? 'list'
              : raw is Map<Object?, Object?>
              ? const [
                  'channelList',
                  'data',
                  'courses',
                ].where((key) => raw[key] is List).firstOrNull
              : null;
          _evidence.setGroup('catalog', {'container': container ?? 'none'});
        }
      }
      rethrow;
    }
  }

  Future<List<Assignment>> _fetchAssignmentsForCourse({
    required String courseId,
    required String clazzId,
  }) async {
    _startRequestToken();
    final generation = _sessionGeneration;
    final syncWatch = Stopwatch()..start();
    _resetSyncTracking(clearRequestStats: false);
    _verificationTarget = null;
    _courseVerificationProbe = null;
    final entryCache = _syncCourseEntries = <String, Response<dynamic>>{};
    final examEntryCourses = _syncExamEntryCourses = <String>{};
    issues = [];
    sourceResults = const [];
    _deadlineReadsBlockedBy = null;
    detailUnconfirmedCount = 0;
    _detailUnconfirmedCourseKeys.clear();
    try {
      final courseListWatch = Stopwatch()..start();
      final directory = await _readCourseDirectory(generation);
      if (generation != _sessionGeneration) return const [];
      final refs = directory!.refs;
      _recordPhase('courseList', courseListWatch);
      final course = refs
          .where((c) => c.courseId == courseId && c.clazzId == clazzId)
          .firstOrNull;
      if (course == null) {
        _noteParseFailure('课程列表');
        throw const SyncReadException(
          SyncIssue(
            SyncIssueKind.notFound,
            '目标课程暂时无法读取，请刷新作业后重试',
            stage: 'courses',
          ),
        );
      }
      List<Assignment>? rows;
      final formalWatch = Stopwatch()..start();
      try {
        rows = await _fetchCourseWork(course, generation: generation);
      } on ChaoxingAuthenticationException {
        rethrow;
      } on SyncReadException catch (e) {
        if (e.issue.kind == SyncIssueKind.cancelled) rethrow;
        if (generation != _sessionGeneration) return const [];
        issues.add(e.issue);
      }
      if (generation != _sessionGeneration) return const [];
      if (rows == null) {
        _syncCourseEntries?.clear();
        _syncExamEntryCourses?.clear();
      }
      _recordPhase('formalWork', formalWatch);
      sourceResults = [
        _formalSourceResult(
          rows ?? const [],
          rows == null ? 0 : 1,
          rows == null ? 1 : 0,
        ),
      ];
      final classroomWatch = Stopwatch()..start();
      final classroom = await _fetchClassroomTasks([
        course,
      ], generation: generation);
      if (generation != _sessionGeneration) return const [];
      sourceResults = [...sourceResults, ...classroom.sources];
      _recordPhase('classroomTasks', classroomWatch);
      final examWatch = Stopwatch()..start();
      final exams = await _fetchExams(
        [course],
        generation: generation,
        includeAccount: false,
      );
      _recordPhase('exams', examWatch);
      if (generation != _sessionGeneration) return const [];
      if (rows == null && !classroom.recognized && !_hasExamObservation) {
        final issue = issues.isNotEmpty
            ? issues.first
            : const SyncIssue(
                SyncIssueKind.schemaChanged,
                '本次未能读取目标课程作业',
                stage: 'work',
              );
        throw SyncReadException(issue);
      }
      return _dedupeAssignments([...?rows, ...classroom.rows, ...exams]);
    } finally {
      if (identical(_syncCourseEntries, entryCache)) _syncCourseEntries = null;
      if (identical(_syncExamEntryCourses, examEntryCourses)) {
        _syncExamEntryCourses = null;
      }
      if (generation == _sessionGeneration) {
        _fullSyncElapsedMs = syncWatch.elapsedMilliseconds;
      }
    }
  }

  /// Fetches ONLY the single visited non-exam target within its course without
  /// scanning other assignments' detail pages, classroom activities, or exams.
  Future<Assignment?> _fetchReturnedWork(Assignment target) async {
    if (target.isExam ||
        target.courseId == null ||
        target.clazzId == null ||
        (!target.isFormal && !target.isSupportedClassroomTask)) {
      return null;
    }
    _startRequestToken();
    final generation = _sessionGeneration;
    _verificationTarget = null;
    _courseVerificationProbe = null;
    final entryCache = _syncCourseEntries = <String, Response<dynamic>>{};
    final examEntryCourses = _syncExamEntryCourses = <String>{};
    issues = [];
    sourceResults = const [];
    _deadlineReadsBlockedBy = null;
    detailUnconfirmedCount = 0;
    _detailUnconfirmedCourseKeys.clear();
    try {
      final directory = await _readCourseDirectory(generation);
      if (generation != _sessionGeneration) return null;
      final refs = directory!.refs;
      final course = refs
          .where(
            (c) => c.courseId == target.courseId && c.clazzId == target.clazzId,
          )
          .firstOrNull;
      if (course == null) return null;

      bool matchesTarget(Assignment candidate) =>
          candidate.id == target.id ||
          (target.courseTaskKey != null &&
              candidate.courseTaskKey == target.courseTaskKey);

      if (target.isSupportedClassroomTask) {
        if (!enableClassroomTasks) return null;
        final uid =
            _readCookie('UID') ?? _readCookie('uid') ?? _readCookie('_uid');
        final courseProbe = _courseVerificationEntry(course);
        _courseVerificationProbe = courseProbe;
        final activityResp = await _safeGet<dynamic>(
          'https://mobilelearn.chaoxing.com/v2/apis/active/student/activelist',
          queryParameters: {
            'fid': 0,
            'courseId': course.courseId,
            'classId': course.clazzId,
            'showNotStartedActive': 0,
          },
          requestKind: '课堂活动列表',
          verificationProbe: courseProbe,
        );
        if (generation != _sessionGeneration) return null;
        final activities = _measureParse(
          '课堂活动列表',
          () => ChaoxingClassroomParser.readActivityList(
            ChaoxingRequestPolicy.decodeJsonPayload(activityResp?.data),
            evidence: _evidence,
            observedAt: _clock(),
            courseId: course.courseId,
            clazzId: course.clazzId,
            courseName: course.courseName,
          ),
        );
        final seeds = activities.entries
            .where((entry) => entry.canHydrate && matchesTarget(entry.seed))
            .map((entry) => entry.seed)
            .toList();
        if (seeds.length != 1) return null;
        final hydrated = await _hydrateClassroomTask(
          seeds.single,
          uid: uid,
          generation: generation,
          expectedCpi: course.cpi,
          verificationProbe: courseProbe,
        );
        if (generation != _sessionGeneration) return null;
        return hydrated != null && matchesTarget(hydrated) ? hydrated : null;
      }

      final work = await _fetchCourseWork(
        course,
        generation: generation,
        targetAssignmentId: target.id,
        targetCourseTaskKey: target.courseTaskKey,
      );
      if (generation != _sessionGeneration || work == null) return null;
      final matches = work.where(matchesTarget).toList();
      return matches.length == 1 ? matches.single : null;
    } finally {
      if (identical(_syncCourseEntries, entryCache)) _syncCourseEntries = null;
      if (identical(_syncExamEntryCourses, examEntryCourses)) {
        _syncExamEntryCourses = null;
      }
    }
  }

  Future<List<Assignment>> _fetchAssignmentsWithOptions({
    bool collectCourseNotices = false,
    bool enableTaskEngineProbe = false,
    required bool preferIncrementalDetails,
    required SyncWatermarkState watermarks,
  }) async {
    _nextWatermarks = watermarks;
    _preferIncrementalDetailsInNextSync = preferIncrementalDetails;
    _collectCourseNoticesInNextSync = collectCourseNotices;
    _enableTaskEngineProbeInNextSync = enableTaskEngineProbe;
    try {
      // Keep the virtual call explicit in the part implementation.
      // ignore: unnecessary_this
      return await this.fetchAssignments();
    } finally {
      _nextWatermarks = null;
      _preferIncrementalDetailsInNextSync = false;
      _collectCourseNoticesInNextSync = false;
      _enableTaskEngineProbeInNextSync = false;
      nextSyncCourseSelector = null;
    }
  }

  Future<List<Assignment>> _fetchAssignments() async {
    final collectNotices = _collectCourseNoticesInNextSync;
    final enableProbe = _enableTaskEngineProbeInNextSync;
    final courseSelector = nextSyncCourseSelector;
    final watermarks = _nextWatermarks;
    final preferIncremental = _preferIncrementalDetailsInNextSync;
    final readOptions = _syncReadOptions[this];
    final forceDetailRevalidation =
        readOptions?.forceDetailRevalidation ?? false;
    final quickManual = readOptions?.quickManual ?? false;
    final syncAt = _clock().toUtc();
    final hint = watermarks?.v3FormalConfirmedAtUtc;
    final hintAge = hint == null ? null : syncAt.difference(hint);
    final useV3Hint =
        quickManual &&
        !forceDetailRevalidation &&
        hintAge != null &&
        !hintAge.isNegative &&
        hintAge < const Duration(minutes: 30);
    _nextWatermarks = null;
    _preferIncrementalDetailsInNextSync = false;
    _collectCourseNoticesInNextSync = false;
    _enableTaskEngineProbeInNextSync = false;
    nextSyncCourseSelector = null;
    _lastFetchedNotices = const [];
    _startRequestToken();
    final generation = _sessionGeneration;
    final syncWatch = Stopwatch()..start();
    _resetSyncTracking(clearRequestStats: true);
    final timing = SyncTimingRecorder.current;
    timing?.v3PreConfirmed = _v3FormalApiConfirmed || useV3Hint;
    _verificationTarget = null;
    _courseVerificationProbe = null;
    final entryCache = _syncCourseEntries = <String, Response<dynamic>>{};
    final examEntryCourses = _syncExamEntryCourses = <String>{};
    final progress = onProgress == null
        ? null
        : _SyncProgressTracker(onProgress!);
    progress?.setStage(AssignmentSyncStage.courses);
    lastSyncWarning = null;
    _deadlineReadsBlockedBy = null;
    issues = [];
    sourceResults = const [];
    hasCourseResponse = false;
    reusedCourseDirectory = false;
    skippedEndedCourses = 0;
    lastSyncScope = AssignmentSyncScope.all;
    plannedCourses = 0;
    skippedCourses = 0;
    lastPlannedCourseKeys = const {};
    lastFailedCourseKeys = const {};
    _lastExamFailedCourseKeys.clear();
    final trackedFailedCourseKeys = <String>{};
    succeededCourses = 0;
    failedCourses = 0;
    detailUnconfirmedCount = 0;
    _detailUnconfirmedCourseKeys.clear();
    try {
      final courseListWatch = Stopwatch()..start();
      final cache = _courseDirectoryCache;
      final requiredKeys = readOptions?.requiredCourseKeys ?? const <String>{};
      reusedCourseDirectory =
          quickManual &&
          !forceDetailRevalidation &&
          cache != null &&
          !syncAt.isBefore(cache.readAt) &&
          syncAt.difference(cache.readAt) < const Duration(minutes: 30) &&
          (requiredKeys.isEmpty ||
              cache.refs
                  .map(SyncScopeSelection.courseKeyOf)
                  .toSet()
                  .containsAll(requiredKeys));
      timing?.reusedCourseDir = reusedCourseDirectory;
      if (reusedCourseDirectory) _evidence.setGroup('catalog', cache!.probe);
      final directory = reusedCourseDirectory
          ? (refs: cache!.refs, rejected: 0)
          : await _readCourseDirectory(generation);
      if (generation != _sessionGeneration) return const [];
      _recordPhase('courseList', courseListWatch);
      final invalidCourseCount = directory!.rejected;
      courses = directory.refs;
      final selection = courseSelector != null
          ? courseSelector(courses)
          : SyncScopeSelection.all(courses);
      final targetCourses = selection.targetCourses;
      lastSyncScope = selection.scope;
      plannedCourses = targetCourses.length;
      skippedCourses = selection.skippedCourseKeys.length;
      skippedEndedCourses = selection.skippedEndedCourses;
      hasCourseResponse = true;
      if (requiredKeys.isNotEmpty && targetCourses.isEmpty) {
        throw const SyncReadException(
          SyncIssue(
            SyncIssueKind.partial,
            '课表中未找到所选课程，请刷新课表后重试',
            stage: 'courseList',
          ),
        );
      }
      lastPlannedCourseKeys = Set.unmodifiable(
        targetCourses.map(SyncScopeSelection.courseKeyOf),
      );
      progress?.setScopeCounts(
        planned: plannedCourses,
        skipped: skippedCourses,
      );
      final problems = <String>{};
      progress?.setStage(AssignmentSyncStage.workLists);
      if (invalidCourseCount > 0) {
        failedCourses = invalidCourseCount;
        issues.add(
          SyncIssue(
            SyncIssueKind.schemaChanged,
            '部分课程结构无法识别',
            httpStatus: _courseListShape?.httpStatus,
          ),
        );
        problems.add('部分课程无法识别');
      }
      final assignments = <Assignment>[];
      final formalFailedCourseKeys = <String>{};
      var recognized =
          courses.isEmpty || (targetCourses.isEmpty && invalidCourseCount == 0);
      final manualOrInitialParallel =
          (quickManual && selection.scope != AssignmentSyncScope.targeted) ||
          (readOptions?.initialAllTerms == true &&
              selection.scope == AssignmentSyncScope.all);
      final parallelAutomatic =
          readOptions?.automatic == true &&
          selection.scope == AssignmentSyncScope.current &&
          !forceDetailRevalidation &&
          !quickManual &&
          readOptions?.initialAllTerms != true;
      if (readOptions != null) {
        readOptions.parallelAutomatic = parallelAutomatic;
      }
      final quickReads = (manualOrInitialParallel || parallelAutomatic)
          ? _QuickRefreshReads(readOptions!)
          : null;
      final formalTail = quickReads == null ? null : Completer<void>();
      final entryProbe =
          manualOrInitialParallel &&
              quickReads != null &&
              !forceDetailRevalidation &&
              !useV3Hint &&
              !_v3FormalApiConfirmed
          ? Completer<void>()
          : null;
      final formalWatch = Stopwatch()..start();
      var nextCourseIndex = 0;
      var stopFormalWorkers = false;
      var maxFormalFailedIndex = -1;
      Future<void> readFormalCourses({int? endIndex}) async {
        final limit = endIndex != null && endIndex < targetCourses.length
            ? endIndex
            : targetCourses.length;
        while (!stopFormalWorkers && nextCourseIndex < limit) {
          if (generation != _sessionGeneration) return;
          readOptions?.throwIfRestricted();
          final index = nextCourseIndex++;
          final course = targetCourses[index];
          if (shouldStop?.call() == true) {
            if (!stopFormalWorkers) {
              stopFormalWorkers = true;
              formalFailedCourseKeys.addAll(
                [
                  course,
                  ...targetCourses.skip(nextCourseIndex),
                ].map((c) => '${c.courseId}:${c.clazzId}'),
              );
              const issue = SyncIssue(
                SyncIssueKind.partial,
                '检查窗口已结束，已停止后续课程请求',
                stage: 'workList',
              );
              issues.add(issue);
              lastSyncWarning = '白天检查窗口已结束，已保存已取得的作业数据';
            } else {
              formalFailedCourseKeys.add(
                '${course.courseId}:${course.clazzId}',
              );
            }
            break;
          }
          List<Assignment>? work;
          final watch = Stopwatch()..start();
          SyncIssue? failure;
          try {
            if (index > 0 && entryProbe != null) {
              await entryProbe.future;
              if (generation != _sessionGeneration) return;
              readOptions?.throwIfRestricted();
            }
            final courseKey = SyncScopeSelection.courseKeyOf(course);
            final workSync = watermarks == null
                ? null
                : _CourseWorkSync(
                    syncAt,
                    previousAssignments,
                    forceDetailRevalidation: forceDetailRevalidation,
                    quickManual: quickManual,
                    prior: preferIncremental && !forceDetailRevalidation
                        ? watermarks.courses[courseKey]
                        : null,
                  );
            work = await _fetchCourseWork(
              course,
              generation: generation,
              progress: progress,
              sync: workSync,
              quickReads: quickReads,
              useV3Hint:
                  useV3Hint &&
                  (_v3FormalHintUpdate == null ||
                      _v3FormalHintUpdate?.confirmedAt != null),
              resolveEntryProbe: index == 0 && entryProbe != null
                  ? () {
                      if (!entryProbe.isCompleted) entryProbe.complete();
                    }
                  : null,
            );
            if (generation != _sessionGeneration) return;
            readOptions?.throwIfRestricted();
            if (work != null && workSync != null && !_stopRequested) {
              if (workSync.watermark case final watermark?) {
                _watermarkUpdates[courseKey] = watermark;
              }
              _reusedWorkDetails += workSync.reusedDetails;
              if (workSync.reusedList) _reusedWorkLists++;
            }
          } on ChaoxingAuthenticationException catch (error) {
            if (readOptions?.parallelAutomatic == true) {
              readOptions!.restriction ??= error;
            }
            rethrow;
          } on SyncReadException catch (e) {
            if (e.issue.kind == SyncIssueKind.cancelled) rethrow;
            if (generation != _sessionGeneration) return;
            readOptions?.throwIfRestricted();
            failure = e.issue;
          } catch (_) {
            if (generation != _sessionGeneration) return;
            readOptions?.throwIfRestricted();
            failure = const SyncIssue(SyncIssueKind.schemaChanged, '作业响应无法识别');
          } finally {
            if (index == 0 && entryProbe?.isCompleted == false) {
              entryProbe!.complete();
            }
          }
          final label = '${course.courseName}（班级 ${course.clazzId}）';
          if (work == null) {
            if (!quickManual) {
              if (parallelAutomatic) {
                if (index > maxFormalFailedIndex) maxFormalFailedIndex = index;
              } else {
                _syncCourseEntries?.clear();
                _syncExamEntryCourses?.clear();
              }
            }
            formalFailedCourseKeys.add('${course.courseId}:${course.clazzId}');
            final issue = SyncIssue(
              failure?.kind ?? SyncIssueKind.schemaChanged,
              '$label ${failure?.message ?? '作业页签名或列表无法识别'}',
              elapsedMs: watch.elapsedMilliseconds,
              httpStatus: failure?.httpStatus,
              retryAfter: failure?.retryAfter,
              retryAfterSeconds: failure?.retryAfterSeconds,
              circuitOpen: failure?.circuitOpen ?? false,
              courseKey: '${course.courseId}:${course.clazzId}',
              stage: failure?.stage ?? 'work',
            );
            issues.add(issue);
            problems.add(issue.message);
            progress?.markCourseFinished(failed: true);
            if (issue.kind == SyncIssueKind.verificationRequired) {
              if (!stopFormalWorkers) {
                stopFormalWorkers = true;
                formalFailedCourseKeys.addAll(
                  targetCourses
                      .skip(nextCourseIndex)
                      .map((c) => '${c.courseId}:${c.clazzId}'),
                );
              }
              break;
            }
          } else {
            recognized = true;
            succeededCourses++;
            assignments.addAll(work);
            progress?.markCourseFinished(failed: false);
            if (work.any((a) => a.deadlineReadFailed)) {
              problems.add('$label 部分截止时间未读取');
            }
          }
          if (_deadlineReadsBlockedBy != null ||
              (parallelAutomatic && shouldStop?.call() == true)) {
            if (!stopFormalWorkers) {
              stopFormalWorkers = true;
              final remaining = targetCourses.skip(nextCourseIndex).toList();
              if (remaining.isNotEmpty) {
                if (_deadlineReadsBlockedBy != null) {
                  issues.add(
                    SyncIssue(
                      _deadlineReadsBlockedBy!,
                      '本次读取已暂停，另有 ${remaining.length} 门课程尚未更新',
                      stage: 'workList',
                    ),
                  );
                } else {
                  lastSyncWarning ??= '白天检查窗口已结束，已保存已取得的作业数据';
                }
                for (final remainingCourse in remaining) {
                  formalFailedCourseKeys.add(
                    '${remainingCourse.courseId}:${remainingCourse.clazzId}',
                  );
                }
              }
            }
            break;
          }
        }
      }

      Future<void> readFormal() async {
        if (quickReads != null || quickManual) {
          Future<void> readWorker() async {
            await readFormalCourses();
            if (formalTail?.isCompleted == false) formalTail!.complete();
          }

          if (parallelAutomatic) {
            if (targetCourses.isNotEmpty) {
              await readFormalCourses(endIndex: 1);
            }
            if (generation != _sessionGeneration) return;
            readOptions?.throwIfRestricted();
            final remainingCourses = targetCourses.length - nextCourseIndex;
            if (!stopFormalWorkers &&
                _deadlineReadsBlockedBy == null &&
                remainingCourses > 0) {
              await Future.wait([
                for (
                  var slot = 0;
                  slot < _QuickRefreshReads.maxConcurrent &&
                      slot < remainingCourses;
                  slot++
                )
                  readWorker(),
              ]);
            } else if (formalTail?.isCompleted == false) {
              formalTail!.complete();
            }
          } else {
            await Future.wait([
              for (
                var slot = 0;
                slot < _QuickRefreshReads.maxConcurrent &&
                    slot < targetCourses.length;
                slot++
              )
                readWorker(),
            ]);
          }
        } else {
          await readFormalCourses();
        }
        if (generation != _sessionGeneration) return;
        readOptions?.throwIfRestricted();
        if (parallelAutomatic && maxFormalFailedIndex >= 0) {
          final retainedCourseKeys = {
            for (
              var i = maxFormalFailedIndex + 1;
              i < targetCourses.length;
              i++
            )
              SyncScopeSelection.courseKeyOf(targetCourses[i]),
          };
          _syncCourseEntries?.removeWhere((key, _) {
            final uri = Uri.tryParse(key);
            final courseId = uri == null
                ? null
                : ChaoxingParamHelper.singleQueryValue(
                    uri,
                    ChaoxingParamHelper.courseIdKeys,
                  );
            final clazzId = uri == null
                ? null
                : ChaoxingParamHelper.singleQueryValue(
                    uri,
                    ChaoxingParamHelper.clazzIdKeys,
                  );
            if (courseId == null || clazzId == null) return true;
            return !retainedCourseKeys.contains('$courseId:$clazzId');
          });
          _syncExamEntryCourses?.removeWhere(
            (key) => !retainedCourseKeys.contains(key),
          );
        }
        _recordPhase('formalWork', formalWatch);
        trackedFailedCourseKeys.addAll(formalFailedCourseKeys);
        failedCourses = invalidCourseCount + formalFailedCourseKeys.length;
        progress?.setWorkListFailureCount(failedCourses);
        sourceResults = [
          _formalSourceResult(assignments, succeededCourses, failedCourses),
        ];
        if (enableClassroomTasks) {
          progress?.setStage(AssignmentSyncStage.classroomTasks);
        }
      }

      late final _ClassroomRead classroom;
      Future<void> readClassroom({
        Future<void>? pendingFormal,
        Future<void>? pendingExams,
      }) async {
        if (generation != _sessionGeneration) return;
        final classroomWatch = Stopwatch()..start();
        classroom = await _fetchClassroomTasks(
          targetCourses,
          generation: generation,
          unreadCourses: invalidCourseCount,
          progress: progress,
          quickReuseAt: manualOrInitialParallel && !forceDetailRevalidation
              ? syncAt
              : null,
          quickReads: quickReads,
          pendingFormal: pendingFormal,
          pendingExams: pendingExams,
        );
        if (pendingFormal != null) await pendingFormal;
        if (generation != _sessionGeneration) return;
        readOptions?.throwIfRestricted();
        _recordPhase('classroomTasks', classroomWatch);
        if (quickReads == null) {
          sourceResults = [...sourceResults, ...classroom.sources];
        }
        assignments.addAll(classroom.rows);
        recognized = recognized || classroom.recognized;
        trackedFailedCourseKeys.addAll(classroom.failedCourseKeys);
        failedCourses = invalidCourseCount + trackedFailedCourseKeys.length;
        if (classroom.failedCourses > 0) {
          problems.add('部分课堂任务信息尚未读取');
        }
        if (enableExams) progress?.setStage(AssignmentSyncStage.exams);
      }

      late final List<Assignment> exams;
      Future<void> readExams() async {
        timing?.milestone(SyncTimingMilestone.examsEnteredMs);
        final examWatch = Stopwatch()..start();
        exams = await _fetchExams(
          targetCourses,
          generation: generation,
          includeAccount: selection.includeAccountExams,
          collectCourseNotices: collectNotices,
          skippedCourseKeys: selection.skippedCourseKeys,
          noticeCatalog: courses,
          knownNoticeIds: readOptions?.knownNoticeIds,
          quickReads: quickReads,
        );
        if (generation == _sessionGeneration) _recordPhase('exams', examWatch);
      }

      if (formalTail != null) {
        final formal = readFormal();
        // Exams use the formal pass's signed entries and deployment evidence.
        final examRead = formal.then((_) async {
          if (generation == _sessionGeneration) await readExams();
        });
        await Future.wait([
          Future.any([formalTail.future, formal]).then(
            (_) => readClassroom(
              pendingFormal: formal,
              pendingExams: enableExams ? examRead : null,
            ),
          ),
          examRead,
        ]);
      } else {
        await readFormal();
        if (generation != _sessionGeneration) return const [];
        await readClassroom();
        if (generation != _sessionGeneration) return const [];
        await readExams();
      }
      if (generation != _sessionGeneration) return const [];
      readOptions?.throwIfRestricted();
      if (quickReads != null) {
        sourceResults = [
          sourceResults.first,
          ...classroom.sources,
          ...sourceResults.skip(1),
        ];
      }
      trackedFailedCourseKeys.addAll(_lastExamFailedCourseKeys);
      assignments.addAll(exams);
      recognized = recognized || _hasExamObservation;
      if (enableProbe && enableClassroomTasks && targetCourses.isNotEmpty) {
        final probeWatch = Stopwatch()..start();
        if (_verificationRequiredThisSync) {
          sourceResults = [
            ...sourceResults,
            _verificationPausedSource('taskEnginePlan', targetCourses.length),
          ];
        } else {
          await _probeTaskEnginePlans(targetCourses, generation: generation);
          _recordPhase('taskEnginePlan', probeWatch);
        }
        if (generation != _sessionGeneration) return const [];
      }
      bool examSourceIncomplete(SyncSourceResult s) =>
          const {'exam', 'examAccount', 'examNotice'}.contains(s.source) &&
          s.phase != SyncSourcePhase.success &&
          !s.isNormalDegradation;
      if (sourceResults.any(examSourceIncomplete)) {
        problems.add('部分考试或通知来源尚未读取');
      }
      if (_verificationRequiredThisSync) {
        lastSyncWarning = '学习通要求人工验证，已暂停剩余读取';
      } else if (problems.isNotEmpty) {
        final examProblem = sourceResults.any(examSourceIncomplete);
        lastSyncWarning = failedCourses > 0
            ? '已更新 $succeededCourses 门课程，$failedCourses 门待重试'
            : detailUnconfirmedCount > 0 && examProblem
            ? '作业列表已更新，部分截止时间待确认；部分考试信息未更新'
            : detailUnconfirmedCount > 0
            ? '作业列表已更新，部分截止时间待确认'
            : '作业记录已更新，部分考试或通知信息尚未确认，请查看读取来源后重试';
      }
      if (!recognized) {
        final issue = issues.isNotEmpty
            ? issues.first
            : const SyncIssue(
                SyncIssueKind.schemaChanged,
                '无法读取学习通作业',
                stage: 'work',
              );
        throw SyncReadException(
          issue,
          relatedIssues: List.unmodifiable(issues.skip(1)),
        );
      }
      return _dedupeAssignments(assignments);
    } finally {
      if (identical(_syncCourseEntries, entryCache)) _syncCourseEntries = null;
      if (identical(_syncExamEntryCourses, examEntryCourses)) {
        _syncExamEntryCourses = null;
      }
      if (generation == _sessionGeneration) {
        lastFailedCourseKeys = Set.unmodifiable({
          ...trackedFailedCourseKeys,
          ..._lastExamFailedCourseKeys,
        });
        _fullSyncElapsedMs = syncWatch.elapsedMilliseconds;
      }
    }
  }

  Future<void> _probeTaskEnginePlans(
    List<ChaoxingCourseRef> refs, {
    required int generation,
  }) async {
    var succeeded = 0;
    var failed = 0;
    var planCountTotal = 0;
    var unfinishedCount = 0;
    final reasons = <String>{};
    for (final course in refs) {
      if (_stopRequested) {
        throw const SyncReadException(
          SyncIssue(SyncIssueKind.cancelled, '本次同步已取消', stage: 'request'),
        );
      }
      if (generation != _sessionGeneration) return;
      try {
        final response = await _safeGet<dynamic>(
          'https://mobilelearn.chaoxing.com/v2/apis/active/getData',
          queryParameters: {
            'courseId': course.courseId,
            'classId': course.clazzId,
            'DB_STRATEGY': 'DEFAULT',
          },
          requestKind: '任务引擎探测',
          verificationProbe: _courseVerificationEntry(course),
        );
        if (generation != _sessionGeneration) return;
        final decoded = ChaoxingRequestPolicy.decodeJsonPayload(response?.data);
        final data = decoded is Map ? decoded['data'] : null;
        if (decoded is! Map || (decoded['result'] != 1 && data == null)) {
          failed++;
          reasons.add('probeSchemaUnavailable');
          continue;
        }
        var coursePlans = 0;
        var courseFinished = 0;
        if (data is List) {
          for (final entry in data) {
            if (entry is! Map) continue;
            final total = int.tryParse('${entry['planCount'] ?? 0}') ?? 0;
            final done = int.tryParse('${entry['planFinishCount'] ?? 0}') ?? 0;
            if (total > 0) {
              coursePlans += total;
              courseFinished += done.clamp(0, total);
            }
          }
        } else if (data is Map) {
          final total = int.tryParse('${data['planCount'] ?? 0}') ?? 0;
          final done = int.tryParse('${data['planFinishCount'] ?? 0}') ?? 0;
          if (total > 0) {
            coursePlans += total;
            courseFinished += done.clamp(0, total);
          }
        }
        planCountTotal += coursePlans;
        unfinishedCount += (coursePlans - courseFinished).clamp(0, coursePlans);
        succeeded++;
      } on ChaoxingAuthenticationException {
        rethrow;
      } on SyncReadException catch (e) {
        if (e.issue.kind == SyncIssueKind.cancelled) rethrow;
        failed++;
        reasons.add(e.issue.kind.name);
        if (e.issue.kind == SyncIssueKind.verificationRequired) {
          issues.add(e.issue);
          reasons.add('verificationPaused');
          failed = refs.length - succeeded;
          break;
        }
        if (const {
          SyncIssueKind.authExpired,
          SyncIssueKind.rateLimited,
        }.contains(e.issue.kind)) {
          break;
        }
      } catch (_) {
        failed++;
        reasons.add('probeUnexpectedError');
      }
    }
    if (generation != _sessionGeneration) return;
    if (unfinishedCount > 0) {
      reasons.add('unfinishedPlanDetected');
    }
    sourceResults = [
      ...sourceResults,
      SyncSourceResult(
        source: 'taskEnginePlan',
        phase: failed == 0
            ? SyncSourcePhase.success
            : succeeded > 0
            ? SyncSourcePhase.partial
            : SyncSourcePhase.failed,
        succeededCourses: succeeded,
        failedCourses: failed,
        recordCount: planCountTotal,
        unconfirmedCount: unfinishedCount,
        reasonCodes: reasons.toList(),
      ),
    ];
  }

  Future<CourseChapterSnapshot> _fetchCourseChapters(
    ChaoxingCourseRef course,
  ) async {
    _startRequestToken();
    final generation = _sessionGeneration;
    final courseKey = '${course.courseId}:${course.clazzId}';
    final middleUri =
        Uri.https('mooc1.chaoxing.com', '/visit/stucoursemiddle', {
          'courseid': course.courseId,
          'clazzid': course.clazzId,
          'ismooc2': '1',
          'v': '2',
          if (course.cpi != null && course.cpi!.isNotEmpty) 'cpi': course.cpi!,
        });
    final middleResp = await _courseGet(
      middleUri,
      generation: generation,
      requestKind: '课程入口',
    );
    if (generation != _sessionGeneration || _stopRequested) {
      throw const SyncReadException(
        SyncIssue(SyncIssueKind.cancelled, '已取消读取章节进度', stage: 'chapters'),
      );
    }
    final middleHtml = middleResp?.data?.toString() ?? '';
    final enc = ChaoxingAssignmentParser.hiddenValue(middleHtml, 'enc');
    final openc = ChaoxingAssignmentParser.hiddenValue(middleHtml, 'openc');
    final pageCpi = ChaoxingAssignmentParser.hiddenValue(middleHtml, 'cpi');
    if (enc == null || enc.isEmpty) {
      throw SyncReadException(
        SyncIssue(
          SyncIssueKind.schemaChanged,
          '${course.courseName} 未提供章节读取凭证',
          stage: 'chapters',
          courseKey: courseKey,
        ),
      );
    }
    final cpi = (pageCpi != null && pageCpi.isNotEmpty)
        ? pageCpi
        : (course.cpi ?? '');
    final chapterUri = Uri.https(
      'mooc2-ans.chaoxing.com',
      '/mooc2-ans/mycourse/studentcourse',
      {
        'courseid': course.courseId,
        'clazzid': course.clazzId,
        if (cpi.isNotEmpty) 'cpi': cpi,
        'enc': enc,
        if (openc != null && openc.isNotEmpty) 'openc': openc,
        'fromMiddle': '1',
        'ut': 's',
        't': '${_clock().millisecondsSinceEpoch}',
      },
    );
    final response = await _safeGet<dynamic>(
      chapterUri.toString(),
      headers: {'User-Agent': ChaoxingLocalClient.courseUserAgent},
      requestKind: '章节进度',
    );
    if (generation != _sessionGeneration || _stopRequested) {
      throw const SyncReadException(
        SyncIssue(SyncIssueKind.cancelled, '已取消读取章节进度', stage: 'chapters'),
      );
    }
    try {
      final snapshot = ChaoxingChapterParser.parse(
        response?.data?.toString() ?? '',
        course,
      );
      if (snapshot == null) {
        throw SyncReadException(
          SyncIssue(
            SyncIssueKind.schemaChanged,
            '${course.courseName} 章节目录结构无法识别',
            stage: 'chapters',
            courseKey: courseKey,
          ),
        );
      }
      return snapshot;
    } on StateError catch (e) {
      if (e.message == 'chapterAccessDenied') {
        throw SyncReadException(
          SyncIssue(
            SyncIssueKind.forbidden,
            '${course.courseName} 章节页暂不允许访问（签名校验未通过）',
            stage: 'chapters',
            courseKey: courseKey,
          ),
        );
      }
      rethrow;
    }
  }

  SyncSourceResult _formalSourceResult(
    List<Assignment> rows,
    int succeeded,
    int failed,
  ) {
    final verificationPaused =
        _deadlineReadsBlockedBy == SyncIssueKind.verificationRequired ||
        issues.any(
          (issue) =>
              issue.kind == SyncIssueKind.verificationRequired &&
              const {
                'courses',
                'coursePage',
                'work',
                'workList',
                'detail',
              }.contains(issue.stage),
        );
    return SyncSourceResult(
      source: 'courseWork',
      phase: failed == 0 && !verificationPaused
          ? SyncSourcePhase.success
          : succeeded > 0 || rows.isNotEmpty
          ? SyncSourcePhase.partial
          : SyncSourcePhase.failed,
      succeededCourses: succeeded,
      failedCourses: failed,
      recordCount: rows.length,
      unconfirmedCount: rows
          .where(
            (a) =>
                a.status == 'unknown' ||
                !a.deadlineTrusted ||
                a.deadlineReadFailed,
          )
          .length,
      detailUnconfirmedCount: detailUnconfirmedCount,
      reasonCodes: [
        if (failed > 0) 'listOrMetadataUnavailable',
        if (verificationPaused) 'verificationPaused',
      ],
    );
  }

  /// Enumerate the server course activity list independently of formal work.
  /// Preserve cached activities whose details could not be read.
  Future<_ClassroomRead> _fetchClassroomTasks(
    List<ChaoxingCourseRef> refs, {
    required int generation,
    int unreadCourses = 0,
    _SyncProgressTracker? progress,
    DateTime? quickReuseAt,
    _QuickRefreshReads? quickReads,
    Future<void>? pendingFormal,
    Future<void>? pendingExams,
  }) async {
    const stale = (
      rows: <Assignment>[],
      recognized: false,
      failedCourses: 0,
      failedCourseKeys: <String>{},
      sources: <SyncSourceResult>[],
    );
    if (!enableClassroomTasks) return stale;
    if (_verificationRequiredThisSync) {
      final unread = refs.length + unreadCourses;
      return (
        rows: const <Assignment>[],
        recognized: false,
        failedCourses: unread,
        failedCourseKeys: {
          for (final ref in refs) '${ref.courseId}:${ref.clazzId}',
        },
        sources: [
          for (final type in [35, 42, 77])
            _verificationPausedSource('classroomActivity:$type', unread),
          const SyncSourceResult(
            source: 'groupHistory',
            phase: SyncSourcePhase.notEnabled,
          ),
        ],
      );
    }
    bool isCurrent() {
      if (_stopRequested) {
        throw const SyncReadException(
          SyncIssue(SyncIssueKind.cancelled, '本次同步已取消'),
        );
      }
      return generation == _sessionGeneration;
    }

    bool blocks(SyncIssueKind kind) => const {
      SyncIssueKind.authExpired,
      SyncIssueKind.verificationRequired,
      SyncIssueKind.rateLimited,
    }.contains(kind);
    final rows = <Assignment>[];
    final success = {35: 0, 42: 0, 77: 0};
    final failedTypeCourseKeys = {
      35: <String>{},
      42: <String>{},
      77: <String>{},
    };
    final reasons = {35: <String>{}, 42: <String>{}, 77: <String>{}};
    if (unreadCourses > 0) {
      for (final type in [35, 42, 77]) {
        reasons[type]!.add('courseIdentityFailed');
      }
    }
    final blockedTypes = <int>{};
    final cachedActivitiesByKey = <String, Assignment>{
      for (final activity in previousAssignments.values)
        if (activity.isSupportedClassroomTask)
          activity.courseTaskKey!: activity,
    };
    SyncIssueKind? listBlockedBy;
    var stopClassroomWorkers = false;
    var stopIssueRecorded = false;
    var nextIndex = 0;
    final failedCourseKeys = <String>{};
    var recognized = refs.isEmpty && unreadCourses == 0;
    String? readUid() =>
        _readCookie('UID') ?? _readCookie('uid') ?? _readCookie('_uid');
    final uid = pendingFormal == null ? readUid() : null;
    Future<bool> readCourse(int index) async {
      if (!isCurrent()) return false;
      final course = refs[index];
      final courseKey = '${course.courseId}:${course.clazzId}';
      final courseProbe = _courseVerificationEntry(course);
      late final activityUid = pendingFormal == null ? uid : readUid();
      void markStoppedCourses() {
        stopClassroomWorkers = true;
        final unclaimedStart = quickReads == null ? index + 1 : nextIndex;
        final reason = listBlockedBy == SyncIssueKind.verificationRequired
            ? 'verificationPaused'
            : 'readStopped';
        for (final c in [course, ...refs.skip(unclaimedStart)]) {
          final key = '${c.courseId}:${c.clazzId}';
          failedCourseKeys.add(key);
          for (final type in [35, 42, 77]) {
            failedTypeCourseKeys[type]!.add(key);
            reasons[type]!.add(reason);
          }
        }
        if (!stopIssueRecorded) {
          stopIssueRecorded = true;
          issues.add(
            const SyncIssue(
              SyncIssueKind.partial,
              '部分课堂任务尚未读取，请稍后刷新',
              stage: 'classroom',
            ),
          );
        }
      }

      if (shouldStop?.call() == true || listBlockedBy != null) {
        markStoppedCourses();
        return false;
      }
      final ({
        List<({Assignment seed, bool canHydrate})> entries,
        Set<int> incompleteTypes,
      })
      activities;
      try {
        var skippedListByBlock = false;
        Future<Response<dynamic>?> readList() {
          if (stopClassroomWorkers || listBlockedBy != null) {
            skippedListByBlock = true;
            return Future.value(null);
          }
          return _safeGet<dynamic>(
            'https://mobilelearn.chaoxing.com/v2/apis/active/student/activelist',
            queryParameters: {
              'fid': 0,
              'courseId': course.courseId,
              'classId': course.clazzId,
              'showNotStartedActive': 0,
            },
            requestKind: '课堂活动列表',
            verificationProbe: courseProbe,
          );
        }

        final request = quickReads == null
            ? readList()
            : quickReads.runForSession(this, generation, readList);
        // Only the list request can get ahead of the formal pass. Its results
        // and any activity details still enter the existing progress stage.
        final response = pendingFormal == null
            ? await request
            : await request.whenComplete(() => pendingFormal);
        if (!isCurrent()) return false;
        if (skippedListByBlock) {
          markStoppedCourses();
          return false;
        }
        activities = _measureParse(
          '课堂活动列表',
          () => ChaoxingClassroomParser.readActivityList(
            ChaoxingRequestPolicy.decodeJsonPayload(response?.data),
            evidence: _evidence,
            observedAt: _clock(),
            courseId: course.courseId,
            clazzId: course.clazzId,
            courseName: course.courseName,
          ),
        );
        recognized =
            recognized ||
            activities.entries.isNotEmpty ||
            activities.incompleteTypes.length <
                ChaoxingClassroomParser.activityTypes.length;
      } catch (e) {
        if (e is SyncReadException && e.issue.kind == SyncIssueKind.cancelled) {
          rethrow;
        }
        if (!isCurrent()) return false;
        quickReads?.options.throwIfRestricted();
        final issue = _classroomIssue(e);
        issues.add(issue);
        if (blocks(issue.kind)) listBlockedBy = issue.kind;
        if (shouldStop?.call() == true) markStoppedCourses();
        for (final type in [35, 42, 77]) {
          failedTypeCourseKeys[type]!.add(courseKey);
          reasons[type]!.add('activityListFailed');
          if (issue.kind == SyncIssueKind.verificationRequired) {
            reasons[type]!.add('verificationPaused');
          }
        }
        failedCourseKeys.add(courseKey);
        return true;
      }
      if (activities.incompleteTypes.isNotEmpty) {
        issues.add(_classroomIssue(const FormatException('activityIdentity')));
        for (final type in activities.incompleteTypes) {
          reasons[type]!.add('activityIdentityFailed');
        }
      }
      for (final type in ChaoxingClassroomParser.activityTypes) {
        var complete = !activities.incompleteTypes.contains(type);
        final sourceCourseKey =
            '${course.courseId}:${course.clazzId}:classroomActivity:$type';
        try {
          final entries = activities.entries
              .where(
                (entry) =>
                    entry.seed.activityType == type &&
                    (entry.canHydrate ||
                        !cachedActivitiesByKey.containsKey(
                          entry.seed.courseTaskKey,
                        )),
              )
              .toList();
          if (listBlockedBy == SyncIssueKind.verificationRequired) {
            complete = false;
            reasons[type]!.add('verificationPaused');
          } else {
            progress?.addRows([
              for (final entry in entries) entry.seed,
            ], courseKey: sourceCourseKey);
          }
          if (!isCurrent()) return false;
          for (final (:seed, :canHydrate) in entries) {
            if (listBlockedBy == SyncIssueKind.verificationRequired) {
              // A paused source must not replace a cached row with an unread seed.
              progress?.discard(seed.id, courseKey: sourceCourseKey);
              if (!isCurrent()) return false;
              continue;
            }
            // courseTaskKey identifies the course, class and activity.
            final cached = cachedActivitiesByKey[seed.courseTaskKey];
            final cutoff = cached?.deadlineAt;
            Assignment? task;
            var personalIdentityUnavailable = false;
            progress?.attempt(seed.id);
            if (!isCurrent()) return false;
            if (blockedTypes.contains(type) || shouldStop?.call() == true) {
              complete = false;
              reasons[type]!.add('sourceReadStopped');
            } else if (canHydrate &&
                quickReuseAt != null &&
                cached != null &&
                cached.activityType == seed.activityType &&
                cached.title == seed.title &&
                // A restored backup can carry availability without a read.
                cached.lastSyncedAt.millisecondsSinceEpoch > 0 &&
                (cached.isCompleted ||
                    cached.availability == AssignmentAvailability.unavailable ||
                    (cached.status != 'unknown' &&
                        cached.deadlineTrusted &&
                        !cached.deadlineReadFailed &&
                        cutoff != null &&
                        quickReuseAt.difference(cutoff) >
                            const Duration(days: 7)))) {
              task = cached.copyWith(lastSyncedAt: quickReuseAt);
              _reusedWorkDetails++;
              final timing = SyncTimingRecorder.current;
              if (timing != null) timing.reusedClassroomTasks++;
            } else if (canHydrate) {
              try {
                task = await _hydrateClassroomTask(
                  seed,
                  uid: activityUid,
                  generation: generation,
                  expectedCpi: course.cpi,
                  verificationProbe: courseProbe,
                  quickReads: quickReads,
                );
                personalIdentityUnavailable = task == null;
              } catch (e) {
                if (e is SyncReadException &&
                    e.issue.kind == SyncIssueKind.cancelled) {
                  rethrow;
                }
                if (!isCurrent()) return false;
                quickReads?.options.throwIfRestricted();
                complete = false;
                reasons[type]!.add('personalDetailFailed');
                final issue = _classroomIssue(e);
                issues.add(issue);
                if (issue.kind == SyncIssueKind.verificationRequired) {
                  listBlockedBy = issue.kind;
                  reasons[type]!.add('verificationPaused');
                  progress?.discard(seed.id, courseKey: sourceCourseKey);
                  if (!isCurrent()) return false;
                  continue;
                } else if (issue.kind == SyncIssueKind.authExpired) {
                  // Same login, while already read formal results remain valid.
                  blockedTypes.addAll([35, 42, 77]);
                } else if (blocks(issue.kind)) {
                  blockedTypes.add(type);
                }
              }
            }
            if (!isCurrent()) return false;
            if (personalIdentityUnavailable) {
              complete = false;
              if (reasons[type]!.add('personalIdentityUnavailable')) {
                issues.add(
                  const SyncIssue(
                    SyncIssueKind.partial,
                    '本次未能确认分组任务的个人提交状态',
                    stage: 'classroom',
                  ),
                );
              }
            }
            if (task == null && cached != null) {
              progress?.discard(seed.id, courseKey: sourceCourseKey);
              if (!isCurrent()) return false;
              continue;
            }
            final observed = task ?? seed;
            rows.add(observed);
            progress?.resolve(seed.id, observed);
            if (!isCurrent()) return false;
          }
        } catch (e) {
          if (e is SyncReadException &&
              e.issue.kind == SyncIssueKind.cancelled) {
            rethrow;
          }
          if (!isCurrent()) return false;
          quickReads?.options.throwIfRestricted();
          complete = false;
          reasons[type]!.add('activityIdentityFailed');
          issues.add(_classroomIssue(e));
          progress?.retractCourse(sourceCourseKey);
          if (!isCurrent()) return false;
        }
        if (complete) {
          success[type] = success[type]! + 1;
        } else {
          failedTypeCourseKeys[type]!.add(courseKey);
          failedCourseKeys.add(courseKey);
        }
      }
      return true;
    }

    if (quickReads == null) {
      for (var index = 0; index < refs.length; index++) {
        if (!await readCourse(index)) break;
      }
    } else {
      Future<void> readCourses() async {
        while (!stopClassroomWorkers &&
            nextIndex < refs.length &&
            isCurrent()) {
          final index = nextIndex++;
          final keepReading = await readCourse(index);
          if (!keepReading) return;
        }
      }

      // Reserve one lane through the entire exam, account and notice chain.
      final workers = _QuickRefreshReads.maxConcurrent - (enableExams ? 1 : 0);
      final initialWorkers = [
        for (var i = 0; i < workers && i < refs.length; i++) readCourses(),
      ];
      await Future.wait([
        ...initialWorkers,
        if (pendingExams != null && refs.length > workers)
          // Either side can finish first. A failed worker closes admission
          // immediately while the outer wait still drains the running jobs.
          Future.any([
            Future.wait(initialWorkers, eagerError: true).then((_) => false),
            pendingExams.then((_) => true),
          ]).then((examsFinished) async {
            if (examsFinished) await readCourses();
          }),
      ]);
    }
    if (!isCurrent()) return stale;
    final failure = {
      for (final type in [35, 42, 77])
        type: unreadCourses + failedTypeCourseKeys[type]!.length,
    };
    return (
      rows: rows,
      recognized: recognized,
      failedCourses: failedCourseKeys.length + unreadCourses,
      failedCourseKeys: failedCourseKeys,
      sources: [
        for (final type in [35, 42, 77])
          SyncSourceResult(
            source: 'classroomActivity:$type',
            phase: failure[type] == 0
                ? SyncSourcePhase.success
                : success[type]! > 0 || rows.any((a) => a.activityType == type)
                ? SyncSourcePhase.partial
                : SyncSourcePhase.failed,
            succeededCourses: success[type]!,
            failedCourses: failure[type]!,
            recordCount: rows.where((a) => a.activityType == type).length,
            unconfirmedCount: rows
                .where(
                  (a) =>
                      a.activityType == type &&
                      (a.status == 'unknown' ||
                          !a.deadlineTrusted ||
                          a.availability == AssignmentAvailability.unknown),
                )
                .length,
            reasonCodes: reasons[type]!.toList(),
          ),
        const SyncSourceResult(
          source: 'groupHistory',
          phase: SyncSourcePhase.notEnabled,
        ),
      ],
    );
  }

  SyncIssue _classroomIssue(Object error) {
    final issue = error is SyncReadException ? error.issue : null;
    return SyncIssue(
      issue?.kind ??
          (error is ChaoxingAuthenticationException
              ? SyncIssueKind.authExpired
              : SyncIssueKind.schemaChanged),
      '部分课堂任务信息未能确认，请稍后刷新',
      stage: 'classroom',
      httpStatus:
          issue?.httpStatus ??
          (error is ChaoxingAuthenticationException ? error.httpStatus : null),
      retryAfter: issue?.retryAfter,
      retryAfterSeconds: issue?.retryAfterSeconds,
      circuitOpen: issue?.circuitOpen ?? false,
    );
  }

  /// Returns null when a group task's personal status cannot be read without UID.
  Future<Assignment?> _hydrateClassroomTask(
    Assignment seed, {
    required String? uid,
    required int generation,
    String? expectedCpi,
    Uri? verificationProbe,
    _QuickRefreshReads? quickReads,
  }) async {
    Future<Response<dynamic>?> readInLane(
      Future<Response<dynamic>?> Function() request,
    ) => quickReads == null
        ? request()
        : quickReads.runForSession(this, generation, request);

    if (seed.activityType == 77) {
      if (seed.submitUrl == null) {
        throw const FormatException('aiPracticeEntryMissing');
      }
      final page = await readInLane(
        () => _courseGet(
          Uri.parse(seed.submitUrl!),
          generation: generation,
          requestKind: 'AI实践',
          verificationProbe: verificationProbe,
        ),
      );
      if (generation != _sessionGeneration) return seed;
      final context = ChaoxingAiPracticeParser.pageContext(
        seed,
        page?.data?.toString() ?? '',
        uid: uid,
        expectedCpi: expectedCpi,
      );
      final response = await readInLane(
        () => _safeGet<dynamic>(
          'https://mooc2-ans.chaoxing.com/mooc2-ans/ai-evaluate/v2/answer/load-data',
          queryParameters: context,
          requestKind: 'AI实践',
          verificationProbe: verificationProbe,
        ),
      );
      if (generation != _sessionGeneration) return seed;
      return ChaoxingAiPracticeParser.personal(
        seed,
        ChaoxingRequestPolicy.decodeJsonPayload(response?.data),
        context,
      );
    }
    final kind = seed.activityType == 35 ? '个人分组任务' : '随堂练习';
    Future<dynamic> read(String path, Map<String, dynamic> parameters) async {
      final response = await readInLane(
        () => _safeGet<dynamic>(
          'https://mobilelearn.chaoxing.com$path',
          queryParameters: parameters,
          requestKind: kind,
          verificationProbe: verificationProbe,
        ),
      );
      if (generation != _sessionGeneration) return null;
      return ChaoxingRequestPolicy.decodeJsonPayload(response?.data);
    }

    final q = {'activeId': seed.activityId!};
    if (seed.activityType == 35) {
      final metadataPayload = await read(
        '/v2/apis/taskStu/getActiveInfoForMe',
        {...q, 'fid': 0, 'courseId': seed.courseId!},
      );
      if (generation != _sessionGeneration) return seed;
      final metadata = ChaoxingClassroomParser.taskMetadata(
        metadataPayload,
        seed,
      );
      if (ChaoxingClassroomParser.isUnavailable(metadata)) {
        return ChaoxingClassroomParser.unavailable(seed);
      }
      if (uid == null || uid.trim().isEmpty) return null;
      final results = await Future.wait([
        read('/v2/apis/task/getTaskActiveInfo', q),
        read('/v2/apis/taskStu/getMyGroupInfo', {...q, 'puid': uid}),
      ]);
      if (generation != _sessionGeneration) return seed;
      return _measureParse(
        kind,
        () => ChaoxingClassroomParser.parseTask(
          seed,
          metadata: metadata,
          detailPayload: results[0],
          personalPayload: results[1],
          currentUid: uid,
        ),
      );
    }
    final results = await Future.wait([
      read('/v2/apis/quiz/quizDetail2', {
        ...q,
        'moreClassAttendEnc': '',
        'DB_STRATEGY': 'PRIMARY_KEY',
        'STRATEGY_PARA': 'activeId',
      }),
      read('/v2/apis/studentQuestion/getAnswerResult', q),
    ]);
    if (generation != _sessionGeneration) return seed;
    return _measureParse(
      kind,
      () => ChaoxingClassroomParser.parseQuiz(
        seed,
        detailPayload: results[0],
        answerPayload: results[1],
        currentUid: uid,
      ),
    );
  }

  Uri _courseVerificationEntry(ChaoxingCourseRef course) =>
      Uri.https('mooc1.chaoxing.com', '/visit/stucoursemiddle', {
        'courseid': course.courseId,
        'clazzid': course.clazzId,
        if (course.cpi != null) 'cpi': course.cpi!,
        'ismooc2': '1',
        'v': '2',
      });

  Future<List<Assignment>?> _fetchCourseWork(
    ChaoxingCourseRef course, {
    required int generation,
    _SyncProgressTracker? progress,
    _CourseWorkSync? sync,
    _QuickRefreshReads? quickReads,
    String? targetAssignmentId,
    String? targetCourseTaskKey,
    bool useV3Hint = false,
    void Function()? resolveEntryProbe,
  }) async {
    final courseUri = _courseVerificationEntry(course);
    _courseVerificationProbe = courseUri;
    Future<Response<dynamic>?> readPage(
      Uri uri, {
      Map<String, String>? conditionalHeaders,
    }) {
      Future<Response<dynamic>?> read() => _courseGet(
        uri,
        generation: generation,
        verificationProbe: courseUri,
        conditionalHeaders: conditionalHeaders,
      );
      return quickReads == null
          ? read()
          : quickReads.runForSession(this, generation, read);
    }

    Future<List<Assignment>> readV3({void Function()? onList}) =>
        _fetchV3FormalHomework(
          course,
          generation: generation,
          progress: progress,
          verificationProbe: courseUri,
          sync: sync,
          quickReads: quickReads,
          targetAssignmentId: targetAssignmentId,
          targetCourseTaskKey: targetCourseTaskKey,
          onList: onList,
        );
    final force = _syncReadOptions[this]?.forceDetailRevalidation == true;
    if (!force && (_v3FormalApiConfirmed || useV3Hint)) {
      try {
        return await readV3(onList: resolveEntryProbe);
      } on SyncReadException catch (error) {
        if (quickReads == null ||
            quickReads.options.parallelAutomatic ||
            error.issue.kind != SyncIssueKind.schemaChanged ||
            error.issue.httpStatus == 304) {
          rethrow;
        }
        if (generation != _sessionGeneration) return null;
        _v3FormalApiConfirmed = false;
        _v3FormalHintUpdate = (confirmedAt: null);
      }
    }
    final middle = await readPage(courseUri);
    if (generation != _sessionGeneration) return null;
    final middlePage = _measureParse('课程入口', () {
      final html = middle?.data?.toString() ?? '';
      return (
        html: html,
        workEnc: ChaoxingAssignmentParser.hiddenValue(html, 'workEnc'),
        openc: ChaoxingAssignmentParser.hiddenValue(html, 'openc'),
        stuenc: ChaoxingAssignmentParser.hiddenValue(html, 'enc'),
      );
    });
    final html = middlePage.html;
    if (html.contains('没有此页面访问权限')) {
      throw SyncReadException(
        SyncIssue(
          SyncIssueKind.forbidden,
          '学习通未允许访问此课程',
          stage: 'coursePage',
          httpStatus: middle?.statusCode,
        ),
      );
    }
    final workEnc = middlePage.workEnc;
    if (_debugMode) {
      _logDebug(
        '[SyncCourse] status=${middle?.statusCode} signed=${workEnc?.isNotEmpty == true} vue=${html.contains('/mooc2-ans-vue/')}',
      );
    }
    Future<Uri?> readNavigation() => _fetchNavigationWorkUri(
      course,
      generation: generation,
      verificationProbe: courseUri,
    );
    final navigationUri =
        (workEnc == null || workEnc.isEmpty) && html.contains('/mooc2-ans-vue/')
        ? await (quickReads == null
              ? readNavigation()
              : quickReads.runForSession(this, generation, readNavigation))
        : null;
    if (generation != _sessionGeneration) return null;
    if ((workEnc == null || workEnc.isEmpty) && navigationUri == null) {
      final isVue =
          html.contains('/mooc2-ans-vue/') ||
          _ExamCollection._isVueExamCoursePath(middle?.realUri.path ?? '');
      if (middle?.statusCode == 200 && isVue) {
        _sessionVueExamCourses.add('${course.courseId}:${course.clazzId}');
      }
      if (isVue || middle?.statusCode == 200) {
        try {
          final work = await readV3(
            onList: () {
              if (isVue && generation == _sessionGeneration) {
                _v3FormalApiConfirmed = true;
                _v3FormalHintUpdate = (confirmedAt: _clock().toUtc());
              }
              resolveEntryProbe?.call();
            },
          );
          if (generation != _sessionGeneration) return null;
          return work;
        } on SyncReadException catch (error) {
          if (isVue || error.issue.kind != SyncIssueKind.schemaChanged) {
            rethrow;
          }
        }
      }
      throw SyncReadException(
        SyncIssue(
          SyncIssueKind.schemaChanged,
          '课程页未生成作业读取凭证，可在应用内检查访问',
          stage: 'coursePage',
          httpStatus: middle?.statusCode,
        ),
      );
    }
    final uri =
        navigationUri ??
        Uri.https('mooc1.chaoxing.com', '/mooc2/work/list', {
          'courseId': course.courseId,
          'classId': course.clazzId,
          if (course.cpi != null) 'cpi': course.cpi!,
          'ut': 's',
          'enc': workEnc!,
          'openc': middlePage.openc ?? '',
          'stuenc': middlePage.stuenc ?? '',
          'isdisplaytable': '2',
          't': _clock().millisecondsSinceEpoch.toString(),
        });
    resolveEntryProbe?.call();
    final resource = navigationUri == null
        ? uri.replace(queryParameters: {...uri.queryParameters}..remove('t'))
        : uri;
    final conditionalHeaders =
        sync?.conditionalHeaders(resource) ?? const <String, String>{};
    final list = await readPage(uri, conditionalHeaders: conditionalHeaders);
    if (generation != _sessionGeneration || _stopRequested) return null;
    if (list?.statusCode == 304) {
      final cached = sync?.reuseNotModified(conditionalHeaders);
      if (cached == null) throw _unexpectedWorkList304();
      progress?.addRows(cached);
      return cached;
    }
    final parseWatch = Stopwatch()..start();
    final List<Assignment>? parsed;
    try {
      parsed = await ChaoxingAssignmentParser.parseSignedWorkListAsync(
        list?.data?.toString() ?? '',
        courseId: course.courseId,
        clazzId: course.clazzId,
        courseName: course.courseName,
        baseUri: uri,
      );
    } catch (_) {
      if (generation != _sessionGeneration || _stopRequested) return null;
      _recordParse('作业列表', parseWatch.elapsedMilliseconds, failed: true);
      rethrow;
    }
    if (generation != _sessionGeneration || _stopRequested) return null;
    _recordParse('作业列表', parseWatch.elapsedMilliseconds);
    if (parsed == null) {
      _noteParseFailure('作业列表');
      return null;
    }
    if (quickReads != null &&
        !quickReads.options.parallelAutomatic &&
        !quickReads.options.forceDetailRevalidation &&
        middle?.statusCode == 200) {
      final entryUri = middle!.realUri;
      bool matchesEntryIdentity(Set<String> keys, String expected) {
        final values = entryUri.queryParametersAll.entries
            .where((entry) => keys.contains(entry.key.toLowerCase()))
            .expand((entry) => entry.value)
            .toSet();
        return values.length == 1 && values.contains(expected);
      }

      if (entryUri.scheme == 'https' &&
          entryUri.host == 'mooc2-ans.chaoxing.com' &&
          entryUri.port == 443 &&
          entryUri.userInfo.isEmpty &&
          !entryUri.hasFragment &&
          _ExamCollection._isVueExamCoursePath(entryUri.path) &&
          matchesEntryIdentity(
            ChaoxingParamHelper.courseIdKeys,
            course.courseId,
          ) &&
          matchesEntryIdentity(
            ChaoxingParamHelper.examClazzIdKeys,
            course.clazzId,
          ) &&
          ChaoxingAssignmentParser.hiddenValue(html, 'examEnc')?.isNotEmpty !=
              true) {
        quickReads.vueEntriesWithoutExamCredentials.add(
          SyncScopeSelection.courseKeyOf(course),
        );
      }
    }
    if (targetAssignmentId != null || targetCourseTaskKey != null) {
      final targeted = parsed
          .where(
            (row) =>
                row.id == targetAssignmentId ||
                (targetCourseTaskKey != null &&
                    row.courseTaskKey == targetCourseTaskKey),
          )
          .toList();
      if (targeted.length != 1) return const [];
      return _hydrateWorkDeadlines(
        targeted,
        generation: generation,
        verificationProbe: courseUri,
        readStartTimes: () async => (await _readV3FormalHomework(
          course,
          generation: generation,
          requestKind: '截止时间佐证',
          verificationProbe: courseUri,
          targetAssignmentId: targetAssignmentId,
          targetCourseTaskKey: targetCourseTaskKey,
        )).starts,
      );
    }
    progress?.addRows(parsed);
    if (list != null && list.realUri == uri) {
      sync?.observeValidators(resource, list);
    }
    return _hydrateWorkDeadlines(
      parsed,
      generation: generation,
      progress: progress,
      sync: sync,
      quickReads: quickReads,
      verificationProbe: courseUri,
      readStartTimes: () async => (await _readV3FormalHomework(
        course,
        generation: generation,
        requestKind: '截止时间佐证',
        verificationProbe: courseUri,
        quickReads: quickReads,
      )).starts,
    );
  }

  Future<List<Assignment>> _hydrateWorkDeadlines(
    List<Assignment> rows, {
    required int generation,
    _SyncProgressTracker? progress,
    _CourseWorkSync? sync,
    _QuickRefreshReads? quickReads,
    Uri? verificationProbe,
    Map<String, DateTime> starts = const {},
    Future<Map<String, DateTime>> Function()? readStartTimes,
  }) async {
    final result = List<Assignment?>.filled(rows.length, null);
    var startTimes = starts;
    var startTimesRequested = false;
    progress?.beginDetails(rows);
    Future<Assignment?> readRow(
      Assignment item, {
      Future<void>? previousResolution,
    }) async {
      if (generation != _sessionGeneration) return null;
      final anchoredStart = startTimes[item.id];
      if (item.availableFromAt == null && anchoredStart != null) {
        item = item.copyWith(availableFromAt: anchoredStart);
      }
      final prior = previousAssignments[item.id];
      final completedDeadlineKnown =
          item.deadlineAt != null && item.deadlineTrusted;
      final priorDeadlineKnown = prior?.deadlineTrusted == true;
      // Legacy single-item and historical reads retain their existing shortcut.
      // A foreground or background scan reuses only its validated watermark.
      if (sync == null &&
          item.isCompleted &&
          (completedDeadlineKnown || priorDeadlineKnown)) {
        final completed = item.copyWith(
          deadlineAt: item.deadlineAt ?? prior?.deadlineAt,
          deadlineTrusted:
              item.deadlineAt != null || prior?.deadlineTrusted == true,
          deadlineReadFailed: false,
          deadlineRawText: item.deadlineAt != null
              ? item.deadlineRawText
              : prior?.deadlineRawText,
        );
        progress?.replace(completed);
        return completed;
      }
      final canFetchDetail =
          item.submitUrl != null && item.submitUrl!.isNotEmpty;
      final revalidate =
          sync?.forceDetailRevalidation == true && canFetchDetail;
      if (!revalidate) {
        final cached = sync?.reuseDetail(item);
        if (cached != null) {
          progress?.resolve(cached.id, cached);
          return cached;
        }
      }
      final validateQuickDetail = sync?.quickManual == true && canFetchDetail;
      final priorConflictsWithListDeadline =
          completedDeadlineKnown &&
          prior != null &&
          prior.deadlineTrusted &&
          !prior.deadlineReadFailed &&
          prior.deadlineAt != null &&
          prior.deadlineAt != item.deadlineAt &&
          canFetchDetail;
      if (priorConflictsWithListDeadline) {
        _evidence.add('reschedule', 'listConflict');
      }
      if (completedDeadlineKnown &&
          !revalidate &&
          !validateQuickDetail &&
          !priorConflictsWithListDeadline) {
        progress?.replace(item);
        return item;
      }
      DeadlineEvidence evidence = const DeadlineEvidence();
      String? detailStatus;
      SyncIssue? failure;
      bool isUnconfirmedDeadline() =>
          evidence.deadlineAt == null &&
          !evidence.noLimit &&
          !evidence.notOpen &&
          !evidence.startOnly;
      var skippedByBlock = false;
      if (_deadlineReadsBlockedBy == null) {
        progress?.attempt(item.id);
        final watch = Stopwatch()..start();
        try {
          Future<Response<dynamic>?> readDetail() {
            if (_deadlineReadsBlockedBy != null) {
              skippedByBlock = true;
              return Future.value(null);
            }
            return _courseGet(
              Uri.parse(item.submitUrl!),
              generation: generation,
              verificationProbe: verificationProbe,
            );
          }

          final response = quickReads == null
              ? await readDetail()
              : await quickReads.runForSession(this, generation, readDetail);
          if (!skippedByBlock) {
            if (previousResolution != null) {
              await previousResolution;
              _syncReadOptions[this]?.throwIfRestricted();
            }
            if (generation != _sessionGeneration) {
              progress?.clearPending();
              return null;
            }
            final detail = _measureParse('作业详情', () {
              final body = response?.data?.toString() ?? '';
              if (body.contains('没有此页面访问权限')) {
                throw SyncReadException(
                  SyncIssue(
                    SyncIssueKind.forbidden,
                    '学习通未允许访问此作业详情',
                    httpStatus: response?.statusCode,
                    stage: 'detail',
                  ),
                );
              }
              return (
                body: body,
                evidence: ChaoxingAssignmentParser.readDetailDeadline(
                  body,
                  startedAt: startTimes[item.id],
                ),
              );
            });
            evidence = detail.evidence;
            if (revalidate) detailStatus = _readFormalDetailStatus(detail.body);
            if ((evidence.missingYear ||
                    (evidence.availableFromAt == null &&
                        evidence.availableFromText != null)) &&
                startTimes[item.id] == null &&
                !startTimesRequested &&
                readStartTimes != null) {
              // Signed HTML lists omit absolute starts. Read the formal API only
              // when needed; its validated course/class/work identity supplies an
              // anchor, never a replacement list or status. The detail parser
              // still requires the displayed start to match to the minute.
              startTimesRequested = true;
              startTimes = await readStartTimes();
              if (generation != _sessionGeneration) {
                progress?.clearPending();
                return null;
              }
              if (startTimes[item.id] != null) {
                item = item.copyWith(
                  availableFromAt: item.availableFromAt ?? startTimes[item.id],
                );
                evidence = _measureParse(
                  '作业详情',
                  () => ChaoxingAssignmentParser.readDetailDeadline(
                    detail.body,
                    startedAt: startTimes[item.id],
                  ),
                );
              }
            }
            if (_debugMode) {
              _logDebug(
                '[DeadlineRead] status=${response?.statusCode} bytes=${detail.body.length} startAnchor=${startTimes.containsKey(item.id)} exact=${evidence.deadlineAt != null} noLimit=${evidence.noLimit} missingYear=${evidence.missingYear} notOpen=${evidence.notOpen} startOnly=${evidence.startOnly}',
              );
            }
            if (isUnconfirmedDeadline()) {
              _noteParseFailure('作业详情');
              failure = SyncIssue(
                SyncIssueKind.schemaChanged,
                evidence.missingYear ? '作业详情只提供月日，截止年份待确认' : '作业详情未提供可识别的截止信息',
                stage: 'detail',
                courseKey: item.courseKey,
                assignmentId: item.id,
                httpStatus: response?.statusCode,
                elapsedMs: watch.elapsedMilliseconds,
              );
            }
          }
        } on ChaoxingAuthenticationException {
          if (sync?.quickManual == true) rethrow;
          // The list has already been read successfully. Save those rows and
          // ask for reauthentication instead of discarding this sync's data.
          _deadlineReadsBlockedBy = SyncIssueKind.authExpired;
          failure = SyncIssue(
            SyncIssueKind.authExpired,
            '作业详情登录已失效，请重新登录',
            stage: 'detail',
            courseKey: item.courseKey,
            assignmentId: item.id,
            elapsedMs: watch.elapsedMilliseconds,
          );
        } on SyncReadException catch (e) {
          if (e.issue.kind == SyncIssueKind.cancelled) rethrow;
          _syncReadOptions[this]?.throwIfRestricted();
          if (generation != _sessionGeneration) {
            progress?.clearPending();
            return null;
          }
          failure = SyncIssue(
            e.issue.kind,
            e.issue.message,
            stage: 'detail',
            courseKey: item.courseKey,
            assignmentId: item.id,
            httpStatus: e.issue.httpStatus,
            retryAfter: e.issue.retryAfter,
            retryAfterSeconds: e.issue.retryAfterSeconds,
            circuitOpen: e.issue.circuitOpen,
            elapsedMs: watch.elapsedMilliseconds,
          );
          if (e.issue.kind == SyncIssueKind.verificationRequired) {
            _deadlineReadsBlockedBy = e.issue.kind;
          }
        }
      }
      final readFailed = failure != null || isUnconfirmedDeadline();
      if (readFailed) {
        detailUnconfirmedCount++;
        if (item.courseKey != null) {
          _detailUnconfirmedCourseKeys.add(item.courseKey!);
        }
      }
      if (failure != null) issues.add(failure);
      final startEvidenceConflict = evidence.startEvidenceConflict;
      if (startEvidenceConflict) _evidence.add('reschedule', 'startConflict');
      if (evidence.missingYear) _evidence.add('reschedule', 'missingYr');
      final retained = !evidence.noLimit && evidence.deadlineAt == null
          ? (priorConflictsWithListDeadline ||
                    (validateQuickDetail && priorDeadlineKnown && readFailed))
                ? prior
                : completedDeadlineKnown
                ? item
                : !readFailed && priorDeadlineKnown
                ? prior
                : null
          : null;
      final keepTrustedPriorDeadline =
          retained != null && retained == prior && readFailed;
      if (keepTrustedPriorDeadline) {
        sync?.markDetailRevalidationFailed(item.id);
      }
      final retainedDeadline = retained?.deadlineAt;
      final rawText = evidence.missingYear
          ? '${evidence.rawText}（年份待确认）'
          : retained?.deadlineRawText ?? evidence.rawText;
      final resolved = item.copyWith(
        status: validateQuickDetail && item.status != 'unknown'
            ? item.status
            : detailStatus,
        deadlineAt: evidence.deadlineAt ?? retainedDeadline,
        clearDeadlineAt: evidence.noLimit,
        deadlineTrusted:
            evidence.deadlineAt != null ||
            retainedDeadline != null ||
            evidence.noLimit,
        deadlineReadFailed: readFailed && !keepTrustedPriorDeadline,
        deadlineRawText: rawText,
        clearDeadlineRawText: rawText == null,
        availableFromAt: startEvidenceConflict
            ? null
            : evidence.availableFromAt ?? startTimes[item.id],
        clearAvailableFromAt: startEvidenceConflict,
        availableFromText: evidence.availableFromText,
      );
      progress?.resolve(item.id, resolved);
      return resolved;
    }

    var nextRow = 0;
    Future<void>? lastResolution;
    Future<void> readRows({bool orderResolutions = false}) async {
      while (nextRow < rows.length && generation == _sessionGeneration) {
        final index = nextRow++;
        final previousResolution = lastResolution;
        final resolution = orderResolutions ? Completer<void>() : null;
        if (resolution != null) {
          lastResolution = previousResolution == null
              ? resolution.future
              : previousResolution.then((_) => resolution.future);
        }
        try {
          result[index] = await readRow(
            rows[index],
            previousResolution: previousResolution,
          );
        } finally {
          resolution?.complete();
        }
      }
    }

    if (quickReads == null ||
        quickReads.options.forceDetailRevalidation ||
        quickReads.options.parallelAutomatic) {
      await readRows();
    } else {
      await Future.wait([
        for (
          var worker = 0;
          worker < _QuickRefreshReads.maxConcurrent && worker < rows.length;
          worker++
        )
          readRows(orderResolutions: readStartTimes != null),
      ]);
    }
    if (generation != _sessionGeneration) return const [];
    final hydrated = result.whereType<Assignment>().toList();
    sync?.record(rows, hydrated);
    return hydrated;
  }

  // fanyav3 obtains its signed navigation from this first-party endpoint.
  // Only follow the formal homework page, with the same course/class identity.
  Future<Uri?> _fetchNavigationWorkUri(
    ChaoxingCourseRef course, {
    required int generation,
    Uri? verificationProbe,
  }) async {
    final response = await _safeGet<dynamic>(
      'https://mooc2-ans.chaoxing.com/mooc2-ans/coursemanagev3/stu-base-info',
      queryParameters: {
        'courseId': course.courseId,
        'clazzId': course.clazzId,
        if (course.cpi != null) 'cpi': course.cpi!,
      },
      headers: {'User-Agent': ChaoxingLocalClient.courseUserAgent},
      verificationProbe: verificationProbe,
    );
    if (generation != _sessionGeneration) return null;
    final payload = _measureParse(
      '课程导航',
      () => ChaoxingRequestPolicy.decodeJsonPayload(response?.data),
    );
    Uri? findWork(dynamic node) {
      if (node is List) {
        for (final child in node) {
          final found = findWork(child);
          if (found != null) return found;
        }
      } else if (node is Map) {
        final link = node['linkUrl'];
        if (link is String) {
          var target = Uri.tryParse(link.replaceAll('&amp;', '&'));
          if (target != null) {
            target = Uri.https(
              'mooc2-ans.chaoxing.com',
              '/',
            ).resolveUri(target);
            if (target.scheme == 'http' &&
                target.host.endsWith('.chaoxing.com')) {
              target = target.replace(scheme: 'https', port: 443);
            }
            final q = target.queryParameters;
            if (target.scheme == 'https' &&
                target.host.endsWith('.chaoxing.com') &&
                const [
                  '/mooc2/work/list',
                  '/mooc-ans/work/list',
                ].contains(target.path) &&
                ChaoxingParamHelper.singleQueryValue(
                      target,
                      ChaoxingParamHelper.courseIdKeys,
                    ) ==
                    course.courseId &&
                ChaoxingParamHelper.singleQueryValue(
                      target,
                      ChaoxingParamHelper.clazzIdKeys,
                    ) ==
                    course.clazzId &&
                q['enc']?.isNotEmpty == true) {
              return target;
            }
          }
        }
        for (final key in [
          'navigationList',
          'courseNavigationListV3',
          'children',
        ]) {
          final found = findWork(node[key]);
          if (found != null) return found;
        }
      }
      return null;
    }

    final uri = _measureParse(
      '课程导航',
      () => payload is Map && payload['status'] == true
          ? findWork(payload)
          : null,
    );
    if (_debugMode) {
      _logDebug(
        '[SyncNavigation] status=${response?.statusCode} formalWorkLink=${uri != null}',
      );
      final paths = <String>[];
      void shape(dynamic n) {
        if (n is List) {
          for (final child in n) {
            shape(child);
          }
        }
        if (n is Map) {
          final linkUrl = n['linkUrl'];
          if (linkUrl is String) {
            final u = Uri.tryParse(linkUrl);
            if (u != null) {
              paths.add(
                u.path
                    .split('/')
                    .map(
                      (s) =>
                          RegExp(r'^[a-zA-Z][a-zA-Z0-9._-]{0,32}$').hasMatch(s)
                          ? s
                          : '*',
                    )
                    .join('/'),
              );
            }
          }
          for (final key in [
            'navigationList',
            'courseNavigationListV3',
            'children',
            'data',
          ]) {
            shape(n[key]);
          }
        }
      }

      shape(payload);
      _logDebug(
        '[SyncNavShape] ok=${payload is Map ? payload['status'] : null} paths=${paths.join(',')}',
      );
    }
    return uri;
  }

  // fanyav3 fetches homework separately from its exam and activity APIs.
  Future<List<Assignment>> _fetchV3FormalHomework(
    ChaoxingCourseRef course, {
    required int generation,
    _SyncProgressTracker? progress,
    Uri? verificationProbe,
    _CourseWorkSync? sync,
    _QuickRefreshReads? quickReads,
    String? targetAssignmentId,
    String? targetCourseTaskKey,
    void Function()? onList,
  }) async {
    final list = await _readV3FormalHomework(
      course,
      generation: generation,
      progress: progress,
      verificationProbe: verificationProbe,
      sync: sync,
      quickReads: quickReads,
      targetAssignmentId: targetAssignmentId,
      targetCourseTaskKey: targetCourseTaskKey,
    );
    if (generation != _sessionGeneration) return const [];
    onList?.call();
    if (sync?.reusedList == true) return list.rows;
    return _hydrateWorkDeadlines(
      list.rows,
      generation: generation,
      starts: list.starts,
      progress: progress,
      sync: sync,
      quickReads: quickReads,
      verificationProbe: verificationProbe,
    );
  }

  bool _matchesOptionalWorkIdentity(
    Uri uri,
    Set<String> keys,
    String expected,
  ) {
    final value = ChaoxingParamHelper.singleQueryValue(uri, keys);
    return value == expected ||
        (value == null && !ChaoxingParamHelper.hasAnyQueryValue(uri, keys));
  }

  Future<({List<Assignment> rows, Map<String, DateTime> starts})>
  _readV3FormalHomework(
    ChaoxingCourseRef course, {
    required int generation,
    _SyncProgressTracker? progress,
    String requestKind = '作业列表',
    Uri? verificationProbe,
    _CourseWorkSync? sync,
    _QuickRefreshReads? quickReads,
    String? targetAssignmentId,
    String? targetCourseTaskKey,
  }) async {
    final result = <Assignment>[];
    final starts = <String, DateTime>{};
    final seen = <String>{};
    final courseKey = '${course.courseId}:${course.clazzId}';
    try {
      for (var page = 1; page <= 100; page++) {
        final resource =
            Uri.https('mooc1.chaoxing.com', '/mooc-ans/work/api/task', {
              'courseId': course.courseId,
              'classId': course.clazzId,
              'pageNum': '$page',
              'pageSize': '100',
            });
        final conditionalHeaders = page == 1
            ? sync?.conditionalHeaders(resource) ?? const <String, String>{}
            : const <String, String>{};
        Future<Response<dynamic>?> readPage() => _safeGet<dynamic>(
          resource.toString(),
          requestKind: requestKind,
          verificationProbe: verificationProbe,
          headers: {
            'User-Agent': ChaoxingLocalClient.courseUserAgent,
            ...conditionalHeaders,
          },
        );
        final response = quickReads == null
            ? await readPage()
            : await quickReads.runForSession(this, generation, readPage);
        if (generation != _sessionGeneration) {
          progress?.retractCourse(courseKey);
          return (
            rows: const <Assignment>[],
            starts: const <String, DateTime>{},
          );
        }
        if (response?.statusCode == 304) {
          final cached = sync?.reuseNotModified(conditionalHeaders);
          if (cached == null) throw _unexpectedWorkList304();
          progress?.addRows(cached, courseKey: courseKey);
          return (rows: cached, starts: starts);
        }
        final pageRows = <Assignment>[];
        final pageResult = _measureParse('作业列表', () {
          final payload = ChaoxingRequestPolicy.decodeJsonPayload(
            response?.data,
          );
          if (payload is! Map ||
              payload['status'] != true ||
              payload['data'] is! List) {
            throw SyncReadException(
              SyncIssue(
                SyncIssueKind.schemaChanged,
                '正式作业接口响应无法识别',
                stage: 'workList',
                httpStatus: response?.statusCode,
              ),
            );
          }
          final rows = payload['data'] as List;
          final total = int.tryParse('${payload['total']}');
          if (total == null ||
              total < 0 ||
              result.length + rows.length > total) {
            throw const SyncReadException(
              SyncIssue(
                SyncIssueKind.schemaChanged,
                '正式作业总数与分页不匹配',
                stage: 'workList',
              ),
            );
          }
          if (_debugMode) {
            _logDebug(
              '[SyncFormal] status=${response?.statusCode} page=$page rows=${rows.length} total=$total',
            );
          }
          for (final row in rows) {
            if (row is! Map ||
                row['title'] is! String ||
                (row['title'] as String).trim().isEmpty) {
              throw const SyncReadException(
                SyncIssue(
                  SyncIssueKind.schemaChanged,
                  '正式作业条目不完整',
                  stage: 'workList',
                ),
              );
            }
            var url = Uri.tryParse(
              '${row['taskUrl'] ?? ''}'.replaceAll('&amp;', '&'),
            );
            if (url != null &&
                url.scheme == 'http' &&
                url.host.endsWith('.chaoxing.com')) {
              url = url.replace(scheme: 'https', port: 443);
            }
            final id = url == null
                ? null
                : ChaoxingParamHelper.singleQueryValue(
                    url,
                    ChaoxingParamHelper.workIdKeys,
                  );
            if (url == null ||
                url.scheme != 'https' ||
                !url.host.endsWith('.chaoxing.com') ||
                id == null ||
                id.isEmpty ||
                !url.path.contains('/work/') ||
                !_matchesOptionalWorkIdentity(
                  url,
                  ChaoxingParamHelper.courseIdKeys,
                  course.courseId,
                ) ||
                !_matchesOptionalWorkIdentity(
                  url,
                  ChaoxingParamHelper.clazzIdKeys,
                  course.clazzId,
                )) {
              throw const SyncReadException(
                SyncIssue(
                  SyncIssueKind.schemaChanged,
                  '正式作业详情身份无法确认',
                  stage: 'workList',
                ),
              );
            }
            if (!seen.add(id)) {
              throw const SyncReadException(
                SyncIssue(
                  SyncIssueKind.schemaChanged,
                  '正式作业分页重复，请稍后重试',
                  stage: 'workList',
                ),
              );
            }
            _evidence.recordPublishKeys(row, activity: false, at: _clock());
            final status = int.tryParse('${row['stuStatus']}');
            final evaluation = int.tryParse('${row['evaluation'] ?? 0}') ?? 0;
            // An explicit returned status is actionable even when the teacher
            // has already evaluated the previous submission. The evaluation
            // flag must not hide the student's need to resubmit.
            final state = status == 5
                ? 'returned'
                : evaluation != 0
                ? (status == 4 ? 'completed' : 'unknown')
                : switch (status) {
                    0 || 1 || 2 => 'pending',
                    3 => 'reviewing',
                    4 => 'completed',
                    5 => 'returned',
                    _ => 'unknown',
                  };
            final rawEnd = row['endTime'];
            final end = int.tryParse('$rawEnd');
            final start = int.tryParse('${row['startTime']}');
            if (start != null &&
                start >= 946684800000 &&
                start <= 4102444800000) {
              starts['cx:work:${course.courseId}:${course.clazzId}:$id'] =
                  DateTime.fromMillisecondsSinceEpoch(start);
            }
            final trusted =
                end != null && (end >= 946684800000 && end <= 4102444800000);
            pageRows.add(
              Assignment(
                id: 'cx:work:${course.courseId}:${course.clazzId}:$id',
                courseName: course.courseName,
                title: (row['title'] as String).trim(),
                deadlineAt: trusted && end > 0
                    ? DateTime.fromMillisecondsSinceEpoch(end)
                    : null,
                deadlineTrusted: trusted,
                deadlineRawText:
                    sync != null && (rawEnd is String || rawEnd is num)
                    ? rawEnd.toString()
                    : (trusted ? end.toString() : null),
                // endTime=0 is not a confirmed no-deadline value. Keep the
                // observation untrusted so the same work's detail page can
                // resolve it, including for already-submitted rows.
                deadlineReadFailed: !trusted,
                requirementsText: '',
                status: state,
                submitUrl: url.toString(),
                lastSyncedAt: _clock(),
              ),
            );
          }
          return (rowCount: rows.length, total: total);
        });
        result.addAll(pageRows);
        // Identity, shape, duplicate, and cumulative total checks for this
        // page have passed. Publish only after them so a later failed page can
        // retract this course's rows without touching other courses or the
        // formal repository.
        if (pageRows.isNotEmpty) {
          progress?.addRows(pageRows, courseKey: courseKey);
        }
        if (targetAssignmentId != null || targetCourseTaskKey != null) {
          final targeted = pageRows
              .where(
                (row) =>
                    row.id == targetAssignmentId ||
                    (targetCourseTaskKey != null &&
                        row.courseTaskKey == targetCourseTaskKey),
              )
              .toList();
          if (targeted.length == 1) {
            return (rows: targeted, starts: starts);
          }
          if (targeted.length > 1) {
            return (rows: const <Assignment>[], starts: starts);
          }
        }
        if (result.length == pageResult.total) {
          if (targetAssignmentId != null || targetCourseTaskKey != null) {
            return (rows: const <Assignment>[], starts: starts);
          }
          // A validator on page one cannot vouch for later pages.
          if (page == 1 && response != null && response.realUri == resource) {
            sync?.observeValidators(resource, response);
          }
          return (rows: result, starts: starts);
        }
        if (pageResult.rowCount == 0) {
          _noteParseFailure('作业列表');
          throw const SyncReadException(
            SyncIssue(
              SyncIssueKind.schemaChanged,
              '正式作业总数与分页不匹配',
              stage: 'workList',
            ),
          );
        }
      }
      _noteParseFailure('作业列表');
      throw const SyncReadException(
        SyncIssue(
          SyncIssueKind.schemaChanged,
          '正式作业分页超出读取范围',
          stage: 'workList',
        ),
      );
    } catch (_) {
      // The course is still reported as partially failed by the caller, but
      // its unverified preview must not linger over the old formal cache.
      progress?.retractCourse(courseKey);
      rethrow;
    }
  }

  List<Assignment> _dedupeAssignments(List<Assignment> assignments) {
    final byId = <String, Assignment>{};
    for (final assignment in assignments) {
      byId[assignment.id] = assignment;
    }
    return byId.values.toList()..sort(Assignment.compareByDeadline);
  }
}

SyncReadException _unexpectedWorkList304() => const SyncReadException(
  SyncIssue(
    SyncIssueKind.schemaChanged,
    '作业列表返回 HTTP 304，但本机没有可复用的完整记录',
    stage: 'workList',
    httpStatus: 304,
  ),
);

// A detail page can explicitly identify the learner's submission status.
// Restrict this to status elements and ignore unsupported or conflicting labels.
final _nonVisibleDetailMarkup = RegExp(
  r'<!--[\s\S]*?-->|<(script|style)\b[^>]*>[\s\S]*?</\1\s*>',
  caseSensitive: false,
);
final _formalDetailStatus = RegExp(
  r"""<(p|span|em|i)\b[^>]*\sclass\s*=\s*(["'])(?:[^>"']*\s)?status(?:\s[^>"']*)?\2[^>]*>\s*([^<>]+?)\s*</\1\s*>""",
  caseSensitive: false,
);

String? _readFormalDetailStatus(String html) {
  const labels = {
    '未提交': 'pending',
    '待提交': 'pending',
    '已提交': 'submitted',
    '待批阅': 'reviewing',
    '待批改': 'reviewing',
    '已批阅': 'graded',
    '已批改': 'graded',
    '已完成': 'completed',
    '已退回': 'returned',
    '退回重做': 'returned',
  };
  final statuses = {
    for (final match in _formalDetailStatus.allMatches(
      html.replaceAll(_nonVisibleDetailMarkup, ''),
    ))
      if (labels[match[3]!.trim()] case final status?) status,
  };
  return statuses.length == 1 ? statuses.single : null;
}

class _CourseWorkSync {
  _CourseWorkSync(
    this._now,
    this._previous, {
    required this.forceDetailRevalidation,
    required this.quickManual,
    CourseSyncWatermark? prior,
  }) : _prior = prior?.isFreshAt(_now) == true ? prior : null;

  final bool forceDetailRevalidation;
  final bool quickManual;
  final DateTime _now;
  final Map<String, Assignment> _previous;
  final CourseSyncWatermark? _prior;
  final Set<String> _unconfirmedRevalidations = {};
  String? _validatorResource, _etag, _lastModified;
  CourseSyncWatermark? watermark;
  int reusedDetails = 0;
  bool reusedList = false;

  void markDetailRevalidationFailed(String id) {
    _unconfirmedRevalidations.add(id);
  }

  static String _listEntry(Assignment row) => CourseSyncWatermark.fingerprint([
    row.id,
    row.status,
    row.deadlineRawText,
  ]);

  // Link cached detail data to the observed list row. If the journal changed
  // after the watermark was saved (e.g. a targeted refresh), re-read it.
  static String _cachedDetail(Assignment row) =>
      CourseSyncWatermark.fingerprint([
        row.id,
        row.status,
        row.deadlineAt?.millisecondsSinceEpoch,
        row.deadlineRawText,
      ]);

  static bool _hasTrustedDeadline(Assignment row) =>
      row.deadlineTrusted && !row.deadlineReadFailed && row.deadlineAt != null;

  Assignment? _trustedPrevious(String id) {
    final row = _previous[id];
    if (row == null ||
        row.id != id ||
        !row.isFormal ||
        !_hasTrustedDeadline(row) ||
        _prior?.cachedDetails[id] != _cachedDetail(row)) {
      return null;
    }
    return row;
  }

  Assignment? reuseDetail(Assignment row) {
    if (_prior == null) return null;
    final priorRow = _previous[row.id];
    if (priorRow == null ||
        priorRow.id != row.id ||
        !priorRow.isFormal ||
        !_hasTrustedDeadline(priorRow) ||
        _prior.cachedDetails[row.id] != _cachedDetail(priorRow)) {
      return null;
    }
    final prior = priorRow;
    if (row.status != prior.status) return null;
    if (row.availableFromAt != null &&
        row.availableFromAt != prior.availableFromAt) {
      return null;
    }
    if (_prior.workListEntries[row.id] != _listEntry(row)) return null;
    reusedDetails++;
    return row.copyWith(
      deadlineAt: prior.deadlineAt,
      deadlineRawText: prior.deadlineRawText,
      clearDeadlineRawText: prior.deadlineRawText == null,
      deadlineTrusted: true,
      deadlineReadFailed: false,
      availableFromAt: row.availableFromAt ?? prior.availableFromAt,
      availableFromText: row.availableFromText ?? prior.availableFromText,
    );
  }

  Map<String, String> conditionalHeaders(Uri uri) {
    final prior = _prior;
    if (quickManual ||
        prior == null ||
        (prior.etag == null && prior.lastModified == null) ||
        prior.validatorResource != _resourceFingerprint(uri) ||
        !prior.workListEntries.keys.every(
          (id) => _trustedPrevious(id) != null,
        )) {
      return const {};
    }
    return {
      if (prior.etag case final etag?) 'If-None-Match': etag,
      if (prior.lastModified case final lastModified?)
        'If-Modified-Since': lastModified,
    };
  }

  List<Assignment>? reuseNotModified(Map<String, String> conditionalHeaders) {
    final prior = _prior;
    if (conditionalHeaders.isEmpty || prior == null) return null;
    final cached = <Assignment>[];
    for (final id in prior.workListEntries.keys) {
      final row = _trustedPrevious(id);
      if (row == null) return null;
      cached.add(row);
    }
    reusedDetails += cached.length;
    reusedList = true;
    return cached;
  }

  static String _resourceFingerprint(Uri uri) =>
      CourseSyncWatermark.fingerprint(
        ChaoxingLocalClient._courseEntryCacheKey(uri),
      );

  void observeValidators(Uri uri, Response<dynamic> response) {
    if (response.statusCode != 200 ||
        (response.headers['cache-control'] ?? const <String>[]).any(
          (value) =>
              value.toLowerCase().split(',').any((v) => v.trim() == 'no-store'),
        )) {
      return;
    }
    _validatorResource = _resourceFingerprint(uri);
    _etag = response.headers['etag']?.singleOrNull;
    _lastModified = response.headers['last-modified']?.singleOrNull;
  }

  void record(List<Assignment> listRows, List<Assignment> hydrated) {
    watermark = CourseSyncWatermark(
      // Repeated polls can reuse a detail only until it actually gets read.
      lastSyncedAtUtc: reusedDetails == 0 ? _now : _prior!.lastSyncedAtUtc,
      workListEntries: {for (final row in listRows) row.id: _listEntry(row)},
      cachedDetails: {
        for (final row in hydrated)
          if (_hasTrustedDeadline(row) &&
              !_unconfirmedRevalidations.contains(row.id))
            row.id: _cachedDetail(row),
      },
      validatorResource: _validatorResource,
      etag: _etag,
      lastModified: _lastModified,
    );
  }
}

class _SyncProgressTracker {
  _SyncProgressTracker(this.onProgress);

  final void Function(AssignmentSyncProgress) onProgress;
  final Map<String, Assignment> assignments = {};
  final Set<String> pendingDetailIds = {};
  final Set<String> _unconfirmedIds = {};
  final Map<String, Set<String>> _courseRowIds = {};
  AssignmentSyncStage stage = AssignmentSyncStage.courses;
  int resolvedCount = 0;
  int attemptedCount = 0;
  int workListFailureCount = 0;
  int plannedCourses = 0;
  int completedCourses = 0;
  int skippedCourses = 0;
  int failedCourses = 0;

  void setScopeCounts({required int planned, required int skipped}) {
    plannedCourses = planned;
    skippedCourses = skipped;
    _emit();
  }

  void markCourseFinished({required bool failed}) {
    if (failed) {
      failedCourses++;
    } else {
      completedCourses++;
    }
    _emit();
  }

  void setStage(AssignmentSyncStage value) {
    stage = value;
    _emit();
  }

  void setWorkListFailureCount(int value) {
    workListFailureCount = value;
  }

  void addRows(List<Assignment> rows, {String? courseKey}) {
    for (final assignment in rows) {
      assignments[assignment.id] = assignment;
      if (courseKey != null) {
        (_courseRowIds[courseKey] ??= <String>{}).add(assignment.id);
      }
    }
    if (stage == AssignmentSyncStage.courses) {
      stage = AssignmentSyncStage.workLists;
    }
    _emit();
  }

  /// Withdraws this round's preview rows and pending details for one course.
  ///
  /// Used when a later V3 page fails validation after earlier pages were
  /// already published. Other courses' preview rows and the formal repository
  /// are untouched; the retraction is emitted as one consistent snapshot.
  void retractCourse(String courseKey) {
    final ids = _courseRowIds.remove(courseKey);
    if (ids == null || ids.isEmpty) return;
    for (final id in ids) {
      assignments.remove(id);
      pendingDetailIds.remove(id);
      _unconfirmedIds.remove(id);
    }
    _emit();
  }

  void discard(String id, {required String courseKey}) {
    if (assignments.remove(id) == null) return;
    _courseRowIds[courseKey]?.remove(id);
    pendingDetailIds.remove(id);
    _unconfirmedIds.remove(id);
    _emit();
  }

  void beginDetails(List<Assignment> rows) {
    pendingDetailIds
      ..clear()
      ..addAll(
        rows
            .where(
              (item) =>
                  !item.isCompleted &&
                  !(item.deadlineTrusted && item.deadlineAt != null),
            )
            .map((item) => item.id),
      );
    stage = AssignmentSyncStage.details;
    _emit();
  }

  void attempt(String id) {
    pendingDetailIds.add(id);
    attemptedCount++;
    _emit();
  }

  void replace(Assignment assignment) {
    assignments[assignment.id] = assignment;
    _emit();
  }

  void resolve(String id, Assignment assignment) {
    assignments[id] = assignment;
    pendingDetailIds.remove(id);
    if (assignment.deadlineReadFailed) {
      _unconfirmedIds.add(id);
    } else {
      _unconfirmedIds.remove(id);
    }
    resolvedCount++;
    _emit();
  }

  void clearPending() {
    if (pendingDetailIds.isEmpty) return;
    pendingDetailIds.clear();
    _emit();
  }

  void _emit() {
    final ordered = assignments.values.toList()
      ..sort((a, b) {
        final ids = a.id.compareTo(b.id);
        return ids;
      });
    onProgress(
      AssignmentSyncProgress(
        stage: stage,
        assignments: ordered,
        pendingDetailIds: pendingDetailIds,
        resolvedCount: resolvedCount,
        attemptedCount: attemptedCount,
        unconfirmedCount: _unconfirmedIds.length,
        workListFailureCount: workListFailureCount,
        plannedCourses: plannedCourses,
        completedCourses: completedCourses,
        skippedCourses: skippedCourses,
        failedCourses: failedCourses,
      ),
    );
  }
}

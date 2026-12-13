part of 'chaoxing_local_client.dart';

String _examFailureMessage(String source, Object error) {
  if (error is SyncReadException) return error.issue.message;
  final code = error is StateError ? error.message.toString() : '';
  final reason = switch (code) {
    'examPhoneSchema' => '课程考试列表页面结构无法识别',
    'examRepeatedPage' => '课程考试列表分页出现重复记录',
    'examEmptyMore' => '课程考试列表分页为空但仍提示更多',
    'examPageLimit' => '课程考试列表分页超过安全上限',
    'examCredentialMissing' => '课程页未提供考试读取凭证',
    'examPcSchema' => '考试时间页面结构无法识别',
    'examPcRepeated' => '考试时间列表分页出现重复记录',
    'examPcIncomplete' => '考试时间列表分页数量不完整',
    'examPcUnreadable' => '已完成考试不允许查看，未能确认考试信息',
    'examListDisagreement' => '手机考试列表与考试时间列表不一致',
    'accountExamSchema' => '账号考试列表页面结构无法识别',
    'accountExamRepeated' => '账号考试列表分页出现重复记录',
    'accountExamIncomplete' => '账号考试列表分页数量不完整',
    'accountExamRowSkippedNoId' => '部分历史账号考试缺少唯一标识，已跳过未识别行',
    'examNoticeSchema' => '考试通知列表结构无法识别',
    'examNoticeRepeated' => '考试通知分页游标重复',
    'examNoticeLimit' => '考试通知分页超过安全上限',
    'unsafeExamRedirect' => '考试页面跳转未通过安全检查',
    'examRedirectMissing' => '考试页面跳转缺少目标地址',
    'examRedirectLimit' => '考试页面跳转次数超过上限',
    _ =>
      source == 'examAccount'
          ? '账号考试读取失败'
          : source == 'examNotice'
          ? '考试通知读取失败'
          : '课程考试读取失败',
  };
  return code.isEmpty ? reason : '$reason（$code）';
}

extension _ExamCollection on ChaoxingLocalClient {
  bool get _hasExamObservation => sourceResults.any(
    (s) =>
        const {'exam', 'examAccount', 'examNotice'}.contains(s.source) &&
        (s.phase == SyncSourcePhase.success || s.recordCount > 0),
  );
  Future<List<Assignment>> _fetchExams(
    List<ChaoxingCourseRef> refs, {
    required int generation,
    bool includeAccount = true,
    bool collectCourseNotices = false,
    Set<String> skippedCourseKeys = const {},
    List<ChaoxingCourseRef>? noticeCatalog,
    Set<String>? knownNoticeIds,
    _QuickRefreshReads? quickReads,
  }) async {
    if (!enableExams) return const [];
    final timing = (_debugMode || BuildEnvConfig.perfDiagnostics)
        ? SyncTimingRecorder.current?.examReads
        : null;
    if (_verificationRequiredThisSync) {
      timing?.noticeStop = ExamNoticeStop.blocked;
      sourceResults = [
        ...sourceResults,
        _verificationPausedSource('exam', refs.length),
        if (includeAccount) ...[
          _verificationPausedSource('examAccount', 1),
          _verificationPausedSource('examNotice', 1),
          if (collectCourseNotices)
            _verificationPausedSource('courseNotice', 1),
        ],
      ];
      return const [];
    }
    Future<T> inReadSlot<T>(
      ExamReadSource source,
      Future<T> Function() action,
    ) {
      if (timing == null) return quickReads?.run(action) ?? action();
      final watch = Stopwatch()..start();
      Future<T> measure() async {
        final admittedAt = watch.elapsedMilliseconds;
        timing.queue(source, admittedAt);
        try {
          return await action();
        } finally {
          timing.read(source, watch.elapsedMilliseconds - admittedAt);
        }
      }

      return quickReads?.run(measure) ?? measure();
    }

    final rows = <Assignment>[];
    bool current() {
      if (_stopRequested) {
        throw const SyncReadException(
          SyncIssue(SyncIssueKind.cancelled, '本次同步已取消', stage: 'exam'),
        );
      }
      return generation == _sessionGeneration;
    }

    var windowEnded = false;
    void checkWindow() {
      if (windowEnded || shouldStop?.call() == true) {
        windowEnded = true;
        throw const SyncReadException(
          SyncIssue(SyncIssueKind.partial, '检查窗口已结束，已保留此前取得的课业', stage: 'exam'),
        );
      }
    }

    void failure(String source, Object error, {String? courseKey}) {
      quickReads?.options.throwIfRestricted();
      if (error is SyncReadException &&
          error.issue.kind == SyncIssueKind.cancelled) {
        throw error;
      }
      final issue = error is SyncReadException ? error.issue : null;
      final reason =
          issue?.kind ??
          (error is ChaoxingAuthenticationException
              ? SyncIssueKind.authExpired
              : SyncIssueKind.schemaChanged);
      issues.add(
        SyncIssue(
          reason,
          _examFailureMessage(source, error),
          stage: source,
          courseKey: courseKey,
          httpStatus: issue?.httpStatus,
          retryAfter: issue?.retryAfter,
          retryAfterSeconds: issue?.retryAfterSeconds,
          circuitOpen: issue?.circuitOpen ?? false,
          elapsedMs: issue?.elapsedMs,
        ),
      );
    }

    SyncSourceResult report(
      String source,
      int success,
      int failed,
      List<Assignment> observed, {
      List<String> extraReasons = const [],
    }) => SyncSourceResult(
      source: source,
      phase:
          failed == 0 &&
              extraReasons.every(
                SyncSourceResult.nonDegradingReasonCodes.contains,
              )
          ? SyncSourcePhase.success
          : success > 0 || observed.isNotEmpty
          ? SyncSourcePhase.partial
          : SyncSourcePhase.failed,
      succeededCourses: success,
      failedCourses: failed,
      recordCount: observed.length,
      unconfirmedCount: observed
          .where((a) => a.status == 'unknown' || !a.timelineTrusted)
          .length,
      reasonCodes: {
        if (failed > 0) 'listOrMetadataUnavailable',
        ...extraReasons,
      }.toList(),
    );
    var succeeded = 0, failed = 0;
    final examExtraReasons = <String>{};
    final skippedPcCourses = <String>{};
    final preservePriorExamCourses = <String>{};
    var blocked = false;
    Future<void> readCourse(
      ChaoxingCourseRef course, {
      Future<void>? preceding,
    }) async {
      if (!current()) return;
      final courseKey = '${course.courseId}:${course.clazzId}';
      final courseProbe = _courseVerificationEntry(course);
      final observed = <Assignment>[];
      void skipCourse() {
        failed++;
        _lastExamFailedCourseKeys.add(courseKey);
        preservePriorExamCourses.add(courseKey);
        if (windowEnded) rows.addAll(observed);
      }

      if (blocked || windowEnded) {
        skipCourse();
        return;
      }
      var phoneListFinished = false;
      var phoneSkippedByBlock = false;
      var failureReason = 'examPhoneListFailed';
      Future<void> readPhoneList() async {
        if (!current()) return;
        if (blocked || windowEnded) {
          phoneSkippedByBlock = true;
          return;
        }
        final seen = <String>{};
        for (var page = 1; page <= 100; page++) {
          if (blocked) {
            phoneSkippedByBlock = true;
            return;
          }
          checkWindow();
          timing?.page(ExamReadSource.phone);
          final response = page == 1
              ? await _examListGet(
                  Uri.https(
                    'mooc1-api.chaoxing.com',
                    '/phone/moocAnalysis/examList',
                    {'courseId': course.courseId, 'classId': course.clazzId},
                  ),
                  generation: generation,
                  verificationProbe: courseProbe,
                )
              : await _safeGet<dynamic>(
                  'https://mooc1-api.chaoxing.com/mooc-ans/phone/moocAnalysis/examList',
                  method: 'POST',
                  form: {
                    'courseId': course.courseId,
                    'classId': course.clazzId,
                    'pageSize': '20',
                    'pageNum': '$page',
                  },
                  requestKind: '课程考试',
                  verificationProbe: courseProbe,
                );
          if (!current()) return;
          final parsed = await ChaoxingExamParser.phoneAsync(
            response?.data?.toString() ?? '',
            course,
          );
          if (!current()) return;
          if (parsed == null) throw StateError('examPhoneSchema');
          if (parsed.rows.any((r) => !seen.add(r.id))) {
            throw StateError('examRepeatedPage');
          }
          observed.addAll(parsed.rows);
          if (!parsed.more) {
            phoneListFinished = true;
            break;
          }
          if (parsed.rows.isEmpty) throw StateError('examEmptyMore');
        }
        if (!phoneListFinished) throw StateError('examPageLimit');
      }

      try {
        await inReadSlot(ExamReadSource.phone, readPhoneList);
        if (phoneSkippedByBlock) {
          if (preceding != null) await preceding;
          if (!current()) return;
          skipCourse();
          return;
        }
        if (quickReads != null) {
          // Phone pages are independent. Apply the PC evidence in catalog
          // order so Vue capability discovery still governs later courses.
          final order = timing == null ? null : (Stopwatch()..start());
          await preceding;
          if (order != null) timing!.pcOrderWaitMs += order.elapsedMilliseconds;
          if (!current()) return;
          if (blocked || windowEnded) {
            skipCourse();
            return;
          }
        }
        if (!current()) return;
        // Preserve independent PC results when this refresh already has a
        // validated exam credential, and avoid probing phone-empty courses or
        // confirmed Vue deployments across every course.
        final cachedEntry =
            _syncCourseEntries?[ChaoxingLocalClient._courseEntryCacheKey(
              courseProbe,
            )];
        final hasExamEntry =
            cachedEntry != null ||
            _syncExamEntryCourses?.contains(courseKey) == true;
        if (observed.isEmpty && !hasExamEntry) {
          skippedPcCourses.add(courseKey);
          succeeded++;
          return;
        }
        final vueDeploymentConfirmed =
            _v3FormalApiConfirmed &&
            !_sessionHasPcExamCredential &&
            _sessionVueExamCourses.length >= 3;
        if (!hasExamEntry &&
            (_sessionVueExamCourses.contains(courseKey) ||
                quickReads?.vueEntriesWithoutExamCredentials.contains(
                      courseKey,
                    ) ==
                    true ||
                vueDeploymentConfirmed)) {
          if (vueDeploymentConfirmed) _sessionVueExamCourses.add(courseKey);
          if (observed.isEmpty) {
            skippedPcCourses.add(courseKey);
          } else {
            examExtraReasons.add('examPcSupplementUnavailable');
          }
          succeeded++;
          rows.addAll(observed);
          return;
        }
        // PC time evidence is supplemental. Failure retains phone identities.
        var pcSkippedByBlock = false;
        Future<bool> readSupplement() async {
          if (!current()) return false;
          if (blocked || windowEnded) {
            pcSkippedByBlock = true;
            return false;
          }
          failureReason = 'examCourseEntryFailed';
          checkWindow();
          final middle =
              cachedEntry ??
              await _examListGet(
                courseProbe,
                generation: generation,
                verificationProbe: courseProbe,
                supplementEntry: true,
              );
          if (!current()) return false;
          final html = middle?.data?.toString() ?? '';
          final enc = ChaoxingAssignmentParser.hiddenValue(html, 'examEnc');
          if (enc == null || enc.isEmpty) {
            final isVuePage =
                _isVueExamCoursePath(middle?.realUri.path ?? '') ||
                html.contains('/mooc2-ans-vue/');
            if (isVuePage) {
              _v3FormalApiConfirmed = true;
              _sessionVueExamCourses.add(courseKey);
            }
            if (isVuePage || observed.isEmpty) {
              if (observed.isEmpty) {
                skippedPcCourses.add(courseKey);
              } else {
                examExtraReasons.add('examPcSupplementUnavailable');
              }
              succeeded++;
              rows.addAll(observed);
              return false;
            }
            throw StateError('examCredentialMissing');
          }
          failureReason = 'examPcListFailed';
          final pcRows = <Assignment>[];
          final phoneIds = observed.map((a) => a.id).toSet();
          final pcSeen = <String>{};
          var pcSkipped = 0;
          var pcObserved = 0;
          int? expectedTotal;
          for (var page = 0; page < 100; page++) {
            checkWindow();
            timing?.page(ExamReadSource.pc);
            final response = await _examListGet(
              Uri.https('mooc1.chaoxing.com', '/exam/test', {
                'courseId': course.courseId,
                'classId': course.clazzId,
                'ut': 's',
                'cpi':
                    ChaoxingAssignmentParser.hiddenValue(html, 'cpi') ??
                    course.cpi ??
                    '',
                'openc':
                    ChaoxingAssignmentParser.hiddenValue(html, 'openc') ?? '',
                'enc': enc,
                'start': '${page * 9}',
              }),
              generation: generation,
              verificationProbe: courseProbe,
            );
            if (!current()) return false;
            final parsed = await ChaoxingExamParser.coursePcAsync(
              response?.data?.toString() ?? '',
              course,
            );
            if (!current()) return false;
            if (parsed == null ||
                (expectedTotal != null && parsed.total != expectedTotal)) {
              throw StateError('examPcSchema');
            }
            expectedTotal = parsed.total;
            pcObserved += parsed.observed;
            pcSkipped += parsed.skipped;
            if (parsed.rows.any((r) => !pcSeen.add(r.id))) {
              throw StateError('examPcRepeated');
            }
            pcRows.addAll(parsed.rows);
            // Retain each validated page before requesting the next one.
            for (final row in parsed.rows) {
              final index = observed.indexWhere((a) => a.id == row.id);
              if (index >= 0) {
                observed[index] = row.copyWith(status: observed[index].status);
              } else {
                observed.add(row);
              }
            }
            if (pcObserved >= parsed.total) break;
            if (parsed.observed == 0) throw StateError('examPcIncomplete');
          }
          if (pcRows.length + pcSkipped != expectedTotal) {
            throw StateError('examPcIncomplete');
          }
          if (observed.isEmpty && pcSkipped > 0 && pcRows.isEmpty) {
            throw StateError('examPcUnreadable');
          }
          final unmatchedPhoneIds = phoneIds.difference(pcSeen);
          if (unmatchedPhoneIds.length > pcSkipped) {
            throw StateError('examListDisagreement');
          }
          return true;
        }

        final supplemented = await inReadSlot(
          ExamReadSource.pc,
          readSupplement,
        );
        if (pcSkippedByBlock) {
          skipCourse();
          return;
        }
        if (!supplemented) return;
        succeeded++;
      } catch (error) {
        if (shouldStop?.call() == true) windowEnded = true;
        if (preceding != null) await preceding;
        if (!current()) return;
        if (quickReads != null && blocked) {
          skipCourse();
          return;
        }
        examExtraReasons.add(failureReason);
        if (phoneListFinished) {
          examExtraReasons.add('examPcSupplementUnavailable');
        }
        final issue = error is SyncReadException ? error.issue : null;
        final kind =
            issue?.kind ??
            (error is ChaoxingAuthenticationException
                ? SyncIssueKind.authExpired
                : null);
        final circuitOpen = issue?.circuitOpen ?? false;
        if (circuitOpen) examExtraReasons.add('examCircuitPaused');
        if (kind == SyncIssueKind.verificationRequired) {
          examExtraReasons.add('verificationPaused');
        }
        failure('exam', error, courseKey: courseKey);
        failed++;
        _lastExamFailedCourseKeys.add(courseKey);
        // A failed supplement cannot establish that a missing PC row vanished.
        // The remainder of a partial phone list is also unverified, even
        // when the failure is structural rather than transient.
        if (windowEnded ||
            phoneListFinished ||
            observed.isNotEmpty ||
            circuitOpen ||
            const {
              SyncIssueKind.network,
              SyncIssueKind.serverError,
              SyncIssueKind.rateLimited,
              SyncIssueKind.verificationRequired,
              SyncIssueKind.authExpired,
            }.contains(kind)) {
          preservePriorExamCourses.add(courseKey);
        }
        blocked =
            (circuitOpen && !phoneListFinished) ||
            const {
              SyncIssueKind.authExpired,
              SyncIssueKind.verificationRequired,
              SyncIssueKind.rateLimited,
            }.contains(kind);
      }
      rows.addAll(observed);
    }

    if (quickReads == null) {
      for (final course in refs) {
        await readCourse(course);
        if (!current()) return const [];
      }
    } else {
      Future<void>? preceding;
      await Future.wait([
        for (final course in refs)
          preceding = readCourse(course, preceding: preceding),
      ]);
    }
    if (!current()) return const [];
    // The course jobs have drained. This single sequential account/notice
    // chain can now use the third slot alongside the two classroom workers.
    quickReads?.options.throwIfRestricted();
    final examResultIndex = sourceResults.length;
    final courseObservations = List<Assignment>.of(rows);
    var accountFailed = false;
    var noticeFailed = false;
    var accountVerificationPaused = false;
    var noticeVerificationPaused = false;
    if (includeAccount) {
      final accountRows = <Assignment>[];
      accountFailed = _verificationRequiredThisSync;
      final accountExtraReasons = <String>{};
      final observedAt = _clock();
      try {
        if (!accountFailed) {
          await _readAccountExamPages(
            generation: generation,
            observedAt: observedAt,
            rows: accountRows,
            readSlot: (action) => inReadSlot(ExamReadSource.account, action),
            beforePage: checkWindow,
            onPage: () => timing?.page(ExamReadSource.account),
            onSkipped: () =>
                accountExtraReasons.add('accountExamRowSkippedNoId'),
            onParsed: (elapsedMs) =>
                timing?.read(ExamReadSource.account, elapsedMs),
          );
          if (!current()) return const [];
        }
      } catch (error) {
        if (!current()) return const [];
        failure('examAccount', error);
        accountFailed = true;
      }
      accountVerificationPaused = _verificationRequiredThisSync;
      if (accountVerificationPaused) {
        accountExtraReasons.add('verificationPaused');
      }
      final mergedAccount = ChaoxingExamParser.mergeAccountEvidence(
        rows,
        accountRows,
      );
      rows
        ..clear()
        ..addAll(mergedAccount.rows);
      if (mergedAccount.timeConflicts > 0) {
        accountExtraReasons.add('examAccountTimeConflict');
        issues.add(
          SyncIssue(
            SyncIssueKind.partial,
            '账号考试与课程考试的时间不一致，已保留课程列表时间',
            stage: 'examAccount',
          ),
        );
      }
      sourceResults = [
        ...sourceResults,
        report(
          'examAccount',
          accountFailed ? 0 : 1,
          accountFailed ? 1 : 0,
          accountRows,
          extraReasons: accountExtraReasons.toList(),
        ),
      ];
      final notices = <Assignment>[];
      final courseNotices = <CourseNotice>[];
      final courseNoticeIds = <String>{};
      noticeFailed = _verificationRequiredThisSync;
      if (noticeFailed) timing?.noticeStop = ExamNoticeStop.blocked;
      var courseNoticeFailed = noticeFailed;
      var courseNoticeWindowDone = false;
      var pageFeedsCourseNotices = false;
      try {
        final cursors = <String>{}, ids = <String>{};
        var cursor = '', done = false;
        final pageLimit = knownNoticeIds == null ? 100 : 5;
        for (var page = 0; !noticeFailed && page < pageLimit; page++) {
          pageFeedsCourseNotices =
              collectCourseNotices && !courseNoticeWindowDone && page < 5;
          checkWindow();
          ParsedNoticePage? noticePage;
          Future<Response<dynamic>?> readNoticePage() => _safeGet<dynamic>(
            'https://notice.chaoxing.com/pc/notice/getNoticeList',
            method: 'POST',
            requestKind: '考试通知',
            form: {
              'type': '0',
              'notice_type': '0',
              'lastValue': cursor,
              'sort': '0',
              'folderUUID': '',
              'kw': '',
              'startTime': '',
              'endTime': '',
              'gKw': '',
              'gName': '',
              'year': '',
              'tag': '',
              'fidsCode': '',
              'filterSenderPuids': '',
              'filterTags': '',
            },
            classify: (response, uri) async {
              final result =
                  await ChaoxingExamParser.evaluateNoticeResponseAsync(
                    data: response.data,
                    uri: uri,
                    status: response.statusCode ?? 0,
                    location: response.headers.value('location') ?? '',
                    retryAfterRaw:
                        response.headers['retry-after']?.singleOrNull,
                    courses: pageFeedsCourseNotices
                        ? (noticeCatalog ?? refs)
                        : null,
                  );
              noticePage = result.page;
              return result.decision;
            },
            verificationProbe: Uri.parse(
              'https://notice.chaoxing.com/pc/notice/myNotice',
            ),
          );
          final response = await inReadSlot(ExamReadSource.notice, () {
            if (generation != _sessionGeneration) return Future.value(null);
            timing?.page(ExamReadSource.notice);
            return readNoticePage();
          });
          if (!current() || response == null) {
            timing?.noticeStop = ExamNoticeStop.stale;
            return const [];
          }
          final parsed = noticePage;
          if (parsed == null) throw StateError('examNoticeSchema');
          _evidence.addPage(parsed.probes);
          for (final a in parsed.rows) {
            if (ids.add(a.id)) notices.add(a);
          }
          if (pageFeedsCourseNotices) {
            final courseRows = parsed.courseRows;
            if (courseRows == null) {
              courseNoticeFailed = true;
            } else {
              for (final item in courseRows) {
                if (courseNoticeIds.add(item.id)) courseNotices.add(item);
              }
            }
          }
          final courseRows = parsed.courseRows;
          final knownPage =
              knownNoticeIds != null &&
              ((courseRows?.isNotEmpty ?? false) || parsed.rows.isNotEmpty) &&
              (!pageFeedsCourseNotices ||
                  (courseRows != null &&
                      courseRows.every(
                        (row) => knownNoticeIds.contains(row.id),
                      ))) &&
              parsed.rows.every(
                (row) => previousAssignments.containsKey(row.id),
              );
          if (parsed.cursor == null ||
              knownPage ||
              (knownNoticeIds != null && page == pageLimit - 1)) {
            timing?.noticeStop = parsed.cursor == null
                ? ExamNoticeStop.cursorEnd
                : knownPage
                ? ExamNoticeStop.knownPage
                : ExamNoticeStop.pageCap;
            if (pageFeedsCourseNotices) courseNoticeWindowDone = true;
            done = true;
            break;
          }
          if (!cursors.add(parsed.cursor!)) {
            timing?.noticeStop = ExamNoticeStop.repeatedCursor;
            throw StateError('examNoticeRepeated');
          }
          cursor = parsed.cursor!;
          if (collectCourseNotices && page >= 4) {
            courseNoticeWindowDone = true;
          }
        }
        if (!noticeFailed && !done) {
          timing?.noticeStop = ExamNoticeStop.pageCap;
          throw StateError('examNoticeLimit');
        }
      } catch (error) {
        if (!current()) return const [];
        failure('examNotice', error);
        noticeFailed = true;
        if (timing?.noticeStop == ExamNoticeStop.notRead) {
          timing?.noticeStop = _verificationRequiredThisSync
              ? ExamNoticeStop.blocked
              : ExamNoticeStop.failed;
        }
        if (pageFeedsCourseNotices) courseNoticeFailed = true;
      }
      noticeVerificationPaused = _verificationRequiredThisSync;
      rows.addAll(notices);
      if (collectCourseNotices) {
        _lastFetchedNotices = List.unmodifiable(courseNotices);
      }
      sourceResults = [
        ...sourceResults,
        report(
          'examNotice',
          noticeFailed ? 0 : 1,
          noticeFailed ? 1 : 0,
          notices,
          extraReasons: [if (noticeVerificationPaused) 'verificationPaused'],
        ),
        if (collectCourseNotices)
          SyncSourceResult(
            source: 'courseNotice',
            phase: courseNoticeFailed
                ? (courseNotices.isNotEmpty
                      ? SyncSourcePhase.partial
                      : SyncSourcePhase.failed)
                : SyncSourcePhase.success,
            succeededCourses: courseNoticeFailed ? 0 : 1,
            failedCourses: courseNoticeFailed ? 1 : 0,
            recordCount: courseNotices.length,
            unconfirmedCount: courseNotices
                .where((n) => !n.publishedTrusted)
                .length,
            reasonCodes: courseNoticeFailed
                ? [
                    'listOrMetadataUnavailable',
                    if (noticeVerificationPaused) 'verificationPaused',
                  ]
                : const [],
          ),
      ];
    }
    if (!current()) return const [];
    // Missing observations invalidate personal status; disappearance is not a
    // cancellation or a submission. Preserve personal notes and stable IDs.
    final ids = rows.map((a) => a.id).toSet();
    final keys = refs.map((c) => '${c.courseId}:${c.clazzId}').toSet();
    for (final old in previousAssignments.values) {
      final isSkippedCourseExam =
          old.courseKey != null &&
          skippedCourseKeys.contains(old.courseKey) &&
          !old.id.startsWith('cx:exam:account:') &&
          !old.id.startsWith('cx:exam:notice:');
      if (!old.isExam ||
          ids.contains(old.id) ||
          isSkippedCourseExam ||
          (!includeAccount && !keys.contains(old.courseKey))) {
        continue;
      }
      if (!includeAccount &&
          (old.id.startsWith('cx:exam:account:') || old.exam!.noticeOnly)) {
        continue;
      }
      if (old.exam!.noticeOnly
          ? (noticeFailed || noticeVerificationPaused || knownNoticeIds != null)
          : (accountVerificationPaused ||
                (accountFailed && old.id.startsWith('cx:exam:account:')))) {
        continue;
      }
      if (!old.exam!.noticeOnly && skippedPcCourses.contains(old.courseKey)) {
        // Leave the PC record in the repository. Including it here would let
        // notification matching and return checks treat it as a fresh read.
        examExtraReasons.add('examPcSupplementUnavailable');
        continue;
      }
      if (!old.exam!.noticeOnly &&
          preservePriorExamCourses.contains(old.courseKey)) {
        // No fresh personal observation was available for this record.
        continue;
      }
      rows.add(
        old.copyWith(
          status: 'unknown',
          availability: AssignmentAvailability.unknown,
          clearCompletedAt: true,
          lastSyncedAt: _clock(),
        ),
      );
    }
    final enriched = ChaoxingExamParser.enrichNotices(
      rows,
      evidence: _evidence,
    );
    final freshNotices = enriched
        .where((a) => a.isExam && a.exam!.noticeOnly && ids.contains(a.id))
        .toList();
    sourceResults = [
      ...sourceResults.take(examResultIndex),
      report(
        'exam',
        succeeded,
        failed,
        courseObservations,
        extraReasons: examExtraReasons.toList(),
      ),
      for (final source in sourceResults.skip(examResultIndex))
        if (source.source == 'examNotice')
          SyncSourceResult(
            source: source.source,
            phase: source.phase,
            succeededCourses: source.succeededCourses,
            failedCourses: source.failedCourses,
            recordCount: freshNotices.length,
            unconfirmedCount: freshNotices
                .where((a) => a.status == 'unknown' || !a.timelineTrusted)
                .length,
            reasonCodes: source.reasonCodes,
          )
        else
          source,
    ];
    return enriched;
  }

  static bool _isVueExamCoursePath(String path) =>
      RegExp(r'^/mooc2-ans-vue/[A-Za-z0-9_-]+/stu$').hasMatch(path);

  Future<int> _readAccountExamPages({
    required int generation,
    required DateTime observedAt,
    required List<Assignment> rows,
    Future<Response<dynamic>?> Function(
      Future<Response<dynamic>?> Function() action,
    )?
    readSlot,
    void Function()? beforePage,
    void Function()? onPage,
    void Function()? onSkipped,
    void Function(int elapsedMs)? onParsed,
    bool accountOnly = false,
  }) async {
    bool isCurrent() {
      if (_stopRequested) {
        throw const SyncReadException(
          SyncIssue(SyncIssueKind.cancelled, '本次同步已取消', stage: 'exam'),
        );
      }
      return generation == _sessionGeneration;
    }

    int? total;
    final ids = <String>{};
    var skippedNoId = 0;
    for (var page = 0; page < 100; page++) {
      beforePage?.call();
      Future<Response<dynamic>?> fetchPage() {
        if (!isCurrent()) return Future.value(null);
        onPage?.call();
        return _examListGet(
          Uri.https(
            'mooc1-api.chaoxing.com',
            '/exam-ans/exam/test/examcode/examlist',
            {'start': '${page * 12}'},
          ),
          generation: generation,
          accountPageStart: accountOnly ? page * 12 : null,
        );
      }

      final response = await (readSlot != null
          ? readSlot(fetchPage)
          : fetchPage());
      if (!isCurrent()) return skippedNoId;
      final parseWatch = onParsed == null ? null : (Stopwatch()..start());
      final parsed = await ChaoxingExamParser.accountAsync(
        response?.data?.toString() ?? '',
        now: observedAt,
      );
      if (parseWatch != null) {
        onParsed!(parseWatch.elapsedMilliseconds);
      }
      if (!isCurrent()) return skippedNoId;
      if (parsed == null || (total != null && total != parsed.total)) {
        throw StateError('accountExamSchema');
      }
      total = parsed.total;
      if (parsed.rows.any((a) => !ids.add(a.id))) {
        throw StateError('accountExamRepeated');
      }
      rows.addAll(parsed.rows);
      skippedNoId += parsed.skippedWithoutId;
      if (parsed.skippedWithoutId > 0) onSkipped?.call();
      if (rows.length + skippedNoId >= total) break;
      if (parsed.rows.isEmpty && parsed.skippedWithoutId == 0) {
        throw StateError('accountExamIncomplete');
      }
    }
    if (rows.length + skippedNoId != total) {
      throw StateError('accountExamIncomplete');
    }
    return skippedNoId;
  }

  Future<Assignment?> _fetchReturnedAccountExam(Assignment target) async {
    if (!enableExams ||
        !target.hasExamIdentity ||
        target.reminderSourceKey != 'examAccount' ||
        target.courseId != null ||
        target.clazzId != null) {
      return null;
    }
    _startRequestToken();
    final generation = _sessionGeneration;
    _resetSyncTracking(clearRequestStats: true);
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
      final observedAt = _clock();
      final accountRows = <Assignment>[];
      final skippedNoId = await _readAccountExamPages(
        generation: generation,
        observedAt: observedAt,
        rows: accountRows,
        accountOnly: true,
      );
      if (_stopRequested) {
        throw const SyncReadException(
          SyncIssue(SyncIssueKind.cancelled, '本次同步已取消', stage: 'exam'),
        );
      }
      if (generation != _sessionGeneration) return null;
      final matches = accountRows.where((a) => a.id == target.id).toList();
      if (matches.length == 1) return matches.single;
      if (skippedNoId > 0) return null;
      final latestPrior = previousAssignments[target.id] ?? target;
      return latestPrior.copyWith(
        status: 'unknown',
        availability: AssignmentAvailability.unknown,
        clearCompletedAt: true,
        lastSyncedAt: observedAt,
      );
    } finally {
      if (identical(_syncCourseEntries, entryCache)) _syncCourseEntries = null;
      if (identical(_syncExamEntryCourses, examEntryCourses)) {
        _syncExamEntryCourses = null;
      }
    }
  }

  Future<Response<dynamic>?> _examListGet(
    Uri uri, {
    required int generation,
    Uri? verificationProbe,
    bool supplementEntry = false,
    int? accountPageStart,
  }) async {
    final initial = uri.queryParameters.map(
      (k, v) => MapEntry(k.toLowerCase(), v),
    );
    final expectedCourse = initial['courseid'];
    final expectedClass = initial['classid'] ?? initial['clazzid'];
    for (var i = 0; i < 5; i++) {
      if (generation != _sessionGeneration) return null;
      if (accountPageStart != null &&
          (uri.host != 'mooc1-api.chaoxing.com' ||
              uri.path != '/exam-ans/exam/test/examcode/examlist' ||
              uri.queryParametersAll['start']?.singleOrNull !=
                  '$accountPageStart' ||
              uri.queryParametersAll.keys.any((key) {
                final name = key.toLowerCase();
                return (name == 'start' && key != 'start') ||
                    ChaoxingParamHelper.courseIdKeys.contains(name) ||
                    ChaoxingParamHelper.moocIdKeys.contains(name) ||
                    ChaoxingParamHelper.clazzIdKeys.contains(name);
              }))) {
        throw StateError('unsafeExamRedirect');
      }
      final isVueCoursePage = _isVueExamCoursePath(uri.path);
      if (uri.scheme != 'https' ||
          uri.userInfo.isNotEmpty ||
          uri.port != 443 ||
          uri.hasFragment ||
          !uri.host.endsWith('.chaoxing.com') ||
          (!isVueCoursePage &&
              !const {
                '/visit/stucoursemiddle',
                '/mooc2-ans/mycourse/stu',
                '/phone/moocAnalysis/examList',
                '/mooc-ans/phone/moocAnalysis/examList',
                '/exam/test',
                '/exam-ans/exam/test',
                '/exam-ans/exam/test/examcode/examlist',
              }.contains(uri.path))) {
        throw StateError('unsafeExamRedirect');
      }
      final isCoursePage =
          uri.path == '/mooc2-ans/mycourse/stu' || isVueCoursePage;
      if (isCoursePage &&
          (uri.host != 'mooc2-ans.chaoxing.com' ||
              expectedCourse == null ||
              expectedClass == null)) {
        throw StateError('unsafeExamRedirect');
      }
      final found = <String>{};
      for (final entry in uri.queryParametersAll.entries) {
        final key = entry.key.toLowerCase();
        final expected = key == 'courseid'
            ? expectedCourse
            : const {'classid', 'clazzid'}.contains(key)
            ? expectedClass
            : null;
        if (expected == null) continue;
        if (entry.value.any((v) => v != expected)) {
          throw StateError('unsafeExamRedirect');
        }
        found.add(key == 'courseid' ? 'course' : 'class');
      }
      if (isCoursePage && found.length != 2) {
        throw StateError('unsafeExamRedirect');
      }
      final response = await _readCourseEntryOrGet(
        uri,
        generation: generation,
        verificationProbe: verificationProbe,
        circuitKind: supplementEntry ? '课程考试补充' : null,
        requestKind: isCoursePage
            ? '课程入口'
            : ChaoxingRequestPolicy.requestKindForPath(uri.path),
      );
      if (generation != _sessionGeneration) return null;
      if (response == null || (response.statusCode ?? 0) < 300) return response;
      final location = response.headers.value('location');
      if (location == null) throw StateError('examRedirectMissing');
      uri = uri.resolve(location);
    }
    throw StateError('examRedirectLimit');
  }
}

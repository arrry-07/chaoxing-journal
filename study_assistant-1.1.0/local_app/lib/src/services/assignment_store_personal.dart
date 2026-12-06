// Keep explicit receivers on calls that dispatch through the store.
// ignore_for_file: unnecessary_this

part of 'assignment_store.dart';

extension _AssignmentStorePersonal on AssignmentStore {
  String? get _combinedError {
    final messages = [
      _error,
      repository.recoveryWarning,
      ..._warningBuckets.serviceWarnings,
      ..._recoveryWarnings
    ].whereType<String>().where((s) => s.isNotEmpty).toSet();
    return messages.isEmpty ? null : messages.join('；');
  }

  String _saveFeedback(
    bool saved, {
    required String successMessage,
    required String failureMessage,
    Iterable<String>? warnings,
  }) {
    final mergedWarnings = {
      if (repository.recoveryWarning != null) repository.recoveryWarning!,
      ...(warnings ?? _warningBuckets.serviceWarnings),
    };
    return [
      saved ? successMessage : failureMessage,
      ...mergedWarnings,
    ].join('；');
  }

  String get _profileDisplayName {
    final name = _chaoxingDisplayName?.trim();
    if (name != null && name.isNotEmpty) {
      return name;
    }
    final account = _account?.trim();
    if (account != null && account.isNotEmpty) {
      return account;
    }
    return '同学';
  }

  LocalCourseworkEntry? _courseworkEntryFor(Assignment assignment) =>
      CourseworkDeadline.entryFor(assignment, _courseworkState);

  CourseworkDeadline? _effectiveDeadlineFor(Assignment assignment) =>
      CourseworkDeadline.resolveEntry(
          assignment, this.courseworkEntryFor(assignment));

  DateTime? _manualDeadlineFor(Assignment assignment) =>
      this.courseworkEntryFor(assignment)?.manualDeadlineAt;

  bool _isLocallyCompleted(Assignment assignment) =>
      _authenticated &&
      CourseworkDeadline.isLocallyCompleted(assignment, _courseworkState);

  bool _isEffectivelyCompleted(Assignment assignment) =>
      assignment.isCompleted || this.isLocallyCompleted(assignment);

  AssignmentChange? _latestDeadlineChangeFor(Assignment assignment) {
    for (final event in changes) {
      if (event.assignmentId == assignment.id &&
          event.kind == AssignmentChangeKind.deadline) {
        return event;
      }
    }
    return null;
  }

  AssignmentChange? _activeDeadlineAlertFor(Assignment assignment) {
    if (_journalRestoreFailed ||
        changes.isEmpty ||
        this.isEffectivelyCompleted(assignment)) {
      return null;
    }
    final latest = this.latestDeadlineChangeFor(assignment);
    if (latest == null || !latest.isAdvanceDeadlineAlert) return null;
    if (_acknowledgedDeadlineChangeIds.contains(latest.effectiveChangeId)) {
      return null;
    }
    return latest;
  }

  bool _isPinned(Assignment assignment) =>
      _authenticated && pinnedAssignments.containsAny(_pinAliases(assignment));

  Future<bool> _togglePin(Assignment assignment) => _togglePinKey(
        AssignmentStore.pinKeyOf(assignment),
        _pinAliases(assignment),
        () => this.canTogglePin(assignment),
      );

  bool _isManualPinned(ManualEntry entry) =>
      _authenticated &&
      pinnedAssignments.containsAny([AssignmentStore.manualPinKeyOf(entry)]);

  Future<bool> _toggleManualPin(ManualEntry entry) {
    final key = AssignmentStore.manualPinKeyOf(entry);
    return _togglePinKey(key, [key], () => this.canToggleManualPin(entry));
  }

  CourseTermCatalog get _termCatalog {
    final currentNow = _clock();
    final currentTerm = AcademicTerm.fromInstant(currentNow);
    final cached = _termCatalogCache;
    if (cached != null && cached.currentTerm == currentTerm) {
      return cached;
    }
    return _termCatalogCache = CourseTermCatalog.build(
      courses: this.courses,
      assignments: [..._assignments, ..._hiddenAssignments],
      notices: _courseNotices.items,
      preferences: _courseTermPreferences,
      now: currentNow,
      coursework: _courseworkState,
      unfollowedCourseKeys: _unfollowed,
      hiddenAssignmentIds: {for (final a in _hiddenAssignments) a.id},
      changes: changes,
    );
  }

  bool _isCourseActive(String key) =>
      this.follows(key) && this.termCatalog.isActiveOrRecalled(key);

  List<CourseworkGroup> get _localRecordGroups =>
      _localRecordGroupsCache ??= List.unmodifiable(AssignmentGrouping.group(
        [..._assignments, ..._hiddenAssignments],
        hiddenIds:
            _hiddenAssignments.map((assignment) => assignment.id).toSet(),
      ));

  List<CourseworkGroup> get _courseworkGroups =>
      _courseworkGroupsCache ??= List.unmodifiable(AssignmentGrouping.group(
        AssignmentQuery.scope([..._assignments, ..._hiddenAssignments], {})
            .where((assignment) =>
                assignment.courseKey == null ||
                this.isCourseActive(assignment.courseKey!))
            .toList(),
        hiddenIds:
            _hiddenAssignments.map((assignment) => assignment.id).toSet(),
      ));

  List<Assignment> get _courseAssignments =>
      _courseworkSourcesCache ??= List.unmodifiable([
        for (final group in this.courseworkGroups)
          if (!group.hidden) ...group.sources,
      ]);

  List<Assignment> get _statsAssignments =>
      _statsAssignmentsCache ??= List.unmodifiable([
        for (final group in this.localRecordGroups)
          if (!group.hidden &&
              group.primary.isInAssignmentScope &&
              (group.primary.courseKey == null ||
                  (this.follows(group.primary.courseKey!) &&
                      !this.termCatalog.isBlocked(group.primary.courseKey!))))
            group.primary,
      ]);

  List<Assignment> _statsAssignmentsForScope(
    CourseTermScope scope, {
    DateTime? now,
  }) {
    final catalog = now == null
        ? this.termCatalog
        : CourseTermCatalog.build(
            courses: this.courses,
            assignments: [..._assignments, ..._hiddenAssignments],
            notices: _courseNotices.items,
            preferences: _courseTermPreferences,
            now: now,
            coursework: _courseworkState,
            unfollowedCourseKeys: _unfollowed,
            hiddenAssignmentIds: {for (final a in _hiddenAssignments) a.id},
            changes: changes,
          );
    return List.unmodifiable([
      for (final a in this.statsAssignments)
        if (catalog.matchesAssignmentInStatsScope(a, scope)) a,
    ]);
  }

  List<Assignment> _homeCatalogAssignmentsWithSelectedCourse(
    String? selectedCourseKey,
  ) {
    final activeCatalog = this.homeCatalogAssignments;
    if (selectedCourseKey == null ||
        !this.follows(selectedCourseKey) ||
        this.termCatalog.isBlocked(selectedCourseKey) ||
        this.termCatalog.isActiveOrRecalled(selectedCourseKey)) {
      return activeCatalog;
    }
    final activeIds = {for (final a in activeCatalog) a.id};
    final extra = <Assignment>[];
    for (final group in this.localRecordGroups) {
      if (group.hidden) continue;
      if (group.primary.courseKey != selectedCourseKey) continue;
      for (final source in group.sources) {
        if (!activeIds.contains(source.id)) {
          extra.add(source);
        }
      }
    }
    if (extra.isEmpty) return activeCatalog;
    return List<Assignment>.unmodifiable([...activeCatalog, ...extra]);
  }

  Set<String> _effectiveHiddenAssignmentIds() => {
        for (final item in _hiddenAssignments) item.id,
        for (final group in this.hiddenCourseworkGroups)
          for (final source in group.sources) source.id,
      };

  List<CourseworkGroup> get _hiddenCourseworkGroups => List.unmodifiable(
        this.localRecordGroups.where((group) => group.hidden),
      );

  List<CourseworkGroup> get _localCourseTaskGroups => List.unmodifiable(
        this.localRecordGroups.where(
              (group) => !group.hidden && group.primary.hasCourseTaskIdentity,
            ),
      );

  CourseworkGroup? _courseworkGroupFor(String assignmentId) => this
      .localRecordGroups
      .where((group) =>
          group.sources.any((assignment) => assignment.id == assignmentId))
      .firstOrNull;

  Assignment? _findAssignment(String assignmentId) {
    for (final assignment in _assignments) {
      if (assignment.id == assignmentId) {
        return assignment;
      }
    }
    return null;
  }

  Assignment? _findAnyAssignment(String assignmentId) {
    final visible = this.findAssignment(assignmentId);
    if (visible != null) return visible;
    for (final assignment in _hiddenAssignments) {
      if (assignment.id == assignmentId) {
        return assignment;
      }
    }
    return null;
  }

  Map<String, Assignment> _buildDailyPlanAssignmentLookup() {
    if (_homePreviewAssignments.isEmpty) {
      if (_assignments.isEmpty && _hiddenAssignments.isEmpty) {
        return const <String, Assignment>{};
      }
      return Map<String, Assignment>.unmodifiable({
        for (final assignment in _hiddenAssignments) assignment.id: assignment,
        for (final assignment in _assignments) assignment.id: assignment,
      });
    }
    final merged = LocalAssignmentRepository.mergeAssignments(
      [..._assignments, ..._hiddenAssignments],
      _homePreviewAssignments,
      hiddenCompletedIds: const {},
      includeCompleted: true,
    );
    return Map<String, Assignment>.unmodifiable({
      for (final assignment in merged) assignment.id: assignment,
    });
  }

  void _replaceAssignmentsForTest(List<Assignment> assignments) {
    _assignments
      ..clear()
      ..addAll(assignments);
    _invalidateHomeDisplayIndex();
  }

  Future<bool> _saveHomeFilters(HomeFilters next, int expectedEpoch) {
    final account = _account;
    if (account == null || !_isSessionStateCurrent(epoch: expectedEpoch)) {
      return Future<bool>.value(false);
    }
    final encoded = next.encode();
    final write = (_filterWrites ?? Future<void>.value()).then((_) async {
      if (!_isSessionStateCurrent(
        epoch: expectedEpoch,
        account: account,
        checkAccount: true,
      )) {
        return false;
      }
      try {
        await repository.saveHomeFilters(next, account);
      } on StaleSessionWriteException {
        return false;
      } catch (error) {
        if (_isSessionStateCurrent(
          epoch: expectedEpoch,
          account: account,
          checkAccount: true,
        )) {
          _error = _friendlyError(error);
          _notify();
        }
        return false;
      }
      if (!_isSessionStateCurrent(
        epoch: expectedEpoch,
        account: account,
        checkAccount: true,
      )) {
        return false;
      }
      _error = null;
      homeFilters = HomeFilters.decode(encoded);
      _notify();
      return true;
    });
    _filterWrites = write.then<void>((_) {}, onError: (Object _) {});
    return write;
  }

  Future<bool> _saveNotebook(
    StudyNotebook Function(StudyNotebook) update,
    int expectedEpoch,
  ) async {
    final account = _account;
    var saved = false;
    await _run(() async {
      if (account == null ||
          !_isSessionStateCurrent(
            epoch: expectedEpoch,
            account: account,
            checkAccount: true,
            requireNotDisposed: false,
          )) {
        return;
      }
      final session = _captureSession();
      if (!await _republishCloudStateIfPending() ||
          !_isSessionCurrent(session)) {
        return;
      }
      final next = await _saveLocalNotebook(session, update);
      if (!_isSessionStateCurrent(
        epoch: expectedEpoch,
        requireNotDisposed: false,
      )) {
        return;
      }
      final previous = notebook;
      notebook = next;
      _invalidatePinnableKeys();
      saved = true;
      await _afterManualNotebookSaved(previous, session);
    });
    return saved;
  }

  Future<StudyNotebook> _saveLocalNotebook(
    _SessionSnapshot session,
    StudyNotebook Function(StudyNotebook) update,
  ) async {
    final account = session.account!;
    final previous = _cloudSettings.metadata;
    final (next, settings) = await repository.saveTrackedNotebook(
      account,
      update,
      now: _clock(),
      canCommit: _scopedWriteGateFor(session),
    );
    if (_isSessionCurrent(session)) {
      _cloudSettings = settings;
      final pending = settings.metadata?.dirtyEntryIds;
      if (pending != null &&
          pending.isNotEmpty &&
          !identical(previous, settings.metadata)) {
        _scheduleCloudEdit();
      }
    }
    return next;
  }

  Future<void> _afterManualNotebookSaved(
    StudyNotebook previous,
    _SessionSnapshot session, {
    bool refreshAll = false,
  }) async {
    if (!_isSessionCurrent(session)) return;
    await _cleanupRemovedManualAttachments(previous, notebook);
    if (!_isSessionCurrent(session)) return;
    if (!refreshAll &&
        (_pinsNeedSave || _pinned.keys.any(ManualEntry.isManualKey))) {
      final remaining = {for (final entry in notebook.entries) entry.id};
      await _prunePins(knownRemovedManual: {
        for (final entry in previous.entries)
          if (!remaining.contains(entry.id)) entry.id,
      });
    }
    if (!_isSessionCurrent(session)) return;
    final manualSucceeded = await _afterAssignmentsChanged(
      updateAssignmentReminders: refreshAll,
      updateSummary: refreshAll,
      updateWidget: refreshAll,
    );
    if (!_isSessionCurrent(session)) return;
    await _recordManualCancellationOutcomes(
      previous,
      notebook,
      rescheduleSucceeded: manualSucceeded,
    );
  }

  Future<bool> _savePersonal(
    PersonalWorkspace Function(PersonalWorkspace) update,
    int expectedEpoch,
  ) async {
    final account = _account;
    var saved = false;
    await _run(() async {
      if (account == null ||
          !_isSessionStateCurrent(
            epoch: expectedEpoch,
            account: account,
            checkAccount: true,
            requireNotDisposed: false,
          )) {
        return;
      }
      final session = _captureSession();
      if (!await _republishCloudStateIfPending() ||
          !_isSessionCurrent(session)) {
        return;
      }
      final (:previous, :next) = await repository.updatePersonalWorkspace(
        account,
        update,
        canCommit: _scopedWriteGateFor(session),
      );
      if (!_isSessionStateCurrent(
        epoch: expectedEpoch,
        requireNotDisposed: false,
      )) {
        return;
      }
      personal = next;
      saved = true;
      final summarySettingsChanged =
          previous.summaryEnabled != personal.summaryEnabled ||
              previous.summaryHour != personal.summaryHour ||
              previous.summaryMinute != personal.summaryMinute;
      final plansChanged = AssignmentPersonalStateCoordinator.dailyPlansChanged(
        previous.plans,
        personal.plans,
      );
      final needSummary = summarySettingsChanged ||
          ((previous.summaryEnabled || personal.summaryEnabled) &&
              plansChanged);
      if (needSummary) {
        await _afterAssignmentsChanged(
          updateAssignmentReminders: false,
          updateSummary: true,
          updateManual: false,
          updateWidget: false,
        );
      }
    });
    return saved;
  }

  Future<bool> _markNoticeLocalRead(
    String noticeId, {
    bool read = true,
    int expectedEpoch = -1,
  }) async {
    final epoch = expectedEpoch >= 0 ? expectedEpoch : _generation;
    if (expectedEpoch >= 0 && expectedEpoch != _generation) return false;
    final account = _account;
    var saved = false;
    await _run(() async {
      if (account == null ||
          !_isSessionStateCurrent(
            epoch: epoch,
            account: account,
            checkAccount: true,
          )) {
        return;
      }
      final next = _courseNotices.markLocalRead(noticeId, read: read);
      await repository.saveCourseNotices(next, account);
      if (!_isSessionStateCurrent(
        epoch: epoch,
        account: account,
        checkAccount: true,
      )) {
        return;
      }
      _courseNotices = next;
      saved = true;
    });
    return saved;
  }

  Future<bool> _markAllNoticesLocalRead({Iterable<String>? noticeIds}) async {
    final account = _account;
    final epoch = _generation;
    var saved = false;
    await _run(() async {
      if (account == null ||
          !_isSessionStateCurrent(
            epoch: epoch,
            account: account,
            checkAccount: true,
            requireNotDisposed: false,
          )) {
        return;
      }
      final next =
          _courseNotices.markAllLocalRead(noticeIds: noticeIds?.toSet());
      await repository.saveCourseNotices(next, account);
      if (!_isSessionStateCurrent(
        epoch: epoch,
        account: account,
        checkAccount: true,
        requireNotDisposed: false,
      )) {
        return;
      }
      _courseNotices = next;
      saved = true;
    });
    return saved;
  }

  Future<ManualEntry?> _createReminderFromNotice(
    CourseNotice notice, {
    required DateTime remindAt,
    int expectedEpoch = -1,
  }) async {
    final epoch = expectedEpoch >= 0 ? expectedEpoch : _generation;
    if (expectedEpoch >= 0 && expectedEpoch != _generation) return null;
    final account = _account;
    ManualEntry? created;
    await _run(() async {
      if (account == null ||
          !_isSessionStateCurrent(
            epoch: epoch,
            account: account,
            checkAccount: true,
          )) {
        return;
      }
      final session = _captureSession();
      if (!await _republishCloudStateIfPending() ||
          !_isSessionCurrent(session)) {
        return;
      }
      final currentNotice = _courseNotices.items
          .where((item) => item.id == notice.id)
          .firstOrNull;
      final linkedId =
          currentNotice?.linkedManualEntryId ?? notice.linkedManualEntryId;
      final existing =
          notebook.entries.where((e) => e.id == linkedId).firstOrNull;
      if (existing != null) {
        created = existing;
        return;
      }
      if (notebook.entries.length >= 500) {
        _error = '待办已达 500 条上限，请清理后再添加';
        return;
      }
      final rawTitle = '[课程通知] ${notice.title}';
      final entryTitle =
          rawTitle.length > 200 ? rawTitle.substring(0, 200) : rawTitle;
      final entryCourse = notice.courseName == '通知中心' ? '' : notice.courseName;
      final entryNote = notice.summary.length > 500
          ? notice.summary.substring(0, 500)
          : notice.summary;
      final entry = ManualEntry(
        id: this.newManualEntryId(),
        title: entryTitle,
        kind: 'todo',
        course: entryCourse.length > 200
            ? entryCourse.substring(0, 200)
            : entryCourse,
        note: entryNote,
        at: remindAt.toUtc(),
        remind: true,
        updatedAt: _clock(),
      );
      final nextNotebook = await _saveLocalNotebook(session,
          (current) => current.withEntries([...current.entries, entry]));
      if (!_isSessionStateCurrent(
        epoch: epoch,
        account: account,
        checkAccount: true,
      )) {
        return;
      }
      final previous = notebook;
      notebook = nextNotebook;
      _invalidatePinnableKeys();
      await _afterManualNotebookSaved(previous, session, refreshAll: true);
      if (!_isSessionStateCurrent(
        epoch: epoch,
        account: account,
        checkAccount: true,
      )) {
        return;
      }
      final nextNotices = _courseNotices.bindManualEntry(notice.id, entry.id);
      await repository.saveCourseNotices(nextNotices, account);
      if (!_isSessionStateCurrent(
        epoch: epoch,
        account: account,
        checkAccount: true,
      )) {
        return;
      }
      _courseNotices = nextNotices;
      created = notebook.entries.firstWhere((item) => item.id == entry.id);
    });
    return created;
  }

  Future<ManualEntry?> _createTodoFromChapterNode(
    CourseChapterSnapshot snapshot,
    ChapterNode node, {
    DateTime? remindAt,
    int minutes = 30,
    int expectedEpoch = -1,
  }) async {
    final epoch = expectedEpoch >= 0 ? expectedEpoch : _generation;
    if (expectedEpoch >= 0 && expectedEpoch != _generation) return null;
    final account = _account;
    ManualEntry? created;
    await _run(() async {
      if (account == null ||
          !_isSessionStateCurrent(
            epoch: epoch,
            account: account,
            checkAccount: true,
          )) {
        return;
      }
      final session = _captureSession();
      if (!await _republishCloudStateIfPending() ||
          !_isSessionCurrent(session)) {
        return;
      }
      final currentNode = _courseChapters.byCourse[snapshot.courseKey]?.nodes
          .where((item) => item.sectionId == node.sectionId)
          .firstOrNull;
      final linkedId =
          currentNode?.linkedManualEntryId ?? node.linkedManualEntryId;
      final existing =
          notebook.entries.where((e) => e.id == linkedId).firstOrNull;
      if (existing != null) {
        created = existing;
        return;
      }
      if (notebook.entries.length >= 500) {
        _error = '待办已达 500 条上限，请清理后再添加';
        return;
      }
      final rawTitle = '[章节任务点] ${node.code} ${node.title}';
      final entryTitle =
          rawTitle.length > 200 ? rawTitle.substring(0, 200) : rawTitle;
      final entryNote = node.state == ChapterTaskState.pendingPoints
          ? '待完成任务点：${node.pendingPoints} 个'
          : '';
      final entry = ManualEntry(
        id: this.newManualEntryId(),
        title: entryTitle,
        kind: 'todo',
        course: snapshot.courseName.length > 200
            ? snapshot.courseName.substring(0, 200)
            : snapshot.courseName,
        note: entryNote,
        at: remindAt?.toUtc(),
        remind: remindAt != null,
        minutes: minutes.clamp(0, 1440),
        updatedAt: _clock(),
      );
      final nextNotebook = await _saveLocalNotebook(session,
          (current) => current.withEntries([...current.entries, entry]));
      if (!_isSessionStateCurrent(
        epoch: epoch,
        account: account,
        checkAccount: true,
      )) {
        return;
      }
      final previous = notebook;
      notebook = nextNotebook;
      _invalidatePinnableKeys();
      await _afterManualNotebookSaved(previous, session, refreshAll: true);
      if (!_isSessionStateCurrent(
        epoch: epoch,
        account: account,
        checkAccount: true,
      )) {
        return;
      }
      final nextCatalog = _courseChapters.bindManualEntry(
        snapshot.courseKey,
        node.sectionId,
        entry.id,
      );
      await repository.saveCourseChapters(nextCatalog, account);
      if (!_isSessionStateCurrent(
        epoch: epoch,
        account: account,
        checkAccount: true,
      )) {
        return;
      }
      _courseChapters = nextCatalog;
      created = notebook.entries.firstWhere((item) => item.id == entry.id);
    });
    return created;
  }

  Future<bool> _acknowledgeDeadlineAlert(String changeId) async {
    final normalized = changeId.trim();
    if (normalized.isEmpty) return false;
    if (_acknowledgedDeadlineChangeIds.contains(normalized)) return true;
    final snap = _captureSession();
    if (!snap.authenticated || snap.account == null) return false;
    var nextSet = <String>{..._acknowledgedDeadlineChangeIds, normalized};
    try {
      await _runScopedWrite(snap, (prefs) async {
        final durable =
            await repository.readAcknowledgedDeadlineChangeIdsInPrefs(prefs);
        final merged = <String>{
          ..._acknowledgedDeadlineChangeIds,
          ...durable,
        };
        final nextOrdered = <String>[
          normalized,
          for (final c in changes)
            if (merged.contains(c.effectiveChangeId) &&
                c.effectiveChangeId != normalized)
              c.effectiveChangeId,
          for (final id in merged)
            if (id != normalized) id,
        ];
        nextSet = nextOrdered.take(300).toSet();
        await repository.writeAcknowledgedDeadlineChangeIdsInPrefs(
          prefs,
          nextOrdered,
        );
      });
    } on StaleSessionWriteException {
      return false;
    } on LocalStorageLeaseReleaseException {
      const warning = '时间变更提醒确认状态已保存，本机写入通道释放未确认，请稍后重试其他写入';
      if (snap.generation == _generation &&
          !_recoveryWarnings.contains(warning)) {
        _recoveryWarnings.add(warning);
      }
    } catch (_) {
      return false;
    }
    if (!_isSessionCurrent(snap)) return false;
    _acknowledgedDeadlineChangeIds = nextSet;
    _notify();
    return true;
  }

  Future<bool> _mutateCourseworkState(
    _SessionSnapshot snap,
    LocalCourseworkState? Function(LocalCourseworkState current) transform, {
    required String leaseWarning,
  }) async {
    var saved = false;
    await _run(() async {
      if (!_isSessionCurrent(snap) || !await _republishCloudStateIfPending()) {
        return;
      }
      final gate = _scopedWriteGateFor(snap);
      late LocalCourseworkState next;
      var changed = false;
      var accepted = false;
      try {
        next = await repository.mutateCourseworkState(
          snap.account!,
          canCommit: gate,
          transform: (current, _) async {
            final proposed = transform(current);
            accepted = proposed != null;
            next = proposed ?? current;
            changed = next != current;
            if (changed && await gate()) await _markReminderMutationPending();
            return next;
          },
        );
      } on StaleSessionWriteException {
        return;
      } on LocalStorageLeaseReleaseException {
        if (snap.generation == _generation &&
            !_recoveryWarnings.contains(leaseWarning)) {
          _recoveryWarnings.add(leaseWarning);
        }
      } catch (_) {
        return;
      }
      if (!_isSessionCurrent(snap)) return;
      final memoryChanged = _courseworkState != next;
      _courseworkState = next;
      saved = accepted;
      if (!changed && !memoryChanged) return;
      if (changed) _scheduleCloudEdit(settings: true);
      _invalidateHomeDisplayIndex();
      await _afterAssignmentsChanged(
        updateSummary: true,
        updateManual: false,
        updateWidget: true,
      );
      if (_isSessionCurrent(snap)) _notify();
    });
    return saved;
  }

  Future<bool> _setManualDeadline(Assignment assignment, DateTime? at) async {
    final snap = _captureSession();
    if (!snap.authenticated || snap.account == null || assignment.isExam) {
      return false;
    }
    return _mutateCourseworkState(
      snap,
      (state) {
        final current = this.findAnyAssignment(assignment.id) ?? assignment;
        return AssignmentPersonalStateCoordinator.computeManualDeadlineState(
          currentState: state,
          target: current,
          at: at,
        );
      },
      leaseWarning: '手动截止状态已保存，本机写入通道释放未确认，请稍后重试其他写入',
    );
  }

  Future<bool> _setLocallyCompleted(
    Assignment assignment,
    bool completed,
  ) async {
    final snap = _captureSession();
    if (!snap.authenticated || snap.account == null) return false;
    return _mutateCourseworkState(
      snap,
      (state) {
        final current = this.findAnyAssignment(assignment.id) ?? assignment;
        return AssignmentPersonalStateCoordinator.computeLocallyCompletedState(
          currentState: state,
          target: current,
          completed: completed,
        );
      },
      leaseWarning: '本机完成状态已保存，本机写入通道释放未确认，请稍后重试其他写入',
    );
  }

  Future<void> _reconcileCourseworkState() async {
    final snap = _captureSession();
    if (!snap.authenticated ||
        snap.account == null ||
        _journalRestoreFailed ||
        repository.recoveryWarning != null ||
        !await _republishCloudStateIfPending()) {
      return;
    }
    late LocalCourseworkState reconciled;
    try {
      reconciled = await repository.mutateCourseworkState(
        snap.account!,
        canCommit: _scopedWriteGateFor(snap),
        transform: (current, raw) async {
          reconciled = current.isEmpty || repository.syncCheckpointNeedsRecovery
              ? current
              : CourseworkDeadline.reconcileWithAssignments(
                  current,
                  [..._assignments, ..._hiddenAssignments],
                  syncedCanonicalKeys: await _syncedCourseworkKeys(snap, raw),
                  onAliasConflict: (key) {
                    if (_isSessionCurrent(snap) &&
                        _courseworkAliasConflictsForSession().add(key)) {
                      assignmentStoreLogWarning?.call(
                        'sync',
                        'coursework_alias_conflict',
                        'Legacy coursework aliases hold conflicting local values',
                        null,
                      );
                    }
                  },
                );
          return reconciled;
        },
      );
    } on StaleSessionWriteException {
      return;
    } on LocalStorageLeaseReleaseException {
      const warning = '个人截止状态已同步清理，本机写入通道释放未确认，请稍后重试其他写入';
      if (snap.generation == _generation &&
          !_recoveryWarnings.contains(warning)) {
        _recoveryWarnings.add(warning);
      }
    } catch (_) {
      const warning = '部分个人截止状态同步整理未能保存，请稍后重试';
      if (snap.generation == _generation &&
          !_recoveryWarnings.contains(warning)) {
        _recoveryWarnings.add(warning);
      }
      return;
    }
    if (!_isSessionCurrent(snap) || reconciled == _courseworkState) return;
    _courseworkState = reconciled;
    _invalidateHomeDisplayIndex();
  }

  Set<String> _pinAliases(Assignment assignment) =>
      AssignmentPersonalStateCoordinator.pinAliases(
        assignment,
        courseworkGroups: courseworkGroups,
      );

  void _invalidatePinnableKeys() =>
      _pinnableKeysCache = _pinnableKeysCacheMinute = null;

  Set<String> _pinnableKeys() {
    final now = _clock();
    final minute = now.millisecondsSinceEpoch ~/ 60000;
    if (_pinnableKeysCache != null && _pinnableKeysCacheMinute == minute) {
      return _pinnableKeysCache!;
    }
    _pinnableKeysCacheMinute = minute;
    return _pinnableKeysCache = {
      for (final item in visibleAssignments) AssignmentStore.pinKeyOf(item),
      for (final entry in notebook.entries)
        if (!entry.done) AssignmentStore.manualPinKeyOf(entry),
    };
  }

  bool _canTogglePin(Assignment assignment) =>
      _manageBackgroundSchedule &&
      _authenticated &&
      _account != null &&
      _pinnableKeys().contains(AssignmentStore.pinKeyOf(assignment));

  bool _canToggleManualPin(ManualEntry entry) =>
      _manageBackgroundSchedule &&
      _authenticated &&
      _account != null &&
      !entry.done &&
      _pinnableKeys().contains(AssignmentStore.manualPinKeyOf(entry));

  Future<bool> _togglePinKey(
    String key,
    Iterable<String> aliases,
    bool Function() canToggle,
  ) async {
    if (!canToggle()) return false;
    final pin = !pinnedAssignments.containsAny([key, ...aliases]);
    return _queuePinChange(
      (pins) => pins.containsAny([key, ...aliases]) == pin
          ? pins
          : pins.toggle(key, aliases),
      canApply: canToggle,
    );
  }

  Future<bool> _reorderPinned(List<String> visibleOrderedKeys) async {
    if (_account == null || !_authenticated || !_manageBackgroundSchedule) {
      return false;
    }
    final cleanOrdered = [
      for (final raw in visibleOrderedKeys)
        if (raw.trim().isNotEmpty) raw.trim(),
    ];
    // Filters may hide pinned slots; only the visible subset is reordered.
    PinnedAssignments? reorder(PinnedAssignments pins) =>
        AssignmentPersonalStateCoordinator.validateAndReorderVisiblePins(
          current: pins,
          visibleOrderedKeys: cleanOrdered,
          pinnableKeys: _pinnableKeys(),
        );
    if (reorder(pinnedAssignments) == null) return false;
    return _queuePinChange(reorder);
  }

  Future<bool> _queuePinChange(
    PinnedAssignments? Function(PinnedAssignments) apply, {
    bool Function()? canApply,
  }) {
    final session = _captureSession();
    final change = (epoch: session.generation, apply: apply);
    bool current() =>
        _isSessionCurrent(session) && _pendingPinChanges.contains(change);
    final sessionGate = _scopedWriteGateFor(session);
    _pendingPinChanges.add(change);
    if (_error == AssignmentStore._pinSaveError) _error = null;
    final write = _enqueueOperation(() async {
      try {
        if (!current() ||
            !await _republishCloudStateIfPending() ||
            !current() ||
            !(canApply?.call() ?? true)) {
          return false;
        }
        // Apply the intent to the latest committed state. An older failed
        // write cannot leak its changes into this write or undo this edit.
        final next = apply(_pinned);
        if (next == null) return false;
        final saved = await _savePins(
          next,
          session.account!,
          session.generation,
          canCommit: () async => current() && await sessionGate() && current(),
        );
        if (!saved || !current()) return false;
        _pinned = next;
        _pinsNeedSave = false;
        _scheduleCloudEdit(settings: true);
        return true;
      } catch (error, stack) {
        if (current()) {
          assignmentStoreLogWarning?.call(
            'storage',
            'pin_save',
            'Local pin change could not be saved',
            stack,
          );
          _error = AssignmentStore._pinSaveError;
        }
        return false;
      } finally {
        final notify = current();
        _pendingPinChanges.remove(change);
        if (notify) this._notify();
      }
    });
    this._notify();
    return write;
  }

  bool _ownsAuthenticatedSession(int generation, String? account) =>
      account != null &&
      _isSessionStateCurrent(
        epoch: generation,
        account: account,
        checkAccount: true,
      );

  Future<bool> _savePins(
    PinnedAssignments pins,
    String account,
    int generation, {
    required Future<bool> Function() canCommit,
    bool requireMirror = false,
  }) async {
    try {
      await repository.savePinnedAssignments(pins, account,
          canCommit: canCommit);
      return true;
    } on StaleSessionWriteException {
      return false;
    } on LocalPinMirrorWriteException {
      const warning = '置顶已保存，旧版兼容记录暂未更新';
      if (_ownsAuthenticatedSession(generation, account) &&
          !_recoveryWarnings.contains(warning)) {
        _recoveryWarnings.add(warning);
      }
      return !requireMirror;
    } on LocalStorageLeaseReleaseException {
      const warning = '置顶状态已保存，本机写入通道释放未确认，请稍后重试其他写入';
      if (_ownsAuthenticatedSession(generation, account) &&
          !_recoveryWarnings.contains(warning)) {
        _recoveryWarnings.add(warning);
      }
      return true;
    }
  }

  Future<void> _prunePins({Set<String> knownRemovedManual = const {}}) async {
    if (!await _republishCloudStateIfPending()) return;
    final account = _account;
    // Only the foreground store manages pins, and never prune after a
    // failed/damaged journal read. Keys absent merely due to unfollowed
    // courses, partial sync frames, or filters must remain pinned on disk.
    if (!_manageBackgroundSchedule ||
        !_authenticated ||
        account == null ||
        (_pinned.isEmpty && !_pinsNeedSave) ||
        _journalRestoreFailed ||
        repository.recoveryWarning != null) {
      return;
    }
    final metadata = _cloudSettings.metadata;
    final syncing = metadata?.enabled == true;
    final retained = AssignmentPersonalStateCoordinator.computePrunedPins(
      current: _pinned,
      localRecordGroups: localRecordGroups,
      notebook: notebook,
      now: _clock(),
      isLocallyCompleted: this.isLocallyCompleted,
      knownManualDeletions: syncing
          ? {...metadata!.tombstones.keys, ...knownRemovedManual}
          : null,
    );
    if (retained == _pinned && !_pinsNeedSave) return;
    final beforePrune = _pinned;
    final previousPending = _pinsNeedSave;
    _pinned = retained;
    _pinsNeedSave = true;
    final session = _captureSession();
    final generation = session.generation;
    final gate = _scopedWriteGateFor(session);
    try {
      final persisted = await _savePins(_pinned, account, generation,
          canCommit: () async =>
              await gate() && repository.recoveryWarning == null,
          requireMirror: syncing);
      if (_ownsAuthenticatedSession(generation, account)) {
        if (persisted) {
          _pinsNeedSave = false;
        } else if (repository.recoveryWarning != null) {
          _pinned = beforePrune;
          _pinsNeedSave = previousPending;
        }
      }
    } catch (_, stack) {
      assignmentStoreLogWarning?.call('storage', 'pin_prune',
          'Pruned pins could not be saved; the snapshot is pending', stack);
    }
  }

  Future<bool> _mutateCourseTermPreferences(
    _SessionSnapshot snap,
    CourseTermPreferences Function(CourseTermPreferences current) transform, {
    required String leaseWarning,
  }) async {
    var saved = false;
    await _run(() async {
      if (!_isSessionCurrent(snap) || !await _republishCloudStateIfPending()) {
        return;
      }
      final next = transform(_courseTermPreferences);
      if (next == _courseTermPreferences) {
        saved = true;
        return;
      }
      await _markReminderMutationPending();
      if (!_isSessionCurrent(snap)) return;
      try {
        await _runScopedWrite(
          snap,
          (prefs) => repository.writeCourseTermPreferencesInPrefs(prefs, next),
        );
      } on StaleSessionWriteException {
        return;
      } on LocalStorageLeaseReleaseException {
        if (snap.generation == _generation &&
            !_recoveryWarnings.contains(leaseWarning)) {
          _recoveryWarnings.add(leaseWarning);
        }
      } catch (_) {
        return;
      }
      if (!_isSessionCurrent(snap)) return;
      _courseTermPreferences = next;
      _scheduleCloudEdit(settings: true);
      _invalidateHomeDisplayIndex();
      saved = true;
      await _afterAssignmentsChanged(
        updateSummary: true,
        updateManual: false,
        updateWidget: true,
      );
      if (_isSessionCurrent(snap)) _notify();
    });
    return saved;
  }

  Future<bool> _setCourseManualTerm(
    String courseKey,
    AcademicTerm? term,
  ) async {
    final snap = _captureSession();
    if (!snap.authenticated || snap.account == null) return false;
    return _mutateCourseTermPreferences(
      snap,
      (current) => current.withManualTerm(courseKey, term?.key),
      leaseWarning: '学期归属已保存，本机写入通道释放未确认，请稍后重试其他写入',
    );
  }

  Future<bool> _setCourseArchiveMode(
    String courseKey,
    CourseArchiveMode mode,
  ) async {
    final snap = _captureSession();
    if (!snap.authenticated || snap.account == null) return false;
    return _mutateCourseTermPreferences(
      snap,
      (current) => current.withArchiveMode(courseKey, mode),
      leaseWarning: '课程归档状态已保存，本机写入通道释放未确认，请稍后重试其他写入',
    );
  }

  Future<bool> _batchUpdateCourseTerms({
    required Iterable<String> courseKeys,
    AcademicTerm? manualTerm,
    bool updateManualTerm = false,
    CourseArchiveMode? archiveMode,
    CourseBlockMode? blockMode,
  }) async {
    final keys = AssignmentPersonalStateCoordinator.normalizeCourseKeys(
      courseKeys,
    );
    if (!AssignmentPersonalStateCoordinator.hasBatchCourseTermChanges(
      courseKeys: keys,
      updateManualTerm: updateManualTerm,
      archiveMode: archiveMode,
      blockMode: blockMode,
    )) {
      return true;
    }
    final snap = _captureSession();
    if (!snap.authenticated || snap.account == null) return false;
    final saved = await _mutateCourseTermPreferences(
      snap,
      (current) =>
          AssignmentPersonalStateCoordinator.applyBatchCourseTermUpdates(
        current: current,
        courseKeys: keys,
        manualTerm: manualTerm,
        updateManualTerm: updateManualTerm,
        archiveMode: archiveMode,
        blockMode: blockMode,
      ),
      leaseWarning: '批量课程设置已保存，本机写入通道释放未确认，请稍后重试其他写入',
    );
    if (saved && _isSessionCurrent(snap)) {
      final cleared =
          AssignmentPersonalStateCoordinator.clearedCourseFilterIfBlocked(
        currentFilters: homeFilters,
        updatedCourseKeys: keys,
        isCourseBlocked: termCatalog.isBlocked,
      );
      if (cleared != null) {
        await this.saveHomeFilters(cleared, snap.generation);
      }
    }
    return saved;
  }

  Future<bool> _setCourseBlockMode(
    String courseKey,
    CourseBlockMode mode,
  ) async {
    final snap = _captureSession();
    if (!snap.authenticated || snap.account == null) return false;
    final saved = await _mutateCourseTermPreferences(
      snap,
      (current) => current.withBlockMode(courseKey, mode),
      leaseWarning: '课程屏蔽状态已保存，本机写入通道释放未确认，请稍后重试其他写入',
    );
    if (saved && _isSessionCurrent(snap)) {
      final cleared =
          AssignmentPersonalStateCoordinator.clearedCourseFilterIfBlocked(
        currentFilters: homeFilters,
        updatedCourseKeys: {courseKey},
        isCourseBlocked: termCatalog.isBlocked,
      );
      if (cleared != null) {
        await this.saveHomeFilters(cleared, snap.generation);
      }
    }
    return saved;
  }

  Future<bool> _dismissCourseRecall(String courseKey) async {
    final snap = _captureSession();
    if (!snap.authenticated || snap.account == null) return false;
    return _mutateCourseTermPreferences(
      snap,
      (current) => AssignmentPersonalStateCoordinator.applyDismissCourseRecall(
        current: current,
        courseKey: courseKey,
        latestRecallEventUtc:
            termCatalog.entryFor(courseKey)?.latestRecallEventUtc,
        now: _clock(),
      ),
      leaseWarning: '召回忽略状态已保存，本机写入通道释放未确认，请稍后重试其他写入',
    );
  }

  Future<bool> _archivePastCourses() async {
    final snap = _captureSession();
    if (!snap.authenticated || snap.account == null) return false;
    return _mutateCourseTermPreferences(
      snap,
      (current) =>
          current.withBatchArchive(termCatalog.archivablePastCourseKeys),
      leaseWarning: '往期课程已批量归档，本机写入通道释放未确认，请稍后重试其他写入',
    );
  }

  Future<String?> _saveDisplay(DisplayPreferences next) {
    final snap = _captureSession();
    display = next;
    // Serialize preference writes independently of coursework operations.
    final write = (_displayWrites ?? Future<void>.value()).then((_) async {
      final prefs = await SharedPreferences.getInstance();
      final previous =
          DisplayPreferences.decode(prefs.getString('display_preferences_v1'));
      if (!await prefs.setString('display_preferences_v1', next.encode())) {
        throw StateError('显示设置未能保存');
      }
      return (
        rangeChanged: previous.widgetRange != next.widgetRange,
        themeChanged: previous.themeMode != next.themeMode,
      );
    });
    _displayWrites = write.then<void>((_) {}, onError: (Object _) {});
    _notify();
    return _finishDisplaySave(next, write, snap);
  }

  Future<String?> _finishDisplaySave(
    DisplayPreferences next,
    Future<({bool rangeChanged, bool themeChanged})> write,
    _SessionSnapshot snap,
  ) async {
    final ({bool rangeChanged, bool themeChanged}) changes;
    try {
      changes = await write;
    } catch (_) {
      return '显示设置未能保存，当前调整仅在本次使用时生效';
    }
    String? widgetError;
    if (changes.rangeChanged &&
        _isSessionCurrent(snap) &&
        display.widgetRange == next.widgetRange) {
      final effectiveCoursework = snap.authenticated
          ? _courseworkState
          : const LocalCourseworkState.empty();
      final now = _clock();
      final activeCatalog = snap.authenticated ? termCatalog : null;
      final items = next.forWidget(
        snap.authenticated ? courseAssignments : <Assignment>[],
        now,
        coursework: effectiveCoursework,
      );
      try {
        await _runScopedWrite(
          snap,
          (_) {
            widgetSnapshotService.clock = _clock;
            widgetSnapshotService.courseworkState = effectiveCoursework;
            widgetSnapshotService.termCatalog = activeCatalog;
            return widgetSnapshotService.saveAssignmentsForContext(
              items,
              authenticated: snap.authenticated,
              range: next.widgetRange,
            );
          },
        );
      } on StaleSessionWriteException {
        // Session switched before coursework snapshot committed.
      } catch (_) {
        widgetError = '显示设置已保存，小组件更新失败，请稍后刷新';
      }
    }
    if (changes.themeChanged &&
        _manageBackgroundSchedule &&
        !_disposed &&
        display.themeMode == next.themeMode) {
      try {
        await widgetSnapshotService.syncThemeMode(next.themeMode);
        _widgetThemeSyncPending = false;
      } on MissingPluginException {
        _widgetThemeSyncPending = false;
      } catch (_) {
        _widgetThemeSyncPending = true;
        widgetError ??= '显示设置已保存，小组件更新失败，请稍后刷新';
      }
    }
    return widgetError;
  }

  Future<void> _followCourse(String key, bool followed) {
    final snap = _captureSession();
    return _run(() async {
      if (!_isSessionCurrent(snap)) return;
      await _markReminderMutationPending();
      if (!_isSessionCurrent(snap)) return;
      final next = {..._unfollowed};
      if (followed) {
        next.remove(key);
      } else {
        next.add(key);
      }
      try {
        await _runScopedWrite(snap, (prefs) async {
          if (!await prefs.setStringList('unfollowed_courses', next.toList())) {
            throw StateError('课程关注设置未能保存，请重试');
          }
        });
      } on StaleSessionWriteException {
        return;
      }
      if (!_isSessionCurrent(snap)) return;
      _unfollowed
        ..clear()
        ..addAll(next);
      _invalidateHomeDisplayIndex();
      await _afterAssignmentsChanged();
    });
  }

  Future<bool> _setAssignmentsHidden(
    Iterable<String> assignmentIds,
    bool hidden,
  ) async {
    final ids = assignmentIds.toSet();
    if (ids.isEmpty) return true;
    final epoch = accountEpoch;
    final account = _account;
    final accountHash = _accountHash;
    if (!_authenticated || account == null || accountHash == null) {
      return false;
    }
    var saved = false;
    await _run(() async {
      if (!_isSessionStateCurrent(
        epoch: epoch,
        account: account,
        checkAccount: true,
        accountHash: accountHash,
        checkAccountHash: true,
        requireNotDisposed: false,
      )) {
        return;
      }
      await _markReminderMutationPending();
      if (!_isSessionStateCurrent(
        epoch: epoch,
        account: account,
        checkAccount: true,
        accountHash: accountHash,
        checkAccountHash: true,
        requireNotDisposed: false,
      )) {
        return;
      }
      try {
        await repository.updateCompletionMany(
          ids,
          hidden,
          canCommit: () async {
            if (!_isSessionStateCurrent(
              epoch: epoch,
              account: account,
              checkAccount: true,
              requireNotDisposed: false,
            )) {
              return false;
            }
            if (!_nativeReminderAvailable) return true;
            return backgroundReminderGateway.isSessionCurrent(
              accountHash,
              _nativeSessionEpoch,
            );
          },
        );
      } on StateError {
        if (accountEpoch != epoch) return;
        rethrow;
      }
      if (!_isSessionStateCurrent(
        epoch: epoch,
        account: account,
        checkAccount: true,
        accountHash: accountHash,
        checkAccountHash: true,
        requireNotDisposed: false,
      )) {
        return;
      }
      await _reloadJournal();
      saved = true;
    });
    return saved;
  }

  Future<void> _cleanupRemovedManualAttachments(
    StudyNotebook previous,
    StudyNotebook current,
  ) async {
    final retained = <String>{
      for (final entry in current.entries)
        for (final item in entry.attachments) item.relativePath,
      for (final term in current.terms)
        for (final entry in term.entries)
          for (final item in entry.attachments) item.relativePath,
    };
    final removed = <String>[
      for (final entry in previous.entries)
        for (final item in entry.attachments)
          if (!retained.contains(item.relativePath)) item.relativePath,
    ];
    if (removed.isEmpty) return;
    try {
      await manualAttachmentService.deleteFiles(removed);
    } catch (error) {
      debugPrint('[ManualAttachment] cleanup: ${error.runtimeType}');
    }
  }
}

/// Public read-only daily-plan snapshot helpers on [AssignmentStore].
extension AssignmentStoreDailyPlanLookup on AssignmentStore {
  /// Returns an unmodifiable lookup of all assignments on the current account
  /// (visible, hidden, and active sync preview), matching sync preview merge
  /// rules without mutating `PersonalWorkspace`.
  Map<String, Assignment> get dailyPlanAssignmentLookup =>
      _buildDailyPlanAssignmentLookup();

  /// Resolves a single assignment for daily plan progress evaluation and
  /// rendering from [dailyPlanAssignmentLookup].
  Assignment? assignmentForDailyPlan(String assignmentId) =>
      dailyPlanAssignmentLookup[assignmentId];
}

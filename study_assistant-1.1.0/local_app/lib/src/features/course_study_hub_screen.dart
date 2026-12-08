import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../app/journal.dart';
import '../app/journal_motion.dart';
import '../app/transient_feedback.dart';
import 'package:journal_core/journal_core.dart';
import '../domain/scope/journal_scope.dart';
import 'widgets/data_recovery_warning.dart';
import 'widgets/journal_buttons.dart';
import 'widgets/journal_context_menu.dart';
import 'widgets/journal_expansion_tile.dart';
import 'widgets/journal_grouped_card.dart';
import 'widgets/journal_info_popover.dart';
import 'widgets/journal_modal_sheet.dart';
import 'widgets/journal_picker_sheet.dart';
import 'widgets/journal_segmented_control.dart';
import 'widgets/journal_sliver_grouped_card.dart';

class CourseStudyHubScreen extends StatefulWidget {
  const CourseStudyHubScreen({
    super.key,
    this.courses,
    this.sync,
    this.home,
    this.notebook,
    this.display,
    this.initialTab,
    this.initialCourseKey,
  });

  final CourseCatalogActions? courses;
  final SyncStatusFeed? sync;
  final HomeCourseworkFeed? home;
  final ManualNotebookActions? notebook;
  final DisplayPreferencesActions? display;
  final String? initialTab;
  final String? initialCourseKey;

  static String cleanNoticeSummary(String summary) {
    final trimmed = summary.trim();
    if (trimmed.isEmpty) return '';
    return trimmed
        .replaceFirst(RegExp(r'^课程名称\s*[:：][^\r\n]*(?:\r?\n)+'), '')
        .replaceFirst(RegExp(r'^课程名称\s*[:：][^\r\n]*$'), '')
        .trim();
  }

  @override
  State<CourseStudyHubScreen> createState() => _CourseStudyHubScreenState();
}

enum _NoticeFilter { all, localUnread, withTime }

enum _NoticeScope { linked, inbox, course }

class _CourseStudyHubScreenState extends State<CourseStudyHubScreen> {
  late String _tab;
  _NoticeFilter _noticeFilter = _NoticeFilter.all;
  _NoticeScope _noticeScope = _NoticeScope.linked;
  String? _selectedCourseKey;
  bool _pendingChaptersOnly = false;
  bool _systemRemindersExpanded = false;
  bool _courseSliceExpanded = false;
  late final TextEditingController _searchController;
  String _searchQuery = '';
  Timer? _searchDebounce;
  String? _accountHash;
  int _accountEpoch = 0;
  CourseCatalogActions? _boundCourses;
  Listenable? _boundListenable;

  CourseCatalogActions get _courses =>
      widget.courses ?? JournalScope.readCoursesOf(context);

  SyncStatusFeed get _sync => widget.sync ?? JournalScope.readSyncOf(context);

  HomeCourseworkFeed get _home =>
      widget.home ?? JournalScope.readHomeOf(context);

  ManualNotebookActions get _notebook =>
      widget.notebook ?? JournalScope.readNotebookOf(context);

  DisplayPreferences get _displayPrefs =>
      (widget.display ?? JournalScope.maybeReadOf(context)?.display)?.display ??
      const DisplayPreferences();

  void _bindCourses(CourseCatalogActions next) {
    if (identical(_boundCourses, next) &&
        identical(_boundListenable, next.listenable)) {
      return;
    }
    _boundListenable?.removeListener(_handleIdentityChanged);
    _boundCourses = next;
    _boundListenable = next.listenable;
    _boundListenable!.addListener(_handleIdentityChanged);
  }

  @override
  void initState() {
    super.initState();
    _tab = widget.initialTab == 'chapters' ? 'chapters' : 'notices';
    final initialCourseKey = widget.initialCourseKey?.trim();
    if (initialCourseKey != null && initialCourseKey.isNotEmpty) {
      _noticeScope = _NoticeScope.course;
      _selectedCourseKey = initialCourseKey;
    }
    _searchController = TextEditingController();
    final courses = _courses;
    _accountHash = courses.accountHash;
    _accountEpoch = courses.accountEpoch;
    _bindCourses(courses);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final nextCourses = widget.courses ?? JournalScope.coursesOf(context);
    if (!identical(_boundCourses, nextCourses)) {
      _bindCourses(nextCourses);
      _handleIdentityChanged();
    }
  }

  void _handleIdentityChanged() {
    final courses = _boundCourses ?? _courses;
    final nextHash = courses.accountHash;
    final nextEpoch = courses.accountEpoch;
    if (nextHash == _accountHash && nextEpoch == _accountEpoch) return;
    _accountHash = nextHash;
    _accountEpoch = nextEpoch;
    if (!mounted) return;
    setState(() {
      _selectedCourseKey = null;
      _noticeScope = _NoticeScope.linked;
      _noticeFilter = _NoticeFilter.all;
      _systemRemindersExpanded = false;
      _courseSliceExpanded = false;
      _resetNoticeSearch();
    });
  }

  @override
  void didUpdateWidget(covariant CourseStudyHubScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    final nextCourses = _courses;
    if (!identical(_boundCourses, nextCourses)) {
      _accountHash = nextCourses.accountHash;
      _accountEpoch = nextCourses.accountEpoch;
      _bindCourses(nextCourses);
    }
    if (oldWidget.initialTab != widget.initialTab &&
        widget.initialTab != null) {
      _tab = widget.initialTab == 'chapters' ? 'chapters' : 'notices';
    }
    if (oldWidget.initialCourseKey != widget.initialCourseKey) {
      final initialCourseKey = widget.initialCourseKey?.trim();
      _courseSliceExpanded = false;
      if (initialCourseKey != null && initialCourseKey.isNotEmpty) {
        _noticeScope = _NoticeScope.course;
        _selectedCourseKey = initialCourseKey;
      } else {
        _noticeScope = _NoticeScope.linked;
        _selectedCourseKey = null;
      }
    }
  }

  @override
  void dispose() {
    _boundListenable?.removeListener(_handleIdentityChanged);
    _searchDebounce?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  void _updateNoticeSearch(String text) {
    _searchDebounce?.cancel();
    _searchDebounce = Timer(const Duration(milliseconds: 200), () {
      _searchDebounce = null;
      setState(() => _searchQuery = text.trim().toLowerCase());
    });
  }

  void _resetNoticeSearch() {
    _searchDebounce?.cancel();
    _searchDebounce = null;
    _searchController.clear();
    _searchQuery = '';
  }

  void _showSnack(String message) {
    if (!mounted) return;
    showJournalMessage(context, message);
  }

  Future<void> _syncNotices() async {
    final before = _sync.syncReport;
    final beforeEpoch = _courses.accountEpoch;
    await _sync.syncAssignments();
    if (!mounted) return;
    InteractionFeedback.triggerSyncDoneIfReady(
      prefs: _displayPrefs,
      before: before,
      after: _sync.syncReport,
      beforeEpoch: beforeEpoch,
      afterEpoch: _courses.accountEpoch,
      operationError: _sync.error,
    );
  }

  Future<void> _syncChapters({String? courseKey}) async {
    final beforeEpoch = _courses.accountEpoch;
    final ok = await _sync.syncCourseChapters(courseKey: courseKey);
    if (ok &&
        mounted &&
        _courses.accountEpoch == beforeEpoch &&
        _sync.error == null) {
      InteractionFeedback.trigger(
        _displayPrefs,
        kind: InteractionSoundKind.syncDone,
      );
    }
  }

  Future<DateTime?> _pickDateTime({DateTime? initial}) async {
    final now = DateTime.now();
    final base = initial != null && initial.isAfter(now)
        ? initial
        : now.add(const Duration(hours: 1));
    final date = await showDatePicker(
      context: context,
      initialDate: base,
      firstDate: DateTime(2000),
      lastDate: DateTime(2200, 12, 31),
    );
    if (!mounted || date == null) return null;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(base),
    );
    if (!mounted || time == null) return null;
    return DateTime(date.year, date.month, date.day, time.hour, time.minute);
  }

  Future<void> _openNoticeDetail(CourseNotice notice) async {
    final openingEpoch = _courses.accountEpoch;
    final openingHash = _courses.accountHash;
    if (!notice.localRead) {
      await _courses.markNoticeLocalRead(
        notice.id,
        read: true,
        expectedEpoch: openingEpoch,
      );
    }
    if (!mounted ||
        _courses.accountEpoch != openingEpoch ||
        _courses.accountHash != openingHash ||
        !_courses.isAuthenticated) {
      return;
    }
    var closingForAccountChange = false;
    await showJournalModalSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) {
        final journal = Journal.of(sheetContext);
        void scheduleClose() {
          if (closingForAccountChange) return;
          closingForAccountChange = true;
          final sheetRoute = ModalRoute.of(sheetContext);
          final rootNavigator = Navigator.of(sheetContext, rootNavigator: true);
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (sheetRoute == null ||
                !sheetRoute.isActive ||
                !rootNavigator.mounted) {
              return;
            }
            // Pop any child picker/dialog pushed above this sheet, then remove
            // only the sheet route itself so the underlying page is never popped.
            rootNavigator.popUntil(
              (route) => route == sheetRoute || !sheetRoute.isActive,
            );
            if (sheetRoute.isActive) {
              rootNavigator.removeRoute(sheetRoute);
            }
          });
        }

        return Container(
          decoration: BoxDecoration(
            color: journal.sheetElevated,
            borderRadius: const BorderRadius.vertical(
              top: JournalRadii.xlRadius,
            ),
          ),
          child: DraggableScrollableSheet(
            expand: false,
            initialChildSize: 0.65,
            minChildSize: 0.4,
            maxChildSize: 0.92,
            builder: (_, scrollController) => AnimatedBuilder(
              animation: Listenable.merge([
                _courses.listenable,
                _sync.listenable,
                _notebook.listenable,
              ]),
              builder: (context, _) {
                final journal = Journal.of(context);
                final accountChanged =
                    !_courses.isAuthenticated ||
                    _courses.accountEpoch != openingEpoch ||
                    _courses.accountHash != openingHash;
                final latest = accountChanged
                    ? null
                    : _courses.courseNotices.items
                          .where((item) => item.id == notice.id)
                          .firstOrNull;
                if (latest == null) {
                  scheduleClose();
                  return const SizedBox.shrink();
                }
                final manualEntryIds = {
                  for (final entry in _notebook.notebook.entries) entry.id,
                };
                final linked = manualEntryIds.contains(
                  latest.linkedManualEntryId,
                );
                final timeText = latest.publishedAt == null
                    ? '发布时间待确认'
                    : DateFormat(
                        latest.publishedTrusted
                            ? 'yyyy-MM-dd HH:mm'
                            : 'yyyy-MM-dd',
                      ).format(AssignmentQuery.beijing(latest.publishedAt!));
                final cleanBody = CourseStudyHubScreen.cleanNoticeSummary(
                  latest.summary,
                );

                return ListView(
                  controller: scrollController,
                  padding: JournalLayout.subpagePadding(
                    context,
                    horizontal: 18,
                    top: 12,
                    bottom: 24,
                  ),
                  children: [
                    Center(
                      child: Container(
                        width: 36,
                        height: 4,
                        decoration: BoxDecoration(
                          color: journal.ruleStrong,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    Text(latest.title, style: journal.section),
                    const SizedBox(height: 6),
                    Text(
                      [
                        latest.courseName,
                        if (latest.senderName.isNotEmpty) latest.senderName,
                        timeText,
                      ].join(' · '),
                      style: journal.metadata,
                    ),
                    if (latest.extractedEventAt != null) ...[
                      const SizedBox(height: 10),
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: journal.sage.withValues(alpha: 0.55),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: journal.cardBorder,
                            width: 0.8,
                          ),
                        ),
                        child: Text(
                          '识别时间：${DateFormat('yyyy-MM-dd HH:mm').format(AssignmentQuery.beijing(latest.extractedEventAt!))}（北京时间）',
                          style: journal.metadata.copyWith(color: journal.ink),
                        ),
                      ),
                    ],
                    const SizedBox(height: 14),
                    JournalGroupedCard(
                      padding: const EdgeInsets.all(14),
                      children: [
                        Text(
                          cleanBody.isEmpty ? '无补充正文内容' : cleanBody,
                          style: journal.time.copyWith(
                            fontWeight: FontWeight.w400,
                            height: 1.55,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Text(
                      '本机已读状态仅保存在当前设备手记，不修改学习通平台状态。',
                      style: journal.metadata,
                    ),
                    const SizedBox(height: JournalSpacing.lg),
                    Wrap(
                      spacing: 10,
                      runSpacing: 8,
                      children: [
                        if (linked)
                          JournalPrimaryButton(
                            expanded: false,
                            icon: Icons.event_available_rounded,
                            label: '查看已设提醒',
                            onPressed: () {
                              Navigator.pop(sheetContext);
                              context.push(
                                '/assignments/manual/${Uri.encodeComponent(latest.linkedManualEntryId!)}',
                              );
                            },
                          )
                        else
                          JournalPrimaryButton(
                            expanded: false,
                            icon: Icons.notifications_active_rounded,
                            label: '设为本地提醒',
                            onPressed: _courses.isLoading
                                ? null
                                : () async {
                                    final picked = await _pickDateTime(
                                      initial: latest.extractedEventAt,
                                    );
                                    if (picked == null ||
                                        !mounted ||
                                        _courses.accountEpoch != openingEpoch ||
                                        _courses.accountHash != openingHash) {
                                      return;
                                    }
                                    final created = await _courses
                                        .createReminderFromNotice(
                                          latest,
                                          remindAt: picked,
                                          expectedEpoch: openingEpoch,
                                        );
                                    if (!mounted ||
                                        _courses.accountEpoch != openingEpoch ||
                                        _courses.accountHash != openingHash) {
                                      return;
                                    }
                                    if (created != null) {
                                      _showSnack('已添加到待办并安排本地提醒');
                                    } else if (_courses.error != null) {
                                      _showSnack(_courses.error!);
                                    }
                                  },
                          ),
                        JournalSecondaryButton(
                          expanded: false,
                          icon: latest.localRead
                              ? Icons.mark_email_unread_rounded
                              : Icons.mark_email_read_rounded,
                          label: latest.localRead ? '标为本机未读' : '标为本机已读',
                          onPressed: _courses.isLoading
                              ? null
                              : () async {
                                  await _courses.markNoticeLocalRead(
                                    latest.id,
                                    read: !latest.localRead,
                                    expectedEpoch: openingEpoch,
                                  );
                                },
                        ),
                      ],
                    ),
                  ],
                );
              },
            ),
          ),
        );
      },
    );
  }

  Future<void> _addChapterTodo(
    CourseChapterSnapshot snapshot,
    ChapterNode node,
  ) async {
    final epoch = _courses.accountEpoch;
    final openingHash = _courses.accountHash;
    final choice = await showJournalModalSheet<String>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) {
        final sheetJournal = Journal.of(sheetContext);
        return JournalModalSheetShell(
          title: '添加章节待办',
          body: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '${node.code} ${node.title}',
                style: sheetJournal.metadata.copyWith(
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              const SizedBox(height: 14),
              JournalPrimaryButton(
                buttonKey: const ValueKey('chapter-todo-with-reminder'),
                icon: Icons.notifications_active_rounded,
                label: '设置提醒时间',
                onPressed: () => Navigator.of(sheetContext).pop('remind'),
              ),
              const SizedBox(height: 10),
              JournalSecondaryButton(
                buttonKey: const ValueKey('chapter-todo-only'),
                icon: Icons.playlist_add_check_rounded,
                label: '仅加入待办',
                outlined: true,
                onPressed: () => Navigator.of(sheetContext).pop('only'),
              ),
            ],
          ),
        );
      },
    );
    if (choice == null ||
        !mounted ||
        _courses.accountEpoch != epoch ||
        _courses.accountHash != openingHash) {
      return;
    }
    DateTime? picked;
    if (choice == 'remind') {
      picked = await _pickDateTime();
      if (picked == null ||
          !mounted ||
          _courses.accountEpoch != epoch ||
          _courses.accountHash != openingHash) {
        return;
      }
    }
    final created = await _courses.createTodoFromChapterNode(
      snapshot,
      node,
      remindAt: picked,
      minutes: 30,
      expectedEpoch: epoch,
    );
    if (!mounted ||
        _courses.accountEpoch != epoch ||
        _courses.accountHash != openingHash) {
      return;
    }
    if (created != null) {
      _showSnack(picked == null ? '已添加到待办' : '已添加到待办并设置本地提醒');
    } else if (_courses.error != null) {
      _showSnack(_courses.error!);
    }
  }

  Future<void> _openAppBarMoreMenu(
    BuildContext buttonContext,
    List<CourseNotice> primaryScoped,
    int primaryScopedUnread,
  ) async {
    final box = buttonContext.findRenderObject() as RenderBox?;
    final anchorRect = box != null && box.hasSize
        ? box.localToGlobal(Offset.zero) & box.size
        : null;
    await showJournalContextMenu(
      context: context,
      anchorRect: anchorRect,
      displayPrefs: _displayPrefs,
      actions: [
        if (_tab == 'notices' && primaryScopedUnread > 0)
          JournalContextMenuAction(
            label: '全部标为已读',
            icon: Icons.done_all_rounded,
            onSelected: () {
              if (_courses.isLoading) return;
              unawaited(
                _courses.markAllNoticesLocalRead(
                  noticeIds: primaryScoped
                      .where((n) => !n.localRead)
                      .map((n) => n.id),
                ),
              );
            },
          ),
        JournalContextMenuAction(
          label: '查看说明',
          icon: Icons.help_outline_rounded,
          onSelected: () => unawaited(
            showJournalInfoSheet(
              context,
              title: '课程通知与章节说明',
              items: const [
                '课程通知仅在前台手动同步时读取；本机已读状态仅用于手记整理，不会修改学习通平台状态。',
                '章节任务点仅在手动按需刷新时读取，仅供个人学习安排参考，不自动学习或代完成。',
              ],
            ),
          ),
        ),
      ],
    );
  }

  List<CourseNotice> _scopedNotices(List<CourseNotice> notices) {
    return switch (_noticeScope) {
      _NoticeScope.linked => notices.where((n) => n.courseKey != null).toList(),
      _NoticeScope.inbox => notices,
      _NoticeScope.course =>
        notices.where((n) => n.courseKey == _selectedCourseKey).toList(),
    };
  }

  @override
  Widget build(BuildContext context) {
    final courses = widget.courses ?? JournalScope.coursesOf(context);
    final sync = widget.sync ?? JournalScope.syncOf(context);
    final home = widget.home ?? JournalScope.homeOf(context);
    final notebook = widget.notebook ?? JournalScope.notebookOf(context);
    final display = widget.display ?? JournalScope.maybeOf(context)?.display;
    return AnimatedBuilder(
      animation: Listenable.merge([
        courses.listenable,
        sync.listenable,
        home.listenable,
        notebook.listenable,
        if (display != null) display.displayListenable,
      ]),
      builder: (context, _) {
        final journal = Journal.of(context);
        final notices = courses.courseNotices.items;
        final scoped = _scopedNotices(notices);
        final primaryScoped = scoped.where((n) => !n.isSystemReminder).toList();
        final primaryScopedUnread = primaryScoped
            .where((n) => !n.localRead)
            .length;

        return Scaffold(
          backgroundColor: journal.paper,
          appBar: AppBar(
            backgroundColor: journal.paper,
            leading: IconButton(
              tooltip: '返回',
              icon: const Icon(Icons.arrow_back_rounded),
              onPressed: () =>
                  context.canPop() ? context.pop() : context.go('/profile'),
            ),
            title: const Text('课程通知与章节'),
            actions: [
              if (_tab == 'notices')
                IconButton(
                  tooltip: '手动同步通知',
                  icon: sync.isLoading
                      ? SizedBox.square(
                          dimension: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: journal.ink,
                          ),
                        )
                      : const Icon(Icons.sync_rounded, size: 21),
                  onPressed: sync.isLoading ? null : _syncNotices,
                )
              else
                IconButton(
                  tooltip: sync.isChapterSyncing ? '取消读取' : '刷新课程章节',
                  icon: Icon(
                    sync.isChapterSyncing
                        ? Icons.stop_circle_rounded
                        : Icons.sync_rounded,
                    size: 21,
                  ),
                  onPressed: sync.isChapterSyncing
                      ? sync.cancelSynchronization
                      : sync.isLoading || courses.courses.isEmpty
                      ? null
                      : () => _syncChapters(courseKey: _selectedCourseKey),
                ),
              Builder(
                builder: (btnContext) => IconButton(
                  key: const ValueKey('course-hub-more-menu'),
                  tooltip: '更多操作',
                  icon: const Icon(Icons.more_vert_rounded, size: 21),
                  onPressed: () => unawaited(
                    _openAppBarMoreMenu(
                      btnContext,
                      primaryScoped,
                      primaryScopedUnread,
                    ),
                  ),
                ),
              ),
            ],
          ),
          body: LayoutBuilder(
            builder: (context, constraints) {
              final horizontal = math.max(
                16.0,
                (constraints.maxWidth - 680.0) / 2.0,
              );
              return CustomScrollView(
                slivers: [
                  SliverPadding(
                    padding: JournalLayout.subpagePadding(
                      context,
                      horizontal: horizontal,
                    ),
                    sliver: SliverMainAxisGroup(
                      slivers: [
                        SliverList.list(
                          children: [
                            if (sync.recoveryWarning case final warning?) ...[
                              DataRecoveryWarning(warning: warning),
                              const SizedBox(height: JournalSpacing.md),
                            ],
                            _StudyHubTabBar(
                              tab: _tab,
                              unreadCount: courses.unreadCourseNoticeCount,
                              pendingSectionCount:
                                  courses.pendingChapterSectionCount,
                              onChanged: (next) {
                                JournalMotion.tap(_displayPrefs);
                                setState(() => _tab = next);
                              },
                            ),
                            const SizedBox(height: JournalSpacing.md),
                          ],
                        ),
                        if (_tab == 'notices')
                          ..._buildNoticesTab(
                            context,
                            notices,
                            scoped,
                            primaryScoped,
                            primaryScopedUnread,
                          )
                        else
                          ..._buildChaptersTab(context),
                      ],
                    ),
                  ),
                ],
              );
            },
          ),
        );
      },
    );
  }

  Widget _buildNoticeSearch() {
    return ListenableBuilder(
      listenable: _searchController,
      builder: (context, _) => TextField(
        controller: _searchController,
        decoration: InputDecoration(
          hintText: '搜索标题、正文或发布人',
          isDense: true,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: JournalSpacing.md,
            vertical: 11,
          ),
          prefixIcon: const Icon(Icons.search_rounded, size: 19),
          suffixIcon: _searchController.text.trim().isEmpty
              ? null
              : IconButton(
                  tooltip: '清除搜索',
                  onPressed: () => setState(_resetNoticeSearch),
                  icon: const Icon(Icons.close_rounded, size: 18),
                ),
        ),
        onChanged: _updateNoticeSearch,
      ),
    );
  }

  List<Widget> _buildNoticesTab(
    BuildContext context,
    List<CourseNotice> notices,
    List<CourseNotice> scoped,
    List<CourseNotice> primaryScoped,
    int primaryScopedUnread,
  ) {
    final journal = Journal.of(context);
    final query = _searchQuery;
    final courseOptions = <String, String>{};
    final catalogByKey = <String, CourseRef>{};
    for (final c in _courses.courses) {
      courseOptions[c.key] = c.name;
      catalogByKey[c.key] = c;
    }
    for (final n in notices) {
      if (n.courseKey != null && !courseOptions.containsKey(n.courseKey)) {
        courseOptions[n.courseKey!] = n.courseName;
      }
    }
    if (_noticeScope == _NoticeScope.course &&
        _selectedCourseKey != null &&
        !courseOptions.containsKey(_selectedCourseKey)) {
      courseOptions[_selectedCourseKey!] = '所选课程';
    }
    final optionNameCounts = <String, int>{};
    for (final name in courseOptions.values) {
      final trimmed = name.trim();
      if (trimmed.isNotEmpty) {
        optionNameCounts[trimmed] = (optionNameCounts[trimmed] ?? 0) + 1;
      }
    }

    final currentScopeKey = switch (_noticeScope) {
      _NoticeScope.linked => '__linked__',
      _NoticeScope.inbox => '__inbox__',
      _NoticeScope.course => _selectedCourseKey ?? '__linked__',
    };
    final currentScopeLabel = switch (_noticeScope) {
      _NoticeScope.linked => '已关联课程',
      _NoticeScope.inbox => '收件箱',
      _NoticeScope.course => courseOptions[_selectedCourseKey] ?? '所选课程',
    };

    final filtered = scoped.where((n) {
      if (_noticeFilter == _NoticeFilter.localUnread && n.localRead) {
        return false;
      }
      if (_noticeFilter == _NoticeFilter.withTime &&
          n.extractedEventAt == null) {
        return false;
      }
      if (query.isNotEmpty) {
        final hay = '${n.title}\n${n.summary}\n${n.courseName}\n${n.senderName}'
            .toLowerCase();
        if (!hay.contains(query)) return false;
      }
      return true;
    }).toList();
    final primaryFiltered = filtered.where((n) => !n.isSystemReminder).toList();
    final systemFiltered = filtered.where((n) => n.isSystemReminder).toList();
    final systemUnreadCount = systemFiltered.where((n) => !n.localRead).length;

    final showCourseSlice =
        _courses.isAuthenticated &&
        _noticeScope == _NoticeScope.course &&
        _selectedCourseKey != null;

    final scopePill = JournalFilterPill(
      key: ValueKey(
        'notice-scope-field-${_noticeScope.name}-${_selectedCourseKey ?? ''}',
      ),
      label: currentScopeLabel,
      active: _noticeScope != _NoticeScope.linked,
      onTap: () async {
        final picked = await showJournalPickerSheet<String>(
          context,
          title: '通知范围',
          selectedValue: currentScopeKey,
          searchable:
              courseOptions.length > 4 ||
              catalogByKey.values.any((c) => c.teacherNames.isNotEmpty),
          searchHint: '搜索课程或教师...',
          displayPrefs: _displayPrefs,
          options: [
            const JournalPickerOption(
              value: '__linked__',
              label: '已关联课程',
              group: '默认范围',
              icon: Icons.link_rounded,
            ),
            const JournalPickerOption(
              value: '__inbox__',
              label: '收件箱（全部）',
              group: '默认范围',
              icon: Icons.inbox_rounded,
            ),
            for (final entry in courseOptions.entries)
              () {
                final courseMeta = catalogByKey[entry.key];
                final parts = entry.key.split(':');
                final clazzId =
                    courseMeta?.clazzId ?? (parts.length > 1 ? parts[1] : '');
                final duplicateName =
                    (optionNameCounts[entry.value.trim()] ?? 0) > 1;
                final subtitleParts = <String>[
                  if (duplicateName && clazzId.isNotEmpty) '班级 $clazzId',
                  if (courseMeta != null && courseMeta.teacherNames.isNotEmpty)
                    courseMeta.teacherLabel,
                ];
                return JournalPickerOption(
                  value: entry.key,
                  label: entry.value,
                  subtitle: subtitleParts.isEmpty
                      ? null
                      : subtitleParts.join(' · '),
                  keywords:
                      courseMeta == null || courseMeta.teacherNames.isEmpty
                      ? null
                      : courseMeta.teacherNames.join(' '),
                  group: '按课程筛选',
                  icon: courseIconFor(entry.value),
                );
              }(),
          ],
        );
        if (picked == null || !mounted) return;
        setState(() {
          _courseSliceExpanded = false;
          if (picked == '__linked__') {
            _noticeScope = _NoticeScope.linked;
            _selectedCourseKey = null;
          } else if (picked == '__inbox__') {
            _noticeScope = _NoticeScope.inbox;
            _selectedCourseKey = null;
          } else {
            _noticeScope = _NoticeScope.course;
            _selectedCourseKey = picked;
          }
        });
      },
    );

    final controls = <Widget>[
      LayoutBuilder(
        builder: (context, constraints) {
          final stacked =
              JournalLayout.isLargeText(context) || constraints.maxWidth < 360;
          if (stacked) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _buildNoticeSearch(),
                const SizedBox(height: JournalSpacing.sm),
                Align(alignment: Alignment.centerLeft, child: scopePill),
              ],
            );
          }
          return Row(
            children: [
              Expanded(child: _buildNoticeSearch()),
              const SizedBox(width: JournalSpacing.sm),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 180),
                child: scopePill,
              ),
            ],
          );
        },
      ),
      const SizedBox(height: JournalSpacing.sm),
      Wrap(
        spacing: 8,
        runSpacing: 6,
        children: [
          ChoiceChip(
            label: Text('全部 (${primaryScoped.length})'),
            selected: _noticeFilter == _NoticeFilter.all,
            onSelected: (_) =>
                setState(() => _noticeFilter = _NoticeFilter.all),
          ),
          ChoiceChip(
            label: Text('本机未读 ($primaryScopedUnread)'),
            selected: _noticeFilter == _NoticeFilter.localUnread,
            onSelected: (_) =>
                setState(() => _noticeFilter = _NoticeFilter.localUnread),
          ),
          ChoiceChip(
            label: const Text('含识别时间'),
            selected: _noticeFilter == _NoticeFilter.withTime,
            onSelected: (_) =>
                setState(() => _noticeFilter = _NoticeFilter.withTime),
          ),
        ],
      ),
      const SizedBox(height: JournalSpacing.md),
      if (showCourseSlice) ...[
        _buildCourseSliceCard(
          context,
          journal,
          _selectedCourseKey!,
          catalogByKey[_selectedCourseKey],
        ),
        const SizedBox(height: JournalSpacing.md),
      ],
    ];

    return [
      SliverList.list(children: controls),
      if (primaryFiltered.isEmpty)
        SliverToBoxAdapter(
          child: JournalGroupedCard(
            padding: const EdgeInsets.all(18),
            children: [
              Text(
                notices.isEmpty
                    ? '暂无课程通知记录，点击右上角同步图标读取。'
                    : scoped.isEmpty
                    ? '当前通知范围内没有记录，可切换到「收件箱」查看平台消息。'
                    : systemFiltered.isNotEmpty
                    ? '当前范围内没有人工或考试通知，系统作业提醒已折叠在下方「系统提醒」。'
                    : '当前筛选条件下没有匹配的通知。',
                style: journal.metadata,
              ),
            ],
          ),
        )
      else
        JournalSliverGroupedCard(
          itemCount: primaryFiltered.length,
          itemBuilder: (context, index) =>
              _buildNoticeTile(context, primaryFiltered[index], journal),
        ),
      if (systemFiltered.isNotEmpty)
        SliverPadding(
          padding: const EdgeInsets.only(top: JournalSpacing.md),
          sliver: SliverToBoxAdapter(
            child: _buildSystemRemindersCard(
              context,
              journal,
              systemFiltered,
              systemUnreadCount,
            ),
          ),
        ),
    ];
  }

  Widget _buildCourseSliceCard(
    BuildContext context,
    JournalPalette journal,
    String targetKey,
    CourseRef? courseMeta,
  ) {
    final coursework = _home.courseworkState;
    final hiddenIds = {for (final a in _home.hiddenAssignments) a.id};
    final seenIds = <String>{};
    final sliceItems =
        [
          for (final a in [..._home.assignments, ..._home.hiddenAssignments])
            if (a.courseKey == targetKey && seenIds.add(a.id)) a,
        ]..sort((a, b) {
          final doneA =
              hiddenIds.contains(a.id) ||
              CourseworkDeadline.isEffectivelyCompleted(a, coursework);
          final doneB =
              hiddenIds.contains(b.id) ||
              CourseworkDeadline.isEffectivelyCompleted(b, coursework);
          if (doneA != doneB) return doneA ? 1 : -1;
          return Assignment.compareByDeadline(a, b);
        });

    final termEntry = _courses.termCatalog.entryFor(targetKey);
    final title =
        courseMeta?.name ??
        termEntry?.courseName ??
        sliceItems.firstOrNull?.courseName ??
        '当前课程';
    final visibleItems = _courseSliceExpanded
        ? sliceItems
        : sliceItems.take(4).toList();

    String formatSliceTime(Assignment item) {
      if (hiddenIds.contains(item.id)) return '已在本机隐藏';
      if (item.isCompleted) {
        return item.isExam ? '已完成考试' : '已完成作业';
      }
      if (!item.isExam &&
          CourseworkDeadline.isLocallyCompletedEntry(
            item,
            CourseworkDeadline.entryFor(item, coursework),
          )) {
        return '本机已完成（未同步线上）';
      }
      if (item.isExam) {
        final at = item.timelineAt;
        if (at != null && item.timelineTrusted) {
          return '考试 · ${DateFormat('M月d日 HH:mm').format(AssignmentQuery.beijing(at))}';
        }
        return '考试时间待确认';
      }
      final resolved = CourseworkDeadline.resolveEntry(
        item,
        CourseworkDeadline.entryFor(item, coursework),
      );
      if (resolved != null) {
        final tag = resolved.source == CourseworkDeadlineSource.manual
            ? '手动截止'
            : '截止';
        return '$tag · ${DateFormat('M月d日 HH:mm').format(AssignmentQuery.beijing(resolved.at))}';
      }
      return '截止时间待确认';
    }

    return JournalGroupedCard(
      key: const ValueKey('course-hub-course-slice'),
      dividerIndent: 16,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
            JournalSpacing.lg,
            JournalSpacing.md,
            JournalSpacing.sm,
            JournalSpacing.md,
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: journal.section),
                    if (courseMeta != null &&
                        courseMeta.teacherNames.isNotEmpty) ...[
                      const SizedBox(height: JournalSpacing.xs),
                      Text(
                        '教师：${courseMeta.teacherLabel}',
                        maxLines: JournalLayout.isLargeText(context) ? null : 2,
                        overflow: JournalLayout.isLargeText(context)
                            ? null
                            : TextOverflow.ellipsis,
                        style: journal.metadata,
                      ),
                    ],
                    const SizedBox(height: JournalSpacing.xs),
                    Text(
                      [
                        if (termEntry != null) termEntry.stateLabel,
                        '全部课业 ${sliceItems.length} 项（含已完成/往期）',
                      ].join(' · '),
                      style: journal.metadata.copyWith(color: journal.ink),
                    ),
                  ],
                ),
              ),
              IconButton(
                key: const ValueKey('course-hub-refresh-single-course'),
                tooltip: '刷新本课',
                icon: const Icon(Icons.refresh_rounded, size: 20),
                onPressed: _sync.isLoading || !_courses.isAuthenticated
                    ? null
                    : () => _sync.refreshSingleCourse(targetKey),
              ),
            ],
          ),
        ),
        if (sliceItems.isEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(
              JournalSpacing.lg,
              10,
              JournalSpacing.lg,
              14,
            ),
            child: Text('本机暂无该班级的已缓存作业或考试记录', style: journal.metadata),
          )
        else ...[
          for (final item in visibleItems)
            InkWell(
              onTap: () {
                JournalMotion.tap(_displayPrefs);
                GoRouter.maybeOf(
                  context,
                )?.push(AppDeepLinks.assignmentLocation(item.id));
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: JournalSpacing.lg,
                  vertical: 11,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            item.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: journal.entryTitle,
                          ),
                          const SizedBox(height: JournalSpacing.xxs),
                          Text(formatSliceTime(item), style: journal.metadata),
                        ],
                      ),
                    ),
                    const SizedBox(width: JournalSpacing.sm),
                    Icon(
                      Icons.chevron_right_rounded,
                      size: 20,
                      color: journal.muted,
                    ),
                  ],
                ),
              ),
            ),
          if (sliceItems.length > 4)
            Align(
              alignment: Alignment.centerLeft,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(
                  JournalSpacing.sm,
                  JournalSpacing.xxs,
                  JournalSpacing.sm,
                  6,
                ),
                child: TextButton(
                  key: const ValueKey('course-hub-slice-expand'),
                  onPressed: () => setState(
                    () => _courseSliceExpanded = !_courseSliceExpanded,
                  ),
                  child: Text(
                    _courseSliceExpanded
                        ? '收起课业列表'
                        : '展开全部 ${sliceItems.length} 项',
                  ),
                ),
              ),
            ),
        ],
      ],
    );
  }

  Widget _buildSystemRemindersCard(
    BuildContext context,
    JournalPalette journal,
    List<CourseNotice> systemFiltered,
    int systemUnreadCount,
  ) {
    return JournalGroupedCard(
      key: const ValueKey('notice-system-reminders-card'),
      children: [
        JournalExpansionTile(
          toggleKey: const ValueKey('notice-system-reminders-toggle'),
          expanded: _systemRemindersExpanded,
          dividerIndent: 16,
          leading: Icon(
            Icons.notifications_none_rounded,
            size: 19,
            color: journal.muted,
          ),
          title: Text(
            '系统提醒（${systemFiltered.length}）',
            style: journal.entryTitle.copyWith(
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          subtitle: Text(
            '${systemUnreadCount > 0 ? '$systemUnreadCount 条未读 · ' : ''}已自动折叠，不计入通知未读徽标',
          ),
          trailing: systemUnreadCount > 0
              ? TextButton(
                  key: const ValueKey('notice-system-reminders-mark-read'),
                  onPressed: _courses.isLoading
                      ? null
                      : () => _courses.markAllNoticesLocalRead(
                          noticeIds: systemFiltered
                              .where((n) => !n.localRead)
                              .map((n) => n.id),
                        ),
                  child: const Text('全部已读'),
                )
              : null,
          onExpansionChanged: (expanded) {
            JournalMotion.tap(_displayPrefs);
            setState(() {
              _systemRemindersExpanded = expanded;
            });
          },
          children: [
            for (final notice in systemFiltered)
              _buildNoticeTile(context, notice, journal),
          ],
        ),
      ],
    );
  }

  Widget _buildNoticeTile(
    BuildContext context,
    CourseNotice notice,
    JournalPalette journal,
  ) {
    final cleanSummary = CourseStudyHubScreen.cleanNoticeSummary(
      notice.summary,
    );
    return InkWell(
      onTap: () => _openNoticeDetail(notice),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: JournalSpacing.lg,
          vertical: 13,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Text(
                    notice.title,
                    style: journal.entryTitle.copyWith(
                      fontWeight: notice.localRead
                          ? FontWeight.w500
                          : FontWeight.w600,
                    ),
                  ),
                ),
                if (!notice.localRead) ...[
                  const SizedBox(width: JournalSpacing.sm),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 7,
                      vertical: JournalSpacing.xxs,
                    ),
                    decoration: BoxDecoration(
                      color: journal.slateBg,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      '未读',
                      style: journal.badge.copyWith(color: journal.accent),
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: JournalSpacing.xs),
            Text(
              [
                notice.courseName,
                if (notice.senderName.isNotEmpty) notice.senderName,
                if (notice.publishedAt != null)
                  DateFormat(
                    notice.publishedTrusted ? 'M月d日 HH:mm' : 'M月d日',
                  ).format(AssignmentQuery.beijing(notice.publishedAt!)),
                if (notice.platformUnread) '平台未读',
                if (notice.linkedManualEntryId != null) '已设提醒',
              ].join(' · '),
              style: journal.metadata,
            ),
            if (cleanSummary.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(
                cleanSummary,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: journal.metadata.copyWith(color: journal.ink),
              ),
            ],
          ],
        ),
      ),
    );
  }

  List<Widget> _buildChaptersTab(BuildContext context) {
    final journal = Journal.of(context);
    final courses = _courses.courses;
    final catalog = _courses.courseChapters;
    final manualEntryIds = {
      for (final entry in _notebook.notebook.entries) entry.id,
    };
    final nameCounts = <String, int>{};
    for (final c in courses) {
      final n = c.name.trim();
      nameCounts[n] = (nameCounts[n] ?? 0) + 1;
    }
    final targetCourses = <CourseRef>[
      if (_selectedCourseKey != null)
        ...courses.where((c) => c.key == _selectedCourseKey)
      else
        ...courses,
    ];

    final controls = <Widget>[
      if (_sync.isChapterSyncing) ...[
        JournalGroupedCard(
          padding: const EdgeInsets.all(14),
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const LinearProgressIndicator(semanticsLabel: '正在读取章节进度'),
                const SizedBox(height: JournalSpacing.sm),
                Text(
                  _sync.chapterSyncProgressText ?? '正在读取章节进度…',
                  style: journal.metadata,
                ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 10),
      ],
      JournalGroupedCard(
        children: [
          SwitchListTile(
            contentPadding: const EdgeInsets.symmetric(
              horizontal: JournalSpacing.lg,
              vertical: JournalSpacing.xxs,
            ),
            title: Text('仅看待完成任务点小节', style: journal.entryTitle),
            value: _pendingChaptersOnly,
            onChanged: (v) => setState(() => _pendingChaptersOnly = v),
          ),
        ],
      ),
      if (_sync.error != null) ...[
        const SizedBox(height: 10),
        JournalGroupedCard(
          backgroundColor: journal.berryBg,
          padding: const EdgeInsets.all(JournalSpacing.md),
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  Icons.error_outline_rounded,
                  size: 18,
                  color: journal.berry,
                ),
                const SizedBox(width: JournalSpacing.sm),
                Expanded(
                  child: Text(
                    _sync.error!,
                    style: journal.metadata.copyWith(color: journal.berry),
                  ),
                ),
              ],
            ),
          ],
        ),
      ],
      const SizedBox(height: JournalSpacing.md),
    ];

    return [
      SliverList.list(children: controls),
      if (targetCourses.isEmpty)
        SliverToBoxAdapter(
          child: JournalGroupedCard(
            padding: const EdgeInsets.all(18),
            children: [
              Text('暂无课程资料，请先前往「同步学习通」同步课程列表。', style: journal.metadata),
            ],
          ),
        )
      else
        JournalSliverGroupedCard(
          itemCount: targetCourses.length,
          itemBuilder: (context, index) {
            final course = targetCourses[index];
            return _buildChapterCourseExpansion(
              context,
              course: course,
              catalog: catalog,
              manualEntryIds: manualEntryIds,
              duplicateName: (nameCounts[course.name.trim()] ?? 0) > 1,
              journal: journal,
            );
          },
        ),
    ];
  }

  Widget _buildChapterCourseExpansion(
    BuildContext context, {
    required CourseRef course,
    required CourseChapterCatalog catalog,
    required Set<String> manualEntryIds,
    required bool duplicateName,
    required JournalPalette journal,
  }) {
    final snapshot = catalog.byCourse[course.key];
    final progressLabel = snapshot == null
        ? '尚未读取章节'
        : snapshot.progressTrusted
        ? '已完成 ${snapshot.completedPoints}/${snapshot.totalPoints} 任务点'
        : '平台未提供总计 · 待完成小节 ${snapshot.pendingSectionCount} 处';
    final visibleNodes = snapshot == null
        ? const <ChapterNode>[]
        : snapshot.nodes.where((node) {
            if (!_pendingChaptersOnly) return true;
            return node.level == 0 ||
                node.state == ChapterTaskState.pendingPoints;
          }).toList();

    return KeyedSubtree(
      // The ancestor stores expansion while the tile retains its row key.
      key: PageStorageKey((_accountHash, _accountEpoch, course.key)),
      child: JournalExpansionTile(
        key: ValueKey('chapter-course-${course.key}'),
        leading: CourseMark(course.name, size: 26),
        title: Text(course.name, style: journal.entryTitle),
        subtitle: Text(
          [
            if (duplicateName && course.clazzId.isNotEmpty)
              '班级 ${course.clazzId}',
            if (course.teacherNames.isNotEmpty) course.teacherLabel,
            snapshot == null
                ? progressLabel
                : '$progressLabel · 更新于 ${DateFormat('M月d日 HH:mm').format(AssignmentQuery.beijing(snapshot.lastSyncedAt))}',
          ].join(' · '),
          maxLines: JournalLayout.isLargeText(context) ? null : 2,
          overflow: JournalLayout.isLargeText(context)
              ? null
              : TextOverflow.ellipsis,
          style: journal.metadata.copyWith(
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
        trailing: IconButton(
          tooltip: '刷新 ${course.name} 章节进度',
          onPressed: _sync.isLoading
              ? null
              : () => _syncChapters(courseKey: course.key),
          icon: const Icon(Icons.sync_rounded, size: 19),
        ),
        children: [
          if (snapshot == null)
            ListTile(title: Text('尚未读取该课程章节目录', style: journal.metadata))
          else if (visibleNodes.isEmpty)
            ListTile(title: Text('当前筛选下没有可显示的章节小节', style: journal.metadata))
          else
            for (final node in visibleNodes)
              if (node.level == 0)
                ListTile(
                  dense: true,
                  title: Text(
                    '${node.code}. ${node.title}',
                    style: journal.entryTitle.copyWith(
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                )
              else
                ListTile(
                  dense: true,
                  contentPadding: const EdgeInsets.fromLTRB(
                    26,
                    JournalSpacing.xxs,
                    JournalSpacing.md,
                    JournalSpacing.xxs,
                  ),
                  title: Text(
                    '${node.code} ${node.title}',
                    style: journal.entryTitle.copyWith(
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  subtitle: Text(
                    switch (node.state) {
                      ChapterTaskState.completed => '已完成',
                      ChapterTaskState.pendingPoints =>
                        '${node.pendingPoints} 个任务点待完成',
                      ChapterTaskState.locked => '暂未开放',
                      ChapterTaskState.noTaskPoints => '无任务点',
                      ChapterTaskState.unknown => '状态待确认',
                    },
                    style: journal.metadata.copyWith(
                      color: node.state == ChapterTaskState.pendingPoints
                          ? journal.accent
                          : journal.muted,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  trailing: node.state == ChapterTaskState.pendingPoints
                      ? (manualEntryIds.contains(node.linkedManualEntryId)
                            ? Semantics(
                                button: true,
                                label: '查看 ${node.code} ${node.title} 已加待办',
                                excludeSemantics: true,
                                onTap: () => context.push('/agenda'),
                                child: TextButton(
                                  onPressed: () => context.push('/agenda'),
                                  child: const Text('已加待办'),
                                ),
                              )
                            : () {
                                final addTodo = _sync.isLoading
                                    ? null
                                    : () => _addChapterTodo(snapshot, node);
                                return Semantics(
                                  button: true,
                                  enabled: addTodo != null,
                                  label: '为 ${node.code} ${node.title} 设待办',
                                  excludeSemantics: true,
                                  onTap: addTodo,
                                  child: TextButton(
                                    onPressed: addTodo,
                                    child: const Text('设待办'),
                                  ),
                                );
                              }())
                      : null,
                ),
        ],
      ),
    );
  }
}

class _StudyHubTabBar extends StatelessWidget {
  const _StudyHubTabBar({
    required this.tab,
    required this.unreadCount,
    required this.pendingSectionCount,
    required this.onChanged,
  });

  final String tab;
  final int unreadCount;
  final int pendingSectionCount;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    return JournalSegmentedControl<String>(
      selected: tab,
      onChanged: onChanged,
      options: [
        JournalSegmentOption<String>(
          value: 'notices',
          label: '课程通知 ($unreadCount)',
        ),
        JournalSegmentOption<String>(
          value: 'chapters',
          label: '章节任务点 ($pendingSectionCount)',
        ),
      ],
    );
  }
}

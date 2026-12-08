import 'dart:async';
import 'dart:math' as math;

import 'display_settings_screen.dart';
import 'cloud_sync_screen.dart';
import 'widgets/appearance_controls.dart';
import 'widgets/clawd_speech_bubble.dart';
import 'widgets/clawd_title_stage.dart';
import 'widgets/journal_buttons.dart';
import 'widgets/journal_feature_card.dart';
import 'widgets/journal_grouped_card.dart';
import 'widgets/update_scope.dart';
import 'widgets/update_dialog.dart';
import 'open_source_screen.dart';
import 'package:flutter/services.dart';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../app/app_version.dart';
import '../app/journal.dart';
import '../app/journal_motion.dart';
import '../app/transient_feedback.dart';
import 'package:journal_core/journal_core.dart';
import '../app/clawd_companion_controller.dart';
import '../domain/scope/journal_scope.dart';

class ProfileScreen extends StatefulWidget {
  const ProfileScreen({
    super.key,
    this.session,
    this.display,
    this.sync,
    this.cloudSync,
    this.courses,
    this.notebook,
    this.campusController,
    this.updateService,
    this.externalLinkService,
  });

  static const _githubUrl = AppUpdateService.repositoryUrl;

  final SessionAuthActions? session;
  final DisplayPreferencesActions? display;
  final SyncStatusFeed? sync;
  final CloudSyncActions? cloudSync;
  final CourseCatalogActions? courses;
  final ManualNotebookActions? notebook;
  final CampusController? campusController;
  final AppUpdateService? updateService;
  final ExternalLinkService? externalLinkService;

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen>
    with WidgetsBindingObserver {
  SessionAuthActions? _sessionRef;
  DisplayPreferencesActions? _displayRef;
  SyncStatusFeed? _syncRef;
  CloudSyncActions? _cloudSyncRef;
  CourseCatalogActions? _coursesRef;
  ManualNotebookActions? _notebookRef;
  Listenable? _boundListenable;
  ClawdCompanionController? _clawdController;
  ClawdCompanionController? _localClawdController;
  final GlobalKey _cameoKey = GlobalKey();
  final GlobalKey _titleRowKey = GlobalKey();
  final GlobalKey _stackKey = GlobalKey();
  final ScrollController _scrollController = ScrollController();
  final ValueNotifier<double> _scrollOffset = ValueNotifier<double>(0.0);
  final ValueNotifier<Offset> _cameoAnchor = ValueNotifier<Offset>(
    const Offset(156.0, 48.0),
  );
  bool _appResumed = true;
  bool _tickerEnabled = true;
  bool _isCurrentRoute = true;
  bool _reducedMotion = false;
  int _lastAccountEpoch = 0;
  String? _lastAccount;

  SessionAuthActions get _session =>
      _sessionRef ?? widget.session ?? JournalScope.readSessionOf(context);
  DisplayPreferencesActions get _display =>
      _displayRef ?? widget.display ?? JournalScope.readDisplayOf(context);
  SyncStatusFeed get _sync =>
      _syncRef ?? widget.sync ?? JournalScope.readSyncOf(context);
  CloudSyncActions get _cloudSync =>
      _cloudSyncRef ??
      widget.cloudSync ??
      JournalScope.readCloudSyncOf(context);
  CourseCatalogActions get _courses =>
      _coursesRef ?? widget.courses ?? JournalScope.readCoursesOf(context);
  ManualNotebookActions get _notebook =>
      _notebookRef ?? widget.notebook ?? JournalScope.readNotebookOf(context);

  bool _bindDependencies({required bool subscribeContext}) {
    final nextSession =
        widget.session ??
        (subscribeContext
            ? JournalScope.sessionOf(context)
            : JournalScope.readSessionOf(context));
    final nextDisplay =
        widget.display ??
        (subscribeContext
            ? JournalScope.displayOf(context)
            : JournalScope.readDisplayOf(context));
    final nextSync =
        widget.sync ??
        (subscribeContext
            ? JournalScope.syncOf(context)
            : JournalScope.readSyncOf(context));
    final nextCloudSync =
        widget.cloudSync ??
        (subscribeContext
            ? JournalScope.cloudSyncOf(context)
            : JournalScope.readCloudSyncOf(context));
    final nextCourses =
        widget.courses ??
        (subscribeContext
            ? JournalScope.coursesOf(context)
            : JournalScope.readCoursesOf(context));
    final nextNotebook =
        widget.notebook ??
        (subscribeContext
            ? JournalScope.notebookOf(context)
            : JournalScope.readNotebookOf(context));
    final changed =
        _boundListenable == null ||
        !identical(_sessionRef, nextSession) ||
        !identical(_displayRef, nextDisplay) ||
        !identical(_syncRef, nextSync) ||
        !identical(_cloudSyncRef, nextCloudSync) ||
        !identical(_coursesRef, nextCourses) ||
        !identical(_notebookRef, nextNotebook);
    if (!changed) return false;
    _boundListenable?.removeListener(_onStoreChanged);
    _sessionRef = nextSession;
    _displayRef = nextDisplay;
    _syncRef = nextSync;
    _cloudSyncRef = nextCloudSync;
    _coursesRef = nextCourses;
    _notebookRef = nextNotebook;
    _boundListenable = Listenable.merge(<Listenable>[
      nextSession.contextListenable,
      nextSession.isBusyListenable,
      nextDisplay.displayListenable,
      nextSync.listenable,
      nextCloudSync.listenable,
      nextCourses.listenable,
      nextNotebook.listenable,
    ])..addListener(_onStoreChanged);
    return true;
  }

  ClawdCompanionController _ensureClawdController() {
    if (_clawdController != null) return _clawdController!;
    return _localClawdController ??= ClawdCompanionController();
  }

  double _currentScrollOffset() {
    if (_scrollController.hasClients &&
        _scrollController.positions.length == 1) {
      return _scrollController.offset;
    }
    return _scrollOffset.value;
  }

  void _onScroll() {
    if (!_scrollController.hasClients ||
        _scrollController.positions.length != 1) {
      return;
    }
    final raw = _scrollController.offset;
    if ((raw - _scrollOffset.value).abs() >= 0.5 ||
        (raw == 0.0 && _scrollOffset.value != 0.0)) {
      _scrollOffset.value = raw;
    }
  }

  void _measureCameoAnchorNow() {
    if (!mounted) return;
    final cameoBox = _cameoKey.currentContext?.findRenderObject() as RenderBox?;
    final stackBox = _stackKey.currentContext?.findRenderObject() as RenderBox?;
    if (cameoBox == null ||
        !cameoBox.attached ||
        !cameoBox.hasSize ||
        stackBox == null ||
        !stackBox.attached ||
        !stackBox.hasSize) {
      return;
    }
    final scrollOffset = _currentScrollOffset();
    if ((scrollOffset - _scrollOffset.value).abs() >= 0.5 ||
        (scrollOffset == 0.0 && _scrollOffset.value != 0.0)) {
      _scrollOffset.value = scrollOffset;
    }
    final topLeft = cameoBox.localToGlobal(Offset.zero, ancestor: stackBox);
    var bottomInStack = topLeft.dy + cameoBox.size.height;
    final rowBox =
        _titleRowKey.currentContext?.findRenderObject() as RenderBox?;
    if (rowBox != null && rowBox.attached && rowBox.hasSize) {
      final rowTopLeft = rowBox.localToGlobal(Offset.zero, ancestor: stackBox);
      bottomInStack = math.max(
        bottomInStack,
        rowTopLeft.dy + rowBox.size.height,
      );
    }
    final nextAtZero = Offset(
      topLeft.dx + cameoBox.size.width * 0.5,
      bottomInStack + scrollOffset,
    );
    if ((nextAtZero - _cameoAnchor.value).distance > 0.5) {
      _cameoAnchor.value = nextAtZero;
    }
  }

  void _scheduleCameoAnchorMeasure() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _measureCameoAnchorNow();
    });
  }

  void _onStoreChanged() {
    if (_lastAccountEpoch != _session.accountEpoch ||
        _lastAccount != _session.account) {
      _lastAccountEpoch = _session.accountEpoch;
      _lastAccount = _session.account;
      _localClawdController?.resetForAccountChange();
    }
    _syncClawdEnvironment();
  }

  ClawdPageContextSnapshot _buildProfileSnapshot() {
    final activeAgendaCount = _notebook.notebook.entries
        .where((e) => !e.done)
        .length;
    final followedCourses = _courses.courses
        .where((c) => _courses.follows(c.key))
        .length;
    return ClawdPageContextSnapshot(
      tab: ClawdPrimaryTab.profile,
      followedCourseCount: followedCourses,
      activeAgendaCount: activeAgendaCount,
    );
  }

  void _syncClawdEnvironment({bool notify = true}) {
    final controller = _clawdController;
    if (controller == null) return;
    final isSharedController = !identical(controller, _localClawdController);
    if (isSharedController && !_isCurrentRoute) return;
    final busy =
        _session.isLoading ||
        _sync.isLoading ||
        _sync.syncReport.phase == SyncPhase.running;
    final hasError = ClawdCompanionController.resolveHasBlockingSyncNotice(
      _sync,
    );
    controller.updateEnvironment(
      displayPrefs: _display.display,
      appResumed: _appResumed,
      tickerEnabled: isSharedController ? null : _tickerEnabled,
      reducedMotion: _reducedMotion,
      isSyncing: busy,
      hasSyncErrorOrPending: hasError,
      snapshot: _buildProfileSnapshot(),
      notify: notify,
    );
  }

  @override
  void initState() {
    super.initState();
    _appResumed =
        (WidgetsBinding.instance.lifecycleState ?? AppLifecycleState.resumed) ==
        AppLifecycleState.resumed;
    _bindDependencies(subscribeContext: false);
    _lastAccountEpoch = _session.accountEpoch;
    _lastAccount = _session.account;
    _scrollController.addListener(_onScroll);
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final rebound = _bindDependencies(subscribeContext: true);
    if (rebound &&
        (_lastAccountEpoch != _session.accountEpoch ||
            _lastAccount != _session.account)) {
      _lastAccountEpoch = _session.accountEpoch;
      _lastAccount = _session.account;
      _localClawdController?.resetForAccountChange();
    }
    _isCurrentRoute = ModalRoute.of(context)?.isCurrent ?? true;
    _tickerEnabled = TickerMode.valuesOf(context).enabled;
    _reducedMotion = JournalMotion.isReducedMotion(context);
    final scoped = ClawdCompanionScope.maybeOf(context);
    _clawdController =
        scoped ?? (_localClawdController ??= ClawdCompanionController());
    _syncClawdEnvironment(notify: false);
  }

  @override
  void didUpdateWidget(covariant ProfileScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_bindDependencies(subscribeContext: false)) {
      _lastAccountEpoch = _session.accountEpoch;
      _lastAccount = _session.account;
      _localClawdController?.resetForAccountChange();
      _syncClawdEnvironment();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final nextResumed = state == AppLifecycleState.resumed;
    if (_appResumed != nextResumed) {
      _appResumed = nextResumed;
      _syncClawdEnvironment();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _boundListenable?.removeListener(_onStoreChanged);
    _boundListenable = null;
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    _scrollOffset.dispose();
    _cameoAnchor.dispose();
    _localClawdController?.dispose();
    super.dispose();
  }

  AppUpdateService? get updateService => widget.updateService;
  ExternalLinkService? get externalLinkService => widget.externalLinkService;
  static const _githubUrl = ProfileScreen._githubUrl;

  @override
  Widget build(BuildContext context) {
    final campusController =
        widget.campusController ?? JournalScope.maybeCampusOf(context);
    return AnimatedBuilder(
      animation: _boundListenable!,
      builder: (context, _) {
        final journal = Journal.of(context);
        final activeAgendaCount = _notebook.notebook.entries
            .where((e) => !e.done)
            .length;
        final doneAgendaCount =
            _notebook.notebook.entries.length - activeAgendaCount;
        final followedCourses = _courses.courses
            .where((c) => _courses.follows(c.key))
            .length;
        final controller = _ensureClawdController();
        final showCameo = _display.display.showClawdOnSecondaryTabs;
        final profileSnapshot = ClawdPageContextSnapshot(
          tab: ClawdPrimaryTab.profile,
          followedCourseCount: followedCourses,
          activeAgendaCount: activeAgendaCount,
        );
        if (showCameo) {
          _scheduleCameoAnchorMeasure();
        }

        return Stack(
          key: _stackKey,
          children: [
            NotificationListener<ScrollNotification>(
              onNotification: (notification) {
                if (notification.depth != 0) return false;
                if (notification is ScrollUpdateNotification &&
                    (notification.scrollDelta ?? 0.0).abs() > 0.5) {
                  final active = controller.activeBubble;
                  if (active != null && active.tab == ClawdPrimaryTab.profile) {
                    controller.dismissBubble();
                  }
                } else if (notification is ScrollEndNotification) {
                  _measureCameoAnchorNow();
                }
                return false;
              },
              child: ListView(
                controller: _scrollController,
                padding: EdgeInsets.zero,
                children: [
                  _ProfileHeader(
                    displayName: _session.profileDisplayName,
                    avatarUrl: _session.profileAvatarUrl,
                    accountLabel: _maskAccount(_session.account),
                    titleRowKey: _titleRowKey,
                    titleTrailing: showCameo
                        ? ValueListenableBuilder<double>(
                            valueListenable: _scrollOffset,
                            builder: (context, offset, child) => TickerMode(
                              enabled: offset < 96.0,
                              child: child!,
                            ),
                            child: KeyedSubtree(
                              key: _cameoKey,
                              child: ClawdTabCameo(
                                key: const ValueKey('profile-pixel-buddy'),
                                controller: controller,
                                snapshotBuilder: () {
                                  _measureCameoAnchorNow();
                                  return profileSnapshot;
                                },
                              ),
                            ),
                          )
                        : null,
                  ),
                  Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 680),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: JournalSpacing.lg,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            JournalGroupedCard(
                              key: const ValueKey('profile-group-courses'),
                              children: [
                                JournalGroupTile(
                                  icon: Icons.school_rounded,
                                  title: '我的课程',
                                  subtitle: _courses.courses.isEmpty
                                      ? '暂无课程，前往查看与同步'
                                      : '已同步 ${_courses.courses.length} 门课程',
                                  onTap: () => context.push('/courses'),
                                ),
                              ],
                            ),
                            const SizedBox(height: JournalSpacing.md),
                            if (campusController case final campus?)
                              ListenableBuilder(
                                listenable: campus,
                                builder: (context, _) => JournalFeatureCard(
                                  key: const ValueKey(
                                    'profile-campus-service-slot',
                                  ),
                                  icon: Icons.account_balance_rounded,
                                  title: '长沙理工校园服务',
                                  badge: campus.isBound ? '已绑定' : '未绑定',
                                  subtitle: '课表、考试与其他校园查询',
                                  onTap: () => context.push('/campus'),
                                ),
                              )
                            else
                              JournalFeatureCard(
                                key: const ValueKey(
                                  'profile-campus-service-slot',
                                ),
                                icon: Icons.account_balance_rounded,
                                title: '长沙理工校园服务',
                                badge: '扩展槽位',
                                subtitle: '课表、教务与校园快捷服务将在此接入',
                                onTap: () => showJournalMessage(
                                  context,
                                  '长沙理工校园服务扩展槽位已预留，敬请期待后续版本',
                                ),
                              ),
                            const SizedBox(height: JournalSpacing.md),
                            AppearanceControls(
                              display: _display,
                              onMore: () {
                                final router = GoRouter.maybeOf(context);
                                if (router != null) {
                                  router.push('/profile/display');
                                } else {
                                  Navigator.of(
                                    context,
                                    rootNavigator: true,
                                  ).push(
                                    MaterialPageRoute<void>(
                                      builder: (_) => DisplaySettingsScreen(
                                        display: _display,
                                      ),
                                    ),
                                  );
                                }
                              },
                            ),
                            const SizedBox(height: JournalSpacing.md),
                            JournalGroupedCard(
                              title: '其他入口',
                              headerKey: const ValueKey('profile-group-其他入口'),
                              dividerIndent: 52,
                              children: [
                                JournalGroupTile(
                                  icon: Icons.library_books_rounded,
                                  title: '课程通知与章节',
                                  subtitle:
                                      _courses.courseNotices.items.isEmpty &&
                                          _courses
                                              .courseChapters
                                              .byCourse
                                              .isEmpty
                                      ? '手动查看课程通知与章节任务点进度'
                                      : '未读通知 ${_courses.unreadCourseNoticeCount} 条 · 待完成小节 ${_courses.pendingChapterSectionCount} 处',
                                  onTap: () => context.push('/course-hub'),
                                ),
                                JournalGroupTile(
                                  icon: Icons.event_note_rounded,
                                  title: '个人待办与考试',
                                  subtitle: _notebook.notebook.entries.isEmpty
                                      ? '手动记录待办与考试'
                                      : '进行中 $activeAgendaCount 项 · 已完成 $doneAgendaCount 项',
                                  onTap: () => context.push('/agenda'),
                                ),
                              ],
                            ),
                            const SizedBox(height: JournalSpacing.md),
                            JournalGroupedCard(
                              title: '同步与提醒',
                              headerKey: const ValueKey('profile-group-同步与提醒'),
                              dividerIndent: 52,
                              children: [
                                JournalGroupTile(
                                  icon: Icons.sync_rounded,
                                  title: '同步学习通',
                                  subtitle: '更新课业与调整白天后台检查',
                                  onTap: () => context.push('/sync'),
                                ),
                                JournalGroupTile(
                                  icon: Icons.notifications_none_rounded,
                                  title: '提醒与通知',
                                  subtitle: '权限状态、提前提醒时间与每日摘要',
                                  onTap: () => context.push('/reminders'),
                                ),
                              ],
                            ),
                            const SizedBox(height: JournalSpacing.md),
                            JournalGroupedCard(
                              title: '记录与备份',
                              headerKey: const ValueKey('profile-group-记录与备份'),
                              dividerIndent: 52,
                              children: [
                                JournalGroupTile(
                                  icon: Icons.inventory_2_rounded,
                                  title: '学习记录',
                                  subtitle:
                                      '${_courses.localRecordGroups.length} 项课业 · ${_sync.changes.length} 条变化',
                                  onTap: () => context.push('/profile/records'),
                                ),
                                JournalGroupTile(
                                  icon: Icons.enhanced_encryption_rounded,
                                  title: '加密备份与恢复',
                                  subtitle: '仅备份本机课业记录，不含登录凭据',
                                  onTap: () => context.push('/backup'),
                                ),
                                JournalGroupTile(
                                  icon: Icons.cloud_sync_rounded,
                                  title: '待办云同步',
                                  subtitle: cloudSyncEntrySummary(
                                    _cloudSync.cloudSyncState,
                                  ),
                                  onTap: () =>
                                      context.push('/settings/cloud-sync'),
                                ),
                              ],
                            ),
                            const SizedBox(height: JournalSpacing.md),
                            JournalGroupedCard(
                              title: '关于与更新',
                              headerKey: const ValueKey('profile-group-关于与更新'),
                              dividerIndent: 52,
                              children: [
                                JournalGroupTile(
                                  icon: Icons.help_outline_rounded,
                                  title: '帮助与反馈',
                                  subtitle: '查看使用说明，反馈问题与建议',
                                  onTap: () => context.push('/help'),
                                ),
                                JournalGroupTile(
                                  icon: Icons.info_outline_rounded,
                                  title: '关于我们',
                                  subtitle:
                                      'arrry-07 · MIT License · v${AppVersion.display}',
                                  onTap: () => _showAbout(context),
                                ),
                                JournalGroupTile(
                                  icon: Icons.description_rounded,
                                  title: '开源许可',
                                  subtitle: '查看应用使用的开源组件及许可证',
                                  onTap: () {
                                    final router = GoRouter.maybeOf(context);
                                    if (router != null) {
                                      router.push('/open-source');
                                    } else {
                                      Navigator.of(
                                        context,
                                        rootNavigator: true,
                                      ).push(
                                        MaterialPageRoute<void>(
                                          builder: (_) =>
                                              const OpenSourceScreen(),
                                        ),
                                      );
                                    }
                                  },
                                ),
                                JournalGroupTile(
                                  icon: Icons.system_update_alt_rounded,
                                  title: '检查更新',
                                  subtitle: '在应用内检查版本和下载更新',
                                  onTap: () => _checkForUpdates(context),
                                ),
                                JournalGroupTile(
                                  icon: Icons.star_outline_rounded,
                                  title: 'GitHub 项目',
                                  subtitle: '如果课业手记帮到你，欢迎去 GitHub 点个 Star 支持',
                                  onTap: () => _openGithub(context),
                                  trailing: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      JournalPressableScale(
                                        pressScale: 0.92,
                                        child: JournalTrailingIconButton(
                                          key: const ValueKey(
                                            'profile-github-copy',
                                          ),
                                          tooltip: '复制仓库链接',
                                          onPressed: () {
                                            InteractionFeedback.trigger(
                                              _display.display,
                                            );
                                            unawaited(_copyGithubUrl(context));
                                          },
                                          icon: Icon(
                                            Icons.copy_rounded,
                                            size: 18,
                                            color: journal.muted,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: JournalSpacing.xxs),
                                      ExcludeSemantics(
                                        child: Icon(
                                          Icons.open_in_new_rounded,
                                          size: 18,
                                          color: journal.muted,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 18),
                            SizedBox(
                              width: double.infinity,
                              child: JournalPressableScale(
                                enabled: !_session.isLoading,
                                pressScale: 0.97,
                                child: OutlinedButton(
                                  onPressed: _session.isLoading
                                      ? null
                                      : () => _confirmLogout(context),
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: journal.berry,
                                    side: BorderSide(
                                      color: journal.berryBorder,
                                      width: 1.0,
                                    ),
                                    backgroundColor: journal.sheet,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: JournalSpacing.lg,
                                      vertical: JournalSpacing.lg,
                                    ),
                                    shape: const RoundedRectangleBorder(
                                      borderRadius: JournalRadius.mdBorder,
                                    ),
                                  ),
                                  child: const Text(
                                    '退出登录并清理本机记录',
                                    textAlign: TextAlign.center,
                                  ),
                                ),
                              ),
                            ),
                            SizedBox(
                              height: JournalLayout.floatingNavClearance(
                                context,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Positioned.fill(
              child: AnimatedBuilder(
                animation: Listenable.merge([
                  controller,
                  _cameoAnchor,
                  _scrollOffset,
                ]),
                builder: (context, _) {
                  final bubble = controller.activeBubble;
                  if (!showCameo ||
                      controller.isSyncing ||
                      controller.hasSyncErrorOrPending ||
                      bubble == null ||
                      bubble.tab != ClawdPrimaryTab.profile) {
                    return const SizedBox.shrink();
                  }
                  final screenW = MediaQuery.sizeOf(context).width;
                  final maxW = math.min(220.0, math.max(96.0, screenW - 36.0));
                  final anchor = _cameoAnchor.value;
                  return ClawdAnchoredSpeechBubble(
                    bubbleKey: const ValueKey('clawd-speech-bubble'),
                    message: bubble,
                    anchorX: anchor.dx,
                    top: math.max(8.0, anchor.dy - _scrollOffset.value + 4.0),
                    minLeft: 18.0,
                    safeRight: math.max(18.0, screenW - 18.0),
                    maxWidth: maxW,
                    pointerDirection: ClawdBubblePointerDirection.up,
                    onTap: controller.onBubbleTapped,
                  );
                },
              ),
            ),
          ],
        );
      },
    );
  }

  Future<void> _confirmLogout(BuildContext context) async {
    final epoch = _session.accountEpoch;
    final pending = _cloudSync.hasUnsyncedCloudChanges;
    final action = pending
        ? await showDialog<String>(
            context: context,
            builder: (dialogContext) => AlertDialog(
              title: const Text('还有本机修改待同步'),
              content: const Text('退出会清除学习通在本机保存的记录。同步后再退出可以保留这些修改。'),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext),
                  child: const Text('取消'),
                ),
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext, 'logout'),
                  child: const Text('直接退出并清理'),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(dialogContext, 'sync'),
                  child: const Text('同步后退出'),
                ),
              ],
            ),
          )
        : await showDialog<String>(
            context: context,
            builder: (dialogContext) {
              final journal = Journal.of(dialogContext);
              return AlertDialog(
                title: const Text('退出并清理本机记录？'),
                content: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '将清除：',
                        style: journal.entryTitle.copyWith(
                          color: journal.berry,
                        ),
                      ),
                      const SizedBox(height: JournalSpacing.xs),
                      Text(
                        '· 本机账号凭据、课程作业、隐藏状态、个人计划、待办备注与文件关联\n'
                        '· 本机提醒与摘要设置、同步记录、损坏备份，以及已排程通知与桌面小组件',
                        style: journal.metadata.copyWith(color: journal.ink),
                      ),
                      const SizedBox(height: JournalSpacing.md),
                      Text('不会影响：', style: journal.entryTitle),
                      const SizedBox(height: JournalSpacing.xs),
                      Text(
                        '· 学习通服务器上的课程作业不会删除，重新登录后可再次同步\n'
                        '· 自动同步间隔会保留；个人记录建议先导出加密备份',
                        style: journal.metadata.copyWith(color: journal.ink),
                      ),
                    ],
                  ),
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(dialogContext, 'backup'),
                    child: const Text('先备份'),
                  ),
                  TextButton(
                    onPressed: () => Navigator.pop(dialogContext, 'cancel'),
                    child: const Text('取消'),
                  ),
                  FilledButton(
                    onPressed: () => Navigator.pop(dialogContext, 'logout'),
                    style: FilledButton.styleFrom(
                      backgroundColor: journal.berry,
                      foregroundColor: journal.onPrimaryFill,
                    ),
                    child: const Text('确认退出并清理'),
                  ),
                ],
              );
            },
          );
    if (!context.mounted || _session.accountEpoch != epoch) return;
    if (action == 'backup') {
      await context.push('/backup');
      return;
    }
    if (action != 'logout' && action != 'sync') return;
    if (action == 'logout' && !pending && _cloudSync.hasUnsyncedCloudChanges) {
      await _confirmLogout(context);
      return;
    }
    if (action == 'sync') {
      try {
        final result = _cloudSync.cloudSyncState.enabled
            ? await _cloudSync.syncManualEntriesNow()
            : await _cloudSync.resumeCloudSync();
        if (!context.mounted || _session.accountEpoch != epoch) return;
        if (result.status != CloudSyncStatus.synced ||
            _cloudSync.hasUnsyncedCloudChanges) {
          showJournalMessage(context, '仍有修改待同步，已保留登录和本机记录');
          return;
        }
      } on CloudSyncStorageException {
        if (context.mounted && _session.accountEpoch == epoch) {
          showJournalMessage(context, '云同步暂未完成，已保留登录和本机记录');
        }
        return;
      }
    }
    try {
      await _session.logout();
      if (!context.mounted) return;
      if (_session.error != null || _session.isAuthenticated) {
        _showLogoutFailure(context);
      }
    } catch (_) {
      if (context.mounted) _showLogoutFailure(context);
    }
  }

  void _showLogoutFailure(BuildContext context) {
    showJournalMessage(context, '退出未完成，请稍后重试；本机记录可能尚未全部清理');
  }

  Future<void> _copyGithubUrl(
    BuildContext context, {
    String url = _githubUrl,
  }) async {
    await Clipboard.setData(ClipboardData(text: url));
    if (context.mounted) {
      showJournalMessage(context, '链接已复制');
    }
  }

  Future<void> _openGithub(BuildContext context) async {
    const url = _githubUrl;
    final opened = await (externalLinkService ?? ExternalLinkService()).openUrl(
      url,
    );
    if (!opened && context.mounted) {
      showJournalMessage(
        context,
        '无法打开 GitHub 链接，请检查浏览器或网络',
        action: SnackBarAction(
          label: '复制链接',
          onPressed: () => unawaited(_copyGithubUrl(context, url: url)),
        ),
      );
    }
  }

  void _showAbout(BuildContext context) {
    showDialog<void>(
      context: context,
      builder: (dialogContext) {
        final journal = Journal.of(dialogContext);
        return Dialog(
          key: const ValueKey('profile-about-dialog'),
          backgroundColor: journal.sheetElevated,
          insetPadding: const EdgeInsets.symmetric(
            horizontal: JournalSpacing.xxl,
            vertical: JournalSpacing.xxl,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: JournalRadius.xlBorder,
            side: BorderSide(color: journal.cardBorder, width: 0.9),
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 380),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(22, 22, 22, JournalSpacing.lg),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                          color: journal.sage,
                          borderRadius: JournalRadius.smBorder,
                          border: Border.all(
                            color: journal.sageBorder,
                            width: 0.8,
                          ),
                        ),
                        child: Icon(
                          Icons.menu_book_rounded,
                          size: 21,
                          color: journal.accent,
                        ),
                      ),
                      const SizedBox(width: JournalSpacing.md),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('学习通课业手记', style: journal.section),
                            const SizedBox(height: JournalSpacing.xxs),
                            Text(
                              'v${AppVersion.display}',
                              style: journal.metadata,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Text(
                    '本应用用于本地同步学习通作业提醒，账号和作业数据仅保存在本机。',
                    style: journal.metadata.copyWith(color: journal.ink),
                  ),
                  const SizedBox(height: JournalSpacing.sm),
                  Text('维护者 arrry-07 · MIT License', style: journal.metadata),
                  const SizedBox(height: JournalSpacing.lg),
                  Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: TextButton(
                      onPressed: () => Navigator.of(dialogContext).pop(),
                      child: const Text('知道了'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Future<void> _checkForUpdates(BuildContext context) {
    final controller = AppUpdateScope.readOf(context);
    if (controller != null) return showUpdateDialog(context, controller);
    return showDialog<void>(
      context: context,
      builder: (_) => UpdateDialog(
        controller: controller,
        service: updateService ?? AppUpdateService(),
        links: externalLinkService,
        deviceSettingsRepository: _display.deviceSettings,
      ),
    );
  }
}

class _ProfileHeader extends StatelessWidget {
  const _ProfileHeader({
    required this.displayName,
    required this.avatarUrl,
    required this.accountLabel,
    this.titleTrailing,
    this.titleRowKey,
  });

  final String displayName;
  final String? avatarUrl;
  final String accountLabel;
  final Widget? titleTrailing;
  final Key? titleRowKey;

  @override
  Widget build(BuildContext context) {
    final journal = Journal.of(context);
    final url = _profileAvatarUrl(avatarUrl);
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 680),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            JournalSpacing.lg,
            14,
            JournalSpacing.lg,
            JournalSpacing.lg,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                key: titleRowKey,
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  const Flexible(
                    child: JournalHeading('我的手记', bookTitle: true),
                  ),
                  if (titleTrailing != null)
                    Padding(
                      padding: const EdgeInsets.only(left: 6),
                      child: titleTrailing!,
                    ),
                ],
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(1.5),
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(color: journal.rule, width: 1),
                    ),
                    child: CircleAvatar(
                      radius: 24,
                      backgroundColor: journal.sage,
                      child: url == null
                          ? const Icon(Icons.face_rounded)
                          : ClipOval(
                              child: Image.network(
                                url,
                                width: 48,
                                height: 48,
                                fit: BoxFit.cover,
                                headers: _profileAvatarHeaders(url),
                                errorBuilder: (_, __, ___) =>
                                    const Icon(Icons.face_rounded),
                              ),
                            ),
                    ),
                  ),
                  const SizedBox(width: JournalSpacing.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          displayName,
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                        Text(accountLabel, style: journal.metadata),
                      ],
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

String _maskAccount(String? account) {
  if (account == null) return '未绑定账号';
  final trimmed = account.trim();
  if (RegExp(r'^\d{11}$').hasMatch(trimmed)) {
    return '${trimmed.substring(0, 3)}****${trimmed.substring(7)}';
  }
  return account;
}

String? _profileAvatarUrl(String? avatarUrl) {
  final trimmed = avatarUrl?.trim();
  if (trimmed == null || trimmed.isEmpty) {
    return null;
  }
  final uri = Uri.tryParse(trimmed);
  if (uri == null) {
    return trimmed;
  }
  if (uri.host.toLowerCase() != 'photo.chaoxing.com') {
    return trimmed;
  }
  final query = Map<String, String>.from(uri.queryParameters)
    ..['psize'] = '160_160c'
    ..['ext'] = 'png';
  return uri.replace(scheme: 'https', queryParameters: query).toString();
}

Map<String, String>? _profileAvatarHeaders(String? avatarUrl) {
  final uri = Uri.tryParse(avatarUrl ?? '');
  final host = uri?.host.toLowerCase();
  if (host == null ||
      (host != 'photo.chaoxing.com' && !host.endsWith('.cldisk.com'))) {
    return null;
  }
  return const {
    'Referer': 'https://photo.chaoxing.com/',
    'User-Agent':
        'Mozilla/5.0 (Linux; Android 12) AppleWebKit/537.36 Chrome/120 Mobile Safari/537.36',
  };
}

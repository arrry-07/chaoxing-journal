import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../app/journal.dart';
import '../app/journal_motion.dart';
import '../app/transient_feedback.dart';
import 'package:journal_core/journal_core.dart';
import '../domain/scope/journal_scope.dart';
import 'widgets/journal_buttons.dart';
import 'widgets/journal_expansion_tile.dart';
import 'widgets/journal_grouped_card.dart';
import 'widgets/journal_segmented_control.dart';
import 'widgets/journal_subpage_scaffold.dart';

class SyncStatusScreen extends StatefulWidget {
  const SyncStatusScreen({
    super.key,
    this.sync,
    this.reminders,
    this.display,
    this.expandIssues = false,
  });

  final SyncStatusFeed? sync;
  final ReminderSettingsActions? reminders;
  final DisplayPreferencesActions? display;
  final bool expandIssues;

  @override
  State<SyncStatusScreen> createState() => _SyncStatusScreenState();
}

class _SyncStatusScreenState extends State<SyncStatusScreen> {
  SyncStatusFeed get _sync => widget.sync ?? JournalScope.readSyncOf(context);
  ReminderSettingsActions get _reminders =>
      widget.reminders ?? JournalScope.readRemindersOf(context);
  DisplayPreferences get _displayPrefs =>
      (widget.display ?? JournalScope.maybeReadOf(context)?.display)?.display ??
      const DisplayPreferences();
  bool _savingBackground = false;

  Future<void> _saveBackgroundCheckEnabled(bool value) async {
    if (_savingBackground || _sync.isLoading) return;
    setState(() => _savingBackground = true);
    final ok = await _reminders.saveBackgroundCheckEnabled(value);
    if (!mounted) return;
    setState(() => _savingBackground = false);
    if (!ok) {
      showJournalMessage(
        context,
        _reminders.operationError ?? '保存后台检查设置失败，请稍后重试',
      );
      return;
    }
    showJournalMessage(context, value ? '已开启白天后台检查' : '已关闭白天后台检查');
  }

  Future<void> _saveBackgroundInterval(int minutes) async {
    if (_savingBackground ||
        _sync.isLoading ||
        !_reminders.backgroundCheckEnabled ||
        _reminders.backgroundCheckIntervalMinutes == minutes) {
      return;
    }
    setState(() => _savingBackground = true);
    final ok = await _reminders.saveBackgroundCheckIntervalMinutes(minutes);
    if (!mounted) return;
    setState(() => _savingBackground = false);
    if (!ok) {
      showJournalMessage(
        context,
        _reminders.operationError ?? '保存检查频率失败，请稍后重试',
      );
      return;
    }
    showJournalMessage(context, '已调整为每 ${minutes ~/ 60} 小时检查一次');
  }

  Future<void> _runSync() async {
    final before = _sync.syncReport;
    final epoch = _sync.accountEpoch;
    await _sync.syncAssignments();
    if (!mounted) return;
    InteractionFeedback.triggerSyncDoneIfReady(
      prefs: _displayPrefs,
      before: before,
      after: _sync.syncReport,
      beforeEpoch: epoch,
      afterEpoch: _sync.accountEpoch,
      operationError: _sync.operationError,
    );
  }

  Future<void> _runDeepSync({required bool allTerms}) async {
    final before = _sync.syncReport;
    final epoch = _sync.accountEpoch;
    if (allTerms) {
      await _sync.syncAllTerms();
    } else {
      await _sync.syncDeepCheck();
    }
    if (!mounted) return;
    InteractionFeedback.triggerSyncDoneIfReady(
      prefs: _displayPrefs,
      before: before,
      after: _sync.syncReport,
      beforeEpoch: epoch,
      afterEpoch: _sync.accountEpoch,
      operationError: _sync.operationError,
    );
  }

  Future<void> _runVerificationRetry() async {
    final before = _sync.syncReport;
    final epoch = _sync.accountEpoch;
    await _sync.retryLastSyncAfterVerification();
    if (!mounted) return;
    InteractionFeedback.triggerSyncDoneIfReady(
      prefs: _displayPrefs,
      before: before,
      after: _sync.syncReport,
      beforeEpoch: epoch,
      afterEpoch: _sync.accountEpoch,
      operationError: _sync.operationError,
    );
  }

  @override
  Widget build(BuildContext context) {
    final store = widget.sync ?? JournalScope.syncOf(context);
    final reminders = widget.reminders ?? JournalScope.remindersOf(context);
    return AnimatedBuilder(
      animation: Listenable.merge([
        store.listenable,
        reminders.settingsListenable,
      ]),
      builder: (context, _) {
        final journal = Journal.of(context);
        final report = store.syncReport;
        final diagnostics = store.syncDiagnostics;
        final requestTimings = store.syncRequestTimings;
        final lastSyncAt = store.lastSyncAt;
        final currentSyncAt = report.lastCurrentSuccessAt;
        final effectiveSyncAt = currentSyncAt ?? lastSyncAt;
        final stale =
            effectiveSyncAt == null ||
            DateTime.now().difference(effectiveSyncAt).inHours >= 24;
        final lastAttemptFailed =
            report.phase == SyncPhase.failed ||
            report.phase == SyncPhase.partial;
        final issues = store.syncReport.issues;
        final needsVerification = issues.any(
          (issue) => issue.kind == SyncIssueKind.verificationRequired,
        );
        final canInspectCoursePage = issues.any(
          (issue) =>
              issue.kind == SyncIssueKind.schemaChanged &&
              issue.stage == 'coursePage' &&
              issue.message.endsWith('课程页未生成作业读取凭证，可在应用内检查访问'),
        );
        final otherCourses = switch (report.syncScope) {
          _ when report.skippedCourses == 0 => '',
          AssignmentSyncScope.targeted => '，其余 ${report.skippedCourses} 门未纳入本次',
          _ when report.skippedEndedCourses > 0 =>
            '，跳过往期、结课等 ${report.skippedCourses} 门',
          _ => '，跳过往期/归档 ${report.skippedCourses} 门',
        };
        final detailLines = [
          if (report.plannedCourses > 0 || report.skippedCourses > 0)
            '本次范围：${report.syncScope.label} · '
                '已扫描 ${report.plannedCourses} 门$otherCourses',
          if (report.reusedWorkDetails > 0)
            '跳过未变详情 ${report.reusedWorkDetails} 项',
          if (report.reusedWorkLists > 0) '复用作业列表 ${report.reusedWorkLists} 门',
        ];

        final statusToneBg = lastAttemptFailed
            ? journal.examOrangeBg
            : stale
            ? journal.berryBg
            : journal.todoGreenBg;
        final statusToneFg = lastAttemptFailed
            ? journal.examOrange
            : stale
            ? journal.berry
            : journal.todoGreen;

        return JournalSubpageScaffold(
          title: '作业数据同步',
          leading: IconButton(
            tooltip: '返回',
            icon: const Icon(Icons.arrow_back_rounded),
            onPressed: () =>
                context.canPop() ? context.pop() : context.go('/profile'),
          ),
          body: ListView(
            padding: JournalLayout.subpagePadding(context),
            children: [
              if (store.error != null) ...[
                Semantics(
                  liveRegion: true,
                  child: JournalGroupedCard(
                    backgroundColor: journal.berryBg,
                    padding: const EdgeInsets.all(14),
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(
                            Icons.info_outline_rounded,
                            size: 20,
                            color: journal.berry,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              store.error!,
                              style: journal.metadata.copyWith(
                                color: journal.berry,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: JournalSpacing.md),
              ],
              const JournalCalloutBanner(
                icon: Icons.lock_rounded,
                message: '账号凭据保存在本机安全存储中，同步时直连超星学习通并更新提醒。',
              ),
              const SizedBox(height: JournalSpacing.md),
              JournalGroupedCard(
                dividerIndent: 16,
                children: [
                  Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            Container(
                              width: 30,
                              height: 30,
                              decoration: BoxDecoration(
                                color: statusToneBg,
                                shape: BoxShape.circle,
                              ),
                              alignment: Alignment.center,
                              child: Icon(
                                lastAttemptFailed || stale
                                    ? Icons.warning_amber_rounded
                                    : Icons.check_rounded,
                                size: 17,
                                color: statusToneFg,
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                store.syncSummary,
                                style: journal.entryTitle.copyWith(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: JournalSpacing.md),
                        Divider(
                          height: 1,
                          thickness: 0.7,
                          color: journal.divider,
                        ),
                        const SizedBox(height: 10),
                        if (lastSyncAt == null)
                          Padding(
                            padding: const EdgeInsets.only(
                              bottom: JournalSpacing.xs,
                            ),
                            child: Text(
                              '尚无完整同步记录',
                              style: journal.metadata.copyWith(
                                color: journal.subtle,
                              ),
                            ),
                          )
                        else
                          _SyncTimeRow(
                            label: '最近完整同步',
                            at: lastSyncAt,
                            style: journal.metadata,
                          ),
                        if (currentSyncAt != null &&
                            currentSyncAt != lastSyncAt)
                          _SyncTimeRow(
                            label: '本学期同步',
                            at: currentSyncAt,
                            style: journal.metadata,
                          ),
                        if (report.attemptedAt != null)
                          _SyncTimeRow(
                            label: '最后尝试',
                            at: report.attemptedAt!,
                            style: journal.metadata,
                          ),
                        if (report.lastDataSuccessAt != null)
                          _SyncTimeRow(
                            label: '数据成功',
                            at: report.lastDataSuccessAt!,
                            style: journal.metadata,
                          ),
                        if (detailLines.isNotEmpty) ...[
                          const SizedBox(height: JournalSpacing.sm),
                          DecoratedBox(
                            decoration: BoxDecoration(
                              color: journal.parchment,
                              borderRadius: JournalRadius.smBorder,
                            ),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: JournalSpacing.sm,
                              ),
                              child: Text(
                                detailLines.join('\n'),
                                style: journal.caption.copyWith(
                                  color: journal.muted,
                                  height: 1.45,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  if ((store.syncReport.failedCourses > 0 ||
                          store.syncReport.incompleteExamSourceCount > 0) &&
                      lastSyncAt != null &&
                      store.hadCacheBeforeLastSync)
                    ListTile(
                      key: const ValueKey('sync-cached-record-status'),
                      leading: const Icon(Icons.history_rounded),
                      title: Text('当前保留上次完整同步记录', style: journal.entryTitle),
                      subtitle: Text(
                        '完整读取时间：${DateFormat('M月d日 HH:mm', 'zh_CN').format(lastSyncAt.toLocal())}',
                        style: journal.metadata,
                      ),
                    ),
                ],
              ),
              const SizedBox(height: JournalSpacing.md),
              if (store.syncReport.skippedEndedCourses > 0) ...[
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: JournalSpacing.xs,
                  ),
                  child: Text(
                    '已跳过 ${store.syncReport.skippedEndedCourses} 门已结课课程',
                    style: journal.caption.copyWith(color: journal.subtle),
                  ),
                ),
                const SizedBox(height: JournalSpacing.sm),
              ],
              JournalPrimaryButton(
                icon: Icons.sync_rounded,
                label: store.isLoading ? '正在刷新...' : '快速刷新（本学期活跃课）',
                loading: store.isLoading,
                onPressed: store.isLoading ? null : _runSync,
              ),
              if (needsVerification || canInspectCoursePage) ...[
                const SizedBox(height: 10),
                JournalPrimaryButton(
                  icon: Icons.verified_user_rounded,
                  label: needsVerification ? '完成安全验证' : '在应用内检查访问',
                  onPressed: store.isLoading
                      ? null
                      : () async {
                          try {
                            final continued = await store
                                .verifySessionInBrowser(
                                  courseInspection: !needsVerification,
                                );
                            if (continued) await _runVerificationRetry();
                          } on VerificationTargetUnavailable {
                            if (context.mounted) {
                              _showMessage(
                                needsVerification
                                    ? '请先刷新作业数据，再完成安全验证'
                                    : '请先刷新作业数据，再检查访问',
                              );
                            }
                          } catch (_) {
                            if (context.mounted) {
                              _showMessage(
                                needsVerification
                                    ? '验证页面未能打开，请稍后重试'
                                    : '检查访问页面未能打开，请稍后重试',
                              );
                            }
                          }
                        },
                ),
              ],
              const SizedBox(height: 10),
              JournalSecondaryButton(
                key: const ValueKey('sync-all-terms-button'),
                icon: Icons.manage_search_rounded,
                label: '全量扫描全部学期',
                onPressed: store.isLoading
                    ? null
                    : () => _runDeepSync(allTerms: true),
              ),
              const JournalSectionLabel(title: '后台检查与提醒'),
              JournalGroupedCard(
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SwitchListTile(
                        key: const ValueKey('sync-background-check-switch'),
                        contentPadding: journalSwitchTilePadding,
                        title: Text('白天后台检查', style: journal.entryTitle),
                        subtitle: Text(
                          reminders.nextBackgroundCheckAt != null
                              ? '白天 08:00–24:00 定时轮询 · 下次目标 ${DateFormat('M月d日 HH:mm').format(reminders.nextBackgroundCheckAt!.toLocal())}'
                              : '白天 08:00–24:00 定时轮询检查更新（非实时推送）',
                          style: journal.metadata,
                        ),
                        value: reminders.backgroundCheckEnabled,
                        onChanged: store.isLoading || _savingBackground
                            ? null
                            : _saveBackgroundCheckEnabled,
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(
                          JournalSpacing.lg,
                          JournalSpacing.xs,
                          JournalSpacing.lg,
                          14,
                        ),
                        child: JournalSegmentedControl<int>(
                          enabled:
                              !store.isLoading &&
                              !_savingBackground &&
                              reminders.backgroundCheckEnabled,
                          selected: reminders.backgroundCheckIntervalMinutes,
                          onChanged: _saveBackgroundInterval,
                          options: [
                            for (final minutes
                                in DaytimeCheckPolicy
                                    .allowedIntervalsMinutes
                                    .reversed)
                              JournalSegmentOption<int>(
                                optionKey: ValueKey(
                                  'sync-background-interval-$minutes',
                                ),
                                value: minutes,
                                label:
                                    minutes ==
                                        DaytimeCheckPolicy.mediumIntervalMinutes
                                    ? '中频 · 每 1 小时'
                                    : '低频 · 每 4 小时',
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  JournalGroupTile(
                    title: '通知触发与提醒设置',
                    icon: Icons.tune_rounded,
                    onTap: () => context.push('/reminders'),
                  ),
                ],
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  JournalSpacing.xs,
                  6,
                  JournalSpacing.xs,
                  0,
                ),
                child: Text(
                  '后台轮询非实时推送，实际执行受系统省电与国产 ROM 策略影响。',
                  style: journal.caption.copyWith(color: journal.subtle),
                ),
              ),
              const JournalSectionLabel(title: '诊断与来源'),
              JournalGroupedCard(
                children: [
                  JournalExpansionTile(
                    key: const ValueKey('sync-more-tools'),
                    tilePadding: const EdgeInsets.symmetric(
                      horizontal: JournalSpacing.lg,
                    ),
                    title: Text('更多同步与诊断工具', style: journal.entryTitle),
                    subtitle: Text(
                      '深度核对本学期或复制脱敏同步诊断摘要',
                      style: journal.metadata,
                    ),
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(
                          JournalSpacing.lg,
                          JournalSpacing.xs,
                          JournalSpacing.lg,
                          14,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            JournalSecondaryButton(
                              icon: Icons.fact_check_rounded,
                              label: '深度核对（本学期）',
                              onPressed: store.isLoading
                                  ? null
                                  : () => _runDeepSync(allTerms: false),
                            ),
                            const SizedBox(height: 10),
                            JournalSecondaryButton(
                              icon: Icons.copy_all_rounded,
                              label: '复制脱敏同步诊断摘要',
                              onPressed: () async {
                                final report = store
                                    .exportSanitizedSyncDiagnostics();
                                await Clipboard.setData(
                                  ClipboardData(text: report),
                                );
                                if (context.mounted) {
                                  _showMessage('已复制脱敏诊断摘要（不含账号与课程隐私）');
                                }
                              },
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ],
              ),
              if (requestTimings.isNotEmpty ||
                  diagnostics.phaseElapsedMs.isNotEmpty ||
                  report.timingSummary != null ||
                  store.syncReport.sourceResults.isNotEmpty ||
                  store.syncReport.issues.isNotEmpty) ...[
                const SizedBox(height: 14),
                JournalGroupedCard(
                  dividerIndent: 16,
                  children: [
                    if (store.syncReport.sourceResults.isNotEmpty)
                      JournalExpansionTile(
                        title: Text('读取来源', style: journal.entryTitle),
                        children: [
                          for (final source in store.syncReport.sourceResults)
                            ListTile(
                              title: Text(
                                const {
                                      'courseWork': '正式作业',
                                      'classroomActivity:35': '个人与分组任务',
                                      'classroomActivity:42': '随堂练习',
                                      'classroomActivity:77': 'AI 实践',
                                      'exam': '课程考试',
                                      'examAccount': '账号考试',
                                      'examNotice': '考试通知',
                                      'courseNotice': '课程通知',
                                      'taskEnginePlan': '课程任务计划探测',
                                      'groupHistory': '课程群补充',
                                    }[source.source] ??
                                    '其他来源',
                              ),
                              subtitle: Text(
                                '${switch (source.phase) {
                                  SyncSourcePhase.success => '读取完成',
                                  SyncSourcePhase.partial => '部分信息待重试',
                                  SyncSourcePhase.failed => '读取失败',
                                  SyncSourcePhase.notEnabled => '尚未启用',
                                }} · ${source.recordCount} 条 · ${source.unconfirmedCount} 条待确认'
                                '${source.reasonCodes.isEmpty ? '' : '\n原因：${source.reasonCodes.map(_reasonLabel).join('、')}'}',
                              ),
                            ),
                        ],
                      ),
                    if (store.syncReport.issues.isNotEmpty)
                      Builder(
                        builder: (context) {
                          final groups = groupSyncIssues(
                            store.syncReport.issues,
                          );
                          final names = store.knownCourseNamesByKey;
                          String courseLabel(SyncIssue issue) {
                            final key = issue.courseKey;
                            if (key == null) return '来源级问题';
                            return names[key] ?? '课程信息待刷新';
                          }

                          return JournalExpansionTile(
                            key: const ValueKey('sync-issue-groups'),
                            initiallyExpanded: widget.expandIssues,
                            title: Text(
                              '问题明细（${groups.length} 组，共 ${store.syncReport.issues.length} 条）',
                              style: journal.entryTitle,
                            ),
                            children: [
                              for (
                                var groupIndex = 0;
                                groupIndex < groups.length;
                                groupIndex++
                              )
                                Builder(
                                  builder: (context) {
                                    final group = groups[groupIndex];
                                    final courses = group.issues
                                        .map(courseLabel)
                                        .toSet()
                                        .toList();
                                    final courseSummary = courses.length > 3
                                        ? '${courses.take(3).join('、')} 等 ${courses.length} 项'
                                        : courses.join('、');
                                    return JournalExpansionTile(
                                      key: ValueKey(
                                        'sync-issue-group-$groupIndex',
                                      ),
                                      title: Text(group.message),
                                      subtitle: Text(
                                        '${syncIssueStageLabel(group.stage)} · '
                                        '${syncIssueKindLabel(group.kind)} · '
                                        '${group.count} 条\n涉及：$courseSummary',
                                      ),
                                      children: [
                                        ListTile(
                                          title: Text(
                                            '下一步：${syncIssueNextAction(group.kind)}',
                                          ),
                                        ),
                                        JournalExpansionTile(
                                          key: ValueKey(
                                            'sync-issue-raw-$groupIndex',
                                          ),
                                          title: Text(
                                            '查看原始条目（${group.issues.length}）',
                                          ),
                                          children: [
                                            for (final issue in group.issues)
                                              ListTile(
                                                title: Text(
                                                  '${courseLabel(issue)} · '
                                                  '${syncIssueKindLabel(issue.kind)}',
                                                ),
                                                subtitle: Text(
                                                  '${syncIssueStageLabel(issue.stage)}'
                                                  '${issue.httpStatus == null ? '' : ' · HTTP ${issue.httpStatus}'}'
                                                  '${issue.elapsedMs == null ? '' : ' · ${issue.elapsedMs}ms'}',
                                                ),
                                              ),
                                          ],
                                        ),
                                      ],
                                    );
                                  },
                                ),
                            ],
                          );
                        },
                      ),
                    if (requestTimings.isNotEmpty)
                      JournalExpansionTile(
                        title: Text('本机临时请求采样', style: journal.entryTitle),
                        subtitle: Text(
                          '完整读取或会话重置时清空，累计耗时包含本地解析',
                          style: journal.metadata,
                        ),
                        children: [
                          for (final e in requestTimings.entries)
                            ListTile(
                              title: Text(e.key),
                              subtitle: Text(
                                '${e.value.count}次 · 累计${e.value.elapsedMs}毫秒 · 网络/HTTP失败${e.value.httpFailures}次',
                              ),
                            ),
                        ],
                      ),
                    if (report.timingSummary case final timing?)
                      JournalExpansionTile(
                        title: Text('上次同步耗时', style: journal.entryTitle),
                        subtitle: Text(
                          '${timing.totalElapsedMs} 毫秒 · ${timing.httpCount} 次请求',
                          style: journal.metadata,
                        ),
                        children: [
                          for (final entry in timing.stagesMs.entries)
                            ListTile(
                              title: Text(entry.key.label),
                              trailing: Text('${entry.value} 毫秒'),
                            ),
                          if (timing.milestonesMs.isNotEmpty)
                            const ListTile(title: Text('从开始起的时间')),
                          for (final entry in timing.milestonesMs.entries)
                            ListTile(
                              title: Text(entry.key.label),
                              trailing: Text('${entry.value} 毫秒'),
                            ),
                        ],
                      )
                    else if (diagnostics.phaseElapsedMs.isNotEmpty)
                      JournalExpansionTile(
                        title: Text('本机同步阶段采样', style: journal.entryTitle),
                        subtitle: Text(
                          '仅客户端采集阶段，不含保存与提醒重排',
                          style: journal.metadata,
                        ),
                        children: [
                          if (diagnostics.fullSyncElapsedMs case final total?)
                            ListTile(
                              title: const Text('采集总耗时'),
                              trailing: Text('$total 毫秒'),
                            ),
                          for (final entry
                              in diagnostics.phaseElapsedMs.entries)
                            ListTile(
                              title: Text(
                                const {
                                      'courseList': '课程索引',
                                      'formalWork': '正式作业',
                                      'classroomTasks': '课堂任务',
                                      'exams': '考试与通知',
                                      'taskEnginePlan': '课程任务计划探测',
                                    }[entry.key] ??
                                    entry.key,
                              ),
                              trailing: Text('${entry.value} 毫秒'),
                            ),
                        ],
                      ),
                  ],
                ),
              ],
            ],
          ),
        );
      },
    );
  }

  String _reasonLabel(String code) => switch (code) {
    'examPhoneListFailed' => '手机考试列表未完整读取',
    'examCourseEntryFailed' => '考试补查所需的课程入口未读取',
    'examPcListFailed' => 'PC 考试列表未完整读取',
    'examCircuitPaused' => '考试请求连续失败，本轮已暂停该类请求',
    'verificationPaused' => '学习通要求人工验证，已暂停读取',
    'examPcSupplementUnavailable' => '部分课程 PC 考试补充时间未取得，已保留手机端记录',
    'accountExamRowSkippedNoId' => '部分历史账号考试缺少唯一标识已跳过',
    'examAccountTimeConflict' => '账号考试与课程考试时间不一致，已保留课程时间',
    'unfinishedPlanDetected' => '存在待核对课程补充任务计划',
    'listOrMetadataUnavailable' => '列表或元数据暂不可用',
    'identityConflict' => '存在重复关联待核对',
    'personalIdentityUnavailable' => '本轮个人提交状态未确认',
    _ => '其他同步异常',
  };

  void _showMessage(String message) {
    showJournalMessage(context, message);
  }
}

/// One label/value line in the sync status card. The time sits right-aligned
/// on its own so a large text scale never splits the date from the clock.
class _SyncTimeRow extends StatelessWidget {
  const _SyncTimeRow({
    required this.label,
    required this.at,
    required this.style,
  });

  final String label;
  final DateTime at;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    final journal = Journal.of(context);
    final value = DateFormat('M月d日 HH:mm', 'zh_CN').format(at.toLocal());
    return Semantics(
      label: '$label：$value',
      excludeSemantics: true,
      child: Padding(
        padding: const EdgeInsets.only(top: JournalSpacing.xxs),
        // Label left, time right on one line; at very large text the time
        // moves under the label as a whole instead of breaking mid-date.
        child: Wrap(
          alignment: WrapAlignment.spaceBetween,
          spacing: 12,
          children: [
            Text(label, style: style),
            Text(value, style: style.copyWith(color: journal.ink)),
          ],
        ),
      ),
    );
  }
}

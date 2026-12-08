import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../app/journal.dart';
import 'package:journal_core/journal_core.dart';
import '../domain/scope/journal_scope.dart';
import 'reminder_history_screen.dart';
import 'widgets/journal_buttons.dart';
import 'widgets/journal_grouped_card.dart';

class ReminderStatusScreen extends StatefulWidget {
  const ReminderStatusScreen({
    super.key,
    this.reminders,
    required this.kind,
    required this.id,
    this.hasUnsavedEdits = false,
    this.permissionSettingsService = const PermissionSettingsService(),
  });

  final ReminderSettingsActions? reminders;
  final String kind;
  final String id;
  final bool hasUnsavedEdits;
  final PermissionSettingsService permissionSettingsService;

  @override
  State<ReminderStatusScreen> createState() => _ReminderStatusScreenState();
}

class _ReminderStatusScreenState extends State<ReminderStatusScreen>
    with WidgetsBindingObserver {
  ReminderExplanation? _explanation;
  ReminderHealth? _health;
  String? _error;
  bool _loading = false;
  bool _retrying = false;
  String? _message;
  int _requestToken = 0;
  String? _accountHash;
  int _accountEpoch = 0;
  int _nativeEpoch = 0;
  int _historyGeneration = 0;

  ReminderSettingsActions? _boundReminders;
  Listenable? _boundListenable;

  ReminderSettingsActions get _reminders =>
      _boundReminders ??
      widget.reminders ??
      JournalScope.readRemindersOf(context);

  (String?, int, int, int) _currentIdentity() => (
    _reminders.accountHash,
    _reminders.accountEpoch,
    _reminders.nativeSessionEpoch,
    _reminders.reminderHistoryGeneration,
  );

  void _bindReminders(ReminderSettingsActions next, {required bool initial}) {
    if (identical(_boundReminders, next)) return;
    _boundListenable?.removeListener(_handleStoreChanged);
    _boundReminders = next;
    _boundListenable = next.listenable;
    if (initial) {
      final id = _currentIdentity();
      _accountHash = id.$1;
      _accountEpoch = id.$2;
      _nativeEpoch = id.$3;
      _historyGeneration = id.$4;
    }
    _boundListenable!.addListener(_handleStoreChanged);
    if (!initial) {
      _handleStoreChanged();
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _bindReminders(
      widget.reminders ?? JournalScope.readRemindersOf(context),
      initial: true,
    );
    _load();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _bindReminders(
      widget.reminders ?? JournalScope.remindersOf(context),
      initial: false,
    );
  }

  @override
  void didUpdateWidget(covariant ReminderStatusScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.reminders, widget.reminders)) {
      _bindReminders(
        widget.reminders ?? JournalScope.readRemindersOf(context),
        initial: false,
      );
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _boundListenable?.removeListener(_handleStoreChanged);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _load(force: true);
    }
  }

  void _handleStoreChanged() {
    final next = _currentIdentity();
    if (next ==
        (_accountHash, _accountEpoch, _nativeEpoch, _historyGeneration)) {
      return;
    }
    _accountHash = next.$1;
    _accountEpoch = next.$2;
    _nativeEpoch = next.$3;
    _historyGeneration = next.$4;
    if (!mounted) return;
    setState(() {
      _explanation = null;
      _health = null;
      _error = null;
      _message = null;
    });
    _load(force: true);
  }

  Future<void> _load({bool force = false}) async {
    if (_loading && !force) return;
    final token = ++_requestToken;
    final startIdentity = _currentIdentity();
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final value = await _reminders.explainReminder(
        kind: widget.kind,
        id: widget.id,
      );
      ReminderHealth? health;
      try {
        health = await _reminders.inspectNotificationHealth();
      } catch (_) {}
      if (!mounted ||
          token != _requestToken ||
          startIdentity != _currentIdentity()) {
        return;
      }
      setState(() {
        _explanation = value;
        _health = health;
      });
    } on ReminderHistoryException catch (error) {
      if (!mounted ||
          token != _requestToken ||
          startIdentity != _currentIdentity()) {
        return;
      }
      setState(() => _error = error.message);
    } catch (_) {
      if (!mounted ||
          token != _requestToken ||
          startIdentity != _currentIdentity()) {
        return;
      }
      setState(() => _error = '提醒原因暂时无法读取，请稍后重试');
    } finally {
      if (mounted && token == _requestToken) {
        setState(() => _loading = false);
      }
    }
  }

  String _statusLabel(ReminderExplanationStatus status) => switch (status) {
    ReminderExplanationStatus.planned => '已计划',
    ReminderExplanationStatus.deferred => '暂缓',
    ReminderExplanationStatus.ineligible => '不会提醒',
    ReminderExplanationStatus.unconfirmed => '结果未确认',
    ReminderExplanationStatus.queryFailed => '查询失败',
  };

  ({Color fg, Color bg}) _statusColors(
    JournalPalette journal,
    ReminderExplanationStatus status,
  ) => switch (status) {
    ReminderExplanationStatus.planned => (fg: journal.accent, bg: journal.sage),
    ReminderExplanationStatus.deferred => (
      fg: journal.ochre,
      bg: journal.ochreBg,
    ),
    ReminderExplanationStatus.ineligible => (
      fg: journal.muted,
      bg: journal.parchment,
    ),
    ReminderExplanationStatus.unconfirmed => (
      fg: journal.ochre,
      bg: journal.ochreBg,
    ),
    ReminderExplanationStatus.queryFailed => (
      fg: journal.berry,
      bg: journal.berryBg,
    ),
  };

  bool _needsRecovery(ReminderExplanation? explanation) {
    if (_error != null) return true;
    if (explanation == null) return false;
    return explanation.categories.any(
      (c) =>
          c.status == ReminderExplanationStatus.unconfirmed ||
          c.status == ReminderExplanationStatus.queryFailed ||
          c.reasonCodes.contains('recoveryPending') ||
          c.reasonCodes.contains('scheduleBatchFailed'),
    );
  }

  Future<void> _openSystemSettings() async {
    final result = await widget.permissionSettingsService
        .openNotificationSettingsResult();
    if (!mounted) return;
    final text = switch (result) {
      SettingsOpenResult.direct => '已打开系统通知设置',
      SettingsOpenResult.listFallback => '未能直达通知设置，已打开系统设置列表',
      SettingsOpenResult.appDetailsFallback => '已打开应用详情，请进入通知设置核对',
      SettingsOpenResult.unavailable => '无法打开系统设置，请手动查找本应用',
    };
    setState(() => _message = text);
  }

  Future<void> _retryRecovery() async {
    if (_loading || _retrying) return;
    setState(() {
      _retrying = true;
      _message = null;
    });
    try {
      await _reminders.retryReminderRecovery();
      if (!mounted) return;
      final warnings = <String>{
        if (_reminders.operationError != null) _reminders.operationError!,
        ..._reminders.serviceWarnings,
      }.toList();
      setState(() {
        _message = warnings.isEmpty
            ? '提醒恢复已重新执行，请核对下方状态'
            : '提醒恢复仍有未完成项：${warnings.join('；')}';
      });
      await _load(force: true);
    } catch (_) {
      if (!mounted) return;
      setState(() => _message = '提醒恢复仍未完成，请稍后重试');
    } finally {
      if (mounted) setState(() => _retrying = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final journal = Journal.of(context);
    final explanation = _explanation;
    final needsRecovery = _needsRecovery(explanation);
    return Scaffold(
      backgroundColor: journal.paper,
      appBar: AppBar(
        backgroundColor: journal.paper,
        title: const Text('提醒状态'),
        actions: [
          IconButton(
            tooltip: '刷新',
            onPressed: _loading ? null : () => _load(force: true),
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: ListView(
        padding: JournalLayout.subpagePadding(context),
        children: [
          if (_loading) ...[
            const LinearProgressIndicator(minHeight: 2),
            const SizedBox(height: 10),
          ],
          if (widget.hasUnsavedEdits) ...[
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: journal.ochreBg,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                '当前展示已保存事项的提醒状态；编辑页中的未保存修改需保存后才会生效。',
                style: journal.metadata.copyWith(color: journal.ochre),
              ),
            ),
            const SizedBox(height: JournalSpacing.md),
          ],
          if (_health?.isNotificationVolumeZero == true ||
              _health?.isPhoneMutedOrVibrate == true) ...[
            Container(
              key: const ValueKey(
                'reminder-status-notification-volume-warning',
              ),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: journal.ochreBg,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: journal.ochreBorder, width: 0.7),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 1),
                    child: Icon(
                      Icons.notifications_off_rounded,
                      size: 16,
                      color: journal.ochre,
                    ),
                  ),
                  const SizedBox(width: JournalSpacing.sm),
                  Expanded(
                    child: Text(
                      _health?.isPhoneMutedOrVibrate == true
                          ? '当前手机处于静音或振动模式，提醒不会播放铃声；如需有声提醒请切换为响铃模式。'
                          : '当前系统通知音量为 0 或已静音，即使处于响铃模式也不会播放提醒铃声；请调高系统通知音量。',
                      style: journal.metadata.copyWith(color: journal.ochre),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: JournalSpacing.md),
          ],
          if (_error != null) ...[
            JournalGroupedCard(
              padding: const EdgeInsets.all(JournalSpacing.lg),
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Semantics(
                      liveRegion: true,
                      child: Text(
                        _error!,
                        style: journal.metadata.copyWith(color: journal.berry),
                      ),
                    ),
                    if (explanation == null) ...[
                      const SizedBox(height: JournalSpacing.md),
                      JournalSecondaryButton(
                        label: '重新查询',
                        expanded: false,
                        onPressed: _loading ? null : () => _load(force: true),
                      ),
                    ],
                  ],
                ),
              ],
            ),
            const SizedBox(height: JournalSpacing.md),
          ],
          if (explanation != null) ...[
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: JournalSpacing.xs,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(explanation.displayName, style: journal.detailTitle),
                  const SizedBox(height: JournalSpacing.xs),
                  Text(
                    '查询时间 ${DateFormat('yyyy-MM-dd HH:mm:ss').format(explanation.checkedAt.toLocal())}',
                    style: journal.metadata,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            if (explanation.categories.isNotEmpty)
              JournalGroupedCard(
                children: [
                  for (final category in explanation.categories)
                    _buildCategoryItem(journal, category),
                ],
              ),
            if (explanation.queryWarnings.isNotEmpty) ...[
              const SizedBox(height: JournalSpacing.md),
              JournalGroupedCard(
                title: '部分证据未读取',
                padding: const EdgeInsets.all(JournalSpacing.lg),
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (final warning in explanation.queryWarnings)
                        Padding(
                          padding: const EdgeInsets.only(
                            bottom: JournalSpacing.xs,
                          ),
                          child: Text(
                            '· $warning',
                            style: journal.metadata.copyWith(
                              color: journal.ochre,
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ],
            const SizedBox(height: 14),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                if (widget.kind == 'assignment')
                  JournalSecondaryButton(
                    expanded: false,
                    height: 42,
                    label: '查看课业详情',
                    onPressed: () async {
                      await context.push(
                        '/assignments/${Uri.encodeComponent(widget.id)}',
                      );
                      if (mounted) await _load(force: true);
                    },
                  ),
                JournalSecondaryButton(
                  expanded: false,
                  height: 42,
                  label: '打开提醒设置',
                  onPressed: () async {
                    await context.push('/reminders');
                    if (mounted) await _load(force: true);
                  },
                ),
                JournalSecondaryButton(
                  expanded: false,
                  height: 42,
                  label: '系统通知设置',
                  onPressed: _openSystemSettings,
                ),
              ],
            ),
            if (needsRecovery) ...[
              const SizedBox(height: 14),
              JournalPrimaryButton(
                label: _retrying ? '正在重试…' : '重试提醒恢复',
                loading: _retrying,
                onPressed: _loading || _retrying ? null : _retryRecovery,
              ),
            ],
          ],
          if (_message != null)
            Padding(
              padding: const EdgeInsets.only(top: 14),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: journal.sage,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    _message!,
                    style: journal.metadata.copyWith(color: journal.ink),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildCategoryItem(
    JournalPalette journal,
    ReminderCategoryExplanation category,
  ) {
    final statusColors = _statusColors(journal, category.status);
    return Padding(
      padding: const EdgeInsets.all(JournalSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  reminderCategoryLabels[category.category] ?? '提醒',
                  style: journal.entryTitle,
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: JournalSpacing.xs,
                ),
                decoration: BoxDecoration(
                  color: statusColors.bg,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  _statusLabel(category.status),
                  style: journal.metaCompact.copyWith(
                    color: statusColors.fg,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ],
          ),
          if (category.nextScheduledAt != null) ...[
            const SizedBox(height: JournalSpacing.sm),
            Text(
              '下一次计划：${DateFormat('M月d日 HH:mm').format(category.nextScheduledAt!.toLocal())}',
              style: journal.time,
            ),
          ],
          if (category.evidenceAt != null) ...[
            const SizedBox(height: JournalSpacing.xs),
            Text(
              '系统排期证据：${DateFormat('M月d日 HH:mm:ss').format(category.evidenceAt!.toLocal())}',
              style: journal.metadata,
            ),
          ],
          if (category.reasonCodes.isNotEmpty) ...[
            const SizedBox(height: JournalSpacing.sm),
            for (final reason in category.reasonCodes)
              Padding(
                padding: const EdgeInsets.only(top: 3),
                child: Text(
                  '· ${reminderReasonLabels[reason] ?? '其他原因'}',
                  style: journal.metadata.copyWith(color: journal.ink),
                ),
              ),
          ],
        ],
      ),
    );
  }
}

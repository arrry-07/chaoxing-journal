import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app/app_version.dart';
import '../app/journal.dart';
import '../app/transient_feedback.dart';
import 'package:journal_core/journal_core.dart';
import '../domain/scope/journal_scope.dart';
import 'agreement_screen.dart';
import 'widgets/journal_buttons.dart';
import 'widgets/journal_expansion_tile.dart';
import 'widgets/journal_grouped_card.dart';
import 'widgets/journal_modal_sheet.dart';

class HelpFeedbackScreen extends StatelessWidget {
  const HelpFeedbackScreen({
    super.key,
    this.sync,
    this.links,
    this.submissionService,
    this.diagnosticsLoader,
  });

  final SyncStatusFeed? sync;
  final ExternalLinkService? links;
  final FeedbackSubmissionService? submissionService;
  final Future<AppLogBundle> Function()? diagnosticsLoader;

  static String get feedbackTemplate =>
      '学习通课业手记 ${AppVersion.display}\n问题：\n复现步骤：\n预期结果：\n实际结果：';
  static const questions = {
    '同步失败怎么办？':
        '先在“我的 → 同步学习通”查看本次读取结果，然后重试。若提示登录失效，请重新登录；若需要安全验证，点击同步详情中的“完成安全验证”，输入图片中的字符后继续。无需安装官方 App 即可使用本应用的账号登录与同步。',
    '为什么没有看到作业？':
        '首页关注课程班级中的正式作业。已完成、已隐藏、不再关注和历史来源的记录，可以在“我的 → 学习记录 → 本地记录”查看。截止时间或提交情况无法确认的作业，会放在首页的待确认分组中。',
    '如何开启截止提醒？':
        '在“我的 → 提醒与通知”选择提前提醒时间，并允许系统通知。系统省电限制可能影响投递；请保留必要权限。本应用不会代交作业。',
    '隐藏的作业怎么恢复？': '进入“我的 → 学习记录 → 已隐藏作业”点击恢复。隐藏只改变本机显示，不会改变学习通中的提交情况。',
    '怎样更新应用？':
        '在“我的 → 检查更新”请求 GitHub Release，发现新版本后可下载并校验安装包，再由系统确认安装。网络不可达或没有可用版本时可稍后重试。升级需要兼容当前包名和签名；请保留原应用数据，不要通过卸载解决安装冲突。',
  };

  @override
  Widget build(BuildContext context) {
    final journal = Journal.of(context);
    return Scaffold(
      backgroundColor: journal.paper,
      appBar: AppBar(
        backgroundColor: journal.paper,
        leading: IconButton(
          tooltip: '返回',
          icon: const Icon(Icons.arrow_back_rounded),
          onPressed: () => Navigator.of(context).maybePop(),
        ),
        title: const Text('帮助中心'),
      ),
      body: ListView(
        padding: JournalLayout.subpagePadding(context),
        children: [
          JournalGroupedCard(
            title: '常见问题',
            children: [
              for (final e in questions.entries)
                JournalGroupTile(
                  title: e.key,
                  onTap: () => _detail(context, e.key, e.value),
                ),
            ],
          ),
          const SizedBox(height: 14),
          JournalGroupedCard(
            children: [
              JournalGroupTile(
                icon: Icons.info_outline_rounded,
                title: '版本说明',
                subtitle: '当前版本 ${AppVersion.display}',
                onTap: () => _detail(
                  context,
                  '版本说明',
                  '支持应用内安全验证、作业截止日历和中文帮助。通过“我的 → 检查更新”访问 GitHub Release，按检查、下载、校验、系统确认安装的流程更新；网络不可达时可重试，安装包需与当前包名和签名兼容。',
                ),
              ),
            ],
          ),
          const SizedBox(height: JournalSpacing.lg),
          JournalPrimaryButton(
            icon: Icons.edit_note_rounded,
            label: '意见反馈',
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => FeedbackScreen(
                  sync: sync ?? JournalScope.maybeReadOf(context)?.sync,
                  links: links,
                  submissionService: submissionService,
                  diagnosticsLoader: diagnosticsLoader,
                ),
              ),
            ),
          ),
          const SizedBox(height: JournalSpacing.md),
          JournalGroupedCard(
            children: [
              for (final kind in AgreementKind.values)
                JournalGroupTile(
                  title: kind.title,
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => AgreementScreen(kind: kind),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  void _detail(BuildContext c, String title, String body) =>
      Navigator.of(c).push(
        MaterialPageRoute<void>(
          builder: (pageContext) {
            final journal = Journal.of(pageContext);
            return Scaffold(
              backgroundColor: journal.paper,
              appBar: AppBar(
                backgroundColor: journal.paper,
                leading: IconButton(
                  tooltip: '返回',
                  icon: const Icon(Icons.arrow_back_rounded),
                  onPressed: () => Navigator.of(pageContext).maybePop(),
                ),
                title: Text(title),
              ),
              body: ListView(
                padding: JournalLayout.subpagePadding(pageContext),
                children: [
                  JournalGroupedCard(
                    padding: const EdgeInsets.all(18),
                    children: [
                      SelectableText(
                        body,
                        style: journal.compactSection.copyWith(
                          color: journal.ink,
                          height: 1.7,
                          fontWeight: FontWeight.w400,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            );
          },
        ),
      );
}

enum _FeedbackStatusKind { info, success, warning, error }

class _FeedbackStatus {
  const _FeedbackStatus(
    this.kind,
    this.title,
    this.message, {
    this.canRetry = false,
  });

  final _FeedbackStatusKind kind;
  final String title;
  final String message;
  final bool canRetry;
}

class FeedbackScreen extends StatefulWidget {
  const FeedbackScreen({
    super.key,
    this.links,
    this.submissionService,
    this.clock,
    this.systemInfo,
    this.sync,
    this.diagnosticsLoader,
  });

  final ExternalLinkService? links;
  final FeedbackSubmissionService? submissionService;
  final DateTime Function()? clock;
  final ({String platform, String osVersion})? systemInfo;
  final SyncStatusFeed? sync;
  final Future<AppLogBundle> Function()? diagnosticsLoader;

  @override
  State<FeedbackScreen> createState() => _FeedbackScreenState();
}

class _FeedbackScreenState extends State<FeedbackScreen> {
  static const _feedbackEmail = '397079535@qq.com';
  static const _problemLimit = 2000;
  static const _stepsLimit = 2000;
  static const _contactLimit = 120;
  static const _sensitiveNotice = '请删除凭据、带签名链接或不可见控制字符后再试';

  final problem = TextEditingController();
  final steps = TextEditingController();
  final contact = TextEditingController();

  FeedbackSubmissionService? _ownedService;
  FeedbackCategory _category = FeedbackCategory.bug;

  // Keeps the last valid draft across temporary invalid edits so returning to
  // the same normalized content reuses the same reportId and submission key.
  FeedbackDraft? _retainedDraft;
  FeedbackDraft? _activeDraft;
  final _unconfirmedDrafts = <FeedbackContent, FeedbackDraft>{};
  final _serverBlockedText = <(String, String, String, String)>{};
  String? _validationMessage;

  bool _includeDiagnostics = true;
  bool _loadingDiagnostics = false;
  AppLogBundle _diagnostics = const AppLogBundle();

  bool _suppressTextListener = false;
  CancelToken? _inFlightToken;
  _FeedbackStatus? _status;
  String? _savedReceiptId;

  bool get _isSubmitting => _inFlightToken != null;
  ExternalLinkService get links => widget.links ?? ExternalLinkService();
  FeedbackSubmissionService get _service =>
      widget.submissionService ?? _ownedService!;

  @override
  void initState() {
    super.initState();
    if (widget.submissionService == null) {
      _ownedService = FeedbackSubmissionService();
    }
    problem.addListener(_onInputChanged);
    steps.addListener(_onInputChanged);
    contact.addListener(_onInputChanged);
    final syncFeed = widget.sync ?? JournalScope.maybeReadOf(context)?.sync;
    if (syncFeed != null || widget.diagnosticsLoader != null) {
      _loadingDiagnostics = true;
      unawaited(_loadDiagnostics(syncFeed));
    }
  }

  Future<void> _loadDiagnostics([SyncStatusFeed? initialSync]) async {
    var bundle = const AppLogBundle();
    try {
      final load = widget.diagnosticsLoader;
      final syncFeed =
          initialSync ??
          widget.sync ??
          (mounted ? JournalScope.maybeReadOf(context)?.sync : null);
      bundle = load == null
          ? await AppLogRecorder.foreground.exportRecentBundle(
              syncDiagnosticsJson: syncFeed?.syncReport.attemptedAt == null
                  ? null
                  : syncFeed!.exportSanitizedSyncDiagnostics(),
              now: widget.clock?.call(),
            )
          : await load();
      if (bundle.text.length > AppLogRecorder.maxBundleChars ||
          PrivacyRedactor.hasSensitiveText(bundle.text, forDiagnostics: true)) {
        bundle = const AppLogBundle();
      }
    } catch (_) {
      // Feedback remains available when local diagnostics cannot be loaded.
    }
    if (!mounted) return;
    setState(() {
      _loadingDiagnostics = false;
      _diagnostics = bundle;
    });
    if (_includeDiagnostics) _syncDraftFromInputs();
  }

  @override
  void didUpdateWidget(covariant FeedbackScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.submissionService != oldWidget.submissionService) {
      if (widget.submissionService == null) {
        _ownedService ??= FeedbackSubmissionService();
      } else {
        _ownedService?.dispose();
        _ownedService = null;
      }
    }
    if (widget.systemInfo != oldWidget.systemInfo) {
      _syncDraftFromInputs();
    }
  }

  @override
  void dispose() {
    final pending = _inFlightToken;
    _inFlightToken = null;
    if (pending != null && !pending.isCancelled) {
      pending.cancel('feedback screen disposed');
    }
    _ownedService?.dispose();
    problem.dispose();
    steps.dispose();
    contact.dispose();
    super.dispose();
  }

  String _resolvedPlatform() {
    final injected = widget.systemInfo?.platform;
    if (injected != null) return injected;
    return switch (Platform.operatingSystem) {
      'android' ||
      'ios' ||
      'windows' ||
      'macos' ||
      'linux' => Platform.operatingSystem,
      _ => 'unknown',
    };
  }

  String _resolvedOsVersion() =>
      widget.systemInfo?.osVersion ?? Platform.operatingSystemVersion;

  FeedbackContent _buildContent({String? problemOverride}) => FeedbackContent(
    category: _category,
    problem: problemOverride ?? problem.text,
    steps: steps.text,
    contact: contact.text,
    diagnostics: _includeDiagnostics ? _diagnostics.text : '',
    platform: _resolvedPlatform(),
    osVersion: _resolvedOsVersion(),
  );

  (String, String, String, String) _feedbackText(FeedbackContent content) =>
      (content.problem, content.steps, content.contact, content.osVersion);

  void _onInputChanged() {
    if (_suppressTextListener) return;
    _syncDraftFromInputs();
  }

  void _onCategorySelected(FeedbackCategory category) {
    if (_isSubmitting || _category == category) return;
    _category = category;
    _syncDraftFromInputs();
  }

  void _syncDraftFromInputs() {
    final previousRetained = _retainedDraft;
    FeedbackDraft? nextActive;
    FeedbackDraft? nextRetained = previousRetained;
    String? nextValidation;

    final hasAnyText =
        problem.text.isNotEmpty ||
        steps.text.isNotEmpty ||
        contact.text.isNotEmpty;

    if (hasAnyText) {
      try {
        final content = _buildContent();
        if (_serverBlockedText.contains(_feedbackText(content))) {
          nextActive = null;
          nextValidation = _sensitiveNotice;
        } else if (_unconfirmedDrafts[content] case final pending?) {
          nextActive = pending;
          nextRetained = pending;
        } else if (previousRetained != null &&
            previousRetained.content == content) {
          nextActive = previousRetained;
        } else {
          final created = FeedbackDraft.create(
            content,
            now: widget.clock?.call(),
          );
          nextActive = created;
          nextRetained = created;
        }
      } on FeedbackValidationException catch (e) {
        nextActive = null;
        if (e.message != '请先描述遇到的问题') {
          nextValidation = e.message;
        } else if (steps.text.isNotEmpty || contact.text.isNotEmpty) {
          try {
            _buildContent(problemOverride: '占位检查');
          } on FeedbackValidationException catch (nested) {
            nextValidation = nested.message;
          }
        }
      }
    }

    final switchedDraft =
        nextActive != null &&
        previousRetained != null &&
        !identical(nextActive, previousRetained);

    setState(() {
      _activeDraft = nextActive;
      _retainedDraft = nextRetained;
      _validationMessage = nextValidation;
      if (switchedDraft ||
          (nextActive == null && _status?.kind == _FeedbackStatusKind.info)) {
        _status = null;
      }
    });
  }

  FeedbackDraft? _requireSafeDraftForAction() {
    if (_includeDiagnostics && _loadingDiagnostics) {
      showJournalMessage(context, '正在读取本机诊断，请稍候或关闭诊断附件');
      return null;
    }
    try {
      final content = _buildContent();
      if (_serverBlockedText.contains(_feedbackText(content))) {
        showJournalMessage(context, _sensitiveNotice);
        return null;
      }
    } on FeedbackValidationException catch (e) {
      showJournalMessage(context, e.message);
      return null;
    }
    if (_activeDraft != null) return _activeDraft;
    _syncDraftFromInputs();
    if (_activeDraft != null) return _activeDraft;
    showJournalMessage(context, _validationMessage ?? _sensitiveNotice);
    return null;
  }

  Future<void> copy() async {
    if (_isSubmitting) return;
    final draft = _requireSafeDraftForAction();
    if (draft == null) return;
    await Clipboard.setData(
      ClipboardData(
        text: FeedbackReportFormatter.plainText(
          draft,
          appVersionDisplay: AppVersion.display,
        ),
      ),
    );
    if (mounted) {
      showJournalMessage(context, '反馈内容已复制，请粘贴发送（尚未自动发送）');
    }
  }

  Future<void> copyEmail() async {
    await Clipboard.setData(const ClipboardData(text: _feedbackEmail));
    if (mounted) {
      showJournalMessage(context, '收件邮箱已复制');
    }
  }

  Future<void> _copySavedReceipt() async {
    final receipt = _savedReceiptId;
    if (receipt == null || receipt.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: receipt));
    if (mounted) {
      showJournalMessage(context, '回执号已复制：$receipt');
    }
  }

  Future<void> composeEmail() async {
    if (_isSubmitting) return;
    final draft = _requireSafeDraftForAction();
    if (draft == null) return;
    final opened = await links.composeFeedbackEmail(
      FeedbackReportFormatter.emailSubject(AppVersion.display),
      FeedbackReportFormatter.plainText(
        draft,
        appVersionDisplay: AppVersion.display,
      ),
    );
    if (!mounted) return;
    if (opened) {
      showJournalMessage(context, '已打开邮件草稿，请在邮箱中确认发送');
      return;
    }
    await showJournalModalSheet<void>(
      context: context,
      backgroundColor: Journal.of(context).sheetElevated,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: JournalRadii.xlRadius),
      ),
      builder: (sheetContext) {
        final journal = Journal.of(sheetContext);
        return SafeArea(
          top: false,
          child: Padding(
            padding: EdgeInsets.only(
              bottom: MediaQuery.viewInsetsOf(sheetContext).bottom,
            ),
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(
                JournalSpacing.xl,
                JournalSpacing.md,
                JournalSpacing.xl,
                JournalSpacing.xxl,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Center(
                    child: Container(
                      width: 36,
                      height: 4,
                      decoration: BoxDecoration(
                        color: journal.divider,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  const SizedBox(height: JournalSpacing.lg),
                  Text('未能打开邮件草稿', style: journal.section),
                  const SizedBox(height: JournalSpacing.sm),
                  Text(
                    '没有可用的邮件客户端，或系统未接受打开请求。当前填写内容已保留。',
                    style: journal.metadata,
                  ),
                  const SizedBox(height: JournalSpacing.md),
                  SelectableText(
                    _feedbackEmail,
                    style: journal.metadata.copyWith(color: journal.ink),
                  ),
                  const SizedBox(height: JournalSpacing.lg),
                  JournalPrimaryButton(
                    label: '复制反馈内容',
                    onPressed: () {
                      Navigator.pop(sheetContext);
                      copy();
                    },
                  ),
                  const SizedBox(height: 6),
                  TextButton(
                    onPressed: () async {
                      await Clipboard.setData(
                        const ClipboardData(text: _feedbackEmail),
                      );
                      if (sheetContext.mounted) Navigator.pop(sheetContext);
                      if (mounted) {
                        showJournalMessage(context, '收件地址已复制');
                      }
                    },
                    child: const Text('复制收件地址'),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Future<void> _showFullPreviewSheet(FeedbackDraft draft) async {
    final fullText = FeedbackReportFormatter.plainText(
      draft,
      appVersionDisplay: AppVersion.display,
    );
    await showJournalModalSheet<void>(
      context: context,
      backgroundColor: Journal.of(context).sheetElevated,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: JournalRadii.xlRadius),
      ),
      builder: (sheetContext) {
        final journal = Journal.of(sheetContext);
        return SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              JournalSpacing.xl,
              JournalSpacing.md,
              JournalSpacing.xl,
              JournalSpacing.xl,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(
                  child: Container(
                    width: 36,
                    height: 4,
                    decoration: BoxDecoration(
                      color: journal.divider,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                Text('待发送完整预览', style: journal.section),
                const SizedBox(height: JournalSpacing.xs),
                Text('直发、复制与系统邮件共用此正文', style: journal.metadata),
                const SizedBox(height: JournalSpacing.md),
                Flexible(
                  child: SingleChildScrollView(
                    child: Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(JournalSpacing.md),
                      decoration: BoxDecoration(
                        color: journal.parchment,
                        borderRadius: JournalRadius.smBorder,
                      ),
                      child: SelectableText(
                        fullText,
                        style: journal.metadata.copyWith(
                          color: journal.ink,
                          height: 1.5,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                JournalPrimaryButton(
                  icon: Icons.copy_rounded,
                  label: '复制完整内容',
                  onPressed: () {
                    Navigator.pop(sheetContext);
                    unawaited(copy());
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _openGitHubIssues() async {
    final ok = await links.openUrl('${AppUpdateService.repositoryUrl}/issues');
    if (!ok && mounted) {
      showJournalMessage(context, '无法打开反馈页面，请先复制保存');
    }
  }

  Future<void> _submit() async {
    if (_isSubmitting) return;
    if (!_service.isConfigured) {
      final hint = _activeDraft != null
          ? '草稿已保留，可复制反馈内容或改用系统邮件、GitHub。'
          : '填写问题后可复制反馈内容，或改用系统邮件、GitHub。';
      setState(() {
        _status = _FeedbackStatus(
          _FeedbackStatusKind.warning,
          '当前安装包未启用直发',
          hint,
        );
      });
      showJournalMessage(context, hint);
      return;
    }

    final draft = _requireSafeDraftForAction();
    if (draft == null) return;

    final token = CancelToken();
    setState(() {
      _inFlightToken = token;
      _status = _FeedbackStatus(
        _FeedbackStatusKind.info,
        '正在发送反馈',
        '正在提交回执 ${draft.reportId}，表单已暂时锁定。',
      );
    });

    try {
      final result = await _service.submit(draft, cancelToken: token);
      if (!mounted ||
          !identical(_inFlightToken, token) ||
          !identical(_activeDraft, draft)) {
        return;
      }
      _applySubmissionResult(draft, result);
    } catch (_) {
      if (!mounted ||
          !identical(_inFlightToken, token) ||
          !identical(_activeDraft, draft)) {
        return;
      }
      const message = '提交过程异常，内容与回执已保留，可重试或改用备用方式。';
      setState(() {
        _unconfirmedDrafts[draft.content] = draft;
        _status = const _FeedbackStatus(
          _FeedbackStatusKind.error,
          '发送失败',
          message,
          canRetry: true,
        );
      });
      showJournalMessage(context, message);
    } finally {
      if (identical(_inFlightToken, token)) {
        if (mounted) {
          setState(() => _inFlightToken = null);
        } else {
          _inFlightToken = null;
        }
      }
    }
  }

  void _applySubmissionResult(
    FeedbackDraft draft,
    FeedbackSubmissionResult result,
  ) {
    if (result == FeedbackSubmissionResult.received) {
      _suppressTextListener = true;
      try {
        problem.clear();
        steps.clear();
        contact.clear();
      } finally {
        _suppressTextListener = false;
      }
      setState(() {
        _unconfirmedDrafts.remove(draft.content);
        _category = FeedbackCategory.bug;
        _activeDraft = null;
        _retainedDraft = null;
        _validationMessage = null;
        _savedReceiptId = draft.reportId;
        _status = _FeedbackStatus(
          _FeedbackStatusKind.success,
          '反馈已入库',
          '回执号 ${draft.reportId} 已保存；后台通知会在入库后异步发送，不影响记录查看。',
        );
      });
      showJournalMessage(context, '反馈已入库，回执号 ${draft.reportId}');
      return;
    }

    if (result == FeedbackSubmissionResult.reportIdConflict) {
      final nextDraft = FeedbackDraft.create(
        draft.content,
        now: widget.clock?.call(),
      );
      final message =
          '回执 ${draft.reportId} 发生碰撞，已更新预览为新回执 ${nextDraft.reportId}（若已复制旧回执请以新回执为准），请确认后重新发送。';
      setState(() {
        _unconfirmedDrafts.remove(draft.content);
        _activeDraft = nextDraft;
        _retainedDraft = nextDraft;
        _status = _FeedbackStatus(
          _FeedbackStatusKind.warning,
          '已生成新回执等待确认',
          message,
        );
      });
      showJournalMessage(context, '已生成新回执 ${nextDraft.reportId}，请确认后重发');
      return;
    }

    if (result == FeedbackSubmissionResult.sensitiveContent) {
      _serverBlockedText.add(_feedbackText(draft.content));
      setState(() {
        _activeDraft = null;
        _validationMessage = _sensitiveNotice;
        _status = const _FeedbackStatus(
          _FeedbackStatusKind.error,
          '内容命中敏感信息',
          '服务端已拦截当前原稿，已阻止复制与邮件导出；请修改内容后再试，收件邮箱和 GitHub 仍可用。',
        );
      });
      showJournalMessage(context, _sensitiveNotice);
      return;
    }

    final status = switch (result) {
      FeedbackSubmissionResult.rateLimited => _FeedbackStatus(
        _FeedbackStatusKind.warning,
        '提交过于频繁',
        '原内容与回执 ${draft.reportId} 已保留，请稍后重试或改用复制、系统邮件、GitHub。',
        canRetry: true,
      ),
      FeedbackSubmissionResult.unavailable => _FeedbackStatus(
        _FeedbackStatusKind.warning,
        '反馈通道暂无法访问',
        '草稿和回执 ${draft.reportId} 已保留，可改用复制、系统邮件或 GitHub。',
      ),
      FeedbackSubmissionResult.maintenance => _FeedbackStatus(
        _FeedbackStatusKind.warning,
        '反馈通道临时维护中',
        '草稿和回执 ${draft.reportId} 已保留，请稍后重试，或改用复制、系统邮件或 GitHub。',
        canRetry: true,
      ),
      FeedbackSubmissionResult.unconfirmed => _FeedbackStatus(
        _FeedbackStatusKind.warning,
        '暂未确认是否收到',
        '草稿和回执 ${draft.reportId} 已保留。重试会沿用同一回执，避免重复入库。',
        canRetry: true,
      ),
      FeedbackSubmissionResult.rejected => _FeedbackStatus(
        _FeedbackStatusKind.error,
        '未能完成提交',
        '服务端未接收本次提交，原内容与回执 ${draft.reportId} 已保留，可修改后重试或用备用渠道。',
      ),
      FeedbackSubmissionResult.cancelled => _FeedbackStatus(
        _FeedbackStatusKind.warning,
        '已取消发送',
        '若请求已发出仍可能已入库；原内容与回执 ${draft.reportId} 已保留。',
        canRetry: true,
      ),
      FeedbackSubmissionResult.connectionFailed => _FeedbackStatus(
        _FeedbackStatusKind.error,
        '网络连接失败',
        '草稿和回执 ${draft.reportId} 已保留。恢复网络后可重试，或先复制反馈、改用邮件。',
        canRetry: true,
      ),
      FeedbackSubmissionResult.received ||
      FeedbackSubmissionResult.reportIdConflict ||
      FeedbackSubmissionResult.sensitiveContent => throw StateError(
        'Handled above',
      ),
    };
    setState(() {
      if (result == FeedbackSubmissionResult.unconfirmed ||
          result == FeedbackSubmissionResult.connectionFailed ||
          result == FeedbackSubmissionResult.cancelled) {
        _unconfirmedDrafts[draft.content] = draft;
      }
      _status = status;
    });
    showJournalMessage(context, status.title);
  }

  @override
  Widget build(BuildContext context) {
    final journal = Journal.of(context);
    final configured = _service.isConfigured;
    final submitLabel = switch ((_isSubmitting, configured)) {
      (true, _) => '正在发送…',
      (_, false) => '当前安装包未启用直发',
      _ when _activeDraft != null && _status?.canRetry == true => '重试直发反馈',
      _ => '确认并直发反馈',
    };
    final problemCount = FeedbackContent.codePointCount(problem.text);
    final stepsCount = FeedbackContent.codePointCount(steps.text);
    final contactCount = FeedbackContent.codePointCount(contact.text);
    final size = MediaQuery.sizeOf(context);
    final wideLayout = size.width >= 520 && !JournalLayout.isLargeText(context);
    final compactViewport = size.height < 700;
    final fieldFillColor = journal.isDark
        ? Color.lerp(journal.paper, journal.sheet, 0.45)
        : null;

    return Scaffold(
      backgroundColor: journal.paper,
      appBar: AppBar(
        backgroundColor: journal.paper,
        leading: IconButton(
          tooltip: '返回',
          icon: const Icon(Icons.arrow_back_rounded),
          onPressed: () => Navigator.of(context).maybePop(),
        ),
        title: const Text('意见反馈'),
      ),
      body: SingleChildScrollView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: JournalLayout.subpagePadding(context, top: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_savedReceiptId != null) ...[
              _ReceiptCard(
                receiptId: _savedReceiptId!,
                status: _status?.kind == _FeedbackStatusKind.success
                    ? _status
                    : null,
                onCopyReceipt: _copySavedReceipt,
              ),
              const SizedBox(height: 10),
            ],
            if (_status != null &&
                _status!.kind != _FeedbackStatusKind.success) ...[
              _FeedbackNoticeCard(status: _status!),
              const SizedBox(height: 10),
            ],
            JournalGroupedCard(
              padding: const EdgeInsets.all(JournalSpacing.lg),
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text('反馈类型', style: journal.dayHeading),
                    const SizedBox(height: JournalSpacing.sm),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final cat in FeedbackCategory.values)
                          ChoiceChip(
                            label: Text(cat.label),
                            selected: _category == cat,
                            onSelected: _isSubmitting
                                ? null
                                : (_) => _onCategorySelected(cat),
                          ),
                      ],
                    ),
                    const SizedBox(height: JournalSpacing.md),
                    TextField(
                      controller: problem,
                      enabled: !_isSubmitting,
                      minLines: compactViewport ? 1 : 3,
                      maxLines: 8,
                      decoration: InputDecoration(
                        labelText: '遇到了什么问题？',
                        alignLabelWithHint: true,
                        isDense: true,
                        fillColor: fieldFillColor,
                        counter: _CounterTag(problemCount, _problemLimit),
                        contentPadding: EdgeInsets.symmetric(
                          horizontal: JournalSpacing.md,
                          vertical: compactViewport ? 8 : 10,
                        ),
                      ),
                    ),
                    const SizedBox(height: JournalSpacing.md),
                    TextField(
                      controller: steps,
                      enabled: !_isSubmitting,
                      minLines: compactViewport ? 1 : 2,
                      maxLines: 6,
                      decoration: InputDecoration(
                        labelText: '怎样出现的？（选填）',
                        alignLabelWithHint: true,
                        isDense: true,
                        fillColor: fieldFillColor,
                        counter: _CounterTag(stepsCount, _stepsLimit),
                        contentPadding: EdgeInsets.symmetric(
                          horizontal: JournalSpacing.md,
                          vertical: compactViewport ? 8 : 10,
                        ),
                      ),
                    ),
                    const SizedBox(height: JournalSpacing.md),
                    TextField(
                      controller: contact,
                      enabled: !_isSubmitting,
                      minLines: 1,
                      maxLines: 2,
                      decoration: InputDecoration(
                        labelText: '联系方式（选填）',
                        hintText: '仅用于维护者回访（随反馈进飞书群）',
                        alignLabelWithHint: true,
                        isDense: true,
                        fillColor: fieldFillColor,
                        counter: _CounterTag(contactCount, _contactLimit),
                        contentPadding: EdgeInsets.symmetric(
                          horizontal: JournalSpacing.md,
                          vertical: compactViewport ? 8 : 10,
                        ),
                      ),
                    ),
                    if (_validationMessage != null) ...[
                      const SizedBox(height: 10),
                      Divider(
                        height: 0.6,
                        thickness: 0.6,
                        color: journal.divider,
                      ),
                      const SizedBox(height: 10),
                      Semantics(
                        liveRegion: true,
                        child: Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: journal.berryBg,
                            borderRadius: JournalRadius.smBorder,
                          ),
                          child: Row(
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
                                  _validationMessage!,
                                  style: journal.metadata.copyWith(
                                    color: journal.berry,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ],
            ),
            const SizedBox(height: JournalSpacing.sm),
            JournalGroupedCard(
              children: [
                SwitchListTile(
                  key: const ValueKey('feedback-include-diagnostics'),
                  contentPadding: journalSwitchTilePadding,
                  title: Text('附带本机脱敏运行日志与同步诊断', style: journal.entryTitle),
                  subtitle: Text(
                    '包含近 24 小时的脱敏告警、报错和同步摘要。直发后维护者可在飞书群查看。提交前可预览，关闭后不附带。',
                    style: journal.metadata,
                  ),
                  value: _includeDiagnostics,
                  onChanged: _isSubmitting
                      ? null
                      : (value) {
                          _includeDiagnostics = value;
                          _syncDraftFromInputs();
                        },
                ),
                if (_includeDiagnostics)
                  JournalExpansionTile(
                    title: Text(
                      '查看本次将附带的诊断信息（约 ${_diagnostics.logCount} 条日志 · '
                      '${(_diagnostics.byteLength / 1024).toStringAsFixed(1)} KB）',
                      style: journal.metadata.copyWith(color: journal.ink),
                    ),
                    childrenPadding: const EdgeInsets.fromLTRB(
                      JournalSpacing.lg,
                      JournalSpacing.xs,
                      JournalSpacing.lg,
                      JournalSpacing.md,
                    ),
                    children: [
                      SelectableText(
                        _loadingDiagnostics
                            ? '正在读取本机诊断…'
                            : _diagnostics.text.isEmpty
                            ? '本次没有可附带的诊断信息'
                            : _diagnostics.text,
                        style: journal.metadata.copyWith(color: journal.ink),
                      ),
                    ],
                  ),
              ],
            ),
            const SizedBox(height: JournalSpacing.sm),
            JournalGroupedCard(
              padding: const EdgeInsets.all(14),
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('待发送完整预览', style: journal.entryTitle),
                              Text(
                                '直发·复制·邮件共用',
                                style: journal.metadata.copyWith(
                                  color: journal.subtle,
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (_activeDraft case final draft?)
                          TextButton(
                            key: const ValueKey('feedback-open-full-preview'),
                            onPressed: () => _showFullPreviewSheet(draft),
                            child: const Text('展开全文'),
                          ),
                      ],
                    ),
                    const SizedBox(height: JournalSpacing.sm),
                    Divider(
                      height: 0.6,
                      thickness: 0.6,
                      color: journal.divider,
                    ),
                    const SizedBox(height: JournalSpacing.sm),
                    Container(
                      key: const ValueKey('feedback-preview'),
                      width: double.infinity,
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: journal.parchment,
                        borderRadius: JournalRadius.smBorder,
                      ),
                      child: _activeDraft == null
                          ? Text(
                              _validationMessage != null
                                  ? '未通过校验：$_validationMessage'
                                  : '填写问题后生成含回执与系统信息的预览；请勿含姓名、学号、密码、课程/作业名或个人链接。',
                              style: journal.metadata.copyWith(
                                color: _validationMessage != null
                                    ? journal.berry
                                    : journal.muted,
                              ),
                            )
                          : SelectableText(
                              FeedbackReportFormatter.plainText(
                                _activeDraft!,
                                appVersionDisplay: AppVersion.display,
                              ),
                              maxLines: compactViewport ? 4 : 8,
                              style: journal.metadata.copyWith(
                                color: journal.ink,
                                height: 1.45,
                              ),
                            ),
                    ),
                    if (_activeDraft != null) ...[
                      const SizedBox(height: 6),
                      Text(
                        '直发附带随机防重复提交键。联系方式用于回访，会随反馈进入维护者飞书群。',
                        style: journal.metadata.copyWith(color: journal.subtle),
                      ),
                    ],
                  ],
                ),
              ],
            ),
            const SizedBox(height: JournalSpacing.sm),
            JournalPrimaryButton(
              buttonKey: const ValueKey('feedback-submit'),
              height: compactViewport ? 44 : 48,
              icon: Icons.send_rounded,
              label: submitLabel,
              loading: _isSubmitting,
              backgroundColor: configured ? null : journal.parchment,
              foregroundColor: configured ? null : journal.ink,
              onPressed: _isSubmitting ? null : _submit,
            ),
            const SizedBox(height: JournalSpacing.sm),
            if (wideLayout)
              Row(
                children: [
                  Expanded(
                    child: JournalSecondaryButton(
                      buttonKey: const ValueKey('feedback-copy-content'),
                      height: compactViewport ? 44 : 46,
                      icon: Icons.copy_rounded,
                      label: '一键复制反馈内容',
                      onPressed: _isSubmitting ? null : copy,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: JournalSecondaryButton(
                      buttonKey: const ValueKey('feedback-copy-email'),
                      height: compactViewport ? 44 : 46,
                      icon: Icons.alternate_email_rounded,
                      label: '一键复制收件邮箱（$_feedbackEmail）',
                      onPressed: copyEmail,
                    ),
                  ),
                ],
              )
            else ...[
              JournalSecondaryButton(
                buttonKey: const ValueKey('feedback-copy-content'),
                icon: Icons.copy_rounded,
                label: '一键复制反馈内容',
                onPressed: _isSubmitting ? null : copy,
              ),
              const SizedBox(height: 10),
              JournalSecondaryButton(
                buttonKey: const ValueKey('feedback-copy-email'),
                icon: Icons.alternate_email_rounded,
                label: '一键复制收件邮箱（$_feedbackEmail）',
                onPressed: copyEmail,
              ),
            ],
            const SizedBox(height: JournalSpacing.md),
            JournalGroupedCard(
              dividerIndent: 16,
              children: [
                JournalExpansionTile(
                  key: const ValueKey('feedback-fallback-channels'),
                  initiallyExpanded: !configured,
                  tilePadding: const EdgeInsets.symmetric(
                    horizontal: JournalSpacing.lg,
                  ),
                  title: Text(
                    '备用反馈渠道（系统邮件 / GitHub）',
                    style: journal.entryTitle,
                  ),
                  subtitle: Text(
                    '无法直发时可改用系统邮件或 GitHub Issues',
                    style: journal.metadata,
                  ),
                  children: [
                    JournalGroupTile(
                      icon: Icons.mail_outline_rounded,
                      title: '尝试用系统邮件发送',
                      subtitle: _isSubmitting
                          ? '正在提交直发请求，请稍候'
                          : '打开本机邮件客户端草稿，不会自动发送',
                      onTap: _isSubmitting ? null : composeEmail,
                    ),
                    JournalGroupTile(
                      icon: Icons.open_in_new_rounded,
                      title: '打开 GitHub 反馈页面',
                      onTap: _openGitHubIssues,
                    ),
                  ],
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _CounterTag extends StatelessWidget {
  const _CounterTag(this.count, this.limit);

  final int count;
  final int limit;

  @override
  Widget build(BuildContext context) {
    final journal = Journal.of(context);
    final over = count > limit;
    return Text(
      '$count/$limit',
      style: journal.microBadge.copyWith(
        color: over ? journal.berry : journal.subtle,
        fontWeight: over ? FontWeight.w600 : FontWeight.w400,
      ),
    );
  }
}

class _ReceiptCard extends StatelessWidget {
  const _ReceiptCard({
    required this.receiptId,
    required this.onCopyReceipt,
    this.status,
  });

  final String receiptId;
  final _FeedbackStatus? status;
  final VoidCallback onCopyReceipt;

  @override
  Widget build(BuildContext context) {
    final journal = Journal.of(context);
    return JournalGroupedCard(
      emphasized: true,
      padding: const EdgeInsets.all(14),
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  Icons.check_circle_outline_rounded,
                  size: 20,
                  color: journal.todoGreen,
                ),
                const SizedBox(width: JournalSpacing.sm),
                Expanded(
                  child: Text(
                    status?.title ?? '已保存最近回执号',
                    style: journal.entryTitle.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            SelectableText(
              receiptId,
              style: journal.entryTitle.copyWith(
                fontWeight: FontWeight.w600,
                color: journal.ink,
              ),
            ),
            if (status != null) ...[
              const SizedBox(height: JournalSpacing.xs),
              Text(status!.message, style: journal.metadata),
            ],
            const SizedBox(height: 10),
            JournalSecondaryButton(
              buttonKey: const ValueKey('feedback-copy-receipt'),
              icon: Icons.copy_rounded,
              label: '复制回执号',
              onPressed: onCopyReceipt,
            ),
          ],
        ),
      ],
    );
  }
}

class _FeedbackNoticeCard extends StatelessWidget {
  const _FeedbackNoticeCard({required this.status});

  final _FeedbackStatus status;

  @override
  Widget build(BuildContext context) {
    final journal = Journal.of(context);
    final (bg, fg, icon) = switch (status.kind) {
      _FeedbackStatusKind.success => (
        journal.todoGreenBg,
        journal.todoGreen,
        Icons.check_circle_outline_rounded,
      ),
      _FeedbackStatusKind.warning => (
        journal.examOrangeBg,
        journal.examOrange,
        Icons.info_outline_rounded,
      ),
      _FeedbackStatusKind.error => (
        journal.berryBg,
        journal.berry,
        Icons.error_outline_rounded,
      ),
      _FeedbackStatusKind.info => (
        journal.sage,
        journal.accent,
        Icons.sync_rounded,
      ),
    };

    return Semantics(
      liveRegion: true,
      child: JournalGroupedCard(
        backgroundColor: bg,
        padding: const EdgeInsets.all(JournalSpacing.md),
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(icon, size: 19, color: fg),
                  const SizedBox(width: JournalSpacing.sm),
                  Expanded(
                    child: Text(
                      status.title,
                      style: journal.compactSection.copyWith(color: fg),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: JournalSpacing.xs),
              Text(
                status.message,
                style: journal.metadata.copyWith(color: journal.ink),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

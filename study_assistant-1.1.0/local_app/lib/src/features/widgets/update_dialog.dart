import 'package:flutter/material.dart';
import '../../app/app_version.dart';
import '../../app/journal.dart';
import '../../app/transient_feedback.dart';
import '../../domain/scope/journal_scope.dart';
import 'journal_buttons.dart';
import 'journal_expansion_tile.dart';
import 'journal_grouped_card.dart';
import 'readable_update_notes.dart';

Future<void> showUpdateDialog(
  BuildContext context,
  AppUpdateController task, {
  bool refreshOnOpen = true,
}) async {
  if (task.dialogIsOpen) return;
  task.dialogIsOpen = true;
  task.hasShownDialog = true;
  try {
    await showDialog<void>(
      context: context,
      builder: (_) =>
          UpdateDialog(controller: task, refreshOnOpen: refreshOnOpen),
    );
  } finally {
    task.dialogIsOpen = false;
  }
}

class UpdateDialog extends StatefulWidget {
  const UpdateDialog({
    super.key,
    this.controller,
    this.service,
    this.links,
    this.ignoredVersionStore,
    this.refreshOnOpen = false,
  });
  final AppUpdateController? controller;
  final AppUpdateService? service;
  final ExternalLinkService? links;
  final IgnoredUpdateVersionStore? ignoredVersionStore;
  final bool refreshOnOpen;
  @override
  State<UpdateDialog> createState() => _UpdateDialogState();
}

class _UpdateDialogState extends State<UpdateDialog> {
  late final AppUpdateController task;
  final ScrollController _notesScrollController = ScrollController();
  bool _savingIgnore = false;

  Future<void> ignoreVersion() async {
    setState(() => _savingIgnore = true);
    final saved = await task.ignoreCurrentVersion();
    if (!mounted) return;
    if (saved && ModalRoute.of(context)?.isCurrent == true) {
      Navigator.pop(context);
    } else {
      setState(() => _savingIgnore = false);
    }
  }

  @override
  void initState() {
    super.initState();
    task =
        widget.controller ??
        AppUpdateController(
          service: widget.service,
          links: widget.links,
          ignoredVersionStore:
              widget.ignoredVersionStore ??
              JournalScope.maybeReadOf(context)?.display ??
              InMemoryIgnoredUpdateVersionStore(),
        );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted &&
          (widget.refreshOnOpen ||
              task.phase == UpdatePhase.idle ||
              task.phase == UpdatePhase.checked ||
              task.phase == UpdatePhase.checking)) {
        task.check();
      }
    });
  }

  @override
  void dispose() {
    _notesScrollController.dispose();
    if (widget.controller == null) task.dispose();
    super.dispose();
  }

  Future<void> downloadAndInstall() async {
    await task.download();
    // A background download must never open the installer over another screen/app.
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    if (mounted &&
        ModalRoute.of(context)?.isCurrent == true &&
        task.phase == UpdatePhase.ready &&
        (lifecycle == null || lifecycle == AppLifecycleState.resumed)) {
      await task.install();
    }
  }

  Future<void> openRelease() async {
    try {
      final opened = await task.links.openUrl(
        task.update?.releaseUrl ?? '${AppUpdateService.releasesUrl}/latest',
      );
      if (!opened) throw StateError('browser unavailable');
    } catch (_) {
      if (mounted) {
        showJournalMessage(context, '无法打开浏览器，请稍后重试');
      }
    }
  }

  Widget actions(BuildContext context) {
    void close() => Navigator.pop(context);
    final phase = task.phase;
    final ready = task.downloadedPath != null;
    String? primary;
    VoidCallback? action;
    final secondary = <Widget>[];
    if (task.downloading) {
      primary = phase == UpdatePhase.verifying ? '收起，继续使用' : '后台下载';
      action = close;
      if (phase == UpdatePhase.downloading) {
        secondary.add(
          TextButton(onPressed: task.cancelDownload, child: const Text('取消下载')),
        );
      }
    } else if (task.busy) {
      secondary.add(TextButton(onPressed: close, child: const Text('关闭')));
    } else if (task.update != null) {
      primary = ready
          ? '安装更新'
          : (phase == UpdatePhase.failed || phase == UpdatePhase.cancelled)
          ? '重新下载'
          : '下载并安装';
      action = ready ? task.install : downloadAndInstall;
      secondary.add(
        TextButton(
          onPressed: close,
          child: Text(
            ready
                ? '稍后安装'
                : phase == UpdatePhase.available
                ? '稍后更新'
                : '稍后再说',
          ),
        ),
      );
      if (!ready && phase == UpdatePhase.available) {
        secondary.add(
          TextButton(
            onPressed: _savingIgnore ? null : ignoreVersion,
            child: Text(_savingIgnore ? '正在保存…' : '忽略此版本'),
          ),
        );
      }
    } else {
      if (phase == UpdatePhase.failed || phase == UpdatePhase.checked) {
        primary = '重新检查';
        action = task.check;
      }
      secondary.add(TextButton(onPressed: close, child: const Text('关闭')));
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (primary != null)
          JournalPrimaryButton(label: primary, onPressed: action),
        if (secondary.isNotEmpty) ...[
          const SizedBox(height: JournalSpacing.sm),
          LayoutBuilder(
            builder: (context, c) {
              if (c.maxWidth < 260 ||
                  MediaQuery.textScalerOf(context).scale(14) > 21) {
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: secondary,
                );
              }
              return Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  for (final button in secondary) Flexible(child: button),
                ],
              );
            },
          ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: task,
    builder: (context, _) {
      final update = task.update;
      final notes = update == null || task.downloading
          ? const <UpdateNote>[]
          : parseReadableUpdateNotes(update.releaseNotes);
      final phase = task.phase;
      final checkCancelled = task.result?.status == UpdateCheckStatus.cancelled;
      final checkFailed =
          phase == UpdatePhase.checked &&
          task.result?.status != UpdateCheckStatus.upToDate &&
          !checkCancelled;
      final title = switch (phase) {
        UpdatePhase.idle || UpdatePhase.checking => '正在检查更新',
        UpdatePhase.checked =>
          checkCancelled
              ? '检查已取消'
              : checkFailed
              ? '检查更新失败'
              : '已是最新版本',
        UpdatePhase.downloading => '正在下载更新',
        UpdatePhase.verifying => '正在校验更新',
        UpdatePhase.ready => '更新已就绪',
        UpdatePhase.installing => '准备安装更新',
        UpdatePhase.failed =>
          update == null
              ? '检查更新失败'
              : task.verificationFailed
              ? '安装包校验失败'
              : '下载失败',
        UpdatePhase.cancelled => '下载已取消',
        _ => update == null ? '应用更新' : '发现新版本',
      };
      final journal = Journal.of(context);
      return Dialog(
        backgroundColor: journal.sheetElevated,
        insetPadding: const EdgeInsets.symmetric(
          horizontal: JournalSpacing.xl,
          vertical: JournalSpacing.xxl,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: JournalRadii.xlBorder,
          side: BorderSide(color: journal.cardBorder, width: 0.8),
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: LayoutBuilder(
            builder: (context, bounds) {
              final journal = Journal.of(context);
              final compact =
                  bounds.maxHeight < 520 ||
                  MediaQuery.textScalerOf(context).scale(14) > 21;
              final notesHero =
                  phase == UpdatePhase.available && notes.isNotEmpty;
              final notesMaxHeight = compact
                  ? (bounds.maxHeight * 0.34).clamp(136.0, 196.0)
                  : (bounds.maxHeight * 0.44).clamp(220.0, 340.0);
              final statusMessage = task.message != title
                  ? Semantics(
                      liveRegion: !task.downloading,
                      child: Text(
                        task.message,
                        style: journal.metadata.copyWith(
                          color: phase == UpdatePhase.failed || checkFailed
                              ? journal.berry
                              : journal.muted,
                        ),
                      ),
                    )
                  : null;
              final body = Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: journal.pageTitle),
                  const SizedBox(height: JournalSpacing.xs),
                  if (update != null) ...[
                    Wrap(
                      spacing: JournalSpacing.sm,
                      runSpacing: JournalSpacing.xs,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          '当前版本 ${AppVersion.display} → ${update.versionName}',
                          style: journal.entryTitle,
                        ),
                        if (update.apkSize != null)
                          Text(
                            '安装包大小 ${(update.apkSize! / 1048576).toStringAsFixed(1)} MB',
                            style: journal.metadata,
                          ),
                      ],
                    ),
                    SizedBox(
                      height: notesHero ? JournalSpacing.md : JournalSpacing.lg,
                    ),
                  ] else ...[
                    Text('当前版本 ${AppVersion.display}', style: journal.metadata),
                    const SizedBox(height: JournalSpacing.md),
                  ],
                  if (!notesHero && statusMessage != null) statusMessage,
                  if (task.busy) ...[
                    const SizedBox(height: JournalSpacing.lg),
                    ClipRRect(
                      borderRadius: JournalRadii.xsBorder,
                      child: LinearProgressIndicator(
                        minHeight: 6,
                        value: phase == UpdatePhase.downloading
                            ? task.progress
                            : null,
                      ),
                    ),
                    if (phase == UpdatePhase.downloading) ...[
                      const SizedBox(height: JournalSpacing.sm),
                      Text(
                        '${task.progress == null ? '' : '${(task.progress! * 100).floor()}% · '}${task.transferSummary}',
                        style: journal.metadata,
                      ),
                    ],
                  ],
                  if (task.downloading) ...[
                    const SizedBox(height: JournalSpacing.md),
                    Text('收起后可继续使用应用；下载完成后再确认安装。', style: journal.metadata),
                  ],
                  if (notes.isNotEmpty) ...[
                    if (!notesHero) const SizedBox(height: JournalSpacing.lg),
                    Text(
                      '更新内容',
                      style: journal.label.copyWith(
                        color: journal.accent,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: JournalSpacing.sm),
                    DecoratedBox(
                      decoration: BoxDecoration(
                        color: journal.parchment,
                        borderRadius: JournalRadii.mdBorder,
                        border: Border.all(
                          color: journal.cardBorder,
                          width: 0.8,
                        ),
                      ),
                      child: ClipRRect(
                        borderRadius: JournalRadii.mdBorder,
                        child: ConstrainedBox(
                          constraints: BoxConstraints(
                            maxHeight: notesMaxHeight,
                          ),
                          child: Scrollbar(
                            controller: _notesScrollController,
                            thumbVisibility: true,
                            child: SingleChildScrollView(
                              controller: _notesScrollController,
                              primary: false,
                              padding: const EdgeInsets.all(JournalSpacing.md),
                              child: _UpdateNotesView(notes: notes),
                            ),
                          ),
                        ),
                      ),
                    ),
                    if (notesHero && statusMessage != null) ...[
                      const SizedBox(height: JournalSpacing.sm),
                      statusMessage,
                    ],
                  ],
                  if (update != null &&
                      !task.busy &&
                      task.downloadedPath == null) ...[
                    const SizedBox(height: JournalSpacing.sm),
                    JournalExpansionTile(
                      tilePadding: EdgeInsets.zero,
                      title: Text('下载选项', style: journal.metadata),
                      children: [
                        SwitchListTile(
                          contentPadding: journalSwitchTilePadding,
                          title: Text('尝试多连接加速', style: journal.entryTitle),
                          subtitle: Text(
                            '下载较慢时可尝试，速度取决于网络。',
                            style: journal.metadata,
                          ),
                          value: task.service.parallelDownloads,
                          onChanged: (v) => setState(
                            () => task.service.parallelDownloads = v,
                          ),
                        ),
                      ],
                    ),
                  ],
                  if (!task.busy)
                    TextButton(
                      onPressed: openRelease,
                      style: TextButton.styleFrom(
                        padding: EdgeInsets.zero,
                        alignment: Alignment.centerLeft,
                      ),
                      child: const Text('查看 GitHub 发行版'),
                    ),
                ],
              );
              final footer = Padding(
                padding: const EdgeInsets.only(top: JournalSpacing.lg),
                child: actions(context),
              );
              return Padding(
                padding: const EdgeInsets.all(JournalSpacing.xxl),
                child: compact
                    ? SingleChildScrollView(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [body, footer],
                        ),
                      )
                    : Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Flexible(child: SingleChildScrollView(child: body)),
                          footer,
                        ],
                      ),
              );
            },
          ),
        ),
      );
    },
  );
}

class _UpdateNotesView extends StatelessWidget {
  const _UpdateNotesView({required this.notes});

  final List<UpdateNote> notes;

  @override
  Widget build(BuildContext context) {
    final journal = Journal.of(context);
    final body = journal.body.copyWith(color: journal.ink);
    final bulletStyle = body.copyWith(
      color: journal.accent,
      fontWeight: FontWeight.w700,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (index, note) in notes.indexed)
          Padding(
            padding: EdgeInsetsDirectional.only(
              top: index == 0
                  ? 0
                  : note.kind == UpdateNoteKind.heading
                  ? JournalSpacing.md
                  : JournalSpacing.sm,
              start: note.nested ? JournalSpacing.md : 0,
            ),
            child: switch (note.kind) {
              UpdateNoteKind.heading => Semantics(
                header: true,
                child: Text(note.text, style: journal.entryTitle),
              ),
              UpdateNoteKind.bullet => Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ExcludeSemantics(child: Text('•  ', style: bulletStyle)),
                  Expanded(child: Text(note.text, style: body)),
                ],
              ),
              UpdateNoteKind.paragraph => Text(note.text, style: body),
            },
          ),
      ],
    );
  }
}

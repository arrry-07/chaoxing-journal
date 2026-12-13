import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app/journal.dart';
import '../app/transient_feedback.dart';
import 'package:journal_core/journal_core.dart';
import '../domain/scope/journal_scope.dart';
import 'widgets/journal_buttons.dart';
import 'widgets/journal_grouped_card.dart';

/// One-line summary for the profile entry; refreshes with the store.
String cloudSyncEntrySummary(ManualCloudSyncState state) {
  if (!state.isConfigured) return '服务暂未配置';
  if (!state.enabled) {
    return state.hasRecoveryCode ? '已暂停，恢复码保留在本机' : '未开启 · 同步待办、置顶与本机状态';
  }
  if (state.pendingCount > 0) return '${state.pendingCount} 条待办待同步';
  return state.lastSyncedAt == null ? '已开启，尚未同步' : '已同步';
}

const _settingsOutboxRecoveryText = '本机设置发件箱已损坏。请先保存恢复码，再用「重置本机同步密钥」重置云同步。';

String? _failureText(CloudSyncResult result) => switch (result.status) {
  CloudSyncStatus.vaultNotFound => '云端没有与此恢复码匹配的数据。请核对恢复码，或先在原设备同步待办、置顶或课程设置。',
  CloudSyncStatus.vaultIdentityUnverified =>
    '无法确认恢复码是否对应原来的云库。未同步的删除仍保留在本机，请保留当前同步设置并联系维护者。',
  CloudSyncStatus.authenticationFailed => '恢复码与云端数据不匹配，请核对后重新输入。',
  CloudSyncStatus.invalidRemoteData =>
    '云端数据无法解密或已损坏，本机待办未改动。请确认恢复码正确；若曾重置过密钥，请使用新的恢复码。',
  CloudSyncStatus.invalidLocalData => '本机待办数据异常，已停止同步，本机待办未改动。',
  CloudSyncStatus.settingsOutboxDamaged => _settingsOutboxRecoveryText,
  CloudSyncStatus.capacityExceeded => '待办数据超过本机或云端容量上限。本机待办未改动，请联系维护者。',
  CloudSyncStatus.unavailable => '云同步服务暂时无法连接，请检查网络后重试。未同步的修改会保留在本机。',
  CloudSyncStatus.rateLimited => '操作过于频繁，请稍等片刻再同步。',
  CloudSyncStatus.sessionChanged => '账号已切换，本次操作已取消。请在当前账号重新操作。',
  CloudSyncStatus.notConfigured => '云同步服务暂未启用或配置未就绪，本机待办不受影响。',
  CloudSyncStatus.disabled => '云同步已暂停。',
  CloudSyncStatus.synced ||
  CloudSyncStatus.conflictsPending ||
  CloudSyncStatus.recoveredPending => null,
};

String _syncedAt(DateTime? time) => time == null
    ? '尚未同步'
    : time.toLocal().toString().substring(0, 16).replaceFirst('T', ' ');

String _settingsStatusText(CloudSyncStatus? status) => switch (status) {
  CloudSyncStatus.synced => '已同步',
  CloudSyncStatus.conflictsPending => '有修改待同步',
  CloudSyncStatus.unavailable || CloudSyncStatus.notConfigured => '服务暂不可用',
  CloudSyncStatus.rateLimited => '稍后重试',
  CloudSyncStatus.capacityExceeded => '超过容量上限',
  CloudSyncStatus.invalidLocalData => '本机设置暂无法同步',
  CloudSyncStatus.settingsOutboxDamaged => _settingsOutboxRecoveryText,
  CloudSyncStatus.invalidRemoteData => '云端设置校验失败',
  CloudSyncStatus.authenticationFailed => '恢复码验证失败',
  _ => '尚未同步',
};

/// Local form validation only; an invalid code never reaches the store.
CloudSyncRecoveryCode? _parseCode(String text) {
  try {
    return CloudSyncRecoveryCode.parse(text);
  } on CloudSyncCryptoException {
    return null;
  }
}

bool _isSuccess(CloudSyncResult result) =>
    result.status == CloudSyncStatus.synced ||
    result.status == CloudSyncStatus.recoveredPending ||
    result.status == CloudSyncStatus.conflictsPending;

class CloudSyncScreen extends StatefulWidget {
  const CloudSyncScreen({super.key, this.cloudSync});

  final CloudSyncActions? cloudSync;

  @override
  State<CloudSyncScreen> createState() => _CloudSyncScreenState();
}

class _CloudSyncScreenState extends State<CloudSyncScreen> {
  final _code = TextEditingController();
  bool _busy = false;
  bool _pausing = false;
  bool _recoveryDialogOpen = false;
  bool _storageFailed = false;
  String? _revealedCode;
  String? _notice;
  int _actionRevision = 0;
  final _codeCardKey = GlobalKey();
  bool _freshCode = false;

  CloudSyncActions? _boundCloudSync;
  Listenable? _boundListenable;

  CloudSyncActions get _actions =>
      _boundCloudSync ??
      widget.cloudSync ??
      JournalScope.readCloudSyncOf(context);

  Object get _session => (_actions.accountEpoch, _actions.account);
  late Object _lastSession;

  bool get _isLocked => _busy || _pausing || _actions.cloudSyncState.isSyncing;

  void _bindCloudSync(CloudSyncActions next, {required bool initial}) {
    if (identical(_boundCloudSync, next)) return;
    _boundListenable?.removeListener(_storeChanged);
    _boundCloudSync = next;
    _boundListenable = next.listenable;
    if (initial) {
      _lastSession = _session;
    }
    _boundListenable!.addListener(_storeChanged);
    if (!initial) {
      _storeChanged();
    }
  }

  @override
  void initState() {
    super.initState();
    // Capture at mount: a lazy `late` initializer could first run on the
    // very notification that reports the switch and then miss it.
    _bindCloudSync(
      widget.cloudSync ?? JournalScope.readCloudSyncOf(context),
      initial: true,
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _bindCloudSync(
      widget.cloudSync ?? JournalScope.cloudSyncOf(context),
      initial: false,
    );
  }

  @override
  void didUpdateWidget(covariant CloudSyncScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.cloudSync, widget.cloudSync)) {
      _bindCloudSync(
        widget.cloudSync ?? JournalScope.readCloudSyncOf(context),
        initial: false,
      );
    }
  }

  void _storeChanged() {
    if (!mounted) return;
    if (_lastSession == _session) {
      setState(() {});
      return;
    }
    _lastSession = _session;
    setState(() {
      _code.clear();
      _busy = false;
      _pausing = false;
      _recoveryDialogOpen = false;
      _revealedCode = null;
      _notice = null;
      _storageFailed = false;
      _actionRevision++;
      _freshCode = false;
    });
  }

  @override
  void dispose() {
    _boundListenable?.removeListener(_storeChanged);
    _code.dispose();
    super.dispose();
  }

  Future<void> _run(
    Future<CloudSyncResult> Function() action, {
    String? Function(CloudSyncResult)? notice,
    bool revealNewCode = false,
  }) async {
    final session = _session;
    final revision = ++_actionRevision;
    setState(() {
      _busy = true;
      _notice = null;
      _storageFailed = false;
      _revealedCode = null;
      _freshCode = false;
    });
    try {
      final result = await action();
      if (!mounted || _session != session || revision != _actionRevision) {
        return;
      }
      if (revealNewCode && _actions.cloudSyncState.hasRecoveryCode) {
        // The store saved the key before the first upload, so the code is
        // shown once even when that upload failed: losing it is unrecoverable.
        final code = await _actions.exportCloudSyncRecoveryCode();
        if (!mounted || _session != session || revision != _actionRevision) {
          return;
        }
        setState(() {
          _revealedCode = code;
          _freshCode = true;
        });
        _scrollToCode();
      }
      final text = notice?.call(result);
      if (text != null) setState(() => _notice = text);
    } on CloudSyncStorageException {
      // The store reports the failure through hasStorageError as well.
      if (mounted && _session == session && revision == _actionRevision) {
        setState(() => _storageFailed = true);
      }
    } finally {
      if (mounted && _session == session && revision == _actionRevision) {
        setState(() => _busy = false);
      }
    }
  }

  Future<void> _pause() async {
    final session = _session;
    final revision = ++_actionRevision;
    setState(() {
      // Take over from any in-flight sync on this page: its late result is
      // discarded by the revision check and must not leave the page busy.
      _busy = false;
      _pausing = true;
      _notice = null;
      _revealedCode = null;
      _freshCode = false;
    });
    try {
      final result = await _actions.disableCloudSync();
      if (!mounted || _session != session || revision != _actionRevision) {
        return;
      }
      if (result.status == CloudSyncStatus.disabled) {
        setState(() => _notice = '已暂停云同步。恢复码仍保留在本机，可随时继续。');
      }
    } on CloudSyncStorageException {
      if (mounted && _session == session && revision == _actionRevision) {
        setState(() => _storageFailed = true);
      }
    } finally {
      if (mounted && _session == session && revision == _actionRevision) {
        setState(() => _pausing = false);
      }
    }
  }

  void _scrollToCode() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final target = _codeCardKey.currentContext;
      if (target == null) return;
      Scrollable.ensureVisible(
        target,
        alignment: 0,
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeOut,
      );
    });
  }

  Future<bool> _confirm({
    required String title,
    required String message,
    required String confirmLabel,
    bool destructive = false,
  }) async {
    final journal = Journal.of(context);
    return await showDialog<bool>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: Text(title),
            content: SingleChildScrollView(child: Text(message)),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(dialogContext, true),
                style: destructive
                    ? FilledButton.styleFrom(
                        backgroundColor: journal.berry,
                        foregroundColor: journal.onPrimaryFill,
                      )
                    : null,
                child: Text(confirmLabel),
              ),
            ],
          ),
        ) ==
        true;
  }

  Future<void> _revealRecoveryCode() async {
    final session = _session;
    final confirmed = await _confirm(
      title: '查看恢复码？',
      message: '恢复码等于解密云端待办的钥匙。任何看到它的人都能读取你的同步数据，请勿截图分享或在公共场合展示。',
      confirmLabel: '查看恢复码',
    );
    if (!confirmed || !mounted || _session != session) return;
    setState(() => _busy = true);
    try {
      // Read the code only after confirmation so it never renders unprompted.
      final code = await _actions.exportCloudSyncRecoveryCode();
      if (!mounted || _session != session) return;
      setState(() {
        _revealedCode = code;
        _freshCode = false;
        _notice = code == null ? '读取恢复码失败，请稍后重试。' : null;
      });
    } on CloudSyncStorageException {
      if (mounted && _session == session) setState(() => _storageFailed = true);
    } finally {
      if (mounted && _session == session) setState(() => _busy = false);
    }
  }

  Future<void> _copyRecoveryCode() async {
    final code = _revealedCode;
    if (code == null) return;
    await Clipboard.setData(ClipboardData(text: code));
    if (mounted) showJournalMessage(context, '恢复码已复制');
  }

  Future<void> _resetSync() async {
    final session = _session;
    final confirmed = await _confirm(
      title: '重置本机同步设置？',
      message: '只清除本机的云同步设置与恢复码，不删除本机待办。若没有另存恢复码，云端数据将无法再解密，也无法找回。',
      confirmLabel: '重置同步设置',
      destructive: true,
    );
    if (!confirmed || !mounted || _session != session) return;
    await _run(
      () => _actions.disableCloudSync(forgetKey: true),
      notice: (result) =>
          result.status == CloudSyncStatus.disabled ? '已重置本机同步设置。' : null,
    );
  }

  Future<bool> _confirmDeleteUnverifiedCopy() async {
    final journal = Journal.of(context);
    var confirmed = false;
    var submitted = false;
    return await showDialog<bool>(
          context: context,
          builder: (dialogContext) => StatefulBuilder(
            builder: (dialogContext, setDialogState) => AlertDialog(
              title: const Text('清理这份待核对副本？'),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    JournalCalloutBanner(
                      icon: Icons.warning_amber_rounded,
                      message:
                          '这可能是升级前唯一的本机副本。清理不会找回课业，删除后无法恢复。仅导出部分记录也可能遗漏数据。',
                      toneColor: journal.berry,
                      backgroundColor: journal.berryBg,
                    ),
                    const SizedBox(height: JournalSpacing.md),
                    CheckboxListTile(
                      value: confirmed,
                      controlAffinity: ListTileControlAffinity.leading,
                      contentPadding: EdgeInsets.zero,
                      activeColor: journal.berry,
                      title: Text(
                        '我确认不再需要这份副本',
                        style: journal.body.copyWith(color: journal.ink),
                      ),
                      onChanged: (checked) =>
                          setDialogState(() => confirmed = checked ?? false),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () {
                    if (submitted) return;
                    submitted = true;
                    Navigator.pop(dialogContext, false);
                  },
                  child: const Text('取消'),
                ),
                FilledButton(
                  onPressed: confirmed && !submitted
                      ? () {
                          if (!confirmed || submitted) return;
                          submitted = true;
                          Navigator.pop(dialogContext, true);
                        }
                      : null,
                  style: FilledButton.styleFrom(
                    backgroundColor: journal.berry,
                    foregroundColor: journal.onPrimaryFill,
                  ),
                  child: const Text('清理副本'),
                ),
              ],
            ),
          ),
        ) ==
        true;
  }

  Future<void> _clearCheckpointBackup() async {
    if (_isLocked || _recoveryDialogOpen) return;
    final session = _session;
    final epoch = _actions.accountEpoch;
    final fingerprint = _actions.cloudCheckpointRecoveryFingerprint;
    if (fingerprint == null) return;
    final revision = ++_actionRevision;
    _recoveryDialogOpen = true;
    final bool confirmed;
    try {
      confirmed = await _confirm(
        title: '清除检查点备份？',
        message:
            '原始检查点备份也可能是唯一的本机副本，未核实前请保留。此操作仅清除损坏的检查点备份及相关确认状态，不会恢复课业，也不会删除待核对副本；清除后将无法再查看这份备份。',
        confirmLabel: '清除备份',
        destructive: true,
      );
    } finally {
      if (session == _session && revision == _actionRevision) {
        _recoveryDialogOpen = false;
      }
    }
    if (!confirmed ||
        !mounted ||
        session != _session ||
        revision != _actionRevision ||
        _isLocked) {
      return;
    }
    setState(() => _busy = true);
    try {
      final cleared = await _actions.clearCloudCheckpointRecoveryBackup(
        epoch,
        fingerprint,
      );
      if (!mounted || session != _session || revision != _actionRevision) {
        return;
      }
      setState(() {
        _notice = cleared ? '检查点备份已清除，可以重新同步。' : '未能清除检查点备份，请重试。';
      });
    } finally {
      if (mounted && session == _session && revision == _actionRevision) {
        setState(() => _busy = false);
      }
    }
  }

  Future<void> _exportRecoveryCopy() async {
    if (_isLocked || _recoveryDialogOpen) return;
    final session = _session;
    final revision = ++_actionRevision;
    final epoch = _actions.accountEpoch;
    setState(() => _busy = true);
    try {
      final bundle = await _actions.readCheckpointRecoveryCopies();
      if (!mounted || _session != session || revision != _actionRevision) {
        return;
      }
      if (bundle == null) {
        setState(() => _notice = '当前账号没有可核对的恢复副本。');
        return;
      }
      var picked = false;
      final selected =
          await showDialog<({CheckpointRecoveryCopy copy, bool dismiss})>(
            context: context,
            builder: (dialog) => AlertDialog(
              title: const Text('选择恢复副本'),
              scrollable: true,
              content: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final copy in bundle.copies)
                    ListTile(
                      title: Text(switch (copy.source) {
                        CheckpointRecoverySource.primary => '主恢复副本',
                        CheckpointRecoverySource.history =>
                          '历史副本 ${copy.slot + 1}',
                        CheckpointRecoverySource.unverifiedActive =>
                          copy.slot == 0
                              ? '待核对的本机副本'
                              : '待核对的本机副本 ${copy.slot + 1}',
                      }),
                      subtitle: Text(switch (copy.state) {
                        CheckpointRecoveryState.verified => '可导出已核对的课业记录',
                        CheckpointRecoveryState.partial => '仅可导出已核对的部分',
                        CheckpointRecoveryState.unavailable => '没有可用的业务记录',
                        CheckpointRecoveryState.unverified => '归属或内容无法核对',
                      }),
                      enabled:
                          copy.data != null ||
                          copy.source ==
                              CheckpointRecoverySource.unverifiedActive,
                      trailing:
                          copy.source ==
                              CheckpointRecoverySource.unverifiedActive
                          ? IconButton(
                              tooltip: '清理此待核对副本',
                              icon: const Icon(Icons.delete_outline),
                              onPressed: () {
                                if (picked) return;
                                picked = true;
                                Navigator.pop(dialog, (
                                  copy: copy,
                                  dismiss: true,
                                ));
                              },
                            )
                          : null,
                      onTap: copy.data == null
                          ? null
                          : () {
                              if (picked) return;
                              picked = true;
                              Navigator.pop(dialog, (
                                copy: copy,
                                dismiss: false,
                              ));
                            },
                    ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () {
                    if (picked) return;
                    picked = true;
                    Navigator.pop(dialog);
                  },
                  child: const Text('关闭'),
                ),
              ],
            ),
          );
      if (selected == null ||
          !mounted ||
          _session != session ||
          revision != _actionRevision) {
        return;
      }
      if (selected.dismiss) {
        final confirmed = await _confirmDeleteUnverifiedCopy();
        if (!confirmed ||
            !mounted ||
            _session != session ||
            revision != _actionRevision) {
          return;
        }
        final dismissed = await _actions.dismissUnverifiedRecoveryCopy(
          expectedEpoch: epoch,
          bundleFingerprint: bundle.fingerprint,
          slot: selected.copy.slot,
        );
        if (!mounted || _session != session || revision != _actionRevision) {
          return;
        }
        setState(
          () => _notice = !dismissed
              ? '副本状态已变化，请重新打开列表核对。'
              : (_actions.journalRestoreFailed
                    ? '已清理该待核对副本，但本机记录重新加载未完成，请稍后重试恢复。'
                    : '已清理该待核对副本，隔离槽已腾出。'),
        );
        return;
      }
      final copyToExport = selected.copy;

      final form = GlobalKey<FormState>();
      var passphrase = '';
      final password = await showDialog<String>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: const Text('设置恢复副本口令'),
          content: Form(
            key: form,
            child: TextFormField(
              obscureText: true,
              maxLength: 1024,
              decoration: const InputDecoration(
                labelText: '本次导出的独立口令',
                helperText: '请记下口令，解密文件时需要它。',
              ),
              validator: (text) =>
                  text == null || text.trim().isEmpty ? '请输入口令' : null,
              onSaved: (value) => passphrase = value!,
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () {
                final state = form.currentState;
                if (state == null || !state.validate()) return;
                state.save();
                Navigator.pop(dialog, passphrase);
              },
              child: const Text('选择保存位置'),
            ),
          ],
        ),
      );
      if (password == null ||
          !mounted ||
          _session != session ||
          revision != _actionRevision) {
        return;
      }
      final saved = await _actions.exportCheckpointRecoveryCopy(
        epoch: epoch,
        bundleFingerprint: bundle.fingerprint,
        source: copyToExport.source,
        slot: copyToExport.slot,
        password: password,
      );
      if (!mounted || _session != session || revision != _actionRevision) {
        return;
      }
      setState(() => _notice = saved ? '加密恢复副本已保存。' : '未确认本次文件保存，请重新核对副本。');
    } on Exception {
      if (mounted && _session == session && revision == _actionRevision) {
        setState(() => _notice = '恢复副本暂时无法保存，请重试。');
      }
    } on StateError {
      if (mounted && _session == session && revision == _actionRevision) {
        setState(() => _notice = '恢复副本暂时无法保存，请重试。');
      }
    } finally {
      if (mounted && _session == session && revision == _actionRevision) {
        setState(() => _busy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final journal = Journal.of(context);
    final state = _actions.cloudSyncState;
    final result = state.lastResult;
    final failure =
        _storageFailed ||
            (state.hasStorageError &&
                result?.status != CloudSyncStatus.vaultIdentityUnverified)
        ? '本机同步设置读写失败，请重试。本机待办不受影响。'
        : result == null
        ? null
        : _failureText(result);
    final compactCode = _code.text.replaceAll(RegExp(r'[\s-]'), '');
    final codeValid = _parseCode(_code.text) != null;
    final codeHint = compactCode.isEmpty
        ? '输入或粘贴 54 位恢复码，连字符可省略'
        : codeValid
        ? '格式正确，可以恢复'
        : compactCode.length == 54
        ? '恢复码校验未通过，请核对后重新输入'
        : '已输入 ${compactCode.length} / 54 位';
    final codeRejected = compactCode.length == 54 && !codeValid;
    final locked = _busy || _pausing || state.isSyncing;
    // Pausing is the one action allowed during a sync: the store guard
    // invalidates that sync's late result. It is itself single-flight.
    final pauseLocked = _pausing;
    final inkMetadata = journal.metadata.copyWith(color: journal.ink);

    final showFailureNearCode =
        failure != null &&
        state.isConfigured &&
        state.hasRecoveryCode &&
        state.enabled &&
        _revealedCode != null;
    Widget buildFailureCard(String message) => Semantics(
      liveRegion: true,
      child: JournalGroupedCard(
        backgroundColor: journal.berryBg,
        padding: const EdgeInsets.all(14),
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.error_outline_rounded, size: 20, color: journal.berry),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  message,
                  style: journal.metadata.copyWith(color: journal.berry),
                ),
              ),
            ],
          ),
        ],
      ),
    );

    return Scaffold(
      backgroundColor: journal.paper,
      appBar: AppBar(
        backgroundColor: journal.paper,
        title: const Text('待办云同步'),
      ),
      body: SafeArea(
        child: ListView(
          padding: JournalLayout.subpagePadding(context, top: 12),
          children: [
            if (failure != null && !showFailureNearCode) ...[
              buildFailureCard(failure),
              const SizedBox(height: JournalSpacing.md),
            ],
            if (_notice != null) ...[
              Semantics(
                liveRegion: true,
                child: JournalGroupedCard(
                  padding: const EdgeInsets.all(14),
                  children: [Text(_notice!, style: journal.entryTitle)],
                ),
              ),
              const SizedBox(height: JournalSpacing.md),
            ],
            if (!state.isConfigured)
              JournalGroupedCard(
                title: '云同步服务暂未启用',
                padding: const EdgeInsets.all(JournalSpacing.lg),
                children: [
                  Text(
                    '云同步服务暂未启用或配置未就绪，本机待办不受影响。你仍可以使用「加密备份与恢复」手动迁移记录。',
                    style: inkMetadata,
                  ),
                ],
              ),
            if (state.isConfigured && state.hasRecoveryCode) ...[
              JournalGroupedCard(
                title: state.enabled ? '同步状态' : '云同步已暂停',
                padding: const EdgeInsets.all(JournalSpacing.lg),
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        '待办上次同步：${_syncedAt(state.lastSyncedAt)}\n'
                        '${state.pendingCount > 0 ? '${state.pendingCount} 条待办待同步' : '本机待办已全部同步'}',
                        style: inkMetadata,
                      ),
                      if (state.enabled)
                        Text(
                          '置顶、课程设置、课业完成与手动截止：${_actions.hasUnconfirmedCloudSettings && state.settingsStatus == CloudSyncStatus.synced ? '本机修改待同步' : _settingsStatusText(state.settingsStatus)}',
                          style: inkMetadata,
                        ),
                      if (state.enabled &&
                          _actions.courseworkCloudSyncDropped > 0)
                        Text('云端课业同步名额已满，新增的课业状态只保存在本机。', style: inkMetadata),
                      if (state.enabled &&
                          _actions.courseworkCloudSyncUnabsorbed > 0)
                        Text('本机课业状态已达上限，云端新增的课业状态没能存到本机。', style: inkMetadata),
                      if (state.lastResult case final result?
                          when result.conflictCount > 0 ||
                              result.deleteConflictCount > 0) ...[
                        const SizedBox(height: JournalSpacing.sm),
                        Text(
                          [
                            if (result.conflictCount > 0)
                              '${result.conflictCount} 条编辑冲突已另存为「冲突副本」待办',
                            if (result.deleteConflictCount > 0)
                              '${result.deleteConflictCount} 条本机删除的待办因云端有较新版本而保留',
                          ].join('；'),
                          style: journal.metadata,
                        ),
                      ],
                      if (!state.enabled) ...[
                        const SizedBox(height: JournalSpacing.sm),
                        Text(
                          '暂停期间的修改会在继续同步时上传；恢复码仍保留在本机。',
                          style: journal.metadata,
                        ),
                      ],
                      const SizedBox(height: 14),
                      if (state.enabled) ...[
                        JournalPrimaryButton(
                          icon: Icons.sync_rounded,
                          label: '立即同步',
                          loading: state.isSyncing,
                          onPressed: locked
                              ? null
                              : () => _run(_actions.syncManualEntriesNow),
                        ),
                        const SizedBox(height: 10),
                        JournalSecondaryButton(
                          icon: Icons.pause_circle_outline_rounded,
                          label: '暂停云同步',
                          onPressed: pauseLocked ? null : _pause,
                        ),
                      ] else ...[
                        JournalPrimaryButton(
                          icon: Icons.play_circle_outline_rounded,
                          label: '继续云同步',
                          onPressed: locked
                              ? null
                              : () => _run(_actions.resumeCloudSync),
                        ),
                        const SizedBox(height: 6),
                        TextButton(
                          style: TextButton.styleFrom(
                            foregroundColor: journal.berry,
                          ),
                          onPressed: locked ? null : _resetSync,
                          child: const Text('重置本机同步密钥'),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
              if (state.enabled) ...[
                if (showFailureNearCode) ...[
                  const SizedBox(height: 14),
                  buildFailureCard(failure),
                ],
                const SizedBox(height: 14),
                JournalGroupedCard(
                  key: _codeCardKey,
                  title: '恢复码',
                  padding: const EdgeInsets.all(JournalSpacing.lg),
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          '恢复码已保存在本机。同一学习通账号的新设备上输入它即可恢复同步；丢失无法找回，维护者也无法解密。',
                          style: journal.metadata,
                        ),
                        if (_revealedCode case final code?) ...[
                          if (_freshCode) ...[
                            const SizedBox(height: JournalSpacing.md),
                            Text(
                              '这是本次生成的恢复码。请妥善保存：换手机时需要输入；丢失后无法找回，维护者也无法解密。请勿截图分享。',
                              style: journal.metadata,
                            ),
                          ],
                          const SizedBox(height: JournalSpacing.md),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: JournalSpacing.md,
                              vertical: JournalSpacing.md,
                            ),
                            decoration: BoxDecoration(
                              color: journal.parchment,
                              borderRadius: JournalRadius.smBorder,
                            ),
                            child: SelectableText(
                              code,
                              key: const ValueKey('cloud-sync-revealed-code'),
                              textAlign: TextAlign.center,
                              style: journal.entryTitle.copyWith(
                                fontFamily: 'monospace',
                                letterSpacing: 0.8,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          const SizedBox(height: JournalSpacing.md),
                          JournalPrimaryButton(
                            icon: Icons.copy_rounded,
                            label: '复制恢复码',
                            onPressed: _copyRecoveryCode,
                          ),
                        ] else ...[
                          const SizedBox(height: JournalSpacing.md),
                          JournalSecondaryButton(
                            icon: Icons.vpn_key_rounded,
                            label: '查看 / 复制恢复码',
                            onPressed: locked ? null : _revealRecoveryCode,
                          ),
                        ],
                        const SizedBox(height: 6),
                        TextButton(
                          style: TextButton.styleFrom(
                            foregroundColor: journal.berry,
                          ),
                          onPressed: locked ? null : _resetSync,
                          child: const Text('重置本机同步密钥'),
                        ),
                      ],
                    ),
                  ],
                ),
              ],
            ],
            if (state.isConfigured && !state.hasRecoveryCode) ...[
              JournalGroupedCard(
                title: state.enabled ? '云同步已开启' : '开启云同步',
                padding: const EdgeInsets.all(JournalSpacing.lg),
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      JournalPrimaryButton(
                        icon: Icons.note_add_rounded,
                        label: '首次开启并生成恢复码',
                        onPressed: locked
                            ? null
                            : () => _run(
                                _actions.enableCloudSyncWithNewKey,
                                revealNewCode: true,
                                notice: (result) =>
                                    _isSuccess(result) ? '云同步已开启。' : null,
                              ),
                      ),
                      const SizedBox(height: 18),
                      Text('已有恢复码，立即恢复同步', style: journal.compactSection),
                      const SizedBox(height: 6),
                      Text(
                        '在原设备成功同步待办、置顶或课程设置后，新设备输入同一恢复码即可合并。',
                        style: journal.metadata,
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: _code,
                        enabled: !locked,
                        minLines: 2,
                        maxLines: 3,
                        autocorrect: false,
                        enableSuggestions: false,
                        keyboardType: TextInputType.visiblePassword,
                        textInputAction: TextInputAction.done,
                        style: journal.entryTitle.copyWith(
                          fontFamily: 'monospace',
                          letterSpacing: 0.6,
                        ),
                        onChanged: (_) => setState(() {}),
                        decoration: InputDecoration(
                          labelText: '恢复码',
                          helperText: codeHint,
                          helperMaxLines: 2,
                          helperStyle: codeRejected
                              ? journal.metadata.copyWith(color: journal.berry)
                              : null,
                        ),
                      ),
                      const SizedBox(height: JournalSpacing.md),
                      JournalSecondaryButton(
                        icon: Icons.cloud_download_rounded,
                        label: '恢复并同步',
                        onPressed: locked || !codeValid
                            ? null
                            : () => _run(
                                () => _actions.enableCloudSyncWithRecoveryCode(
                                  _code.text,
                                ),
                                notice: (result) {
                                  if (!_isSuccess(result)) return null;
                                  // The store now holds the key; the input
                                  // must not linger in memory.
                                  _code.clear();
                                  if (result.status ==
                                      CloudSyncStatus.recoveredPending) {
                                    return '已恢复云同步，还有 ${result.pendingCount} 条本机修改待上传。点「立即同步」继续。';
                                  }
                                  return '已恢复云同步，另一台设备的待办已合并到本机。';
                                },
                              ),
                      ),
                    ],
                  ),
                ],
              ),
            ],
            if (locked)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: JournalSpacing.lg),
                child: LinearProgressIndicator(),
              ),
            if (_actions.hasCloudCheckpointRecoveryBackup ||
                _actions.hasUnverifiedCheckpointCopy)
              Padding(
                padding: const EdgeInsets.only(top: 14),
                child: JournalGroupedCard(
                  title: '检查点恢复',
                  padding: const EdgeInsets.all(JournalSpacing.lg),
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          _actions.hasUnverifiedCheckpointCopy
                              ? (_actions.hasCloudCheckpointRecoveryBackup
                                    ? '检测到待核对的本机副本或恢复检查点，已暂停云同步。请先核对本机记录。'
                                    : '有一份账号切换或升级时留下的待核对本机副本，可核对可导出的记录。')
                              : '检查点损坏，已暂停云同步。请先核对本机记录。',
                        ),
                        if (_actions.hasUnverifiedCheckpointCopy) ...[
                          const SizedBox(height: JournalSpacing.md),
                          JournalCalloutBanner(
                            icon: Icons.warning_amber_rounded,
                            message:
                                '这里可能保存着升级前唯一的本机记录。发现课业缺失时，请保留副本，不要点清理，也不要卸载或清空应用数据。',
                            toneColor: journal.examOrange,
                            backgroundColor: journal.examOrangeBg,
                          ),
                        ],
                      ],
                    ),
                    Padding(
                      padding: const EdgeInsets.only(top: 10),
                      child: JournalSecondaryButton(
                        label: '导出恢复副本',
                        onPressed: locked ? null : _exportRecoveryCopy,
                      ),
                    ),
                    if (_actions.hasCloudCheckpointRecoveryBackup)
                      Padding(
                        padding: const EdgeInsets.only(top: 10),
                        child: JournalSecondaryButton(
                          label: '已核对，清除检查点备份',
                          onPressed: locked ? null : _clearCheckpointBackup,
                        ),
                      ),
                  ],
                ),
              ),
            const SizedBox(height: 14),
            JournalGroupedCard(
              title: '同步范围与隐私',
              padding: const EdgeInsets.all(JournalSpacing.lg),
              children: [
                Text(
                  '· 同步自建待办与自建考试（含完成状态）、置顶顺序、课程学期设置，以及学习通作业和课堂活动的本机完成与手动截止。两台设备需登录同一学习通账号。\n'
                  '· 端到端加密后上传，不上传学习通账号、密码或 Cookie。\n'
                  '· 图片与文件附件只留在本机，不同步。\n'
                  '· 恢复码用于解密，遗失后无法找回。',
                  style: inkMetadata,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';

import '../app/journal.dart';
import '../app/journal_motion.dart';
import '../app/transient_feedback.dart';
import '../app/unsaved_edit_guard.dart';
import '../models/personal_workspace.dart';
import '../services/assignment_store.dart';
import '../services/external_link_service.dart';
import 'widgets/journal_buttons.dart';
import 'widgets/journal_grouped_card.dart';

class PersonalWorkScreen extends StatefulWidget {
  const PersonalWorkScreen(
      {super.key, required this.store, required this.assignmentId});
  final AssignmentStore store;
  final String assignmentId;
  @override
  State<PersonalWorkScreen> createState() => _PersonalWorkState();
}

class _PersonalWorkState extends State<PersonalWorkScreen> {
  late final int epoch;
  late final String? _accountHashAtStart;
  late final TextEditingController note;
  late List<PersonalStep> steps;
  late List<PersonalLink> links, files;
  bool busy = false;
  bool _dirty = false;
  bool _saving = false;
  UnsavedEditGuard? _leaveGuard;

  void _showStatusMessage(String text) {
    if (!mounted) return;
    showJournalMessage(context, text);
  }

  @override
  void initState() {
    super.initState();
    epoch = widget.store.accountEpoch;
    _accountHashAtStart = widget.store.accountHash;
    final data =
        widget.store.personal.work[widget.assignmentId] ?? const PersonalWork();
    note = TextEditingController(text: data.note);
    note.addListener(_markDirty);
    steps = [...data.steps];
    links = [...data.links];
    files = [...data.files];
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final guard = UnsavedEditGuardScope.maybeOf(context);
    if (identical(guard, _leaveGuard)) return;
    _leaveGuard?.unregister(this);
    _leaveGuard = guard;
    _leaveGuard?.register(
      this,
      routeScope: '/personal',
      hasUnsavedChanges: () => _dirty || _saving,
      draftRevision: () =>
          '$_dirty|${note.text}|${steps.length}|${links.length}|${files.length}|'
          '${steps.fold<int>(0, (value, step) => value ^ step.text.hashCode ^ (step.done ? 1 : 0))}',
      blocksNavigation: () => _saving,
      confirmDiscard: _confirmDiscard,
      isStale: () =>
          !widget.store.isAuthenticated ||
          widget.store.accountEpoch != epoch ||
          widget.store.accountHash != _accountHashAtStart,
    );
  }

  Future<bool> _requestLeave() async {
    final guard = _leaveGuard;
    if (guard != null) return guard.confirmLeave();
    return _confirmDiscard();
  }

  void _markDirty() {
    if (!_dirty && mounted) setState(() => _dirty = true);
  }

  void _removeStepWithUndo(int index) {
    if (index < 0 || index >= steps.length) return;
    final removed = steps[index];
    setState(() {
      steps.removeAt(index);
      _dirty = true;
    });
    showJournalMessage(
      context,
      '已移除「${removed.text}」',
      action: SnackBarAction(
        label: '撤销',
        onPressed: () {
          if (!mounted) return;
          setState(() {
            steps.insert(index.clamp(0, steps.length), removed);
            _dirty = true;
          });
        },
      ),
    );
  }

  Future<bool> _confirmDiscard() async {
    if (_saving) {
      _showStatusMessage('个人记录正在保存，请稍候再离开');
      return false;
    }
    final result = await showUnsavedEditDialog(
      context: context,
      guard: _leaveGuard,
      builder: (c) {
        final journal = Journal.of(c);
        return AlertDialog(
          title: const Text('放弃未保存的修改？'),
          content: const Text('备注、清单、链接或文件关联的修改尚未保存。'),
          actions: [
            TextButton(
              style: TextButton.styleFrom(foregroundColor: journal.berry),
              onPressed: () => Navigator.pop(c, true),
              child: const Text('放弃修改'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('继续编辑'),
            ),
          ],
        );
      },
    );
    return result == true;
  }

  @override
  void dispose() {
    _leaveGuard?.unregister(this);
    note.removeListener(_markDirty);
    note.dispose();
    super.dispose();
  }

  Future<List<String>?> input(String title, List<String> labels,
      {List<String>? initial}) async {
    final controllers = [
      for (var i = 0; i < labels.length; i++)
        TextEditingController(text: initial?[i])
    ];
    String? validationError;
    final result = await showDialog<List<String>>(
        context: context,
        builder: (c) => StatefulBuilder(
            builder: (c, setDialogState) => AlertDialog(
                    title: Text(title),
                    content: SingleChildScrollView(
                        child:
                            Column(mainAxisSize: MainAxisSize.min, children: [
                      for (var i = 0; i < labels.length; i++)
                        Padding(
                            padding: const EdgeInsets.only(bottom: 12),
                            child: TextField(
                                controller: controllers[i],
                                onChanged: (_) {
                                  if (validationError != null) {
                                    setDialogState(
                                        () => validationError = null);
                                  }
                                },
                                maxLength: i == 0 ? 200 : 4096,
                                decoration:
                                    InputDecoration(labelText: labels[i]))),
                      if (validationError != null)
                        Semantics(
                            liveRegion: true,
                            child: Text(validationError!,
                                style: TextStyle(color: Journal.of(c).berry)))
                    ])),
                    actions: [
                      TextButton(
                          onPressed: () => Navigator.pop(c),
                          child: const Text('取消')),
                      FilledButton(
                          onPressed: () {
                            final values =
                                controllers.map((v) => v.text.trim()).toList();
                            final missing = values.indexWhere((v) => v.isEmpty);
                            if (missing >= 0) {
                              setDialogState(() =>
                                  validationError = '请填写${labels[missing]}');
                              return;
                            }
                            if (values.length == 2 &&
                                !PersonalWorkspace.validUrl(values[1])) {
                              setDialogState(() =>
                                  validationError = '请输入不含账号信息的 HTTPS 链接');
                              return;
                            }
                            Navigator.pop(c, values);
                          },
                          child: const Text('添加'))
                    ])));
    // Controllers belong to dialog fields until their exit animation completes.
    Future<void>.delayed(const Duration(milliseconds: 350), () {
      for (final c in controllers) {
        c.dispose();
      }
    });
    return result;
  }

  Future<void> save() async {
    if (busy) return;
    final editorRoute = ModalRoute.of(context);
    setState(() {
      busy = true;
      _saving = true;
    });
    final value = PersonalWork(
        note: note.text,
        steps: [...steps],
        links: [...links],
        files: [...files]);
    final saved = await widget.store
        .savePersonal((w) => w.withWork(widget.assignmentId, value), epoch);
    // Store notifications also refresh GoRouter. Let that refresh settle before
    // popping, otherwise its pending parse can restore the page just popped.
    if (saved) await WidgetsBinding.instance.endOfFrame;
    if (!mounted) return;
    if (saved) {
      _saving = false;
      _dirty = false;
      if (editorRoute?.isCurrent == false) {
        setState(() => busy = false);
        _showStatusMessage('个人记录已保存');
        return;
      }
      // Shell routes use a nested navigator; let the router pop its own stack.
      final router = GoRouter.maybeOf(context);
      if (router != null && router.canPop()) {
        router.pop();
      } else if (router == null && Navigator.of(context).canPop()) {
        Navigator.pop(context);
      } else {
        setState(() => busy = false);
        _showStatusMessage('个人记录已保存');
      }
      return;
    }
    setState(() {
      busy = false;
      _saving = false;
    });
    _showStatusMessage('未能保存，输入仍保留。账号变化时请返回后重新编辑。');
  }

  @override
  Widget build(BuildContext context) {
    final journal = Journal.of(context);
    return PopScope(
        canPop: !_dirty && !_saving,
        onPopInvokedWithResult: (didPop, result) async {
          if (didPop || (!_dirty && !_saving)) return;
          final router = GoRouter.maybeOf(context);
          final guard = _leaveGuard;
          if (guard != null) {
            await guard.navigate(
              owner: this,
              isCurrent: () => mounted,
              action: () {
                if (!context.mounted) return;
                if (router != null && router.canPop()) {
                  router.pop();
                } else {
                  Navigator.of(context).pop();
                }
              },
            );
            return;
          }
          final leave = await _requestLeave();
          if (!leave || !context.mounted) return;
          if (router != null && router.canPop()) {
            router.pop();
          } else {
            Navigator.of(context).pop();
          }
        },
        child: Scaffold(
            backgroundColor: journal.paper,
            appBar: AppBar(
              backgroundColor: journal.paper,
              title: const Text('个人清单与备注'),
            ),
            body: LayoutBuilder(
              builder: (context, constraints) {
                final horizontal =
                    math.max(16.0, (constraints.maxWidth - 680.0) / 2.0);
                return ListView(
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  padding: JournalLayout.subpagePadding(
                    context,
                    horizontal: horizontal,
                    top: 12,
                  ),
                  children: [
                    Text(
                      widget.store.findAssignment(widget.assignmentId)?.title ??
                          '本机个人记录',
                      style: journal.pageTitle,
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '这里的勾选只表示个人进度，不代表学习通已提交。更改后请保存。',
                      style: journal.metadata,
                    ),
                    const SizedBox(height: 14),
                    JournalGroupedCard(
                      padding: const EdgeInsets.all(14),
                      children: [
                        TextField(
                          controller: note,
                          maxLength: 10000,
                          minLines: 3,
                          maxLines: 8,
                          enabled: !busy,
                          decoration: const InputDecoration(labelText: '我的备注'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    JournalGroupedCard(
                      title:
                          '个人清单 · ${steps.where((s) => s.done).length}/${steps.length}',
                      dividerIndent: 16,
                      children: [
                        for (var i = 0; i < steps.length; i++)
                          Row(children: [
                            Expanded(
                              child: CheckboxListTile(
                                controlAffinity:
                                    ListTileControlAffinity.leading,
                                contentPadding: const EdgeInsets.only(left: 4),
                                value: steps[i].done,
                                onChanged: busy
                                    ? null
                                    : (v) {
                                        final next = v ?? false;
                                        JournalMotion.selectionTick(
                                            widget.store.display);
                                        setState(() {
                                          steps[i] = PersonalStep(steps[i].text,
                                              done: next);
                                          _dirty = true;
                                        });
                                      },
                                title: Text(
                                  steps[i].text,
                                  style: steps[i].done
                                      ? journal.entryTitle.copyWith(
                                          color: journal.subtle,
                                          decoration:
                                              TextDecoration.lineThrough,
                                          decorationColor: journal.subtle,
                                        )
                                      : journal.entryTitle,
                                ),
                              ),
                            ),
                            IconButton(
                              tooltip: '移除清单项：${steps[i].text}',
                              onPressed:
                                  busy ? null : () => _removeStepWithUndo(i),
                              icon: const Icon(Icons.close_rounded, size: 19),
                            ),
                          ]),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 4),
                            child: TextButton.icon(
                              onPressed: busy || steps.length >= 50
                                  ? null
                                  : () async {
                                      final v = await input('添加清单项', ['要做的事']);
                                      if (mounted && v != null) {
                                        setState(() {
                                          steps.add(PersonalStep(v[0]));
                                          _dirty = true;
                                        });
                                      }
                                    },
                              icon: const Icon(Icons.add_rounded),
                              label: const Text('添加清单项'),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    JournalGroupedCard(
                      title: '资料链接',
                      dividerIndent: 16,
                      children: [
                        for (var i = 0; i < links.length; i++)
                          ListTile(
                            title:
                                Text(links[i].label, style: journal.entryTitle),
                            subtitle: Text(
                              links[i].url,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: journal.metadata,
                            ),
                            onTap: busy
                                ? null
                                : () async {
                                    final ok = await ExternalLinkService()
                                        .openBrowser(links[i].url);
                                    if (mounted && !ok) {
                                      _showStatusMessage('未能打开浏览器，请重试');
                                    }
                                  },
                            trailing: IconButton(
                              tooltip: '移除链接',
                              onPressed: busy
                                  ? null
                                  : () => setState(() {
                                        links.removeAt(i);
                                        _dirty = true;
                                      }),
                              icon: const Icon(Icons.close_rounded, size: 19),
                            ),
                          ),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 4),
                            child: TextButton.icon(
                              onPressed: busy || links.length >= 20
                                  ? null
                                  : () async {
                                      final v = await input(
                                          '添加资料链接', ['名称', 'HTTPS 地址']);
                                      if (mounted && v != null) {
                                        setState(() {
                                          links.add(PersonalLink(v[0], v[1]));
                                          _dirty = true;
                                        });
                                      }
                                    },
                              icon: const Icon(Icons.link_rounded),
                              label: const Text('添加资料链接'),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    JournalGroupedCard(
                      title: '本地文件',
                      infoTitle: '本地文件关联说明',
                      infoItems: const [
                        '只关联本设备的文件授权，不复制或上传；加密备份不包含文件及其关联。文件移走或授权失效时请重新选择。',
                      ],
                      dividerIndent: 16,
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
                          child: Text(
                            '仅关联本机文件，不纳入云端与加密备份。',
                            style: journal.metadata,
                          ),
                        ),
                        for (var i = 0; i < files.length; i++)
                          ListTile(
                            title:
                                Text(files[i].label, style: journal.entryTitle),
                            leading:
                                const Icon(Icons.attach_file_rounded, size: 20),
                            onTap: busy
                                ? null
                                : () async {
                                    final ok = await widget
                                        .store.personalFileService
                                        .open(files[i].url);
                                    if (mounted && !ok) {
                                      _showStatusMessage(
                                        '文件已失效或没有可用的打开应用，请重新关联。',
                                      );
                                    }
                                  },
                            trailing: IconButton(
                              tooltip: '移除文件关联',
                              onPressed: busy
                                  ? null
                                  : () => setState(() {
                                        files.removeAt(i);
                                        _dirty = true;
                                      }),
                              icon: const Icon(Icons.close_rounded, size: 19),
                            ),
                          ),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 4),
                            child: TextButton.icon(
                              onPressed: busy || files.length >= 10
                                  ? null
                                  : () async {
                                      setState(() => busy = true);
                                      try {
                                        final file = await widget
                                            .store.personalFileService
                                            .pick();
                                        if (mounted &&
                                            file != null &&
                                            !files.any(
                                                (f) => f.url == file.url)) {
                                          setState(() {
                                            files.add(file);
                                            _dirty = true;
                                          });
                                        }
                                      } catch (error) {
                                        if (mounted) {
                                          _showStatusMessage(
                                            error is PlatformException &&
                                                    error.code == 'file_access'
                                                ? '系统未授予持久读取权限，请在文件选择器的“内部存储”中重选本机文件。'
                                                : '文件未能关联，请重试',
                                          );
                                        }
                                      } finally {
                                        if (mounted) {
                                          setState(() => busy = false);
                                        }
                                      }
                                    },
                              icon: const Icon(Icons.folder_open_rounded),
                              label: const Text('关联本地文件'),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 18),
                    JournalPrimaryButton(
                      loading: busy,
                      label: busy ? '正在处理…' : '保存个人记录',
                      onPressed: busy ? null : save,
                    ),
                  ],
                );
              },
            )));
  }
}

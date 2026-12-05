import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../app/journal.dart';
import '../app/journal_motion.dart';
import '../app/transient_feedback.dart';
import '../app/unsaved_edit_guard.dart';
import '../models/manual_attachment.dart';
import '../models/study_notebook.dart';
import '../services/assignment_query.dart';
import '../services/assignment_store.dart';
import 'reminder_status_screen.dart';
import 'widgets/journal_buttons.dart';
import 'widgets/journal_grouped_card.dart';
import 'widgets/journal_picker_sheet.dart';
import 'widgets/journal_segmented_control.dart';
import 'widgets/manual_attachment_picker_section.dart';

String manualTime(DateTime? at) => at == null
    ? '未安排时间'
    : '${DateFormat('yyyy-MM-dd HH:mm').format(AssignmentQuery.beijing(at))} 北京时间';

class ManualEntryEditor extends StatefulWidget {
  const ManualEntryEditor({
    super.key,
    required this.store,
    this.entry,
    this.entryId,
    this.initialDay,
    this.initialCourse,
    this.initialKind,
    this.routeScope = '/agenda',
  });
  final AssignmentStore store;
  final ManualEntry? entry;
  final String? entryId;
  final DateTime? initialDay;

  /// Prefills the course for a new entry, e.g. from an empty course filter.
  final String? initialCourse;
  final String? initialKind;
  final String routeScope;
  @override
  State<ManualEntryEditor> createState() => _EditorState();
}

class _EditorState extends State<ManualEntryEditor> {
  static DateTime _defaultAtForDay(DateTime day) =>
      DateTime.utc(day.year, day.month, day.day, 9, 0)
          .subtract(const Duration(hours: 8))
          .toLocal();

  final form = GlobalKey<FormState>();
  final _titleFieldKey = GlobalKey();
  final _timeSectionKey = GlobalKey();
  final _minutesFieldKey = GlobalKey();
  late final int epoch;
  late final String? _accountHashAtStart;

  late final TextEditingController title;
  late final TextEditingController course;
  late final TextEditingController location;
  late final TextEditingController note;
  late final TextEditingController minutes;
  late String kind;
  late bool remind;
  late DateTime? at;
  ManualEntry? _entry;
  bool _missingEntry = false;
  bool busy = false;
  bool _dirty = false;
  bool _saving = false;
  bool _submitted = false;
  late String _initialSnapshot;
  UnsavedEditGuard? _leaveGuard;
  String? error;
  String? _timeError;
  List<ManualAttachment> _attachments = const [];
  final Set<String> _draftAddedPaths = {};
  final Set<String> _pendingDeletedDraftPaths = {};
  String? _attachmentHint;
  String? _attachmentRoot;

  String _currentSnapshot() =>
      '${title.text}|${course.text}|${location.text}|${note.text}|'
      '${minutes.text}|$kind|$remind|${at?.toUtc().millisecondsSinceEpoch}|'
      '${_attachments.map((a) => a.relativePath).join(',')}';

  void _syncDirtyState() {
    final nextDirty = _currentSnapshot() != _initialSnapshot;
    if (nextDirty != _dirty && mounted) {
      setState(() => _dirty = nextDirty);
    } else {
      _dirty = nextDirty;
    }
  }

  @override
  void initState() {
    super.initState();
    epoch = widget.store.accountEpoch;
    _accountHashAtStart = widget.store.accountHash;
    _entry = widget.entry ??
        (widget.entryId == null
            ? null
            : widget.store.notebook.entries
                .where((item) => item.id == widget.entryId)
                .firstOrNull);
    _missingEntry =
        widget.entry == null && widget.entryId != null && _entry == null;
    _attachments = List<ManualAttachment>.from(
      _entry?.attachments ?? const <ManualAttachment>[],
    );
    _attachmentRoot = widget.store.manualAttachmentService.cachedRootPath;
    if (_attachments.isNotEmpty) {
      unawaited(_ensureAttachmentRoot());
    }
    title = TextEditingController(text: _entry?.title);
    course = TextEditingController(
        text: _entry?.course ?? widget.initialCourse?.trim());
    location = TextEditingController(text: _entry?.location);
    note = TextEditingController(text: _entry?.note);
    minutes = TextEditingController(text: '${_entry?.minutes ?? 0}');
    kind = _entry?.kind ??
        (widget.initialKind == ManualEntry.kindExam
            ? ManualEntry.kindExam
            : ManualEntry.kindTodo);
    remind = _entry?.remind ?? false;
    at = _entry?.at ??
        (widget.initialDay == null
            ? null
            : _defaultAtForDay(widget.initialDay!));
    for (final c in [title, course, location, note, minutes]) {
      c.addListener(_markDirty);
    }
    _initialSnapshot = _currentSnapshot();
  }

  Future<void> _ensureAttachmentRoot() async {
    final root = await widget.store.manualAttachmentService.getAttachmentRoot();
    if (!mounted || root == null || root == _attachmentRoot) return;
    setState(() => _attachmentRoot = root);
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
      routeScope: widget.routeScope,
      hasUnsavedChanges: () => _dirty || _saving,
      draftRevision: _currentSnapshot,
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
    if (guard != null) return guard.confirmLeave(owner: this);
    return _confirmDiscard();
  }

  void _markDirty() {
    _syncDirtyState();
  }

  Future<bool> _confirmDiscard() async {
    if (_saving) {
      setState(() => error = '个人安排正在保存，请稍候再离开');
      return false;
    }
    final result = await showUnsavedEditDialog(
      context: context,
      guard: _leaveGuard,
      builder: (c) {
        final dialogJournal = Journal.of(c);
        return AlertDialog(
          title: const Text('放弃未保存的修改？'),
          content: const Text('这项个人安排的修改尚未保存。'),
          actions: [
            TextButton(
              style: TextButton.styleFrom(
                foregroundColor: dialogJournal.berry,
              ),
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
    if (_draftAddedPaths.isNotEmpty) {
      final cleanup = _draftAddedPaths.toList();
      _draftAddedPaths.clear();
      unawaited(widget.store.manualAttachmentService.deleteFiles(cleanup));
    }
    _leaveGuard?.unregister(this);
    for (final c in [title, course, location, note, minutes]) {
      c.removeListener(_markDirty);
      c.dispose();
    }
    super.dispose();
  }

  int get _remainingImageSlots => (ManualAttachment.maxImagesPerEntry -
          _attachments.where((a) => a.isImage).length)
      .clamp(0, ManualAttachment.maxImagesPerEntry);

  int get _remainingTotalSlots =>
      (ManualAttachment.maxAttachmentsPerEntry - _attachments.length)
          .clamp(0, ManualAttachment.maxAttachmentsPerEntry);

  void _acceptAttachments(
    List<ManualAttachment> incoming, {
    String? hint,
  }) {
    final kept = <ManualAttachment>[..._attachments];
    final rejectedPaths = <String>[];
    var imageCount = kept.where((a) => a.isImage).length;
    var capHit = false;
    for (final item in incoming) {
      if (kept.length >= ManualAttachment.maxAttachmentsPerEntry ||
          (item.isImage && imageCount >= ManualAttachment.maxImagesPerEntry)) {
        capHit = true;
        rejectedPaths.add(item.relativePath);
        continue;
      }
      if (kept.any((existing) => existing.relativePath == item.relativePath)) {
        continue;
      }
      kept.add(item);
      _draftAddedPaths.add(item.relativePath);
      if (item.isImage) imageCount++;
    }
    if (rejectedPaths.isNotEmpty) {
      unawaited(
          widget.store.manualAttachmentService.deleteFiles(rejectedPaths));
    }
    setState(() {
      _attachments = kept;
      _dirty = _currentSnapshot() != _initialSnapshot;
      _attachmentHint = capHit ? '已达到附件数量上限，超出部分未添加' : hint;
    });
    if (kept.isNotEmpty) {
      unawaited(_ensureAttachmentRoot());
    }
  }

  Future<void> _capturePhoto() async {
    if (busy || _remainingImageSlots <= 0 || _remainingTotalSlots <= 0) {
      return;
    }
    setState(() {
      busy = true;
      _attachmentHint = null;
    });
    try {
      final result = await widget.store.manualAttachmentService.capturePhoto();
      if (!mounted) {
        final att = result.attachment;
        if (att != null) {
          unawaited(widget.store.manualAttachmentService
              .deleteFiles([att.relativePath]));
        }
        return;
      }
      if (result.attachment != null) {
        _acceptAttachments([result.attachment!]);
      } else if (!result.cancelled) {
        setState(() => _attachmentHint = result.message);
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _pickImages() async {
    if (busy) return;
    final allowed = _remainingImageSlots < _remainingTotalSlots
        ? _remainingImageSlots
        : _remainingTotalSlots;
    if (allowed <= 0) {
      setState(() => _attachmentHint = '图片已达 9 张上限');
      return;
    }
    setState(() {
      busy = true;
      _attachmentHint = null;
    });
    try {
      final result = await widget.store.manualAttachmentService
          .pickImages(maxCount: allowed);
      if (!mounted) {
        if (result.attachments.isNotEmpty) {
          unawaited(widget.store.manualAttachmentService.deleteFiles(
            result.attachments.map((a) => a.relativePath),
          ));
        }
        return;
      }
      if (result.attachments.isNotEmpty) {
        _acceptAttachments(result.attachments, hint: result.message);
      } else if (result.message != null) {
        setState(() => _attachmentHint = result.message);
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _pickAttachmentFile() async {
    if (busy) return;
    if (_remainingTotalSlots <= 0) {
      setState(() => _attachmentHint = '已达单条 20 个附件上限');
      return;
    }
    setState(() {
      busy = true;
      _attachmentHint = null;
    });
    try {
      final result =
          await widget.store.manualAttachmentService.pickAttachmentFile();
      if (!mounted) {
        final att = result.attachment;
        if (att != null) {
          unawaited(widget.store.manualAttachmentService
              .deleteFiles([att.relativePath]));
        }
        return;
      }
      if (result.attachment != null) {
        _acceptAttachments([result.attachment!]);
      } else if (!result.cancelled) {
        setState(() => _attachmentHint = result.message);
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  void _removeAttachment(ManualAttachment target) {
    if (busy) return;
    final originalIndex = _attachments
        .indexWhere((item) => item.relativePath == target.relativePath);
    if (originalIndex < 0) return;
    final wasDraftAdded = _draftAddedPaths.contains(target.relativePath);
    setState(() {
      _attachments = [
        for (final item in _attachments)
          if (item.relativePath != target.relativePath) item,
      ];
      if (wasDraftAdded) {
        _pendingDeletedDraftPaths.add(target.relativePath);
      }
      _dirty = _currentSnapshot() != _initialSnapshot;
      _attachmentHint = null;
    });
    showJournalMessage(
      context,
      '已移除附件「${target.name}」',
      action: SnackBarAction(
        label: '撤销',
        onPressed: () {
          if (!mounted || busy) return;
          if (_attachments.any((item) =>
              item.relativePath == target.relativePath ||
              item.id == target.id)) {
            return;
          }
          if (_remainingTotalSlots <= 0) {
            setState(() {
              _attachmentHint =
                  '已达单条 ${ManualAttachment.maxAttachmentsPerEntry} 个附件上限，请先移除其他附件再恢复';
            });
            showJournalMessage(
              context,
              '已达单条 ${ManualAttachment.maxAttachmentsPerEntry} 个附件上限，请先腾出位置',
            );
            return;
          }
          if (target.isImage && _remainingImageSlots <= 0) {
            setState(() {
              _attachmentHint =
                  '图片已达 ${ManualAttachment.maxImagesPerEntry} 张上限，请先移除其他图片再恢复';
            });
            showJournalMessage(
              context,
              '图片已达 ${ManualAttachment.maxImagesPerEntry} 张上限，请先腾出位置',
            );
            return;
          }
          setState(() {
            final restored = List<ManualAttachment>.of(_attachments);
            final insertAt = originalIndex.clamp(0, restored.length);
            restored.insert(insertAt, target);
            _attachments = restored;
            _pendingDeletedDraftPaths.remove(target.relativePath);
            _attachmentHint = null;
            _dirty = _currentSnapshot() != _initialSnapshot;
          });
        },
      ),
    );
  }

  Future<void> chooseDate() async {
    final anchor = at ??
        (widget.initialDay == null
            ? DateTime.now()
            : _defaultAtForDay(widget.initialDay!));
    final start = AssignmentQuery.beijing(anchor);
    final d = await showDatePicker(
        context: context,
        initialDate: DateTime(start.year, start.month, start.day),
        firstDate: DateTime(2000),
        lastDate: DateTime(2200, 12, 31));
    if (!mounted || d == null) return;
    final t = await showTimePicker(
        context: context,
        initialTime: TimeOfDay(hour: start.hour, minute: start.minute));
    if (mounted && t != null) {
      setState(() {
        at = DateTime.utc(d.year, d.month, d.day, t.hour, t.minute)
            .subtract(const Duration(hours: 8));
        _timeError = null;
        _dirty = _currentSnapshot() != _initialSnapshot;
      });
    }
  }

  Future<void> chooseCourse() async {
    final names = <String>[];
    final seen = <String>{};
    for (final item in widget.store.courses) {
      if (seen.add(item.name)) names.add(item.name);
    }
    final picked = await showJournalPickerSheet<String>(
      context,
      title: '选择课程',
      selectedValue: course.text.trim(),
      searchable: names.length > 5,
      searchHint: '搜索课程...',
      displayPrefs: widget.store.display,
      options: [
        for (final name in names)
          JournalPickerOption<String>(value: name, label: name),
      ],
    );
    if (picked != null && mounted) {
      setState(() {
        course.text = picked;
        _dirty = _currentSnapshot() != _initialSnapshot;
      });
    }
  }

  Future<void> toggleDone() async {
    final entry = _entry;
    if (entry == null || busy) return;
    final nextDone = !entry.done;
    var mergeUnsaved = false;
    if (_dirty) {
      final choice = await showDialog<String>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('存在未保存的修改'),
          content: Text(
            nextDone ? '是否将当前修改一并保存并标记为已完成？' : '是否将当前修改一并保存并恢复为未完成？',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c),
              child: const Text('取消'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(c, 'status_only'),
              child: const Text('仅改状态'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(c, 'save_and_toggle'),
              child: const Text('保存并更新'),
            ),
          ],
        ),
      );
      if (!mounted || choice == null) return;
      mergeUnsaved = choice == 'save_and_toggle';
    }
    if (mergeUnsaved) {
      if (!_validateFormAndScroll()) return;
      final parsedMinutes = _parseMinutes();
      setState(() {
        busy = true;
        _saving = true;
        error = null;
      });
      final updated = ManualEntry(
        id: entry.id,
        title: title.text.trim(),
        kind: kind,
        course: course.text.trim(),
        location: location.text.trim(),
        note: note.text,
        minutes: parsedMinutes,
        at: at,
        remind: at != null && remind,
        done: nextDone,
        updatedAt: DateTime.now(),
        attachments: _attachments,
      );
      final ok = await widget.store.saveNotebook(
        (n) => n.withEntries(
          [...n.entries.where((v) => v.id != updated.id), updated],
        ),
        epoch,
      );
      if (ok) {
        final savedPaths = {
          for (final item in updated.attachments) item.relativePath,
        };
        final discardedDrafts = {
          ..._draftAddedPaths.where((path) => !savedPaths.contains(path)),
          ..._pendingDeletedDraftPaths
              .where((path) => !savedPaths.contains(path)),
        }.toList();
        _draftAddedPaths.clear();
        _pendingDeletedDraftPaths.clear();
        if (discardedDrafts.isNotEmpty) {
          unawaited(
            widget.store.manualAttachmentService.deleteFiles(discardedDrafts),
          );
        }
      }
      if (!mounted) return;
      setState(() {
        busy = false;
        _saving = false;
        if (ok) {
          _entry = updated;
          _initialSnapshot = _currentSnapshot();
          _dirty = false;
          error = null;
        } else {
          error = widget.store.operationError ?? '保存失败，请核对账号后重试';
        }
      });
      if (ok) {
        showJournalMessage(context, nextDone ? '已保存并标记完成' : '已保存并恢复未完成');
      } else {
        showJournalMessage(context, error!);
      }
      return;
    }

    setState(() {
      busy = true;
      error = null;
    });
    final ok = await widget.store.saveNotebook(
      (n) => n.withEntries([
        for (final item in n.entries)
          item.id == entry.id ? item.completed(nextDone) : item,
      ]),
      epoch,
    );
    if (!mounted) return;
    setState(() {
      busy = false;
      if (ok) {
        _entry = entry.completed(nextDone);
      } else {
        error = widget.store.operationError ?? '状态保存失败，请核对账号后重试';
      }
    });
    if (ok) {
      showJournalMessage(context, nextDone ? '已标记完成' : '已恢复未完成');
    } else {
      showJournalMessage(context, error!);
    }
  }

  Future<void> deleteEntry() async {
    final entry = _entry;
    if (entry == null || busy) return;
    final journal = Journal.of(context);
    final editorRoute = ModalRoute.of(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('删除这项个人安排？'),
        content: Text(entry.title),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: journal.berry,
              foregroundColor: journal.onPrimaryFill,
            ),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() {
      busy = true;
      _saving = true;
    });
    final ok = await widget.store.saveNotebook(
      (n) => n.withEntries([
        for (final item in n.entries)
          if (item.id != entry.id) item,
      ]),
      epoch,
    );
    if (ok) {
      final discardedDrafts = _draftAddedPaths.toList();
      _draftAddedPaths.clear();
      if (discardedDrafts.isNotEmpty) {
        unawaited(
          widget.store.manualAttachmentService.deleteFiles(discardedDrafts),
        );
      }
      _saving = false;
      _dirty = false;
      await WidgetsBinding.instance.endOfFrame;
    }
    if (!mounted || !ok) {
      if (mounted) {
        setState(() {
          busy = false;
          _saving = false;
          if (!ok) {
            error = widget.store.saveFeedback(
              false,
              successMessage: '',
              failureMessage: '删除失败，请核对账号后重试',
              warnings: widget.store.manualSaveWarnings,
            );
          }
        });
      }
      return;
    }
    final router = GoRouter.maybeOf(context);
    if (editorRoute?.settings is Page && router != null && router.canPop()) {
      router.pop();
    } else {
      Navigator.of(context).pop();
    }
  }

  int _parseMinutes() {
    final trimmed = minutes.text.trim();
    if (trimmed.isEmpty) return 0;
    return int.parse(trimmed);
  }

  void _scrollToKey(GlobalKey key) {
    final target = key.currentContext;
    if (target == null) return;
    unawaited(
      Scrollable.ensureVisible(
        target,
        duration: JournalMotion.duration(
          context,
          const Duration(milliseconds: 220),
        ),
        curve: JournalMotion.easeOut,
        alignment: 0.2,
      ),
    );
  }

  bool _validateFormAndScroll() {
    final titleInvalid = title.text.trim().isEmpty;
    final examMissingTime = kind == 'exam' && at == null;
    final minutesTrimmed = minutes.text.trim();
    final minutesVal =
        minutesTrimmed.isEmpty ? 0 : int.tryParse(minutesTrimmed);
    final minutesInvalid =
        minutesVal == null || minutesVal < 0 || minutesVal > 1440;

    setState(() {
      _submitted = true;
      _timeError = examMissingTime ? '请填写考试日期和时间' : null;
      if (!examMissingTime && error == '请填写考试日期和时间') {
        error = null;
      }
    });
    final formValid = form.currentState!.validate();
    if (!formValid || examMissingTime) {
      if (titleInvalid) {
        _scrollToKey(_titleFieldKey);
      } else if (examMissingTime) {
        _scrollToKey(_timeSectionKey);
      } else if (minutesInvalid) {
        _scrollToKey(_minutesFieldKey);
      }
      return false;
    }
    return true;
  }

  Future<void> save() async {
    if (busy || !_validateFormAndScroll()) return;
    final editorRoute = ModalRoute.of(context);
    setState(() {
      busy = true;
      _saving = true;
      error = null;
    });
    final e = ManualEntry(
        id: _entry?.id ?? widget.store.newManualEntryId(),
        title: title.text.trim(),
        kind: kind,
        course: course.text.trim(),
        location: location.text.trim(),
        note: note.text,
        minutes: _parseMinutes(),
        at: at,
        remind: at != null && remind,
        done: _entry?.done ?? false,
        updatedAt: DateTime.now(),
        attachments: _attachments);
    final ok = await widget.store.saveNotebook(
        (n) => n.withEntries([...n.entries.where((v) => v.id != e.id), e]),
        epoch);
    if (ok) {
      final savedPaths = {for (final item in e.attachments) item.relativePath};
      final discardedDrafts = {
        ..._draftAddedPaths.where((path) => !savedPaths.contains(path)),
        ..._pendingDeletedDraftPaths
            .where((path) => !savedPaths.contains(path)),
      }.toList();
      _draftAddedPaths.clear();
      _pendingDeletedDraftPaths.clear();
      if (discardedDrafts.isNotEmpty) {
        unawaited(
          widget.store.manualAttachmentService.deleteFiles(discardedDrafts),
        );
      }
      _saving = false;
      _initialSnapshot = _currentSnapshot();
      _dirty = false;
      await WidgetsBinding.instance.endOfFrame;
    }
    if (!mounted) return;
    final manualWarnings = widget.store.manualSaveWarnings;
    final feedback = widget.store.saveFeedback(
      ok,
      successMessage: '个人安排已保存',
      failureMessage: '保存失败，输入仍保留，请核对账号后重试',
      warnings: manualWarnings,
    );
    if (ok && editorRoute?.isCurrent != false) {
      if (manualWarnings.isNotEmpty) {
        showJournalMessage(context, feedback);
      }
      final router = GoRouter.maybeOf(context);
      if (editorRoute?.settings is Page && router != null && router.canPop()) {
        router.pop();
      } else {
        Navigator.pop(context);
      }
      return;
    }
    setState(() {
      busy = false;
      _saving = false;
      error = feedback;
    });
  }

  @override
  Widget build(BuildContext context) {
    final journal = Journal.of(context);
    if (_missingEntry) {
      return Scaffold(
        backgroundColor: journal.paper,
        appBar: AppBar(
          backgroundColor: journal.paper,
          title: const Text('个人安排不存在'),
        ),
        body: Padding(
          padding: JournalLayout.subpagePadding(context, top: 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              JournalGroupedCard(
                padding: const EdgeInsets.all(18),
                children: [
                  Text(
                    '这条个人安排已被删除，无法继续编辑。',
                    style: journal.metadata.copyWith(color: journal.ink),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              JournalPrimaryButton(
                label: '返回',
                onPressed: () => Navigator.of(context).maybePop(),
              ),
            ],
          ),
        ),
      );
    }
    return PopScope(
        canPop: !_dirty && !_saving,
        onPopInvokedWithResult: (didPop, result) async {
          if (didPop || (!_dirty && !_saving)) return;
          final editorRoute = ModalRoute.of(context);
          final router = GoRouter.maybeOf(context);
          final guard = _leaveGuard;
          if (editorRoute?.settings is Page &&
              guard != null &&
              router != null &&
              router.canPop()) {
            await guard.navigate(
              owner: this,
              isCurrent: () => mounted,
              action: () {
                if (!context.mounted) return;
                if (router.canPop()) router.pop();
              },
            );
            return;
          }
          final leave = await _requestLeave();
          if (leave && context.mounted) Navigator.of(context).pop();
        },
        child: Scaffold(
            backgroundColor: journal.paper,
            appBar: AppBar(
              backgroundColor: journal.paper,
              title: Text(_entry == null ? '添加个人安排' : '编辑个人安排'),
            ),
            body: Form(
                key: form,
                autovalidateMode: _submitted
                    ? AutovalidateMode.onUserInteraction
                    : AutovalidateMode.disabled,
                child: SingleChildScrollView(
                    keyboardDismissBehavior:
                        ScrollViewKeyboardDismissBehavior.onDrag,
                    padding: JournalLayout.subpagePadding(context),
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 540),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            JournalGroupedCard(
                              padding: const EdgeInsets.all(14),
                              children: [
                                Column(
                                  children: [
                                    TextFormField(
                                        key: _titleFieldKey,
                                        controller: title,
                                        enabled: !busy,
                                        maxLength: 200,
                                        textInputAction: TextInputAction.next,
                                        decoration: const InputDecoration(
                                            labelText: '标题'),
                                        validator: (s) =>
                                            s == null || s.trim().isEmpty
                                                ? '请填写标题'
                                                : null),
                                    const SizedBox(height: 10),
                                    _AgendaKindSegment(
                                      selected: kind,
                                      enabled: !busy,
                                      onChanged: (next) {
                                        JournalMotion.tap(widget.store.display);
                                        setState(() {
                                          kind = next;
                                          if (next != 'exam') _timeError = null;
                                          _dirty = _currentSnapshot() !=
                                              _initialSnapshot;
                                        });
                                      },
                                    ),
                                    const SizedBox(height: 8),
                                    TextFormField(
                                        controller: course,
                                        enabled: !busy,
                                        maxLength: 200,
                                        textInputAction: TextInputAction.next,
                                        decoration: InputDecoration(
                                          labelText: '课程（可选）',
                                          suffixIcon:
                                              widget.store.courses.isEmpty
                                                  ? null
                                                  : IconButton(
                                                      tooltip: '从我的课程选择',
                                                      onPressed: busy
                                                          ? null
                                                          : chooseCourse,
                                                      icon: const Icon(
                                                        Icons.menu_book_rounded,
                                                      ),
                                                    ),
                                        )),
                                    TextFormField(
                                        controller: location,
                                        enabled: !busy,
                                        maxLength: 200,
                                        textInputAction: TextInputAction.next,
                                        decoration: const InputDecoration(
                                            labelText: '地点（可选）')),
                                  ],
                                ),
                              ],
                            ),
                            const SizedBox(height: 12),
                            JournalGroupedCard(
                              key: _timeSectionKey,
                              dividerIndent: 16,
                              children: [
                                ListTile(
                                    contentPadding:
                                        const EdgeInsetsDirectional.only(
                                            start: 16, end: 14),
                                    title: Text(manualTime(at),
                                        style: journal.entryTitle),
                                    subtitle: Text(
                                      _timeError ??
                                          (kind == 'exam'
                                              ? '考试必须填写时间'
                                              : '待办可以暂不安排时间'),
                                      style: _timeError != null
                                          ? journal.metadata
                                              .copyWith(color: journal.berry)
                                          : journal.metadata,
                                    ),
                                    trailing: const Icon(
                                        Icons.calendar_today_rounded,
                                        size: 19),
                                    onTap: busy ? null : chooseDate),
                                if (at != null && kind == 'todo')
                                  Align(
                                    alignment: Alignment.centerLeft,
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 8, vertical: 2),
                                      child: TextButton(
                                          onPressed: busy
                                              ? null
                                              : () => setState(() {
                                                    at = null;
                                                    remind = false;
                                                    _dirty =
                                                        _currentSnapshot() !=
                                                            _initialSnapshot;
                                                  }),
                                          child: const Text('清除时间')),
                                    ),
                                  ),
                                SwitchListTile(
                                    contentPadding: journalSwitchTilePadding,
                                    title: Text('提前30分钟提醒',
                                        style: journal.entryTitle),
                                    subtitle: Text('受通知权限和系统调度限制',
                                        style: journal.metadata),
                                    value: remind,
                                    onChanged: busy || at == null
                                        ? null
                                        : (v) => setState(() {
                                              remind = v;
                                              _dirty = _currentSnapshot() !=
                                                  _initialSnapshot;
                                            })),
                                if (_entry != null)
                                  JournalGroupTile(
                                    icon: Icons.notifications_active_rounded,
                                    title: '提醒状态',
                                    onTap: busy
                                        ? null
                                        : () {
                                            final router =
                                                GoRouter.maybeOf(context);
                                            if (router != null) {
                                              router.push(
                                                '/reminder-status/manual/${Uri.encodeComponent(_entry!.id)}?unsaved=${_dirty ? 1 : 0}',
                                              );
                                            } else {
                                              Navigator.of(context,
                                                      rootNavigator: true)
                                                  .push(
                                                MaterialPageRoute<void>(
                                                  builder: (_) =>
                                                      ReminderStatusScreen(
                                                    store: widget.store,
                                                    kind: 'manual',
                                                    id: _entry!.id,
                                                    hasUnsavedEdits: _dirty,
                                                  ),
                                                ),
                                              );
                                            }
                                          },
                                  ),
                              ],
                            ),
                            const SizedBox(height: 12),
                            JournalGroupedCard(
                              padding: const EdgeInsets.all(14),
                              children: [
                                Column(
                                  children: [
                                    TextFormField(
                                        key: _minutesFieldKey,
                                        controller: minutes,
                                        enabled: !busy,
                                        keyboardType: TextInputType.number,
                                        textInputAction: TextInputAction.next,
                                        decoration: const InputDecoration(
                                            labelText: '预计分钟（留空或0表示未填写）'),
                                        validator: (s) {
                                          final trimmed = s?.trim() ?? '';
                                          if (trimmed.isEmpty) return null;
                                          final v = int.tryParse(trimmed);
                                          return v == null || v < 0 || v > 1440
                                              ? '请输入0–1440的整数'
                                              : null;
                                        }),
                                    const SizedBox(height: 12),
                                    TextFormField(
                                        controller: note,
                                        enabled: !busy,
                                        maxLength: 10000,
                                        minLines: 3,
                                        maxLines: 8,
                                        decoration: const InputDecoration(
                                            labelText: '备注')),
                                  ],
                                ),
                              ],
                            ),
                            const SizedBox(height: 12),
                            ManualAttachmentPickerSection(
                              attachments: _attachments,
                              service: widget.store.manualAttachmentService,
                              busy: busy,
                              rootPath: _attachmentRoot,
                              statusHint: _attachmentHint,
                              onCapturePhoto: _capturePhoto,
                              onPickImages: _pickImages,
                              onPickFile: _pickAttachmentFile,
                              onRemove: _removeAttachment,
                            ),
                            if (error != null)
                              Padding(
                                padding: const EdgeInsets.only(top: 10),
                                child: Semantics(
                                  key: const ValueKey('manual-editor-feedback'),
                                  liveRegion: true,
                                  child: Text(
                                    error!,
                                    style: journal.metadata
                                        .copyWith(color: journal.berry),
                                  ),
                                ),
                              ),
                            const SizedBox(height: 16),
                            JournalPrimaryButton(
                              loading: busy,
                              label: busy ? '正在保存…' : '保存个人安排',
                              onPressed: busy ? null : save,
                            ),
                            if (_entry != null) ...[
                              const SizedBox(height: 8),
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: [
                                  OutlinedButton.icon(
                                    onPressed: busy ? null : toggleDone,
                                    icon: Icon(
                                      _entry!.done
                                          ? Icons.undo_rounded
                                          : Icons.check_rounded,
                                    ),
                                    label: Text(
                                      _entry!.done ? '恢复未完成' : '标记完成',
                                    ),
                                  ),
                                  TextButton.icon(
                                    style: TextButton.styleFrom(
                                      foregroundColor: journal.berry,
                                    ),
                                    onPressed: busy ? null : deleteEntry,
                                    icon: const Icon(
                                        Icons.delete_outline_rounded),
                                    label: const Text('删除个人安排'),
                                  ),
                                ],
                              ),
                            ],
                          ],
                        ),
                      ),
                    )))));
  }
}

class _AgendaKindSegment extends StatelessWidget {
  const _AgendaKindSegment({
    required this.selected,
    required this.enabled,
    required this.onChanged,
  });

  final String selected;
  final bool enabled;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    return JournalSegmentedControl<String>(
      selected: selected,
      enabled: enabled,
      onChanged: onChanged,
      options: const [
        JournalSegmentOption<String>(value: 'todo', label: '待办'),
        JournalSegmentOption<String>(value: 'exam', label: '考试'),
      ],
    );
  }
}

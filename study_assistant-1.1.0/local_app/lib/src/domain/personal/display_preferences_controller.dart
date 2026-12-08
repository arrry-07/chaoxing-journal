/// 设备级显示偏好领域控制器（主题模式、字体、紧凑卡片、伴侣开关与已忽略更新版本）。
///
/// 调用方必须遵守的不变量：
/// 1. 独立轻量写队列：显示偏好写入固定走独立的 `_displayWrites` 队列，不进入全局
///    `SerialOperationQueue`，确保切主题/排版不阻塞课业同步且不触发全局加载态。
/// 2. 主题并发守卫：同步桌面小组件主题前须复核当前会话与最新主题状态，防止迟到写入倒退界面主题。
/// 3. 窄更新版本端口：同时以 `IgnoredUpdateVersionStore` 窄接口向更新模块提供已忽略版本持久化，
///    不向 UI 暴露完整设备围栏写权限。
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:journal_core/journal_core.dart';
import 'package:journal_data/journal_data.dart';

import '../../services/widget_snapshot_service.dart';
import '../session/session_context.dart';
import '../session/session_read_port.dart';
import 'personal_error.dart';

/// Cross-domain callbacks bridging [DisplayPreferencesController] with
/// `PersonalController` and `ReminderController`.
@immutable
class DisplayPreferencesCollaborationHooks {
  const DisplayPreferencesCollaborationHooks({
    this.readCourseworkState,
    this.readTermCatalog,
    this.readCourseAssignments,
    this.syncWidgetThemeOnRestore,
    this.syncWidgetThemeOnDisplayChange,
    this.onPublish,
  });

  final LocalCourseworkState Function()? readCourseworkState;
  final CourseTermCatalog? Function()? readTermCatalog;
  final List<Assignment> Function()? readCourseAssignments;
  final Future<void> Function(JournalThemeMode mode)? syncWidgetThemeOnRestore;
  final Future<String?> Function(
    JournalThemeMode mode, {
    required bool Function() isCurrentTheme,
  })?
  syncWidgetThemeOnDisplayChange;
  final VoidCallback? onPublish;
}

/// Domain controller owning device-scoped [DisplayPreferences] and its
/// independent `_displayWrites` serialization queue (`C3.4`, ruling `P3-1`).
///
/// Display preference writes deliberately run outside the application-wide
/// `SerialOperationQueue` so theme, font, compact-card, or buddy toggles never
/// block on in-flight coursework syncs or toggle the global `isLoading` state.
class DisplayPreferencesController extends ChangeNotifier {
  DisplayPreferencesController({
    required SessionReadPort session,
    required this.deviceSettings,
    required this.widgetSnapshotService,
    DateTime Function()? clock,
    DisplayPreferencesCollaborationHooks hooks =
        const DisplayPreferencesCollaborationHooks(),
  }) : _session = session,
       _clock = clock ?? DateTime.now,
       _hooks = hooks;

  final SessionReadPort _session;
  final DeviceSettingsAndFenceRepository deviceSettings;
  final WidgetSnapshotService widgetSnapshotService;
  final DateTime Function() _clock;
  DisplayPreferencesCollaborationHooks _hooks;

  final ValueNotifier<DisplayPreferences> _displayNotifier =
      ValueNotifier<DisplayPreferences>(const DisplayPreferences());

  Future<void>? _displayWrites;
  int _displayRevision = 0;
  bool _disposed = false;

  void bindHooks(DisplayPreferencesCollaborationHooks hooks) {
    _hooks = hooks;
  }

  ValueListenable<DisplayPreferences> get displayListenable => _displayNotifier;

  DisplayPreferences get display => _displayNotifier.value;

  set display(DisplayPreferences next) {
    if (_disposed) return;
    _displayRevision++;
    _displayNotifier.value = next;
  }

  Future<void> restoreDisplayPreferencesStage() async {
    final loaded = await deviceSettings.loadDisplayPreferences();
    if (!_disposed) {
      _displayRevision++;
      _displayNotifier.value = loaded;
    }
    await _hooks.syncWidgetThemeOnRestore?.call(loaded.themeMode);
  }

  Future<String?> saveDisplay(DisplayPreferences next) {
    final snap = _session.captureSnapshot();
    final revision = ++_displayRevision;
    // Append onto the independent preference queue BEFORE updating
    // ValueNotifier / ChangeNotifier listeners so synchronous reentrant saves
    // triggered inside listener callbacks persist strictly after this write.
    final write = (_displayWrites ?? Future<void>.value()).then(
      (_) => deviceSettings.saveDisplayPreferences(next),
    );
    _displayWrites = write.then<void>((_) {}, onError: (Object _) {});
    if (!_disposed) {
      _displayNotifier.value = next;
    }
    if (_displayRevision == revision) {
      _publish();
    }
    return _finishDisplaySave(next, write, snap);
  }

  Future<String?> _finishDisplaySave(
    DisplayPreferences next,
    Future<DisplayPreferencesSaveResult> write,
    SessionSnapshot snap,
  ) async {
    final DisplayPreferencesSaveResult changes;
    try {
      changes = await write;
    } on Object {
      return DomainErrorMessages.describe(
        const DisplayPreferencesSaveFailedError(),
      );
    }
    String? widgetError;
    if (changes.rangeChanged &&
        _session.isSessionCurrent(snap) &&
        display.widgetRange == next.widgetRange) {
      final effectiveCoursework = snap.authenticated
          ? (_hooks.readCourseworkState?.call() ??
                const LocalCourseworkState.empty())
          : const LocalCourseworkState.empty();
      final now = _clock();
      final activeCatalog = snap.authenticated
          ? _hooks.readTermCatalog?.call()
          : null;
      final items = next.forWidget(
        snap.authenticated
            ? (_hooks.readCourseAssignments?.call() ?? const <Assignment>[])
            : <Assignment>[],
        now,
        coursework: effectiveCoursework,
      );
      try {
        await _session.runSerializedSideEffect(snap, () {
          widgetSnapshotService.clock = _clock;
          widgetSnapshotService.courseworkState = effectiveCoursework;
          widgetSnapshotService.termCatalog = activeCatalog;
          return widgetSnapshotService.saveAssignmentsForContext(
            items,
            authenticated: snap.authenticated,
            range: next.widgetRange,
          );
        });
      } on StaleSessionWriteException {
        // Session switched before coursework snapshot committed.
      } on Object {
        widgetError = DomainErrorMessages.describe(
          const DisplayWidgetUpdateFailedError(),
        );
      }
    }
    if (changes.themeChanged && display.themeMode == next.themeMode) {
      final themeWarning = await _hooks.syncWidgetThemeOnDisplayChange?.call(
        next.themeMode,
        isCurrentTheme: () => display.themeMode == next.themeMode,
      );
      widgetError ??= themeWarning;
    }
    return widgetError;
  }

  void _publish() {
    if (_disposed || _session.isDisposed) return;
    super.notifyListeners();
    _hooks.onPublish?.call();
  }

  void markDisposing() {
    _disposed = true;
  }

  @override
  void dispose() {
    _disposed = true;
    _displayNotifier.dispose();
    super.dispose();
  }
}

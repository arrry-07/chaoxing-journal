/// 面向 `features/` 的领域作用域与 8 组窄只读/动作契约入口（取代已退役的 `AssignmentStore`）。
///
/// 调用方必须遵守的不变量：
/// 1. 窄接口与不可变投影：业务页面仅通过 `JournalScope` 消费 `ValueListenable<T>` 不可变视图快照
///    与显式动作端口，严禁直接依赖 `local/` 仓储实现或跨子域读取未暴露状态。
/// 2. 零循环分层：`features/` 只能导入 `domain/scope/`，禁止反向引入控制器内部实现；
///    领域层切片间保持 Tarjan SCC == 1 无环约束。
/// 3. 密封错误契约：跨域失败统一通过 `DomainError` 密封层级暴露，避免通用字符串互相覆盖。
library;

import 'package:flutter/widgets.dart';

import '../campus/campus_controller.dart';
import 'cloud_sync_actions.dart';
import 'course_catalog_actions.dart';
import 'display_preferences_actions.dart';
import 'home_coursework_feed.dart';
import 'manual_notebook_actions.dart';
import 'reminder_settings_actions.dart';
import 'session_auth_actions.dart';
import 'sync_status_feed.dart';

export '../campus/campus_controller.dart';
export '../domain_errors.dart';
export '../personal/personal_error.dart';
export '../personal/personal_state_view.dart';
export '../update/app_update_controller.dart';
export 'cloud_sync_actions.dart';
export 'course_catalog_actions.dart';
export 'display_preferences_actions.dart';
export 'home_coursework_feed.dart';
export 'journal_platform_contracts.dart';
export 'manual_notebook_actions.dart';
export 'reminder_settings_actions.dart';
export 'session_auth_actions.dart';
export 'sync_status_feed.dart';

/// Pure dependency bundle exposing the 8 narrow UI feed/action contracts so
/// screens and widget tests never depend on a monolithic God store (`C3.5`).
abstract interface class JournalScopeData {
  SessionAuthActions get session;

  DisplayPreferencesActions get display;

  SyncStatusFeed get sync;

  ReminderSettingsActions get reminders;

  CloudSyncActions get cloudSync;

  HomeCourseworkFeed get home;

  CourseCatalogActions get courses;

  ManualNotebookActions get notebook;
}

/// Immutable value bundle implementing [JournalScopeData] for lightweight
/// widget test composition with narrow fakes.
class JournalScopeBundle implements JournalScopeData {
  const JournalScopeBundle({
    required this.session,
    required this.display,
    required this.sync,
    required this.reminders,
    required this.cloudSync,
    required this.home,
    required this.courses,
    required this.notebook,
  });

  @override
  final SessionAuthActions session;

  @override
  final DisplayPreferencesActions display;

  @override
  final SyncStatusFeed sync;

  @override
  final ReminderSettingsActions reminders;

  @override
  final CloudSyncActions cloudSync;

  @override
  final HomeCourseworkFeed home;

  @override
  final CourseCatalogActions courses;

  @override
  final ManualNotebookActions notebook;
}

/// Zero-third-party `InheritedWidget` publishing [JournalScopeData] and the
/// optional [CampusController] down the widget tree.
///
/// Use `xxxOf(context)` inside `build()` or `didChangeDependencies()`, and
/// `readXxxOf(context)` inside `initState()`, `dispose()`, or async event
/// callbacks where `dependOnInheritedWidgetOfExactType` is prohibited.
class JournalScope extends InheritedWidget {
  const JournalScope({
    super.key,
    required this.data,
    this.campus,
    required super.child,
  });

  final JournalScopeData data;
  final CampusController? campus;

  static JournalScopeData? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<JournalScope>()?.data;

  static JournalScopeData of(BuildContext context) {
    final scope = maybeOf(context);
    assert(scope != null, 'No JournalScope found in context.');
    return scope!;
  }

  static JournalScopeData? maybeReadOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<JournalScope>()?.data;

  static JournalScopeData readOf(BuildContext context) {
    final scope = maybeReadOf(context);
    assert(scope != null, 'No JournalScope found in context.');
    return scope!;
  }

  static CampusController? maybeCampusOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<JournalScope>()?.campus;

  static CampusController? readCampusOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<JournalScope>()?.campus;

  static SessionAuthActions sessionOf(BuildContext context) =>
      of(context).session;
  static SessionAuthActions readSessionOf(BuildContext context) =>
      readOf(context).session;

  static DisplayPreferencesActions displayOf(BuildContext context) =>
      of(context).display;
  static DisplayPreferencesActions readDisplayOf(BuildContext context) =>
      readOf(context).display;

  static SyncStatusFeed syncOf(BuildContext context) => of(context).sync;
  static SyncStatusFeed readSyncOf(BuildContext context) =>
      readOf(context).sync;

  static ReminderSettingsActions remindersOf(BuildContext context) =>
      of(context).reminders;
  static ReminderSettingsActions readRemindersOf(BuildContext context) =>
      readOf(context).reminders;

  static CloudSyncActions cloudSyncOf(BuildContext context) =>
      of(context).cloudSync;
  static CloudSyncActions readCloudSyncOf(BuildContext context) =>
      readOf(context).cloudSync;

  static HomeCourseworkFeed homeOf(BuildContext context) => of(context).home;
  static HomeCourseworkFeed readHomeOf(BuildContext context) =>
      readOf(context).home;

  static CourseCatalogActions coursesOf(BuildContext context) =>
      of(context).courses;
  static CourseCatalogActions readCoursesOf(BuildContext context) =>
      readOf(context).courses;

  static ManualNotebookActions notebookOf(BuildContext context) =>
      of(context).notebook;
  static ManualNotebookActions readNotebookOf(BuildContext context) =>
      readOf(context).notebook;

  @override
  bool updateShouldNotify(JournalScope oldWidget) =>
      !identical(oldWidget.data, data) || !identical(oldWidget.campus, campus);
}

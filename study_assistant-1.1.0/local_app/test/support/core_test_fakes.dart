import 'dart:async';
import 'package:chaoxing_client/chaoxing_client.dart';
import 'package:journal_core/journal_core.dart';
import 'package:study_assistant_mobile/src/bootstrap/journal_bootstrap.dart';
import 'package:study_assistant_mobile/src/services/local_notification_service.dart';
import 'package:study_assistant_mobile/src/services/secure_session_store.dart';
import 'package:study_assistant_mobile/src/services/widget_snapshot_service.dart';

export 'fakes/test_fakes.dart';

Assignment sample(String id, {String status = 'pending'}) => Assignment(
  id: 'cx:work:1:2:$id',
  courseName: '样例课',
  title: id,
  deadlineAt: DateTime(2030, 11, 6, 23, 59),
  requirementsText: '',
  status: status,
  lastSyncedAt: DateTime.utc(2026, 11, 20, 4),
);

class Session extends SecureSessionStore {
  String? account = 'A';
  bool failNextSave = false;
  Completer<void>? clearStarted;
  Completer<void>? clearGate;
  @override
  Future<String?> readChaoxingAccount() async => account;
  @override
  Future<String?> readChaoxingPassword() async => 'dummy';
  @override
  Future<String?> readChaoxingDisplayName() async => null;
  @override
  Future<String?> readChaoxingAvatarUrl() async => null;
  @override
  Future<void> saveChaoxingAccount({
    required String account,
    required String password,
    String? displayName,
    String? avatarUrl,
  }) async {
    this.account = account;
    if (failNextSave) {
      failNextSave = false;
      throw StateError('凭据写入失败');
    }
  }

  @override
  Future<void> clear() async {
    final started = clearStarted;
    if (started != null && !started.isCompleted) started.complete();
    final gate = clearGate;
    if (gate != null) {
      clearGate = null;
      await gate.future;
    }
    account = null;
  }
}

class Client extends ChaoxingLocalClient {
  bool failLogin = false, partial = false;
  String? cookieOwner = 'A';
  Completer<void>? loginStarted;
  Completer<void>? loginGate;
  @override
  bool get needsSessionInitialization => cookieOwner == null;
  @override
  void clearSession() {
    super.clearSession();
    cookieOwner = null;
  }

  @override
  Future<ChaoxingLoginResult> login({
    required String account,
    required String password,
  }) async {
    final started = loginStarted;
    if (started != null && !started.isCompleted) started.complete();
    final gate = loginGate;
    if (gate != null) {
      loginGate = null;
      await gate.future;
    }
    cookieOwner = account;
    return ChaoxingLoginResult(
      success: !failLogin,
      message: failLogin ? '登录失败' : null,
    );
  }

  @override
  Future<List<Assignment>> fetchAssignments() async {
    lastSyncWarning = partial ? '部分课程未更新' : null;
    issues = partial
        ? [const SyncIssue(SyncIssueKind.verificationRequired, '请完成验证')]
        : [];
    return [
      sample('shared'),
      sample(cookieOwner == 'B' ? 'B-only' : 'A-server'),
    ];
  }

  @override
  Future<Assignment?> fetchReturnedWork(Assignment target) async {
    if (target.isExam || target.courseId == null || target.clazzId == null) {
      return null;
    }
    final rows = await fetchAssignmentsForCourse(
      courseId: target.courseId!,
      clazzId: target.clazzId!,
    );
    final matches = rows
        .where(
          (a) =>
              a.id == target.id ||
              (target.courseTaskKey != null &&
                  a.courseTaskKey == target.courseTaskKey),
        )
        .toList();
    return matches.length == 1 ? matches.single : null;
  }
}

class Notifications extends LocalNotificationService {
  int campusCleanupCalls = 0;

  @override
  Future<bool> isLegacyAssignmentMigrationComplete() async => true;

  @override
  Future<void> cancelCampusDetails() async {
    campusCleanupCalls++;
  }

  @override
  Future<void> cancelPrivateSchedules() async {}
  @override
  Future<void> rescheduleManual(List<ManualEntry> items) async {}

  @override
  Future<void> rescheduleSummary(
    List<Assignment> items,
    PersonalWorkspace personal,
    DateTime? lastSync,
  ) async {}
  final starts = <List<String>>[];
  Completer<void>? gate, started;
  @override
  Future<void> rescheduleAssignments(
    List<Assignment> items, {
    List<int>? offsetsMinutes,
  }) async {
    starts.add([for (final item in items) item.id, 'offsets:$offsetsMinutes']);
    if (gate case final g?) {
      gate = null;
      started?.complete();
      await g.future;
    }
  }
}

class WidgetService extends WidgetSnapshotService {
  @override
  Future<void> saveAssignments(List<Assignment> items) async {}

  @override
  Future<void> syncThemeMode(JournalThemeMode mode) async {
    themeMode = mode;
    lastSavedThemeMode = mode;
  }
}

class BoundaryNotifications extends Notifications {
  final pending = <String>{};

  @override
  Future<void> cancelPrivateSchedules() async {
    pending.clear();
  }

  @override
  Future<void> rescheduleAssignments(
    List<Assignment> items, {
    List<int>? offsetsMinutes,
  }) async {
    if (items.any((a) => a.title == 'B-only')) throw StateError('B提醒安排失败');
    pending
      ..clear()
      ..addAll(items.map((a) => a.title));
  }
}

class LogoutNotifications extends Notifications {
  bool fail = false;
  @override
  Future<void> rescheduleAssignments(
    List<Assignment> items, {
    List<int>? offsetsMinutes,
  }) async {
    lastWarning = fail ? '旧提醒可能仍有效' : null;
  }
}

LocalJournalAssembly makeAssembly(
  Session session, {
  Client? client,
  Notifications? notifications,
  DateTime Function()? clock,
}) {
  final notificationService = notifications ?? Notifications();
  return assembleLocalJournalControllers(
    sessionStore: session,
    notificationService: notificationService,
    cancelCampusDetails: notificationService.cancelCampusDetails,
    widgetSnapshotService: WidgetService(),
    chaoxingClient: client ?? Client(),
    clock: clock,
  );
}

JournalControllers makeControllers(
  Session session, {
  Client? client,
  Notifications? notifications,
  DateTime Function()? clock,
}) => makeAssembly(
  session,
  client: client,
  notifications: notifications,
  clock: clock,
).controllers;

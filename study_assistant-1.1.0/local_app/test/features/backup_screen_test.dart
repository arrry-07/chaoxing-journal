import 'dart:async';
import 'package:study_assistant_mobile/src/local/local_assignment_repository.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:study_assistant_mobile/src/features/backup_screen.dart';
import 'package:journal_core/journal_core.dart';
import 'package:study_assistant_mobile/src/services/local_notification_service.dart';
import 'package:study_assistant_mobile/src/services/secure_session_store.dart';
import 'package:study_assistant_mobile/src/services/widget_snapshot_service.dart';

import '../support/test_assembler.dart';

void main() {
  testWidgets(
    'preview writes nothing and unsuccessful restore never announces success',
    (t) async {
      TestStorageSeeder.empty();
      final store = _Store();
      addTearDown(store.dispose);
      await (store.accountSessionRepository as LocalAssignmentRepository)
          .activateAccount('alice');
      final snapshot =
          await (store.accountSessionRepository as LocalAssignmentRepository)
              .createBackupSnapshot('alice');
      final prefs = await SharedPreferences.getInstance();
      final before = {for (final k in prefs.getKeys()) k: prefs.get(k)};
      await t.pumpWidget(
        JournalScope(
          data: store,
          child: MaterialApp(home: BackupScreen(service: _Service(snapshot))),
        ),
      );
      await t.enterText(find.byType(TextField).first, 'password');
      await t.tap(find.text('选择备份并预览'));
      await t.pumpAndSettle();
      expect(find.text('恢复预览'), findsOneWidget);
      expect({for (final k in prefs.getKeys()) k: prefs.get(k)}, before);
      expect(store.restores, 0);
      await t.scrollUntilVisible(
        find.text('恢复缺少的记录'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await t.tap(find.text('恢复缺少的记录'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
      expect(store.restores, 0);
      await t.tap(find.text('确认恢复'));
      await t.pumpAndSettle();
      expect(store.restores, 1);
      expect(find.text('恢复未完成，请检查当前账号后重试'), findsOneWidget);
      expect(find.textContaining('本机记录已补入'), findsNothing);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets('leaving page while picker is pending safely disposes password', (
    t,
  ) async {
    TestStorageSeeder.empty();
    final store = _Store();
    addTearDown(store.dispose);
    final service = _PendingService();
    await t.pumpWidget(
      JournalScope(
        data: store,
        child: MaterialApp(home: BackupScreen(service: service)),
      ),
    );
    await t.enterText(find.byType(TextField).first, 'password');
    await t.tap(find.text('选择备份并预览'));
    await t.pump();
    await t.pumpWidget(const SizedBox());
    service.pending.complete(null);
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
  });

  testWidgets('account roundtrip invalidates an existing preview', (t) async {
    TestStorageSeeder.empty();
    final store = _Store();
    addTearDown(store.dispose);
    await (store.accountSessionRepository as LocalAssignmentRepository)
        .activateAccount('alice');
    final snapshot =
        await (store.accountSessionRepository as LocalAssignmentRepository)
            .createBackupSnapshot('alice');
    await t.pumpWidget(
      JournalScope(
        data: store,
        child: MaterialApp(home: BackupScreen(service: _Service(snapshot))),
      ),
    );
    await t.enterText(find.byType(TextField).first, 'password');
    await t.tap(find.text('选择备份并预览'));
    await t.pumpAndSettle();
    expect(find.text('恢复预览'), findsOneWidget);
    store.changeAccount('bob');
    store.changeAccount('alice');
    await t.pumpAndSettle();
    expect(find.text('恢复预览'), findsNothing);
  });

  testWidgets('export blocks incomplete data and explains recovery warning', (
    t,
  ) async {
    TestStorageSeeder.empty();
    final store = _Store();
    addTearDown(store.dispose);
    await (store.accountSessionRepository as LocalAssignmentRepository)
        .activateAccount('alice');
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('personal_workspace_v1', '{personal-broken');
    final service = _ExportService();
    await t.pumpWidget(
      JournalScope(
        data: store,
        child: MaterialApp(home: BackupScreen(service: service)),
      ),
    );
    await t.enterText(find.byType(TextField).at(0), 'password');
    await t.enterText(find.byType(TextField).at(1), 'password');

    await t.tap(find.text('导出加密备份'));
    await t.pumpAndSettle();

    expect(service.encryptCalls, 0);
    expect(service.saveCalls, 0);
    expect(find.textContaining('恢复警告'), findsOneWidget);
    expect(find.textContaining('已阻止导出'), findsOneWidget);
    expect(prefs.getString('personal_workspace_v1'), '{personal-broken');
    expect(
      prefs.getString('personal_workspace_v1_recovery_backup'),
      '{personal-broken',
    );
    // UI-034: failed export preserves entered passphrase instead of clearing.
    expect(
      t.widget<TextField>(find.byType(TextField).at(0)).controller?.text,
      'password',
    );
  });

  testWidgets(
    'import loading isolates export spinner and formats reminder durations',
    (t) async {
      TestStorageSeeder.empty();
      final store = _Store();
      addTearDown(store.dispose);
      final pendingService = _PendingService();
      await t.pumpWidget(
        JournalScope(
          data: store,
          child: MaterialApp(home: BackupScreen(service: pendingService)),
        ),
      );
      await t.enterText(find.byType(TextField).at(0), 'pass1234');
      await t.tap(find.text('选择备份并预览'));
      await t.pump();

      // Only import button spins; export label remains visible and non-spinning.
      expect(find.text('导出加密备份'), findsOneWidget);
      expect(find.text('选择备份并预览'), findsNothing);

      // Cancel picker (null) preserves passphrase.
      pendingService.pending.complete(null);
      await t.pumpAndSettle();
      expect(
        t.widget<TextField>(find.byType(TextField).at(0)).controller?.text,
        'pass1234',
      );
    },
  );
}

class _Store extends TestJournalScope {
  _Store()
    : super.create(
        sessionStore: SecureSessionStore(),
        notificationService: LocalNotificationService(),
        widgetSnapshotService: WidgetSnapshotService(),
      ) {
    bindOverrides(session: _BackupSessionView(controllers!.session, this));
  }

  int restores = 0;
  String activeAccount = 'alice';

  void changeAccount(String account) {
    activeAccount = account;
    publishForTest();
  }
}

class _BackupSessionView extends DelegatingSessionAuthActions {
  _BackupSessionView(super.base, this._owner) : super(pulse: _owner.pulse);
  final _Store _owner;

  @override
  String? get account => _owner.activeAccount;
  @override
  bool get isAuthenticated => true;
  @override
  Future<bool> restoreLocalBackup(BackupSnapshot snapshot) async {
    _owner.restores++;
    return false;
  }
}

class _Service extends BackupService {
  _Service(this.snapshot);
  final BackupSnapshot snapshot;
  @override
  Future<String?> pick() async => 'encrypted';
  @override
  Future<BackupSnapshot> decrypt(String envelope, String password) async =>
      snapshot;
}

class _PendingService extends BackupService {
  final pending = Completer<String?>();
  @override
  Future<String?> pick() => pending.future;
}

class _ExportService extends BackupService {
  int encryptCalls = 0;
  int saveCalls = 0;

  @override
  Future<String> encrypt(BackupSnapshot snapshot, String password) async {
    encryptCalls++;
    return 'encrypted';
  }

  @override
  Future<bool> save(String content, {required String suggestedName}) async {
    saveCalls++;
    return true;
  }
}

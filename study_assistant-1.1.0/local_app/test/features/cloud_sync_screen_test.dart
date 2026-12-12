import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:study_assistant_mobile/main.dart';
import 'package:study_assistant_mobile/src/app/app_shell.dart';
import 'package:study_assistant_mobile/src/features/cloud_sync_screen.dart';
import 'package:study_assistant_mobile/src/features/profile_screen.dart';
import 'package:journal_core/journal_core.dart';
import 'package:study_assistant_mobile/src/services/local_notification_service.dart';
import 'package:study_assistant_mobile/src/services/secure_session_store.dart';
import '../support/test_assembler.dart';

// A sentinel, not a real code: tests assert it never renders early.
const _fakeCode = 'TEST-RECOVERY-CODE-MUST-NOT-RENDER';
const _off = ManualCloudSyncState(
  isConfigured: true,
  enabled: false,
  hasRecoveryCode: false,
  isSyncing: false,
  pendingCount: 0,
  lastSyncedAt: null,
  lastResult: null,
  hasStorageError: false,
);
final _on = ManualCloudSyncState(
  isConfigured: true,
  enabled: true,
  hasRecoveryCode: true,
  isSyncing: false,
  pendingCount: 0,
  lastSyncedAt: DateTime(2026, 12, 1, 10, 30),
  lastResult: null,
  hasStorageError: false,
);
const _unconfigured = ManualCloudSyncState(
  isConfigured: false,
  enabled: false,
  hasRecoveryCode: false,
  isSyncing: false,
  pendingCount: 0,
  lastSyncedAt: null,
  lastResult: null,
  hasStorageError: false,
);
const _threePending = ManualCloudSyncState(
  isConfigured: true,
  enabled: true,
  hasRecoveryCode: true,
  isSyncing: false,
  pendingCount: 3,
  lastSyncedAt: null,
  lastResult: null,
  hasStorageError: false,
);

Widget _app(Widget home, {ThemeData? theme, double scale = 1}) => MaterialApp(
  theme: theme,
  builder: (context, child) => MediaQuery(
    data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
    child: child!,
  ),
  home: home,
);

/// Whether the button showing [label] is enabled. `.icon` constructors
/// produce ButtonStyleButton subclasses, so byType is unreliable.
bool _buttonEnabled(WidgetTester tester, String label) {
  final button = find.ancestor(
    of: find.text(label),
    matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
  );
  return tester.widget<ButtonStyleButton>(button).onPressed != null;
}

void main() {
  setUp(() => TestStorageSeeder.empty());

  testWidgets('clearing a sync checkpoint backup requires confirmation', (
    tester,
  ) async {
    final store = _Store()..checkpointBackupPresent = true;
    addTearDown(store.dispose);
    await tester.pumpWidget(
      JournalScope(data: store, child: _app(CloudSyncScreen())),
    );
    final button = find.text('已核对，清除检查点备份');
    await tester.scrollUntilVisible(
      button.hitTestable(),
      150,
      scrollable: find
          .descendant(
            of: find.byType(ListView),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.pumpAndSettle();
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(store.checkpointClearCalls, 0);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(store.checkpointClearCalls, 0);
    await tester.tap(button);
    await tester.pumpAndSettle();
    await tester.tap(find.text('清除备份'));
    await tester.pumpAndSettle();
    expect(store.checkpointClearCalls, 1);
    expect(button, findsNothing);
  });

  testWidgets('coursework limits explain the two different directions', (
    tester,
  ) async {
    final store = _Store()
      ..cloudDropped = 1
      ..localUnabsorbed = 2
      ..set(_on);
    addTearDown(store.dispose);
    await tester.pumpWidget(
      JournalScope(data: store, child: _app(CloudSyncScreen())),
    );
    expect(find.textContaining('新增的课业状态只保存在本机'), findsOneWidget);
    expect(find.textContaining('云端新增的课业状态没能存到本机'), findsOneWidget);
  });

  testWidgets('old settings endpoint has a separate result from manual sync', (
    tester,
  ) async {
    final store = _Store()
      ..set(
        ManualCloudSyncState(
          isConfigured: true,
          enabled: true,
          hasRecoveryCode: true,
          isSyncing: false,
          pendingCount: 0,
          lastSyncedAt: _on.lastSyncedAt,
          lastResult: const CloudSyncResult(
            CloudSyncStatus.synced,
            pendingCount: 0,
          ),
          hasStorageError: false,
          settingsStatus: CloudSyncStatus.unavailable,
        ),
      );
    addTearDown(store.dispose);
    await tester.pumpWidget(
      JournalScope(data: store, child: _app(CloudSyncScreen())),
    );
    expect(find.textContaining('本机待办已全部同步'), findsOneWidget);
    expect(find.text('置顶、课程设置、课业完成与手动截止：服务暂不可用'), findsOneWidget);
    store.nextStatus = CloudSyncStatus.unavailable;
    await tester.tap(find.text('立即同步'));
    await tester.pumpAndSettle();
    expect(find.text('置顶、课程设置、课业完成与手动截止：尚未同步'), findsOneWidget);

    // Same-account background cloud sync notifications re-render immediately.
    store.set(_threePending);
    await tester.pump();
    expect(find.textContaining('3 条待办待同步'), findsOneWidget);
  });

  testWidgets('damaged outbox points to the existing reset action', (
    tester,
  ) async {
    final store = _Store()
      ..set(
        ManualCloudSyncState(
          isConfigured: true,
          enabled: true,
          hasRecoveryCode: true,
          isSyncing: false,
          pendingCount: 0,
          lastSyncedAt: _on.lastSyncedAt,
          lastResult: const CloudSyncResult(
            CloudSyncStatus.synced,
            pendingCount: 0,
          ),
          hasStorageError: false,
          settingsStatus: CloudSyncStatus.settingsOutboxDamaged,
        ),
      );
    addTearDown(store.dispose);
    await tester.pumpWidget(
      JournalScope(data: store, child: _app(CloudSyncScreen())),
    );
    expect(find.textContaining('请先保存恢复码'), findsOneWidget);
    expect(find.textContaining('重置云同步'), findsOneWidget);
    expect(find.text('重置本机同步密钥'), findsOneWidget);
  });

  testWidgets('unconfigured service degrades without actions', (tester) async {
    final store = _Store()..set(_unconfigured);
    addTearDown(store.dispose);
    await tester.pumpWidget(
      JournalScope(data: store, child: _app(CloudSyncScreen())),
    );
    expect(find.text('云同步服务暂未启用'), findsOneWidget);
    expect(find.textContaining('本机待办不受影响'), findsOneWidget);
    expect(find.text('首次开启并生成恢复码'), findsNothing);
    expect(find.text('立即同步'), findsNothing);
    expect(store.newKeyCalls, 0);
    expect(cloudSyncEntrySummary(store.cloudSync.cloudSyncState), '服务暂未配置');
  });

  testWidgets('invalid codes never reach the store; a valid code recovers', (
    tester,
  ) async {
    final store = _Store();
    addTearDown(store.dispose);
    await tester.pumpWidget(
      JournalScope(data: store, child: _app(CloudSyncScreen())),
    );
    expect(
      cloudSyncEntrySummary(store.cloudSync.cloudSyncState),
      '未开启 · 同步待办、置顶与本机状态',
    );

    await tester.enterText(find.byType(TextField), 'AAAA');
    await tester.pump();
    expect(find.text('已输入 4 / 54 位'), findsOneWidget);
    await tester.tap(find.text('恢复并同步'), warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(store.recoveryCodes, isEmpty);

    await tester.enterText(find.byType(TextField), List.filled(54, 'A').join());
    await tester.pump();
    expect(find.text('恢复码校验未通过，请核对后重新输入'), findsOneWidget);
    await tester.tap(find.text('恢复并同步'), warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(store.recoveryCodes, isEmpty);

    final code = CloudSyncRecoveryCode.generate().format();
    await tester.enterText(
      find.byType(TextField),
      code.toLowerCase().replaceAll('-', ''),
    );
    await tester.pump();
    expect(find.text('格式正确，可以恢复'), findsOneWidget);
    await tester.tap(find.text('恢复并同步'));
    await tester.pumpAndSettle();
    expect(store.recoveryCodes.length, 1);
    // The page passes the raw input; the store parses it. Compare key bytes.
    final expectedKey = CloudSyncRecoveryCode.parse(code).masterKeyBytes;
    expect(
      listEquals(
        CloudSyncRecoveryCode.parse(store.recoveryCodes.single).masterKeyBytes,
        expectedKey,
      ),
      isTrue,
    );
    expect(find.textContaining('已恢复云同步'), findsOneWidget);
    expect(find.text('立即同步'), findsOneWidget);
  });

  testWidgets('new key enables sync and asks to save the code', (tester) async {
    final store = _Store();
    addTearDown(store.dispose);
    await tester.pumpWidget(
      JournalScope(data: store, child: _app(CloudSyncScreen())),
    );
    expect(store.exportCalls, 0);
    expect(
      find.byKey(const ValueKey('cloud-sync-revealed-code')),
      findsNothing,
    );

    await tester.tap(find.text('首次开启并生成恢复码'));
    await tester.pumpAndSettle();
    expect(store.newKeyCalls, 1);
    // The freshly generated code is shown once, copyable, without a second
    // confirmation; re-entering the page still requires one.
    expect(
      find.byKey(const ValueKey('cloud-sync-revealed-code')),
      findsOneWidget,
    );
    expect(find.text(_fakeCode), findsOneWidget);
    expect(find.text('复制恢复码'), findsOneWidget);
    expect(find.textContaining('这是本次生成的恢复码'), findsOneWidget);
    expect(find.textContaining('请妥善保存'), findsOneWidget);
    // Scrolled to the code card; the sync button is still in the tree.
    expect(find.text('立即同步', skipOffstage: false), findsOneWidget);
    expect(cloudSyncEntrySummary(store.cloudSync.cloudSyncState), '已同步');

    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(
      JournalScope(data: store, child: _app(CloudSyncScreen())),
    );
    await tester.pump();
    expect(find.text(_fakeCode), findsNothing);
    expect(
      find.byKey(const ValueKey('cloud-sync-revealed-code')),
      findsNothing,
    );
    expect(find.text('查看 / 复制恢复码'), findsOneWidget);
  });

  testWidgets('new key shows the code even when the first upload fails', (
    tester,
  ) async {
    final store = _Store()..nextStatus = CloudSyncStatus.unavailable;
    addTearDown(store.dispose);
    await tester.pumpWidget(
      JournalScope(data: store, child: _app(CloudSyncScreen())),
    );
    await tester.tap(find.text('首次开启并生成恢复码'));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('cloud-sync-revealed-code')),
      findsOneWidget,
    );
    expect(find.text(_fakeCode), findsOneWidget);
    // The business error is still reported.
    expect(find.textContaining('云同步服务暂时无法连接'), findsOneWidget);
    expect(find.text('立即同步', skipOffstage: false), findsOneWidget);
  });

  testWidgets('new key never shows a stale code when saving failed', (
    tester,
  ) async {
    final store = _Store()..throwStorage = true;
    addTearDown(store.dispose);
    await tester.pumpWidget(
      JournalScope(data: store, child: _app(CloudSyncScreen())),
    );
    await tester.tap(find.text('首次开启并生成恢复码'));
    await tester.pumpAndSettle();
    expect(store.exportCalls, 0);
    expect(find.text(_fakeCode), findsNothing);
    expect(
      find.byKey(const ValueKey('cloud-sync-revealed-code')),
      findsNothing,
    );
    expect(find.textContaining('本机同步设置读写失败'), findsOneWidget);
  });

  testWidgets('late new-key result after account switch renders nothing', (
    tester,
  ) async {
    final store = _Store()..newKeyGate = Completer<CloudSyncResult>();
    addTearDown(store.dispose);
    await tester.pumpWidget(
      JournalScope(data: store, child: _app(CloudSyncScreen())),
    );
    await tester.tap(find.text('首次开启并生成恢复码'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(store.newKeyCalls, 1);
    expect(
      find.byKey(const ValueKey('cloud-sync-revealed-code')),
      findsNothing,
    );

    store.activeAccount = 'bob';
    store.set(_on);
    await tester.pump();
    // The new account has an actionable page while the old op is pending.
    expect(_buttonEnabled(tester, '暂停云同步'), isTrue);
    expect(find.text(_fakeCode), findsNothing);

    store.newKeyGate!.complete(
      const CloudSyncResult(CloudSyncStatus.synced, pendingCount: 0),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text(_fakeCode), findsNothing);
    expect(
      find.byKey(const ValueKey('cloud-sync-revealed-code')),
      findsNothing,
    );
    expect(find.textContaining('云同步已开启。'), findsNothing);
    expect(store.exportCalls, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'a bound recovery clears the input and shows outstanding uploads',
    (tester) async {
      final store = _Store()
        ..nextStatus = CloudSyncStatus.recoveredPending
        ..nextPending = 2;
      addTearDown(store.dispose);
      await tester.pumpWidget(
        JournalScope(data: store, child: _app(CloudSyncScreen())),
      );
      final code = CloudSyncRecoveryCode.generate().format();
      await tester.enterText(find.byType(TextField), code);
      await tester.pump();
      await tester.tap(find.text('恢复并同步'));
      await tester.pumpAndSettle();
      expect(store.recoveryCodes.length, 1);
      // The store holds the key; the input is gone from the page.
      expect(find.byType(TextField), findsNothing);
      expect(find.textContaining(code), findsNothing);
      expect(find.textContaining('还有 2 条本机修改待上传'), findsOneWidget);
    },
  );

  testWidgets('failed recovery keeps the input so the user can fix or retry', (
    tester,
  ) async {
    final store = _Store()..nextStatus = CloudSyncStatus.vaultNotFound;
    addTearDown(store.dispose);
    await tester.pumpWidget(
      JournalScope(data: store, child: _app(CloudSyncScreen())),
    );
    final code = CloudSyncRecoveryCode.generate().format();
    final typed = code.toLowerCase().replaceAll('-', '');
    await tester.enterText(find.byType(TextField), typed);
    await tester.pump();
    await tester.tap(find.text('恢复并同步'));
    await tester.pumpAndSettle();
    expect(store.recoveryCodes.length, 1);
    expect(store.cloudSync.cloudSyncState.hasRecoveryCode, isFalse);
    expect(find.textContaining('云端没有与此恢复码匹配的数据'), findsOneWidget);
    expect(find.byType(TextField), findsOneWidget);
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      typed,
    );
    // Retry with the same input is possible.
    await tester.tap(find.text('恢复并同步'));
    await tester.pumpAndSettle();
    expect(store.recoveryCodes.length, 2);
  });

  testWidgets('recovery code stays hidden until confirmed, then copies', (
    tester,
  ) async {
    final store = _Store()..set(_on);
    addTearDown(store.dispose);
    String? copied;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.setData') {
            copied = (call.arguments as Map)['text'] as String;
          }
          return null;
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null),
    );
    await tester.pumpWidget(
      JournalScope(data: store, child: _app(CloudSyncScreen())),
    );
    expect(find.text(_fakeCode), findsNothing);
    expect(store.exportCalls, 0);

    await tester.tap(find.text('查看 / 复制恢复码'));
    await tester.pumpAndSettle();
    expect(find.text('查看恢复码？'), findsOneWidget);
    expect(find.text(_fakeCode), findsNothing);
    expect(store.exportCalls, 0);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(find.text(_fakeCode), findsNothing);
    expect(store.exportCalls, 0);

    await tester.tap(find.text('查看 / 复制恢复码'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('查看恢复码'));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('cloud-sync-revealed-code')),
      findsOneWidget,
    );
    expect(store.exportCalls, 1);

    await tester.tap(find.text('复制恢复码'));
    await tester.pump();
    expect(copied == _fakeCode, isTrue);
    expect(find.text('恢复码已复制'), findsOneWidget);
  });

  testWidgets(
    'pause cancels an in-flight sync; late sync cannot flip the page',
    (tester) async {
      final store = _Store()
        ..set(_on)
        ..syncGate = Completer<CloudSyncResult>();
      addTearDown(store.dispose);
      await tester.pumpWidget(
        JournalScope(data: store, child: _app(CloudSyncScreen())),
      );
      await tester.tap(find.text('立即同步'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(store.syncCalls, 1);
      expect(store.cloudSync.cloudSyncState.isSyncing, isTrue);
      // Sync is in flight (its button shows progress); pause stays available.
      expect(find.text('立即同步'), findsNothing);
      expect(_buttonEnabled(tester, '暂停云同步'), isTrue);

      await tester.tap(find.text('暂停云同步'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(store.pauseCalls, 1);
      expect(store.syncGate!.isCompleted, isFalse);
      // The store guard flips enabled at once; the page shows the pause even
      // while the stale sync is still settling. The pause itself has settled,
      // so resume is already available.
      expect(store.cloudSync.cloudSyncState.enabled, isFalse);
      expect(find.text('云同步已暂停'), findsOneWidget);
      expect(_buttonEnabled(tester, '继续云同步'), isTrue);

      // The stale sync completion arrives late: it must not override the pause.
      store.syncGate!.complete(
        const CloudSyncResult(CloudSyncStatus.synced, pendingCount: 0),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('云同步已暂停'), findsOneWidget);
      expect(find.text('继续云同步'), findsOneWidget);
      expect(find.textContaining('已暂停云同步'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('repeated pause is ignored while the pause itself is in flight', (
    tester,
  ) async {
    final store = _Store()
      ..set(_on)
      ..pauseGate = Completer<CloudSyncResult>();
    addTearDown(store.dispose);
    await tester.pumpWidget(
      JournalScope(data: store, child: _app(CloudSyncScreen())),
    );
    await tester.tap(find.text('暂停云同步'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(store.pauseCalls, 1);
    // The store guard reports the pause at once; until it settles the page is
    // locked (no resume, no reset), so a second pause is impossible.
    expect(find.text('云同步已暂停'), findsOneWidget);
    expect(find.text('暂停云同步'), findsNothing);
    expect(_buttonEnabled(tester, '继续云同步'), isFalse);
    await tester.tap(find.text('继续云同步'), warnIfMissed: false);
    await tester.pump();
    expect(store.pauseCalls, 1);
    expect(store.resumeCalls, 0);
    store.pauseGate!.complete(
      const CloudSyncResult(CloudSyncStatus.disabled, pendingCount: 0),
    );
    await tester.pumpAndSettle();
    expect(store.pauseCalls, 1);
    expect(_buttonEnabled(tester, '继续云同步'), isTrue);
    expect(find.text('云同步已暂停'), findsOneWidget);
  });

  testWidgets('pause keeps the key; resume and reset work as labelled', (
    tester,
  ) async {
    final store = _Store()..set(_on);
    addTearDown(store.dispose);
    await tester.pumpWidget(
      JournalScope(data: store, child: _app(CloudSyncScreen())),
    );
    await tester.tap(find.text('暂停云同步'));
    await tester.pumpAndSettle();
    expect(store.pauseCalls, 1);
    expect(store.forgetCalls, 0);
    expect(find.text('云同步已暂停'), findsOneWidget);
    expect(
      cloudSyncEntrySummary(store.cloudSync.cloudSyncState),
      '已暂停，恢复码保留在本机',
    );

    await tester.tap(find.text('继续云同步'));
    await tester.pumpAndSettle();
    expect(store.resumeCalls, 1);
    expect(find.text('立即同步'), findsOneWidget);

    await tester.tap(find.text('重置本机同步密钥'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(store.forgetCalls, 0);
    await tester.tap(find.text('重置本机同步密钥'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('重置同步设置'));
    await tester.pumpAndSettle();
    expect(store.forgetCalls, 1);
    expect(find.text('首次开启并生成恢复码'), findsOneWidget);
    expect(find.text('立即同步'), findsNothing);
  });

  testWidgets('account switch drops a late recovery code', (tester) async {
    final store = _Store()
      ..set(_on)
      ..exportGate = Completer<String?>();
    addTearDown(store.dispose);
    await tester.pumpWidget(
      JournalScope(data: store, child: _app(CloudSyncScreen())),
    );
    await tester.tap(find.text('查看 / 复制恢复码'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('查看恢复码'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(store.exportCalls, 1);

    store.activeAccount = 'bob';
    store.publishForTest();
    await tester.pump();
    store.exportGate!.complete(_fakeCode);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text(_fakeCode), findsNothing);
    expect(
      find.byKey(const ValueKey('cloud-sync-revealed-code')),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('result statuses explain the problem and the recovery', (
    tester,
  ) async {
    final store = _Store()..set(_on);
    addTearDown(store.dispose);
    await tester.pumpWidget(
      JournalScope(data: store, child: _app(CloudSyncScreen())),
    );
    for (final (status, expected) in [
      (CloudSyncStatus.vaultNotFound, '云端没有与此恢复码匹配的数据'),
      (CloudSyncStatus.authenticationFailed, '恢复码与云端数据不匹配'),
      (CloudSyncStatus.invalidRemoteData, '云端数据无法解密或已损坏'),
      (CloudSyncStatus.capacityExceeded, '本机待办未改动'),
      (CloudSyncStatus.unavailable, '云同步服务暂时无法连接'),
      (CloudSyncStatus.rateLimited, '操作过于频繁'),
      (CloudSyncStatus.sessionChanged, '账号已切换，本次操作已取消'),
      (CloudSyncStatus.invalidLocalData, '本机待办数据异常'),
      (CloudSyncStatus.notConfigured, '云同步服务暂未启用或配置未就绪'),
    ]) {
      store.nextStatus = status;
      await tester.tap(find.text('立即同步'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining(expected),
        findsOneWidget,
        reason: status.name,
      );
    }

    store
      ..nextStatus = CloudSyncStatus.conflictsPending
      ..nextPending = 3
      ..nextConflicts = 2
      ..nextDeleteConflicts = 1;
    await tester.tap(find.text('立即同步'));
    await tester.pumpAndSettle();
    expect(find.textContaining('3 条待办待同步'), findsOneWidget);
    expect(find.textContaining('2 条编辑冲突已另存为「冲突副本」待办'), findsOneWidget);
    expect(find.textContaining('1 条本机删除的待办因云端有较新版本而保留'), findsOneWidget);
    expect(find.textContaining('上次同步：2026-12-01 10:30'), findsOneWidget);
  });

  testWidgets('storage failure is reported without an unhandled exception', (
    tester,
  ) async {
    final store = _Store()
      ..set(_on)
      ..throwStorage = true;
    addTearDown(store.dispose);
    await tester.pumpWidget(
      JournalScope(data: store, child: _app(CloudSyncScreen())),
    );
    await tester.tap(find.text('立即同步'));
    await tester.pumpAndSettle();
    expect(find.textContaining('本机同步设置读写失败'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('an unreadable legacy key shows the pending deletion guidance', (
    tester,
  ) async {
    final store = _Store()
      ..set(
        const ManualCloudSyncState(
          isConfigured: true,
          enabled: true,
          hasRecoveryCode: false,
          isSyncing: false,
          pendingCount: 1,
          lastSyncedAt: null,
          lastResult: CloudSyncResult(
            CloudSyncStatus.vaultIdentityUnverified,
            pendingCount: 1,
          ),
          hasStorageError: true,
        ),
      );
    addTearDown(store.dispose);
    await tester.pumpWidget(
      JournalScope(data: store, child: _app(CloudSyncScreen())),
    );
    await tester.scrollUntilVisible(
      find.textContaining('未同步的删除仍保留在本机'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.textContaining('请保留当前同步设置'), findsOneWidget);
    expect(find.textContaining('本机同步设置读写失败'), findsNothing);
  });

  for (final theme in [StudyAssistantTheme.light, StudyAssistantTheme.dark]) {
    for (final initial in [_off, _on]) {
      testWidgets('narrow 320dp at 1.6x ${theme.brightness} '
          '${initial.enabled ? 'enabled' : 'off'} has no overflow', (
        tester,
      ) async {
        tester.view
          ..devicePixelRatio = 1
          ..physicalSize = const Size(320, 640);
        addTearDown(tester.view.reset);
        final store = _Store()..set(initial);
        addTearDown(store.dispose);
        await tester.pumpWidget(
          JournalScope(
            data: store,
            child: _app(CloudSyncScreen(), theme: theme, scale: 1.6),
          ),
        );
        await tester.pump();
        for (var step = 0; step < 6; step++) {
          await tester.drag(find.byType(ListView), const Offset(0, -300));
          await tester.pump(const Duration(milliseconds: 300));
          expect(tester.takeException(), isNull, reason: 'step $step');
        }
      });
    }
  }

  testWidgets('profile entry refreshes its summary and routes to the page', (
    tester,
  ) async {
    final store = _Store()..set(_on);
    addTearDown(store.dispose);
    final router = GoRouter(
      initialLocation: '/profile',
      routes: [
        GoRoute(path: '/profile', builder: (_, __) => ProfileScreen()),
        GoRoute(
          path: '/settings/cloud-sync',
          builder: (_, __) => const Scaffold(body: Text('云同步路由目标')),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      JournalScope(
        data: store,
        child: MaterialApp.router(
          theme: StudyAssistantTheme.light,
          routerConfig: router,
        ),
      ),
    );
    await tester.scrollUntilVisible(find.text('待办云同步'), 400);
    expect(find.text('已同步'), findsOneWidget);
    store.set(_threePending);
    await tester.pump();
    expect(find.text('3 条待办待同步'), findsOneWidget);
    await tester.tap(find.text('待办云同步'));
    await tester.pumpAndSettle();
    expect(find.text('云同步路由目标'), findsOneWidget);
  });

  testWidgets('real app router serves /settings/cloud-sync', (tester) async {
    tester.binding.platformDispatcher.defaultRouteNameTestValue =
        '/settings/cloud-sync';
    addTearDown(
      tester.binding.platformDispatcher.clearDefaultRouteNameTestValue,
    );
    final store = _RouterStore();
    addTearDown(store.dispose);
    await tester.pumpWidget(
      StudyAssistantApp(
        scope: store,
        notificationService: LocalNotificationService(),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(CloudSyncScreen), findsOneWidget);
    expect(find.text('待办云同步'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'Phase 2 recovery copy dialog renders numbered unverified slots and confirms single-slot dismiss',
    (tester) async {
      final store = _Store()
        ..checkpointBackupPresent = true
        ..recoveryBundle = (
          fingerprint: 'bundle-fp-1',
          copies: <CheckpointRecoveryCopy>[
            (
              source: CheckpointRecoverySource.primary,
              slot: 0,
              state: CheckpointRecoveryState.verified,
              fingerprint: 'p0',
              data: <String, Object?>{'notebook_v1': '{}'},
            ),
            (
              source: CheckpointRecoverySource.unverifiedActive,
              slot: 0,
              state: CheckpointRecoveryState.unverified,
              fingerprint: null,
              data: null,
            ),
            (
              source: CheckpointRecoverySource.unverifiedActive,
              slot: 1,
              state: CheckpointRecoveryState.unverified,
              fingerprint: null,
              data: null,
            ),
          ],
        );
      addTearDown(store.dispose);
      await tester.pumpWidget(
        JournalScope(data: store, child: _app(CloudSyncScreen())),
      );
      await tester.pumpAndSettle();

      final exportButton = find.text('导出恢复副本');
      await tester.scrollUntilVisible(
        exportButton.hitTestable(),
        150,
        scrollable: find
            .descendant(
              of: find.byType(ListView),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.pumpAndSettle();
      await tester.tap(exportButton);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      expect(find.text('主恢复副本'), findsOneWidget);
      expect(find.text('待核对的本机副本'), findsOneWidget);
      expect(find.text('待核对的本机副本 2'), findsOneWidget);
      // Delete button is shown ONLY on the 2 unverifiedActive rows.
      final deleteButtons = find.byTooltip('清理此待核对副本');
      expect(deleteButtons, findsNWidgets(2));

      await tester.tap(deleteButtons.at(1));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.text('清理这份待核对副本？'), findsOneWidget);
      expect(find.textContaining('这可能是升级前唯一的本机副本'), findsOneWidget);
      expect(_buttonEnabled(tester, '清理副本'), isFalse);

      // Tapping disabled delete button does not submit.
      await tester.tap(find.text('清理副本'), warnIfMissed: false);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(store.dismissedSlots, isEmpty);

      await tester.tap(find.text('我确认不再需要这份副本'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(_buttonEnabled(tester, '清理副本'), isTrue);

      await tester.tap(find.text('清理副本'));
      await tester.pumpAndSettle();
      expect(store.dismissedSlots, [(slot: 1, fingerprint: 'bundle-fp-1')]);
      final notice = find.text('已清理该待核对副本，隔离槽已腾出。');
      await tester.scrollUntilVisible(
        notice,
        -150,
        scrollable: find
            .descendant(
              of: find.byType(ListView),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      expect(notice, findsOneWidget);
    },
  );

  testWidgets(
    'R1-12 UI: single-slot dismiss distinguishes reload-failed notice when journalRestoreFailed stays true',
    (tester) async {
      final store = _Store()
        ..checkpointBackupPresent = true
        ..journalRestoreFailedValue = true
        ..recoveryBundle = (
          fingerprint: 'bundle-fp-fail',
          copies: <CheckpointRecoveryCopy>[
            (
              source: CheckpointRecoverySource.unverifiedActive,
              slot: 0,
              state: CheckpointRecoveryState.unverified,
              fingerprint: null,
              data: null,
            ),
          ],
        );
      addTearDown(store.dispose);
      await tester.pumpWidget(
        JournalScope(data: store, child: _app(CloudSyncScreen())),
      );
      await tester.pumpAndSettle();

      final exportButton = find.text('导出恢复副本');
      await tester.scrollUntilVisible(
        exportButton.hitTestable(),
        150,
        scrollable: find
            .descendant(
              of: find.byType(ListView),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.pumpAndSettle();
      await tester.tap(exportButton);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      await tester.tap(find.byTooltip('清理此待核对副本'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(_buttonEnabled(tester, '清理副本'), isFalse);
      await tester.tap(find.text('我确认不再需要这份副本'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(_buttonEnabled(tester, '清理副本'), isTrue);
      await tester.tap(find.text('清理副本'));
      await tester.pumpAndSettle();

      final reloadNotice = find.text('已清理该待核对副本，但本机记录重新加载未完成，请稍后重试恢复。');
      await tester.scrollUntilVisible(
        reloadNotice,
        -150,
        scrollable: find
            .descendant(
              of: find.byType(ListView),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      expect(reloadNotice, findsOneWidget);
    },
  );

  group('Unique unverified copy protection UI', () {
    Future<void> scrollToCardButton(WidgetTester tester, String label) async {
      final target = find.text(label);
      await tester.scrollUntilVisible(
        target.hitTestable(),
        150,
        scrollable: find
            .descendant(
              of: find.byType(ListView),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.pumpAndSettle();
    }

    CheckpointRecoveryCopies fourSlotBundle({bool partialPrimary = false}) => (
      fingerprint: 'bundle-fp-4slots',
      copies: <CheckpointRecoveryCopy>[
        (
          source: CheckpointRecoverySource.unverifiedActive,
          slot: 0,
          state: partialPrimary
              ? CheckpointRecoveryState.partial
              : CheckpointRecoveryState.unverified,
          fingerprint: partialPrimary ? 'partial-fp-0' : null,
          data: partialPrimary
              ? <String, Object?>{
                  'chaoxing_journal_v2':
                      '{"records":[{"title":"绝密作业标题","courseName":"秘密课程名称"}]}',
                  'pinned_assignments_v2': '["id-1"]',
                  'account': '13900001234',
                }
              : null,
        ),
        (
          source: CheckpointRecoverySource.unverifiedActive,
          slot: 1,
          state: CheckpointRecoveryState.unverified,
          fingerprint: null,
          data: null,
        ),
        (
          source: CheckpointRecoverySource.unverifiedActive,
          slot: 2,
          state: CheckpointRecoveryState.unavailable,
          fingerprint: null,
          data: null,
        ),
        (
          source: CheckpointRecoverySource.unverifiedActive,
          slot: 3,
          state: CheckpointRecoveryState.partial,
          fingerprint: 'partial-fp-3',
          data: <String, Object?>{'course_term_preferences_v1': '{"秘密课程":1}'},
        ),
      ],
    );

    testWidgets(
      'risk notice shows by hasUnverifiedCheckpointCopy, hides when healthy, and leaks no slot details',
      (tester) async {
        final store = _Store()..set(_on);
        addTearDown(store.dispose);
        await tester.pumpWidget(
          JournalScope(data: store, child: _app(CloudSyncScreen())),
        );
        await tester.pumpAndSettle();

        expect(find.text('检查点恢复'), findsNothing);
        expect(find.textContaining('这里可能保存着升级前唯一的本机记录'), findsNothing);

        // Only unverified copy present (no damaged checkpoint backup).
        store
          ..unverifiedCopyPresent = true
          ..checkpointBackupPresent = false
          ..recoveryBundle = fourSlotBundle(partialPrimary: true)
          ..publishForTest();
        await tester.pumpAndSettle();

        await scrollToCardButton(tester, '导出恢复副本');
        expect(find.text('检查点恢复'), findsOneWidget);
        expect(
          find.text('这里可能保存着升级前唯一的本机记录。发现课业缺失时，请保留副本，不要点清理，也不要卸载或清空应用数据。'),
          findsOneWidget,
        );
        expect(find.textContaining('检查点损坏'), findsNothing);
        expect(find.text('已核对，清除检查点备份'), findsNothing);

        // Both flags true (production quarantine): still shows risk notice and avoids
        // labeling everything as cloud corruption.
        store
          ..checkpointBackupPresent = true
          ..publishForTest();
        await tester.pumpAndSettle();
        expect(
          find.text('这里可能保存着升级前唯一的本机记录。发现课业缺失时，请保留副本，不要点清理，也不要卸载或清空应用数据。'),
          findsOneWidget,
        );
        expect(find.textContaining('云端损坏'), findsNothing);
        expect(find.textContaining('绝密作业标题'), findsNothing);
        expect(find.textContaining('秘密课程名称'), findsNothing);
        expect(find.textContaining('13900001234'), findsNothing);

        // Picker dialog also never displays slot account, title, course, count, or summary.
        await tester.tap(find.text('导出恢复副本'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));
        expect(find.text('待核对的本机副本'), findsOneWidget);
        expect(find.text('待核对的本机副本 2'), findsOneWidget);
        expect(find.text('待核对的本机副本 3'), findsOneWidget);
        expect(find.text('待核对的本机副本 4'), findsOneWidget);
        expect(find.textContaining('绝密作业标题'), findsNothing);
        expect(find.textContaining('秘密课程名称'), findsNothing);
        expect(find.textContaining('13900001234'), findsNothing);
        expect(find.textContaining('1 条'), findsNothing);
        await tester.tap(find.text('关闭'));
        await tester.pumpAndSettle();
      },
    );

    testWidgets(
      'unverified primary and history slots (including partial) default to keep on cancel, barrier tap, back, focus loss, and double tap',
      (tester) async {
        final store = _Store()
          ..unverifiedCopyPresent = true
          ..recoveryBundle = fourSlotBundle(partialPrimary: true);
        addTearDown(store.dispose);
        await tester.pumpWidget(
          JournalScope(data: store, child: _app(CloudSyncScreen())),
        );
        await tester.pumpAndSettle();

        Future<void> pumpDialog() async {
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 250));
        }

        Future<void> openDeleteConfirmFor(int index) async {
          await scrollToCardButton(tester, '导出恢复副本');
          await tester.tap(find.text('导出恢复副本'));
          await pumpDialog();
          final deleteButtons = find.byTooltip('清理此待核对副本');
          expect(deleteButtons, findsNWidgets(4));
          await tester.tap(deleteButtons.at(index));
          await pumpDialog();
          expect(find.text('清理这份待核对副本？'), findsOneWidget);
          expect(find.textContaining('仅导出部分记录也可能遗漏数据'), findsOneWidget);
          expect(_buttonEnabled(tester, '清理副本'), isFalse);
        }

        // 1. Primary partial slot: check then cancel -> zero writes.
        await openDeleteConfirmFor(0);
        await tester.tap(find.text('我确认不再需要这份副本'));
        await pumpDialog();
        expect(_buttonEnabled(tester, '清理副本'), isTrue);
        await tester.tap(find.text('取消'));
        await tester.pumpAndSettle();
        expect(store.dismissedSlots, isEmpty);

        // 2. History partial slot (slot 3): check, unfocus, tap outside barrier -> zero writes.
        await openDeleteConfirmFor(3);
        await tester.tap(find.text('我确认不再需要这份副本'));
        await pumpDialog();
        FocusManager.instance.primaryFocus?.unfocus();
        await pumpDialog();
        expect(store.dismissedSlots, isEmpty);
        await tester.tapAt(const Offset(5, 5));
        await tester.pumpAndSettle();
        expect(store.dismissedSlots, isEmpty);

        // 3. System back -> zero writes.
        await openDeleteConfirmFor(1);
        await tester.tap(find.text('我确认不再需要这份副本'));
        await pumpDialog();
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(store.dismissedSlots, isEmpty);

        // 4. Double tap on confirm only submits once for the full-slot history slot.
        store.dismissGate = Completer<bool>();
        await openDeleteConfirmFor(3);
        await tester.tap(find.text('我确认不再需要这份副本'));
        await pumpDialog();
        final confirmBtn = find.text('清理副本');
        await tester.tap(confirmBtn);
        await tester.tap(confirmBtn, warnIfMissed: false);
        await tester.pump();
        store.dismissGate!.complete(true);
        await tester.pumpAndSettle();
        expect(store.dismissedSlots, [
          (slot: 3, fingerprint: 'bundle-fp-4slots'),
        ]);
      },
    );

    testWidgets(
      'P0-1 regression: unchecking then tapping delete in the same frame performs zero writes and re-checking still works',
      (tester) async {
        final store = _Store()
          ..unverifiedCopyPresent = true
          ..recoveryBundle = fourSlotBundle(partialPrimary: true);
        addTearDown(store.dispose);
        await tester.pumpWidget(
          JournalScope(data: store, child: _app(CloudSyncScreen())),
        );
        await tester.pumpAndSettle();

        Future<void> pumpDialog() async {
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 250));
        }

        await scrollToCardButton(tester, '导出恢复副本');
        await tester.tap(find.text('导出恢复副本'));
        await pumpDialog();
        await tester.tap(find.byTooltip('清理此待核对副本').at(3));
        await pumpDialog();

        // Check and settle to mount the enabled FilledButton closure.
        await tester.tap(find.text('我确认不再需要这份副本'));
        await pumpDialog();
        expect(_buttonEnabled(tester, '清理副本'), isTrue);

        // Uncheck and tap delete in the SAME frame (no pump between taps).
        final checkboxCenter = tester.getCenter(find.text('我确认不再需要这份副本'));
        final deleteCenter = tester.getCenter(find.text('清理副本'));
        tester.binding.handlePointerEvent(
          PointerDownEvent(pointer: 91, position: checkboxCenter),
        );
        tester.binding.handlePointerEvent(
          PointerUpEvent(pointer: 91, position: checkboxCenter),
        );
        tester.binding.handlePointerEvent(
          PointerDownEvent(pointer: 92, position: deleteCenter),
        );
        tester.binding.handlePointerEvent(
          PointerUpEvent(pointer: 92, position: deleteCenter),
        );
        await pumpDialog();

        expect(store.dismissedSlots, isEmpty);
        expect(find.text('清理这份待核对副本？'), findsOneWidget);
        expect(_buttonEnabled(tester, '清理副本'), isFalse);

        // Re-checking and confirming still deletes slot 3 once.
        await tester.tap(find.text('我确认不再需要这份副本'));
        await pumpDialog();
        expect(_buttonEnabled(tester, '清理副本'), isTrue);
        await tester.tap(find.text('清理副本'));
        await tester.pumpAndSettle();
        expect(store.dismissedSlots, [
          (slot: 3, fingerprint: 'bundle-fp-4slots'),
        ]);
      },
    );

    testWidgets(
      'P1-1 regression: same-frame tapping export and checkpoint clear then cancelling leaves page actionable',
      (tester) async {
        final store = _Store()
          ..set(_on)
          ..checkpointBackupPresent = true
          ..unverifiedCopyPresent = true
          ..recoveryBundle = fourSlotBundle(partialPrimary: true);
        addTearDown(store.dispose);
        await tester.pumpWidget(
          JournalScope(data: store, child: _app(CloudSyncScreen())),
        );
        await tester.pumpAndSettle();

        Future<void> pumpDialog() async {
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 250));
        }

        // Order A: export then checkpoint clear in the same frame via synchronous pointer events.
        await scrollToCardButton(tester, '已核对，清除检查点备份');
        final exportCenterA = tester.getCenter(find.text('导出恢复副本'));
        final clearCenterA = tester.getCenter(find.text('已核对，清除检查点备份'));
        tester.binding.handlePointerEvent(
          PointerDownEvent(pointer: 101, position: exportCenterA),
        );
        tester.binding.handlePointerEvent(
          PointerUpEvent(pointer: 101, position: exportCenterA),
        );
        tester.binding.handlePointerEvent(
          PointerDownEvent(pointer: 102, position: clearCenterA),
        );
        tester.binding.handlePointerEvent(
          PointerUpEvent(pointer: 102, position: clearCenterA),
        );
        await pumpDialog();

        // Only the first action's dialog opened.
        expect(find.text('选择恢复副本'), findsOneWidget);
        expect(find.text('清除检查点备份？'), findsNothing);
        await tester.tap(find.text('关闭'));
        await tester.pumpAndSettle();

        expect(find.byType(LinearProgressIndicator), findsNothing);
        expect(_buttonEnabled(tester, '导出恢复副本'), isTrue);
        expect(_buttonEnabled(tester, '已核对，清除检查点备份'), isTrue);
        expect(store.checkpointClearCalls, 0);
        expect(store.dismissedSlots, isEmpty);

        // Order B: checkpoint clear then export in the same frame via synchronous pointer events.
        final clearCenterB = tester.getCenter(find.text('已核对，清除检查点备份'));
        final exportCenterB = tester.getCenter(find.text('导出恢复副本'));
        tester.binding.handlePointerEvent(
          PointerDownEvent(pointer: 103, position: clearCenterB),
        );
        tester.binding.handlePointerEvent(
          PointerUpEvent(pointer: 103, position: clearCenterB),
        );
        tester.binding.handlePointerEvent(
          PointerDownEvent(pointer: 104, position: exportCenterB),
        );
        tester.binding.handlePointerEvent(
          PointerUpEvent(pointer: 104, position: exportCenterB),
        );
        await pumpDialog();

        expect(find.text('清除检查点备份？'), findsOneWidget);
        expect(find.text('选择恢复副本'), findsNothing);
        await tester.tap(find.text('取消'));
        await tester.pumpAndSettle();

        expect(find.byType(LinearProgressIndicator), findsNothing);
        expect(_buttonEnabled(tester, '导出恢复副本'), isTrue);
        expect(_buttonEnabled(tester, '已核对，清除检查点备份'), isTrue);
        expect(store.checkpointClearCalls, 0);

        // Subsequent normal dismiss still works.
        await tester.tap(find.text('导出恢复副本'));
        await pumpDialog();
        await tester.tap(find.byTooltip('清理此待核对副本').first);
        await pumpDialog();
        await tester.tap(find.text('我确认不再需要这份副本'));
        await pumpDialog();
        await tester.tap(find.text('清理副本'));
        await tester.pumpAndSettle();
        expect(store.dismissedSlots, [
          (slot: 0, fingerprint: 'bundle-fp-4slots'),
        ]);
      },
    );

    testWidgets(
      'account switch during confirmation and expired fingerprint perform zero writes',
      (tester) async {
        final store = _Store()
          ..unverifiedCopyPresent = true
          ..recoveryBundle = fourSlotBundle(partialPrimary: true);
        addTearDown(store.dispose);
        await tester.pumpWidget(
          JournalScope(data: store, child: _app(CloudSyncScreen())),
        );
        await tester.pumpAndSettle();

        Future<void> pumpDialog() async {
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 250));
        }

        // Account switch while delete confirm dialog is open (even bouncing back).
        await scrollToCardButton(tester, '导出恢复副本');
        await tester.tap(find.text('导出恢复副本'));
        await pumpDialog();
        await tester.tap(find.byTooltip('清理此待核对副本').first);
        await pumpDialog();
        await tester.tap(find.text('我确认不再需要这份副本'));
        await pumpDialog();

        store
          ..activeAccount = 'bob'
          ..epochOverride = 1
          ..publishForTest();
        await tester.pump();
        store
          ..activeAccount = 'alice'
          ..epochOverride = 2
          ..publishForTest();
        await tester.pump();

        await tester.tap(find.text('清理副本'));
        await tester.pumpAndSettle();
        expect(store.dismissedSlots, isEmpty);

        // Expired fingerprint: bundle changes before confirm -> store rejects with false.
        store.enforceBundleFingerprintMatch = true;
        await scrollToCardButton(tester, '导出恢复副本');
        await tester.tap(find.text('导出恢复副本'));
        await pumpDialog();
        await tester.tap(find.byTooltip('清理此待核对副本').first);
        await pumpDialog();

        // Mutate fingerprint while dialog is open.
        store.recoveryBundle = (
          fingerprint: 'bundle-fp-newer',
          copies: store.recoveryBundle!.copies,
        );
        await tester.tap(find.text('我确认不再需要这份副本'));
        await pumpDialog();
        await tester.tap(find.text('清理副本'));
        await tester.pumpAndSettle();

        expect(store.dismissedSlots, isEmpty);
        expect(store.recoveryBundle!.copies, hasLength(4));
        final staleNotice = find.text('副本状态已变化，请重新打开列表核对。');
        await tester.scrollUntilVisible(
          staleNotice,
          -150,
          scrollable: find
              .descendant(
                of: find.byType(ListView),
                matching: find.byType(Scrollable),
              )
              .first,
        );
        expect(staleNotice, findsOneWidget);
      },
    );

    testWidgets(
      'checkpoint backup clear and unverified slot dismiss are isolated and general _confirm stays untouched',
      (tester) async {
        final store = _Store()
          ..set(_on)
          ..checkpointBackupPresent = true
          ..unverifiedCopyPresent = true
          ..recoveryBundle = fourSlotBundle();
        addTearDown(store.dispose);
        await tester.pumpWidget(
          JournalScope(data: store, child: _app(CloudSyncScreen())),
        );
        await tester.pumpAndSettle();

        Future<void> pumpDialog() async {
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 250));
        }

        // 1. General _confirm caller (reveal recovery code) still has no checkbox.
        await tester.tap(find.text('查看 / 复制恢复码'));
        await tester.pumpAndSettle();
        expect(find.text('查看恢复码？'), findsOneWidget);
        expect(find.text('我确认不再需要这份副本'), findsNothing);
        await tester.tap(find.text('取消'));
        await tester.pumpAndSettle();

        // 2. Clear checkpoint backup confirmation states it does not restore coursework
        //    or delete unverified copies, and keeps unverified slots intact.
        await scrollToCardButton(tester, '已核对，清除检查点备份');
        await tester.tap(find.text('已核对，清除检查点备份'));
        await tester.pumpAndSettle();
        expect(find.text('清除检查点备份？'), findsOneWidget);
        expect(find.textContaining('不会恢复课业'), findsOneWidget);
        expect(find.textContaining('不会删除待核对副本'), findsOneWidget);
        expect(find.textContaining('原始检查点备份也可能是唯一的本机副本'), findsOneWidget);
        await tester.tap(find.text('清除备份'));
        await tester.pumpAndSettle();
        expect(store.checkpointClearCalls, 1);
        expect(store.dismissedSlots, isEmpty);
        expect(store.unverifiedCopyPresent, isTrue);

        // 3. Dismissing unverified slot never triggers checkpoint backup clear.
        store.checkpointBackupPresent = true;
        store.publishForTest();
        await tester.pumpAndSettle();
        await scrollToCardButton(tester, '导出恢复副本');
        await tester.tap(find.text('导出恢复副本'));
        await pumpDialog();
        await tester.tap(find.byTooltip('清理此待核对副本').first);
        await pumpDialog();
        await tester.tap(find.text('我确认不再需要这份副本'));
        await pumpDialog();
        await tester.tap(find.text('清理副本'));
        await tester.pumpAndSettle();
        expect(store.dismissedSlots, hasLength(1));
        expect(store.checkpointClearCalls, 1);
      },
    );

    for (final theme in [StudyAssistantTheme.light, StudyAssistantTheme.dark]) {
      testWidgets(
        'narrow 320dp at 1.6x ${theme.brightness} renders unverified risk notice and dialogs without overflow',
        (tester) async {
          tester.view
            ..devicePixelRatio = 1
            ..physicalSize = const Size(320, 640);
          addTearDown(tester.view.reset);
          final store = _Store()
            ..set(_on)
            ..checkpointBackupPresent = true
            ..unverifiedCopyPresent = true
            ..recoveryBundle = fourSlotBundle(partialPrimary: true);
          addTearDown(store.dispose);

          Future<void> pumpDialog() async {
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 250));
          }

          await tester.pumpWidget(
            JournalScope(
              data: store,
              child: _app(CloudSyncScreen(), theme: theme, scale: 1.6),
            ),
          );
          await tester.pumpAndSettle();
          await scrollToCardButton(tester, '导出恢复副本');
          expect(tester.takeException(), isNull);

          await tester.tap(find.text('导出恢复副本'));
          await pumpDialog();
          expect(tester.takeException(), isNull);

          await tester.tap(find.byTooltip('清理此待核对副本').first);
          await pumpDialog();
          expect(tester.takeException(), isNull);
          expect(_buttonEnabled(tester, '清理副本'), isFalse);

          await tester.tap(find.text('我确认不再需要这份副本'));
          await pumpDialog();
          expect(tester.takeException(), isNull);
          expect(_buttonEnabled(tester, '清理副本'), isTrue);

          await tester.tap(find.text('取消'));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);

          await scrollToCardButton(tester, '已核对，清除检查点备份');
          await tester.tap(find.text('已核对，清除检查点备份'));
          await tester.pumpAndSettle();
          expect(find.text('清除检查点备份？'), findsOneWidget);
          expect(tester.takeException(), isNull);
          await tester.tap(find.text('取消'));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
        },
      );
    }
  });
}

class _Store extends TestJournalScope {
  _Store()
    : super.create(
        sessionStore: SecureSessionStore(),
        notificationService: FakeNotificationService(),
        widgetSnapshotService: FakeWidgetSnapshotService(),
      ) {
    bindOverrides(
      cloudSync: _CloudSyncFakeView(controllers!.cloudSync, this),
      session: _CloudSessionFakeView(controllers!.session, this),
    );
  }

  ManualCloudSyncState _state = _off;
  String activeAccount = 'alice';
  int epochOverride = 0;
  Completer<String?>? exportGate;
  Completer<bool>? dismissGate;
  Completer<CloudSyncResult>? newKeyGate, syncGate, pauseGate;
  bool throwStorage = false;
  bool checkpointBackupPresent = false;
  bool unverifiedCopyPresent = false;
  bool journalRestoreFailedValue = false;
  bool enforceBundleFingerprintMatch = false;
  int checkpointClearCalls = 0;
  CheckpointRecoveryCopies? recoveryBundle;
  final dismissedSlots = <({int slot, String fingerprint})>[];
  int cloudDropped = 0, localUnabsorbed = 0;

  CloudSyncStatus nextStatus = CloudSyncStatus.synced;
  int nextPending = 0, nextConflicts = 0, nextDeleteConflicts = 0;
  int newKeyCalls = 0, syncCalls = 0, resumeCalls = 0, pauseCalls = 0;
  int forgetCalls = 0, exportCalls = 0;
  final recoveryCodes = <String>[];
  var _keepOffOnFailure = false;

  void set(ManualCloudSyncState next) {
    _state = next;
    publishForTest();
  }

  ManualCloudSyncState _withEnabled(bool enabled, {bool syncing = false}) =>
      ManualCloudSyncState(
        isConfigured: _state.isConfigured,
        enabled: enabled,
        hasRecoveryCode: _state.hasRecoveryCode,
        isSyncing: syncing,
        pendingCount: _state.pendingCount,
        lastSyncedAt: _state.lastSyncedAt,
        lastResult: null,
        hasStorageError: _state.hasStorageError,
      );

  Future<CloudSyncResult> _finish(
    CloudSyncStatus status, {
    required bool enabled,
    required bool hasKey,
  }) async {
    if (throwStorage) throw const CloudSyncStorageException();
    final recovered =
        status == CloudSyncStatus.synced ||
        status == CloudSyncStatus.recoveredPending ||
        status == CloudSyncStatus.conflictsPending;
    final result = CloudSyncResult(
      status,
      pendingCount: nextPending,
      conflictCount: nextConflicts,
      deleteConflictCount: nextDeleteConflicts,
    );
    _state = ManualCloudSyncState(
      isConfigured: true,
      enabled: _keepOffOnFailure ? enabled && recovered : enabled,
      hasRecoveryCode: _keepOffOnFailure ? hasKey && recovered : hasKey,
      isSyncing: false,
      pendingCount: nextPending,
      lastSyncedAt: status == CloudSyncStatus.synced
          ? DateTime(2026, 12, 1, 10, 30)
          : _state.lastSyncedAt,
      lastResult: result,
      hasStorageError: false,
    );
    publishForTest();
    return result;
  }

  Future<bool> _clearCheckpoint(int expectedEpoch, String fingerprint) async {
    expect(fingerprint, 'fixture-fingerprint');
    checkpointClearCalls++;
    checkpointBackupPresent = false;
    publishForTest();
    return true;
  }

  Future<bool> _dismissCopy({
    required String bundleFingerprint,
    required int slot,
  }) async {
    if (enforceBundleFingerprintMatch &&
        recoveryBundle?.fingerprint != bundleFingerprint) {
      return false;
    }
    if (dismissGate != null) {
      final result = await dismissGate!.future;
      if (!result) return false;
    }
    dismissedSlots.add((slot: slot, fingerprint: bundleFingerprint));
    return true;
  }
}

class _CloudSessionFakeView extends DelegatingSessionAuthActions {
  _CloudSessionFakeView(super.base, this._owner) : super(pulse: _owner.pulse);
  final _Store _owner;

  @override
  int get accountEpoch => super.accountEpoch + _owner.epochOverride;
  @override
  String? get account => _owner.activeAccount;
  @override
  bool get isAuthenticated => true;
  @override
  bool get hasCloudCheckpointRecoveryBackup => _owner.checkpointBackupPresent;
  @override
  bool get hasUnverifiedCheckpointCopy => _owner.unverifiedCopyPresent;
  @override
  String? get cloudCheckpointRecoveryFingerprint =>
      _owner.checkpointBackupPresent ? 'fixture-fingerprint' : null;
  @override
  Future<CheckpointRecoveryCopies?> readCheckpointRecoveryCopies() async =>
      _owner.recoveryBundle;

  @override
  Future<bool> dismissUnverifiedRecoveryCopy({
    required int expectedEpoch,
    required String bundleFingerprint,
    required int slot,
  }) => _owner._dismissCopy(bundleFingerprint: bundleFingerprint, slot: slot);

  @override
  Future<bool> clearCloudCheckpointRecoveryBackup(
    int expectedEpoch,
    String fingerprint,
  ) => _owner._clearCheckpoint(expectedEpoch, fingerprint);
}

class _CloudSyncFakeView extends DelegatingCloudSyncActions {
  _CloudSyncFakeView(super.base, this._owner) : super(pulse: _owner.pulse);
  final _Store _owner;

  @override
  int get accountEpoch => super.accountEpoch + _owner.epochOverride;
  @override
  String? get account => _owner.activeAccount;
  @override
  bool get isAuthenticated => true;
  @override
  ManualCloudSyncState get cloudSyncState => _owner._state;
  @override
  bool get hasCloudCheckpointRecoveryBackup => _owner.checkpointBackupPresent;
  @override
  bool get hasUnverifiedCheckpointCopy => _owner.unverifiedCopyPresent;
  @override
  bool get journalRestoreFailed => _owner.journalRestoreFailedValue;
  @override
  int get courseworkCloudSyncDropped => _owner.cloudDropped;
  @override
  int get courseworkCloudSyncUnabsorbed => _owner.localUnabsorbed;
  @override
  String? get cloudCheckpointRecoveryFingerprint =>
      _owner.checkpointBackupPresent ? 'fixture-fingerprint' : null;
  @override
  Future<CheckpointRecoveryCopies?> readCheckpointRecoveryCopies() async =>
      _owner.recoveryBundle;

  @override
  Future<bool> dismissUnverifiedRecoveryCopy({
    required int expectedEpoch,
    required String bundleFingerprint,
    required int slot,
  }) => _owner._dismissCopy(bundleFingerprint: bundleFingerprint, slot: slot);

  @override
  Future<bool> clearCloudCheckpointRecoveryBackup(
    int expectedEpoch,
    String fingerprint,
  ) => _owner._clearCheckpoint(expectedEpoch, fingerprint);

  @override
  Future<CloudSyncResult> enableCloudSyncWithNewKey() {
    _owner.newKeyCalls++;
    if (_owner.newKeyGate != null) return _owner.newKeyGate!.future;
    return _owner._finish(_owner.nextStatus, enabled: true, hasKey: true);
  }

  @override
  Future<CloudSyncResult> enableCloudSyncWithRecoveryCode(String code) {
    _owner.recoveryCodes.add(code);
    _owner._keepOffOnFailure = true;
    try {
      return _owner._finish(_owner.nextStatus, enabled: true, hasKey: true);
    } finally {
      _owner._keepOffOnFailure = false;
    }
  }

  @override
  Future<CloudSyncResult> syncManualEntriesNow() {
    _owner.syncCalls++;
    if (_owner.syncGate != null) {
      _owner._state = _owner._withEnabled(_owner._state.enabled, syncing: true);
      _owner.publishForTest();
      return _owner.syncGate!.future;
    }
    return _owner._finish(
      _owner.nextStatus,
      enabled: _owner._state.enabled,
      hasKey: _owner._state.hasRecoveryCode,
    );
  }

  @override
  Future<CloudSyncResult> resumeCloudSync() {
    _owner.resumeCalls++;
    return _owner._finish(
      _owner.nextStatus,
      enabled: true,
      hasKey: _owner._state.hasRecoveryCode,
    );
  }

  @override
  Future<CloudSyncResult> disableCloudSync({bool forgetKey = false}) {
    if (forgetKey) {
      _owner.forgetCalls++;
    } else {
      _owner.pauseCalls++;
    }
    if (_owner.pauseGate != null) {
      _owner._state = _owner._withEnabled(
        false,
        syncing: _owner._state.isSyncing,
      );
      _owner.publishForTest();
      return _owner.pauseGate!.future;
    }
    return _owner._finish(
      CloudSyncStatus.disabled,
      enabled: false,
      hasKey: !forgetKey,
    );
  }

  @override
  Future<String?> exportCloudSyncRecoveryCode() {
    _owner.exportCalls++;
    return _owner.exportGate?.future ?? Future.value(_fakeCode);
  }
}

class _RouterStore extends TestJournalScope {
  _RouterStore()
    : super.create(
        sessionStore: SecureSessionStore(),
        notificationService: LocalNotificationService(),
        widgetSnapshotService: FakeWidgetSnapshotService(),
      ) {
    bindOverrides(
      session: _RouterSessionView(controllers!.session, pulse: pulse),
      cloudSync: _RouterCloudView(controllers!.cloudSync, pulse: pulse),
      home: _RouterHomeView(controllers!.home, pulse: pulse),
      sync: _RouterSyncView(controllers!.sync, pulse: pulse),
    );
  }
}

class _RouterSessionView extends DelegatingSessionAuthActions {
  _RouterSessionView(super.base, {super.pulse});
  @override
  bool get isAuthenticated => true;
  @override
  String? get account => 'alice';
}

class _RouterCloudView extends DelegatingCloudSyncActions {
  _RouterCloudView(super.base, {super.pulse});
  @override
  bool get isAuthenticated => true;
  @override
  String? get account => 'alice';
}

class _RouterHomeView extends DelegatingHomeCourseworkFeed {
  _RouterHomeView(super.base, {super.pulse});
  @override
  bool get isAuthenticated => true;
  @override
  String? get account => 'alice';
}

class _RouterSyncView extends DelegatingSyncStatusFeed {
  _RouterSyncView(super.base, {super.pulse});
  @override
  bool get isAuthenticated => true;
  @override
  Future<bool> runDueAutoSync({DateTime? now}) async => false;
}

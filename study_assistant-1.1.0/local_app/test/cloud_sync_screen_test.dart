import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:study_assistant_mobile/main.dart';
import 'package:study_assistant_mobile/src/app/app_shell.dart';
import 'package:study_assistant_mobile/src/features/cloud_sync_screen.dart';
import 'package:study_assistant_mobile/src/features/profile_screen.dart';
import 'package:journal_core/journal_core.dart';
import 'package:study_assistant_mobile/src/services/assignment_store.dart';
import 'package:study_assistant_mobile/src/services/local_notification_service.dart';
import 'package:study_assistant_mobile/src/services/secure_session_store.dart';
import 'package:study_assistant_mobile/src/services/widget_snapshot_service.dart';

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
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('clearing a sync checkpoint backup requires confirmation', (
    tester,
  ) async {
    final store = _Store()..checkpointBackupPresent = true;
    addTearDown(store.dispose);
    await tester.pumpWidget(_app(CloudSyncScreen(store: store)));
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
    await tester.pumpWidget(_app(CloudSyncScreen(store: store)));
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
    await tester.pumpWidget(_app(CloudSyncScreen(store: store)));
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
    await tester.pumpWidget(_app(CloudSyncScreen(store: store)));
    expect(find.textContaining('请先保存恢复码'), findsOneWidget);
    expect(find.textContaining('重置云同步'), findsOneWidget);
    expect(find.text('重置本机同步密钥'), findsOneWidget);
  });

  testWidgets('unconfigured service degrades without actions', (tester) async {
    final store = _Store()..set(_unconfigured);
    addTearDown(store.dispose);
    await tester.pumpWidget(_app(CloudSyncScreen(store: store)));
    expect(find.text('云同步服务暂未启用'), findsOneWidget);
    expect(find.textContaining('本机待办不受影响'), findsOneWidget);
    expect(find.text('首次开启并生成恢复码'), findsNothing);
    expect(find.text('立即同步'), findsNothing);
    expect(store.newKeyCalls, 0);
    expect(cloudSyncEntrySummary(store.cloudSyncState), '服务暂未配置');
  });

  testWidgets('invalid codes never reach the store; a valid code recovers', (
    tester,
  ) async {
    final store = _Store();
    addTearDown(store.dispose);
    await tester.pumpWidget(_app(CloudSyncScreen(store: store)));
    expect(cloudSyncEntrySummary(store.cloudSyncState), '未开启 · 同步待办、置顶与本机状态');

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
    await tester.pumpWidget(_app(CloudSyncScreen(store: store)));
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
    expect(cloudSyncEntrySummary(store.cloudSyncState), '已同步');

    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(_app(CloudSyncScreen(store: store)));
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
    await tester.pumpWidget(_app(CloudSyncScreen(store: store)));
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
    await tester.pumpWidget(_app(CloudSyncScreen(store: store)));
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
    await tester.pumpWidget(_app(CloudSyncScreen(store: store)));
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
      await tester.pumpWidget(_app(CloudSyncScreen(store: store)));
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
    await tester.pumpWidget(_app(CloudSyncScreen(store: store)));
    final code = CloudSyncRecoveryCode.generate().format();
    final typed = code.toLowerCase().replaceAll('-', '');
    await tester.enterText(find.byType(TextField), typed);
    await tester.pump();
    await tester.tap(find.text('恢复并同步'));
    await tester.pumpAndSettle();
    expect(store.recoveryCodes.length, 1);
    expect(store.cloudSyncState.hasRecoveryCode, isFalse);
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
    await tester.pumpWidget(_app(CloudSyncScreen(store: store)));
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
      await tester.pumpWidget(_app(CloudSyncScreen(store: store)));
      await tester.tap(find.text('立即同步'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(store.syncCalls, 1);
      expect(store.cloudSyncState.isSyncing, isTrue);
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
      expect(store.cloudSyncState.enabled, isFalse);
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
    await tester.pumpWidget(_app(CloudSyncScreen(store: store)));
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
    await tester.pumpWidget(_app(CloudSyncScreen(store: store)));
    await tester.tap(find.text('暂停云同步'));
    await tester.pumpAndSettle();
    expect(store.pauseCalls, 1);
    expect(store.forgetCalls, 0);
    expect(find.text('云同步已暂停'), findsOneWidget);
    expect(cloudSyncEntrySummary(store.cloudSyncState), '已暂停，恢复码保留在本机');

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
    await tester.pumpWidget(_app(CloudSyncScreen(store: store)));
    await tester.tap(find.text('查看 / 复制恢复码'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('查看恢复码'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(store.exportCalls, 1);

    store.activeAccount = 'bob';
    store.notifyListeners();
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
    await tester.pumpWidget(_app(CloudSyncScreen(store: store)));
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
    await tester.pumpWidget(_app(CloudSyncScreen(store: store)));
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
    await tester.pumpWidget(_app(CloudSyncScreen(store: store)));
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
          _app(CloudSyncScreen(store: store), theme: theme, scale: 1.6),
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
        GoRoute(
          path: '/profile',
          builder: (_, __) => ProfileScreen(store: store),
        ),
        GoRoute(
          path: '/settings/cloud-sync',
          builder: (_, __) => const Scaffold(body: Text('云同步路由目标')),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      MaterialApp.router(
        theme: StudyAssistantTheme.light,
        routerConfig: router,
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
        assignmentStore: store,
        notificationService: LocalNotificationService(),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(CloudSyncScreen), findsOneWidget);
    expect(find.text('待办云同步'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

class _Store extends AssignmentStore {
  _Store()
    : super(
        sessionStore: SecureSessionStore(),
        notificationService: _NoopNotifications(),
        widgetSnapshotService: _NoopWidgets(),
      );

  ManualCloudSyncState _state = _off;
  String activeAccount = 'alice';
  Completer<String?>? exportGate;
  Completer<CloudSyncResult>? newKeyGate, syncGate, pauseGate;
  bool throwStorage = false;
  bool checkpointBackupPresent = false;
  int checkpointClearCalls = 0;
  int cloudDropped = 0, localUnabsorbed = 0;
  @override
  bool get hasCloudCheckpointRecoveryBackup => checkpointBackupPresent;
  @override
  int get courseworkCloudSyncDropped => cloudDropped;
  @override
  int get courseworkCloudSyncUnabsorbed => localUnabsorbed;

  @override
  String? get cloudCheckpointRecoveryFingerprint =>
      checkpointBackupPresent ? 'fixture-fingerprint' : null;

  @override
  Future<bool> clearCloudCheckpointRecoveryBackup(
    int expectedEpoch,
    String fingerprint,
  ) async {
    expect(fingerprint, 'fixture-fingerprint');
    checkpointClearCalls++;
    checkpointBackupPresent = false;
    notifyListeners();
    return true;
  }

  CloudSyncStatus nextStatus = CloudSyncStatus.synced;
  int nextPending = 0, nextConflicts = 0, nextDeleteConflicts = 0;
  int newKeyCalls = 0, syncCalls = 0, resumeCalls = 0, pauseCalls = 0;
  int forgetCalls = 0, exportCalls = 0;
  final recoveryCodes = <String>[];
  var _keepOffOnFailure = false;

  @override
  ManualCloudSyncState get cloudSyncState => _state;
  @override
  String? get account => activeAccount;
  @override
  bool get isAuthenticated => true;

  void set(ManualCloudSyncState next) {
    _state = next;
    notifyListeners();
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
      // A failed recovery keeps sync off so the user can fix the code.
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
    notifyListeners();
    return result;
  }

  @override
  Future<CloudSyncResult> enableCloudSyncWithNewKey() {
    newKeyCalls++;
    if (newKeyGate != null) return newKeyGate!.future;
    return _finish(nextStatus, enabled: true, hasKey: true);
  }

  @override
  Future<CloudSyncResult> enableCloudSyncWithRecoveryCode(String code) {
    recoveryCodes.add(code);
    _keepOffOnFailure = true;
    try {
      return _finish(nextStatus, enabled: true, hasKey: true);
    } finally {
      _keepOffOnFailure = false;
    }
  }

  @override
  Future<CloudSyncResult> syncManualEntriesNow() {
    syncCalls++;
    if (syncGate != null) {
      _state = _withEnabled(_state.enabled, syncing: true);
      notifyListeners();
      // The late result is delivered raw: the real store's revision guard
      // would turn it into sessionChanged, but the page must not rely on that.
      return syncGate!.future;
    }
    return _finish(
      nextStatus,
      enabled: _state.enabled,
      hasKey: _state.hasRecoveryCode,
    );
  }

  @override
  Future<CloudSyncResult> resumeCloudSync() {
    resumeCalls++;
    return _finish(nextStatus, enabled: true, hasKey: _state.hasRecoveryCode);
  }

  @override
  Future<CloudSyncResult> disableCloudSync({bool forgetKey = false}) {
    if (forgetKey) {
      forgetCalls++;
    } else {
      pauseCalls++;
    }
    if (pauseGate != null) {
      // Like the real store: the guard flips `enabled` at once while the old
      // sync may still be in flight until its late result is discarded.
      _state = _withEnabled(false, syncing: _state.isSyncing);
      notifyListeners();
      return pauseGate!.future;
    }
    return _finish(
      CloudSyncStatus.disabled,
      enabled: false,
      hasKey: !forgetKey,
    );
  }

  @override
  Future<String?> exportCloudSyncRecoveryCode() {
    exportCalls++;
    return exportGate?.future ?? Future.value(_fakeCode);
  }
}

class _RouterStore extends AssignmentStore {
  _RouterStore()
    : super(
        sessionStore: SecureSessionStore(),
        notificationService: LocalNotificationService(),
        widgetSnapshotService: _NoopWidgets(),
      );

  @override
  bool get isAuthenticated => true;
  @override
  String? get account => 'alice';
  @override
  Future<bool> runDueAutoSync({DateTime? now}) async => false;
}

class _NoopNotifications extends LocalNotificationService {
  @override
  Future<void> cancelPrivateSchedules() async {}
  @override
  Future<void> rescheduleAssignments(
    List<Assignment> assignments, {
    List<int>? offsetsMinutes,
  }) async {}
}

class _NoopWidgets extends WidgetSnapshotService {
  @override
  Future<void> saveAssignments(List<Assignment> assignments) async {}
}

import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_assistant_mobile/src/app/app_shell.dart';
import 'package:study_assistant_mobile/src/app/journal.dart';
import 'package:chaoxing_client/chaoxing_client.dart';
import 'package:study_assistant_mobile/src/features/login_screen.dart';
import 'package:study_assistant_mobile/src/services/secure_session_store.dart';
import '../support/test_assembler.dart';

void main() {
  testWidgets('shows the learning account and password fields', (tester) async {
    TestStorageSeeder.empty();
    final store = JournalTestHarness.createControllers(
      sessionStore: _MemorySessionStore(),
      notificationService: FakeNotificationService(),
      widgetSnapshotService: FakeWidgetSnapshotService(),
    );
    addTearDown(store.dispose);

    await tester.pumpWidget(
      JournalScope(
        data: store,
        child: MaterialApp(home: LoginScreen()),
      ),
    );

    expect(find.text('学习通登录'), findsOneWidget);
    expect(find.byType(TextField), findsNWidgets(2));
    expect(
      tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
      isNull,
    );
  });

  testWidgets('keeps agreement default and validates before login', (
    tester,
  ) async {
    TestStorageSeeder.empty();
    final store = JournalTestHarness.createControllers(
      sessionStore: _MemorySessionStore(),
      notificationService: FakeNotificationService(),
      widgetSnapshotService: FakeWidgetSnapshotService(),
    );
    addTearDown(store.dispose);

    await tester.pumpWidget(
      JournalScope(
        data: store,
        child: MaterialApp(home: LoginScreen()),
      ),
    );

    final login = find.widgetWithText(FilledButton, '登录学习通');
    final checkbox = find.byType(Checkbox);
    expect(tester.widget<Checkbox>(checkbox).value, isFalse);
    expect(tester.widget<FilledButton>(login).onPressed, isNull);

    await tester.enterText(find.byType(TextField).at(0), 'student');
    await tester.enterText(find.byType(TextField).at(1), 'password');
    await tester.pump();
    expect(tester.widget<FilledButton>(login).onPressed, isNull);

    await tester.ensureVisible(checkbox);
    await tester.tap(checkbox);
    await tester.pump();
    expect(tester.widget<Checkbox>(checkbox).value, isTrue);
    expect(tester.widget<FilledButton>(login).onPressed, isNotNull);

    await tester.tap(checkbox);
    await tester.pump();
    expect(tester.widget<FilledButton>(login).onPressed, isNull);
  });

  testWidgets('login failure is shown without additional typing', (
    tester,
  ) async {
    TestStorageSeeder.empty();
    final store = JournalTestHarness.createControllers(
      sessionStore: _MemorySessionStore(),
      notificationService: FakeNotificationService(),
      widgetSnapshotService: FakeWidgetSnapshotService(),
      chaoxingClient: _FailingChaoxingClient(),
    );
    addTearDown(store.dispose);

    await tester.pumpWidget(
      JournalScope(
        data: store,
        child: MaterialApp(home: LoginScreen()),
      ),
    );
    await tester.enterText(find.byType(TextField).at(0), 'student');
    await tester.enterText(find.byType(TextField).at(1), 'bad-password');
    await tester.ensureVisible(find.byType(Checkbox));
    await tester.tap(find.byType(Checkbox));
    await tester.pump();
    await tester.tap(find.text('登录学习通'));
    await tester.pumpAndSettle();

    expect(find.textContaining('登录失败'), findsOneWidget);
    expect(find.byIcon(Icons.info_outline_rounded), findsOneWidget);
  });

  testWidgets('agreement links navigate independently', (tester) async {
    TestStorageSeeder.empty();
    final store = JournalTestHarness.createControllers(
      sessionStore: _MemorySessionStore(),
      notificationService: FakeNotificationService(),
      widgetSnapshotService: FakeWidgetSnapshotService(),
    );
    addTearDown(store.dispose);

    await tester.pumpWidget(
      JournalScope(
        data: store,
        child: MaterialApp(home: LoginScreen()),
      ),
    );
    await tester.scrollUntilVisible(
      find.text('《服务协议》'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('《服务协议》'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(AppBar, '服务协议'), findsOneWidget);

    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('《隐私协议》'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('《隐私协议》'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(AppBar, '隐私协议'), findsOneWidget);
  });

  testWidgets('agreement panel has readable links and full-size tap targets', (
    tester,
  ) async {
    TestStorageSeeder.empty();
    final store = JournalTestHarness.createControllers(
      sessionStore: _MemorySessionStore(),
      notificationService: FakeNotificationService(),
      widgetSnapshotService: FakeWidgetSnapshotService(),
    );
    addTearDown(store.dispose);
    await (FontLoader(
      Journal.bodyFamily,
    )..addFont(rootBundle.load('assets/type/LXGWWenKaiScreen.ttf'))).load();
    final semantics = tester.ensureSemantics();
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    for (final scenario in [
      (width: 320.0, scale: 1.0),
      (width: 320.0, scale: 2.0),
      (width: 390.0, scale: 1.0),
      (width: 390.0, scale: 2.0),
    ]) {
      final boundary = GlobalKey();
      tester.view.physicalSize = Size(scenario.width, 900);
      tester.view.devicePixelRatio = 1;
      await tester.pumpWidget(
        JournalScope(
          data: store,
          child: MaterialApp(
            theme: StudyAssistantTheme.light,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: TextScaler.linear(scenario.scale)),
              child: child!,
            ),
            home: RepaintBoundary(key: boundary, child: LoginScreen()),
          ),
        ),
      );
      await tester.scrollUntilVisible(
        find.text('我已阅读并同意'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pump();
      if (const bool.fromEnvironment('CAPTURE_UI')) {
        await tester.runAsync(() async {
          final image =
              await (boundary.currentContext!.findRenderObject()
                      as RenderRepaintBoundary)
                  .toImage();
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          final out = Directory(
            '${Directory.systemTemp.path}/learning-assistant-visual',
          );
          await out.create(recursive: true);
          await File(
            '${out.path}/login-${scenario.width.toInt()}-${scenario.scale}.png',
          ).writeAsBytes(bytes!.buffer.asUint8List());
          image.dispose();
        });
      }

      expect(find.text('我已阅读并同意'), findsOneWidget);
      expect(find.text('《服务协议》'), findsOneWidget);
      expect(find.text('《隐私协议》'), findsOneWidget);
      expect(find.text('课程与作业数据保存在本机。'), findsOneWidget);
      expect(find.bySemanticsLabel('查看《服务协议》'), findsOneWidget);
      expect(find.bySemanticsLabel('查看《隐私协议》'), findsOneWidget);
      expect(find.byType(FittedBox), findsNothing);

      final service = tester.getSize(find.widgetWithText(TextButton, '《服务协议》'));
      final privacy = tester.getSize(find.widgetWithText(TextButton, '《隐私协议》'));
      expect(service.height, greaterThanOrEqualTo(48));
      expect(privacy.height, greaterThanOrEqualTo(48));
      expect(service.width, greaterThanOrEqualTo(48));
      expect(privacy.width, greaterThanOrEqualTo(48));

      final serviceButton = tester.widget<TextButton>(
        find.widgetWithText(TextButton, '《服务协议》'),
      );
      expect(serviceButton.style?.foregroundColor?.resolve({}), Journal.ink);
      final noticeFinder = find.text('课程与作业数据保存在本机。');
      final notice = tester.widget<Text>(noticeFinder);
      expect(notice.style?.fontSize, 13.5);
      expect(notice.style?.color, Journal.muted);
      expect(find.text('账号密码保存在本机安全存储中。'), findsNothing);
      expect(find.text('登录与同步直接连接学习通，不经过开发者服务器。'), findsNothing);
      expect(tester.takeException(), isNull);
    }
    semantics.dispose();
  });

  testWidgets('agreement copy and links share the visible text baseline', (
    tester,
  ) async {
    TestStorageSeeder.empty();
    final store = JournalTestHarness.createControllers(
      sessionStore: _MemorySessionStore(),
      notificationService: FakeNotificationService(),
      widgetSnapshotService: FakeWidgetSnapshotService(),
    );
    addTearDown(store.dispose);
    await (FontLoader(
      Journal.bodyFamily,
    )..addFont(rootBundle.load('assets/type/LXGWWenKaiScreen.ttf'))).load();
    tester.view.physicalSize = const Size(390, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      JournalScope(
        data: store,
        child: MaterialApp(
          theme: StudyAssistantTheme.light,
          home: LoginScreen(),
        ),
      ),
    );
    await tester.scrollUntilVisible(
      find.text('我已阅读并同意'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pump();

    final body = find.text('我已阅读并同意');
    final service = find.text('《服务协议》');
    final privacy = find.text('《隐私协议》');
    final bodyRect = tester.getRect(body);
    final serviceRect = tester.getRect(service);
    if (serviceRect.top < bodyRect.bottom) {
      expect(
        (tester.getCenter(service).dy - tester.getCenter(body).dy).abs(),
        lessThan(0.5),
      );
    }
    final privacyRect = tester.getRect(privacy);
    if (privacyRect.top < bodyRect.bottom) {
      expect(
        (tester.getCenter(privacy).dy - tester.getCenter(body).dy).abs(),
        lessThan(0.5),
      );
    }
  });

  testWidgets(
    'cross-frame delayed login failure exits loading state and renders error card without form edits',
    (tester) async {
      TestStorageSeeder.empty();
      final client = _DelayedFailingChaoxingClient();
      final store = JournalTestHarness.createControllers(
        sessionStore: _MemorySessionStore(),
        chaoxingClient: client,
        notificationService: FakeNotificationService(),
        widgetSnapshotService: FakeWidgetSnapshotService(),
      );
      addTearDown(store.dispose);

      await tester.pumpWidget(
        JournalScope(
          data: store,
          child: const MaterialApp(home: LoginScreen()),
        ),
      );

      final fields = find.byType(TextField);
      await tester.enterText(fields.at(0), '13800138000');
      await tester.enterText(fields.at(1), 'wrong-password');
      await tester.tap(find.byType(Checkbox));
      await tester.pump();

      final submitFinder = find.byType(FilledButton);
      expect(tester.widget<FilledButton>(submitFinder).onPressed, isNotNull);

      // Submit login; client holds the future across frames so LoginScreen
      // enters busy/loading state first.
      await tester.tap(submitFinder);
      await tester.pump();
      expect(store.session.isLoading, isTrue);
      expect(tester.widget<FilledButton>(submitFinder).onPressed, isNull);

      // Complete failure in a subsequent frame WITHOUT touching any TextField!
      client.completeFailure('账号或密码错误，请核对后重试');
      await tester.pump();
      await tester.pump();

      expect(store.session.isLoading, isFalse);
      expect(find.text('账号或密码错误，请核对后重试'), findsOneWidget);
      expect(tester.widget<FilledButton>(submitFinder).onPressed, isNotNull);
    },
  );
}

class _MemorySessionStore extends SecureSessionStore {}

class _FailingChaoxingClient extends ChaoxingLocalClient {
  @override
  Future<ChaoxingLoginResult> login({
    required String account,
    required String password,
  }) async {
    return const ChaoxingLoginResult(success: false, message: '登录失败');
  }
}

class _DelayedFailingChaoxingClient extends ChaoxingLocalClient {
  final Completer<ChaoxingLoginResult> _completer =
      Completer<ChaoxingLoginResult>();

  void completeFailure(String message) {
    _completer.complete(ChaoxingLoginResult(success: false, message: message));
  }

  @override
  Future<ChaoxingLoginResult> login({
    required String account,
    required String password,
  }) => _completer.future;
}

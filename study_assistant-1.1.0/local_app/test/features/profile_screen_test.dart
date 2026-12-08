import 'package:dio/dio.dart';
import 'package:study_assistant_mobile/src/local/local_assignment_repository.dart';
import 'package:flutter/services.dart';
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:study_assistant_mobile/src/app/app_shell.dart';
import 'package:study_assistant_mobile/src/app/journal.dart';
import 'package:study_assistant_mobile/src/features/course_list_screen.dart';
import 'package:study_assistant_mobile/src/features/local_records_screen.dart';
import 'package:study_assistant_mobile/src/features/open_source_screen.dart';
import 'package:study_assistant_mobile/src/features/profile_records_screen.dart';
import 'package:study_assistant_mobile/src/features/profile_screen.dart';
import 'package:study_assistant_mobile/src/features/widgets/journal_grouped_card.dart';
import 'package:journal_core/journal_core.dart';
import 'package:study_assistant_mobile/src/services/secure_session_store.dart';
import '../support/test_assembler.dart';

void main() {
  testWidgets(
    'github copy control is a 48x48 frameless muted icon button with tooltip',
    (t) async {
      TestStorageSeeder.empty();
      final store = JournalTestHarness.createControllers(
        sessionStore: _MemorySessionStore(),
        notificationService: FakeNotificationService(),
        widgetSnapshotService: FakeWidgetSnapshotService(),
      );
      addTearDown(store.dispose);
      await t.pumpWidget(
        JournalScope(
          data: store,
          child: MaterialApp(home: Scaffold(body: ProfileScreen())),
        ),
      );
      await t.scrollUntilVisible(find.text('GitHub 项目'), 400);
      final copyFinder = find.byKey(const ValueKey('profile-github-copy'));
      expect(copyFinder, findsOneWidget);
      final button = t.widget<IconButton>(
        find.descendant(of: copyFinder, matching: find.byType(IconButton)),
      );
      expect(button.tooltip, '复制仓库链接');
      expect(t.getSize(copyFinder), const Size(48, 48));
      final icon = t.widget<Icon>(
        find.descendant(of: copyFinder, matching: find.byType(Icon)),
      );
      expect(icon.icon, Icons.copy_rounded);
      expect(icon.size, 18);
      expect(icon.color, JournalPalette.light.muted);
      expect(
        find.ancestor(of: copyFinder, matching: find.byType(OutlinedButton)),
        findsNothing,
      );
      expect(find.text('复制链接'), findsNothing);
    },
  );

  testWidgets('profile copy aligns with settings at 360dp and 1.3x', (t) async {
    TestStorageSeeder.empty();
    t.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(360, 900);
    addTearDown(t.view.reset);
    final store = JournalTestHarness.createControllers(
      sessionStore: _MemorySessionStore(),
      notificationService: FakeNotificationService(),
      widgetSnapshotService: FakeWidgetSnapshotService(),
    );
    addTearDown(store.dispose);
    for (final theme in [StudyAssistantTheme.light, StudyAssistantTheme.dark]) {
      await t.pumpWidget(const SizedBox.shrink());
      await t.pumpWidget(
        JournalScope(
          data: store,
          child: MaterialApp(
            theme: theme,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: const TextScaler.linear(1.3)),
              child: child!,
            ),
            home: Scaffold(body: ProfileScreen()),
          ),
        ),
      );
      await t.scrollUntilVisible(find.text('检查更新'), 200);
      final settings = find.ancestor(
        of: find.text('检查更新'),
        matching: find.byType(JournalGroupTile),
      );
      final chevron = find.descendant(
        of: settings,
        matching: find.byIcon(Icons.chevron_right_rounded),
      );
      expect(chevron, findsOneWidget);
      await t.scrollUntilVisible(find.text('GitHub 项目'), 200);
      final target = find.byKey(const ValueKey('profile-github-copy'));
      await t.ensureVisible(target);
      await t.pumpAndSettle();
      expect(t.getSize(target), const Size(48, 48));
      expect(
        find.descendant(
          of: find.ancestor(
            of: find.text('GitHub 项目'),
            matching: find.byType(JournalGroupTile),
          ),
          matching: find.byIcon(Icons.open_in_new_rounded),
        ),
        findsOneWidget,
      );
      expect(t.takeException(), isNull);
    }
  });

  testWidgets('profile uses tinted groups and berry destructive actions', (
    tester,
  ) async {
    TestStorageSeeder.autoSyncDisabled();
    tester.view.physicalSize = const Size(420, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final store = JournalTestHarness.createControllers(
      sessionStore: _MemorySessionStore(),
      notificationService: FakeNotificationService(),
      widgetSnapshotService: FakeWidgetSnapshotService(),
    );
    addTearDown(store.dispose);
    await tester.pumpWidget(
      JournalScope(
        data: store,
        child: MaterialApp(
          theme: StudyAssistantTheme.light,
          home: Scaffold(body: ProfileScreen()),
        ),
      ),
    );

    final courses = tester.widget<JournalGroupedCard>(
      find.byKey(const ValueKey('profile-group-courses')),
    );
    expect(courses.backgroundColor, isNull);
    expect(
      tester.widget<Icon>(find.byIcon(Icons.school_rounded)).color,
      Journal.ink,
    );
    expect(
      find.byKey(const ValueKey('profile-campus-service-slot')),
      findsOneWidget,
    );

    for (final (title, accent) in [
      ('同步与提醒', Journal.ink),
      ('记录与备份', Journal.ink),
      ('关于与更新', Journal.ink),
    ]) {
      await tester.scrollUntilVisible(
        find.text(title),
        240,
        scrollable: find.byType(Scrollable).first,
      );
      final titleText = tester.widget<Text>(find.text(title));
      final foreground = Color.lerp(Journal.ink, accent, .50);
      expect(titleText.style?.fontFamily, Journal.bodyFamily);
      expect(titleText.style?.color, foreground);
      final headerBox = tester.widget<Container>(
        find.byKey(ValueKey('profile-group-$title')),
      );
      expect(
        (headerBox.decoration as BoxDecoration?)?.color,
        JournalPalette.light.sectionHeaderFill,
      );
      if (title == '同步与提醒') {
        final healthIcon = find.byIcon(Icons.notifications_none_rounded);
        expect(tester.widget<Icon>(healthIcon).color, foreground);
      }
      if (title == '关于与更新') {
        final updateIcon = find.byIcon(Icons.system_update_alt_rounded);
        expect(tester.widget<Icon>(updateIcon).color, foreground);
      }
    }

    await tester.scrollUntilVisible(
      find.text('退出登录并清理本机记录'),
      240,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(find.text('退出登录并清理本机记录'));
    await tester.pumpAndSettle();
    final logout = tester.widget<OutlinedButton>(
      find.widgetWithText(OutlinedButton, '退出登录并清理本机记录'),
    );
    expect(
      logout.style?.foregroundColor?.resolve(const <WidgetState>{}),
      Journal.berry,
    );
    expect(
      logout.style?.backgroundColor?.resolve(const <WidgetState>{}),
      Journal.sheet,
    );
    expect(
      logout.style?.side?.resolve(const <WidgetState>{}),
      BorderSide(color: JournalPalette.light.berryBorder, width: 1.0),
    );
    expect(
      StudyAssistantTheme.light.textButtonTheme.style?.foregroundColor?.resolve(
        const <WidgetState>{},
      ),
      Journal.ink,
    );
    await tester.tap(find.text('退出登录并清理本机记录'));
    await tester.pumpAndSettle();
    final dangerous = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, '确认退出并清理'),
    );
    expect(
      dangerous.style?.backgroundColor?.resolve(const <WidgetState>{}),
      Journal.berry,
    );
    expect(
      dangerous.style?.foregroundColor?.resolve(const <WidgetState>{}),
      JournalPalette.light.onPrimaryFill,
    );
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
  });

  testWidgets('hidden assignments can be restored from profile', (
    tester,
  ) async {
    TestStorageSeeder.empty();
    final store = JournalTestHarness.createControllers(
      sessionStore: _MemorySessionStore(),
      notificationService: FakeNotificationService(),
      widgetSnapshotService: FakeWidgetSnapshotService(),
    );
    addTearDown(store.dispose);
    await store.restoreSession();
    await (store.accountSessionRepository as LocalAssignmentRepository)
        .mergeAndSave([
          Assignment(
            id: 'cx:work:1:2:hidden-1',
            courseName: '数学',
            title: '隐藏样例',
            deadlineAt: null,
            requirementsText: '',
            status: 'pending',
            lastSyncedAt: DateTime.now(),
          ),
        ]);
    await store.home.updateCompletion('cx:work:1:2:hidden-1', true);
    final router = GoRouter(
      initialLocation: '/profile',
      routes: [
        GoRoute(
          path: '/profile',
          builder: (_, __) => Scaffold(body: ProfileScreen()),
        ),
        GoRoute(
          path: '/profile/records',
          builder: (_, __) => ProfileRecordsScreen(),
        ),
        GoRoute(
          path: '/records',
          builder: (_, state) => LocalRecordsScreen(
            initialFilter: LocalRecordFilterSpec.fromQueryParameters(
              state.uri.queryParameters,
            ),
          ),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      JournalScope(
        data: store,
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.scrollUntilVisible(find.text('学习记录').hitTestable(), 180);
    await tester.tap(find.text('学习记录'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('已隐藏作业'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('已隐藏作业'));
    await tester.pumpAndSettle();
    expect(find.text('隐藏样例'), findsOneWidget);
    await tester.tap(find.text('恢复'));
    await tester.pumpAndSettle();
    expect(find.text('暂无隐藏作业'), findsOneWidget);
    expect(store.home.visibleAssignments.single.id, 'cx:work:1:2:hidden-1');
  });
  testWidgets('profile exposes appearance controls before learning settings', (
    tester,
  ) async {
    TestStorageSeeder.empty();
    tester.view.physicalSize = const Size(420, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final store = JournalTestHarness.createControllers(
      sessionStore: _MemorySessionStore(),
      notificationService: FakeNotificationService(),
      widgetSnapshotService: FakeWidgetSnapshotService(),
    );
    addTearDown(store.dispose);
    await tester.pumpWidget(
      JournalScope(
        data: store,
        child: MaterialApp(home: Scaffold(body: ProfileScreen())),
      ),
    );
    expect(
      tester.getTopLeft(find.text('外观与交互')).dy,
      lessThan(tester.getTopLeft(find.text('同步与提醒')).dy),
    );
    await tester.tap(find.text('深色'));
    await tester.pumpAndSettle();
    expect(store.display.display.themeMode, JournalThemeMode.dark);
    await tester.tap(find.text('交互音效'));
    await tester.pumpAndSettle();
    expect(store.display.display.soundEnabled, isFalse);
    expect(store.display.display.hapticsEnabled, isTrue);
    await tester.tap(find.text('显示与小组件'));
    await tester.pumpAndSettle();
    expect(find.text('紧凑密度'), findsOneWidget);
  });

  testWidgets('profile offers learning account synchronization', (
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
        child: MaterialApp(home: ProfileScreen()),
      ),
    );

    expect(find.text('同步学习通'), findsOneWidget);
  });

  testWidgets('profile uses Chaoxing student display name', (tester) async {
    TestStorageSeeder.autoSyncDisabled();
    final store = JournalTestHarness.createControllers(
      sessionStore: _MemorySessionStore(
        displayName: '李雷',
        avatarUrl: 'https://photo.chaoxing.com/p/998877_160',
      ),
      notificationService: FakeNotificationService(),
      widgetSnapshotService: FakeWidgetSnapshotService(),
    );
    addTearDown(store.dispose);
    await store.restoreSession();

    await tester.pumpWidget(
      JournalScope(
        data: store,
        child: MaterialApp(home: ProfileScreen()),
      ),
    );

    expect(find.text('李雷'), findsOneWidget);
    expect(find.text('小明同学'), findsNothing);
    final image = tester.widget<Image>(find.byType(Image));
    expect(
      (image.image as NetworkImage).url,
      'https://photo.chaoxing.com/p/998877_160?psize=160_160c&ext=png',
    );
  });

  testWidgets('profile avatar sends Chaoxing image headers', (tester) async {
    TestStorageSeeder.autoSyncDisabled();
    final store = JournalTestHarness.createControllers(
      sessionStore: _MemorySessionStore(
        displayName: '鏉庨浄',
        avatarUrl: 'https://p.cldisk.com/star3/160_160c/sample-avatar.png',
      ),
      notificationService: FakeNotificationService(),
      widgetSnapshotService: FakeWidgetSnapshotService(),
    );
    addTearDown(store.dispose);
    await store.restoreSession();

    await tester.pumpWidget(
      JournalScope(
        data: store,
        child: MaterialApp(home: ProfileScreen()),
      ),
    );

    final image = tester.widget<Image>(find.byType(Image));
    final provider = image.image as NetworkImage;
    expect(
      provider.url,
      'https://p.cldisk.com/star3/160_160c/sample-avatar.png',
    );
    expect(provider.headers?['Referer'], 'https://photo.chaoxing.com/');
    expect(provider.headers?['User-Agent'], contains('Mozilla/5.0'));
  });

  testWidgets('profile avatar normalizes old Chaoxing photo URLs', (
    tester,
  ) async {
    TestStorageSeeder.autoSyncDisabled();
    final store = JournalTestHarness.createControllers(
      sessionStore: _MemorySessionStore(
        displayName: '鏉庨浄',
        avatarUrl: 'http://photo.chaoxing.com/p/200002_120?flag=1',
      ),
      notificationService: FakeNotificationService(),
      widgetSnapshotService: FakeWidgetSnapshotService(),
    );
    addTearDown(store.dispose);
    await store.restoreSession();

    await tester.pumpWidget(
      JournalScope(
        data: store,
        child: MaterialApp(home: ProfileScreen()),
      ),
    );

    final image = tester.widget<Image>(find.byType(Image));
    final provider = image.image as NetworkImage;
    expect(
      provider.url,
      'https://photo.chaoxing.com/p/200002_120?flag=1&psize=160_160c&ext=png',
    );
    expect(provider.headers?['Referer'], 'https://photo.chaoxing.com/');
  });

  testWidgets('profile checks app update and offers apk download', (
    tester,
  ) async {
    TestStorageSeeder.empty();
    final downloadedApk = File(
      '${Directory.systemTemp.path}/study-assistant-v1.0.7.apk',
    );
    final updateService = _FakeUpdateService(
      update: const AppUpdateInfo(
        versionName: '1.0.7',
        releaseUrl:
            'https://github.com/arrry-07/chaoxing-journal/releases/tag/v1.0.7',
        apkName: 'study-assistant-v1.0.7.apk',
        apkDownloadUrl:
            'https://github.com/arrry-07/chaoxing-journal/releases/download/v1.0.7/study-assistant-v1.0.7.apk',
        releaseNotes: '修复问题',
      ),
      downloadedApk: downloadedApk,
    );
    final externalLinkService = _FakeExternalLinkService();
    final store = JournalTestHarness.createControllers(
      sessionStore: _MemorySessionStore(),
      notificationService: FakeNotificationService(),
      widgetSnapshotService: FakeWidgetSnapshotService(),
    );
    addTearDown(store.dispose);

    await tester.pumpWidget(
      JournalScope(
        data: store,
        child: MaterialApp(
          home: Scaffold(
            body: ProfileScreen(
              updateService: updateService,
              externalLinkService: externalLinkService,
            ),
          ),
        ),
      ),
    );

    await tester.ensureVisible(find.text('检查更新'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('检查更新'));
    await tester.pumpAndSettle();

    expect(find.textContaining('→ 1.0.7'), findsOneWidget);
    expect(find.text('下载并安装'), findsOneWidget);

    await tester.tap(find.text('下载并安装'));
    await tester.pumpAndSettle();

    expect(
      updateService.downloadedUpdate?.apkDownloadUrl,
      contains('github.com/arrry-07/chaoxing-journal/releases/download'),
    );
    expect(externalLinkService.openedUrls, isEmpty);
    expect(externalLinkService.installedApkPaths, [downloadedApk.path]);
  });

  testWidgets('profile shows download progress while updating', (tester) async {
    TestStorageSeeder.empty();
    final downloadedApk = File(
      '${Directory.systemTemp.path}/study-assistant-v1.0.11.apk',
    );
    final updateService = _SlowUpdateService(downloadedApk: downloadedApk);
    final externalLinkService = _FakeExternalLinkService();
    final store = JournalTestHarness.createControllers(
      sessionStore: _MemorySessionStore(),
      notificationService: FakeNotificationService(),
      widgetSnapshotService: FakeWidgetSnapshotService(),
    );
    addTearDown(store.dispose);

    await tester.pumpWidget(
      JournalScope(
        data: store,
        child: MaterialApp(
          home: Scaffold(
            body: ProfileScreen(
              updateService: updateService,
              externalLinkService: externalLinkService,
            ),
          ),
        ),
      ),
    );

    await tester.ensureVisible(find.text('检查更新'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('检查更新'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('下载并安装'));
    await tester.pump();
    updateService.emitProgress(5, 10);
    await tester.pump();

    expect(find.text('正在下载更新包'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    expect(find.textContaining('50%'), findsOneWidget);
    expect(find.text('后台下载'), findsOneWidget);

    updateService.completeDownload();
    await tester.pumpAndSettle();

    expect(externalLinkService.installedApkPaths, [downloadedApk.path]);
  });

  testWidgets(
    'source copies link while independent button opens it; about keeps credits accessible',
    (t) async {
      TestStorageSeeder.empty();
      final external = _FakeExternalLinkService();
      final store = JournalTestHarness.createControllers(
        sessionStore: _MemorySessionStore(),
        notificationService: FakeNotificationService(),
        widgetSnapshotService: FakeWidgetSnapshotService(),
      );
      addTearDown(store.dispose);
      final copied = <String>[];
      final feedbackCalls = <Map<Object?, Object?>>[];
      const soundChannel = MethodChannel('study_assistant/interaction_sound');
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied.add((call.arguments as Map)['text'] as String);
          }
          return null;
        },
      );
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(soundChannel, (
        call,
      ) async {
        if (call.method == 'feedback' && call.arguments is Map) {
          feedbackCalls.add(Map<Object?, Object?>.from(call.arguments as Map));
        }
        return null;
      });
      addTearDown(() {
        t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        );
        t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          soundChannel,
          null,
        );
      });
      await t.pumpWidget(
        JournalScope(
          data: store,
          child: MaterialApp(
            home: Scaffold(body: ProfileScreen(externalLinkService: external)),
          ),
        ),
      );
      await t.scrollUntilVisible(find.text('GitHub 项目'), 400);
      await t.pumpAndSettle();
      await t.tap(find.text('GitHub 项目'));
      await t.pumpAndSettle();
      expect(external.openedUrls, [
        'https://github.com/arrry-07/chaoxing-journal',
      ]);
      expect(copied, isEmpty);
      feedbackCalls.clear();
      await t.tap(find.byKey(const ValueKey('profile-github-copy')));
      await t.pumpAndSettle();
      expect(copied, ['https://github.com/arrry-07/chaoxing-journal']);
      expect(feedbackCalls, isNotEmpty);
      expect(feedbackCalls.last['kind'], 'tap');
      expect(find.text('链接已复制'), findsOneWidget);
      expect(external.openedUrls.length, 1);

      // When opening external link fails, snackbar offers fallback '复制链接' action.
      external.openUrlResult = false;
      await t.tap(find.text('GitHub 项目'));
      await t.pumpAndSettle();
      expect(find.text('无法打开 GitHub 链接，请检查浏览器或网络'), findsOneWidget);
      expect(find.text('复制链接'), findsOneWidget);
      await t.tap(find.text('复制链接'));
      await t.pumpAndSettle();
      expect(copied, [
        'https://github.com/arrry-07/chaoxing-journal',
        'https://github.com/arrry-07/chaoxing-journal',
      ]);
      expect(find.text('链接已复制'), findsOneWidget);

      await t.ensureVisible(find.text('关于我们'));
      await t.tap(find.text('关于我们'));
      await t.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('profile-about-dialog')),
        findsOneWidget,
      );
      expect(find.text('查看许可'), findsNothing);
      expect(find.textContaining('基于 HY'), findsNothing);
      expect(find.textContaining('维护者 arrry-07'), findsOneWidget);
      await t.tap(find.text('知道了'));
      await t.pumpAndSettle();
    },
  );

  testWidgets('profile settings contain reminder and sync entries', (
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
        child: MaterialApp(home: Scaffold(body: ProfileScreen())),
      ),
    );

    expect(find.text('设置'), findsNothing);
    expect(find.text('其他入口'), findsOneWidget);
    expect(find.text('提醒与通知'), findsOneWidget);
    expect(find.text('同步学习通'), findsOneWidget);
    for (final label in ['外观与交互', '显示与小组件', '个人待办与考试', '学习记录']) {
      await tester.scrollUntilVisible(find.text(label), 180);
      expect(find.text(label), findsOneWidget);
    }
    expect(find.text('帮助与反馈'), findsOneWidget);
    expect(find.text('关于我们'), findsOneWidget);
  });

  testWidgets('compact course entry updates count and opens all courses', (
    tester,
  ) async {
    TestStorageSeeder.autoSyncDisabled();
    final store = JournalTestHarness.createControllers(
      sessionStore: _MemorySessionStore(),
      notificationService: FakeNotificationService(),
      widgetSnapshotService: FakeWidgetSnapshotService(),
    );
    addTearDown(store.dispose);
    await store.restoreSession();
    final router = GoRouter(
      initialLocation: '/profile',
      routes: [
        GoRoute(
          path: '/profile',
          builder: (_, __) => Scaffold(body: ProfileScreen()),
        ),
        GoRoute(path: '/courses', builder: (_, __) => CourseListScreen()),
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

    for (final count in [0, 1, 5, 40]) {
      await (store.accountSessionRepository as LocalAssignmentRepository)
          .saveCourses([
            for (var index = 1; index <= count; index += 1)
              CourseRef(
                courseId: '$index',
                clazzId: '${index}0',
                name: '课程 $index',
              ),
          ], account: 'student');
      await store.restoreSession();
      await tester.pumpAndSettle();
      expect(
        find.text(count == 0 ? '暂无课程，前往查看与同步' : '已同步 $count 门课程'),
        findsOneWidget,
      );
      expect(find.byType(CourseMark), findsNothing);
      expect(find.text('查看全部课程'), findsNothing);
    }

    // Tap the row's padding, rather than just its title or arrow.
    final entry = find.widgetWithText(JournalGroupTile, '我的课程');
    await tester.tapAt(tester.getTopLeft(entry) + const Offset(8, 8));
    await tester.pumpAndSettle();
    expect(find.byType(CourseListScreen), findsOneWidget);
    await tester.scrollUntilVisible(find.text('课程 40'), 400);
    expect(find.text('课程 40'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byType(ProfileScreen), findsOneWidget);
    expect(find.text('已同步 40 门课程'), findsOneWidget);
  });

  for (final width in [320.0, 360.0]) {
    for (final scale in [1.0, 2.0]) {
      testWidgets('profile subtitles and routes fit $width at scale $scale', (
        tester,
      ) async {
        tester.view.physicalSize = Size(width, 740);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        TestStorageSeeder.empty();
        final store = JournalTestHarness.createControllers(
          sessionStore: _MemorySessionStore(),
          notificationService: FakeNotificationService(),
          widgetSnapshotService: FakeWidgetSnapshotService(),
        );
        addTearDown(store.dispose);
        const entries = {
          '同步学习通': ('更新课业与调整白天后台检查', '/sync'),
          '提醒与通知': ('权限状态、提前提醒时间与每日摘要', '/reminders'),
          '帮助与反馈': ('查看使用说明，反馈问题与建议', '/help'),
          '开源许可': ('查看应用使用的开源组件及许可证', null),
        };
        final router = GoRouter(
          initialLocation: '/profile',
          routes: [
            GoRoute(
              path: '/profile',
              builder: (_, __) => Scaffold(body: ProfileScreen()),
            ),
            for (final path in ['/sync', '/reminders', '/help'])
              GoRoute(
                path: path,
                builder: (_, __) =>
                    Scaffold(appBar: AppBar(title: Text('目标 $path'))),
              ),
            GoRoute(
              path: '/open-source',
              builder: (_, __) => const OpenSourceScreen(),
            ),
          ],
        );
        addTearDown(router.dispose);
        await tester.pumpWidget(
          JournalScope(
            data: store,
            child: MaterialApp.router(
              theme: StudyAssistantTheme.light,
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(textScaler: TextScaler.linear(scale)),
                child: child!,
              ),
              routerConfig: router,
            ),
          ),
        );
        for (final entry in entries.entries) {
          final row = find.widgetWithText(JournalGroupTile, entry.key);
          await tester.scrollUntilVisible(row, 180);
          await tester.ensureVisible(row);
          await tester.pumpAndSettle();
          final tile = tester.widget<JournalGroupTile>(row);
          expect(tile.subtitle, entry.value.$1);
          final subtitleText = tester.widget<Text>(
            find.descendant(of: row, matching: find.text(entry.value.$1)),
          );
          expect(subtitleText.style?.color, Journal.muted);
          final titleText = tester.widget<Text>(
            find.descendant(of: row, matching: find.text(entry.key)),
          );
          expect(titleText.style, Journal.entryTitle);
          expect(tester.takeException(), isNull);
          await tester.tap(row);
          await tester.pumpAndSettle();
          if (entry.value.$2 case final path?) {
            expect(find.text('目标 $path'), findsOneWidget);
            await tester.pageBack();
          } else {
            expect(find.byType(OpenSourceScreen), findsOneWidget);
            await tester.tap(find.byTooltip('返回'));
          }
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
        }
      });
    }
  }

  testWidgets('profile settings are grouped by user task', (tester) async {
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
        child: MaterialApp(home: Scaffold(body: ProfileScreen())),
      ),
    );

    for (final title in ['外观与交互', '同步与提醒', '记录与备份', '关于与更新']) {
      await tester.scrollUntilVisible(find.text(title).hitTestable(), 180);
      expect(find.text(title), findsOneWidget);
    }
  });

  testWidgets('profile masks 11-digit mobile accounts while keeping others', (
    tester,
  ) async {
    TestStorageSeeder.autoSyncDisabled();
    final phoneStore = JournalTestHarness.createControllers(
      sessionStore: _MemorySessionStore(
        account: '13974737522',
        displayName: '测试用户',
      ),
      notificationService: FakeNotificationService(),
      widgetSnapshotService: FakeWidgetSnapshotService(),
    );
    addTearDown(phoneStore.dispose);
    await phoneStore.restoreSession();

    await tester.pumpWidget(
      JournalScope(
        data: phoneStore,
        child: MaterialApp(home: ProfileScreen()),
      ),
    );
    expect(find.text('139****7522'), findsOneWidget);
    expect(find.text('13974737522'), findsNothing);

    final plainStore = JournalTestHarness.createControllers(
      sessionStore: _MemorySessionStore(
        account: 'student',
        displayName: '测试用户',
      ),
      notificationService: FakeNotificationService(),
      widgetSnapshotService: FakeWidgetSnapshotService(),
    );
    addTearDown(plainStore.dispose);
    await plainStore.restoreSession();

    await tester.pumpWidget(
      JournalScope(
        data: plainStore,
        child: MaterialApp(home: ProfileScreen()),
      ),
    );
    expect(find.text('student'), findsOneWidget);
  });

  testWidgets('theme swatch selects light mode and adapts to large text', (
    tester,
  ) async {
    TestStorageSeeder.empty();
    tester.view.physicalSize = const Size(360, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final store = JournalTestHarness.createControllers(
      sessionStore: _MemorySessionStore(),
      notificationService: FakeNotificationService(),
      widgetSnapshotService: FakeWidgetSnapshotService(),
    );
    addTearDown(store.dispose);

    await tester.pumpWidget(
      JournalScope(
        data: store,
        child: MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(textScaler: TextScaler.linear(2.0)),
            child: Scaffold(body: ProfileScreen()),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    await tester.scrollUntilVisible(find.text('浅色'), 180);
    await tester.ensureVisible(find.text('浅色'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('浅色'));
    await tester.pumpAndSettle();
    expect(store.display.display.themeMode, JournalThemeMode.light);
    expect(tester.takeException(), isNull);
  });
}

class _FakeUpdateService extends AppUpdateService {
  _FakeUpdateService({this.update, this.downloadedApk});

  final AppUpdateInfo? update;
  final File? downloadedApk;
  AppUpdateInfo? downloadedUpdate;

  @override
  Future<UpdateCheckResult> checkConfigured({
    required int currentVersionCode,
    CancelToken? cancelToken,
  }) async => UpdateCheckResult(
    update == null ? UpdateCheckStatus.upToDate : UpdateCheckStatus.available,
    update: update,
  );

  @override
  Future<File> downloadApk(
    AppUpdateInfo update, {
    String? targetDirectory,
    CancelToken? cancelToken,
    void Function(int receivedBytes, int totalBytes)? onProgress,
  }) async {
    downloadedUpdate = update;
    final file =
        downloadedApk ?? File('${Directory.systemTemp.path}/${update.apkName}');
    onProgress?.call(4, 10);
    onProgress?.call(10, 10);
    return file;
  }
}

class _SlowUpdateService extends AppUpdateService {
  _SlowUpdateService({required this.downloadedApk});

  final File downloadedApk;
  void Function(int receivedBytes, int totalBytes)? progressCallback;
  Completer<File>? downloadCompleter;

  @override
  Future<UpdateCheckResult> checkConfigured({
    required int currentVersionCode,
    CancelToken? cancelToken,
  }) async {
    return const UpdateCheckResult(
      UpdateCheckStatus.available,
      update: AppUpdateInfo(
        versionName: '1.0.11',
        releaseUrl:
            'https://github.com/arrry-07/chaoxing-journal/releases/tag/v1.0.11',
        apkName: 'study-assistant-v1.0.11.apk',
        apkDownloadUrl:
            'https://github.com/arrry-07/chaoxing-journal/releases/download/v1.0.11/study-assistant-v1.0.11.apk',
        releaseNotes: '',
      ),
    );
  }

  @override
  Future<File> downloadApk(
    AppUpdateInfo update, {
    String? targetDirectory,
    CancelToken? cancelToken,
    void Function(int receivedBytes, int totalBytes)? onProgress,
  }) {
    progressCallback = onProgress;
    downloadCompleter = Completer<File>();
    return downloadCompleter!.future;
  }

  void emitProgress(int receivedBytes, int totalBytes) {
    progressCallback?.call(receivedBytes, totalBytes);
  }

  void completeDownload() {
    downloadCompleter?.complete(downloadedApk);
  }
}

class _FakeExternalLinkService extends ExternalLinkService {
  final openedUrls = <String>[];
  final installedApkPaths = <String>[];
  bool openUrlResult = true;

  @override
  Future<Map<String, dynamic>> inspectApk(String filePath) async => {
    'compatible': true,
  };
  @override
  Future<bool> openUrl(String url) async {
    openedUrls.add(url);
    return openUrlResult;
  }

  @override
  Future<bool> installApk(String filePath) async {
    installedApkPaths.add(filePath);
    return true;
  }
}

class _MemorySessionStore extends SecureSessionStore {
  _MemorySessionStore({
    this.account = 'student',
    this.displayName,
    this.avatarUrl,
  });

  final String account;
  final String? displayName;
  final String? avatarUrl;

  @override
  Future<String?> readChaoxingAccount() async => account;

  @override
  Future<String?> readChaoxingDisplayName() async => displayName;

  @override
  Future<String?> readChaoxingAvatarUrl() async => avatarUrl;
}

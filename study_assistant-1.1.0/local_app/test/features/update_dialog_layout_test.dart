import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_assistant_mobile/src/app/app_shell.dart';
import 'package:study_assistant_mobile/src/app/journal.dart';
import 'package:study_assistant_mobile/src/features/widgets/update_dialog.dart';
import 'package:study_assistant_mobile/src/features/widgets/readable_update_notes.dart';
import 'package:study_assistant_mobile/src/features/widgets/update_scope.dart';
import '../support/test_assembler.dart';

const candidate = AppUpdateInfo(
  versionName: '1.6.7',
  versionCode: 52,
  releaseUrl: 'https://example.org/release',
  apkName: 'sample.apk',
  apkDownloadUrl: 'https://example.org/sample.apk',
  apkSize: 57297264,
  releaseNotes: '首页筛选会记住上次选择，切换页面后无需重新设置。\n更新提示和下载操作布局更清晰。\n保留既有课程、作业与提醒功能。',
);

void main() {
  const historicalNotes = '''
## 本版更新
- **首页顺序**现在会记住。
  * 用 [显示设置](https://example.org/settings) 调整。
### 重要迁移说明
升级前请备份。核对 SHA-256 后直接覆盖安装，保留本机记录。
- PR #75
- SHA-256：`0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef`
- 校验链接：[SHA256SUMS.txt](https://example.org/sums)
''';

  test('release notes preserve prose and filter standalone metadata', () {
    expect(parseReadableUpdateNotes(historicalNotes), [
      (kind: UpdateNoteKind.heading, text: '本版更新', nested: false),
      (kind: UpdateNoteKind.bullet, text: '首页顺序现在会记住。', nested: false),
      (kind: UpdateNoteKind.bullet, text: '用 显示设置 调整。', nested: true),
      (kind: UpdateNoteKind.heading, text: '重要迁移说明', nested: false),
      (
        kind: UpdateNoteKind.paragraph,
        text: '升级前请备份。核对 SHA-256 后直接覆盖安装，保留本机记录。',
        nested: false,
      ),
    ]);
    expect(
      parseReadableUpdateNotes(
        '记住首页顺序。\r\n\r\n直接覆盖安装。',
      ).map((note) => note.text),
      ['记住首页顺序。', '直接覆盖安装。'],
    );
  });

  testWidgets('historical notes render as readable headings and bullets', (
    t,
  ) async {
    final task = createLocalAppUpdateController()
      ..phase = UpdatePhase.available
      ..result = const UpdateCheckResult(
        UpdateCheckStatus.available,
        update: AppUpdateInfo(
          versionName: '1.94.0',
          releaseUrl: 'https://example.org/release',
          apkName: 'sample.apk',
          apkDownloadUrl: 'https://example.org/sample.apk',
          releaseNotes: historicalNotes,
        ),
      );
    addTearDown(task.dispose);
    for (final theme in [StudyAssistantTheme.light, StudyAssistantTheme.dark]) {
      await t.pumpWidget(
        MaterialApp(
          theme: theme,
          home: Scaffold(body: UpdateDialog(controller: task)),
        ),
      );
      expect(find.text('本版更新'), findsOneWidget);
      expect(find.text('首页顺序现在会记住。'), findsOneWidget);
      expect(find.text('重要迁移说明'), findsOneWidget);
      expect(find.textContaining('保留本机记录'), findsOneWidget);
      expect(
        find.textContaining(RegExp(r'##|\*\*|`|PR #75|SHA256SUMS')),
        findsNothing,
      );
      expect(t.takeException(), isNull);
    }
    await t.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'state actions remain reachable and aligned at narrow widths and large text',
    (t) async {
      await (FontLoader(
        Journal.bodyFamily,
      )..addFont(rootBundle.load('assets/type/LXGWWenKaiScreen.ttf'))).load();
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetDevicePixelRatio);
      addTearDown(t.view.resetPhysicalSize);
      final output = Directory('../../artifacts/2026-11-10/home-update-ui');
      if (const bool.fromEnvironment('CAPTURE_UI')) {
        await t.runAsync(() => output.create(recursive: true));
      }
      for (final width in [320.0, 360.0, 393.0]) {
        for (final scale in [1.0, 2.0]) {
          for (final phase in [
            UpdatePhase.available,
            UpdatePhase.downloading,
            UpdatePhase.verifying,
            UpdatePhase.ready,
            UpdatePhase.failed,
            UpdatePhase.cancelled,
            UpdatePhase.installing,
          ]) {
            final task = createLocalAppUpdateController()
              ..result = const UpdateCheckResult(
                UpdateCheckStatus.available,
                update: candidate,
              )
              ..phase = phase
              ..message = switch (phase) {
                UpdatePhase.downloading => '正在下载安装包…',
                UpdatePhase.failed => '网络连接中断，请检查网络后重试',
                UpdatePhase.ready => '安装包已校验完成，可继续安装。',
                UpdatePhase.cancelled => '已取消下载，可重新开始',
                _ => '下载完成后由 Android 确认安装',
              }
              ..receivedBytes = 26000000
              ..totalBytes = 57297264
              ..bytesPerSecond = 1400000;
            if (phase == UpdatePhase.ready) {
              task.downloadedPath = '/test-only/sample.apk';
            }
            final boundary = GlobalKey();
            t.view.physicalSize = Size(width, 760);
            await t.pumpWidget(
              RepaintBoundary(
                key: boundary,
                child: MaterialApp(
                  debugShowCheckedModeBanner: false,
                  theme: StudyAssistantTheme.light,
                  builder: (context, child) => MediaQuery(
                    data: MediaQuery.of(
                      context,
                    ).copyWith(textScaler: TextScaler.linear(scale)),
                    child: child!,
                  ),
                  home: Scaffold(body: UpdateDialog(controller: task)),
                ),
              ),
            );
            await t.pump(const Duration(milliseconds: 100));
            expect(t.takeException(), isNull, reason: '$width/$scale/$phase');
            final primary = switch (phase) {
              UpdatePhase.available => '下载并安装',
              UpdatePhase.downloading => '后台下载',
              UpdatePhase.verifying => '收起，继续使用',
              UpdatePhase.ready => '安装更新',
              UpdatePhase.failed || UpdatePhase.cancelled => '重新下载',
              _ => null,
            };
            if (primary != null) {
              final button = find.widgetWithText(FilledButton, primary);
              await t.ensureVisible(button);
              await t.pump();
              final rect = t.getRect(button);
              expect(rect.height, greaterThanOrEqualTo(48));
              expect(rect.width, closeTo(width - 88, 1));
              expect(rect.left, greaterThanOrEqualTo(20));
              expect(rect.right, lessThanOrEqualTo(width - 20));
            }
            if (phase == UpdatePhase.downloading) {
              expect(find.text('取消下载'), findsOneWidget);
            }
            if (phase == UpdatePhase.verifying) {
              expect(find.text('取消下载'), findsNothing);
            }
            if (const bool.fromEnvironment('CAPTURE_UI')) {
              if (width == 393 &&
                  scale == 1 &&
                  [
                    UpdatePhase.available,
                    UpdatePhase.downloading,
                    UpdatePhase.failed,
                    UpdatePhase.ready,
                  ].contains(phase)) {
                await t.runAsync(() async {
                  final image =
                      await (boundary.currentContext!.findRenderObject()
                              as RenderRepaintBoundary)
                          .toImage();
                  final data = await image.toByteData(
                    format: ui.ImageByteFormat.png,
                  );
                  await File(
                    '${output.path}/${phase.name}.png',
                  ).writeAsBytes(data!.buffer.asUint8List());
                  image.dispose();
                });
              }
            }
            await t.pumpWidget(const SizedBox.shrink());
            task.dispose();
          }
        }
      }
    },
  );

  testWidgets('unknown package size and progress remain clear', (t) async {
    final task = createLocalAppUpdateController()
      ..phase = UpdatePhase.downloading
      ..result = const UpdateCheckResult(
        UpdateCheckStatus.available,
        update: AppUpdateInfo(
          versionName: '1.7.52',
          releaseUrl: '',
          apkName: 'x.apk',
          apkDownloadUrl: 'https://example.org/x.apk',
          releaseNotes: '',
        ),
      )
      ..totalBytes = -1;
    addTearDown(task.dispose);
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(body: UpdateDialog(controller: task)),
      ),
    );
    await t.pump();
    expect(find.textContaining('安装包大小'), findsNothing);
    expect(
      t
          .widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator))
          .value,
      isNull,
    );
    expect(find.text('后台下载'), findsOneWidget);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('short landscape with long content keeps actions accessible', (
    t,
  ) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(360, 420);
    addTearDown(t.view.resetDevicePixelRatio);
    addTearDown(t.view.resetPhysicalSize);
    final task = createLocalAppUpdateController()
      ..phase = UpdatePhase.available
      ..result = UpdateCheckResult(
        UpdateCheckStatus.available,
        update: AppUpdateInfo(
          versionName: '2026.11.10-preview.1234567890',
          releaseUrl: '',
          apkName: 'x.apk',
          apkDownloadUrl: 'https://example.org/x.apk',
          releaseNotes: '很长的更新内容，需要滚动查看。' * 100,
        ),
      );
    addTearDown(task.dispose);
    await t.pumpWidget(
      MaterialApp(
        theme: StudyAssistantTheme.light,
        builder: (c, child) => MediaQuery(
          data: MediaQuery.of(
            c,
          ).copyWith(textScaler: const TextScaler.linear(2)),
          child: child!,
        ),
        home: Scaffold(body: UpdateDialog(controller: task)),
      ),
    );
    await t.pump();
    expect(t.takeException(), isNull);
    await t.ensureVisible(find.text('下载并安装'));
    await t.pump();
    expect(find.text('下载并安装').hitTestable(), findsOneWidget);
    await t.ensureVisible(find.text('忽略此版本'));
    await t.pump();
    expect(find.text('忽略此版本').hitTestable(), findsOneWidget);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'unknown-length progress and banner use a readable separate action row',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(320, 640);
      addTearDown(t.view.resetDevicePixelRatio);
      addTearDown(t.view.resetPhysicalSize);
      final task = createLocalAppUpdateController()
        ..phase = UpdatePhase.downloading
        ..result = const UpdateCheckResult(
          UpdateCheckStatus.available,
          update: candidate,
        )
        ..message = '正在下载安装包，请稍候…'
        ..totalBytes = -1;
      addTearDown(task.dispose);
      await t.pumpWidget(
        MaterialApp(
          theme: StudyAssistantTheme.light,
          builder: (c, child) => MediaQuery(
            data: MediaQuery.of(
              c,
            ).copyWith(textScaler: const TextScaler.linear(2)),
            child: child!,
          ),
          home: Scaffold(
            body: Column(children: [UpdateDownloadBanner(controller: task)]),
          ),
        ),
      );
      await t.pump();
      expect(t.takeException(), isNull);
      expect(find.text('查看进度'), findsOneWidget);
      expect(
        t.getRect(find.text('查看进度')).top,
        greaterThan(t.getRect(find.text(task.message)).bottom),
      );
      expect(
        t
            .widget<LinearProgressIndicator>(
              find.byType(LinearProgressIndicator),
            )
            .value,
        isNull,
      );
      await t.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'release notes matrix covers light/dark, long/empty notes, downloading, failed, and large text (FB-019)',
    (t) async {
      await (FontLoader(
        Journal.bodyFamily,
      )..addFont(rootBundle.load('assets/type/LXGWWenKaiScreen.ttf'))).load();
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetDevicePixelRatio);
      addTearDown(t.view.resetPhysicalSize);

      const longNotes = '''
## 本次更新重点
- 首页课业卡片展示更清晰，优先突出待办截止时间与课程分组。
- 更新弹窗将更新说明提升为主体内容，长文本可直接滚动查看并带清晰滚动条。
- 课业筛选与置顶排序在刷新后完整保留，不再重置。
### 稳定性与细节优化
- 修复跨午夜与多时区环境下的测试与提醒窗口边界。
- 优化多账号异常切号恢复提示与本地存储校验稳定性。
- 优化深色主题下的层级对比度与按钮触控反馈。
- 支持下载选项默认折叠，减少弹窗首屏干扰信息。
''';
      const captureDirPath = String.fromEnvironment('FB019_CAPTURE_DIR');
      final captureDir = captureDirPath.isEmpty
          ? null
          : Directory(captureDirPath);
      if (captureDir != null) {
        await t.runAsync(() => captureDir.create(recursive: true));
      }

      final scenarios = [
        (
          name: 'available-long-1x',
          phase: UpdatePhase.available,
          notes: longNotes,
          message: '下载完成后由 Android 确认安装',
          scale: 1.0,
          size: const Size(393, 852),
          verificationFailed: false,
        ),
        (
          name: 'available-long-2x',
          phase: UpdatePhase.available,
          notes: longNotes,
          message: '下载完成后由 Android 确认安装',
          scale: 2.0,
          size: const Size(360, 760),
          verificationFailed: false,
        ),
        (
          name: 'available-empty-1x',
          phase: UpdatePhase.available,
          notes: '',
          message: '下载完成后由 Android 确认安装',
          scale: 1.0,
          size: const Size(393, 852),
          verificationFailed: false,
        ),
        (
          name: 'downloading-1x',
          phase: UpdatePhase.downloading,
          notes: longNotes,
          message: '正在下载安装包…',
          scale: 1.0,
          size: const Size(393, 852),
          verificationFailed: false,
        ),
        (
          name: 'failed-verify-1x',
          phase: UpdatePhase.failed,
          notes: longNotes,
          message: '安装包完整性校验失败，请重新下载',
          scale: 1.0,
          size: const Size(393, 852),
          verificationFailed: true,
        ),
      ];

      for (final (themeName, theme) in [
        ('light', StudyAssistantTheme.light),
        ('dark', StudyAssistantTheme.dark),
      ]) {
        for (final s in scenarios) {
          final task = createLocalAppUpdateController()
            ..result = UpdateCheckResult(
              UpdateCheckStatus.available,
              update: AppUpdateInfo(
                versionName: '2.7.1',
                versionCode: 179,
                releaseUrl: 'https://example.org/release',
                apkName: 'chaoxing-journal-2.7.1.apk',
                apkDownloadUrl: 'https://example.org/app.apk',
                apkSize: 57297264,
                releaseNotes: s.notes,
              ),
            )
            ..phase = s.phase
            ..message = s.message
            ..verificationFailed = s.verificationFailed
            ..receivedBytes = 28648632
            ..totalBytes = 57297264
            ..bytesPerSecond = 2100000;

          final boundary = GlobalKey();
          t.view.physicalSize = s.size;
          await t.pumpWidget(
            RepaintBoundary(
              key: boundary,
              child: MaterialApp(
                debugShowCheckedModeBanner: false,
                theme: theme,
                builder: (context, child) => MediaQuery(
                  data: MediaQuery.of(
                    context,
                  ).copyWith(textScaler: TextScaler.linear(s.scale)),
                  child: child!,
                ),
                home: Scaffold(body: UpdateDialog(controller: task)),
              ),
            ),
          );
          await t.pump();
          await t.pump(
            s.phase == UpdatePhase.downloading
                ? const Duration(milliseconds: 100)
                : const Duration(milliseconds: 400),
          );
          expect(
            t.takeException(),
            isNull,
            reason: '$themeName/${s.name} threw layout exception',
          );

          if (s.phase == UpdatePhase.available && s.notes.isEmpty) {
            expect(find.text('更新内容'), findsNothing);
          } else if (s.phase == UpdatePhase.available) {
            expect(find.text('更新内容'), findsOneWidget);
            expect(find.text('本次更新重点'), findsOneWidget);
            final scrollbarFinder = find.byType(Scrollbar);
            expect(scrollbarFinder, findsOneWidget);
            expect(
              t.widget<Scrollbar>(scrollbarFinder).thumbVisibility,
              isTrue,
            );
            final notesHeadingTop = t.getRect(find.text('更新内容')).top;
            final messageTop = t.getRect(find.text(s.message)).top;
            final primaryTop = t
                .getRect(find.widgetWithText(FilledButton, '下载并安装'))
                .top;
            expect(notesHeadingTop, lessThan(messageTop));
            expect(messageTop, lessThan(primaryTop));
            final notesScrollable = find.descendant(
              of: scrollbarFinder,
              matching: find.byType(Scrollable),
            );
            final state = t.state<ScrollableState>(notesScrollable);
            expect(state.position.maxScrollExtent, greaterThan(0));
          } else if (s.phase == UpdatePhase.downloading) {
            expect(find.text('后台下载'), findsOneWidget);
            expect(find.text('取消下载'), findsOneWidget);
            expect(find.byType(LinearProgressIndicator), findsOneWidget);
          } else if (s.phase == UpdatePhase.failed) {
            expect(find.text('安装包校验失败'), findsOneWidget);
            expect(find.text('重新下载'), findsOneWidget);
          }

          if (captureDir != null) {
            await t.runAsync(() async {
              final image =
                  await (boundary.currentContext!.findRenderObject()
                          as RenderRepaintBoundary)
                      .toImage(pixelRatio: 1);
              final data = await image.toByteData(
                format: ui.ImageByteFormat.png,
              );
              await File(
                '${captureDir.path}/${themeName}_${s.name}.png',
              ).writeAsBytes(data!.buffer.asUint8List());
              image.dispose();
            });
          }

          final primaryLabel = switch (s.phase) {
            UpdatePhase.available => '下载并安装',
            UpdatePhase.downloading => '后台下载',
            UpdatePhase.failed => '重新下载',
            _ => '关闭',
          };
          final primaryButton = find.widgetWithText(FilledButton, primaryLabel);
          await t.ensureVisible(primaryButton);
          await t.pump();
          expect(primaryButton.hitTestable(), findsOneWidget);

          if (captureDir != null && s.scale > 1.0) {
            await t.runAsync(() async {
              final image =
                  await (boundary.currentContext!.findRenderObject()
                          as RenderRepaintBoundary)
                      .toImage(pixelRatio: 1);
              final data = await image.toByteData(
                format: ui.ImageByteFormat.png,
              );
              await File(
                '${captureDir.path}/${themeName}_${s.name}_scrolled.png',
              ).writeAsBytes(data!.buffer.asUint8List());
              image.dispose();
            });
          }

          await t.pumpWidget(const SizedBox.shrink());
          task.dispose();
        }
      }
    },
  );
}

import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_assistant_mobile/src/app/app_version.dart';
import 'package:study_assistant_mobile/src/app/app_shell.dart';
import 'package:study_assistant_mobile/src/app/journal.dart';
import 'package:study_assistant_mobile/src/features/agreement_screen.dart';
import 'package:study_assistant_mobile/src/features/help_feedback_screen.dart';
import 'package:journal_core/journal_core.dart';
import 'package:study_assistant_mobile/src/services/app_log_recorder.dart';
import 'package:study_assistant_mobile/src/services/external_link_service.dart';
import 'package:study_assistant_mobile/src/services/feedback_submission_service.dart';

final _submit = find.byKey(const ValueKey('feedback-submit'));
final _preview = find.byKey(const ValueKey('feedback-preview'));
final _copyContent = find.byKey(const ValueKey('feedback-copy-content'));
final _copyAddress = find.byKey(const ValueKey('feedback-copy-email'));
final _copyReceipt = find.byKey(const ValueKey('feedback-copy-receipt'));

class _Submission extends FeedbackSubmissionService {
  _Submission({bool configured = true})
    : super(
        config: FeedbackEndpointConfig(
          baseUrl: 'https://fixture.supabase.co',
          publishableKey: configured ? 'sb_publishable_fixture' : '',
        ),
      );

  final calls = <FeedbackDraft>[];
  final tokens = <CancelToken>[];
  final responses = <Completer<FeedbackSubmissionResult>>[];

  @override
  Future<FeedbackSubmissionResult> submit(
    FeedbackDraft draft, {
    CancelToken? cancelToken,
  }) {
    calls.add(draft);
    tokens.add(cancelToken!);
    final response = Completer<FeedbackSubmissionResult>();
    responses.add(response);
    return response.future;
  }
}

class _Links extends ExternalLinkService {
  final mailBodies = <String>[];
  final urls = <String>[];

  @override
  Future<bool> composeFeedbackEmail(String subject, String body) async {
    mailBodies.add(body);
    return true;
  }

  @override
  Future<bool> openUrl(String url) async {
    urls.add(url);
    return true;
  }
}

final _fallbackChannels = find.text('备用反馈渠道（系统邮件 / GitHub）');

Future<void> _expandFallbackChannels(WidgetTester tester) async {
  if (find.text('尝试用系统邮件发送').evaluate().isEmpty) {
    await _tap(tester, _fallbackChannels);
  }
}

Future<void> _tap(
  WidgetTester tester,
  Finder target, {
  bool settle = true,
}) async {
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  if (settle) await tester.pumpAndSettle();
}

Future<void> _enter(WidgetTester tester, int index, String value) async {
  final field = find.byType(TextField).at(index);
  await tester.ensureVisible(field);
  await tester.enterText(field, value);
  await tester.pumpAndSettle();
}

List<String> _form(WidgetTester tester) => tester
    .widgetList<TextField>(find.byType(TextField))
    .map((field) => field.controller!.text)
    .toList();

String? _previewText(WidgetTester tester) => tester
    .widget<SelectableText>(
      find.descendant(of: _preview, matching: find.byType(SelectableText)),
    )
    .data;

void main() {
  late _Submission submission;
  late _Links links;
  late List<String> clipboard;

  setUp(() {
    submission = _Submission();
    links = _Links();
    clipboard = [];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        clipboard.add((call.arguments as Map)['text'] as String);
      }
      return null;
    });
    addTearDown(submission.dispose);
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
  });

  Future<void> mount(
    WidgetTester tester, {
    ThemeMode theme = ThemeMode.light,
    double scale = 1,
    Future<AppLogBundle> Function()? diagnosticsLoader,
    FeedbackSubmissionService? service,
  }) => tester.pumpWidget(
    MaterialApp(
      theme: ThemeData.light(),
      darkTheme: ThemeData.dark(),
      themeMode: theme,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
      home: FeedbackScreen(
        diagnosticsLoader: diagnosticsLoader,
        links: links,
        submissionService: service ?? submission,
        clock: () => DateTime.utc(2026, 11, 28),
        systemInfo: (platform: 'android', osVersion: 'Android 15'),
      ),
    ),
  );

  testWidgets('unconfigured package offers fallback without sending', (
    tester,
  ) async {
    final unconfigured = _Submission(configured: false);
    addTearDown(unconfigured.dispose);
    await mount(tester, service: unconfigured);
    await _enter(tester, 0, '合成反馈');
    final preview = _previewText(tester);

    await _tap(tester, _submit);
    expect(find.text('当前安装包未启用直发'), findsWidgets);
    expect(unconfigured.calls, isEmpty);
    expect(_previewText(tester), preview);
    await _tap(tester, _copyContent);
    expect(clipboard.single, preview);
  });

  testWidgets(
    'maintenance and offline retry preserve opted-out draft identity',
    (tester) async {
      final diagnostics = find.byKey(
        const ValueKey('feedback-include-diagnostics'),
      );
      await mount(tester);
      await _enter(tester, 0, '合成反馈');
      await _enter(tester, 1, '重试验证步骤');
      await _tap(tester, diagnostics);
      final preview = _previewText(tester);

      await _tap(tester, _submit, settle: false);
      final draft = submission.calls.single;
      for (final (result, title) in [
        (FeedbackSubmissionResult.connectionFailed, '网络连接失败'),
        (FeedbackSubmissionResult.maintenance, '反馈通道临时维护中'),
      ]) {
        submission.responses.last.complete(result);
        await tester.pumpAndSettle();
        expect(find.text(title), findsWidgets);
        expect(_form(tester), ['合成反馈', '重试验证步骤', '']);
        expect(tester.widget<SwitchListTile>(diagnostics).value, isFalse);
        expect(_previewText(tester), preview);
        expect(find.text('重试直发反馈'), findsOneWidget);
        await _tap(tester, _submit, settle: false);
        expect(submission.calls.last.submissionKey, draft.submissionKey);
        expect(submission.calls.last.reportId, draft.reportId);
      }
      submission.responses.last.complete(FeedbackSubmissionResult.received);
      await tester.pumpAndSettle();
      expect(find.text('反馈已入库'), findsWidgets);
      await _tap(tester, _copyReceipt);
      expect(clipboard.single, draft.reportId);
    },
  );

  testWidgets('diagnostics preview and all send channels respect opt-out', (
    tester,
  ) async {
    const diagnostic = '同步结构摘要\n{"syncPhase":"partial"}';
    const bundle = AppLogBundle(
      text: diagnostic,
      logCount: 2,
      byteLength: 1024,
    );
    const switchKey = ValueKey('feedback-include-diagnostics');
    final attachmentSwitch = find.byKey(switchKey);
    final expansion = find.text('查看本次将附带的诊断信息（约 2 条日志 · 1.0 KB）');
    final email = find.text('尝试用系统邮件发送');

    await mount(tester, diagnosticsLoader: () async => bundle);
    await _enter(tester, 0, '合成问题');
    expect(tester.widget<SwitchListTile>(attachmentSwitch).value, isTrue);
    expect(
      tester.widget<SwitchListTile>(attachmentSwitch).subtitle,
      isA<Text>().having(
        (text) => text.data,
        'diagnostics disclosure',
        contains('直发后维护者可在飞书群查看'),
      ),
    );
    expect(_previewText(tester), contains(diagnostic));
    await _tap(tester, expansion);
    expect(find.widgetWithText(SelectableText, diagnostic), findsOneWidget);
    await _tap(tester, _copyContent);
    expect(clipboard.last, contains(diagnostic));
    await _expandFallbackChannels(tester);
    await _tap(tester, email);
    expect(links.mailBodies.last, contains(diagnostic));

    await _tap(tester, attachmentSwitch);
    expect(expansion, findsNothing);
    expect(_previewText(tester), isNot(contains(diagnostic)));
    await _tap(tester, _copyContent);
    expect(clipboard.last, isNot(contains(diagnostic)));
    await _tap(tester, email);
    expect(links.mailBodies.last, isNot(contains(diagnostic)));
    await _tap(tester, _submit, settle: false);
    expect(
      submission.calls.single.toSupabaseJson(
        appVersion: AppVersion.name,
        buildCode: AppVersion.code,
      ),
      isNot(contains('diagnostics')),
    );
    submission.responses.single.complete(FeedbackSubmissionResult.rejected);
    await tester.pumpAndSettle();
    await _tap(tester, attachmentSwitch);
    await _tap(tester, _submit, settle: false);
    expect(
      submission.calls.last.toSupabaseJson(
        appVersion: AppVersion.name,
        buildCode: AppVersion.code,
      )['diagnostics'],
      diagnostic,
    );
    submission.responses.last.complete(FeedbackSubmissionResult.received);
    await tester.pumpAndSettle();
  });

  testWidgets(
    'preview, clipboard, email and retry keep one submission until success',
    (tester) async {
      await mount(tester);
      await _enter(tester, 0, ' 合成问题🙂 ');
      await _enter(tester, 1, '步骤一\n步骤二');
      await _enter(tester, 2, 'synthetic@example.invalid');
      final preview = _previewText(tester)!;
      expect(preview, contains('回执号：RPT-261128-'));
      expect(preview, contains('系统：android Android 15'));
      expect(preview, contains('联系方式：synthetic@example.invalid'));

      await _tap(tester, _copyContent);
      expect(clipboard.single, preview);
      await _expandFallbackChannels(tester);
      await _tap(tester, find.text('尝试用系统邮件发送'));
      expect(links.mailBodies.single, preview);
      expect(submission.calls, isEmpty);

      await _tap(tester, _submit, settle: false);
      await tester.tap(_submit);
      await tester.pump();
      expect(submission.calls, hasLength(1));
      expect(
        tester
            .widgetList<TextField>(find.byType(TextField))
            .every((field) => field.enabled == false),
        isTrue,
      );
      final first = submission.calls.single;
      expect(
        FeedbackReportFormatter.plainText(
          first,
          appVersionDisplay: AppVersion.display,
        ),
        preview,
      );
      submission.responses.single.complete(
        FeedbackSubmissionResult.unconfirmed,
      );
      await tester.pumpAndSettle();
      expect(_form(tester), [
        ' 合成问题🙂 ',
        '步骤一\n步骤二',
        'synthetic@example.invalid',
      ]);
      expect(find.textContaining('暂未确认是否收到'), findsWidgets);
      expect(_previewText(tester), preview);

      await _enter(tester, 0, '修改后的合成问题');
      expect(_previewText(tester), isNot(contains(first.reportId)));
      await _enter(tester, 0, ' 合成问题🙂 ');
      expect(_previewText(tester), preview);

      await _tap(tester, _copyContent);
      expect(clipboard.last, preview);
      await _tap(tester, _submit, settle: false);
      expect(submission.calls.last, same(first));
      submission.responses.last.complete(FeedbackSubmissionResult.received);
      await tester.pumpAndSettle();
      expect(_form(tester), ['', '', '']);
      expect(find.text('反馈已入库'), findsWidgets);
      await _tap(tester, _copyReceipt);
      expect(clipboard.last, first.reportId);
    },
  );

  testWidgets(
    'receipt conflict and actual edits require a new confirmed request',
    (tester) async {
      await mount(tester);
      await _enter(tester, 0, '合成草稿');
      await _tap(tester, _submit, settle: false);
      final first = submission.calls.single;
      submission.responses.single.complete(
        FeedbackSubmissionResult.reportIdConflict,
      );
      await tester.pumpAndSettle();
      expect(_form(tester).first, '合成草稿');
      expect(submission.calls, hasLength(1));
      final replacementPreview = _previewText(tester)!;
      expect(replacementPreview, isNot(contains(first.reportId)));
      await _tap(tester, _submit, settle: false);
      final replacement = submission.calls.last;
      expect(replacement.submissionKey, isNot(first.submissionKey));
      expect(replacementPreview, contains(replacement.reportId));
      submission.responses.last.complete(FeedbackSubmissionResult.rateLimited);
      await tester.pumpAndSettle();

      await _enter(tester, 0, '  合成草稿\n');
      expect(_previewText(tester), replacementPreview);
      await _enter(tester, 0, '');
      await _enter(tester, 0, '合成草稿');
      expect(_previewText(tester), replacementPreview);
      await _enter(tester, 1, '新增合成步骤');
      await _tap(tester, _submit, settle: false);
      expect(
        submission.calls.last.submissionKey,
        isNot(replacement.submissionKey),
      );
      submission.responses.last.complete(FeedbackSubmissionResult.rejected);
      await tester.pumpAndSettle();
      expect(_form(tester).take(2), ['合成草稿', '新增合成步骤']);
    },
  );

  testWidgets(
    'sensitive content never leaves through local or server-flagged exports',
    (tester) async {
      await mount(tester);
      await _enter(tester, 0, 'JSESSIONID=synthetic');
      await _tap(tester, _submit);
      await _tap(tester, _copyContent);
      await _expandFallbackChannels(tester);
      await _tap(tester, find.text('尝试用系统邮件发送'));
      expect(clipboard, isEmpty);
      expect(links.mailBodies, isEmpty);
      expect(submission.calls, isEmpty);
      expect(_form(tester).first, 'JSESSIONID=synthetic');

      await _enter(tester, 0, '本地允许的合成文字');
      await _tap(tester, _submit, settle: false);
      submission.responses.last.complete(
        FeedbackSubmissionResult.sensitiveContent,
      );
      await tester.pumpAndSettle();
      await _tap(tester, find.text('同步异常'));
      await _tap(tester, _copyContent);
      await _tap(tester, find.text('尝试用系统邮件发送'));
      expect(clipboard, isEmpty);
      expect(links.mailBodies, isEmpty);
      expect(_form(tester).first, '本地允许的合成文字');

      await _tap(tester, _copyAddress);
      await _tap(tester, find.text('打开 GitHub 反馈页面'));
      expect(clipboard.single, contains('@'));
      expect(links.urls.single, endsWith('/issues'));
      expect(Uri.parse(links.urls.single).hasQuery, isFalse);
    },
  );

  testWidgets(
    'leaving during a request cancels without applying the late response',
    (tester) async {
      await mount(tester);
      await _enter(tester, 0, '退出测试');
      await _tap(tester, _submit, settle: false);
      await tester.pumpWidget(const MaterialApp(home: SizedBox()));
      expect(submission.tokens.single.isCancelled, isTrue);
      submission.responses.single.complete(FeedbackSubmissionResult.received);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );

  for (final theme in [ThemeMode.light, ThemeMode.dark]) {
    testWidgets(
      'narrow double text scrolls with keyboard in the ${theme.name} theme',
      (tester) async {
        tester.view.physicalSize = const Size(320, 720);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetViewInsets);
        await mount(tester, theme: theme, scale: 2);
        await _enter(tester, 0, '字' * 2000);
        tester.view.viewInsets = const FakeViewPadding(bottom: 240);
        await tester.pumpAndSettle();
        await tester.ensureVisible(_preview);
        await tester.pumpAndSettle();
        expect(_previewText(tester), contains('字' * 2000));
        await tester.ensureVisible(_copyContent);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final kind in AgreementKind.values) {
    testWidgets(
      'help opens the ${kind.name} agreement and its feedback disclosure',
      (tester) async {
        await tester.pumpWidget(const MaterialApp(home: HelpFeedbackScreen()));
        final entry = find.text(kind.title);
        await tester.scrollUntilVisible(entry, 250);
        await tester.tap(entry);
        await tester.pumpAndSettle();
        final notice = find.byWidgetPredicate(
          (widget) =>
              widget is SelectableText &&
              (widget.data?.contains('Supabase') ?? false) &&
              (widget.data?.contains('维护者飞书群') ?? false) &&
              (widget.data?.contains('可选联系方式') ?? false) &&
              (widget.data?.contains('入库后') ?? false),
        );
        final list = find.byType(Scrollable).first;
        await tester.scrollUntilVisible(notice, 300, scrollable: list);
        expect(notice, findsOneWidget);
      },
    );
  }

  testWidgets(
    'feedback category label sits above standard-height ChoiceChips with inline per-field counters',
    (tester) async {
      tester.view.physicalSize = const Size(390, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      for (final (label, theme) in [
        ('light', StudyAssistantTheme.light),
        ('dark', StudyAssistantTheme.dark),
      ]) {
        final palette = theme.extension<JournalPalette>()!;
        await tester.pumpWidget(
          MaterialApp(
            theme: theme,
            themeAnimationDuration: Duration.zero,
            home: FeedbackScreen(
              links: links,
              submissionService: submission,
              clock: () => DateTime.utc(2026, 11, 28),
              systemInfo: (platform: 'android', osVersion: 'Android 15'),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final categoryLabelRect = tester.getRect(find.text('反馈类型'));
        final firstChip = find.byType(ChoiceChip).first;
        final firstChipRect = tester.getRect(firstChip);
        expect(
          categoryLabelRect.bottom,
          lessThanOrEqualTo(firstChipRect.top),
          reason: '$label label sits above ChoiceChips',
        );
        expect(
          firstChipRect.height,
          greaterThanOrEqualTo(44.0),
          reason: '$label ChoiceChip uses standard touch height',
        );

        final fields = tester
            .widgetList<TextField>(find.byType(TextField))
            .toList();
        expect(fields, hasLength(3), reason: label);
        for (final field in fields) {
          expect(field.decoration?.counter, isNotNull, reason: label);
          if (palette.isDark) {
            expect(field.decoration?.fillColor, isNotNull, reason: label);
            expect(
              field.decoration?.fillColor,
              isNot(palette.sheet),
              reason: label,
            );
          }
        }
        expect(find.text('0/2000'), findsNWidgets(2), reason: label);
        expect(find.text('0/120'), findsOneWidget, reason: label);
        expect(find.textContaining('问题 0/2000'), findsNothing, reason: label);
        expect(find.textContaining('步骤 0/2000'), findsNothing, reason: label);
        expect(find.textContaining('联系 0/120'), findsNothing, reason: label);
      }
    },
  );
}

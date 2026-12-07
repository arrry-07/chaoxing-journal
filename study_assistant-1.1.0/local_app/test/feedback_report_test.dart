import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:study_assistant_mobile/src/app/app_version.dart';
import 'package:journal_core/journal_core.dart';

FeedbackContent content({
  String problem = '合成问题',
  String steps = '',
  String contact = '',
  String diagnostics = '',
  String platform = 'android',
  String osVersion = 'Android 15',
}) => FeedbackContent(
  category: FeedbackCategory.sync,
  problem: problem,
  steps: steps,
  contact: contact,
  diagnostics: diagnostics,
  platform: platform,
  osVersion: osVersion,
);

void main() {
  test('feedback accepts the full shared probe and timing fixture', () {
    final diagnostic = jsonEncode(
      jsonDecode(
        File('test/fixtures/sync_diagnostics_w8.json').readAsStringSync(),
      ),
    );
    expect(content(diagnostics: diagnostic).diagnostics, diagnostic);
  });

  test(
    'optional diagnostics are normalized, validated, and included in both exports',
    () {
      final value = content(diagnostics: ' \r\n同步摘要\r\n报错记录 \t');
      expect(value.diagnostics, '同步摘要\n报错记录');
      expect(value, isNot(content()));
      final draft = FeedbackDraft.create(value);
      expect(
        draft.toSupabaseJson(
          appVersion: AppVersion.name,
          buildCode: AppVersion.code,
        )['diagnostics'],
        value.diagnostics,
      );
      expect(
        FeedbackReportFormatter.plainText(
          draft,
          appVersionDisplay: AppVersion.display,
        ),
        endsWith('脱敏诊断：\n同步摘要\n报错记录'),
      );
      for (final diagnostic in [
        'Cookie: session=fixture',
        'token="fixture"',
        '13812345678',
        'synthetic@example.invalid',
        '字' * 4001,
      ]) {
        expect(
          () => content(diagnostics: diagnostic),
          throwsA(isA<FeedbackValidationException>()),
        );
      }
    },
  );

  test('normalization, equality and code point counts use the same text', () {
    final a = content(problem: '\t 问题🙂\r\n下一行\t内容  \r');
    final b = content(problem: '问题🙂\n下一行\t内容');
    expect(a, b);
    expect(a.hashCode, b.hashCode);
    expect(a.problem, '问题🙂\n下一行\t内容');
    expect(FeedbackContent.codePointCount('   🙂e\u0301 \r'), 3);
    expect(content(problem: '🙂' * 2000).problem.runes.length, 2000);
    expect(content(problem: '字' * 2000).problem.runes.length, 2000);
    expect(
      () => content(problem: '🙂' * 2001),
      throwsA(isA<FeedbackValidationException>()),
    );
    expect(
      () => content(problem: '\t\r\n '),
      throwsA(isA<FeedbackValidationException>()),
    );
    expect(
      () => content(steps: '字' * 2001),
      throwsA(isA<FeedbackValidationException>()),
    );
    expect(
      () => content(contact: '字' * 121),
      throwsA(isA<FeedbackValidationException>()),
    );
  });

  test('sensitive text matches the database cross-client fixtures', () {
    final cases =
        jsonDecode(
              File('test/fixtures/feedback_text_cases.json').readAsStringSync(),
            )
            as List<dynamic>;
    for (final row in cases.cast<List<dynamic>>()) {
      final [name as String, text as String, blocked as bool] = row;
      for (final create in <FeedbackContent Function()>[
        () => content(problem: text),
        () => content(steps: text),
        () => content(contact: text),
      ]) {
        if (blocked) {
          expect(
            create,
            throwsA(isA<FeedbackValidationException>()),
            reason: name,
          );
        } else {
          expect(create, returnsNormally, reason: name);
        }
      }
    }
  });

  test('feedback redactor shares recovery-code boundaries with PostgreSQL', () {
    final cases =
        jsonDecode(
              File('test/fixtures/recovery_code_cases.json').readAsStringSync(),
            )
            as List<dynamic>;
    for (final row in cases.cast<List<dynamic>>()) {
      final [name as String, text as String, _, blocked as bool] = row;
      expect(PrivacyRedactor.hasSensitiveText(text), blocked, reason: name);
    }
  });

  test('OS metadata has a fixed platform enum and bounded single line', () {
    final normalized = content(
      platform: 'unknown-device',
      osVersion: ' \tAndroid\r\n 15\u0001 ${'🙂' * 200}',
    );
    expect(normalized.platform, 'unknown');
    expect(normalized.osVersion, startsWith('Android 15 '));
    expect(normalized.osVersion.runes.length, 160);
    expect(normalized.osVersion.contains('\n'), isFalse);
    expect(content(osVersion: '\u0001').osVersion, isNotEmpty);
    expect(
      () => content(osVersion: 'UID=synthetic'),
      throwsA(isA<FeedbackValidationException>()),
    );
  });

  test(
    'draft previews and serializes the same complete payload without its key',
    () {
      final draft = FeedbackDraft.create(
        content(contact: 'synthetic@example.invalid'),
        now: DateTime.parse('2026-11-28T01:00:00+08:00'),
        random: Random(7),
      );
      expect(draft.reportId, matches(r'^RPT-261127-[A-HJ-NP-Z2-9]{8}$'));
      expect(draft.submissionKey, matches(r'^[0-9a-f]{64}$'));
      expect(
        draft.toSupabaseJson(
          appVersion: AppVersion.name,
          buildCode: AppVersion.code,
        ),
        {
          'report_id': draft.reportId,
          'category': 'sync',
          'problem': '合成问题',
          'steps': '',
          'contact': 'synthetic@example.invalid',
          'app_version': AppVersion.name,
          'build_code': AppVersion.code,
          'platform': 'android',
          'os_version': 'Android 15',
          'channel': 'in_app',
        },
      );
      expect(
        FeedbackReportFormatter.plainText(
          draft,
          appVersionDisplay: AppVersion.display,
        ).split('\n'),
        [
          '学习通课业手记 ${AppVersion.display}',
          '回执号：${draft.reportId}',
          '类型：同步异常',
          '系统：android Android 15',
          '来源：应用内反馈',
          '问题：合成问题',
          '复现步骤：未填写',
          '联系方式：synthetic@example.invalid',
        ],
      );
      expect(
        FeedbackReportFormatter.plainText(
          draft,
          appVersionDisplay: AppVersion.display,
        ),
        isNot(contains(draft.submissionKey)),
      );
    },
  );
}

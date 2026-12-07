import 'dart:math';

import 'privacy_redactor.dart';

enum FeedbackCategory {
  bug('功能异常'),
  sync('同步异常'),
  reminder('提醒异常'),
  feature('体验建议'),
  other('其他');

  const FeedbackCategory(this.label);

  final String label;
}

class FeedbackValidationException implements Exception {
  const FeedbackValidationException(this.message);

  final String message;
}

/// Includes user-entered fields, app/platform metadata and optional redacted diagnostics.
class FeedbackContent {
  factory FeedbackContent({
    required FeedbackCategory category,
    required String problem,
    String steps = '',
    String contact = '',
    String diagnostics = '',
    required String platform,
    required String osVersion,
  }) {
    final normalizedProblem = _normalize(problem);
    final normalizedSteps = _normalize(steps);
    final normalizedContact = _normalize(contact);
    final normalizedDiagnostics = _normalize(diagnostics);
    final normalizedOs = _normalizeOs(osVersion);

    if (normalizedProblem.isEmpty) {
      throw const FeedbackValidationException('请先描述遇到的问题');
    }
    if (normalizedProblem.runes.length > 2000 ||
        normalizedSteps.runes.length > 2000 ||
        normalizedContact.runes.length > 120 ||
        normalizedDiagnostics.runes.length > diagnosticsLimit) {
      throw const FeedbackValidationException('请缩短超出字数上限的内容');
    }
    if ([
          normalizedProblem,
          normalizedSteps,
          normalizedContact,
          normalizedOs,
        ].any(PrivacyRedactor.hasSensitiveText) ||
        PrivacyRedactor.hasSensitiveText(normalizedDiagnostics,
            forDiagnostics: true)) {
      throw const FeedbackValidationException('请删除凭据、带签名链接或不可见控制字符后再试');
    }

    return FeedbackContent._(
      category,
      normalizedProblem,
      normalizedSteps,
      normalizedContact,
      normalizedDiagnostics,
      _platforms.contains(platform) ? platform : 'unknown',
      normalizedOs,
    );
  }

  const FeedbackContent._(
    this.category,
    this.problem,
    this.steps,
    this.contact,
    this.diagnostics,
    this.platform,
    this.osVersion,
  );

  static const _platforms = {'android', 'ios', 'windows', 'macos', 'linux'};
  static const diagnosticsLimit = 4000;
  static final _outerWhitespace = RegExp(r'^[ \t\n]+|[ \t\n]+$');
  static final _singleLineWhitespace = RegExp(r'[ \r\n\t]+');

  final FeedbackCategory category;
  final String problem;
  final String steps;
  final String contact;
  final String diagnostics;
  final String platform;
  final String osVersion;

  static String _normalize(String field) => field
      .replaceAll('\r\n', '\n')
      .replaceAll('\r', '\n')
      .replaceAll(_outerWhitespace, '');

  static int codePointCount(String field) => _normalize(field).runes.length;

  static String _normalizeOs(String value) {
    final singleLine = PrivacyRedactor.removeControls(
      value.replaceAll(_singleLineWhitespace, ' '),
    ).replaceAll(_outerWhitespace, '');
    if (singleLine.isEmpty) return '未知';
    return String.fromCharCodes(singleLine.runes.take(160))
        .replaceAll(_outerWhitespace, '');
  }

  Object get _fields =>
      (category, problem, steps, contact, diagnostics, platform, osVersion);

  @override
  bool operator ==(Object other) =>
      other is FeedbackContent && other._fields == _fields;

  @override
  int get hashCode => _fields.hashCode;
}

class FeedbackDraft {
  const FeedbackDraft._(this.content, this.reportId, this.submissionKey);

  factory FeedbackDraft.create(
    FeedbackContent content, {
    DateTime? now,
    Random? random,
  }) {
    final utc = (now ?? DateTime.now()).toUtc();
    final entropy = random ?? Random.secure();
    final date = _twoDigits(utc.year % 100) +
        _twoDigits(utc.month) +
        _twoDigits(utc.day);
    final suffix = List.generate(
      8,
      (_) => _alphabet[entropy.nextInt(_alphabet.length)],
    ).join();
    final key = List.generate(
      32,
      (_) => entropy.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    return FeedbackDraft._(content, 'RPT-$date-$suffix', key);
  }

  static const _alphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
  static const _channel = 'in_app';

  static String _twoDigits(int value) => value.toString().padLeft(2, '0');

  final FeedbackContent content;
  final String reportId;

  /// Used only as the dedicated request header. Keep it out of user exports.
  final String submissionKey;

  Map<String, Object> toSupabaseJson({
    required String appVersion,
    required int buildCode,
  }) =>
      {
        'report_id': reportId,
        'category': content.category.name,
        'problem': content.problem,
        'steps': content.steps,
        'contact': content.contact,
        'app_version': appVersion,
        'build_code': buildCode,
        'platform': content.platform,
        'os_version': content.osVersion,
        'channel': _channel,
        if (content.diagnostics.isNotEmpty) 'diagnostics': content.diagnostics,
      };
}

abstract final class FeedbackReportFormatter {
  static String emailSubject(String appVersionDisplay) =>
      '学习通课业手记 $appVersionDisplay 反馈';

  static String plainText(
    FeedbackDraft draft, {
    required String appVersionDisplay,
  }) {
    final content = draft.content;
    return [
      '学习通课业手记 $appVersionDisplay',
      '回执号：${draft.reportId}',
      '类型：${content.category.label}',
      '系统：${content.platform} ${content.osVersion}',
      '来源：应用内反馈',
      '问题：${content.problem}',
      '复现步骤：${_optional(content.steps)}',
      '联系方式：${_optional(content.contact)}',
      if (content.diagnostics.isNotEmpty) ...['', '脱敏诊断：', content.diagnostics],
    ].join('\n');
  }

  static String _optional(String value) => value.isEmpty ? '未填写' : value;
}

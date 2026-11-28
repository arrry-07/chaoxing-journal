import 'dart:math';

import '../app/app_version.dart';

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

/// Only user-entered fields and fixed app/platform metadata may reach a draft.
class FeedbackContent {
  factory FeedbackContent({
    required FeedbackCategory category,
    required String problem,
    String steps = '',
    String contact = '',
    required String platform,
    required String osVersion,
  }) {
    final normalizedProblem = _normalize(problem);
    final normalizedSteps = _normalize(steps);
    final normalizedContact = _normalize(contact);
    final normalizedOs = _normalizeOs(osVersion);

    if (normalizedProblem.isEmpty) {
      throw const FeedbackValidationException('请先描述遇到的问题');
    }
    if (normalizedProblem.runes.length > 2000 ||
        normalizedSteps.runes.length > 2000 ||
        normalizedContact.runes.length > 120) {
      throw const FeedbackValidationException('请缩短超出字数上限的内容');
    }
    if ([
      normalizedProblem,
      normalizedSteps,
      normalizedContact,
      normalizedOs,
    ].any(_hasSensitiveText)) {
      throw const FeedbackValidationException('请删除凭据、带签名链接或不可见控制字符后再试');
    }

    return FeedbackContent._(
      category,
      normalizedProblem,
      normalizedSteps,
      normalizedContact,
      _platforms.contains(platform) ? platform : 'unknown',
      normalizedOs,
    );
  }

  const FeedbackContent._(
    this.category,
    this.problem,
    this.steps,
    this.contact,
    this.platform,
    this.osVersion,
  );

  static const _platforms = {'android', 'ios', 'windows', 'macos', 'linux'};
  static final _outerWhitespace = RegExp(r'^[ \t\n]+|[ \t\n]+$');
  static final _controls = RegExp(r'[\x00-\x08\x0b-\x1f\x7f-\x9f]');
  static final _singleLineWhitespace = RegExp(r'[ \r\n\t]+');

  // Keep these rules aligned with has_sensitive_text in the feedback migration.
  static final _credential = RegExp(
    r'(JSESSIONID|vc3|_d|UID|FID|password|passwd|Authorization|Cookie|密码|学号|账号)[ \t\n]*[:=：][ \t\n]*[^ \t\n]',
    caseSensitive: false,
  );
  static final _bearer = RegExp(
    r'(^|[^a-z0-9_])Bearer[ \t\n]+[A-Za-z0-9._~+/-]{12,}=*',
    caseSensitive: false,
  );
  static final _signedLink = RegExp(
    r'(^|[^a-z0-9./@-])(?:https?://)?([a-z0-9-]+\.)*(chaoxing\.com|xueyinonline\.com)(:[0-9]{1,5})?(/[^ \t\n]*)?[?&](enc|token|sign|_d|vc3)=',
    caseSensitive: false,
  );

  final FeedbackCategory category;
  final String problem;
  final String steps;
  final String contact;
  final String platform;
  final String osVersion;

  static String _normalize(String field) => field
      .replaceAll('\r\n', '\n')
      .replaceAll('\r', '\n')
      .replaceAll(_outerWhitespace, '');

  static int codePointCount(String field) => _normalize(field).runes.length;

  static String _normalizeOs(String value) {
    final singleLine = value
        .replaceAll(_singleLineWhitespace, ' ')
        .replaceAll(_controls, '')
        .replaceAll(_outerWhitespace, '');
    if (singleLine.isEmpty) return '未知';
    return String.fromCharCodes(singleLine.runes.take(160))
        .replaceAll(_outerWhitespace, '');
  }

  static bool _hasSensitiveText(String value) =>
      _controls.hasMatch(value) ||
      _credential.hasMatch(value) ||
      _bearer.hasMatch(value) ||
      _signedLink.hasMatch(value);

  Object get _fields =>
      (category, problem, steps, contact, platform, osVersion);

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

  Map<String, Object> toSupabaseJson() => {
        'report_id': reportId,
        'category': content.category.name,
        'problem': content.problem,
        'steps': content.steps,
        'contact': content.contact,
        'app_version': AppVersion.name,
        'build_code': AppVersion.code,
        'platform': content.platform,
        'os_version': content.osVersion,
        'channel': _channel,
      };
}

abstract final class FeedbackReportFormatter {
  static String get emailSubject => '学习通课业手记 ${AppVersion.display} 反馈';

  static String plainText(FeedbackDraft draft) {
    final content = draft.content;
    return [
      '学习通课业手记 ${AppVersion.display}',
      '回执号：${draft.reportId}',
      '类型：${content.category.label}',
      '系统：${content.platform} ${content.osVersion}',
      '来源：应用内反馈',
      '问题：${content.problem}',
      '复现步骤：${_optional(content.steps)}',
      '联系方式：${_optional(content.contact)}',
    ].join('\n');
  }

  static String _optional(String value) => value.isEmpty ? '未填写' : value;
}

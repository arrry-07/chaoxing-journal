import 'cloud_sync_crypto.dart';

abstract final class PrivacyRedactor {
  static const _replacement = '[REDACTED]';
  // Match the server's feedback validation for user-entered text.
  static const _feedbackKeys =
      'JSESSIONID|vc3|_d|UID|FID|password|passwd|Authorization|Cookie|密码|学号|账号';
  static const _diagnosticKeys =
      'bearer|access[_-]?token|refresh[_-]?token|token|api[_-]?key|session([_-]?id)?|'
      'secret|student[_-]?id|account|credential|凭据|口令';
  static final _credential = RegExp(
    '($_feedbackKeys)' r'[ \t\n]*[:=：][ \t\n]*[^ \t\n]',
    caseSensitive: false,
  );
  static final _bearer = RegExp(
    r'(^|[^a-z0-9_])Bearer[ \t\n]+[A-Za-z0-9._~+/-]{12,}=*',
    caseSensitive: false,
  );
  static const _chaoxingHost =
      r'([a-z0-9-]+\.)*(chaoxing\.com|xueyinonline\.com)(:[0-9]{1,5})?';
  static final _signedLink = RegExp(
    r'(^|[^a-z0-9./@-])(?:https?://)?'
    '$_chaoxingHost'
    r'(/[^ \t\n]*)?[?&](enc|token|sign|_d|vc3)=',
    caseSensitive: false,
  );
  static final _controls = RegExp(
    r'[\x00-\x08\x0b-\x1f\x7f-\x9f\u200b\u200e\u200f\u202a-\u202e\u2060-\u206f\ufeff]',
  );
  static final _url = RegExp(
    r'''https?://[^\s<>"'\\]+''',
    caseSensitive: false,
  );
  static final _bareSignedLink = RegExp(
    r'(^|[^a-z0-9./@-])'
    r'((?:[a-z0-9-]+\.)+[a-z]{2,}(?::[0-9]{1,5})?'
    r'''(?:/[^\s?#<>"'\\]*)?)[?#][^\s<>"'\\]*''',
    caseSensitive: false,
  );
  static final _relativeSignedPath = RegExp(
    r'(^|[^a-z0-9./@-])'
    r'''(/[^\s?#<>"'\\]+)[?#][^\s<>"'\\]*''',
    caseSensitive: false,
  );
  // Mirror feedback_private.has_sensitive_diagnostics query/fragment check.
  static final _diagnosticQueryParam = RegExp(
    r'''[?&#](?:[^\s<>"'\\=&#?]*%[0-9a-f]{2}[^\s<>"'\\=&#?]*|enc|sign(?:ature)?|sig|token|access[_-]?token|refresh[_-]?token|api[_-]?key|session(?:[_-]?id)?|secret|credential|authorization|bearer|cookie|password|passwd|jsessionid|_d|vc3|uid|fid|x-amz-[a-z0-9-]+|x-goog-[a-z0-9-]+)=''',
    caseSensitive: false,
  );
  static final _standaloneQueryOrFragment = RegExp(
    r'''[?&#][^\s<>"'\\]+''',
    caseSensitive: false,
  );
  static final _headerValue = RegExp(
    r'''(?:Set-Cookie|Cookie|Location|(?:Proxy-)?Authorization)["']?[ \t]*[:=：][ \t]*(?:\n[ \t]*)?[^\n]*(?:\n[ \t]+[^\n]*)*''',
    caseSensitive: false,
  );
  static final _keyValue = RegExp(
    '(?:$_feedbackKeys|$_diagnosticKeys)'
    r'''["']?[ \t\n]*[:=：][ \t\n]*(?:"(?:\\.|[^"\\\n])*(?:"|$)|'(?:\\.|[^'\\\n])*(?:'|$)|[^\s,;}\]]+)''',
    caseSensitive: false,
  );
  static final _cloudCredential = RegExp(
    r'''(?<![a-z0-9_-])(?:x-sync-auth|vault[_-]?auth[_-]?key|auth[_-]?proof|data[_-]?enc[_-]?key|'''
    r'''(?:cloud[_-]?sync[_-]?)?master[_-]?key(?:_[a-f0-9]{64}(?:_alternate)?)?|'''
    r'''(?:cloud[_-]?sync[_-]?)?recovery[_-]?code)["']?[ \t\n]*[:=：][ \t\n]*'''
    r'''(?:\[REDACTED\]|"(?:\\.|[^"\\\n])*(?:"|$)|'(?:\\.|[^'\\\n])*(?:'|$)|[^\s,;}\]]+)''',
    caseSensitive: false,
  );
  // Use overlapping candidates. Ordinary words such as "test" before a
  // spaced code can otherwise consume its first group in a failed match.
  static final _recoveryCodeCandidate = RegExp(
    r'(?<![a-z0-9])(?=([0-9a-hjkmnp-tv-z](?:[\s-]*[0-9a-hjkmnp-tv-z]){53})(?![a-z0-9]))',
    caseSensitive: false,
  );
  static final _logBearer = RegExp(
    r'(^|[^a-z0-9_])Bearer[ \t\n]+[A-Za-z0-9._~+/-]+=*',
    caseSensitive: false,
  );
  static final _phone = RegExp(r'(?<!\d)(1[3-9]\d)\d{4}(\d{4})(?!\d)');
  static final _email = RegExp(
    r'[A-Za-z0-9.!#$%&*+/=?^_{}|~-]+@[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)+',
  );

  static String removeControls(String text) => text.replaceAll(_controls, '');

  static bool hasSensitiveText(String text, {bool forDiagnostics = false}) =>
      _controls.hasMatch(text) ||
      _credential.hasMatch(text) ||
      _bearer.hasMatch(text) ||
      _signedLink.hasMatch(text) ||
      _cloudCredential.hasMatch(text) ||
      _recoveryCodes(text).isNotEmpty ||
      (forDiagnostics &&
          (_keyValue.hasMatch(text) ||
              _logBearer.hasMatch(text) ||
              _phone.hasMatch(text) ||
              _email.hasMatch(text) ||
              _url.hasMatch(text) ||
              _diagnosticQueryParam.hasMatch(text)));

  static String redactText(String raw, {int maxChars = 240}) {
    final unescaped = removeControls(raw.replaceAll(RegExp(r'\r\n?'), '\n'))
        .replaceAllMapped(_url, (match) {
          final uri = Uri.tryParse(match[0]!);
          if (uri == null || uri.host.isEmpty) return _replacement;
          // Decode path escapes before masking credentials and PII in a path.
          try {
            return uri.host + removeControls(Uri.decodeComponent(uri.path));
          } on FormatException {
            return _replacement;
          } on ArgumentError {
            return _replacement;
          }
        })
        .replaceAllMapped(
          _bareSignedLink,
          (match) => match[1]! + match[2]!,
        )
        .replaceAllMapped(
          _relativeSignedPath,
          (match) => match[1]! + match[2]!,
        )
        .replaceAllMapped(
          _standaloneQueryOrFragment,
          (match) => _diagnosticQueryParam.hasMatch(match[0]!)
              ? _replacement
              : match[0]!,
        );
    final codes = _recoveryCodes(unescaped).toList().reversed;
    var withoutCodes = unescaped;
    for (final (start, end) in codes) {
      withoutCodes = withoutCodes.replaceRange(start, end, _replacement);
    }
    final cleaned = withoutCodes
        .replaceAll(_headerValue, _replacement)
        .replaceAll(_cloudCredential, _replacement)
        .replaceAll(_keyValue, _replacement)
        .replaceAllMapped(_logBearer, (match) => match[1]! + _replacement)
        .replaceAllMapped(_phone, (match) => '${match[1]}****${match[2]}')
        .replaceAllMapped(_email, (match) => '${match[0]![0]}***@***');
    final result = limitText(removeControls(cleaned).trim(), maxChars);
    return hasSensitiveText(result, forDiagnostics: true)
        ? _replacement
        : result;
  }

  static Iterable<(int, int)> _recoveryCodes(String text) sync* {
    int? start;
    var end = 0;
    for (final match in _recoveryCodeCandidate.allMatches(text)) {
      final candidate = match[1]!;
      try {
        CloudSyncRecoveryCode.parse(candidate);
      } on CloudSyncCryptoException {
        continue;
      }
      if (start == null || match.start >= end) {
        if (start != null) yield (start, end);
        start = match.start;
      }
      end = match.start + candidate.length;
    }
    if (start != null) yield (start, end);
  }

  static String limitText(String value, int maxChars) {
    if (maxChars <= 0) return '';
    if (value.length <= maxChars) return value;
    final splitsSurrogate = (value.codeUnitAt(maxChars - 1) & 0xfc00) == 0xd800;
    return value.substring(0, splitsSurrogate ? maxChars - 1 : maxChars);
  }
}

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
  static final _headerValue = RegExp(
    r'''(?:Set-Cookie|Cookie|(?:Proxy-)?Authorization)["']?[ \t]*[:=：][ \t]*(?:\n[ \t]*)?[^\n]*(?:\n[ \t]+[^\n]*)*''',
    caseSensitive: false,
  );
  static final _keyValue = RegExp(
    '(?:$_feedbackKeys|$_diagnosticKeys)'
    r'''["']?[ \t\n]*[:=：][ \t\n]*(?:"(?:\\.|[^"\\\n])*(?:"|$)|'(?:\\.|[^'\\\n])*(?:'|$)|[^\s,;}\]]+)''',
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
      (forDiagnostics &&
          (_keyValue.hasMatch(text) ||
              _logBearer.hasMatch(text) ||
              _phone.hasMatch(text) ||
              _email.hasMatch(text) ||
              _url.hasMatch(text)));

  static String redactText(String raw, {int maxChars = 240}) {
    final cleaned = removeControls(raw.replaceAll(RegExp(r'\r\n?'), '\n'))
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
        .replaceAll(_headerValue, _replacement)
        .replaceAll(_keyValue, _replacement)
        .replaceAllMapped(_logBearer, (match) => match[1]! + _replacement)
        .replaceAllMapped(_phone, (match) => '${match[1]}****${match[2]}')
        .replaceAllMapped(_email, (match) => '${match[0]![0]}***@***');
    final result = limitText(removeControls(cleaned).trim(), maxChars);
    return hasSensitiveText(result, forDiagnostics: true)
        ? _replacement
        : result;
  }

  static String limitText(String value, int maxChars) {
    if (maxChars <= 0) return '';
    if (value.length <= maxChars) return value;
    final splitsSurrogate = (value.codeUnitAt(maxChars - 1) & 0xfc00) == 0xd800;
    return value.substring(0, splitsSurrogate ? maxChars - 1 : maxChars);
  }
}

/// Canonical HTML entity decoding, UTF-16 safe truncation, and Beijing/ISO
/// timestamp parsing shared across Chaoxing protocol parsers.
abstract final class ChaoxingHtmlText {
  static const String noticeLinkMarker = '（链接请在官方页面查看）';

  static final RegExp _entityPattern = RegExp(
    r'&(?:#(x[0-9a-f]+|\d+)|nbsp|amp|lt|gt|quot|apos);',
    caseSensitive: false,
  );
  static final RegExp _scriptOrStyleRegex =
      RegExp(r'<(script|style)\b[^>]*>[\s\S]*?</\1>', caseSensitive: false);
  static final RegExp _blockBreakTagRegex =
      RegExp(r'<br\b[^>]*>|</(?:p|div|tr|li)>', caseSensitive: false);
  static final RegExp _htmlTagRegex = RegExp(r'<[^>]*>');
  static final RegExp _whitespaceRegex = RegExp(r'\s+');
  static final RegExp _horizontalSpacesRegex = RegExp(r'[ \t]+');
  static final RegExp _noticeLinkRegex = RegExp(
    r'''(?:https?://|/examApi/intoexamorwork\?)[^\s<>"'，。；！？）]+''',
    caseSensitive: false,
  );
  static final RegExp _chinaTimeRegex = RegExp(
    r'(\d{4})[-/年](\d{1,2})[-/月](\d{1,2})日?\s+(\d{1,2})[:：](\d{2})(?:[:：](\d{2}))?(?![\d:：])',
  );

  static final RegExp _wallTimePattern = RegExp(
    r'^(20\d{2})-(\d{2})-(\d{2})[ T](\d{2}):(\d{2})(?::(\d{2})(?:\.(\d{1,6}))?)?(Z|[+-]\d{2}:?\d{2})?$',
  );

  /// Decodes numeric (`&#...;`, `&#x...;`, `&#X...;`) and common named HTML
  /// entities in a single pass while rejecting unpaired UTF-16 surrogates
  /// (`0xD800..0xDFFF`) and out-of-range code points.
  ///
  /// Set [decodeAngleBrackets] to `false` when decoding text *before* HTML tag
  /// stripping so literal `&lt;` / `&gt;` are not mistaken for markup tags.
  static String decodeEntities(
    String raw, {
    bool decodeAngleBrackets = true,
    bool decodeNbsp = true,
  }) =>
      raw.replaceAllMapped(_entityPattern, (match) {
        final number = match[1];
        if (number != null) {
          final lower = number.toLowerCase();
          final hex = lower.startsWith('x');
          final point = int.tryParse(
            hex ? lower.substring(1) : lower,
            radix: hex ? 16 : 10,
          );
          if (point != null &&
              point > 0 &&
              point <= 0x10ffff &&
              (point < 0xD800 || point > 0xDFFF)) {
            if (!decodeAngleBrackets && (point == 0x3C || point == 0x3E)) {
              return point == 0x3C ? '&lt;' : '&gt;';
            }
            return String.fromCharCode(point);
          }
          return match[0]!;
        }
        final token = match[0]!.toLowerCase();
        return switch (token) {
          '&nbsp;' => decodeNbsp ? ' ' : match[0]!,
          '&amp;' => '&',
          '&lt;' => decodeAngleBrackets ? '<' : match[0]!,
          '&gt;' => decodeAngleBrackets ? '>' : match[0]!,
          '&quot;' => '"',
          '&apos;' => "'",
          _ => match[0]!,
        };
      });

  /// Truncates [value] to at most [maxCodeUnits] UTF-16 code units without
  /// splitting a leading high surrogate (`0xD800..0xDBFF`) from its trail unit.
  static String limitUtf16(String value, int maxCodeUnits) {
    if (maxCodeUnits <= 0) return '';
    if (value.length <= maxCodeUnits) return value;
    final splitsSurrogate =
        (value.codeUnitAt(maxCodeUnits - 1) & 0xFC00) == 0xD800;
    return value.substring(
        0, splitsSurrogate ? maxCodeUnits - 1 : maxCodeUnits);
  }

  /// Parses epoch seconds/milliseconds (`2000..2100`) or Beijing/ISO wall-clock
  /// timestamps with strict calendar component validation.
  static DateTime? parseAbsoluteTime(Object? value) {
    if (value is! String && value is! num) return null;
    final raw = value.toString().trim();
    if (raw.isEmpty) return null;
    final epoch = int.tryParse(raw);
    if (epoch != null) {
      final millis = epoch < 100000000000 ? epoch * 1000 : epoch;
      if (millis < 946684800000 || millis > 4102444800000) return null;
      return DateTime.fromMillisecondsSinceEpoch(millis).toLocal();
    }
    final match = _wallTimePattern.firstMatch(raw);
    if (match == null) return null;
    final parts = [for (var i = 1; i <= 6; i++) int.parse(match[i] ?? '0')];
    final check = DateTime.utc(
      parts[0],
      parts[1],
      parts[2],
      parts[3],
      parts[4],
      parts[5],
    );
    if (check.year != parts[0] ||
        check.month != parts[1] ||
        check.day != parts[2] ||
        check.hour != parts[3] ||
        check.minute != parts[4] ||
        check.second != parts[5]) {
      return null;
    }
    return DateTime.tryParse(
      '${raw.replaceFirst(' ', 'T')}${match[8] == null ? '+08:00' : ''}',
    )?.toLocal();
  }

  /// Strips `<script>`/`<style>` and HTML tags, decodes named/numeric entities,
  /// and collapses whitespace into a single line.
  static String plainText(String raw) => decodeEntities(
        raw
            .replaceAll(_scriptOrStyleRegex, '')
            .replaceAll(_htmlTagRegex, ' ')
            .replaceAll('&#39;', "'"),
      ).replaceAll(_whitespaceRegex, ' ').trim();

  static String withoutNoticeLinks(String value) =>
      value.replaceAll(_noticeLinkRegex, noticeLinkMarker);

  /// Safe plaintext with source line boundaries retained for notice display.
  static String noticeBodyForDisplay(Object? value) {
    if (value is! String || value.isEmpty) return '';
    final clean = withoutNoticeLinks(
      decodeEntities(
        value
            .replaceAll(_scriptOrStyleRegex, '')
            .replaceAll(_blockBreakTagRegex, '\n')
            .replaceAll(_htmlTagRegex, ' '),
        decodeAngleBrackets: false,
        decodeNbsp: false,
      ),
    ).replaceAll('\r\n', '\n').replaceAll('\r', '\n').replaceAll('&nbsp;', ' ');
    return clean
        .split('\n')
        .map((s) => s.replaceAll(_horizontalSpacesRegex, ' ').trim())
        .where((s) => s.isNotEmpty)
        .join('\n');
  }

  /// Parses `YYYY-M-D HH:mm(:ss)` or `YYYY年M月D日 HH:mm(:ss)` in Beijing time.
  static DateTime? parseChinaTime(String raw) {
    final m = _chinaTimeRegex.firstMatch(raw);
    if (m == null) return null;
    final n = [for (var i = 1; i <= 6; i++) int.parse(m[i] ?? '0')];
    final wall = DateTime.utc(n[0], n[1], n[2], n[3], n[4], n[5]);
    if (wall.year != n[0] ||
        wall.month != n[1] ||
        wall.day != n[2] ||
        wall.hour != n[3] ||
        wall.minute != n[4] ||
        wall.second != n[5]) {
      return null;
    }
    return wall.subtract(const Duration(hours: 8)).toLocal();
  }
}

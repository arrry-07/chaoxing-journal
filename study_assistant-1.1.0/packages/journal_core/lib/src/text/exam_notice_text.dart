import 'dart:collection';

import 'chaoxing_html_text.dart';

/// Pure exam-notice display and venue extraction shared by `journal_core` and
/// `chaoxing_client` so `journal_core` has zero dependency on protocol parsers.
abstract final class ExamNoticeText {
  static const int _maxDynamicRegexCache = 64;
  static final LinkedHashMap<String, RegExp> _fieldRegexCache =
      LinkedHashMap<String, RegExp>();

  /// Safe plaintext with source line boundaries retained for display parsing.
  static String noticeBodyForDisplay(String value) =>
      ChaoxingHtmlText.noticeBodyForDisplay(value);

  /// Read a venue explicitly present in one notice's own text.
  static String? noticeLocation(String body) =>
      extractSingleField(body, '考试地点|考场地点|考试场地|地点|考场|教室|考试地址');

  static String? extractSingleField(String body, String names) {
    var pattern = _fieldRegexCache[names];
    if (pattern == null) {
      if (_fieldRegexCache.length >= _maxDynamicRegexCache) {
        _fieldRegexCache.remove(_fieldRegexCache.keys.first);
      }
      pattern = RegExp('^(?:$names)\\s*[:：]\\s*(.+?)\\s*\$', multiLine: true);
      _fieldRegexCache[names] = pattern;
    }
    final fields = pattern
        .allMatches(body)
        .map(
          (m) => m[1]!.replaceAll(ChaoxingHtmlText.noticeLinkMarker, '').trim(),
        )
        .where((s) => s.isNotEmpty)
        .toSet();
    return fields.length == 1 ? fields.single : null;
  }
}

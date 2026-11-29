enum UpdateNoteKind { heading, bullet, paragraph }

typedef UpdateNote = ({UpdateNoteKind kind, String text, bool nested});

final _heading = RegExp(r'^#{1,6}\s+(.+?)\s*#*$');
final _bullet = RegExp(r'^([-*+]|[0-9]+[.)])\s+');
final _link = RegExp(r'\[([^\]\n]+)\]\([^\s)]+\)');
final _emphasis = RegExp(r'\*\*(.+?)\*\*|__(.+?)__|\*([^*\n]+)\*');
final _code = RegExp(r'`+([^`\n]+)`+');
final _separator = RegExp(r'^(?:-{3,}|\*{3,}|_{3,}|`{3,}\w*)$');
final _metadata = RegExp(
  r'^(?:'
  r'(?:full changelog|完整变更记录)\s*[:：]\s*(?:https?://\S+|[^\s]+)'
  r'|(?:PR|Pull Request)\s*[:：]?\s*#\d+(?:\s*[,，/、·]\s*#\d+)*'
  r'|(?:SHA-?256(?:\s*\(APK\))?\s*[:：]?\s*)?[a-f0-9]{64}(?:\s+\S+\.apk)?'
  r'|(?:校验文件|校验链接)\s*[:：]\s*(?:SHA256SUMS\.txt|https?://\S+)'
  r'|文件大小\s*[:：]\s*[\d,.]+\s*(?:字节|[KMG]i?B)(?:\s*[（(][\d.]+\s*Mi?B[）)])?'
  r'|资产文件\s*[:：]\s*\S+\.apk(?:\s*[（(][^）)]+[）)])?'
  r'|\S+\.apk\s*[:：]\s*[\d,]+\s*字节[，,]\s*SHA-?256\s+[a-f0-9]{64}.*'
  r')$',
  caseSensitive: false,
);

List<UpdateNote> parseReadableUpdateNotes(String source) {
  final notes = <UpdateNote>[];
  for (final raw in source.split(RegExp(r'\r\n?|\n'))) {
    final line = raw.trim().replaceFirst(RegExp(r'^>\s*'), '');
    if (line.isEmpty || _separator.hasMatch(line)) continue;
    final heading = _heading.firstMatch(line);
    final bullet = _bullet.firstMatch(line);
    final marker = bullet?.group(1);
    final unordered = marker == '-' || marker == '*' || marker == '+';
    final text = (heading?.group(1) ??
            (bullet == null ? line : line.substring(bullet.end)))
        .replaceAllMapped(_link, (m) => m[1]!)
        .replaceAllMapped(_emphasis, (m) => (m[1] ?? m[2] ?? m[3])!)
        .replaceAllMapped(_code, (m) => m[1]!)
        .trim();
    // Drop only standalone metadata. Upgrade directions may mention checksums.
    if (text.isEmpty || _metadata.hasMatch(text)) continue;
    notes.add((
      kind: heading != null
          ? UpdateNoteKind.heading
          : unordered
              ? UpdateNoteKind.bullet
              : UpdateNoteKind.paragraph,
      text: marker != null && !unordered ? '$marker $text' : text,
      nested: unordered && raw.length - raw.trimLeft().length >= 2,
    ));
  }
  return notes;
}

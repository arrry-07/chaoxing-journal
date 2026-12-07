import 'package:flutter_test/flutter_test.dart';
import 'package:chaoxing_client/chaoxing_client.dart';
import 'package:journal_core/journal_core.dart';

void main() {
  group('ChaoxingHtmlText.decodeEntities', () {
    test(
      'decodes valid decimal, lowercase/uppercase hex, and named entities',
      () {
        expect(
          ChaoxingHtmlText.decodeEntities(
            'A&#65;&#x42;&#X1F680;&quot;&apos;&amp;',
          ),
          'AAB🚀"\'&',
        );
      },
    );

    test(
      'rejects unpaired UTF-16 surrogate entities instead of creating invalid UTF-16',
      () {
        expect(
          ChaoxingHtmlText.decodeEntities('bad:&#xD800;|&#55296;|&#xDFFF;'),
          'bad:&#xD800;|&#55296;|&#xDFFF;',
        );
        expect(
          ChaoxingExamParser.entities('exam:&#xD83D;|&#x1F4DA;'),
          'exam:&#xD83D;|📚',
        );
      },
    );

    test(
      'does not double-unescape &amp;lt; or premature angle brackets before tag strip',
      () {
        expect(
          ChaoxingHtmlText.decodeEntities('&amp;lt;tag&amp;gt;'),
          '&lt;tag&gt;',
        );
        expect(
          ChaoxingHtmlText.decodeEntities(
            'a &lt; b &amp; c &#60; d',
            decodeAngleBrackets: false,
          ),
          'a &lt; b & c &lt; d',
        );
      },
    );
  });

  group('ChaoxingHtmlText.limitUtf16', () {
    test('never splits a 4-byte emoji surrogate pair across boundary', () {
      // 'ab🚀cd': 'a'(1) 'b'(1) '🚀'(2 UTF-16 code units) 'c'(1) 'd'(1)
      const text = 'ab🚀cd';
      expect(ChaoxingHtmlText.limitUtf16(text, 2), 'ab');
      expect(ChaoxingHtmlText.limitUtf16(text, 3), 'ab');
      expect(ChaoxingHtmlText.limitUtf16(text, 4), 'ab🚀');
      expect(ChaoxingHtmlText.limitUtf16(text, 10), 'ab🚀cd');
    });
  });
}

import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:journal_core/journal_core.dart';

void main() {
  test('masks valid recovery codes across all accepted separators', () {
    final grouped = CloudSyncRecoveryCode.fromMasterKey(
      Uint8List.fromList(List.generate(32, (index) => index)),
    ).format();
    final compact = grouped.replaceAll('-', '');
    expect(grouped.length, 67);
    expect(compact.length, 54);
    for (final code in [
      grouped,
      compact,
      grouped.toLowerCase().replaceAll('-', ' -- \n'),
    ]) {
      final log = 'test $code end';
      expect(PrivacyRedactor.hasSensitiveText(log), isTrue);
      expect(PrivacyRedactor.redactText(log), 'test [REDACTED] end');
    }
    expect(
      PrivacyRedactor.redactText('test ${'a' * 64} ordinary'),
      'test ${'a' * 64} ordinary',
    );
    expect(
      PrivacyRedactor.redactText('state of task today'),
      'state of task today',
    );
  });

  test('masks sync authentication header and named key values', () {
    const log =
        'x-Sync-Auth:\n  synthetic-proof\n'
        '"vaultAuthKey": "synthetic-vault" cloudSyncMasterKey=synthetic-master '
        'dataEncKey=synthetic-data authProof=synthetic-proof';
    expect(PrivacyRedactor.hasSensitiveText(log), isTrue);
    expect(PrivacyRedactor.redactText(log), isNot(contains('synthetic-')));
  });

  test(
    'keeps URL host and path and masks credentials and personal details',
    () {
      final result = PrivacyRedactor.redactText(
        'GET https://user:secret@example.invalid/help?key=secret#private\n'
        'Cookie: sid=secret; other=secret\n'
        'Authorization: Basic secret\n'
        'password="two words" UID=secret 学号：202612345678\n'
        'Bearer synthetic.token_123 13812345678 student@example.invalid\u200b',
        maxChars: 400,
      );
      expect(result, contains('example.invalid/help'));
      expect(result, contains('138****5678'));
      expect(result, contains('s***@***'));
      for (final value in [
        'secret',
        'private',
        'two words',
        'synthetic.token',
        '202612345678',
        'student@',
        '\u200b',
      ]) {
        expect(result, isNot(contains(value)), reason: value);
      }
      expect(PrivacyRedactor.hasSensitiveText(result), isFalse);
    },
  );

  test(
    'strips scheme-less signed links and truncates without broken emoji',
    () {
      expect(
        PrivacyRedactor.redactText('mooc.chaoxing.com/a?enc=synthetic'),
        'mooc.chaoxing.com/a',
      );
      expect(
        PrivacyRedactor.redactText(
          'downloads.example.test/files?X-Amz-Signature=sample',
        ),
        'downloads.example.test/files',
      );
      expect(
        PrivacyRedactor.redactText('bearer: opaque-secret session: sid123'),
        '[REDACTED] [REDACTED]',
      );
      expect(PrivacyRedactor.redactText('${'字' * 239}🙂'), '字' * 239);
    },
  );

  test('masks escaped credentials and folded authentication headers', () {
    final result = PrivacyRedactor.redactText(
      'Authorization:\n  Basic opaque-authorization\n'
      'Set-Cookie: sid=opaque-cookie\n  refresh=opaque-refresh\n'
      'password="opaque \\"quoted\\" remainder" FID=opaque-fid',
    );
    expect(result, isNot(contains('opaque')));
    expect(result, isNot(contains('remainder')));
    expect(PrivacyRedactor.hasSensitiveText(result), isFalse);
  });

  test('strips relative signed paths and diagnostic query parameters', () {
    for (final raw in [
      'GET /work/doHomeWorkNew?courseId=1&enc=deadbeef 403',
      'GET /files/report.pdf?X-Amz-Signature=deadbeef#access_token=opaque',
      'query ?user%20name=alice&ok=1 failed',
      'fragment #sig=deadbeef',
    ]) {
      expect(
        PrivacyRedactor.hasSensitiveText(raw, forDiagnostics: true),
        isTrue,
        reason: raw,
      );
      final redacted = PrivacyRedactor.redactText(raw);
      expect(
        PrivacyRedactor.hasSensitiveText(redacted, forDiagnostics: true),
        isFalse,
        reason: '$raw -> $redacted',
      );
      expect(redacted, isNot(contains('deadbeef')));
      expect(redacted, isNot(contains('opaque')));
    }
    expect(
      PrivacyRedactor.redactText('GET /work/doHomeWorkNew?enc=deadbeef 403'),
      'GET /work/doHomeWorkNew 403',
    );
  });
}

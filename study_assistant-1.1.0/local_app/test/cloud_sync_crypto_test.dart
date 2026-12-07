import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/dart.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:journal_core/journal_core.dart';

const _alphabet = '0123456789ABCDEFGHJKMNPQRSTVWXYZ';
const _code = '000G40R40M30E209185GR38E1W8124GK2GAHC5RR34D1P70X3RFP69';
const _groupedCode =
    '000G-40R4-0M30-E209-185G-R38E-1W81-24GK-2GAH-C5RR-34D1-P70X-3RFP-69';
final _masterKey = Uint8List.fromList(List<int>.generate(32, (i) => i));
final _throwsCrypto = throwsA(isA<CloudSyncCryptoException>());

void main() {
  group('CloudSyncRecoveryCode', () {
    test('uses 32 key bytes and formats the known recovery code', () {
      final recovery = CloudSyncRecoveryCode.parse(
        '  ${_groupedCode.toLowerCase().replaceAll('-', ' -\t')}\n',
      );
      expect(recovery.masterKeyBytes, _masterKey);
      expect(recovery.format(), _groupedCode);
      expect(
        CloudSyncRecoveryCode.fromMasterKey(_masterKey).format(),
        _groupedCode,
      );
    });

    test('generates keys and round-trips their full 32 bytes', () {
      final recovery = CloudSyncRecoveryCode.generate();
      expect(recovery.masterKeyBytes, hasLength(32));
      expect(
        CloudSyncRecoveryCode.parse(recovery.format()).masterKeyBytes,
        recovery.masterKeyBytes,
      );
      expect(
        CloudSyncRecoveryCode.generate().masterKeyBytes,
        isNot(orderedEquals(recovery.masterKeyBytes)),
      );
      final original = recovery.format();
      recovery.masterKeyBytes[0] ^= 1;
      expect(recovery.format(), original);
      expect(recovery.toString(), isNot(contains(recovery.format())));
    });

    test('rejects every single Base32 substitution at every position', () {
      for (var index = 0; index < _code.length; index++) {
        for (final replacement in _alphabet.split('')) {
          if (replacement == _code[index]) continue;
          expect(
            () => CloudSyncRecoveryCode.parse(
              _code.replaceRange(index, index + 1, replacement),
            ),
            _throwsCrypto,
            reason: 'Position $index, replacement $replacement',
          );
        }
      }
    });

    test('checks canonical padding and SHA byte even with correct parity', () {
      final prefix = _code.substring(0, _code.length - 2);
      for (final malformed in [
        '${prefix}78', // Toggle the padding bit and adjust parity.
        '${prefix}4B', // Toggle a checksum bit and adjust parity.
        '${prefix}I9',
        '${prefix}6=',
        _code.substring(1),
        '${_code}0',
      ]) {
        expect(() => CloudSyncRecoveryCode.parse(malformed), _throwsCrypto);
      }
      expect(
        () => CloudSyncRecoveryCode.fromMasterKey(Uint8List(31)),
        _throwsCrypto,
      );
    });
  });

  group('CloudSyncCrypto', () {
    const crypto = CloudSyncCrypto();
    const entryId = 'm-1';
    const payload = {'title': 'test', 'done': false};
    const referenceEnvelope = {
      'v': 1,
      'alg': 'AES-256-GCM',
      'n': 'AAECAwQFBgcICQoL',
      'c': 'MsBHsyXSfXw0Iaqlojj7L8vLESSMUhUFGn9atR0=',
      't': '9Zu2cjcnB8gnYERg75Ho2w==',
    };

    late CloudSyncKeyMaterial keys;
    setUp(() async {
      keys = await CloudSyncKeyMaterial.derive(
        masterKey: _masterKey,
        accountHash: AccountIdentity.hash('account-a'),
      );
    });

    Future<Map<String, Object?>> decrypt(
      Object? envelope, {
      CloudSyncKeyMaterial? usingKeys,
      String item = entryId,
      bool deleted = false,
    }) => crypto.decryptManualPayload(
      keys: usingKeys ?? keys,
      entryId: item,
      deleted: deleted,
      envelope: envelope,
    );

    test('matches independent HKDF, proof and AES-GCM vectors', () async {
      expect(
        keys.vaultId,
        '047ffe682dd407cb8bcca21bbd2dda754db88de946a2ad81cecc4bfafff6d76d',
      );
      expect(
        keys.authProof,
        '3e0af5f5c225d457a3ceec15d373557f5c54c4c2cdcc13c843ac0beff53946e9',
      );
      final key = await keys.dataEncKey.extractBytes();
      final hex = key
          .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
          .join();
      expect(
        hex,
        'ebb8a53ae2fad1db64ecb42bae29cf8cf1c9b775fc6f853a4cf78ec4c0bbb204',
      );
      expect(keys.toString(), isNot(contains(keys.authProof)));
      expect(keys.dataEncKey.toString(), isNot(contains(key.toString())));
      expect(await decrypt(referenceEnvelope), payload);
    });

    test('manual writer still uses the exact v1 payload and AAD bytes', () async {
      const proof = '0123456789abcdef0123456789abcdef';
      final actual = await crypto.encryptManualPayload(
        keys: keys,
        entryId: entryId,
        deleted: false,
        payload: payload,
        writeProof: proof,
      );
      final box = await DartAesGcm.with256bits(nonceLength: 12).encrypt(
        utf8.encode('{"title":"test","done":false,"writeProof":"$proof"}'),
        secretKey: keys.dataEncKey,
        nonce: base64Decode(actual['n'] as String),
        aad: utf8.encode(
          'cxj-manual-v1|047ffe682dd407cb8bcca21bbd2dda754db88de946a2ad81cecc4bfafff6d76d|m-1|0|1',
        ),
      );
      expect(actual, {
        'v': 1,
        'alg': 'AES-256-GCM',
        'n': base64Encode(box.nonce),
        'c': base64Encode(box.cipherText),
        't': base64Encode(box.mac.bytes),
      });
    });

    test(
      'round-trips a tombstone and uses a fresh nonce for each call',
      () async {
        const tombstone = {
          'entryId': entryId,
          'deletedAt': '2026-12-01T00:00:00Z',
        };
        Future<Map<String, Object?>> encrypt() => crypto.encryptManualPayload(
          keys: keys,
          entryId: entryId,
          deleted: true,
          payload: tombstone,
        );
        final first = await encrypt();
        final second = await encrypt();
        expect(first['n'], isNot(second['n']));
        expect(await decrypt(first, deleted: true), tombstone);
        expect(await decrypt(second, deleted: true), tombstone);
      },
    );

    test(
      'rejects wrong key, wrong account, changed AAD and flipped bits',
      () async {
        final otherAccount = await CloudSyncKeyMaterial.derive(
          masterKey: _masterKey,
          accountHash: AccountIdentity.hash('account-b'),
        );
        final otherKey = await CloudSyncKeyMaterial.derive(
          masterKey: Uint8List(32),
          accountHash: AccountIdentity.hash('account-a'),
        );
        expect(otherAccount.vaultId, isNot(keys.vaultId));
        expect(otherAccount.dataEncKey, isNot(keys.dataEncKey));
        expect(otherAccount.authProof, isNot(keys.authProof));
        for (final wrong in [otherAccount, otherKey]) {
          await expectLater(
            decrypt(referenceEnvelope, usingKeys: wrong),
            _throwsCrypto,
          );
        }
        await expectLater(
          decrypt(referenceEnvelope, item: 'm-2'),
          _throwsCrypto,
        );
        await expectLater(
          decrypt(referenceEnvelope, deleted: true),
          _throwsCrypto,
        );
        for (final field in ['n', 'c', 't']) {
          final bytes = base64Decode(referenceEnvelope[field] as String);
          bytes[0] ^= 1;
          await expectLater(
            decrypt({...referenceEnvelope, field: base64Encode(bytes)}),
            _throwsCrypto,
          );
        }
      },
    );

    test(
      'rejects malformed envelopes and authenticated invalid JSON',
      () async {
        for (final envelope in [
          'invalid JSON',
          {...referenceEnvelope, 'v': 2},
          {...referenceEnvelope, 'v': 1.0},
          {...referenceEnvelope, 'alg': 'other'},
          {...referenceEnvelope, 'n': 'AA=='},
          {...referenceEnvelope, 't': 'AA=='},
          {...referenceEnvelope, 'c': '???'},
          {...referenceEnvelope, 'unexpected': 'field'},
          {...referenceEnvelope}..remove('t'),
          {...referenceEnvelope, 'c': 'Mg==', 't': 'S65JErwfF75QOan1k/QBSQ=='},
          {...referenceEnvelope, 'c': 'Er8=', 't': 'TqJ2H1H8eEjEJuZXNiRtuQ=='},
          {...referenceEnvelope, 'c': 'tg==', 't': 'sz9JMxpWD2paVyA9OmrKlA=='},
        ]) {
          await expectLater(decrypt(envelope), _throwsCrypto);
        }
      },
    );

    test(
      'enforces both plaintext and serialized envelope byte limits',
      () async {
        // {"note":""} adds 11 bytes. PostgreSQL renders the five envelope keys
        // with nine spaces compared to compact JSON.
        const largestPlaintext = 24501;
        final largest = {'note': 'x' * (largestPlaintext - 11)};
        final proof = 'a' * 32;
        Future<Map<String, Object?>> encrypt(
          Map<String, Object?> payload, {
          String? writeProof,
        }) => crypto.encryptManualPayload(
          keys: keys,
          entryId: entryId,
          deleted: false,
          payload: payload,
          writeProof: writeProof,
        );

        final envelope = await encrypt(largest);
        expect(
          utf8.encode(jsonEncode(envelope)).length + 9,
          lessThanOrEqualTo(32768),
        );
        expect(await decrypt(envelope), largest);
        final small = await encrypt(payload, writeProof: proof);
        expect(await decrypt(small), {
          ...payload,
          CloudSyncCrypto.writeProofField: proof,
        });
        await expectLater(
          encrypt({'note': 'x' * (largestPlaintext - 10)}),
          _throwsCrypto,
        );
        await expectLater(encrypt({'note': '测' * 8192}), _throwsCrypto);
        await expectLater(
          decrypt({...referenceEnvelope, 'c': 'A' * 32680}),
          _throwsCrypto,
        );
        await expectLater(encrypt({'note': Object()}), _throwsCrypto);
      },
    );

    for (final dated in [false, true]) {
      test(
        'maximum portable entry keeps its proof (updatedAt: $dated)',
        () async {
          final entry = ManualEntry(
            id: entryId,
            title: 'test',
            kind: 'todo',
            updatedAt: dated ? DateTime.utc(2026) : null,
          );
          final original = {...entry.toJson(), 'version': 1};
          final space = 24501 - utf8.encode(jsonEncode(original)).length;
          original['note'] = '界' * (space ~/ 3) + 'a' * (space % 3);
          final proof = 'a' * 32;
          Future<Map<String, Object?>> encrypt() => crypto.encryptManualPayload(
            keys: keys,
            entryId: entryId,
            deleted: false,
            payload: original,
            writeProof: proof,
          );
          final envelope = await encrypt();
          final signed = {...original, CloudSyncCrypto.writeProofField: proof};
          // HMAC verification also depends on field order.
          expect(
            jsonEncode(await decrypt(envelope)) == jsonEncode(signed),
            isTrue,
          );
          expect(
            base64Decode(envelope['c'] as String).length,
            24501 - (dated ? 63 : 51),
          );
          expect(
            utf8.encode(jsonEncode(envelope)).length + 9,
            dated ? 32681 : 32697,
          );
          original['note'] = '${original['note']}x';
          await expectLater(encrypt(), _throwsCrypto);
        },
      );
    }

    test(
      'rejects authenticated unknown or incomplete compact records',
      () async {
        for (final record in [
          [],
          [1],
          [2, ...List.filled(12, null)],
          [1.0, ...List.filled(12, null)],
          [1, ...List.filled(14, null)],
        ]) {
          final box = await DartAesGcm.with256bits(nonceLength: 12).encrypt(
            utf8.encode(jsonEncode(record)),
            secretKey: keys.dataEncKey,
            aad: utf8.encode('cxj-manual-v1|${keys.vaultId}|$entryId|0|1'),
          );
          await expectLater(
            decrypt({
              ...referenceEnvelope,
              'n': base64Encode(box.nonce),
              'c': base64Encode(box.cipherText),
              't': base64Encode(box.mac.bytes),
            }),
            _throwsCrypto,
          );
        }
      },
    );
  });
}

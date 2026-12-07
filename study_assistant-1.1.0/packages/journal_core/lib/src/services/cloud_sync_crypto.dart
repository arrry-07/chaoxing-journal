import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:cryptography/cryptography.dart';
import 'package:cryptography/dart.dart';

class CloudSyncCryptoException implements Exception {
  const CloudSyncCryptoException(this.message);

  final String message;

  @override
  String toString() => 'CloudSyncCryptoException: $message';
}

/// A local recovery code. Only [format] and [masterKeyBytes] expose the secret.
class CloudSyncRecoveryCode {
  CloudSyncRecoveryCode._(this._masterKey);

  static const _alphabet = '0123456789ABCDEFGHJKMNPQRSTVWXYZ';
  static const _keyLength = 32;
  static const _payloadSymbols = 53;
  static final _separators = RegExp(r'[\s-]');

  final Uint8List _masterKey;

  Uint8List get masterKeyBytes => Uint8List.fromList(_masterKey);

  static CloudSyncRecoveryCode generate() {
    final random = Random.secure();
    final key = Uint8List(_keyLength);
    for (var i = 0; i < key.length; i++) {
      key[i] = random.nextInt(256);
    }
    return CloudSyncRecoveryCode._(key);
  }

  static CloudSyncRecoveryCode fromMasterKey(Uint8List masterKey) {
    if (masterKey.length != _keyLength) {
      throw const CloudSyncCryptoException('Invalid master key length');
    }
    return CloudSyncRecoveryCode._(Uint8List.fromList(masterKey));
  }

  static CloudSyncRecoveryCode parse(String input) {
    final text = input.replaceAll(_separators, '');
    const invalid = CloudSyncCryptoException('Invalid recovery code');
    if (text.length != _payloadSymbols + 1) throw invalid;

    final payload = Uint8List(_keyLength + 1);
    var byteIndex = 0;
    var pending = 0;
    var bits = 0;
    var parity = 0;
    for (var i = 0; i < text.length; i++) {
      final char = text[i];
      final symbol = char.codeUnitAt(0) <= 127
          ? _alphabet.indexOf(char.toUpperCase())
          : -1;
      if (symbol < 0) throw invalid;
      parity ^= symbol;
      if (i == _payloadSymbols) break;
      pending = (pending << 5) | symbol;
      bits += 5;
      if (bits >= 8) {
        bits -= 8;
        payload[byteIndex++] = pending >> bits;
        pending &= (1 << bits) - 1;
      }
    }

    // The final payload symbol has one zero padding bit.
    if (parity != 0 || pending != 0) throw invalid;
    final key = Uint8List.sublistView(payload, 0, _keyLength);
    if (crypto.sha256.convert(key).bytes.first != payload.last) throw invalid;
    return fromMasterKey(key);
  }

  String format() {
    final payload = [
      ..._masterKey,
      crypto.sha256.convert(_masterKey).bytes.first,
    ];
    final symbols = <int>[];
    var pending = 0;
    var bits = 0;
    for (final byte in payload) {
      pending = (pending << 8) | byte;
      bits += 8;
      while (bits >= 5) {
        bits -= 5;
        symbols.add(pending >> bits);
        pending &= (1 << bits) - 1;
      }
    }
    symbols.add(pending << (5 - bits));
    // XOR of the Base32 values detects every single-symbol substitution.
    symbols.add(symbols.reduce((parity, symbol) => parity ^ symbol));

    final formatted = StringBuffer();
    for (var i = 0; i < symbols.length; i++) {
      if (i != 0 && i % 4 == 0) formatted.write('-');
      formatted.write(_alphabet[symbols[i]]);
    }
    return formatted.toString();
  }
}

/// Account-bound credentials and the separate local encryption key.
class CloudSyncKeyMaterial {
  const CloudSyncKeyMaterial._(
    this.vaultId,
    this.authProof,
    this.dataEncKey,
    this._idKey,
  );

  static const _hkdf = DartHkdf(hmac: DartHmac(DartSha256()), outputLength: 32);
  static final _salt = utf8.encode('cxj-cloud-sync-v1');
  static final _accountHashPattern = RegExp(r'^[0-9a-f]{64}$');

  final String vaultId;
  final String authProof;
  final SecretKey dataEncKey;
  final crypto.Hmac _idKey;

  String courseEntryId(String courseKey) =>
      'c-${_idKey.convert(utf8.encode('cxj-course-id-v1:$courseKey')).toString().substring(0, 40)}';

  String workEntryId(String courseworkKey) =>
      'w-${_idKey.convert(utf8.encode('cxj-work-id-v1:$courseworkKey')).toString().substring(0, 40)}';

  static Future<CloudSyncKeyMaterial> derive({
    required Uint8List masterKey,
    required String accountHash,
  }) async {
    if (masterKey.length != CloudSyncRecoveryCode._keyLength) {
      throw const CloudSyncCryptoException('Invalid master key length');
    }
    if (!_accountHashPattern.hasMatch(accountHash)) {
      throw const CloudSyncCryptoException('Invalid account hash');
    }

    final inputKey = SecretKey(Uint8List.fromList(masterKey));
    final authKey = await _hkdf.deriveKey(
      secretKey: inputKey,
      nonce: _salt,
      info: utf8.encode('auth:$accountHash'),
    );
    final dataEncKey = await _hkdf.deriveKey(
      secretKey: inputKey,
      nonce: _salt,
      info: utf8.encode('enc:$accountHash'),
    );
    final idKey = await _hkdf.deriveKey(
      secretKey: inputKey,
      nonce: _salt,
      info: utf8.encode('id:$accountHash'),
    );
    final vaultId = crypto.sha256.convert([
      ...utf8.encode('cxj-vault-v1:'),
      ...authKey.bytes,
    ]).toString();
    final authProof = crypto.Hmac(
      crypto.sha256,
      authKey.bytes,
    ).convert(utf8.encode('cxj-proof-v1:$vaultId')).toString();
    return CloudSyncKeyMaterial._(
      vaultId,
      authProof,
      dataEncKey,
      crypto.Hmac(crypto.sha256, idKey.bytes),
    );
  }
}

class CloudSyncCrypto {
  const CloudSyncCrypto();

  static const writeProofField = 'writeProof';
  static const _version = 1;
  static const _algorithm = 'AES-256-GCM';
  static const _maxPlaintextBytes = 24 * 1024;
  static const _maxEnvelopeBytes = 32 * 1024;
  // PostgreSQL jsonb::text adds nine separator spaces to the compact JSON.
  // All five fields together take 97 ASCII bytes before ciphertext Base64.
  static const _envelopeOverhead = 97;
  // Compact active record v1: [1, proof, ...fields, (updatedAt), version].
  // Keep the expansion in the same order used to sign the ordinary object.
  static const _entryFields = [
    'id',
    'title',
    'kind',
    'course',
    'location',
    'note',
    'at',
    'done',
    'remind',
    'minutes',
  ];
  static final _cipher = DartAesGcm.with256bits(nonceLength: 12);

  Future<Map<String, Object?>> encryptManualPayload({
    required CloudSyncKeyMaterial keys,
    required String entryId,
    required bool deleted,
    required Map<String, Object?> payload,
    String? writeProof,
  }) async {
    List<int> plaintext;
    try {
      if (writeProof == null) {
        plaintext = utf8.encode(jsonEncode(payload));
      } else {
        plaintext = utf8.encode(
          jsonEncode({...payload, writeProofField: writeProof}),
        );
        if (_envelopeOverhead + _ciphertextBase64Length(plaintext.length) >
            _maxEnvelopeBytes) {
          _checkPayloadSize(utf8.encode(jsonEncode(payload)).length);
          final fields = [
            ..._entryFields,
            if (payload.containsKey('updatedAt')) 'updatedAt',
            'version',
          ];
          if (deleted ||
              fields.length != payload.length ||
              !fields.every(payload.containsKey)) {
            throw const CloudSyncCryptoException(
              'Invalid compact manual entry',
            );
          }
          plaintext = utf8.encode(
            jsonEncode([
              1,
              writeProof,
              for (final field in fields) payload[field],
            ]),
          );
        }
      }
    } on JsonUnsupportedObjectError {
      throw const CloudSyncCryptoException('Invalid manual payload JSON');
    }
    return _seal(plaintext, keys, _aad(keys.vaultId, entryId, deleted));
  }

  Future<Map<String, Object?>> decryptManualPayload({
    required CloudSyncKeyMaterial keys,
    required String entryId,
    required bool deleted,
    required Object? envelope,
  }) async {
    final cleartext = await _open(
      envelope,
      keys,
      _aad(keys.vaultId, entryId, deleted),
    );
    final payload = _decodePayload(cleartext);
    if (!deleted && payload is List) {
      final basicLength = _entryFields.length + 3;
      if ((payload.length != basicLength &&
              payload.length != basicLength + 1) ||
          payload.first is! int ||
          payload.first != 1) {
        throw const CloudSyncCryptoException('Invalid compact manual entry');
      }
      final entry = <String, Object?>{
        for (var i = 0; i < _entryFields.length; i++)
          _entryFields[i]: payload[i + 2],
        if (payload.length > basicLength)
          'updatedAt': payload[payload.length - 2],
        'version': payload.last,
      };
      _checkPayloadSize(utf8.encode(jsonEncode(entry)).length);
      return entry..[writeProofField] = payload[1];
    }
    if (payload is! Map<String, Object?>) {
      throw const CloudSyncCryptoException('Invalid manual payload JSON');
    }
    return payload;
  }

  Future<Map<String, Object?>> encryptSettingsPayload({
    required CloudSyncKeyMaterial keys,
    required String entryId,
    required int recordVersion,
    required Map<String, Object?> payload,
  }) async {
    final List<int> plaintext;
    try {
      plaintext = utf8.encode(jsonEncode(payload));
    } on JsonUnsupportedObjectError {
      throw const CloudSyncCryptoException('Invalid settings payload JSON');
    }
    return _seal(plaintext, keys, _settingsAad(keys, entryId, recordVersion));
  }

  Future<Map<String, Object?>> decryptSettingsPayload({
    required CloudSyncKeyMaterial keys,
    required String entryId,
    required int recordVersion,
    required Object? envelope,
  }) async {
    final plaintext = await _open(
      envelope,
      keys,
      _settingsAad(keys, entryId, recordVersion),
    );
    final payload = _decodePayload(plaintext);
    if (payload is! Map<String, Object?>) {
      throw const CloudSyncCryptoException('Invalid settings payload JSON');
    }
    return payload;
  }

  static Future<Map<String, Object?>> _seal(
    List<int> plaintext,
    CloudSyncKeyMaterial keys,
    List<int> aad,
  ) async {
    _checkPayloadSize(plaintext.length);
    final box = await _cipher.encrypt(
      plaintext,
      secretKey: keys.dataEncKey,
      aad: aad,
    );
    return {
      'v': _version,
      'alg': _algorithm,
      'n': base64Encode(box.nonce),
      'c': base64Encode(box.cipherText),
      't': base64Encode(box.mac.bytes),
    };
  }

  static Future<List<int>> _open(
    Object? envelope,
    CloudSyncKeyMaterial keys,
    List<int> aad,
  ) async {
    const invalid = CloudSyncCryptoException('Invalid cloud sync envelope');
    if (envelope is! Map ||
        envelope.length != 5 ||
        envelope['v'] is! int ||
        envelope['v'] != _version ||
        envelope['alg'] != _algorithm) {
      throw invalid;
    }
    final nonce = envelope['n'];
    final ciphertext = envelope['c'];
    final tag = envelope['t'];
    if (nonce is! String ||
        nonce.length != 16 ||
        ciphertext is! String ||
        tag is! String ||
        tag.length != 24) {
      throw invalid;
    }
    _checkEnvelopeSize(ciphertext.length);
    try {
      final nonceBytes = _decodeBase64(nonce);
      final ciphertextBytes = _decodeBase64(ciphertext);
      final tagBytes = _decodeBase64(tag);
      if (nonceBytes.length != 12 || tagBytes.length != 16) throw invalid;
      return await _cipher.decrypt(
        SecretBox(ciphertextBytes, nonce: nonceBytes, mac: Mac(tagBytes)),
        secretKey: keys.dataEncKey,
        aad: aad,
      );
    } on FormatException {
      throw invalid;
    } on SecretBoxAuthenticationError {
      throw const CloudSyncCryptoException('Cloud sync authentication failed');
    }
  }

  static Object? _decodePayload(List<int> cleartext) {
    try {
      return jsonDecode(utf8.decode(cleartext));
    } on FormatException {
      throw const CloudSyncCryptoException('Invalid cloud sync payload JSON');
    }
  }

  static List<int> _aad(String vaultId, String entryId, bool deleted) => utf8
      .encode('cxj-manual-v1|$vaultId|$entryId|${deleted ? 1 : 0}|$_version');

  static List<int> _settingsAad(
    CloudSyncKeyMaterial keys,
    String entryId,
    int version,
  ) => utf8.encode('cxj-setting-v1|${keys.vaultId}|$entryId|$version');

  static int _ciphertextBase64Length(int plaintextLength) =>
      4 * ((plaintextLength + 2) ~/ 3);

  static void _checkPayloadSize(int length) {
    if (length > _maxPlaintextBytes) {
      throw const CloudSyncCryptoException('Cloud sync payload exceeds 24 KiB');
    }
    _checkEnvelopeSize(_ciphertextBase64Length(length));
  }

  static void _checkEnvelopeSize(int ciphertextLength) {
    if (_envelopeOverhead + ciphertextLength > _maxEnvelopeBytes) {
      throw const CloudSyncCryptoException(
        'Cloud sync envelope exceeds 32 KiB',
      );
    }
  }

  static List<int> _decodeBase64(String text) {
    final bytes = base64Decode(text);
    if (base64Encode(bytes) != text) {
      throw const FormatException('Noncanonical Base64');
    }
    return bytes;
  }
}

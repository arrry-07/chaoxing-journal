import 'dart:convert';
import 'package:journal_core/journal_core.dart';

import '../platform/generated/files_and_backup.g.dart';

class BackupService {
  static final _api = BackupHostApi();
  static const maxEnvelopeBytes = 12 * 1024 * 1024;
  void _password(String password) {
    if (password.isEmpty || password.length > 1024) {
      throw ArgumentError('请填写备份口令（最多1024个字符）');
    }
  }

  void _envelope(String value) {
    if (value.length > maxEnvelopeBytes ||
        utf8.encode(value).length > maxEnvelopeBytes) {
      throw const FormatException('备份文件超过12 MiB上限');
    }
  }

  Future<String> encrypt(BackupSnapshot snapshot, String password) => _encrypt(
    snapshot.encode(),
    password,
    (plaintext, pass) => _api.encrypt(plaintext, pass),
  );

  Future<String> encryptRecoveryCopy(
    Map<String, Object?> recovery,
    String password,
  ) => _encrypt(
    jsonEncode(recovery),
    password,
    (plaintext, pass) => _api.encryptRecovery(plaintext, pass),
  );

  Future<String> _encrypt(
    String plaintext,
    String password,
    Future<String> Function(String plaintext, String password) invoke,
  ) async {
    _password(password);
    if (utf8.encode(plaintext).length > BackupSnapshot.maxPlaintextBytes) {
      throw const FormatException('备份数据超过8 MiB上限');
    }
    final result = await invoke(plaintext, password);
    _envelope(result);
    return result;
  }

  Future<BackupSnapshot> decrypt(String envelope, String password) async {
    _password(password);
    _envelope(envelope);
    final plaintext = await _api.decrypt(envelope, password);
    return BackupSnapshot.decode(plaintext);
  }

  Future<String?> pick() async {
    final result = await _api.pick();
    if (result != null) _envelope(result);
    return result;
  }

  Future<bool> save(String content, {required String suggestedName}) async {
    _envelope(content);
    return _api.save(content, suggestedName);
  }
}

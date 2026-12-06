import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../models/platform_channels.dart';

/// Authentication data was removed, but native cloud key cleanup failed.
class CloudSyncKeyCleanupException implements Exception {
  const CloudSyncKeyCleanupException();

  @override
  String toString() => '云同步恢复码清理未完成';
}

class SecureSessionStore {
  SecureSessionStore() : _useAndroidCloudKeys = !kIsWeb && Platform.isAndroid;

  @visibleForTesting
  SecureSessionStore.withAndroidCloudKeys() : _useAndroidCloudKeys = true;

  final bool _useAndroidCloudKeys;
  static const _androidCloudKeys = MethodChannel(
    PlatformChannels.cloudSyncKeys,
  );
  static const _storage = FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
    iOptions: IOSOptions(
      accessibility: KeychainAccessibility.first_unlock_this_device,
    ),
  );
  static const _retiredCredentialKeys = [
    'shuniZuilingSchoolUserLocalId',
    'shuniZuilingPassword',
    'shuniZuilingSchoolCode',
  ];
  static const _authenticationKeys = [
    'chaoxingAccount',
    'chaoxingPassword',
    'chaoxingDisplayName',
    'chaoxingAvatarUrl',
    ..._retiredCredentialKeys,
  ];
  static final _fallbackCloudKey =
      RegExp(r'^cloudSyncMasterKey_[0-9a-f]{64}(_alternate)?$');

  Future<void> saveChaoxingAccount({
    required String account,
    required String password,
    String? displayName,
    String? avatarUrl,
  }) async {
    await _storage.write(key: 'chaoxingAccount', value: account);
    await _storage.write(key: 'chaoxingPassword', value: password);
    if (displayName == null || displayName.trim().isEmpty) {
      await _storage.delete(key: 'chaoxingDisplayName');
    } else {
      await _storage.write(
        key: 'chaoxingDisplayName',
        value: displayName.trim(),
      );
    }
    if (avatarUrl == null || avatarUrl.trim().isEmpty) {
      await _storage.delete(key: 'chaoxingAvatarUrl');
    } else {
      await _storage.write(
        key: 'chaoxingAvatarUrl',
        value: avatarUrl.trim(),
      );
    }
  }

  Future<String?> readChaoxingAccount() async {
    // Older installations may still hold credentials for the retired provider.
    for (final key in _retiredCredentialKeys) {
      await _storage.delete(key: key);
    }
    return _storage.read(key: 'chaoxingAccount');
  }

  Future<String?> readChaoxingPassword() =>
      _storage.read(key: 'chaoxingPassword');

  Future<String?> readChaoxingDisplayName() =>
      _storage.read(key: 'chaoxingDisplayName');

  Future<String?> readChaoxingAvatarUrl() =>
      _storage.read(key: 'chaoxingAvatarUrl');

  static String _cloudSyncKey(String accountHash, bool alternate) =>
      'cloudSyncMasterKey_$accountHash${alternate ? '_alternate' : ''}';

  Future<Uint8List?> readCloudSyncMasterKey(
    String accountHash, {
    required bool alternate,
  }) async {
    final slot = _cloudSyncKey(accountHash, alternate);
    final Uint8List? bytes;
    if (_useAndroidCloudKeys) {
      bytes = await _androidCloudKeys.invokeMethod<Uint8List>('read', {
        'slot': slot,
      });
    } else {
      final raw = await _storage.read(key: slot);
      try {
        bytes = raw == null ? null : base64Decode(raw);
      } on FormatException {
        throw const FormatException('Invalid stored cloud sync key');
      }
    }
    if (bytes == null) return null;
    if (bytes.length != 32) {
      throw const FormatException('Invalid stored cloud sync key length');
    }
    return bytes;
  }

  Future<void> saveCloudSyncMasterKey(
    String accountHash,
    Uint8List key, {
    required bool alternate,
  }) async {
    final storageKey = _cloudSyncKey(accountHash, alternate);
    if (_useAndroidCloudKeys) {
      await _commitAndroidCloudKeys('write', {'slot': storageKey, 'key': key});
      return;
    }
    final encoded = base64Encode(key);
    await _storage.write(key: storageKey, value: encoded);
    if (await _storage.read(key: storageKey) != encoded) {
      throw StateError('Cloud sync key write was not confirmed');
    }
  }

  Future<void> deleteCloudSyncMasterKey(
    String accountHash, {
    required bool alternate,
  }) async {
    final storageKey = _cloudSyncKey(accountHash, alternate);
    if (_useAndroidCloudKeys) {
      await _commitAndroidCloudKeys('delete', {'slot': storageKey});
      return;
    }
    await _storage.delete(key: storageKey);
    if (await _storage.read(key: storageKey) != null) {
      throw StateError('Cloud sync key removal was not confirmed');
    }
  }

  Future<void> _commitAndroidCloudKeys(
    String method, [
    Map<String, Object>? arguments,
  ]) async {
    if (await _androidCloudKeys.invokeMethod<bool>(method, arguments) != true) {
      throw StateError('Cloud sync key storage change was not confirmed');
    }
  }

  /// WebView storage is shared across this application's verification sessions.
  /// A missing platform host or a cleanup failure must not retain credentials.
  Future<void> clearWebSession() async {
    try {
      await const MethodChannel(PlatformChannels.externalLinks)
          .invokeMethod<bool>('clearWebSession');
    } on PlatformException {
      // Logout must still remove secure storage if WebView is unavailable.
    } on MissingPluginException {
      // Desktop/test hosts have no Android verification WebView.
    }
  }

  /// Rolls authentication back without removing saved cloud recovery keys.
  Future<void> clearAuthentication() async {
    try {
      for (final key in _authenticationKeys) {
        await _storage.delete(key: key);
      }
    } finally {
      await clearWebSession();
    }
  }

  Future<void> clear() async {
    StackTrace? cloudCleanupFailure;
    try {
      for (final key in _authenticationKeys) {
        await _storage.delete(key: key);
      }
      final keys = (await _storage.readAll())
          .keys
          .where(_fallbackCloudKey.hasMatch)
          .toList();
      for (final key in keys) {
        await _storage.delete(key: key);
      }
    } finally {
      try {
        if (_useAndroidCloudKeys) await _commitAndroidCloudKeys('clear');
      } catch (_, stack) {
        cloudCleanupFailure = stack;
      } finally {
        await clearWebSession();
      }
    }
    // A credential failure takes precedence when both stores fail to clear.
    if (cloudCleanupFailure != null) {
      Error.throwWithStackTrace(
          const CloudSyncKeyCleanupException(), cloudCleanupFailure);
    }
  }
}

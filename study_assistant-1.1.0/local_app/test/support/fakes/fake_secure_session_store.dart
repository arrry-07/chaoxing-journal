import 'dart:async';
import 'dart:typed_data';

import 'package:study_assistant_mobile/src/services/secure_session_store.dart';

/// In-memory fake for [SecureSessionStore] supporting account credentials,
/// cloud sync master keys, and optional fault/gating hooks.
class FakeSecureSessionStore extends SecureSessionStore {
  FakeSecureSessionStore({
    this.account,
    this.password,
    this.displayName,
    this.avatarUrl,
    this.onSaveAccount,
    this.onClear,
    this.onClearWebSession,
  });

  String? account;
  String? password;
  String? displayName;
  String? avatarUrl;

  final Map<String, Uint8List> cloudKeys = {};
  int clearCount = 0;
  int clearAuthCount = 0;
  int clearWebSessionCount = 0;

  FutureOr<void> Function({
    required String account,
    required String password,
    String? displayName,
    String? avatarUrl,
  })?
  onSaveAccount;
  FutureOr<void> Function()? onClear;
  FutureOr<void> Function()? onClearWebSession;

  String _keySlot(String accountHash, bool alternate) =>
      '$accountHash:${alternate ? 'alt' : 'primary'}';

  @override
  Future<String?> readChaoxingAccount() async => account;

  @override
  Future<String?> readChaoxingPassword() async => password;

  @override
  Future<String?> readChaoxingDisplayName() async => displayName;

  @override
  Future<String?> readChaoxingAvatarUrl() async => avatarUrl;

  @override
  Future<void> saveChaoxingAccount({
    required String account,
    required String password,
    String? displayName,
    String? avatarUrl,
  }) async {
    this.account = account;
    this.password = password;
    this.displayName = displayName?.trim().isEmpty ?? true
        ? null
        : displayName!.trim();
    this.avatarUrl = avatarUrl?.trim().isEmpty ?? true
        ? null
        : avatarUrl!.trim();
    if (onSaveAccount != null) {
      await onSaveAccount!(
        account: account,
        password: password,
        displayName: displayName,
        avatarUrl: avatarUrl,
      );
    }
  }

  @override
  Future<Uint8List?> readCloudSyncMasterKey(
    String accountHash, {
    required bool alternate,
  }) async {
    final stored = cloudKeys[_keySlot(accountHash, alternate)];
    return stored == null ? null : Uint8List.fromList(stored);
  }

  @override
  Future<void> saveCloudSyncMasterKey(
    String accountHash,
    Uint8List key, {
    required bool alternate,
  }) async {
    cloudKeys[_keySlot(accountHash, alternate)] = Uint8List.fromList(key);
  }

  @override
  Future<void> deleteCloudSyncMasterKey(
    String accountHash, {
    required bool alternate,
  }) async {
    cloudKeys.remove(_keySlot(accountHash, alternate));
  }

  @override
  Future<void> clearWebSession() async {
    clearWebSessionCount++;
    if (onClearWebSession != null) {
      await onClearWebSession!();
    }
  }

  @override
  Future<void> clearAuthentication() async {
    clearAuthCount++;
    account = null;
    password = null;
    displayName = null;
    avatarUrl = null;
    await clearWebSession();
  }

  @override
  Future<void> clear() async {
    clearCount++;
    if (onClear != null) {
      await onClear!();
    }
    account = null;
    password = null;
    displayName = null;
    avatarUrl = null;
    cloudKeys.clear();
    await clearWebSession();
  }
}

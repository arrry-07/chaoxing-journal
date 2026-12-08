/// 校园凭据 Android 原生安全桥适配器（Pigeon 27.3.0，`useJni: false`）。
///
/// 调用方与原生宿主必须遵守的平台通道边界不变量：
/// 1. Pigeon 零手写通道：`CampusCredentialsHostApi` 走标准 `BinaryMessenger`
///    （`useJni: false`），所有生成文件受 `verify_pigeon_freshness.py` 逐字节门禁锁定。
/// 2. 前台独占暴露面：`CampusCredentialsHostApi` 仅在前台 `MainActivity` 挂载，
///    后台无界面 `FlutterEngine` 严禁注册该接口（由 `HeadlessFlutterEngineTest` 负向断言锁定）。
/// 3. 后台迁移与无界面 Worker 隔离契约（同属 P4 平台层红线）：
///    - `LegacyAssignmentNotificationMigrator` 必须在专用后台单线程 `"legacy-migrator"` 上执行；
///    - `FlutterCheckWorker` 必须在拉起引擎前完成 `claimNotificationAttempt` 认领，
///      取消/超时经 `HeadlessWorkerShutdownCoordinator` 先通知 Dart `cancel` 再有界销毁引擎，
///      且仅 `outsideWindow` 允许回滚已认领信号。
library;

import 'dart:convert';

import 'package:journal_core/journal_core.dart';

import 'generated/credentials_and_keys.g.dart';

export 'package:journal_core/journal_core.dart' show CampusCredentials;

class CampusCredentialStore {
  const CampusCredentialStore();

  static final _api = CampusCredentialsHostApi();
  static final _studentId = RegExp(r'^[A-Za-z0-9]{3,32}$');

  Future<CampusCredentials?> read() async {
    final raw = await _api.read();
    if (raw == null) return null;
    final decoded = jsonDecode(raw);
    if (decoded is! Map<String, dynamic> ||
        decoded['studentId'] is! String ||
        decoded['password'] is! String ||
        (decoded['physicsPassword'] != null &&
            decoded['physicsPassword'] is! String)) {
      throw const FormatException('校园账号记录格式错误');
    }
    final binding = CampusCredentials(
      studentId: decoded['studentId'] as String,
      password: decoded['password'] as String,
      physicsPassword: decoded['physicsPassword'] as String?,
    );
    _validate(binding);
    return binding;
  }

  Future<void> save(CampusCredentials value) async {
    _validate(value);
    final payload = jsonEncode({
      'studentId': value.studentId,
      'password': value.password,
      if (value.physicsPassword != null)
        'physicsPassword': value.physicsPassword,
    });
    if (await _api.write(payload) != true) {
      throw StateError('未确认校园账号保存');
    }
  }

  Future<void> clear() async {
    if (await _api.clear() != true) {
      throw StateError('未确认校园账号清理');
    }
  }

  static void _validate(CampusCredentials value) {
    if (!_studentId.hasMatch(value.studentId) ||
        value.password.isEmpty ||
        value.password.length > 512 ||
        (value.physicsPassword != null &&
            (value.physicsPassword!.isEmpty ||
                value.physicsPassword!.length > 512))) {
      throw const FormatException('校园学号或密码格式错误');
    }
  }
}

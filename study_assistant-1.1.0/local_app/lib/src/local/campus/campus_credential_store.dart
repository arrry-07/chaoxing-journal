import 'dart:convert';

import 'package:flutter/services.dart';

import '../../models/platform_channels.dart';

class CampusCredentials {
  const CampusCredentials({
    required this.studentId,
    required this.password,
    this.physicsPassword,
  });

  final String studentId;
  final String password;
  final String? physicsPassword;
}

class CampusCredentialStore {
  const CampusCredentialStore();

  static const _channel = MethodChannel(PlatformChannels.campusCredentials);
  static final _studentId = RegExp(r'^[A-Za-z0-9]{3,32}$');

  Future<CampusCredentials?> read() async {
    final raw = await _channel.invokeMethod<String>('read');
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
    if (await _channel.invokeMethod<bool>('write', {'payload': payload}) !=
        true) {
      throw StateError('未确认校园账号保存');
    }
  }

  Future<void> clear() async {
    if (await _channel.invokeMethod<bool>('clear') != true) {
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

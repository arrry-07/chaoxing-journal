import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'package:journal_core/journal_core.dart';

import '../platform/generated/permissions_and_links.g.dart';

enum SettingsOpenResult {
  direct,
  listFallback,
  appDetailsFallback,
  unavailable,
}

class PermissionSettingsService {
  const PermissionSettingsService();

  static final _api = PermissionsHostApi();
  static const _assignmentDeadlineChannelId = DeadlineChannelIds.assignmentV3;

  Future<SettingsOpenResult> openNotificationSettingsResult() => _openResult(
    'openNotificationSettingsResult',
    _api.openNotificationSettingsResult,
  );

  Future<SettingsOpenResult> openExactAlarmSettingsResult() => _openResult(
    'openExactAlarmSettingsResult',
    _api.openExactAlarmSettingsResult,
  );

  Future<SettingsOpenResult> openLockScreenNotificationSettingsResult() =>
      openNotificationChannelSettingsResult(_assignmentDeadlineChannelId);

  Future<SettingsOpenResult> openNotificationChannelSettingsResult(
    String channelId,
  ) {
    final normalized = channelId.trim();
    if (normalized.isEmpty) {
      return Future.value(SettingsOpenResult.unavailable);
    }
    return _openResult(
      'openNotificationChannelSettingsResult',
      () => _api.openNotificationChannelSettingsResult(normalized),
    );
  }

  Future<SettingsOpenResult> openBatterySettingsResult() =>
      _openResult('openBatterySettingsResult', _api.openBatterySettingsResult);

  Future<SettingsOpenResult> openAppSettingsResult() =>
      _openResult('openAppSettingsResult', _api.openAppSettingsResult);

  Future<SettingsOpenResult> openNotificationListenerSettingsResult() =>
      _openResult(
        'openNotificationListenerSettingsResult',
        _api.openNotificationListenerSettingsResult,
      );

  Future<bool> openNotificationSettings() =>
      _open('openNotificationSettings', _api.openNotificationSettings);

  Future<bool> openExactAlarmSettings() =>
      _open('openExactAlarmSettings', _api.openExactAlarmSettings);

  Future<bool> openLockScreenNotificationSettings() => _open(
    'openLockScreenNotificationSettings',
    _api.openLockScreenNotificationSettings,
  );

  Future<bool> openBatterySettings() =>
      _open('openBatterySettings', _api.openBatterySettings);

  Future<bool> openAppSettings() =>
      _open('openAppSettings', _api.openAppSettings);

  Future<bool> openNotificationListenerSettings() => _open(
    'openNotificationListenerSettings',
    _api.openNotificationListenerSettings,
  );

  Future<bool> isNotificationListenerEnabled() async {
    try {
      return await _api.isNotificationListenerEnabled();
    } on PlatformException catch (error) {
      debugPrint('[PermissionSettings] listenerStatus: ${error.runtimeType}');
      return false;
    } on MissingPluginException {
      return false;
    } on TypeError catch (error) {
      debugPrint('[PermissionSettings] listenerStatus: ${error.runtimeType}');
      return false;
    }
  }

  Future<bool> _open(String method, Future<bool> Function() call) async {
    try {
      return await call();
    } on PlatformException catch (error) {
      debugPrint('[PermissionSettings] $method: ${error.runtimeType}');
      return false;
    } on MissingPluginException {
      return false;
    } on TypeError catch (error) {
      debugPrint('[PermissionSettings] $method: ${error.runtimeType}');
      return false;
    }
  }

  Future<SettingsOpenResult> _openResult(
    String method,
    Future<String> Function() call,
  ) async {
    try {
      final value = await call();
      return switch (value) {
        'direct' => SettingsOpenResult.direct,
        'listFallback' => SettingsOpenResult.listFallback,
        'appDetailsFallback' => SettingsOpenResult.appDetailsFallback,
        'unavailable' => SettingsOpenResult.unavailable,
        _ => SettingsOpenResult.unavailable,
      };
    } on PlatformException catch (error) {
      debugPrint('[PermissionSettings] $method: ${error.runtimeType}');
      return SettingsOpenResult.unavailable;
    } on MissingPluginException {
      return SettingsOpenResult.unavailable;
    } on TypeError catch (error) {
      debugPrint('[PermissionSettings] $method: ${error.runtimeType}');
      return SettingsOpenResult.unavailable;
    }
  }
}

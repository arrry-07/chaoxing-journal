import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../models/deadline_channel_ids.dart';
import '../models/platform_channels.dart';

enum SettingsOpenResult {
  direct,
  listFallback,
  appDetailsFallback,
  unavailable,
}

class PermissionSettingsService {
  const PermissionSettingsService();

  static const _channel = MethodChannel(PlatformChannels.permissions);
  static const _assignmentDeadlineChannelId = DeadlineChannelIds.assignmentV3;

  Future<SettingsOpenResult> openNotificationSettingsResult() =>
      _openResult('openNotificationSettingsResult');

  Future<SettingsOpenResult> openExactAlarmSettingsResult() =>
      _openResult('openExactAlarmSettingsResult');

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
      arguments: {'channelId': normalized},
    );
  }

  Future<SettingsOpenResult> openBatterySettingsResult() =>
      _openResult('openBatterySettingsResult');

  Future<SettingsOpenResult> openAppSettingsResult() =>
      _openResult('openAppSettingsResult');

  Future<SettingsOpenResult> openNotificationListenerSettingsResult() =>
      _openResult('openNotificationListenerSettingsResult');

  Future<bool> openNotificationSettings() => _open('openNotificationSettings');

  Future<bool> openExactAlarmSettings() => _open('openExactAlarmSettings');

  Future<bool> openLockScreenNotificationSettings() =>
      _open('openLockScreenNotificationSettings');

  Future<bool> openBatterySettings() => _open('openBatterySettings');

  Future<bool> openAppSettings() => _open('openAppSettings');

  Future<bool> openNotificationListenerSettings() =>
      _open('openNotificationListenerSettings');

  Future<bool> isNotificationListenerEnabled() async {
    try {
      return await _channel
              .invokeMethod<bool>('isNotificationListenerEnabled') ??
          false;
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

  Future<bool> _open(String method) async {
    try {
      return await _channel.invokeMethod<bool>(method) ?? false;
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
    String method, {
    Object? arguments,
  }) async {
    try {
      final value = await _channel.invokeMethod<Object?>(
        method,
        arguments,
      );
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
    }
  }
}

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_assistant_mobile/src/platform/generated/permissions_and_links.g.dart';
import 'package:study_assistant_mobile/src/services/permission_settings_service.dart';

import '../support/pigeon_test_helper.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final calls = <(String, List<Object?>)>[];

  setUp(() {
    calls.clear();
  });

  tearDown(() => PigeonMockRegistry.mockPermissions(null));

  test('battery settings report each actual destination', () async {
    var response = 'appDetailsFallback';
    PigeonMockRegistry.mockPermissions((_, _) => response);
    const service = PermissionSettingsService();
    for (final entry in {
      'appDetailsFallback': SettingsOpenResult.appDetailsFallback,
      'listFallback': SettingsOpenResult.listFallback,
      'unavailable': SettingsOpenResult.unavailable,
    }.entries) {
      response = entry.key;
      expect(await service.openBatterySettingsResult(), entry.value);
    }
  });

  test(
    'structured settings calls map fixed native strings explicitly',
    () async {
      final responses = {
        'openNotificationSettingsResult': 'direct',
        'openExactAlarmSettingsResult': 'listFallback',
        'openNotificationChannelSettingsResult': 'appDetailsFallback',
        'openBatterySettingsResult': 'unavailable',
        'openAppSettingsResult': 'direct',
        'openNotificationListenerSettingsResult': 'listFallback',
      };
      PigeonMockRegistry.mockPermissions((method, args) {
        calls.add((method, args));
        return responses[method];
      });
      const service = PermissionSettingsService();

      expect(
        await service.openNotificationSettingsResult(),
        SettingsOpenResult.direct,
      );
      expect(
        await service.openExactAlarmSettingsResult(),
        SettingsOpenResult.listFallback,
      );
      expect(
        await service.openNotificationChannelSettingsResult(
          'assignment_updates',
        ),
        SettingsOpenResult.appDetailsFallback,
      );
      expect(
        await service.openBatterySettingsResult(),
        SettingsOpenResult.unavailable,
      );
      expect(await service.openAppSettingsResult(), SettingsOpenResult.direct);
      expect(
        await service.openNotificationListenerSettingsResult(),
        SettingsOpenResult.listFallback,
      );

      final channelCall = calls.singleWhere(
        (call) => call.$1 == 'openNotificationChannelSettingsResult',
      );
      expect(channelCall.$2, ['assignment_updates']);
    },
  );

  test(
    'lock screen compatibility result targets the deadline channel',
    () async {
      PigeonMockRegistry.mockPermissions((method, args) {
        calls.add((method, args));
        return 'direct';
      });
      const service = PermissionSettingsService();

      expect(
        await service.openLockScreenNotificationSettingsResult(),
        SettingsOpenResult.direct,
      );
      expect(calls.single.$2, ['assignment_deadlines_v3']);
    },
  );

  test(
    'unknown, missing, mistyped and exceptional results are unavailable',
    () async {
      const service = PermissionSettingsService();

      PigeonMockRegistry.setRawReplyHandler(
        apiName: 'PermissionsHostApi',
        methodName: 'openNotificationSettingsResult',
        codec: PermissionsHostApi.pigeonChannelCodec,
        handler: (_) => <Object?>['futureValue'],
      );
      expect(
        await service.openNotificationSettingsResult(),
        SettingsOpenResult.unavailable,
        reason: 'unknown',
      );

      PigeonMockRegistry.setRawReplyHandler(
        apiName: 'PermissionsHostApi',
        methodName: 'openNotificationSettingsResult',
        codec: PermissionsHostApi.pigeonChannelCodec,
        handler: (_) => <Object?>[null],
      );
      expect(
        await service.openNotificationSettingsResult(),
        SettingsOpenResult.unavailable,
        reason: 'missing',
      );

      PigeonMockRegistry.setRawReplyHandler(
        apiName: 'PermissionsHostApi',
        methodName: 'openNotificationSettingsResult',
        codec: PermissionsHostApi.pigeonChannelCodec,
        handler: (_) => <Object?>[false],
      );
      expect(
        await service.openNotificationSettingsResult(),
        SettingsOpenResult.unavailable,
        reason: 'mistyped',
      );

      PigeonMockRegistry.mockPermissions((_, _) {
        throw PlatformException(code: 'activity_missing');
      });
      expect(
        await service.openNotificationSettingsResult(),
        SettingsOpenResult.unavailable,
        reason: 'exception',
      );
    },
  );

  test('legacy bool methods still use the original bool channel', () async {
    PigeonMockRegistry.mockPermissions((method, args) {
      calls.add((method, args));
      if (method == 'openExactAlarmSettings') return true;
      if (method == 'openBatterySettings') return false;
      throw PlatformException(code: 'missing_setting_activity');
    });
    const service = PermissionSettingsService();

    expect(await service.openExactAlarmSettings(), isTrue);
    expect(await service.openBatterySettings(), isFalse);
    expect(await service.openNotificationSettings(), isFalse);
    expect(calls.map((call) => call.$1), [
      'openExactAlarmSettings',
      'openBatterySettings',
      'openNotificationSettings',
    ]);
  });

  test(
    'empty channel IDs fail locally without invoking the platform',
    () async {
      PigeonMockRegistry.mockPermissions((method, args) {
        calls.add((method, args));
        return 'direct';
      });
      const service = PermissionSettingsService();

      expect(
        await service.openNotificationChannelSettingsResult('  '),
        SettingsOpenResult.unavailable,
      );
      expect(calls, isEmpty);
    },
  );

  test(
    'openNotificationChannelSettingsResult forwards v3 channel id',
    () async {
      PigeonMockRegistry.mockPermissions((method, args) {
        calls.add((method, args));
        return 'direct';
      });
      const service = PermissionSettingsService();

      expect(
        await service.openNotificationChannelSettingsResult(
          'assignment_deadlines_v3',
        ),
        SettingsOpenResult.direct,
      );
      expect(calls.single.$1, 'openNotificationChannelSettingsResult');
      expect(calls.single.$2, ['assignment_deadlines_v3']);
    },
  );
}

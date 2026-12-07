import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_assistant_mobile/src/services/secure_session_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('study_assistant/external_links');
  const androidKeys = MethodChannel('study_assistant/cloud_sync_keys');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
    messenger.setMockMethodCallHandler(androidKeys, null);
  });
  for (final failCleanup in [false, true]) {
    test(
      'logout deletes credentials and requests website cleanup (native failure: $failCleanup)',
      () async {
        FlutterSecureStorage.setMockInitialValues({
          'chaoxingAccount': 'synthetic',
          'chaoxingPassword': 'synthetic-only',
        });
        final calls = <String>[];
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (call) async {
              calls.add(call.method);
              if (failCleanup) {
                throw PlatformException(code: 'web_storage_unavailable');
              }
              return true;
            });
        await SecureSessionStore().clear();
        expect(await const FlutterSecureStorage().readAll(), isEmpty);
        expect(calls, ['clearWebSession']);
      },
    );
  }

  for (final useAndroid in [false, true]) {
    test(
      'authentication rollback leaves other slots alone (Android: $useAndroid)',
      () async {
        const cloudSlots = {
          'cloudSyncMasterKey_fixture': 'opaque fixture',
          'cloudSyncMasterKey_fixture_alternate': 'opaque alternate fixture',
        };
        FlutterSecureStorage.setMockInitialValues({
          'chaoxingAccount': 'synthetic',
          'chaoxingPassword': 'fixture',
          'chaoxingDisplayName': 'fixture',
          'chaoxingAvatarUrl': 'fixture',
          'shuniZuilingSchoolUserLocalId': 'fixture',
          'shuniZuilingPassword': 'fixture',
          'shuniZuilingSchoolCode': 'fixture',
          ...cloudSlots,
        });
        final webCalls = <String>[];
        final keyCalls = <String>[];
        messenger.setMockMethodCallHandler(channel, (call) async {
          webCalls.add(call.method);
          return true;
        });
        messenger.setMockMethodCallHandler(androidKeys, (call) async {
          keyCalls.add(call.method);
          return true;
        });
        final store = useAndroid
            ? SecureSessionStore.withAndroidCloudKeys()
            : SecureSessionStore();
        await store.clearAuthentication();
        expect(await const FlutterSecureStorage().readAll(), cloudSlots);
        expect(keyCalls, isEmpty);
        expect(webCalls, ['clearWebSession']);
      },
    );
  }
}

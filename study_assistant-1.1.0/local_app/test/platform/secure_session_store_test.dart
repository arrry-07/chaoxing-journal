import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_assistant_mobile/src/services/secure_session_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'Learning account logout removes only its keys across account switch',
    () async {
      const storage = FlutterSecureStorage();
      const campusKey = 'campus_binding_v1';
      final fallbackKey = 'cloudSyncMasterKey_${'a' * 64}_alternate';
      FlutterSecureStorage.setMockInitialValues({
        'chaoxingAccount': 'fixture-A',
        'chaoxingPassword': 'fixture-password',
        'chaoxingAvatarUrl': 'fixture-avatar',
        'shuniZuilingPassword': 'fixture-retired',
        fallbackKey: 'fixture-fallback',
        campusKey: 'fixture-campus',
      });
      await SecureSessionStore().clear();
      await SecureSessionStore().saveChaoxingAccount(
        account: 'fixture-B',
        password: 'fixture-B-password',
      );
      expect(await SecureSessionStore().readChaoxingAccount(), 'fixture-B');
      expect(await storage.read(key: campusKey), 'fixture-campus');
      expect(await storage.read(key: 'chaoxingAvatarUrl'), isNull);
      expect(await storage.read(key: 'shuniZuilingPassword'), isNull);
      expect(await storage.read(key: fallbackKey), isNull);
    },
  );
}

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_assistant_mobile/src/platform/campus_credential_store.dart';

import '../support/pigeon_test_helper.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() => PigeonMockRegistry.mockCampusCredentials(null));

  test('round trips save, read, and clear over Pigeon codec', () async {
    String? stored;
    PigeonMockRegistry.mockCampusCredentials((method, args) {
      switch (method) {
        case 'read':
          return stored;
        case 'write':
          stored = args[0]! as String;
          return true;
        case 'clear':
          stored = null;
          return true;
        default:
          throw MissingPluginException(method);
      }
    });

    const store = CampusCredentialStore();
    expect(await store.read(), isNull);

    await store.save(
      const CampusCredentials(
        studentId: '20240001',
        password: 'pw',
        physicsPassword: 'phy',
      ),
    );
    final loaded = await store.read();
    expect(loaded?.studentId, '20240001');
    expect(loaded?.password, 'pw');
    expect(loaded?.physicsPassword, 'phy');

    await store.clear();
    expect(await store.read(), isNull);
  });

  test('surfaces campus_credential_storage_failed PlatformException', () async {
    PigeonMockRegistry.mockCampusCredentials((_, _) {
      throw PlatformException(code: 'campus_credential_storage_failed');
    });

    const store = CampusCredentialStore();
    await expectLater(
      store.read(),
      throwsA(
        isA<PlatformException>().having(
          (e) => e.code,
          'code',
          'campus_credential_storage_failed',
        ),
      ),
    );
  });
}

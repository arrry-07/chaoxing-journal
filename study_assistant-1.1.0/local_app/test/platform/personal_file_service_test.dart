import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:study_assistant_mobile/src/local/local_assignment_repository.dart';
import 'package:journal_core/journal_core.dart';
import 'package:study_assistant_mobile/src/platform/generated/files_and_backup.g.dart';
import 'package:study_assistant_mobile/src/services/local_notification_service.dart';
import 'package:study_assistant_mobile/src/services/secure_session_store.dart';
import '../support/pigeon_test_helper.dart';
import '../support/test_assembler.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  tearDown(() => PigeonMockRegistry.mockPersonalFiles(null));

  test('cancelled picker leaves no file association', () async {
    PigeonMockRegistry.mockPersonalFiles((_, _) => null);
    expect(await PersonalFileService().pick(), isNull);
  });
  test('file reference must be a provider content URI', () async {
    PigeonMockRegistry.mockPersonalFiles(
      (_, _) =>
          PersonalFilePickDto(label: 'sample', url: 'file:///private/sample'),
    );
    await expectLater(PersonalFileService().pick(), throwsFormatException);
    expect(await PersonalFileService().open('https://example.org'), isFalse);
  });
  test(
    'valid selected document can be opened, revoked grant returns false',
    () async {
      var available = true;
      PigeonMockRegistry.mockPersonalFiles((method, args) {
        if (method == 'pick') {
          return PersonalFilePickDto(
            label: 'sample',
            url: 'content://documents/sample',
          );
        }
        if (!available) throw PlatformException(code: 'unavailable');
        return true;
      });
      final service = PersonalFileService();
      final file = await service.pick();
      expect(file!.label, 'sample');
      expect(await service.open(file.url), isTrue);
      available = false;
      expect(await service.open(file.url), isFalse);
    },
  );

  test(
    'releaseAll returns false when the platform fails or is unavailable',
    () async {
      final service = PersonalFileService();
      PigeonMockRegistry.mockPersonalFiles((method, args) {
        expect(method, 'releaseAll');
        throw PlatformException(code: 'grant_cleanup_unavailable');
      });
      expect(await service.releaseAll(), isFalse);

      PigeonMockRegistry.mockPersonalFiles(null);
      expect(await service.releaseAll(), isFalse);
    },
  );

  test(
    'logout releases the restored account file grant through the channel',
    () async {
      const account = 'synthetic-account';
      const workId = 'cx:work:1:2:3';
      const file = PersonalLink('本机附件', 'content://documents/logout-fixture');
      FlutterSecureStorage.setMockInitialValues({
        'chaoxingAccount': account,
        'chaoxingPassword': 'synthetic-only',
      });
      addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));
      SharedPreferences.setMockInitialValues({});
      final repository = LocalAssignmentRepository();
      await repository.activateAccount(account);
      await repository.savePersonalWorkspace(
        PersonalWorkspace(
          work: {
            workId: const PersonalWork(files: [file]),
          },
        ),
        account,
      );
      final calls = <String>[];
      var grantHeld = true;
      PigeonMockRegistry.mockPersonalFiles((method, args) {
        calls.add(method);
        switch (method) {
          case 'open':
            return grantHeld && args[0] == file.url;
          case 'releaseAll':
            grantHeld = false;
            return true;
          default:
            throw MissingPluginException(method);
        }
      });
      final session = SecureSessionStore();
      final store = JournalTestHarness.createControllers(
        sessionStore: session,
        repository: repository,
        notificationService: LocalNotificationService(),
        widgetSnapshotService: FakeWidgetSnapshotService(),
        manageBackgroundSchedule: false,
      );
      addTearDown(store.dispose);
      await store.restoreSession();
      expect(store.session.account, account);
      final restoredFile = store.notebook.personal.work[workId]!.files.single;
      final service = PersonalFileService();
      expect(await service.open(restoredFile.url), isTrue);

      await store.session.logout();

      expect(store.session.isAuthenticated, isFalse);
      expect(await session.readChaoxingAccount(), isNull);
      expect(calls, ['open', 'releaseAll']);
      expect(await service.open(restoredFile.url), isFalse);
    },
  );
}

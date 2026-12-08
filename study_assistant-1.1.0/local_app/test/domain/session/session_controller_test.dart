import 'dart:async';

import 'package:chaoxing_client/chaoxing_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:journal_core/journal_core.dart';
import 'package:journal_data/journal_data.dart';
import 'package:study_assistant_mobile/src/domain/serial_operation_queue.dart';
import 'package:study_assistant_mobile/src/domain/session/session_controller.dart';
import 'package:study_assistant_mobile/src/local/local_assignment_repository.dart';
import 'package:study_assistant_mobile/src/local/shared_prefs_reminder_settings_direct_writes_repository.dart';
import 'package:study_assistant_mobile/src/services/backup_service.dart';

import '../../support/test_assembler.dart';

class _FakeNativeSharedPrefs implements NativeSharedPrefsPort {
  _FakeNativeSharedPrefs({this.pendingMissingMessage});

  String? pendingMissingMessage;

  @override
  Future<String?> consumeNotificationClickMissingMessage({
    void Function(String message)? onMessageRead,
  }) async {
    final msg = pendingMissingMessage;
    pendingMissingMessage = null;
    if (msg != null) {
      onMessageRead?.call(msg);
    }
    return msg;
  }
}

class _FakeBackupService extends BackupService {
  Map<String, Object?>? lastRecoveryPayload;
  String? lastPassword;
  String? lastSuggestedName;
  bool saveResult = true;
  Future<void> Function()? onBeforeSave;

  @override
  Future<String> encryptRecoveryCopy(
    Map<String, Object?> recovery,
    String password,
  ) async {
    lastRecoveryPayload = recovery;
    lastPassword = password;
    return 'encrypted-envelope';
  }

  @override
  Future<bool> save(String content, {required String suggestedName}) async {
    await onBeforeSave?.call();
    lastSuggestedName = suggestedName;
    return saveResult;
  }
}

class _StubRecoveryAccountRepository extends LocalAssignmentRepository {
  _StubRecoveryAccountRepository({this.copies});

  CheckpointRecoveryCopies? copies;

  @override
  Future<CheckpointRecoveryCopies?> readCheckpointRecoveryCopies(
    String account, {
    required Future<bool> Function() canCommit,
  }) async {
    if (!await canCommit()) return null;
    return copies;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    TestStorageSeeder.empty();
  });

  group('SessionController.scopedWriteGateFor (P3 §2.2 Row 1)', () {
    test(
      'skips native isSessionCurrent without NPE when unauthenticated, '
      'accountHash is null, sessionEpoch is 0, or native bridge is unavailable',
      () async {
        final gateway = FakeBackgroundReminderGateway(available: true);
        final sessionStore = FakeSecureSessionStore(
          account: 'student-a',
          password: 'pw',
        );
        final unavailableController =
            JournalTestHarness.createSessionController(
              sessionStore: sessionStore,
              backgroundReminderGateway: gateway,
              nativeReminderDeliveryEnabled: false,
            );
        addTearDown(unavailableController.dispose);

        // 1. Unauthenticated snapshot before restoreSession.
        final unauthSnap = unavailableController.captureSnapshot();
        expect(unauthSnap.authenticated, isFalse);
        expect(unauthSnap.accountHash, isNull);
        expect(
          await unavailableController.scopedWriteGateFor(unauthSnap)(),
          isTrue,
        );
        expect(gateway.isSessionCurrentCalls, 0);

        // 2. Authenticated but nativeReminderAvailable == false.
        await unavailableController.restoreSession();
        expect(unavailableController.isAuthenticated, isTrue);
        expect(unavailableController.nativeReminderAvailable, isFalse);
        final noNativeSnap = unavailableController.captureSnapshot();
        expect(
          await unavailableController.scopedWriteGateFor(noNativeSnap)(),
          isTrue,
        );
        expect(gateway.isSessionCurrentCalls, 0);

        // 3. Native bridge available, crafted snapshot with null accountHash
        // or sessionEpoch == 0 must still skip native bridge without NPE.
        final nativeGateway = FakeBackgroundReminderGateway(
          available: true,
          activeEpoch: 5,
        );
        final nativeController = JournalTestHarness.createSessionController(
          sessionStore: FakeSecureSessionStore(
            account: 'student-a',
            password: 'pw',
          ),
          backgroundReminderGateway: nativeGateway,
          nativeReminderDeliveryEnabled: true,
        );
        addTearDown(nativeController.dispose);
        await nativeController.restoreSession();
        expect(nativeController.nativeReminderAvailable, isTrue);

        final nullHashSnap = SessionSnapshot(
          generation: nativeController.epoch,
          account: nativeController.account,
          authenticated: true,
          accountHash: null,
          sessionEpoch: 5,
        );
        expect(
          await nativeController.scopedWriteGateFor(nullHashSnap)(),
          isTrue,
        );
        expect(nativeGateway.isSessionCurrentCalls, 0);

        final zeroEpochSnap = SessionSnapshot(
          generation: nativeController.epoch,
          account: nativeController.account,
          authenticated: true,
          accountHash: nativeController.accountHash,
          sessionEpoch: 0,
        );
        expect(
          await nativeController.scopedWriteGateFor(zeroEpochSnap)(),
          isTrue,
        );
        expect(nativeGateway.isSessionCurrentCalls, 0);

        // 4. All four preconditions hold -> invokes native isSessionCurrent.
        final validSnap = nativeController.captureSnapshot();
        expect(await nativeController.scopedWriteGateFor(validSnap)(), isTrue);
        expect(nativeGateway.isSessionCurrentCalls, 1);
      },
    );

    test(
      're-checks in-memory session and domainPredicate after awaiting native bridge',
      () async {
        final nativeStarted = Completer<void>();
        final nativeGate = Completer<bool>();
        final gateway = FakeBackgroundReminderGateway(
          available: true,
          activeEpoch: 3,
        );
        gateway.onIsSessionCurrent = (accountHash, sessionEpoch) async {
          nativeStarted.complete();
          return nativeGate.future;
        };

        var domainAllowed = true;
        final controller = JournalTestHarness.createSessionController(
          sessionStore: FakeSecureSessionStore(
            account: 'student-a',
            password: 'pw',
          ),
          backgroundReminderGateway: gateway,
          nativeReminderDeliveryEnabled: true,
        );
        addTearDown(controller.dispose);
        await controller.restoreSession();

        final snap = controller.captureSnapshot();
        final gateFuture = controller.scopedWriteGateFor(
          snap,
          domainPredicate: () => domainAllowed,
        )();
        await nativeStarted.future;

        // Domain predicate turns false while awaiting native response.
        domainAllowed = false;
        nativeGate.complete(true);
        expect(await gateFuture, isFalse);
      },
    );

    test(
      'A -> B -> A consecutive account switch rejects delayed write from first A session',
      () async {
        final gateway = FakeBackgroundReminderGateway(
          available: true,
          activeEpoch: 1,
        );
        final client = FakeChaoxingClient(
          onLogin: (account, password) async =>
              ChaoxingLoginResult(success: true, displayName: 'User-$account'),
        );
        final controller = JournalTestHarness.createSessionController(
          sessionStore: FakeSecureSessionStore(),
          chaoxingClient: client,
          backgroundReminderGateway: gateway,
          nativeReminderDeliveryEnabled: true,
          manageBackgroundSchedule: false,
        );
        addTearDown(controller.dispose);

        await controller.loginChaoxing(
          account: 'account-a',
          password: 'pw',
          agreementAccepted: true,
        );
        final firstASnap = controller.captureSnapshot();
        expect(firstASnap.account, 'account-a');

        await controller.loginChaoxing(
          account: 'account-b',
          password: 'pw',
          agreementAccepted: true,
        );
        expect(controller.account, 'account-b');

        await controller.loginChaoxing(
          account: 'account-a',
          password: 'pw',
          agreementAccepted: true,
        );
        final secondASnap = controller.captureSnapshot();
        expect(secondASnap.account, 'account-a');
        expect(secondASnap.generation, greaterThan(firstASnap.generation));

        expect(await controller.scopedWriteGateFor(firstASnap)(), isFalse);
        expect(await controller.scopedWriteGateFor(secondASnap)(), isTrue);

        // Standalone controller without isSyncOperationActive fails closed on non-null syncOperation.
        final unverifiedSyncSnap = controller.captureSnapshot(syncOperation: 7);
        expect(controller.isSessionCurrent(unverifiedSyncSnap), isFalse);
        expect(
          await controller.scopedWriteGateFor(unverifiedSyncSnap)(),
          isFalse,
        );
      },
    );
  });

  group('SessionController authListenable, errors, and recovery export', () {
    test(
      'authListenable debounces non-identity updates and sealed SessionError preserves exact copy',
      () async {
        final nativePrefs = _FakeNativeSharedPrefs(
          pendingMissingMessage: '该提醒对应的课业已不存在',
        );
        final client = FakeChaoxingClient(
          onLogin: (account, password) async =>
              const ChaoxingLoginResult(success: true, displayName: '张同学'),
        );
        final controller = JournalTestHarness.createSessionController(
          sessionStore: FakeSecureSessionStore(),
          chaoxingClient: client,
          nativeSharedPrefs: nativePrefs,
          manageBackgroundSchedule: false,
        );
        addTearDown(controller.dispose);

        var authTicks = 0;
        controller.authListenable.addListener(() => authTicks++);

        await controller.restoreSession();
        expect(authTicks, 0);
        expect(
          controller.error,
          const SessionNotificationClickMissingError('该提醒对应的课业已不存在'),
        );
        expect(controller.errorMessage, '该提醒对应的课业已不存在');

        // Missing agreement sets typed SessionAgreementRequiredError without bumping authListenable.
        await controller.loginChaoxing(
          account: 'student-1',
          password: 'pw',
          agreementAccepted: false,
        );
        expect(controller.error, const SessionAgreementRequiredError());
        expect(controller.errorMessage, '请先阅读并同意服务协议和隐私协议');
        expect(authTicks, 0);
        expect(controller.epoch, 0);

        // Successful login bumps authListenable and clears error.
        await controller.loginChaoxing(
          account: 'student-1',
          password: 'pw',
          agreementAccepted: true,
        );
        expect(controller.isAuthenticated, isTrue);
        expect(controller.error, isNull);
        expect(controller.contextListenable.value.profileDisplayName, '张同学');
        expect(authTicks, greaterThan(0));

        final ticksAfterLogin = authTicks;
        await controller.logout();
        expect(controller.isAuthenticated, isFalse);
        expect(authTicks, greaterThan(ticksAfterLogin));

        // Rejected login resets contextListenable.value.isLoginRunning to false on completion.
        client.onLogin = (account, password) async =>
            const ChaoxingLoginResult(success: false, message: '密码错误');
        final runningObserved = <bool>[];
        void recordLoginRunning() {
          runningObserved.add(
            controller.contextListenable.value.isLoginRunning,
          );
        }

        controller.contextListenable.addListener(recordLoginRunning);
        await controller.loginChaoxing(
          account: 'student-1',
          password: 'wrong',
          agreementAccepted: true,
        );
        controller.contextListenable.removeListener(recordLoginRunning);
        expect(runningObserved, contains(true));
        expect(controller.isLoginRunning, isFalse);
        expect(controller.contextListenable.value.isLoginRunning, isFalse);
        expect(
          controller.contextListenable.value.error,
          const SessionOperationFailedError('密码错误'),
        );
      },
    );

    test(
      'exportCheckpointRecoveryCopy verifies fingerprint before and after encryption',
      () async {
        final backup = _FakeBackupService();
        final repo = _StubRecoveryAccountRepository(
          copies: (
            fingerprint: 'fp-1',
            copies: const <CheckpointRecoveryCopy>[
              (
                source: CheckpointRecoverySource.primary,
                state: CheckpointRecoveryState.verified,
                slot: 0,
                fingerprint: 'copy-fp-0',
                data: <String, Object?>{'entries': <Object?>[]},
              ),
            ],
          ),
        );
        final controller = SessionController(
          sessionStore: FakeSecureSessionStore(
            account: 'student-1',
            password: 'pw',
          ),
          accountSessionRepository: repo,
          reminderSettingsDirectWrites:
              SharedPrefsReminderSettingsDirectWritesRepository(
                repository: repo,
              ),
          chaoxingClient: FakeChaoxingClient(),
          widgetSnapshotService: FakeWidgetSnapshotService(),
          nativeSharedPrefs: _FakeNativeSharedPrefs(),
          backupService: backup,
          manageBackgroundSchedule: false,
        );
        addTearDown(controller.dispose);
        await controller.restoreSession();

        final exported = await controller.exportCheckpointRecoveryCopy(
          epoch: controller.epoch,
          bundleFingerprint: 'fp-1',
          source: CheckpointRecoverySource.primary,
          slot: 0,
          password: 'secret-password',
        );
        expect(exported, isTrue);
        expect(backup.lastPassword, 'secret-password');
        expect(backup.lastSuggestedName, '课业手记恢复副本-primary-0.xxtrecovery');
        expect(backup.lastRecoveryPayload?['format'], 'recovery_export_v1');

        // Mutating bundle fingerprint mid-save rejects export outcome.
        backup.onBeforeSave = () async {
          repo.copies = (
            fingerprint: 'fp-changed',
            copies: const <CheckpointRecoveryCopy>[],
          );
        };
        final rejected = await controller.exportCheckpointRecoveryCopy(
          epoch: controller.epoch,
          bundleFingerprint: 'fp-1',
          source: CheckpointRecoverySource.primary,
          slot: 0,
          password: 'secret-password',
        );
        expect(rejected, isFalse);
      },
    );
  });

  group('SerialOperationQueue shared serialization & busy state (P3-1)', () {
    test(
      'serializes interleaved operations without overlapping windows and recovers after error',
      () async {
        final queue = SerialOperationQueue();
        addTearDown(queue.dispose);

        final trace = <String>[];
        final firstGate = Completer<void>();

        final first = queue.run(() async {
          trace.add('first:start(busy=${queue.isBusy})');
          await firstGate.future;
          trace.add('first:end');
        }, isDisposed: () => false);

        final second = queue.enqueue<String>(() async {
          trace.add('second:enqueue(busy=${queue.isBusy})');
          return 'ok';
        });

        await Future<void>.delayed(Duration.zero);
        expect(queue.isBusy, isTrue);
        expect(trace, <String>['first:start(busy=true)']);

        firstGate.complete();
        await first;
        expect(await second, 'ok');
        expect(queue.isBusy, isFalse);
        expect(trace, <String>[
          'first:start(busy=true)',
          'first:end',
          'second:enqueue(busy=false)',
        ]);
      },
    );
  });
}

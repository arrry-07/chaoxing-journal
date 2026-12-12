import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:journal_core/journal_core.dart';
import 'package:study_assistant_mobile/src/platform/generated/background_reminders.g.dart';
import 'package:study_assistant_mobile/src/services/background_reminder_gateway.dart';

import '../support/pigeon_test_helper.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    PigeonMockRegistry.mockBackgroundReminders((method, args) {
      throw PlatformException(
        code: 'native_failure',
        message: 'synthetic failure',
      );
    });
  });

  tearDown(() {
    PigeonMockRegistry.mockBackgroundReminders(null);
  });

  test(
    'source baselines round trip with plan state and apply payload',
    () async {
      ApplyReminderPlanRequestDto? applied;
      PigeonMockRegistry.mockBackgroundReminders((method, args) {
        if (method == 'loadPlanState') {
          return ReminderPlanStateDto(
            baselineCompleted: true,
            baselinedSources: const ['courseWork', 'classroomActivity:35'],
            knownAssignmentIds: const [],
            sentNewAssignmentIds: const [],
            pendingUpdate: false,
            mutationVersion: 0,
          );
        }
        applied = args[0] as ApplyReminderPlanRequestDto;
        return ReminderPlanApplyResultDto(
          scheduledDeadlineCount: 0,
          pendingNewCount: 0,
        );
      });
      const gateway = BackgroundReminderGateway();
      final state = await gateway.loadPlanState(
        accountHash: 'hash',
        sessionEpoch: 1,
      );
      expect(state.baselinedSources, {'courseWork', 'classroomActivity:35'});
      await gateway.applyPlan(
        accountHash: 'hash',
        sessionEpoch: 1,
        plan: AssignmentReminderPlan(
          snapshots: [],
          newEvents: [],
          deadlineEvents: [],
          knownAssignmentIds: {},
          baselineCompleted: true,
          baselinedSources: state.baselinedSources,
        ),
        completedAt: DateTime(2026, 11, 15),
        failure: null,
        syncCompleted: true,
        expectedMutationVersion: 0,
      );
      expect(
        applied!.baselinedSources,
        unorderedEquals(state.baselinedSources),
      );
    },
  );

  test('legacy native state maps baseline to course work only', () async {
    PigeonMockRegistry.mockBackgroundReminders(
      (method, args) => ReminderPlanStateDto(
        baselineCompleted: true,
        baselinedSources: null,
        knownAssignmentIds: const [],
        sentNewAssignmentIds: const [],
        pendingUpdate: false,
        mutationVersion: 0,
      ),
    );
    final state = await const BackgroundReminderGateway().loadPlanState(
      accountHash: 'hash',
      sessionEpoch: 1,
    );
    expect(state.baselinedSources, {'courseWork'});
  });

  test('explicit empty native source baseline stays empty', () async {
    PigeonMockRegistry.mockBackgroundReminders(
      (method, args) => ReminderPlanStateDto(
        baselineCompleted: true,
        baselinedSources: const [],
        knownAssignmentIds: const [],
        sentNewAssignmentIds: const [],
        pendingUpdate: false,
        mutationVersion: 0,
      ),
    );
    final state = await const BackgroundReminderGateway().loadPlanState(
      accountHash: 'hash',
      sessionEpoch: 1,
    );
    expect(state.baselinedSources, isEmpty);
  });

  test('strictVoidAllowsSuccessfulNullReply', () async {
    PigeonMockRegistry.mockBackgroundReminders((method, args) => null);
    const gateway = BackgroundReminderGateway();
    await gateway.updateSettings(
      'hash',
      1,
      const BackgroundCheckSettings(
        enabled: true,
        intervalMinutes: 240,
        notificationListenerEnabled: false,
        newAssignmentReminderEnabled: true,
        migratedFromLegacy: false,
      ),
      showDetails: false,
    );
    await gateway.markPendingUpdate(accountHash: 'hash', sessionEpoch: 1);
    await gateway.cancelAssignmentDeliveryKeepEvents(
      'hash',
      activeHash: 'hash',
      activeEpoch: 1,
      clearOldAccount: false,
    );
    await gateway.reconcileDaytimeSchedule(
      targetAt: null,
      enabled: false,
      intervalMinutes: 240,
    );
  });

  test(
    'privacy cleanup keeps the old target separate from its authorizing session',
    () async {
      final requests = <List<Object?>>[];
      PigeonMockRegistry.mockBackgroundReminders((method, args) {
        requests.add([method, ...args]);
        return method == 'clearActiveAccount' ? 10 : null;
      });
      const gateway = BackgroundReminderGateway();
      await gateway.cancelAssignmentDeliveryKeepEvents(
        'old-target',
        activeHash: 'new-active',
        activeEpoch: 9,
        clearOldAccount: true,
      );
      await gateway.verifyAnonymousReminderPrivacy();
      expect(
        await gateway.clearActiveAccount('new-active', expectedSessionEpoch: 9),
        10,
      );
      expect(requests, [
        [
          'cancelAssignmentDeliveryKeepEvents',
          'old-target',
          'new-active',
          9,
          true,
        ],
        ['cancelAssignmentDeliveryKeepEvents', null, null, 0, false],
        ['clearActiveAccount', 'new-active', 9],
      ]);
    },
  );

  test(
    'background restore can mirror settings without reconciling schedules',
    () async {
      ReminderSettingsUpdateDto? captured;
      PigeonMockRegistry.mockBackgroundReminders((method, args) {
        captured = args[0] as ReminderSettingsUpdateDto;
        return null;
      });
      await const BackgroundReminderGateway().updateSettings(
        'hash',
        1,
        const BackgroundCheckSettings(
          enabled: true,
          intervalMinutes: 240,
          notificationListenerEnabled: true,
          newAssignmentReminderEnabled: true,
          migratedFromLegacy: false,
        ),
        showDetails: false,
        reconcileSchedules: false,
      );
      expect(captured?.reconcileSchedules, isFalse);
    },
  );

  test('criticalControlsNeverSwallowNativeFailures', () async {
    const gateway = BackgroundReminderGateway();
    for (final operation in <Future<Object?> Function()>[
      () => gateway.ensureActiveAccount('hash'),
      () =>
          gateway.switchAccount(previousAccountHash: null, accountHash: 'hash'),
      () => gateway.clearActiveAccount('hash', expectedSessionEpoch: 1),
      () => gateway.markPendingUpdate(accountHash: 'hash', sessionEpoch: 1),
      () => gateway.cancelAssignmentDeliveryKeepEvents(
        'hash',
        activeHash: 'hash',
        activeEpoch: 1,
        clearOldAccount: false,
      ),
      () => gateway.reconcileDaytimeSchedule(
        targetAt: null,
        enabled: false,
        intervalMinutes: 240,
      ),
    ]) {
      await expectLater(
        operation(),
        throwsA(isA<BackgroundReminderGatewayException>()),
      );
    }
  });

  test('accountEpochMustBePositive', () async {
    const gateway = BackgroundReminderGateway();
    for (final result in <Object?>[null, 0, -1, '1']) {
      PigeonMockRegistry.mockBackgroundReminders((method, args) => result);
      await expectLater(
        gateway.ensureActiveAccount('hash'),
        throwsA(isA<BackgroundReminderGatewayException>()),
      );
      await expectLater(
        gateway.switchAccount(previousAccountHash: null, accountHash: 'hash'),
        throwsA(isA<BackgroundReminderGatewayException>()),
      );
    }
  });

  test('syncLeaseMustBeConfirmedBeforeBusinessReceivesIt', () async {
    final calls = <String>[];
    PigeonMockRegistry.mockBackgroundReminders((method, args) {
      calls.add(method);
      if (method == 'acquireSyncLease') {
        return SyncLeaseAcquisitionDto(
          acquired: true,
          waited: false,
          lastAttemptAt: null,
          lastFullSuccessAt: null,
        );
      }
      if (method == 'confirmSyncLease') return false;
      return null;
    });
    const gateway = BackgroundReminderGateway();
    await expectLater(
      gateway.acquireSyncLease(
        accountHash: 'hash',
        requestId: 'request',
        requestedAt: DateTime.now(),
      ),
      throwsA(isA<BackgroundReminderGatewayException>()),
    );
    expect(calls, [
      'acquireSyncLease',
      'confirmSyncLease',
      'cancelSyncLeaseAcquisition',
    ]);
  });

  test(
    'timedOutAcquisitionCancelsItsRequestAndNeverConfirmsLateGrant',
    () async {
      final grant = Completer<Object?>();
      final calls = <(String, List<Object?>)>[];
      PigeonMockRegistry.mockBackgroundReminders((method, args) {
        calls.add((method, args));
        if (method == 'acquireSyncLease') return grant.future;
        return null;
      });
      const gateway = BackgroundReminderGateway(
        syncLeaseTimeout: Duration(milliseconds: 1),
      );
      await expectLater(
        gateway.acquireSyncLease(
          accountHash: 'hash',
          requestId: 'late',
          requestedAt: DateTime.now(),
        ),
        throwsA(isA<BackgroundReminderGatewayException>()),
      );
      grant.complete(SyncLeaseAcquisitionDto(acquired: true, waited: false));
      await Future<void>.delayed(Duration.zero);
      expect(calls.map((call) => call.$1), [
        'acquireSyncLease',
        'cancelSyncLeaseAcquisition',
      ]);
      expect(calls.last.$2[1], 'late');
    },
  );

  test('cancellationFailureIsReportedAsUnconfirmedLeaseState', () async {
    PigeonMockRegistry.mockBackgroundReminders((method, args) {
      if (method == 'cancelWriteLeaseAcquisition') {
        throw PlatformException(code: 'cancel_failed');
      }
      if (method == 'confirmWriteLease') return false;
      return true;
    });
    const gateway = BackgroundReminderGateway();
    await expectLater(
      gateway.acquireWriteLease('owner'),
      throwsA(
        predicate((Object error) => error.toString().contains('租约状态未确认')),
      ),
    );
  });

  test('writeLeaseReentryReleasesOnlyConfirmedRequestInLifoOrder', () async {
    final acquired = <String>[];
    final released = <String>[];
    PigeonMockRegistry.mockBackgroundReminders((method, args) {
      if (method == 'acquireWriteLease') {
        acquired.add(args[1] as String);
      }
      if (method == 'releaseWriteLease') {
        released.add(args[1] as String);
        return null;
      }
      return true;
    });
    const gateway = BackgroundReminderGateway();
    expect(await gateway.acquireWriteLease('reentrant-owner'), isTrue);
    expect(await gateway.acquireWriteLease('reentrant-owner'), isTrue);
    await gateway.releaseWriteLease('reentrant-owner');
    await gateway.releaseWriteLease('reentrant-owner');
    expect(acquired.toSet(), hasLength(2));
    expect(released, acquired.reversed.toList());
  });

  test('nativeHealthFailureNeverFabricatesZeroCounts', () async {
    const gateway = BackgroundReminderGateway();
    await expectLater(
      gateway.inspectHealth(accountHash: 'hash', sessionEpoch: 1),
      throwsA(isA<BackgroundReminderGatewayException>()),
    );
    PigeonMockRegistry.mockBackgroundReminders(
      (method, args) => <String, Object?>{},
    );
    await expectLater(
      gateway.inspectHealth(accountHash: 'hash', sessionEpoch: 1),
      throwsA(isA<BackgroundReminderGatewayException>()),
    );
  });

  test('strictVoidAllowsSuccessfulNullReply', () async {
    PigeonMockRegistry.mockBackgroundReminders((method, args) => null);
    const gateway = BackgroundReminderGateway();
    await gateway.updateSettings(
      'hash',
      1,
      const BackgroundCheckSettings(
        enabled: true,
        intervalMinutes: 240,
        notificationListenerEnabled: false,
        newAssignmentReminderEnabled: true,
        migratedFromLegacy: false,
      ),
      showDetails: false,
    );
    await gateway.markPendingUpdate(accountHash: 'hash', sessionEpoch: 1);
    await gateway.cancelAssignmentDeliveryKeepEvents(
      'hash',
      activeHash: 'hash',
      activeEpoch: 1,
      clearOldAccount: false,
    );
    await gateway.reconcileDaytimeSchedule(
      targetAt: null,
      enabled: false,
      intervalMinutes: 240,
    );
  });

  test('criticalControlsSurfaceNativeFailure', () async {
    const gateway = BackgroundReminderGateway();
    for (final operation in <Future<Object?> Function()>[
      () => gateway.ensureActiveAccount('hash'),
      () =>
          gateway.switchAccount(previousAccountHash: null, accountHash: 'hash'),
      () => gateway.clearActiveAccount('hash', expectedSessionEpoch: 1),
      () => gateway.updateSettings(
        'hash',
        1,
        const BackgroundCheckSettings(
          enabled: true,
          intervalMinutes: 240,
          notificationListenerEnabled: false,
          newAssignmentReminderEnabled: true,
          migratedFromLegacy: false,
        ),
        showDetails: false,
      ),
      () => gateway.markPendingUpdate(accountHash: 'hash', sessionEpoch: 1),
      () => gateway.cancelAssignmentDeliveryKeepEvents(
        'hash',
        activeHash: 'hash',
        activeEpoch: 1,
        clearOldAccount: false,
      ),
      () => gateway.reconcileDaytimeSchedule(
        targetAt: null,
        enabled: false,
        intervalMinutes: 240,
      ),
      () => gateway.releaseSyncLease(accountHash: 'hash', requestId: 'request'),
    ]) {
      await expectLater(
        operation(),
        throwsA(isA<BackgroundReminderGatewayException>()),
      );
    }
  });

  test('accountEpochMustBePositive', () async {
    const gateway = BackgroundReminderGateway();
    for (final epoch in <Object?>[null, 0, -1, '1']) {
      PigeonMockRegistry.mockBackgroundReminders((method, args) => epoch);
      await expectLater(
        gateway.ensureActiveAccount('hash'),
        throwsA(isA<BackgroundReminderGatewayException>()),
      );
      await expectLater(
        gateway.switchAccount(previousAccountHash: null, accountHash: 'hash'),
        throwsA(isA<BackgroundReminderGatewayException>()),
      );
    }
  });

  test('nativeHealthFailureNeverFabricatesZeroCounts', () async {
    const gateway = BackgroundReminderGateway();
    await expectLater(
      gateway.inspectHealth(accountHash: 'hash', sessionEpoch: 1),
      throwsA(isA<BackgroundReminderGatewayException>()),
    );
    PigeonMockRegistry.mockBackgroundReminders(
      (method, args) => BackgroundReminderHealthDto(
        backgroundEnabled: true,
        intervalMinutes: -1,
        newAssignmentReminderEnabled: true,
        notificationListenerEnabled: false,
        notificationListenerGranted: false,
        pendingNewCount: 0,
        pendingDeadlineCount: 0,
        baselineCompleted: false,
        pendingSignalCount: 0,
        migrationPending: false,
        queryErrors: const [],
      ),
    );
    await expectLater(
      gateway.inspectHealth(accountHash: 'hash', sessionEpoch: 1),
      throwsA(isA<BackgroundReminderGatewayException>()),
    );
  });

  test('syncLeaseRequiresConfirmationAndCancelsFailedConfirmation', () async {
    final calls = <String>[];
    PigeonMockRegistry.mockBackgroundReminders((method, args) {
      calls.add(method);
      if (method == 'acquireSyncLease') {
        return SyncLeaseAcquisitionDto(acquired: true, waited: false);
      }
      if (method == 'confirmSyncLease') return false;
      return null;
    });
    const gateway = BackgroundReminderGateway();
    await expectLater(
      gateway.acquireSyncLease(
        accountHash: 'hash',
        requestId: 'request',
        requestedAt: DateTime.now(),
      ),
      throwsA(isA<BackgroundReminderGatewayException>()),
    );
    expect(calls, [
      'acquireSyncLease',
      'confirmSyncLease',
      'cancelSyncLeaseAcquisition',
    ]);
  });

  test('timedOutAcquisitionCancelsBeforeLateGrant', () async {
    final acquired = Completer<Object?>();
    final calls = <String>[];
    PigeonMockRegistry.mockBackgroundReminders((method, args) {
      calls.add(method);
      if (method == 'acquireSyncLease') return acquired.future;
      return Future<Object?>.value(null);
    });
    const gateway = BackgroundReminderGateway(
      syncLeaseTimeout: Duration(milliseconds: 10),
    );
    await expectLater(
      gateway.acquireSyncLease(
        accountHash: 'hash',
        requestId: 'timeout',
        requestedAt: DateTime.now(),
      ),
      throwsA(isA<BackgroundReminderGatewayException>()),
    );
    acquired.complete(SyncLeaseAcquisitionDto(acquired: true, waited: false));
    await Future<void>.delayed(Duration.zero);
    expect(calls, ['acquireSyncLease', 'cancelSyncLeaseAcquisition']);
  });

  test('failedAcquisitionCancellationRemainsExplicitlyUnconfirmed', () async {
    PigeonMockRegistry.mockBackgroundReminders((method, args) {
      if (method == 'acquireSyncLease') {
        return SyncLeaseAcquisitionDto(acquired: true, waited: false);
      }
      throw PlatformException(code: 'cleanup_failed');
    });
    const gateway = BackgroundReminderGateway();
    await expectLater(
      gateway.acquireSyncLease(
        accountHash: 'hash',
        requestId: 'request',
        requestedAt: DateTime.now(),
      ),
      throwsA(
        predicate<Object>(
          (error) =>
              error is BackgroundReminderGatewayException &&
              error.toString().contains('租约状态未确认'),
        ),
      ),
    );
  });

  test(
    'writeLeaseReentryReleasesExactConfirmedRequestsInReverseOrder',
    () async {
      final requests = <String>[];
      final releases = <String>[];
      PigeonMockRegistry.mockBackgroundReminders((method, args) {
        if (method == 'acquireWriteLease') {
          requests.add(args[1] as String);
          return true;
        }
        if (method == 'confirmWriteLease') {
          expect(requests, contains(args[1]));
          return true;
        }
        if (method == 'releaseWriteLease') {
          releases.add(args[1] as String);
        }
        return null;
      });
      const gateway = BackgroundReminderGateway();
      expect(await gateway.acquireWriteLease('reentrant'), isTrue);
      expect(await gateway.acquireWriteLease('reentrant'), isTrue);
      expect(requests.toSet(), hasLength(2));
      await gateway.releaseWriteLease('reentrant');
      await gateway.releaseWriteLease('reentrant');
      expect(releases, requests.reversed.toList());
      await expectLater(
        gateway.releaseWriteLease('reentrant'),
        throwsA(isA<BackgroundReminderGatewayException>()),
      );
    },
  );

  test('failedWriteReleaseKeepsRequestForRetry', () async {
    final requests = <String>[];
    var fail = true;
    PigeonMockRegistry.mockBackgroundReminders((method, args) {
      if (method == 'acquireWriteLease' || method == 'confirmWriteLease') {
        return true;
      }
      requests.add(args[1] as String);
      if (fail) throw PlatformException(code: 'release_failed');
      return null;
    });
    const gateway = BackgroundReminderGateway();
    await gateway.acquireWriteLease('retry');
    await expectLater(
      gateway.releaseWriteLease('retry'),
      throwsA(isA<BackgroundReminderGatewayException>()),
    );
    fail = false;
    await gateway.releaseWriteLease('retry');
    expect(requests, hasLength(2));
    expect(requests.first, requests.last);
  });

  test('failedWriteReleaseIsDrainedBySubsequentAcquireAndRelease', () async {
    final acquired = <String>[];
    final released = <String>[];
    var depth = 0;
    var failNextRelease = true;
    PigeonMockRegistry.mockBackgroundReminders((method, args) {
      if (method == 'acquireWriteLease') {
        acquired.add(args[1] as String);
        depth++;
        return true;
      }
      if (method == 'confirmWriteLease') return true;
      if (method == 'releaseWriteLease') {
        if (failNextRelease) {
          failNextRelease = false;
          throw PlatformException(code: 'transient_release_error');
        }
        released.add(args[1] as String);
        depth--;
        return null;
      }
      return null;
    });

    const gateway = BackgroundReminderGateway();
    expect(await gateway.acquireWriteLease('drain-owner'), isTrue);
    await expectLater(
      gateway.releaseWriteLease('drain-owner'),
      throwsA(isA<BackgroundReminderGatewayException>()),
    );
    expect(depth, 1);

    expect(await gateway.acquireWriteLease('drain-owner'), isTrue);
    expect(depth, 2);
    await gateway.releaseWriteLease('drain-owner');

    expect(
      depth,
      0,
      reason:
          'both the current lease and the previously failed lease must be drained',
    );
    expect(released.toSet(), equals(acquired.toSet()));
    await expectLater(
      gateway.releaseWriteLease('drain-owner'),
      throwsA(isA<BackgroundReminderGatewayException>()),
    );
  });

  test('failedWriteReleaseDrainsOtherPendingRequestsWhenLatestFails', () async {
    final acquired = <String>[];
    final released = <String>[];
    final failIds = <String>{};
    PigeonMockRegistry.mockBackgroundReminders((method, args) {
      if (method == 'acquireWriteLease') {
        acquired.add(args[1] as String);
        return true;
      }
      if (method == 'confirmWriteLease') return true;
      if (method == 'releaseWriteLease') {
        final id = args[1] as String;
        if (failIds.contains(id)) {
          throw PlatformException(code: 'release_failed');
        }
        released.add(id);
        return null;
      }
      return null;
    });

    const gateway = BackgroundReminderGateway();
    expect(await gateway.acquireWriteLease('partial-owner'), isTrue);
    final req1 = acquired.last;
    failIds.add(req1);
    await expectLater(
      gateway.releaseWriteLease('partial-owner'),
      throwsA(isA<BackgroundReminderGatewayException>()),
    );

    expect(await gateway.acquireWriteLease('partial-owner'), isTrue);
    final req2 = acquired.last;
    // Allow req1 to succeed now while req2 fails transiently.
    failIds
      ..clear()
      ..add(req2);
    await expectLater(
      gateway.releaseWriteLease('partial-owner'),
      throwsA(isA<BackgroundReminderGatewayException>()),
    );
    expect(released, [req1]);

    failIds.clear();
    await gateway.releaseWriteLease('partial-owner');
    expect(released, [req1, req2]);
  });

  test(
    'M6: failed releaseWriteLease schedules bounded self-healing retry without needing another write',
    () async {
      final acquired = <String>[];
      final released = <String>[];
      var failFirst = true;
      final healed = Completer<void>();
      PigeonMockRegistry.mockBackgroundReminders((method, args) {
        if (method == 'acquireWriteLease') {
          acquired.add(args[1] as String);
          return true;
        }
        if (method == 'confirmWriteLease') return true;
        if (method == 'releaseWriteLease') {
          final id = args[1] as String;
          if (failFirst) {
            failFirst = false;
            throw PlatformException(code: 'transient_release_error');
          }
          released.add(id);
          if (!healed.isCompleted) healed.complete();
          return null;
        }
        return null;
      });

      final gateway = BackgroundReminderGateway(
        writeLeaseRetryDelay: const Duration(milliseconds: 15),
      );
      addTearDown(() => gateway.cancelPendingWriteReleaseRetry('self-heal'));

      expect(await gateway.acquireWriteLease('self-heal'), isTrue);
      await expectLater(
        gateway.releaseWriteLease('self-heal'),
        throwsA(isA<BackgroundReminderGatewayException>()),
      );
      expect(released, isEmpty);

      await healed.future.timeout(const Duration(seconds: 1));
      expect(released, acquired);
    },
  );

  test('isSessionCurrent fails closed when the native call fails', () async {
    const gateway = BackgroundReminderGateway();
    expect(await gateway.isSessionCurrent('hash', 1), isFalse);
  });

  test('loadPlanState surfaces a native failure', () async {
    const gateway = BackgroundReminderGateway();
    await expectLater(
      gateway.loadPlanState(accountHash: 'hash', sessionEpoch: 1),
      throwsA(isA<BackgroundReminderGatewayException>()),
    );
  });

  test('applyPlan surfaces a native failure instead of zero counts', () async {
    const gateway = BackgroundReminderGateway();
    await expectLater(
      gateway.applyPlan(
        accountHash: 'hash',
        sessionEpoch: 1,
        plan: const AssignmentReminderPlan(
          snapshots: <AssignmentReminderSnapshot>[],
          newEvents: <AssignmentReminderEvent>[],
          deadlineEvents: <AssignmentReminderEvent>[],
          knownAssignmentIds: <String>{},
          baselineCompleted: false,
        ),
        completedAt: DateTime.utc(2026, 1, 1),
        failure: null,
        syncCompleted: false,
        expectedMutationVersion: 0,
      ),
      throwsA(isA<BackgroundReminderGatewayException>()),
    );
  });

  test('applyPlan surfaces a missing native result', () async {
    PigeonMockRegistry.mockBackgroundReminders((method, args) => null);
    const gateway = BackgroundReminderGateway();
    await expectLater(
      gateway.applyPlan(
        accountHash: 'hash',
        sessionEpoch: 1,
        plan: const AssignmentReminderPlan(
          snapshots: <AssignmentReminderSnapshot>[],
          newEvents: <AssignmentReminderEvent>[],
          deadlineEvents: <AssignmentReminderEvent>[],
          knownAssignmentIds: <String>{},
          baselineCompleted: false,
        ),
        completedAt: DateTime.utc(2026, 1, 1),
        failure: null,
        syncCompleted: false,
        expectedMutationVersion: 0,
      ),
      throwsA(isA<BackgroundReminderGatewayException>()),
    );
  });
}

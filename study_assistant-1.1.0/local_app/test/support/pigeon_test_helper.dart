import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_assistant_mobile/src/platform/generated/background_reminders.g.dart';
import 'package:study_assistant_mobile/src/platform/generated/credentials_and_keys.g.dart';
import 'package:study_assistant_mobile/src/platform/generated/files_and_backup.g.dart';
import 'package:study_assistant_mobile/src/platform/generated/interaction_and_migration.g.dart';
import 'package:study_assistant_mobile/src/platform/generated/permissions_and_links.g.dart';

/// Encodes a Pigeon HostApi wire reply onto [TestDefaultBinaryMessenger] using
/// the real generated [MessageCodec].
class PigeonMockRegistry {
  PigeonMockRegistry._();

  static const _prefix = 'dev.flutter.pigeon.study_assistant_mobile';

  static TestDefaultBinaryMessenger get _messenger =>
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  /// Registers a mock handler for a single Pigeon HostApi method channel.
  ///
  /// The [handler] receives the decoded argument list (`List<Object?>`) and
  /// returns the method's result value (or throws [PlatformException] /
  /// [MissingPluginException]). Pass `null` for [handler] to clear the mock.
  static void setMethodHandler({
    required String apiName,
    required String methodName,
    required MessageCodec<Object?> codec,
    FutureOr<Object?> Function(List<Object?> args)? handler,
  }) {
    final channelName = '$_prefix.$apiName.$methodName';
    if (handler == null) {
      _messenger.setMockMessageHandler(channelName, null);
      return;
    }
    _messenger.setMockMessageHandler(channelName, (ByteData? message) async {
      final decoded = message == null ? null : codec.decodeMessage(message);
      final args = decoded is List<Object?> ? decoded : const <Object?>[];
      try {
        final result = await handler(args);
        return codec.encodeMessage(<Object?>[result]);
      } on PlatformException catch (error) {
        return codec.encodeMessage(<Object?>[
          error.code,
          error.message,
          error.details,
        ]);
      } on MissingPluginException {
        return null;
      }
    });
  }

  /// Registers a raw message handler returning an arbitrary unencoded reply
  /// list (useful for testing malformed/null wire responses).
  static void setRawReplyHandler({
    required String apiName,
    required String methodName,
    required MessageCodec<Object?> codec,
    FutureOr<Object?> Function(List<Object?> args)? handler,
  }) {
    final channelName = '$_prefix.$apiName.$methodName';
    if (handler == null) {
      _messenger.setMockMessageHandler(channelName, null);
      return;
    }
    _messenger.setMockMessageHandler(channelName, (ByteData? message) async {
      final decoded = message == null ? null : codec.decodeMessage(message);
      final args = decoded is List<Object?> ? decoded : const <Object?>[];
      final rawReply = await handler(args);
      if (rawReply == null) return null;
      return codec.encodeMessage(rawReply);
    });
  }

  /// Registers a dispatcher across multiple methods of a single Pigeon HostApi.
  static void setApiDispatcher({
    required String apiName,
    required Iterable<String> methods,
    required MessageCodec<Object?> codec,
    FutureOr<Object?> Function(String method, List<Object?> args)? handler,
  }) {
    for (final method in methods) {
      setMethodHandler(
        apiName: apiName,
        methodName: method,
        codec: codec,
        handler: handler == null ? null : (args) => handler(method, args),
      );
    }
  }

  static void clearApi({
    required String apiName,
    required Iterable<String> methods,
  }) {
    for (final method in methods) {
      _messenger.setMockMessageHandler('$_prefix.$apiName.$method', null);
    }
  }

  // ---- Channel method manifests for clean per-API mocking & teardown ----

  static const interactionSoundMethods = ['feedback'];
  static const legacyAssignmentMigrationMethods = [
    'isMigrationComplete',
    'retireLegacyAssignments',
  ];
  static const campusCredentialsMethods = ['read', 'write', 'clear'];
  static const cloudSyncKeysMethods = ['read', 'write', 'delete', 'clear'];
  static const permissionsMethods = [
    'getAndroidSdkInt',
    'isNotificationListenerEnabled',
    'inspectNotificationHealthDetails',
    'previewNotificationChime',
    'openNotificationSettings',
    'openExactAlarmSettings',
    'openLockScreenNotificationSettings',
    'openBatterySettings',
    'openAppSettings',
    'openNotificationListenerSettings',
    'openNotificationSettingsResult',
    'openExactAlarmSettingsResult',
    'openLockScreenNotificationSettingsResult',
    'openNotificationChannelSettingsResult',
    'openBatterySettingsResult',
    'openAppSettingsResult',
    'openNotificationListenerSettingsResult',
  ];
  static const externalLinksMethods = [
    'verifySession',
    'clearWebSession',
    'inspectApk',
    'installApk',
    'openUrl',
    'openBrowser',
    'openChaoxingAssignment',
    'composeFeedbackEmail',
  ];
  static const backupMethods = [
    'encrypt',
    'encryptRecovery',
    'decrypt',
    'pick',
    'save',
  ];
  static const personalFilesMethods = ['pick', 'open', 'releaseAll'];
  static const manualAttachmentsMethods = [
    'getAttachmentRoot',
    'capturePhoto',
    'pickAttachmentFile',
    'pickImages',
    'openAttachment',
    'deleteAttachmentFiles',
    'deleteAllAttachments',
  ];
  static const backgroundRemindersMethods = [
    'ping',
    'ensureActiveAccount',
    'switchAccount',
    'rotateSessionEpoch',
    'clearActiveAccount',
    'isSessionCurrent',
    'updateSettings',
    'reconcileDaytimeSchedule',
    'acquireSyncLease',
    'confirmSyncLease',
    'cancelSyncLeaseAcquisition',
    'releaseSyncLease',
    'acquireWriteLease',
    'confirmWriteLease',
    'cancelWriteLeaseAcquisition',
    'releaseWriteLease',
    'markPendingUpdate',
    'authorizeNotificationRemoteStart',
    'loadPlanState',
    'applyPlan',
    'recordAttempt',
    'inspectHealth',
    'cancelAssignmentReminders',
    'cancelAssignmentDeliveryKeepEvents',
    'getReminderHistoryControl',
    'acquireReminderObservationContext',
    'appendReminderObservation',
    'recordReminderScheduleOutcome',
    'listReminderHistory',
    'inspectReminderSubjects',
    'beginReminderHistoryLogout',
    'finishReminderHistoryLogout',
    'enableReminderHistorySession',
    'sendTestDeadlineNotification',
  ];

  // ---- Convenience per-API wrappers ----

  static void mockInteractionSound(
    FutureOr<Object?> Function(String method, List<Object?> args)? handler,
  ) => setApiDispatcher(
    apiName: 'InteractionSoundHostApi',
    methods: interactionSoundMethods,
    codec: InteractionSoundHostApi.pigeonChannelCodec,
    handler: handler,
  );

  static void mockLegacyAssignmentMigration(
    FutureOr<Object?> Function(String method, List<Object?> args)? handler,
  ) => setApiDispatcher(
    apiName: 'LegacyAssignmentMigrationHostApi',
    methods: legacyAssignmentMigrationMethods,
    codec: LegacyAssignmentMigrationHostApi.pigeonChannelCodec,
    handler: handler,
  );

  static void mockCampusCredentials(
    FutureOr<Object?> Function(String method, List<Object?> args)? handler,
  ) => setApiDispatcher(
    apiName: 'CampusCredentialsHostApi',
    methods: campusCredentialsMethods,
    codec: CampusCredentialsHostApi.pigeonChannelCodec,
    handler: handler,
  );

  static void mockCloudSyncKeys(
    FutureOr<Object?> Function(String method, List<Object?> args)? handler,
  ) => setApiDispatcher(
    apiName: 'CloudSyncKeysHostApi',
    methods: cloudSyncKeysMethods,
    codec: CloudSyncKeysHostApi.pigeonChannelCodec,
    handler: handler,
  );

  static void mockPermissions(
    FutureOr<Object?> Function(String method, List<Object?> args)? handler,
  ) => setApiDispatcher(
    apiName: 'PermissionsHostApi',
    methods: permissionsMethods,
    codec: PermissionsHostApi.pigeonChannelCodec,
    handler: handler,
  );

  static void mockExternalLinks(
    FutureOr<Object?> Function(String method, List<Object?> args)? handler,
  ) => setApiDispatcher(
    apiName: 'ExternalLinksHostApi',
    methods: externalLinksMethods,
    codec: ExternalLinksHostApi.pigeonChannelCodec,
    handler: handler,
  );

  static void mockBackup(
    FutureOr<Object?> Function(String method, List<Object?> args)? handler,
  ) => setApiDispatcher(
    apiName: 'BackupHostApi',
    methods: backupMethods,
    codec: BackupHostApi.pigeonChannelCodec,
    handler: handler,
  );

  static void mockPersonalFiles(
    FutureOr<Object?> Function(String method, List<Object?> args)? handler,
  ) => setApiDispatcher(
    apiName: 'PersonalFilesHostApi',
    methods: personalFilesMethods,
    codec: PersonalFilesHostApi.pigeonChannelCodec,
    handler: handler,
  );

  static void mockManualAttachments(
    FutureOr<Object?> Function(String method, List<Object?> args)? handler,
  ) => setApiDispatcher(
    apiName: 'ManualAttachmentsHostApi',
    methods: manualAttachmentsMethods,
    codec: ManualAttachmentsHostApi.pigeonChannelCodec,
    handler: handler,
  );

  static void mockBackgroundReminders(
    FutureOr<Object?> Function(String method, List<Object?> args)? handler,
  ) => setApiDispatcher(
    apiName: 'BackgroundRemindersHostApi',
    methods: backgroundRemindersMethods,
    codec: BackgroundRemindersHostApi.pigeonChannelCodec,
    handler: handler,
  );
}

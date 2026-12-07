import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:journal_core/journal_core.dart';

import 'src/app/journal_binding.dart';
import 'src/navigation/app_router.dart';
import 'src/services/app_log_recorder.dart';
import 'src/services/assignment_store.dart';
import 'src/services/background_reminder_gateway.dart';
import 'src/services/campus_store.dart';
import 'src/services/interaction_feedback_service.dart';
import 'src/services/local_notification_service.dart';
import 'src/services/reminder_rule_store.dart';
import 'src/services/secure_session_store.dart';
import 'src/services/widget_snapshot_service.dart';

export 'src/navigation/app_router.dart' show StudyAssistantApp;

Future<void> main() async {
  JournalBinding.ensureInitialized();
  _installAppLogHandlers(AppLogRecorder.foreground);
  LicenseRegistry.addLicense(() async* {
    for (final entry in const {
      'HY': 'assets/licenses/HY.txt',
      'lpinyin': 'assets/licenses/lpinyin.txt',
      'CSUSTKit': 'assets/licenses/CSUSTKit.txt',
      'CSUSTPlanet': 'assets/licenses/CSUSTPlanet.txt',
      'fast_gbk': 'assets/licenses/fast_gbk.txt',
      'html': 'assets/licenses/html.txt',
      'xuexitong-cli': 'assets/licenses/xuexitong-cli.txt',
      'LXGW WenKai Screen / 霞鹜文楷': 'assets/type/OFL-WenKai.txt',
    }.entries) {
      yield LicenseEntryWithLineBreaks([
        entry.key,
      ], await rootBundle.loadString(entry.value));
    }
  });
  final sessionStore = SecureSessionStore();
  final notificationService = LocalNotificationService();
  final widgetSnapshotService = WidgetSnapshotService();
  final reminderRuleStore = ReminderRuleStore();

  final assignmentStore = AssignmentStore(
    sessionStore: sessionStore,
    notificationService: notificationService,
    cancelCampusDetails: notificationService.cancelCampusDetails,
    widgetSnapshotService: widgetSnapshotService,
    reminderRuleStore: reminderRuleStore,
    reminderHistoryEnabled: true,
    nativeReminderDeliveryEnabled: true,
  );
  InteractionFeedback.systemClickPrefs = () => assignmentStore.display;
  final campusStore = CampusStore(
    writeNotifications: (events, {required clearVisible}) =>
        notificationService.rescheduleCampus(
          events,
          clearVisible: clearVisible,
          courseworkOffsets: assignmentStore.isAuthenticated
              ? assignmentStore.reminderOffsetsMinutes
              : null,
        ),
  );

  await launchRestoredApp(
    assignmentStore,
    () {
      runApp(
        StudyAssistantApp(
          assignmentStore: assignmentStore,
          notificationService: notificationService,
          campusStore: campusStore,
        ),
      );
    },
    startupTasks: [
      () => initializeDateFormatting('zh_CN'),
      notificationService.initializeSafely,
      campusStore.restore,
    ],
  );
}

void _installAppLogHandlers(AppLogRecorder recorder) {
  assignmentStoreLogWarning = (tag, code, message, stackTrace) {
    unawaited(
      recorder.recordWarning(
        tag: tag,
        code: code,
        message: message,
        stackTrace: stackTrace,
      ),
    );
  };

  final previousFlutterHandler = FlutterError.onError;
  FlutterError.onError = (details) {
    unawaited(
      recorder.recordError(
        tag: 'flutter',
        code: details.exception.runtimeType.toString(),
        message: 'Unhandled Flutter framework error',
        stackTrace: details.stack,
      ),
    );
    previousFlutterHandler?.call(details);
  };

  final dispatcher = PlatformDispatcher.instance;
  final previousPlatformHandler = dispatcher.onError;
  dispatcher.onError = (error, stack) {
    unawaited(
      recorder.recordError(
        tag: 'platform',
        code: error.runtimeType.toString(),
        message: 'Unhandled platform error',
        stackTrace: stack,
      ),
    );
    return previousPlatformHandler?.call(error, stack) ?? false;
  };
}

/// Notification navigation must not observe an empty, unrestored snapshot.
/// Independent startup tasks run in parallel with session restore, and all
/// complete before [launch] mounts the app.
Future<void> launchRestoredApp(
  AssignmentStore store,
  VoidCallback launch, {
  List<Future<void> Function()> startupTasks = const [],
}) async {
  if (startupTasks.isEmpty) {
    await store.restoreSession();
  } else {
    await Future.wait<void>([
      for (final task in startupTasks) task(),
      store.restoreSession(),
    ]);
  }
  launch();
}

@pragma('vm:entry-point')
Future<void> backgroundMain() async {
  WidgetsFlutterBinding.ensureInitialized();
  final recorder = AppLogRecorder(background: true);
  _installAppLogHandlers(recorder);
  const channel = MethodChannel(PlatformChannels.backgroundWorker);
  AssignmentStore? activeStore;
  var cancelled = false;

  Future<void> finish(Map<String, Object?> result) async {
    // The native worker can destroy this engine immediately after completion.
    // Bound the wait so local diagnostic IO cannot hold up the result.
    await recorder.flush().timeout(
      const Duration(milliseconds: 250),
      onTimeout: () {},
    );
    if (!cancelled) await channel.invokeMethod<void>('finished', result);
  }

  Future<void> run(Map<Object?, Object?> arguments) async {
    await initializeDateFormatting('zh_CN');
    final notificationService = LocalNotificationService();
    final expectedAccount = arguments['accountHash'] as String?;
    final expectedEpoch = (arguments['sessionEpoch'] as num?)?.toInt();
    final claimToken = arguments['claimToken'] as String?;
    final workerId = arguments['workerId'] as String?;
    final remoteStart =
        expectedAccount != null &&
            expectedEpoch != null &&
            expectedEpoch > 0 &&
            claimToken != null &&
            claimToken.isNotEmpty &&
            workerId != null &&
            workerId.isNotEmpty
        ? NotificationRemoteStartContext(
            accountHash: expectedAccount,
            sessionEpoch: expectedEpoch,
            claimToken: claimToken,
            workerId: workerId,
          )
        : null;
    final store = AssignmentStore(
      sessionStore: SecureSessionStore(),
      notificationService: notificationService,
      widgetSnapshotService: WidgetSnapshotService(),
      reminderRuleStore: ReminderRuleStore(),
      manageBackgroundSchedule: false,
      nativeLeaseOwner: arguments['leaseOwner'] as String?,
      notificationRemoteStart: remoteStart,
      backgroundSignalVersion: (arguments['signalVersion'] as num?)?.toInt(),
      reminderHistoryEnabled: true,
      nativeReminderDeliveryEnabled: true,
      logRecorder: recorder,
    );
    activeStore = store;
    try {
      await store.restoreSession();
      if (cancelled) return;
      if (expectedAccount != null && expectedAccount != store.accountHash) {
        await finish({
          'success': false,
          'skipped': true,
          'nextTargetAt': null,
          'message': '后台任务所属账号已变化，已拒绝旧账号结果',
        });
        return;
      }
      final reason = arguments['reason'] as String?;
      final trigger = switch (reason) {
        'daytime' => BackgroundSyncTrigger.daytime,
        'notification_signal' => BackgroundSyncTrigger.notificationSignal,
        _ => BackgroundSyncTrigger.daytime,
      };
      final result = await store.runBackgroundAutomaticCheck(trigger);
      if (cancelled) return;
      await finish({
        'success': result.success,
        'skipped': result.skipped,
        'nextTargetAt': result.nextTargetAt?.millisecondsSinceEpoch,
        'message': result.message,
        'skipReason': result.skipReason,
        'remoteReadInvoked': result.remoteReadInvoked,
      });
    } catch (error, stack) {
      unawaited(
        recorder.recordError(
          tag: 'background',
          code: 'worker_failed',
          message: 'Background check worker failed',
          stackTrace: stack,
        ),
      );
      if (!cancelled) {
        await finish({
          'success': false,
          'skipped': false,
          'nextTargetAt': null,
          'message': error.toString(),
        });
      }
    } finally {
      activeStore = null;
      store.dispose();
    }
  }

  channel.setMethodCallHandler((call) async {
    switch (call.method) {
      case 'run':
        final arguments =
            (call.arguments as Map<Object?, Object?>?) ?? const {};
        unawaited(run(arguments));
        return null;
      case 'cancel':
        cancelled = true;
        activeStore?.cancelSynchronization();
        return null;
      default:
        throw MissingPluginException('未知后台任务 ${call.method}');
    }
  });
  await channel.invokeMethod<void>('ready');
}

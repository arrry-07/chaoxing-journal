import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:journal_core/journal_core.dart';

import 'src/app/journal_binding.dart';
import 'src/demo/demo_data_catalog.dart';
import 'src/demo/demo_fakes.dart';
import 'src/demo/demo_memory_storage.dart';
import 'src/navigation/app_router.dart';
import 'src/services/app_log_recorder.dart';
import 'src/services/app_update_controller.dart';
import 'src/services/app_update_service.dart';
import 'src/services/assignment_store.dart';
import 'src/services/background_reminder_gateway.dart';
import 'src/services/backup_service.dart';
import 'src/services/campus_store.dart';
import 'src/services/external_link_service.dart';
import 'src/services/feedback_submission_service.dart';
import 'src/services/interaction_feedback_service.dart';
import 'src/services/local_notification_service.dart';
import 'src/services/permission_settings_service.dart';
import 'src/services/reminder_rule_store.dart';
import 'src/services/secure_session_store.dart';
import 'src/services/widget_snapshot_service.dart';

export 'src/navigation/app_router.dart' show StudyAssistantApp;

/// Offline demo runtime dependencies assembled solely when `DEMO_MODE=true`
/// or invoked from tests verifying the demo bootstrap path.
class DemoAppContext {
  const DemoAppContext({
    required this.scenario,
    required this.assignmentStore,
    required this.notificationService,
    required this.campusStore,
    required this.updateController,
    required this.permissionSettingsService,
    required this.backupService,
    required this.updateService,
    required this.externalLinkService,
    required this.feedbackSubmissionService,
    required this.feedbackDiagnosticsLoader,
  });

  final DemoScenarioData scenario;
  final AssignmentStore assignmentStore;
  final DemoNotificationService notificationService;
  final CampusStore campusStore;
  final AppUpdateController updateController;
  final PermissionSettingsService permissionSettingsService;
  final BackupService backupService;
  final AppUpdateService updateService;
  final ExternalLinkService externalLinkService;
  final FeedbackSubmissionService feedbackSubmissionService;
  final Future<AppLogBundle> Function() feedbackDiagnosticsLoader;

  void dispose() {
    feedbackSubmissionService.dispose();
    updateController.dispose();
    campusStore.dispose();
    assignmentStore.dispose();
  }
}

/// Switches process-local preferences to isolated in-memory storage and wires
/// zero-network, zero-native fakes before restoring [scenario].
Future<DemoAppContext> assembleDemoAppContext(
  DemoScenario scenario, {
  JournalThemeMode? themeModeOverride,
}) async {
  final data = await DemoDataCatalog.buildScenario(scenario);
  resetDemoMemoryPreferences(
    data.buildInitialPrefs(themeModeOverride: themeModeOverride),
  );
  var activeNow =
      data.syncReport?.lastFullSuccessAt ?? data.lastSyncAt ?? data.clockNow;
  DateTime clock() => activeNow;

  final sessionStore = DemoSecureSessionStore(
    account: data.authenticated ? data.account : null,
    password: data.authenticated ? data.password : null,
    displayName: data.authenticated ? data.displayName : null,
  );
  if (data.authenticated &&
      data.accountHash != null &&
      data.cloudSyncMasterKey != null) {
    sessionStore.seedPrimaryCloudKey(
      data.accountHash!,
      data.cloudSyncMasterKey!,
    );
  }
  final notificationService = DemoNotificationService(clock: clock);
  final widgetSnapshotService = DemoWidgetSnapshotService(clock: clock);
  final backgroundGateway = DemoBackgroundReminderGateway(
    clockNow: data.clockNow,
  );
  final chaoxingClient = DemoChaoxingClient(
    clock: clock,
    assignments: data.assignments,
    notices: data.notices?.items ?? const [],
    chapters: data.chapters,
  );
  final cloudTransport = DemoCloudSyncTransport(
    isConfigured: data.cloudSyncEnabled,
  );
  final logRecorder = DemoAppLogRecorder(clock: clock);
  final assignmentStore = AssignmentStore(
    sessionStore: sessionStore,
    notificationService: notificationService,
    cancelCampusDetails: notificationService.cancelCampusDetails,
    widgetSnapshotService: widgetSnapshotService,
    personalFileService: const DemoPersonalFileService(),
    manualAttachmentService: DemoManualAttachmentService(),
    chaoxingClient: chaoxingClient,
    reminderRuleStore: ReminderRuleStore(),
    backgroundReminderGateway: backgroundGateway,
    manageBackgroundSchedule: false,
    reminderHistoryEnabled: false,
    nativeReminderDeliveryEnabled: false,
    logRecorder: logRecorder,
    clock: clock,
    cloudSyncTransport: cloudTransport,
    cloudSettingsTransport: cloudTransport,
  );
  final campusStore = CampusStore(
    credentials: DemoCampusCredentialStore(credentials: data.campusCredentials),
    createHttp: () => DemoCampusHttp(clock: clock),
    writeNotifications: (_, {required clearVisible}) async {},
    clock: clock,
  );

  await initializeDateFormatting('zh_CN');
  await assignmentStore.restoreSession();
  if (data.authenticated && data.account != null) {
    if (data.courses.isNotEmpty) {
      await assignmentStore.repository.saveCourses(
        data.courses,
        account: data.account,
      );
    }
    if (data.assignments.isNotEmpty) {
      await assignmentStore.repository.mergeAndSave(data.assignments);
    }
    if (data.pinnedIds.isNotEmpty) {
      await assignmentStore.repository.savePinnedIds(
        data.pinnedIds,
        data.account!,
      );
    }
    if (data.notices != null) {
      await assignmentStore.repository.saveCourseNotices(
        data.notices!,
        data.account!,
      );
    }
    if (data.chapters != null) {
      await assignmentStore.repository.saveCourseChapters(
        data.chapters!,
        data.account!,
      );
    }
    activeNow = data.clockNow;
    await assignmentStore.restoreSession();
  }
  activeNow = data.clockNow;
  await campusStore.restore();

  final updateService = DemoAppUpdateService(now: clock);
  final externalLinkService = DemoExternalLinkService();
  final feedbackSubmissionService = DemoFeedbackSubmissionService();
  final updateController = DemoAppUpdateController(
    service: updateService,
    links: externalLinkService,
  );
  return DemoAppContext(
    scenario: data,
    assignmentStore: assignmentStore,
    notificationService: notificationService,
    campusStore: campusStore,
    updateController: updateController,
    permissionSettingsService: const DemoPermissionSettingsService(),
    backupService: DemoBackupService(),
    updateService: updateService,
    externalLinkService: externalLinkService,
    feedbackSubmissionService: feedbackSubmissionService,
    feedbackDiagnosticsLoader: () => logRecorder.exportRecentBundle(),
  );
}

void _registerBundledLicenses() {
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
}

Future<void> _runDemoApp() async {
  _registerBundledLicenses();
  final demo = await assembleDemoAppContext(DemoScenario.fullMixedTimeline);
  InteractionFeedback.systemClickPrefs = () => demo.assignmentStore.display;
  runApp(
    StudyAssistantApp(
      assignmentStore: demo.assignmentStore,
      notificationService: demo.notificationService,
      campusStore: demo.campusStore,
      updateController: demo.updateController,
      clock: () => demo.scenario.clockNow,
      permissionSettingsService: demo.permissionSettingsService,
      backupService: demo.backupService,
      updateService: demo.updateService,
      externalLinkService: demo.externalLinkService,
      feedbackSubmissionService: demo.feedbackSubmissionService,
      feedbackDiagnosticsLoader: demo.feedbackDiagnosticsLoader,
    ),
  );
}

Future<void> main() async {
  JournalBinding.ensureInitialized();
  if (BuildEnvConfig.demoMode) {
    await _runDemoApp();
    return;
  }
  _installAppLogHandlers(AppLogRecorder.foreground);
  _registerBundledLicenses();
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
  // In-memory SharedPreferences isolation only applies to the UI isolate.
  // Short-circuit background engines before touching storage or native channels.
  if (BuildEnvConfig.demoMode) return;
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

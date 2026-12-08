import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:journal_core/journal_core.dart';

import 'src/app/journal_binding.dart';
import 'src/bootstrap/journal_bootstrap.dart';
import 'src/demo/demo_data_catalog.dart';
import 'src/demo/demo_fakes.dart';
import 'src/demo/demo_memory_storage.dart';
import 'src/domain/domain_warning_logger.dart';
import 'src/domain/scope/journal_scope.dart';
import 'src/navigation/app_router.dart';
import 'src/platform/generated/background_worker.g.dart';
import 'src/services/background_reminder_gateway.dart';
import 'src/services/interaction_feedback_service.dart';
import 'src/services/local_notification_service.dart';
import 'src/services/secure_session_store.dart';
import 'src/services/widget_snapshot_service.dart';

export 'src/navigation/app_router.dart' show StudyAssistantApp;

/// Offline demo runtime dependencies assembled solely when `DEMO_MODE=true`
/// or invoked from tests verifying the demo bootstrap path.
class DemoAppContext {
  const DemoAppContext({
    required this.scenario,
    required this.controllers,
    required this.notificationService,
    required this.campusController,
    required this.updateController,
    required this.permissionSettingsService,
    required this.backupService,
    required this.updateService,
    required this.externalLinkService,
    required this.feedbackSubmissionService,
    required this.feedbackDiagnosticsLoader,
  });

  final DemoScenarioData scenario;
  final JournalControllers controllers;
  JournalScopeData get scope => controllers;
  final DemoNotificationService notificationService;
  final CampusController campusController;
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
    campusController.dispose();
    controllers.dispose();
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
  final (:controllers, :repository) = assembleLocalJournalControllers(
    sessionStore: sessionStore,
    notificationService: notificationService,
    cancelCampusDetails: notificationService.cancelCampusDetails,
    widgetSnapshotService: widgetSnapshotService,
    personalFileService: const DemoPersonalFileService(),
    manualAttachmentService: DemoManualAttachmentService(),
    chaoxingClient: chaoxingClient,
    backgroundReminderGateway: backgroundGateway,
    manageBackgroundSchedule: false,
    reminderHistoryEnabled: false,
    nativeReminderDeliveryEnabled: false,
    logRecorder: logRecorder,
    clock: clock,
    cloudSyncTransport: cloudTransport,
    cloudSettingsTransport: cloudTransport,
  );
  final campusController = createLocalCampusController(
    credentials: DemoCampusCredentialStore(credentials: data.campusCredentials),
    createHttp: () => DemoCampusHttp(clock: clock),
    writeNotifications: (_, {required clearVisible}) async {},
    clock: clock,
  );

  await initializeDateFormatting('zh_CN');
  await controllers.restoreSession();
  if (data.authenticated && data.account != null) {
    if (data.courses.isNotEmpty) {
      await repository.saveCourses(data.courses, account: data.account);
    }
    if (data.assignments.isNotEmpty) {
      await repository.mergeAndSave(data.assignments);
    }
    if (data.pinnedIds.isNotEmpty) {
      await repository.savePinnedIds(data.pinnedIds, data.account!);
    }
    if (data.notices != null) {
      await repository.saveCourseNotices(data.notices!, data.account!);
    }
    if (data.chapters != null) {
      await repository.saveCourseChapters(data.chapters!, data.account!);
    }
    activeNow = data.clockNow;
    await controllers.restoreSession();
  }
  activeNow = data.clockNow;
  await campusController.restore();

  final updateService = DemoAppUpdateService(now: clock);
  final externalLinkService = DemoExternalLinkService();
  final feedbackSubmissionService = DemoFeedbackSubmissionService();
  final updateController = DemoAppUpdateController(
    service: updateService,
    links: externalLinkService,
    ignoredVersionStore: controllers.display,
  );
  return DemoAppContext(
    scenario: data,
    controllers: controllers,
    notificationService: notificationService,
    campusController: campusController,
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
  InteractionFeedback.systemClickPrefs = () => demo.controllers.display.display;
  runApp(
    StudyAssistantApp(
      scope: demo.scope,
      notificationService: demo.notificationService,
      campusController: demo.campusController,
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

  final controllers = createLocalJournalControllers(
    sessionStore: sessionStore,
    notificationService: notificationService,
    cancelCampusDetails: notificationService.cancelCampusDetails,
    widgetSnapshotService: widgetSnapshotService,
    reminderHistoryEnabled: true,
    nativeReminderDeliveryEnabled: true,
  );
  InteractionFeedback.systemClickPrefs = () => controllers.display.display;
  final campusController = createLocalCampusController(
    writeNotifications: (events, {required clearVisible}) =>
        notificationService.rescheduleCampus(
          events,
          clearVisible: clearVisible,
          courseworkOffsets: controllers.session.isAuthenticated
              ? controllers.reminders.reminderOffsetsMinutes
              : null,
        ),
  );

  await launchRestoredApp(
    controllers,
    () {
      runApp(
        StudyAssistantApp(
          scope: controllers,
          notificationService: notificationService,
          campusController: campusController,
        ),
      );
    },
    startupTasks: [
      () => initializeDateFormatting('zh_CN'),
      notificationService.initializeSafely,
      campusController.restore,
    ],
  );
}

void _installAppLogHandlers(AppLogRecorder recorder) {
  journalDomainLogWarning = (tag, code, message, stackTrace) {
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
  JournalControllers controllers,
  VoidCallback launch, {
  List<Future<void> Function()> startupTasks = const [],
}) async {
  if (startupTasks.isEmpty) {
    await controllers.restoreSession();
  } else {
    await Future.wait<void>([
      for (final task in startupTasks) task(),
      controllers.restoreSession(),
    ]);
  }
  launch();
}

class _BackgroundWorkerHandler implements BackgroundWorkerFlutterApi {
  const _BackgroundWorkerHandler({required this.onRun, required this.onCancel});

  final void Function(BackgroundWorkPayloadDto payload) onRun;
  final VoidCallback onCancel;

  @override
  void run(BackgroundWorkPayloadDto payload) => onRun(payload);

  @override
  void cancel() => onCancel();
}

@pragma('vm:entry-point')
Future<void> backgroundMain() async {
  // In-memory SharedPreferences isolation only applies to the UI isolate.
  // Short-circuit background engines before touching storage or native channels.
  if (BuildEnvConfig.demoMode) return;
  WidgetsFlutterBinding.ensureInitialized();
  final recorder = AppLogRecorder(background: true);
  _installAppLogHandlers(recorder);
  final hostApi = BackgroundWorkerHostApi();
  JournalControllers? activeControllers;
  var cancelled = false;

  Future<void> finish(BackgroundWorkResultDto result) async {
    // The native worker can destroy this engine immediately after completion.
    // Bound the wait so local diagnostic IO cannot hold up the result.
    await recorder.flush().timeout(
      const Duration(milliseconds: 250),
      onTimeout: () {},
    );
    if (!cancelled) await hostApi.finished(result);
  }

  Future<void> run(BackgroundWorkPayloadDto payload) async {
    await initializeDateFormatting('zh_CN');
    final notificationService = LocalNotificationService();
    final expectedAccount = payload.accountHash;
    final expectedEpoch = payload.sessionEpoch;
    final claimToken = payload.claimToken;
    final workerId = payload.workerId;
    final remoteStart =
        expectedAccount.isNotEmpty &&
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
    final controllers = createLocalJournalControllers(
      sessionStore: SecureSessionStore(),
      notificationService: notificationService,
      widgetSnapshotService: WidgetSnapshotService(),
      manageBackgroundSchedule: false,
      nativeLeaseOwner: payload.leaseOwner,
      notificationRemoteStart: remoteStart,
      backgroundSignalVersion: payload.signalVersion,
      reminderHistoryEnabled: true,
      nativeReminderDeliveryEnabled: true,
      logRecorder: recorder,
    );
    activeControllers = controllers;
    try {
      await controllers.restoreSession();
      if (cancelled) return;
      if (expectedAccount.isNotEmpty &&
          expectedAccount != controllers.session.accountHash) {
        await finish(
          BackgroundWorkResultDto(
            success: false,
            skipped: true,
            nextTargetAt: null,
            message: '后台任务所属账号已变化，已拒绝旧账号结果',
            remoteReadInvoked: false,
          ),
        );
        return;
      }
      final trigger = switch (payload.reason) {
        'daytime' => BackgroundSyncTrigger.daytime,
        'notification_signal' => BackgroundSyncTrigger.notificationSignal,
        _ => BackgroundSyncTrigger.daytime,
      };
      final result = await controllers.runBackgroundAutomaticCheck(trigger);
      if (cancelled) return;
      await finish(
        BackgroundWorkResultDto(
          success: result.success,
          skipped: result.skipped,
          nextTargetAt: result.nextTargetAt?.millisecondsSinceEpoch,
          message: result.message,
          skipReason: result.skipReason,
          remoteReadInvoked: result.remoteReadInvoked,
        ),
      );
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
        await finish(
          BackgroundWorkResultDto(
            success: false,
            skipped: false,
            nextTargetAt: null,
            message: error.toString(),
            remoteReadInvoked: false,
          ),
        );
      }
    } finally {
      activeControllers = null;
      controllers.dispose();
    }
  }

  BackgroundWorkerFlutterApi.setUp(
    _BackgroundWorkerHandler(
      onRun: (payload) => unawaited(run(payload)),
      onCancel: () {
        cancelled = true;
        activeControllers?.cancelSynchronization();
      },
    ),
  );
  await hostApi.ready();
}

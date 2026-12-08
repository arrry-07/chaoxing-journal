/// 面向 `features/` 与 `domain/` 的平台能力与外部服务受控导出入口。
///
/// 平台通道与后台执行核心不变量：
/// 1. 全仓 11 条 Android 平台通道 / 88 个方法已全部经 `pigeon: 27.3.0`（`useJni: false`）
///    生成强类型 Dart/Kotlin 契约，禁止新增手写 `MethodChannel`。
/// 2. 前后台挂载分离：`CampusCredentialsHostApi` 及前台 Activity 相关桥接仅在前台宿主注册；
///    无界面 `backgroundMain` 仅暴露 `BackgroundRemindersHostApi`、`BackgroundWorkerHostApi`/`FlutterApi`
///    与 `CloudSyncKeysHostApi`。
/// 3. 后台作业与迁移线程边界：`LegacyAssignmentNotificationMigrator` 固定运行于 `"legacy-migrator"`
///    专用线程；`FlutterCheckWorker` 执行引擎前信号认领、`HeadlessWorkerShutdownCoordinator`
///    先取消后销毁，且仅 `outsideWindow` 回滚认领记录。
library;

export '../update/app_update_controller.dart'
    show IgnoredUpdateVersionStore, InMemoryIgnoredUpdateVersionStore;

export '../../services/app_log_recorder.dart' show AppLogBundle, AppLogRecorder;
export '../../services/app_update_service.dart'
    show
        ApkSourceUnavailableException,
        ApkVerificationException,
        AppUpdateInfo,
        AppUpdateService,
        UpdateCheckResult,
        UpdateCheckStatus;
export '../../services/background_reminder_gateway.dart'
    show BackgroundReminderHealth, BackgroundSyncTrigger;
export '../../services/backup_service.dart' show BackupService;
export '../../services/external_link_service.dart'
    show AssignmentLaunchTarget, ExternalLinkService;
export '../../services/feedback_submission_service.dart'
    show
        FeedbackEndpointConfig,
        FeedbackSubmissionResult,
        FeedbackSubmissionService;
export '../../services/local_notification_service.dart'
    show NotificationChimePreviewResult;
export '../../services/manual_attachment_service.dart'
    show
        AttachmentBatchResult,
        AttachmentOpenStatus,
        AttachmentPickIssue,
        AttachmentSingleResult,
        ManualAttachmentService;
export '../../services/permission_settings_service.dart'
    show PermissionSettingsService, SettingsOpenResult;
export '../../services/personal_file_service.dart' show PersonalFileService;

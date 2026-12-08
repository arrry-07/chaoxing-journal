import 'package:pigeon/pigeon.dart';

@ConfigurePigeon(
  PigeonOptions(
    dartPackageName: 'study_assistant_mobile',
    dartOut: 'lib/src/platform/generated/permissions_and_links.g.dart',
    dartOptions: DartOptions(),
    kotlinOut:
        'android/app/src/main/kotlin/com/example/studyassistant/pigeon/PermissionsAndLinksPigeon.g.kt',
    kotlinOptions: KotlinOptions(
      package: 'com.example.studyassistant.pigeon',
      useJni: false,
      includeErrorClass: false,
      fileSpecificClassNameComponent: 'PermissionsAndLinks',
    ),
  ),
)
class NotificationChannelHealthDto {
  const NotificationChannelHealthDto({
    required this.exists,
    this.importance,
    this.soundMuted,
    this.customSound,
    this.vibrationEnabled,
    this.lockscreenVisibility,
  });

  final bool exists;
  final int? importance;
  final bool? soundMuted;
  final bool? customSound;
  final bool? vibrationEnabled;
  final int? lockscreenVisibility;
}

class NotificationHealthDetailsDto {
  const NotificationHealthDetailsDto({
    required this.channels,
    this.ignoringBatteryOptimizations,
    this.lockscreenShowNotifications,
    this.lockscreenAllowPrivateNotifications,
    this.ringerMode,
    this.interruptionFilter,
    this.notificationStreamVolume,
    this.notificationStreamMaxVolume,
    this.notificationStreamMuted,
  });

  final Map<String, NotificationChannelHealthDto> channels;
  final bool? ignoringBatteryOptimizations;
  final bool? lockscreenShowNotifications;
  final bool? lockscreenAllowPrivateNotifications;
  final String? ringerMode;
  final String? interruptionFilter;
  final int? notificationStreamVolume;
  final int? notificationStreamMaxVolume;
  final bool? notificationStreamMuted;
}

class NotificationChimePreviewDto {
  const NotificationChimePreviewDto({
    required this.played,
    this.notificationStreamVolume,
    this.notificationStreamMaxVolume,
    this.notificationStreamMuted,
    this.ringerMode,
    this.interruptionFilter,
  });

  final bool played;
  final int? notificationStreamVolume;
  final int? notificationStreamMaxVolume;
  final bool? notificationStreamMuted;
  final String? ringerMode;
  final String? interruptionFilter;
}

class VerificationCookieSeedDto {
  const VerificationCookieSeedDto({required this.url, required this.value});

  final String url;
  final String value;
}

class VerificationOriginCookiesDto {
  const VerificationOriginCookiesDto({
    required this.url,
    required this.cookies,
  });

  final String url;
  final String cookies;
}

class VerificationSessionResultDto {
  const VerificationSessionResultDto({
    required this.origins,
    this.userAgent,
  });

  final List<VerificationOriginCookiesDto> origins;
  final String? userAgent;
}

class ApkInspectionDto {
  const ApkInspectionDto({
    required this.compatible,
    required this.reason,
    this.applicationId,
    this.versionCode,
    this.versionName,
  });

  final bool compatible;
  final String reason;
  final String? applicationId;
  final int? versionCode;
  final String? versionName;
}

/// Foreground-only Android system permission, notification health, and settings bridge.
@HostApi()
abstract class PermissionsHostApi {
  int getAndroidSdkInt();

  bool isNotificationListenerEnabled();

  NotificationHealthDetailsDto inspectNotificationHealthDetails();

  @async
  NotificationChimePreviewDto previewNotificationChime();

  bool openNotificationSettings();

  bool openExactAlarmSettings();

  bool openLockScreenNotificationSettings();

  bool openBatterySettings();

  bool openAppSettings();

  bool openNotificationListenerSettings();

  String openNotificationSettingsResult();

  String openExactAlarmSettingsResult();

  String openLockScreenNotificationSettingsResult(String? channelId);

  String openNotificationChannelSettingsResult(String channelId);

  String openBatterySettingsResult();

  String openAppSettingsResult();

  String openNotificationListenerSettingsResult();
}

/// Foreground-only verification browser, APK verification/installation, and external links bridge.
@HostApi()
abstract class ExternalLinksHostApi {
  @async
  VerificationSessionResultDto? verifySession(
    String? url,
    List<VerificationCookieSeedDto> cookies,
    String? userAgent,
  );

  @async
  bool clearWebSession();

  @async
  ApkInspectionDto? inspectApk(String filePath);

  @async
  bool installApk(String filePath);

  bool openUrl(String url);

  bool openBrowser(String url);

  bool openChaoxingAssignment(String url);

  bool composeFeedbackEmail(String subject, String body);
}

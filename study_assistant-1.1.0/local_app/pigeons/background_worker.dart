import 'package:pigeon/pigeon.dart';

@ConfigurePigeon(
  PigeonOptions(
    dartPackageName: 'study_assistant_mobile',
    dartOut: 'lib/src/platform/generated/background_worker.g.dart',
    dartOptions: DartOptions(),
    kotlinOut:
        'android/app/src/main/kotlin/com/example/studyassistant/pigeon/BackgroundWorkerPigeon.g.kt',
    kotlinOptions: KotlinOptions(
      package: 'com.example.studyassistant.pigeon',
      useJni: false,
      includeErrorClass: false,
      fileSpecificClassNameComponent: 'BackgroundWorker',
    ),
  ),
)
class BackgroundWorkPayloadDto {
  const BackgroundWorkPayloadDto({
    required this.reason,
    required this.accountHash,
    required this.sessionEpoch,
    required this.requestedAt,
    required this.intervalMinutes,
    required this.signalVersion,
    required this.leaseOwner,
    this.workerId,
    this.claimToken,
  });

  final String reason;
  final String accountHash;
  final int sessionEpoch;
  final String requestedAt;
  final int intervalMinutes;
  final int signalVersion;
  final String leaseOwner;
  final String? workerId;
  final String? claimToken;
}

class BackgroundWorkResultDto {
  const BackgroundWorkResultDto({
    required this.success,
    required this.skipped,
    this.nextTargetAt,
    this.message,
    this.skipReason,
    required this.remoteReadInvoked,
  });

  final bool success;
  final bool skipped;
  final int? nextTargetAt;
  final String? message;
  final String? skipReason;
  final bool remoteReadInvoked;
}

/// Headless FlutterCheckWorker host-side handshake callbacks (background engine only).
@HostApi()
abstract class BackgroundWorkerHostApi {
  void ready();

  void finished(BackgroundWorkResultDto result);
}

/// Headless backgroundMain Dart-side commands invoked by FlutterCheckWorker.
@FlutterApi()
abstract class BackgroundWorkerFlutterApi {
  void run(BackgroundWorkPayloadDto payload);

  void cancel();
}

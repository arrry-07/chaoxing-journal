import 'package:pigeon/pigeon.dart';

@ConfigurePigeon(
  PigeonOptions(
    dartPackageName: 'study_assistant_mobile',
    dartOut: 'lib/src/platform/generated/credentials_and_keys.g.dart',
    dartOptions: DartOptions(),
    kotlinOut:
        'android/app/src/main/kotlin/com/example/studyassistant/pigeon/CredentialsAndKeysPigeon.g.kt',
    kotlinOptions: KotlinOptions(
      package: 'com.example.studyassistant.pigeon',
      useJni: false,
      includeErrorClass: false,
      fileSpecificClassNameComponent: 'CredentialsAndKeys',
    ),
  ),
)
/// Foreground-only Android Keystore vault for campus credentials.
/// NEVER attach this API to the headless background worker engine.
@HostApi()
abstract class CampusCredentialsHostApi {
  @TaskQueue(type: TaskQueueType.serialBackgroundThread)
  String? read();

  @TaskQueue(type: TaskQueueType.serialBackgroundThread)
  bool write(String payload);

  @TaskQueue(type: TaskQueueType.serialBackgroundThread)
  bool clear();
}

/// Dual-engine Android Keystore store for cloud-sync master keys.
@HostApi()
abstract class CloudSyncKeysHostApi {
  @TaskQueue(type: TaskQueueType.serialBackgroundThread)
  Uint8List? read(String slot);

  @TaskQueue(type: TaskQueueType.serialBackgroundThread)
  bool write(String slot, Uint8List key);

  @TaskQueue(type: TaskQueueType.serialBackgroundThread)
  bool delete(String slot);

  @TaskQueue(type: TaskQueueType.serialBackgroundThread)
  bool clear();
}

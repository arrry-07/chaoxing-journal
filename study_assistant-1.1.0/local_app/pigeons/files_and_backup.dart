import 'package:pigeon/pigeon.dart';

@ConfigurePigeon(
  PigeonOptions(
    dartPackageName: 'study_assistant_mobile',
    dartOut: 'lib/src/platform/generated/files_and_backup.g.dart',
    dartOptions: DartOptions(),
    kotlinOut:
        'android/app/src/main/kotlin/com/example/studyassistant/pigeon/FilesAndBackupPigeon.g.kt',
    kotlinOptions: KotlinOptions(
      package: 'com.example.studyassistant.pigeon',
      useJni: false,
      includeErrorClass: false,
      fileSpecificClassNameComponent: 'FilesAndBackup',
    ),
  ),
)
class PersonalFilePickDto {
  const PersonalFilePickDto({required this.label, required this.url});

  final String label;
  final String url;
}

class ChannelAttachmentPayloadDto {
  const ChannelAttachmentPayloadDto({
    required this.id,
    required this.kind,
    required this.name,
    required this.relativePath,
    required this.mimeType,
    required this.sizeBytes,
    required this.addedAtMs,
  });

  final String id;
  final String kind;
  final String name;
  final String relativePath;
  final String mimeType;
  final int sizeBytes;
  final int addedAtMs;
}

class PickedImagesPayloadDto {
  const PickedImagesPayloadDto({
    required this.items,
    required this.skippedTooLarge,
    required this.skippedFailed,
  });

  final List<ChannelAttachmentPayloadDto> items;
  final int skippedTooLarge;
  final int skippedFailed;
}

/// Foreground-only encrypted backup and SAF document picker bridge.
@HostApi()
abstract class BackupHostApi {
  @async
  String encrypt(String plaintext, String password);

  @async
  String encryptRecovery(String plaintext, String password);

  @async
  String decrypt(String envelope, String password);

  @async
  String? pick();

  @async
  bool save(String content, String suggestedName);
}

/// Foreground-only SAF persisted document grant bridge for personal work files.
@HostApi()
abstract class PersonalFilesHostApi {
  @async
  PersonalFilePickDto? pick();

  bool open(String uri);

  bool releaseAll();
}

/// Foreground-only private manual attachment camera/picker/storage bridge.
@HostApi()
abstract class ManualAttachmentsHostApi {
  String? getAttachmentRoot();

  @async
  ChannelAttachmentPayloadDto? capturePhoto();

  @async
  ChannelAttachmentPayloadDto? pickAttachmentFile();

  @async
  PickedImagesPayloadDto? pickImages(int maxCount);

  String openAttachment(String relativePath, String mimeType);

  @async
  int deleteAttachmentFiles(List<String> relativePaths);

  @async
  bool deleteAllAttachments();
}

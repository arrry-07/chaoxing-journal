import 'package:pigeon/pigeon.dart';

@ConfigurePigeon(
  PigeonOptions(
    dartPackageName: 'study_assistant_mobile',
    dartOut: 'lib/src/platform/generated/interaction_and_migration.g.dart',
    dartOptions: DartOptions(),
    kotlinOut:
        'android/app/src/main/kotlin/com/example/studyassistant/pigeon/InteractionAndMigrationPigeon.g.kt',
    kotlinOptions: KotlinOptions(
      package: 'com.example.studyassistant.pigeon',
      useJni: false,
      includeErrorClass: true,
      fileSpecificClassNameComponent: 'InteractionAndMigration',
    ),
  ),
)
/// Structured durable outcome returned by native legacy assignment retirement.
class LegacyMigrationOutcomeDto {
  const LegacyMigrationOutcomeDto({
    required this.completed,
    required this.retiredIds,
    required this.preservedUnknownIds,
    required this.cacheChanged,
    this.warning,
  });

  final bool completed;
  final List<int> retiredIds;
  final List<int> preservedUnknownIds;
  final bool cacheChanged;
  final String? warning;
}

/// Foreground-only interaction sound and haptic feedback bridge.
@HostApi()
abstract class InteractionSoundHostApi {
  void feedback(String? kind, bool? sound, bool? haptics);
}

/// Dual-engine legacy assignment notification retirement bridge.
/// Runs on LegacyAssignmentNotificationMigrator's dedicated "legacy-migrator"
/// single-thread worker and posts completions back to the main thread.
@HostApi()
abstract class LegacyAssignmentMigrationHostApi {
  @async
  bool isMigrationComplete();

  @async
  LegacyMigrationOutcomeDto retireLegacyAssignments(
    List<int> ownedIds,
    List<int> excludeIds,
  );
}

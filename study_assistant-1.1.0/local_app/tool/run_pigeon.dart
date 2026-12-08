import 'dart:io';

/// Canonical Pigeon schema inputs and their declared generated outputs.
/// Keep in sync with `scripts/verify_pigeon_freshness.py`.
const List<({String input, String dartOut, String kotlinOut})> pigeonManifest =
    [
      (
        input: 'pigeons/interaction_and_migration.dart',
        dartOut: 'lib/src/platform/generated/interaction_and_migration.g.dart',
        kotlinOut:
            'android/app/src/main/kotlin/com/example/studyassistant/pigeon/InteractionAndMigrationPigeon.g.kt',
      ),
      (
        input: 'pigeons/credentials_and_keys.dart',
        dartOut: 'lib/src/platform/generated/credentials_and_keys.g.dart',
        kotlinOut:
            'android/app/src/main/kotlin/com/example/studyassistant/pigeon/CredentialsAndKeysPigeon.g.kt',
      ),
      (
        input: 'pigeons/permissions_and_links.dart',
        dartOut: 'lib/src/platform/generated/permissions_and_links.g.dart',
        kotlinOut:
            'android/app/src/main/kotlin/com/example/studyassistant/pigeon/PermissionsAndLinksPigeon.g.kt',
      ),
      (
        input: 'pigeons/files_and_backup.dart',
        dartOut: 'lib/src/platform/generated/files_and_backup.g.dart',
        kotlinOut:
            'android/app/src/main/kotlin/com/example/studyassistant/pigeon/FilesAndBackupPigeon.g.kt',
      ),
      (
        input: 'pigeons/background_worker.dart',
        dartOut: 'lib/src/platform/generated/background_worker.g.dart',
        kotlinOut:
            'android/app/src/main/kotlin/com/example/studyassistant/pigeon/BackgroundWorkerPigeon.g.kt',
      ),
      (
        input: 'pigeons/background_reminders.dart',
        dartOut: 'lib/src/platform/generated/background_reminders.g.dart',
        kotlinOut:
            'android/app/src/main/kotlin/com/example/studyassistant/pigeon/BackgroundRemindersPigeon.g.kt',
      ),
    ];

Future<void> main(List<String> args) async {
  final appDir = File.fromUri(Platform.script).parent.parent;
  final dartExe = Platform.resolvedExecutable;

  for (final entry in pigeonManifest) {
    stdout.writeln('==> Generating ${entry.input}');
    final result = await Process.run(
      dartExe,
      ['run', 'pigeon', '--input', entry.input],
      workingDirectory: appDir.path,
    );
    if (result.stdout is String && (result.stdout as String).isNotEmpty) {
      stdout.write(result.stdout);
    }
    if (result.stderr is String && (result.stderr as String).isNotEmpty) {
      stderr.write(result.stderr);
    }
    if (result.exitCode != 0) {
      stderr.writeln(
        '[FAIL] pigeon generation failed for ${entry.input} (exit=${result.exitCode})',
      );
      exit(result.exitCode);
    }
  }

  final dartOutputs = [for (final entry in pigeonManifest) entry.dartOut];
  stdout.writeln(
    '==> Formatting ${dartOutputs.length} generated Dart Pigeon files',
  );
  final formatResult = await Process.run(
    dartExe,
    ['format', ...dartOutputs],
    workingDirectory: appDir.path,
  );
  if (formatResult.stdout is String &&
      (formatResult.stdout as String).isNotEmpty) {
    stdout.write(formatResult.stdout);
  }
  if (formatResult.stderr is String &&
      (formatResult.stderr as String).isNotEmpty) {
    stderr.write(formatResult.stderr);
  }
  if (formatResult.exitCode != 0) {
    stderr.writeln(
      '[FAIL] dart format failed on generated Pigeon files (exit=${formatResult.exitCode})',
    );
    exit(formatResult.exitCode);
  }
  stdout.writeln('[PASS] Regenerated and formatted all Pigeon outputs.');
}

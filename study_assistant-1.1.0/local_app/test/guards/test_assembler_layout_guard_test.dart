import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('test assembler fixture roles stay in their assigned part files', () {
    final supportDir = Directory('${Directory.current.path}/test/support');
    final rootFile = File('${supportDir.path}/test_assembler.dart');
    const expectedParts = <String, String>{
      'test_storage_seeder.dart': 'TestStorageSeeder',
      'journal_test_harness.dart': 'JournalTestHarness',
    };

    final rootSource = rootFile.readAsStringSync();
    const classPrefix = r'(?:(?:abstract|final|base)\s+)*class\s+';
    final declaredParts = RegExp(
      r"^part\s+'([^']+)';",
      multiLine: true,
    ).allMatches(rootSource).map((match) => match.group(1)!).toList();
    expect(declaredParts, orderedEquals(expectedParts.keys));
    expect(
      rootSource,
      isNot(matches(RegExp('^$classPrefix', multiLine: true))),
    );

    for (final entry in expectedParts.entries) {
      final partFile = File('${supportDir.path}/${entry.key}');
      expect(partFile.existsSync(), isTrue, reason: entry.key);
      final source = partFile.readAsStringSync();
      expect(source, isNot(matches(RegExp(r'^import\s', multiLine: true))));
      expect(
        RegExp('^$classPrefix${entry.value}', multiLine: true).hasMatch(source),
        isTrue,
        reason: entry.value,
      );
      expect(
        RegExp(
          '^$classPrefix',
          multiLine: true,
        ).allMatches(source).map((match) => match.group(0)).length,
        1,
      );
    }

    final seederSource = File(
      '${supportDir.path}/test_storage_seeder.dart',
    ).readAsStringSync();
    expect(seederSource, contains('static void seedRaw('));
    final harnessSource = File(
      '${supportDir.path}/journal_test_harness.dart',
    ).readAsStringSync();
    expect(harnessSource, contains('LocalJournalAssembly buildAssembly('));
  });
}

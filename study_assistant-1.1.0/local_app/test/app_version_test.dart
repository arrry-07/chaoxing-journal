import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:study_assistant_mobile/src/app/app_version.dart';

void main() {
  test('AppVersion matches strict non-leading-zero pubspec version', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    final match = RegExp(
      r'^version: ((?:0|[1-9]\d*)\.(0|[1-9]\d*)\.(?:0|[1-9]\d*))\+([1-9]\d*)$',
      multiLine: true,
    ).firstMatch(pubspec);

    expect(match, isNotNull);
    expect(int.parse(match!.group(2)!), lessThanOrEqualTo(99));
    expect(AppVersion.name, match.group(1));
    expect(AppVersion.code, int.parse(match.group(3)!));
  });
}

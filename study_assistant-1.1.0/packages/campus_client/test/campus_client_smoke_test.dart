import 'package:campus_client/campus_client.dart';
import 'package:test/test.dart';

void main() {
  test('pure campus_client runs under dart test without Flutter', () {
    final parsed = campusInstant('2026-12-07 08:00:00');
    expect(parsed.toUtc().year, 2026);
    expect(parsed.toUtc().month, 12);
    expect(parsed.toUtc().day, 7);
    expect(parsed.toUtc().hour, 0);
  });
}

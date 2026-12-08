import 'package:shared_preferences/shared_preferences.dart';

/// Isolated in-memory storage switch for `DEMO_MODE=true`.
///
/// Must be called before any storage, session, or campus restore runs so that
/// demo builds never read or mutate real user preferences on disk. This is the
/// single allowlisted file in `lib/src/demo/` permitted to reference
/// `SharedPreferences`.
void resetDemoMemoryPreferences([
  Map<String, Object> initialValues = const <String, Object>{},
]) {
  // ignore: invalid_use_of_visible_for_testing_member
  SharedPreferences.setMockInitialValues(Map<String, Object>.of(initialValues));
}

import 'package:journal_data/journal_data.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// [SharedPreferences]-backed implementation of [NativeSharedPrefsPort].
class NativeSharedPrefsAdapter implements NativeSharedPrefsPort {
  const NativeSharedPrefsAdapter();

  static const String _clickMissingPref =
      StorageKeyRegistry.notificationClickMissingV1;

  @override
  Future<String?> consumeNotificationClickMissingMessage({
    void Function(String message)? onMessageRead,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    final message = prefs.getString(_clickMissingPref);
    if (message != null) {
      onMessageRead?.call(message);
      await prefs.remove(_clickMissingPref);
    }
    return message;
  }
}

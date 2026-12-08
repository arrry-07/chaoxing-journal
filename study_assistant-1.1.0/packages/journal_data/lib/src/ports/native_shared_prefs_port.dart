/// Narrow port for the sole Flutter <-> Android native shared preference key
/// (`notification_click_missing_v1`).
///
/// Invariant (master plan #3, exec plan 2.5): reads must refresh from native
/// storage before consuming and removing the message so cold-start click
/// diagnostics written by Android native code are never missed.
abstract interface class NativeSharedPrefsPort {
  Future<String?> consumeNotificationClickMissingMessage({
    void Function(String message)? onMessageRead,
  });
}

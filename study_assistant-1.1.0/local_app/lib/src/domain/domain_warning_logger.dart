/// Isolate-level structured warning sink bound by foreground and background
/// entry points so domain controllers stay decoupled from logger I/O during
/// unit tests.
void Function(String tag, String code, String message, StackTrace? stackTrace)?
journalDomainLogWarning;

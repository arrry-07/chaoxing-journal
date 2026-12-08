import 'package:flutter/foundation.dart';
import 'package:journal_core/journal_core.dart';

import 'journal_platform_contracts.dart';

/// Narrow domain interface consumed by appearance controls, display settings,
/// theme shell, and interaction feedback callers (`C3.5`).
abstract interface class DisplayPreferencesActions {
  ValueListenable<DisplayPreferences> get displayListenable;

  DisplayPreferences get display;

  DeviceSettingsAndFenceRepository get deviceSettings;

  Future<String?> saveDisplay(DisplayPreferences next);
}

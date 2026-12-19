part of 'journal_controllers.dart';

class _DisplayScopeAdapter implements DisplayPreferencesActions {
  const _DisplayScopeAdapter(this._root);
  final JournalControllers _root;

  @override
  ValueListenable<DisplayPreferences> get displayListenable =>
      _root.displayPreferencesController.displayListenable;
  @override
  DisplayPreferences get display => _root.displayPreferencesController.display;
  @override
  Future<String?> loadIgnoredUpdateVersion() => _root
      .displayPreferencesController
      .deviceSettings
      .loadIgnoredUpdateVersion();
  @override
  Future<bool> saveIgnoredUpdateVersion(String version) => _root
      .displayPreferencesController
      .deviceSettings
      .saveIgnoredUpdateVersion(version);
  @override
  Future<String?> saveDisplay(DisplayPreferences next) =>
      _root.displayPreferencesController.saveDisplay(next);
}

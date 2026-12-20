part of 'fake_journal_scope.dart';

class DelegatingDisplayPreferencesActions implements DisplayPreferencesActions {
  DelegatingDisplayPreferencesActions(this.base, {this.pulse});
  final DisplayPreferencesActions base;
  final Listenable? pulse;

  late final ValueListenable<DisplayPreferences> _displayListenable =
      PulseValueListenable<DisplayPreferences>(
        base.displayListenable,
        pulse,
        () => display,
      );

  @override
  ValueListenable<DisplayPreferences> get displayListenable =>
      _displayListenable;
  @override
  DisplayPreferences get display => base.display;
  @override
  Future<String?> loadIgnoredUpdateVersion() => base.loadIgnoredUpdateVersion();
  @override
  Future<bool> saveIgnoredUpdateVersion(String version) =>
      base.saveIgnoredUpdateVersion(version);
  @override
  Future<String?> saveDisplay(DisplayPreferences next) =>
      base.saveDisplay(next);
}

class _StubDisplayActions implements DisplayPreferencesActions {
  const _StubDisplayActions(this._root);
  final StubJournalScope _root;

  @override
  ValueListenable<DisplayPreferences> get displayListenable =>
      _root._displayNotifier;
  @override
  DisplayPreferences get display => _root._displayNotifier.value;
  @override
  Future<String?> loadIgnoredUpdateVersion() =>
      _root._ignoredUpdateStore.loadIgnoredUpdateVersion();
  @override
  Future<bool> saveIgnoredUpdateVersion(String version) =>
      _root._ignoredUpdateStore.saveIgnoredUpdateVersion(version);
  @override
  Future<String?> saveDisplay(DisplayPreferences next) async {
    _root._displayNotifier.value = next;
    return null;
  }
}

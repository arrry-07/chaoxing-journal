class AppVersion {
  const AppVersion._();

  static const name = '1.97.4';
  static const code = 160;

  static String get releaseName => name.split('-').first;
  static String get display => '$name ($code)';
}

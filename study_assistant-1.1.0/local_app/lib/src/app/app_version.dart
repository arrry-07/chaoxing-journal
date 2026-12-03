class AppVersion {
  const AppVersion._();

  static const name = '1.98.0';
  static const code = 161;

  static String get releaseName => name.split('-').first;
  static String get display => '$name ($code)';
}

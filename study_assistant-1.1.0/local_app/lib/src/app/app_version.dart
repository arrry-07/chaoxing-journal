class AppVersion {
  const AppVersion._();

  static const name = '1.95.1';
  static const code = 151;

  static String get releaseName => name.split('-').first;
  static String get display => '$name ($code)';
}

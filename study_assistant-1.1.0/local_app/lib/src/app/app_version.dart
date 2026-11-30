class AppVersion {
  const AppVersion._();

  static const name = '1.94.1';
  static const code = 149;

  static String get releaseName => name.split('-').first;
  static String get display => '$name ($code)';
}

class AppVersion {
  const AppVersion._();

  static const name = '1.96.0';
  static const code = 152;

  static String get releaseName => name.split('-').first;
  static String get display => '$name ($code)';
}

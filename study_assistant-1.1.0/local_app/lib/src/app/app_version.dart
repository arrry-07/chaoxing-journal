class AppVersion {
  const AppVersion._();

  static const name = '1.96.2';
  static const code = 154;

  static String get releaseName => name.split('-').first;
  static String get display => '$name ($code)';
}

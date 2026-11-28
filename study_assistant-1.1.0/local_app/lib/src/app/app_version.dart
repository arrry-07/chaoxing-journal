class AppVersion {
  const AppVersion._();

  static const name = '1.93.3';
  static const code = 139;

  static String get releaseName => name.split('-').first;
  static String get display => '$name ($code)';
}

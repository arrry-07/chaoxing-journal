class AppVersion {
  const AppVersion._();

  static const name = '1.97.3';
  static const code = 159;

  static String get releaseName => name.split('-').first;
  static String get display => '$name ($code)';
}

class AppVersion {
  const AppVersion._();

  static const name = '1.93.2';
  static const code = 138;

  static String get releaseName => name.split('-').first;
  static String get display => '$name ($code)';
}

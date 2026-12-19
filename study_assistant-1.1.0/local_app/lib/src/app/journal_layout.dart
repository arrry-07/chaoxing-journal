part of 'journal.dart';

class JournalLayout {
  const JournalLayout._();

  static const double floatingNavHeight = 62.0;

  /// Material 3 Medium+ breakpoint where [AppShell] switches from the phone
  /// floating bottom bar to a left [NavigationRail] (`UI-049`).
  static const double navigationRailBreakpoint = 600.0;

  static bool useNavigationRail(BuildContext context) =>
      MediaQuery.sizeOf(context).width >= navigationRailBreakpoint;

  /// Bottom inset that keeps the last row clear of the floating nav bar.
  /// On wide layouts (`>=600dp`) where a left [NavigationRail] replaces the
  /// bottom bar, only a minimal bottom breathing gap is kept.
  /// Inside AppShell (`Scaffold.extendBody`) `padding.bottom` already includes
  /// the nav bar and any banners above it, so only a small gap is added; when
  /// a tab is rendered standalone the device inset plus 94dp is the floor.
  static double floatingNavClearance(BuildContext context) {
    final media = MediaQuery.of(context);
    if (useNavigationRail(context)) {
      return media.padding.bottom + 16.0;
    }
    return math.max(
      media.padding.bottom + 14.0,
      media.viewPadding.bottom + 94.0,
    );
  }

  static double subpageBottomPadding(
    BuildContext context, [
    double base = JournalSpacing.xxl,
  ]) => base + MediaQuery.paddingOf(context).bottom;

  static EdgeInsets subpagePadding(
    BuildContext context, {
    double horizontal = JournalSpacing.lg,
    double top = 10.0,
    double bottom = JournalSpacing.xxl,
  }) => EdgeInsets.fromLTRB(
    horizontal,
    top,
    horizontal,
    subpageBottomPadding(context, bottom),
  );

  static bool isLargeText(BuildContext context) =>
      MediaQuery.textScalerOf(context).scale(14) >= 18.0;

  static Duration motionDuration(
    BuildContext context, [
    Duration normal = JournalDurations.normal,
  ]) => JournalMotion.duration(context, normal);
}

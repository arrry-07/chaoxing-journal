import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../models/display_preferences.dart';
import 'journal.dart';
import 'journal_page_transitions.dart';

class StudyAssistantTheme {
  static final light = forFont(FontChoice.wenkai, Brightness.light);
  static final dark = forFont(FontChoice.wenkai, Brightness.dark);

  static final _byFont = <(FontChoice, Brightness), ThemeData>{};

  /// Builds (and caches) the theme for one font choice. The palette is the
  /// single source of the family, so every role style, Material text theme
  /// and component style follows it together.
  static ThemeData forFont(FontChoice choice, Brightness brightness) =>
      _byFont.putIfAbsent(
        (choice, brightness),
        () => _build(
          (brightness == Brightness.dark
                  ? JournalPalette.dark
                  : JournalPalette.light)
              .copyWith(fontChoice: choice),
          brightness,
        ),
      );

  static ThemeData _build(JournalPalette journal, Brightness brightness) {
    final family = journal.fontFamily;
    final fallback = Journal.bodyFallback;
    final baseScheme = ColorScheme.fromSeed(
      seedColor: journal.accent,
      brightness: brightness,
      surface: journal.paper,
      primary: journal.accent,
      secondary: journal.accent,
    ).copyWith(
      onPrimary: journal.onPrimaryFill,
      secondaryContainer: journal.sage,
      onSecondaryContainer: journal.ink,
      error: journal.berry,
      onError: journal.onPrimaryFill,
      errorContainer: journal.berryBg,
      onErrorContainer: journal.berry,
      outline: journal.ruleStrong,
      outlineVariant: journal.rule,
      surfaceContainerHighest: journal.parchment,
      // Seeded tonal surfaces drift toward cold blue-grey; pin every container
      // tier to the paper palette so Material 3 pickers/menus stay warm.
      onSurface: journal.ink,
      onSurfaceVariant: journal.muted,
      surfaceDim: journal.paper,
      surfaceBright: journal.sheetElevated,
      surfaceContainerLowest: journal.paper,
      surfaceContainerLow: journal.sheet,
      surfaceContainer: journal.sheet,
      surfaceContainerHigh: journal.sheetElevated,
    );

    final baseText = Typography.material2021().black.apply(
          fontFamily: family,
          fontFamilyFallback: fallback,
          bodyColor: journal.ink,
          displayColor: journal.ink,
        );

    final disabledBtnBg =
        journal.parchment.withValues(alpha: journal.isDark ? 0.45 : 0.55);
    final disabledBtnFg = journal.subtle.withValues(alpha: 0.48);
    final disabledBtnSide = WidgetStateProperty.resolveWith<BorderSide?>(
      (states) => states.contains(WidgetState.disabled)
          ? BorderSide(color: journal.rule, width: 0.8)
          : BorderSide.none,
    );

    return ThemeData(
      colorScheme: baseScheme,
      extensions: [journal],
      scaffoldBackgroundColor: journal.paper,
      useMaterial3: true,
      fontFamily: family,
      fontFamilyFallback: fallback,
      dividerColor: journal.divider,
      splashFactory: NoSplash.splashFactory,
      splashColor: Colors.transparent,
      highlightColor:
          journal.ink.withValues(alpha: journal.isDark ? 0.08 : 0.055),
      hoverColor: journal.ink.withValues(alpha: journal.isDark ? 0.05 : 0.035),
      focusColor:
          journal.accent.withValues(alpha: journal.isDark ? 0.14 : 0.10),
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: {
          TargetPlatform.android: JournalPageTransitionsBuilder(),
          TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
          TargetPlatform.macOS: CupertinoPageTransitionsBuilder(),
          TargetPlatform.windows: JournalPageTransitionsBuilder(),
          TargetPlatform.linux: JournalPageTransitionsBuilder(),
        },
      ),
      textTheme: baseText,
      primaryTextTheme: baseText,
      appBarTheme: AppBarTheme(
        centerTitle: false,
        elevation: 0,
        scrolledUnderElevation: 0,
        surfaceTintColor: Colors.transparent,
        backgroundColor: journal.paper,
        foregroundColor: journal.ink,
        titleTextStyle: journal.pageTitle,
      ),
      cardTheme: CardThemeData(
        color: journal.sheet,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: journal.cardBorder, width: 0.8),
        ),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: journal.parchment,
        selectedColor: journal.sage,
        checkmarkColor: journal.ink,
        side: BorderSide.none,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        labelStyle: journal.metadata.copyWith(
          color: journal.ink,
          fontWeight: FontWeight.w500,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: journal.ink,
          backgroundColor: journal.parchment,
          disabledBackgroundColor: disabledBtnBg,
          disabledForegroundColor: disabledBtnFg,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
        ).copyWith(side: disabledBtnSide),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: journal.primaryFill,
          foregroundColor: journal.onPrimaryFill,
          disabledBackgroundColor: disabledBtnBg,
          disabledForegroundColor: disabledBtnFg,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
        ).copyWith(side: disabledBtnSide),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: journal.ink,
        ),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((states) =>
            states.contains(WidgetState.selected)
                ? journal.onPrimaryFill
                : journal.muted),
        trackColor: WidgetStateProperty.resolveWith((states) =>
            states.contains(WidgetState.selected)
                ? journal.accent
                : journal.parchment),
        trackOutlineColor: WidgetStateProperty.resolveWith((states) =>
            states.contains(WidgetState.selected)
                ? Colors.transparent
                : journal.ruleStrong),
      ),
      checkboxTheme: CheckboxThemeData(
        fillColor: WidgetStateProperty.resolveWith((states) =>
            states.contains(WidgetState.selected)
                ? journal.accent
                : Colors.transparent),
        checkColor: WidgetStateProperty.all(journal.onPrimaryFill),
        side: BorderSide(color: journal.ruleStrong, width: 1.4),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(5)),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: journal.sheet,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: journal.cardBorder, width: 0.8),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: journal.cardBorder, width: 0.8),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: journal.accent, width: 1.2),
        ),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: journal.sheetElevated,
        surfaceTintColor: Colors.transparent,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: journal.ink,
        contentTextStyle: journal.metadata.copyWith(
          color: journal.onInvertedSurface,
        ),
        actionTextColor: journal.snackActionColor,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: journal.sheetElevated,
        surfaceTintColor: Colors.transparent,
        titleTextStyle: journal.section,
        contentTextStyle: journal.metadata.copyWith(color: journal.ink),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      ),
      datePickerTheme: DatePickerThemeData(
        backgroundColor: journal.sheetElevated,
        surfaceTintColor: Colors.transparent,
        headerBackgroundColor: journal.sheetElevated,
        headerForegroundColor: journal.ink,
        dividerColor: journal.divider,
        todayForegroundColor: WidgetStateProperty.resolveWith((states) =>
            states.contains(WidgetState.selected)
                ? journal.onPrimaryFill
                : journal.accent),
        todayBorder: BorderSide(color: journal.accent),
        dayForegroundColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return journal.onPrimaryFill;
          }
          if (states.contains(WidgetState.disabled)) {
            return journal.muted.withValues(alpha: 0.65);
          }
          return journal.ink;
        }),
        dayBackgroundColor: WidgetStateProperty.resolveWith((states) =>
            states.contains(WidgetState.selected) ? journal.accent : null),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      ),
      timePickerTheme: TimePickerThemeData(
        backgroundColor: journal.sheetElevated,
        dialBackgroundColor: journal.parchment,
        hourMinuteColor: WidgetStateColor.resolveWith((states) =>
            states.contains(WidgetState.selected)
                ? journal.sage
                : journal.parchment),
        hourMinuteTextColor: WidgetStateColor.resolveWith((states) =>
            states.contains(WidgetState.selected)
                ? journal.accent
                : journal.ink),
        dayPeriodBorderSide: BorderSide(color: journal.ruleStrong),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      ),
    );
  }
}

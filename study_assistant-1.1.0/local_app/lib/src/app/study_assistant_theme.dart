import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import 'package:journal_core/journal_core.dart';
import 'journal.dart';
import 'journal_page_transitions.dart';

class StudyAssistantTheme {
  static final light = forFont(FontChoice.wenkai, Brightness.light);
  static final dark = forFont(FontChoice.wenkai, Brightness.dark);

  static final _byFont = <(FontChoice, Brightness, bool), ThemeData>{};

  /// Builds (and caches) the theme for one font choice. The palette is the
  /// single source of the family, so every role style, Material text theme
  /// and component style follows it together.
  static ThemeData forFont(
    FontChoice choice,
    Brightness brightness, {
    bool home = false,
  }) {
    return _byFont.putIfAbsent((choice, brightness, home), () {
      final palette = brightness == Brightness.dark
          ? JournalPalette.dark
          : JournalPalette.light;
      final journal = (home ? _homePalette(palette) : palette).copyWith(
        fontChoice: choice,
      );
      return _build(journal, brightness);
    });
  }

  /// The home tab retains the paper, ink and vermilion accents of 2.3.0.
  static JournalPalette _homePalette(JournalPalette palette) => palette.isDark
      ? palette.copyWith(
          isHomeStyle: true,
          primaryFill: const Color(0xFFE56B55),
          accentPressed: const Color(0xFFD35A45),
          cardBorder: const Color(0xFF3A3731),
          cardShadowContact: const Color(0x5C000000),
          cardShadowAmbient: const Color(0x6B000000),
          cardTopHighlight: const Color(0x14FFF6E8),
        )
      : palette.copyWith(
          isHomeStyle: true,
          primaryFill: Journal.slate,
          accentPressed: const Color(0xFFA33221),
          rule: Journal.rule,
          cardBorder: const Color(0xFFD4CABD),
          divider: Journal.divider,
          cardShadowContact: const Color(0x1C544331),
          cardShadowAmbient: const Color(0x0F2C2218),
          cardTopHighlight: const Color(0xB8FFFFFF),
        );

  static ThemeData _build(JournalPalette journal, Brightness brightness) {
    final family = journal.fontFamily;
    final fallback = Journal.bodyFallback;
    final baseScheme = ColorScheme(
      brightness: brightness,
      primary: journal.accent,
      onPrimary: journal.onPrimaryFill,
      primaryContainer: journal.sage,
      onPrimaryContainer: journal.ink,
      secondary: journal.muted,
      onSecondary: journal.onPrimaryFill,
      secondaryContainer: journal.parchment,
      onSecondaryContainer: journal.ink,
      tertiary: journal.examOrange,
      onTertiary: journal.onPrimaryFill,
      tertiaryContainer: journal.examOrangeBg,
      onTertiaryContainer: journal.examOrange,
      error: journal.berry,
      onError: journal.onPrimaryFill,
      errorContainer: journal.berryBg,
      onErrorContainer: journal.berry,
      surface: journal.paper,
      onSurface: journal.ink,
      onSurfaceVariant: journal.muted,
      outline: journal.controlBorder,
      outlineVariant: journal.cardBorder,
      shadow: journal.scrim,
      scrim: journal.scrim,
      inverseSurface: journal.ink,
      onInverseSurface: journal.onInvertedSurface,
      inversePrimary: journal.snackActionColor,
      surfaceTint: Colors.transparent,
      surfaceDim: journal.paper,
      surfaceBright: journal.sheetElevated,
      surfaceContainerLowest: journal.paper,
      surfaceContainerLow: journal.sheet,
      surfaceContainer: journal.sectionHeaderFill,
      surfaceContainerHigh: journal.sheetElevated,
      surfaceContainerHighest: journal.parchment,
    );

    final rawBaseText =
        (brightness == Brightness.dark
                ? Typography.material2021().white
                : Typography.material2021().black)
            .apply(
              fontFamily: family,
              fontFamilyFallback: fallback,
              bodyColor: journal.ink,
              displayColor: journal.ink,
            );
    final baseText = rawBaseText.copyWith(
      displayLarge: journal.heroNumber,
      displayMedium: journal.display,
      headlineLarge: journal.tabTitle,
      headlineMedium: journal.pageTitle,
      headlineSmall: journal.section,
      titleLarge: journal.section,
      titleMedium: journal.entryTitle,
      titleSmall: journal.dayHeading,
      bodyLarge: journal.entryTitle,
      bodyMedium: journal.metadata.copyWith(color: journal.ink),
      bodySmall: journal.metadata,
      labelLarge: journal.pillLabel,
      labelMedium: journal.badge,
      labelSmall: journal.navLabel,
    );

    final disabledBtnBg = journal.parchment.withValues(
      alpha: journal.isDark ? 0.45 : 0.55,
    );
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
      splashFactory: InkSparkle.splashFactory,
      splashColor: journal.stateLayerPressed,
      highlightColor: journal.stateLayerPressed.withValues(
        alpha: journal.isDark ? 0.10 : 0.07,
      ),
      hoverColor: journal.ink.withValues(alpha: journal.isDark ? 0.05 : 0.035),
      focusColor: journal.focusRing,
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
          borderRadius: JournalRadius.lgBorder,
          side: BorderSide(color: journal.cardBorder, width: 0.9),
        ),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: journal.parchment,
        selectedColor: journal.sage,
        checkmarkColor: journal.accent,
        side: BorderSide(color: journal.controlBorderOnWell, width: 0.9),
        shape: const RoundedRectangleBorder(
          borderRadius: JournalRadius.fullBorder,
        ),
        labelStyle: journal.metadata.copyWith(
          color: journal.ink,
          fontWeight: FontWeight.w500,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style:
            OutlinedButton.styleFrom(
              foregroundColor: journal.ink,
              backgroundColor: journal.parchment,
              disabledBackgroundColor: disabledBtnBg,
              disabledForegroundColor: disabledBtnFg,
              shape: const RoundedRectangleBorder(
                borderRadius: JournalRadius.mdBorder,
              ),
            ).copyWith(
              side: WidgetStateProperty.resolveWith((states) {
                if (states.contains(WidgetState.disabled)) {
                  return BorderSide(color: journal.rule, width: 0.8);
                }
                return BorderSide(color: journal.controlBorder, width: 1.0);
              }),
            ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: journal.primaryFill,
          foregroundColor: journal.onPrimaryFill,
          disabledBackgroundColor: disabledBtnBg,
          disabledForegroundColor: disabledBtnFg,
          elevation: 0,
          shape: const RoundedRectangleBorder(
            borderRadius: JournalRadius.mdBorder,
          ),
        ).copyWith(side: disabledBtnSide),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(foregroundColor: journal.ink),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? journal.onPrimaryFill
              : journal.muted,
        ),
        trackColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? journal.accent
              : journal.parchment,
        ),
        trackOutlineColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? Colors.transparent
              : journal.controlBorder,
        ),
      ),
      checkboxTheme: CheckboxThemeData(
        fillColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? journal.accent
              : Colors.transparent,
        ),
        checkColor: WidgetStateProperty.all(journal.onPrimaryFill),
        side: BorderSide(color: journal.controlBorder, width: 1.5),
        shape: const RoundedRectangleBorder(
          borderRadius: JournalRadius.xsBorder,
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: journal.parchment,
        border: OutlineInputBorder(
          borderRadius: JournalRadius.mdBorder,
          borderSide: BorderSide(color: journal.controlBorder, width: 1.0),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: JournalRadius.mdBorder,
          borderSide: BorderSide(color: journal.controlBorder, width: 1.0),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: JournalRadius.mdBorder,
          borderSide: BorderSide(color: journal.accent, width: 1.5),
        ),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: journal.sheetElevated,
        surfaceTintColor: Colors.transparent,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(JournalRadius.xl),
          ),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: journal.ink,
        contentTextStyle: journal.metadata.copyWith(
          color: journal.onInvertedSurface,
        ),
        actionTextColor: journal.snackActionColor,
        shape: const RoundedRectangleBorder(
          borderRadius: JournalRadius.mdBorder,
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: journal.sheetElevated,
        surfaceTintColor: Colors.transparent,
        titleTextStyle: journal.section,
        contentTextStyle: journal.metadata.copyWith(color: journal.ink),
        shape: const RoundedRectangleBorder(
          borderRadius: JournalRadius.xlBorder,
        ),
      ),
      datePickerTheme: DatePickerThemeData(
        backgroundColor: journal.sheetElevated,
        surfaceTintColor: Colors.transparent,
        headerBackgroundColor: journal.sheetElevated,
        headerForegroundColor: journal.ink,
        dividerColor: journal.divider,
        todayForegroundColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? journal.onPrimaryFill
              : journal.accent,
        ),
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
        dayBackgroundColor: WidgetStateProperty.resolveWith(
          (states) =>
              states.contains(WidgetState.selected) ? journal.accent : null,
        ),
        shape: const RoundedRectangleBorder(
          borderRadius: JournalRadius.xlBorder,
        ),
      ),
      timePickerTheme: TimePickerThemeData(
        backgroundColor: journal.sheetElevated,
        dialBackgroundColor: journal.parchment,
        hourMinuteColor: WidgetStateColor.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? journal.sage
              : journal.parchment,
        ),
        hourMinuteTextColor: WidgetStateColor.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? journal.accent
              : journal.ink,
        ),
        dayPeriodBorderSide: BorderSide(color: journal.controlBorder),
        shape: const RoundedRectangleBorder(
          borderRadius: JournalRadius.xlBorder,
        ),
      ),
    );
  }
}

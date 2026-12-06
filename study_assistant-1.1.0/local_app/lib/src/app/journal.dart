import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../models/display_preferences.dart';
import 'journal_motion.dart';

/// Unified 6-tier M3 Expressive corner radius scale (`UI-131`).
abstract final class JournalRadius {
  static const double xs = 6.0;
  static const double sm = 10.0;
  static const double md = 14.0;
  static const double lg = 18.0;
  static const double xl = 24.0;
  static const double full = 999.0;

  static const BorderRadius xsBorder = BorderRadius.all(Radius.circular(xs));
  static const BorderRadius smBorder = BorderRadius.all(Radius.circular(sm));
  static const BorderRadius mdBorder = BorderRadius.all(Radius.circular(md));
  static const BorderRadius lgBorder = BorderRadius.all(Radius.circular(lg));
  static const BorderRadius xlBorder = BorderRadius.all(Radius.circular(xl));
  static const BorderRadius fullBorder =
      BorderRadius.all(Radius.circular(full));
}

class Journal {
  static JournalPalette of(BuildContext context) =>
      Theme.of(context).extension<JournalPalette>() ??
      (Theme.of(context).brightness == Brightness.dark
          ? JournalPalette.dark
          : JournalPalette.light);

  static const paper = Color(0xFFFAF7F2);
  static const sheet = Color(0xFFFFFFFF);
  static const parchment = Color(0xFFF2ECE3);
  static const ink = Color(0xFF221F1C);
  static const muted = Color(0xFF45403B);
  static const sage = Color(0xFFFDF0EC);
  static const sageBorder = Color(0xFFEFC8BE);
  static const rule = Color(0xFFE4DDD2);
  static const ruleStrong = Color(0xFF8A8276);
  static const divider = Color(0xFFE4DDD2);
  static const berry = Color(0xFFB83227);
  static const berryBg = Color(0xFFFDF0EC);
  static const berryBorder = Color(0xFFEFC8BE);
  static const overdueSky = Color(0xFF6B655D);
  static const overdueSkyBg = Color(0xFFEEEAE3);
  static const examOrange = Color(0xFFB45309);
  static const examOrangeBg = Color(0xFFFEF3E4);
  static const examOrangeBorder = Color(0xFFF0D1A8);
  static const todoGreen = Color(0xFF2B7A4B);
  static const todoGreenBg = Color(0xFFEBF6EE);
  static const todoGreenBorder = Color(0xFFBEE0C9);
  static const ochre = Color(0xFF7A5E2D);
  static const ochreBg = Color(0xFFF6EFE0);
  static const ochreBorder = Color(0xFFE3D3B1);
  static const slate = Color(0xFFC53F2B);
  static const slateBg = Color(0xFFFDF0EC);

  static const displayFamily = 'LXGW WenKai Screen';
  static const titleFamily = displayFamily;
  static const bodyFamily = displayFamily;
  static const bodyFallback = [
    'HarmonyOS Sans SC',
    'MiSans',
    'PingFang SC',
    'Roboto',
    'Noto Sans CJK SC',
    'sans-serif',
  ];

  /// Family used for every title and body role under [choice]. `system`
  /// leaves it unset so the platform default (and [bodyFallback]) applies;
  /// sizes, weights and line heights never depend on the choice.
  static String? familyFor(FontChoice choice) => switch (choice) {
        FontChoice.wenkai => displayFamily,
        FontChoice.system => null,
      };

  /// Explicit family for previewing `system` while WenKai is still active.
  /// A `null` family inherits the surrounding default style, which there is
  /// WenKai, so a preview must name the platform default instead.
  static const systemPreviewFamily = 'sans-serif';

  /// Replaces only the family of [style], keeping every other property.
  /// [TextStyle.copyWith] keeps the old family when passed `null`, so the
  /// style is rebuilt field by field to let `system` really drop WenKai.
  static TextStyle withFamily(TextStyle style, FontChoice choice) => TextStyle(
        inherit: style.inherit,
        color: style.color,
        backgroundColor: style.backgroundColor,
        fontSize: style.fontSize,
        fontWeight: style.fontWeight,
        fontStyle: style.fontStyle,
        letterSpacing: style.letterSpacing,
        wordSpacing: style.wordSpacing,
        textBaseline: style.textBaseline,
        height: style.height,
        leadingDistribution: style.leadingDistribution,
        locale: style.locale,
        foreground: style.foreground,
        background: style.background,
        shadows: style.shadows,
        fontFeatures: style.fontFeatures,
        fontVariations: style.fontVariations,
        decoration: style.decoration,
        decorationColor: style.decorationColor,
        decorationStyle: style.decorationStyle,
        decorationThickness: style.decorationThickness,
        debugLabel: style.debugLabel,
        overflow: style.overflow,
        fontFamily: familyFor(choice),
        fontFamilyFallback: bodyFallback,
      );

  static const display = TextStyle(
    fontFamily: titleFamily,
    fontFamilyFallback: bodyFallback,
    fontSize: 30,
    fontWeight: FontWeight.w600,
    height: 1.24,
    color: ink,
  );

  /// Shared title for the primary tabs (`UI-006`: ceiling raised to 1.40x).
  static const tabTitle = TextStyle(
    fontFamily: titleFamily,
    fontFamilyFallback: bodyFallback,
    fontSize: 26,
    fontWeight: FontWeight.w600,
    height: 1.24,
    color: ink,
  );
  static const tabTitleMaxScale = 1.40;
  static const pageTitle = TextStyle(
    fontFamily: titleFamily,
    fontFamilyFallback: bodyFallback,
    fontSize: 20,
    fontWeight: FontWeight.w600,
    height: 1.28,
    color: ink,
  );
  static const detailTitle = TextStyle(
    fontFamily: titleFamily,
    fontFamilyFallback: bodyFallback,
    fontSize: 20.5,
    fontWeight: FontWeight.w600,
    height: 1.32,
    color: ink,
  );
  static const dayHeading = TextStyle(
    fontFamily: bodyFamily,
    fontFamilyFallback: bodyFallback,
    fontSize: 13.5,
    fontWeight: FontWeight.w500,
    height: 1.35,
    fontFeatures: [FontFeature.tabularFigures()],
    color: muted,
  );
  static const section = TextStyle(
    fontFamily: bodyFamily,
    fontFamilyFallback: bodyFallback,
    fontSize: 16.5,
    color: ink,
    fontWeight: FontWeight.w600,
    height: 1.36,
  );
  static const compactSection = TextStyle(
    fontFamily: bodyFamily,
    fontFamilyFallback: bodyFallback,
    fontSize: 15,
    color: ink,
    fontWeight: FontWeight.w600,
    height: 1.35,
  );
  static const cardTitleStandard = TextStyle(
    fontFamily: bodyFamily,
    fontFamilyFallback: bodyFallback,
    fontSize: 16,
    fontWeight: FontWeight.w500,
    height: 1.36,
    color: ink,
  );
  static const entryTitle = TextStyle(
    fontFamily: bodyFamily,
    fontFamilyFallback: bodyFallback,
    fontSize: 15.5,
    fontWeight: FontWeight.w500,
    height: 1.36,
    color: ink,
  );
  static const cardTitleCompact = TextStyle(
    fontFamily: bodyFamily,
    fontFamilyFallback: bodyFallback,
    fontSize: 14.8,
    fontWeight: FontWeight.w500,
    height: 1.32,
    color: ink,
  );
  static const cardTitle = entryTitle;
  static const body = TextStyle(
    fontFamily: bodyFamily,
    fontFamilyFallback: bodyFallback,
    fontSize: 14.5,
    fontWeight: FontWeight.w400,
    height: 1.55,
    color: ink,
  );
  static const label = TextStyle(
    fontFamily: bodyFamily,
    fontFamilyFallback: bodyFallback,
    fontSize: 14,
    fontWeight: FontWeight.w500,
    height: 1.35,
    fontFeatures: [FontFeature.tabularFigures()],
    color: ink,
  );
  static const metadata = TextStyle(
    fontFamily: bodyFamily,
    fontFamilyFallback: bodyFallback,
    fontSize: 13,
    height: 1.42,
    fontFeatures: [FontFeature.tabularFigures()],
    color: muted,
  );
  static const metaCompact = TextStyle(
    fontFamily: bodyFamily,
    fontFamilyFallback: bodyFallback,
    fontSize: 12.5,
    height: 1.4,
    fontFeatures: [FontFeature.tabularFigures()],
    color: muted,
  );
  static const caption = TextStyle(
    fontFamily: bodyFamily,
    fontFamilyFallback: bodyFallback,
    fontSize: 12,
    height: 1.38,
    fontFeatures: [FontFeature.tabularFigures()],
    color: muted,
  );
  static const microBadge = TextStyle(
    fontFamily: bodyFamily,
    fontFamilyFallback: bodyFallback,
    fontSize: 11.5,
    fontWeight: FontWeight.w600,
    height: 1.2,
    fontFeatures: [FontFeature.tabularFigures()],
    color: muted,
  );
  static const micro = TextStyle(
    fontFamily: bodyFamily,
    fontFamilyFallback: bodyFallback,
    fontSize: 11,
    height: 1.25,
    fontFeatures: [FontFeature.tabularFigures()],
    color: muted,
  );
  static const time = TextStyle(
    fontFamily: bodyFamily,
    fontFamilyFallback: bodyFallback,
    fontSize: 14.5,
    fontWeight: FontWeight.w500,
    height: 1.3,
    fontFeatures: [FontFeature.tabularFigures()],
    color: ink,
  );
  static const timeRail = TextStyle(
    fontFamily: null,
    fontFamilyFallback: bodyFallback,
    fontSize: 12.5,
    fontWeight: FontWeight.w600,
    height: 1.2,
    fontFeatures: [FontFeature.tabularFigures()],
    color: ink,
  );
  static const statHero = TextStyle(
    fontFamily: null,
    fontFamilyFallback: bodyFallback,
    fontSize: 30,
    fontWeight: FontWeight.w700,
    height: 1.12,
    fontFeatures: [FontFeature.tabularFigures()],
    color: ink,
  );
  static const heroNumber = statHero;
  static const pillLabel = TextStyle(
    fontFamily: bodyFamily,
    fontFamilyFallback: bodyFallback,
    fontSize: 13,
    fontWeight: FontWeight.w500,
    height: 1.2,
    fontFeatures: [FontFeature.tabularFigures()],
    color: ink,
  );
  static const badge = TextStyle(
    fontFamily: null,
    fontFamilyFallback: bodyFallback,
    fontSize: 11.5,
    fontWeight: FontWeight.w600,
    height: 1.15,
    fontFeatures: [FontFeature.tabularFigures()],
    color: ink,
  );
  static const navLabel = TextStyle(
    fontFamily: null,
    fontFamilyFallback: bodyFallback,
    fontSize: 11,
    fontWeight: FontWeight.w500,
    height: 1.1,
    fontFeatures: [FontFeature.tabularFigures()],
    color: muted,
  );
}

@immutable
class JournalPalette extends ThemeExtension<JournalPalette> {
  const JournalPalette({
    required this.isDark,
    this.fontChoice = FontChoice.wenkai,
    this.isHomeStyle = false,
    required this.paper,
    required this.sheet,
    required this.sheetElevated,
    required this.parchment,
    required this.ink,
    required this.primaryFill,
    required this.accentPressed,
    required this.onPrimaryFill,
    required this.muted,
    required this.subtle,
    required this.sage,
    required this.sageBorder,
    required this.rule,
    required this.ruleStrong,
    required this.controlBorder,
    required this.controlBorderOnWell,
    required this.cardBorder,
    required this.divider,
    required this.berry,
    required this.berryBg,
    required this.berryBorder,
    required this.overdueSky,
    required this.overdueSkyBg,
    required this.examOrange,
    required this.examOrangeBg,
    required this.examOrangeBorder,
    required this.todoGreen,
    required this.todoGreenBg,
    required this.todoGreenBorder,
    required this.ochre,
    required this.ochreBg,
    required this.ochreBorder,
    required this.slate,
    required this.slateBg,
    required this.navGlassFill,
    required this.navGlassBorder,
    required this.navGlassHighlight,
    required this.ambientPrimaryGlow,
    required this.ambientWarmGlow,
    required this.cardShadowContact,
    required this.cardShadowAmbient,
    required this.cardTopHighlight,
    required this.cardEmphasisTintStart,
    required this.cardEmphasisTintEnd,
    required this.cardEmphasisBar,
    required this.cardEmphasisBarGlow,
    required this.urgencySoonBar,
    required this.urgencyUpcomingBar,
    required this.overdueBar,
    required this.stateLayerPressed,
    required this.focusRing,
    required this.scrim,
    required this.mediaViewerBg,
    required this.mediaViewerInk,
    required this.mediaViewerMuted,
    required this.onInvertedSurface,
    required this.snackActionColor,
    required this.segmentTrack,
    required this.segmentThumb,
    required this.segmentBorderColor,
    required this.segmentThumbBorderColor,
    required this.sectionHeaderFill,
    required this.buddyBody,
    required this.buddyShadow,
    required this.buddyHighlight,
    required this.buddyEye,
    required this.buddyHeart,
  });

  /// Drives every [TextStyle] this palette hands out. Defaults to WenKai so
  /// the const light/dark instances keep the shipped look.
  final FontChoice fontChoice;
  final bool isHomeStyle;

  static const light = JournalPalette(
    isDark: false,
    paper: Color(0xFFFAF7F2),
    sheet: Color(0xFFFFFFFF),
    sheetElevated: Color(0xFFFFFEFB),
    parchment: Color(0xFFF2ECE3),
    ink: Color(0xFF221F1C),
    primaryFill: Color(0xFF221F1C),
    accentPressed: Color(0xFF3A3530),
    onPrimaryFill: Color(0xFFFFFFFF),
    muted: Color(0xFF45403B),
    subtle: Color(0xFF6E685F),
    sage: Color(0xFFFDF0EC),
    sageBorder: Color(0xFFEFC8BE),
    rule: Color(0xFFE6DFD5),
    ruleStrong: Color(0xFF8A8276),
    controlBorder: Color(0xFF8A8276),
    controlBorderOnWell: Color(0xFF8A8276),
    cardBorder: Color(0xFFE3DBD0),
    divider: Color(0xFFECE6DC),
    berry: Color(0xFFB83227),
    berryBg: Color(0xFFFDF0EC),
    berryBorder: Color(0xFFEFC8BE),
    overdueSky: Color(0xFF6B655D),
    overdueSkyBg: Color(0xFFEEEAE3),
    examOrange: Color(0xFFB45309),
    examOrangeBg: Color(0xFFFEF3E4),
    examOrangeBorder: Color(0xFFF0D1A8),
    todoGreen: Color(0xFF2B7A4B),
    todoGreenBg: Color(0xFFEBF6EE),
    todoGreenBorder: Color(0xFFBEE0C9),
    ochre: Color(0xFF7A5E2D),
    ochreBg: Color(0xFFF6EFE0),
    ochreBorder: Color(0xFFE3D3B1),
    slate: Color(0xFFC53F2B),
    slateBg: Color(0xFFFDF0EC),
    navGlassFill: Color(0xF7FFFDF9),
    navGlassBorder: Color(0xFFDDD5C9),
    navGlassHighlight: Color(0x80FFFFFF),
    ambientPrimaryGlow: Color(0x00C53F2B),
    ambientWarmGlow: Color(0x0AE09A6B),
    cardShadowContact: Color(0x0C3A2B1C),
    cardShadowAmbient: Color(0x0B2C2218),
    cardTopHighlight: Color(0x88FFFFFF),
    cardEmphasisTintStart: Color(0x12C53F2B),
    cardEmphasisTintEnd: Color(0x00C53F2B),
    cardEmphasisBar: Color(0xFFB86F24),
    cardEmphasisBarGlow: Color(0x00B86F24),
    urgencySoonBar: Color(0xFFC53F2B),
    urgencyUpcomingBar: Color(0xFF8C7A65),
    overdueBar: Color(0xFF8A8276),
    stateLayerPressed: Color(0x1AC53F2B),
    focusRing: Color(0x3DC53F2B),
    scrim: Color(0x52221F1C),
    mediaViewerBg: Color(0xFF121110),
    mediaViewerInk: Color(0xFFF2EEE7),
    mediaViewerMuted: Color(0xFFC7C1B8),
    onInvertedSurface: Color(0xFFFFFFFF),
    snackActionColor: Color(0xFFFDF0EC),
    segmentTrack: Color(0xFFF2ECE3),
    segmentThumb: Color(0xFFFFFFFF),
    segmentBorderColor: Color(0xFFD4CABD),
    segmentThumbBorderColor: Color(0x00FFFFFF),
    sectionHeaderFill: Color(0xFFF6F2EA),
    buddyBody: Color(0xFFC96444),
    buddyShadow: Color(0xFFA54C30),
    buddyHighlight: Color(0xFFE38B6E),
    buddyEye: Color(0xFF1F2328),
    buddyHeart: Color(0xFFD64B3C),
  );

  // "Paper & Ink Terracotta" warm charcoal dark palette: avoids pure #000/#FFF glare.
  static const dark = JournalPalette(
    isDark: true,
    paper: Color(0xFF181715),
    sheet: Color(0xFF1F1E1B),
    sheetElevated: Color(0xFF262420),
    parchment: Color(0xFF2B2925),
    ink: Color(0xFFF2EEE7),
    primaryFill: Color(0xFFF0EAE1),
    accentPressed: Color(0xFFDCD5CA),
    onPrimaryFill: Color(0xFF1A1513),
    muted: Color(0xFFC7C1B8),
    subtle: Color(0xFF9E988E),
    sage: Color(0xFF33221E),
    sageBorder: Color(0xFF6B3D32),
    rule: Color(0xFF2F2D28),
    ruleStrong: Color(0xFF7E786D),
    controlBorder: Color(0xFF7E786D),
    controlBorderOnWell: Color(0xFF8A8377),
    cardBorder: Color(0xFF34312C),
    divider: Color(0x14FFF6E8),
    berry: Color(0xFFEC776A),
    berryBg: Color(0xFF33221E),
    berryBorder: Color(0xFF6B3D32),
    overdueSky: Color(0xFFA59F95),
    overdueSkyBg: Color(0xFF2A2825),
    examOrange: Color(0xFFF0AA64),
    examOrangeBg: Color(0xFF33271D),
    examOrangeBorder: Color(0xFF61462E),
    todoGreen: Color(0xFF66C78C),
    todoGreenBg: Color(0xFF1F3026),
    todoGreenBorder: Color(0xFF345742),
    ochre: Color(0xFFD9B878),
    ochreBg: Color(0xFF2E291F),
    ochreBorder: Color(0xFF594D36),
    slate: Color(0xFFE56B55),
    slateBg: Color(0xFF33221E),
    navGlassFill: Color(0xF7262420),
    navGlassBorder: Color(0xFF3A3731),
    navGlassHighlight: Color(0x1EFFF6E8),
    ambientPrimaryGlow: Color(0x00E56B55),
    ambientWarmGlow: Color(0x0AE09A6B),
    cardShadowContact: Color(0x2E000000),
    cardShadowAmbient: Color(0x42000000),
    cardTopHighlight: Color(0x12FFF6E8),
    cardEmphasisTintStart: Color(0x1CE56B55),
    cardEmphasisTintEnd: Color(0x00E56B55),
    cardEmphasisBar: Color(0xFFE6AC62),
    cardEmphasisBarGlow: Color(0x00E6AC62),
    urgencySoonBar: Color(0xFFE56B55),
    urgencyUpcomingBar: Color(0xFFA69783),
    overdueBar: Color(0xFF8A8377),
    stateLayerPressed: Color(0x24E56B55),
    focusRing: Color(0x4DE56B55),
    scrim: Color(0x800B0A09),
    mediaViewerBg: Color(0xFF121110),
    mediaViewerInk: Color(0xFFF2EEE7),
    mediaViewerMuted: Color(0xFFC7C1B8),
    onInvertedSurface: Color(0xFF1A1513),
    snackActionColor: Color(0xFFA33221),
    segmentTrack: Color(0xFF1D1C19),
    segmentThumb: Color(0xFF35342F),
    segmentBorderColor: Color(0xFF3A3731),
    segmentThumbBorderColor: Color(0xFF4E4A42),
    sectionHeaderFill: Color(0xFF24221E),
    buddyBody: Color(0xFFE5896B),
    buddyShadow: Color(0xFFC46B4E),
    buddyHighlight: Color(0xFFF3AD94),
    buddyEye: Color(0xFF191816),
    buddyHeart: Color(0xFFF27B6D),
  );

  final bool isDark;
  final Color paper;
  final Color sheet;
  final Color sheetElevated;
  final Color parchment;
  final Color ink;
  final Color primaryFill;
  final Color accentPressed;
  final Color onPrimaryFill;
  final Color muted;
  final Color subtle;
  final Color sage;
  final Color sageBorder;
  final Color rule;
  final Color ruleStrong;
  final Color controlBorder;
  final Color controlBorderOnWell;
  final Color cardBorder;
  final Color divider;
  final Color berry;
  final Color berryBg;
  final Color berryBorder;
  final Color overdueSky;
  final Color overdueSkyBg;
  final Color examOrange;
  final Color examOrangeBg;
  final Color examOrangeBorder;
  final Color todoGreen;
  final Color todoGreenBg;
  final Color todoGreenBorder;
  final Color ochre;
  final Color ochreBg;
  final Color ochreBorder;
  final Color slate;
  final Color slateBg;
  final Color navGlassFill;
  final Color navGlassBorder;
  final Color navGlassHighlight;
  final Color ambientPrimaryGlow;
  final Color ambientWarmGlow;
  final Color cardShadowContact;
  final Color cardShadowAmbient;
  final Color cardTopHighlight;
  final Color cardEmphasisTintStart;
  final Color cardEmphasisTintEnd;
  final Color cardEmphasisBar;
  final Color cardEmphasisBarGlow;
  final Color urgencySoonBar;
  final Color urgencyUpcomingBar;
  final Color overdueBar;
  final Color stateLayerPressed;
  final Color focusRing;
  final Color scrim;
  final Color mediaViewerBg;
  final Color mediaViewerInk;
  final Color mediaViewerMuted;
  final Color onInvertedSurface;
  final Color snackActionColor;
  final Color segmentTrack;
  final Color segmentThumb;
  final Color segmentBorderColor;
  final Color segmentThumbBorderColor;
  final Color sectionHeaderFill;
  final Color buddyBody;
  final Color buddyShadow;
  final Color buddyHighlight;
  final Color buddyEye;
  final Color buddyHeart;

  static const _lightCourseDots = [
    Color(0xFF5E7496), // Indigo
    Color(0xFF5D7A66), // Sage
    Color(0xFFA86653), // Terracotta
    Color(0xFF7D6A8F), // Mauve
    Color(0xFF4B787D), // Mist teal
    Color(0xFF967643), // Ochre
    Color(0xFF52756E), // Pine
    Color(0xFF9E6479), // Dusty rose
  ];

  static const _darkCourseDots = [
    Color(0xFF93A8CA),
    Color(0xFF96B49E),
    Color(0xFFD49B88),
    Color(0xFFB3A0C6),
    Color(0xFF86B9BE),
    Color(0xFFC8AF82),
    Color(0xFF91AEA7),
    Color(0xFFC99CB0),
  ];

  Color courseDotColor(String courseIdentity) {
    // FNV-1a over UTF-8 bytes keeps the same slot across app restarts.
    var hash = 0x811C9DC5;
    for (final byte in utf8.encode(courseIdentity)) {
      hash = ((hash ^ byte) * 0x01000193) & 0xFFFFFFFF;
    }
    final colors = isDark ? _darkCourseDots : _lightCourseDots;
    return colors[hash % colors.length];
  }

  /// Soft paper-pastel palette triple `(bg, fg, border)` for timetable course
  /// blocks, deterministically keyed by course name across app restarts.
  ({Color bg, Color fg, Color border}) courseBlockColors(
      String courseIdentity) {
    final dot = courseDotColor(courseIdentity);
    final fg = Color.lerp(dot, ink, isDark ? 0.30 : 0.42)!;
    final bg = Color.lerp(sheet, dot, isDark ? 0.18 : 0.10)!;
    final border = Color.lerp(cardBorder, dot, isDark ? 0.42 : 0.34)!;
    return (bg: bg, fg: fg, border: border);
  }

  Color get accent => slate;

  /// Segmented control borders derived from stored interpolated colors (`UI-116`).
  Border? get segmentBorder => segmentBorderColor.a <= 0.004
      ? null
      : Border.all(color: segmentBorderColor, width: 0.7);
  Border? get segmentThumbBorder => segmentThumbBorderColor.a <= 0.004
      ? null
      : Border.all(color: segmentThumbBorderColor, width: 0.8);

  String? get fontFamily => Journal.familyFor(fontChoice);

  TextStyle _role(TextStyle style, Color color) =>
      Journal.withFamily(style, fontChoice).copyWith(color: color);

  TextStyle _tabularSystemRole(TextStyle style, Color color) =>
      style.copyWith(color: color);

  TextStyle get display => _role(Journal.display, ink);
  TextStyle get tabTitle => _role(Journal.tabTitle, ink);
  TextStyle get pageTitle => _role(Journal.pageTitle, ink);
  TextStyle get detailTitle => _role(Journal.detailTitle, ink);
  TextStyle get dayHeading => _role(Journal.dayHeading, muted);
  TextStyle get section => _role(Journal.section, ink);
  TextStyle get compactSection => _role(Journal.compactSection, ink);
  TextStyle get cardTitleStandard => _role(Journal.cardTitleStandard, ink);
  TextStyle get entryTitle => _role(Journal.entryTitle, ink);
  TextStyle get cardTitleCompact => _role(Journal.cardTitleCompact, ink);
  TextStyle get cardTitle => entryTitle;
  TextStyle get body => _role(Journal.body, ink);
  TextStyle get label => _role(Journal.label, ink);
  TextStyle get metadata => _role(Journal.metadata, muted);
  TextStyle get metaCompact => _role(Journal.metaCompact, muted);
  TextStyle get caption => _role(Journal.caption, muted);
  TextStyle get microBadge => _role(Journal.microBadge, muted);
  TextStyle get micro => _role(Journal.micro, muted);
  TextStyle get time => _role(Journal.time, ink);
  TextStyle get timeRail => _tabularSystemRole(Journal.timeRail, ink);
  TextStyle get statHero => _tabularSystemRole(Journal.statHero, ink);
  TextStyle get heroNumber => statHero;
  TextStyle get pillLabel => _role(Journal.pillLabel, ink);
  TextStyle get badge => _tabularSystemRole(Journal.badge, ink);
  TextStyle get navLabel => _tabularSystemRole(Journal.navLabel, muted);

  @override
  JournalPalette copyWith({
    bool? isDark,
    FontChoice? fontChoice,
    bool? isHomeStyle,
    Color? paper,
    Color? sheet,
    Color? sheetElevated,
    Color? parchment,
    Color? ink,
    Color? primaryFill,
    Color? accentPressed,
    Color? onPrimaryFill,
    Color? muted,
    Color? subtle,
    Color? sage,
    Color? sageBorder,
    Color? rule,
    Color? ruleStrong,
    Color? controlBorder,
    Color? controlBorderOnWell,
    Color? cardBorder,
    Color? divider,
    Color? berry,
    Color? berryBg,
    Color? berryBorder,
    Color? overdueSky,
    Color? overdueSkyBg,
    Color? examOrange,
    Color? examOrangeBg,
    Color? examOrangeBorder,
    Color? todoGreen,
    Color? todoGreenBg,
    Color? todoGreenBorder,
    Color? ochre,
    Color? ochreBg,
    Color? ochreBorder,
    Color? slate,
    Color? slateBg,
    Color? navGlassFill,
    Color? navGlassBorder,
    Color? navGlassHighlight,
    Color? ambientPrimaryGlow,
    Color? ambientWarmGlow,
    Color? cardShadowContact,
    Color? cardShadowAmbient,
    Color? cardTopHighlight,
    Color? cardEmphasisTintStart,
    Color? cardEmphasisTintEnd,
    Color? cardEmphasisBar,
    Color? cardEmphasisBarGlow,
    Color? urgencySoonBar,
    Color? urgencyUpcomingBar,
    Color? overdueBar,
    Color? stateLayerPressed,
    Color? focusRing,
    Color? scrim,
    Color? mediaViewerBg,
    Color? mediaViewerInk,
    Color? mediaViewerMuted,
    Color? onInvertedSurface,
    Color? snackActionColor,
    Color? segmentTrack,
    Color? segmentThumb,
    Color? segmentBorderColor,
    Color? segmentThumbBorderColor,
    Color? sectionHeaderFill,
    Color? buddyBody,
    Color? buddyShadow,
    Color? buddyHighlight,
    Color? buddyEye,
    Color? buddyHeart,
  }) =>
      JournalPalette(
        isDark: isDark ?? this.isDark,
        fontChoice: fontChoice ?? this.fontChoice,
        isHomeStyle: isHomeStyle ?? this.isHomeStyle,
        paper: paper ?? this.paper,
        sheet: sheet ?? this.sheet,
        sheetElevated: sheetElevated ?? this.sheetElevated,
        parchment: parchment ?? this.parchment,
        ink: ink ?? this.ink,
        primaryFill: primaryFill ?? this.primaryFill,
        accentPressed: accentPressed ?? this.accentPressed,
        onPrimaryFill: onPrimaryFill ?? this.onPrimaryFill,
        muted: muted ?? this.muted,
        subtle: subtle ?? this.subtle,
        sage: sage ?? this.sage,
        sageBorder: sageBorder ?? this.sageBorder,
        rule: rule ?? this.rule,
        ruleStrong: ruleStrong ?? this.ruleStrong,
        controlBorder: controlBorder ?? this.controlBorder,
        controlBorderOnWell: controlBorderOnWell ?? this.controlBorderOnWell,
        cardBorder: cardBorder ?? this.cardBorder,
        divider: divider ?? this.divider,
        berry: berry ?? this.berry,
        berryBg: berryBg ?? this.berryBg,
        berryBorder: berryBorder ?? this.berryBorder,
        overdueSky: overdueSky ?? this.overdueSky,
        overdueSkyBg: overdueSkyBg ?? this.overdueSkyBg,
        examOrange: examOrange ?? this.examOrange,
        examOrangeBg: examOrangeBg ?? this.examOrangeBg,
        examOrangeBorder: examOrangeBorder ?? this.examOrangeBorder,
        todoGreen: todoGreen ?? this.todoGreen,
        todoGreenBg: todoGreenBg ?? this.todoGreenBg,
        todoGreenBorder: todoGreenBorder ?? this.todoGreenBorder,
        ochre: ochre ?? this.ochre,
        ochreBg: ochreBg ?? this.ochreBg,
        ochreBorder: ochreBorder ?? this.ochreBorder,
        slate: slate ?? this.slate,
        slateBg: slateBg ?? this.slateBg,
        navGlassFill: navGlassFill ?? this.navGlassFill,
        navGlassBorder: navGlassBorder ?? this.navGlassBorder,
        navGlassHighlight: navGlassHighlight ?? this.navGlassHighlight,
        ambientPrimaryGlow: ambientPrimaryGlow ?? this.ambientPrimaryGlow,
        ambientWarmGlow: ambientWarmGlow ?? this.ambientWarmGlow,
        cardShadowContact: cardShadowContact ?? this.cardShadowContact,
        cardShadowAmbient: cardShadowAmbient ?? this.cardShadowAmbient,
        cardTopHighlight: cardTopHighlight ?? this.cardTopHighlight,
        cardEmphasisTintStart:
            cardEmphasisTintStart ?? this.cardEmphasisTintStart,
        cardEmphasisTintEnd: cardEmphasisTintEnd ?? this.cardEmphasisTintEnd,
        cardEmphasisBar: cardEmphasisBar ?? this.cardEmphasisBar,
        cardEmphasisBarGlow: cardEmphasisBarGlow ?? this.cardEmphasisBarGlow,
        urgencySoonBar: urgencySoonBar ?? this.urgencySoonBar,
        urgencyUpcomingBar: urgencyUpcomingBar ?? this.urgencyUpcomingBar,
        overdueBar: overdueBar ?? this.overdueBar,
        stateLayerPressed: stateLayerPressed ?? this.stateLayerPressed,
        focusRing: focusRing ?? this.focusRing,
        scrim: scrim ?? this.scrim,
        mediaViewerBg: mediaViewerBg ?? this.mediaViewerBg,
        mediaViewerInk: mediaViewerInk ?? this.mediaViewerInk,
        mediaViewerMuted: mediaViewerMuted ?? this.mediaViewerMuted,
        onInvertedSurface: onInvertedSurface ?? this.onInvertedSurface,
        snackActionColor: snackActionColor ?? this.snackActionColor,
        segmentTrack: segmentTrack ?? this.segmentTrack,
        segmentThumb: segmentThumb ?? this.segmentThumb,
        segmentBorderColor: segmentBorderColor ?? this.segmentBorderColor,
        segmentThumbBorderColor:
            segmentThumbBorderColor ?? this.segmentThumbBorderColor,
        sectionHeaderFill: sectionHeaderFill ?? this.sectionHeaderFill,
        buddyBody: buddyBody ?? this.buddyBody,
        buddyShadow: buddyShadow ?? this.buddyShadow,
        buddyHighlight: buddyHighlight ?? this.buddyHighlight,
        buddyEye: buddyEye ?? this.buddyEye,
        buddyHeart: buddyHeart ?? this.buddyHeart,
      );

  @override
  JournalPalette lerp(covariant JournalPalette? other, double t) {
    if (other == null) return this;
    if (t <= 0) return this;
    if (t >= 1) return other;
    return JournalPalette(
      isDark: t < 0.5 ? isDark : other.isDark,
      // Family is discrete: never settle mid-transition on a third state.
      fontChoice: t < 0.5 ? fontChoice : other.fontChoice,
      isHomeStyle: t < 0.5 ? isHomeStyle : other.isHomeStyle,
      paper: Color.lerp(paper, other.paper, t)!,
      sheet: Color.lerp(sheet, other.sheet, t)!,
      sheetElevated: Color.lerp(sheetElevated, other.sheetElevated, t)!,
      parchment: Color.lerp(parchment, other.parchment, t)!,
      ink: Color.lerp(ink, other.ink, t)!,
      primaryFill: Color.lerp(primaryFill, other.primaryFill, t)!,
      accentPressed: Color.lerp(accentPressed, other.accentPressed, t)!,
      onPrimaryFill: Color.lerp(onPrimaryFill, other.onPrimaryFill, t)!,
      muted: Color.lerp(muted, other.muted, t)!,
      subtle: Color.lerp(subtle, other.subtle, t)!,
      sage: Color.lerp(sage, other.sage, t)!,
      sageBorder: Color.lerp(sageBorder, other.sageBorder, t)!,
      rule: Color.lerp(rule, other.rule, t)!,
      ruleStrong: Color.lerp(ruleStrong, other.ruleStrong, t)!,
      controlBorder: Color.lerp(controlBorder, other.controlBorder, t)!,
      controlBorderOnWell:
          Color.lerp(controlBorderOnWell, other.controlBorderOnWell, t)!,
      cardBorder: Color.lerp(cardBorder, other.cardBorder, t)!,
      divider: Color.lerp(divider, other.divider, t)!,
      berry: Color.lerp(berry, other.berry, t)!,
      berryBg: Color.lerp(berryBg, other.berryBg, t)!,
      berryBorder: Color.lerp(berryBorder, other.berryBorder, t)!,
      overdueSky: Color.lerp(overdueSky, other.overdueSky, t)!,
      overdueSkyBg: Color.lerp(overdueSkyBg, other.overdueSkyBg, t)!,
      examOrange: Color.lerp(examOrange, other.examOrange, t)!,
      examOrangeBg: Color.lerp(examOrangeBg, other.examOrangeBg, t)!,
      examOrangeBorder:
          Color.lerp(examOrangeBorder, other.examOrangeBorder, t)!,
      todoGreen: Color.lerp(todoGreen, other.todoGreen, t)!,
      todoGreenBg: Color.lerp(todoGreenBg, other.todoGreenBg, t)!,
      todoGreenBorder: Color.lerp(todoGreenBorder, other.todoGreenBorder, t)!,
      ochre: Color.lerp(ochre, other.ochre, t)!,
      ochreBg: Color.lerp(ochreBg, other.ochreBg, t)!,
      ochreBorder: Color.lerp(ochreBorder, other.ochreBorder, t)!,
      slate: Color.lerp(slate, other.slate, t)!,
      slateBg: Color.lerp(slateBg, other.slateBg, t)!,
      navGlassFill: Color.lerp(navGlassFill, other.navGlassFill, t)!,
      navGlassBorder: Color.lerp(navGlassBorder, other.navGlassBorder, t)!,
      navGlassHighlight:
          Color.lerp(navGlassHighlight, other.navGlassHighlight, t)!,
      ambientPrimaryGlow:
          Color.lerp(ambientPrimaryGlow, other.ambientPrimaryGlow, t)!,
      ambientWarmGlow: Color.lerp(ambientWarmGlow, other.ambientWarmGlow, t)!,
      cardShadowContact:
          Color.lerp(cardShadowContact, other.cardShadowContact, t)!,
      cardShadowAmbient:
          Color.lerp(cardShadowAmbient, other.cardShadowAmbient, t)!,
      cardTopHighlight:
          Color.lerp(cardTopHighlight, other.cardTopHighlight, t)!,
      cardEmphasisTintStart:
          Color.lerp(cardEmphasisTintStart, other.cardEmphasisTintStart, t)!,
      cardEmphasisTintEnd:
          Color.lerp(cardEmphasisTintEnd, other.cardEmphasisTintEnd, t)!,
      cardEmphasisBar: Color.lerp(cardEmphasisBar, other.cardEmphasisBar, t)!,
      cardEmphasisBarGlow:
          Color.lerp(cardEmphasisBarGlow, other.cardEmphasisBarGlow, t)!,
      urgencySoonBar: Color.lerp(urgencySoonBar, other.urgencySoonBar, t)!,
      urgencyUpcomingBar:
          Color.lerp(urgencyUpcomingBar, other.urgencyUpcomingBar, t)!,
      overdueBar: Color.lerp(overdueBar, other.overdueBar, t)!,
      stateLayerPressed:
          Color.lerp(stateLayerPressed, other.stateLayerPressed, t)!,
      focusRing: Color.lerp(focusRing, other.focusRing, t)!,
      scrim: Color.lerp(scrim, other.scrim, t)!,
      mediaViewerBg: Color.lerp(mediaViewerBg, other.mediaViewerBg, t)!,
      mediaViewerInk: Color.lerp(mediaViewerInk, other.mediaViewerInk, t)!,
      mediaViewerMuted:
          Color.lerp(mediaViewerMuted, other.mediaViewerMuted, t)!,
      onInvertedSurface:
          Color.lerp(onInvertedSurface, other.onInvertedSurface, t)!,
      snackActionColor:
          Color.lerp(snackActionColor, other.snackActionColor, t)!,
      segmentTrack: Color.lerp(segmentTrack, other.segmentTrack, t)!,
      segmentThumb: Color.lerp(segmentThumb, other.segmentThumb, t)!,
      segmentBorderColor:
          Color.lerp(segmentBorderColor, other.segmentBorderColor, t)!,
      segmentThumbBorderColor: Color.lerp(
        segmentThumbBorderColor,
        other.segmentThumbBorderColor,
        t,
      )!,
      sectionHeaderFill:
          Color.lerp(sectionHeaderFill, other.sectionHeaderFill, t)!,
      buddyBody: Color.lerp(buddyBody, other.buddyBody, t)!,
      buddyShadow: Color.lerp(buddyShadow, other.buddyShadow, t)!,
      buddyHighlight: Color.lerp(buddyHighlight, other.buddyHighlight, t)!,
      buddyEye: Color.lerp(buddyEye, other.buddyEye, t)!,
      buddyHeart: Color.lerp(buddyHeart, other.buddyHeart, t)!,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is JournalPalette &&
          isDark == other.isDark &&
          fontChoice == other.fontChoice &&
          paper == other.paper &&
          sheet == other.sheet &&
          sheetElevated == other.sheetElevated &&
          parchment == other.parchment &&
          ink == other.ink &&
          primaryFill == other.primaryFill &&
          accentPressed == other.accentPressed &&
          onPrimaryFill == other.onPrimaryFill &&
          muted == other.muted &&
          subtle == other.subtle &&
          sage == other.sage &&
          sageBorder == other.sageBorder &&
          rule == other.rule &&
          ruleStrong == other.ruleStrong &&
          controlBorder == other.controlBorder &&
          controlBorderOnWell == other.controlBorderOnWell &&
          cardBorder == other.cardBorder &&
          divider == other.divider &&
          berry == other.berry &&
          berryBg == other.berryBg &&
          berryBorder == other.berryBorder &&
          overdueSky == other.overdueSky &&
          overdueSkyBg == other.overdueSkyBg &&
          examOrange == other.examOrange &&
          examOrangeBg == other.examOrangeBg &&
          examOrangeBorder == other.examOrangeBorder &&
          todoGreen == other.todoGreen &&
          todoGreenBg == other.todoGreenBg &&
          todoGreenBorder == other.todoGreenBorder &&
          ochre == other.ochre &&
          ochreBg == other.ochreBg &&
          ochreBorder == other.ochreBorder &&
          slate == other.slate &&
          slateBg == other.slateBg &&
          navGlassFill == other.navGlassFill &&
          navGlassBorder == other.navGlassBorder &&
          navGlassHighlight == other.navGlassHighlight &&
          ambientPrimaryGlow == other.ambientPrimaryGlow &&
          ambientWarmGlow == other.ambientWarmGlow &&
          cardShadowContact == other.cardShadowContact &&
          cardShadowAmbient == other.cardShadowAmbient &&
          cardTopHighlight == other.cardTopHighlight &&
          cardEmphasisTintStart == other.cardEmphasisTintStart &&
          cardEmphasisTintEnd == other.cardEmphasisTintEnd &&
          cardEmphasisBar == other.cardEmphasisBar &&
          cardEmphasisBarGlow == other.cardEmphasisBarGlow &&
          urgencySoonBar == other.urgencySoonBar &&
          urgencyUpcomingBar == other.urgencyUpcomingBar &&
          overdueBar == other.overdueBar &&
          stateLayerPressed == other.stateLayerPressed &&
          focusRing == other.focusRing &&
          scrim == other.scrim &&
          mediaViewerBg == other.mediaViewerBg &&
          mediaViewerInk == other.mediaViewerInk &&
          mediaViewerMuted == other.mediaViewerMuted &&
          onInvertedSurface == other.onInvertedSurface &&
          snackActionColor == other.snackActionColor &&
          segmentTrack == other.segmentTrack &&
          segmentThumb == other.segmentThumb &&
          segmentBorderColor == other.segmentBorderColor &&
          segmentThumbBorderColor == other.segmentThumbBorderColor &&
          sectionHeaderFill == other.sectionHeaderFill &&
          buddyBody == other.buddyBody &&
          buddyShadow == other.buddyShadow &&
          buddyHighlight == other.buddyHighlight &&
          buddyEye == other.buddyEye &&
          buddyHeart == other.buddyHeart;

  @override
  int get hashCode => Object.hashAll([
        isDark,
        fontChoice,
        paper,
        sheet,
        sheetElevated,
        parchment,
        ink,
        primaryFill,
        accentPressed,
        onPrimaryFill,
        muted,
        subtle,
        sage,
        sageBorder,
        rule,
        ruleStrong,
        controlBorder,
        controlBorderOnWell,
        cardBorder,
        divider,
        berry,
        berryBg,
        berryBorder,
        overdueSky,
        overdueSkyBg,
        examOrange,
        examOrangeBg,
        examOrangeBorder,
        todoGreen,
        todoGreenBg,
        todoGreenBorder,
        ochre,
        ochreBg,
        ochreBorder,
        slate,
        slateBg,
        navGlassFill,
        navGlassBorder,
        navGlassHighlight,
        ambientPrimaryGlow,
        ambientWarmGlow,
        cardShadowContact,
        cardShadowAmbient,
        cardTopHighlight,
        cardEmphasisTintStart,
        cardEmphasisTintEnd,
        cardEmphasisBar,
        cardEmphasisBarGlow,
        urgencySoonBar,
        urgencyUpcomingBar,
        overdueBar,
        stateLayerPressed,
        focusRing,
        scrim,
        mediaViewerBg,
        mediaViewerInk,
        mediaViewerMuted,
        onInvertedSurface,
        snackActionColor,
        segmentTrack,
        segmentThumb,
        segmentBorderColor,
        segmentThumbBorderColor,
        sectionHeaderFill,
        buddyBody,
        buddyShadow,
        buddyHighlight,
        buddyEye,
        buddyHeart,
      ]);
}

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
    double base = 24.0,
  ]) =>
      base + MediaQuery.paddingOf(context).bottom;

  static EdgeInsets subpagePadding(
    BuildContext context, {
    double horizontal = 16.0,
    double top = 10.0,
    double bottom = 24.0,
  }) =>
      EdgeInsets.fromLTRB(
        horizontal,
        top,
        horizontal,
        subpageBottomPadding(context, bottom),
      );

  static bool isLargeText(BuildContext context) =>
      MediaQuery.textScalerOf(context).scale(14) >= 18.0;

  static Duration motionDuration(
    BuildContext context, [
    Duration normal = const Duration(milliseconds: 180),
  ]) =>
      JournalMotion.duration(context, normal);
}

/// Caps system text scaling for primary tab titles so every tab title keeps
/// the same size and never needs scale-down fitting.
class JournalTabTitleScale extends StatelessWidget {
  const JournalTabTitleScale({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => MediaQuery.withClampedTextScaling(
        maxScaleFactor: Journal.tabTitleMaxScale,
        child: child,
      );
}

class JournalHeading extends StatelessWidget {
  const JournalHeading(this.title,
      {super.key,
      this.bookTitle = false,
      this.trailing,
      this.trailingWidth = 48});
  final String title;
  final bool bookTitle;
  final Widget? trailing;
  final double trailingWidth;

  @override
  Widget build(BuildContext context) {
    final journal = Journal.of(context);
    return Semantics(
      header: true,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: bookTitle
                ? JournalTabTitleScale(
                    child: Text(title, style: journal.tabTitle),
                  )
                : Text(
                    title,
                    style:
                        journal.pageTitle.copyWith(fontSize: 28, height: 1.28),
                  ),
          ),
          if (trailing != null) ...[
            const SizedBox(width: 8),
            trailing!,
          ],
        ],
      ),
    );
  }
}

// Map subject keywords to quiet single-tone linear icons.
final _courseIconRules = <(RegExp, IconData)>[
  (RegExp(r'数|微积分|代数|几何|概率|统计|离散'), Icons.functions_rounded),
  (RegExp(r'物理|力学|电磁|光学|天文|电路|模电|数电'), Icons.bolt_rounded),
  (RegExp(r'化学|生物|医学|实验|药'), Icons.science_rounded),
  (
    RegExp(r'计算机|信息|安全|软件|数据|程序|编程|算法|网络|人工智能|AI|ai|Python|Java|C\+\+'),
    Icons.terminal_rounded
  ),
  (RegExp(r'英语|外语|口语|听力|语言|写作|语文|文学'), Icons.translate_rounded),
  (RegExp(r'史|纲要|马原|毛概|习概|思政|政治|法|哲学|思想'), Icons.account_balance_rounded),
  (RegExp(r'制图|机械|工程|建筑|设计|艺术|音乐|美术|影视'), Icons.architecture_rounded),
  (RegExp(r'经济|管理|金融|会计|市场|财务'), Icons.trending_up_rounded),
  (RegExp(r'体育|运动|健美|武术|篮球|足球|游泳'), Icons.directions_run_rounded),
];

IconData courseIconFor(String name) {
  for (final (pattern, icon) in _courseIconRules) {
    if (pattern.hasMatch(name)) return icon;
  }
  return Icons.menu_book_rounded;
}

class CourseMark extends StatelessWidget {
  const CourseMark(this.name, {super.key, this.size = 28, this.color});
  final String name;
  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final journal = Journal.of(context);
    return ExcludeSemantics(
      child: SizedBox.square(
        dimension: size,
        child: Center(
          child: Icon(
            courseIconFor(name),
            size: (size * 0.72).clamp(18.0, 22.0),
            color: color ?? journal.ink,
          ),
        ),
      ),
    );
  }
}

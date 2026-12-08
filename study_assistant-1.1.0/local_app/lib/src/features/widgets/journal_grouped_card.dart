import 'package:flutter/material.dart';

import '../../app/journal.dart';
import 'journal_info_popover.dart';

// Material 3 switches leave 4dp between the painted track and the switch edge.
// Pair that inset with 12dp padding to meet the card's 16dp visual edge.
const journalSwitchTilePadding = EdgeInsetsDirectional.fromSTEB(16, 2, 12, 2);

/// Shared card elevation shadows and top highlight arc (`UI-119`, `UI-131`).
abstract final class JournalCardChrome {
  static List<BoxShadow> shadows(JournalPalette journal) => [
    BoxShadow(
      color: journal.cardShadowContact,
      blurRadius: journal.isHomeStyle ? 0 : 4,
      offset: journal.isHomeStyle ? const Offset(0, 2) : const Offset(0, 1),
    ),
    BoxShadow(
      color: journal.cardShadowAmbient,
      blurRadius: journal.isHomeStyle ? 16 : 18,
      spreadRadius: journal.isHomeStyle ? -4 : -6,
      offset: const Offset(0, 6),
    ),
  ];
}

class JournalTopHighlightPainter extends CustomPainter {
  const JournalTopHighlightPainter({
    required this.highlightColor,
    required this.radius,
  });

  static const double _highlightWidth = 0.8;
  // Sits just inside the 0.8dp border, which Material paints on top.
  static const double _highlightInset = 1.2;

  final Color highlightColor;
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final cornerRadius = radius.clamp(0.0, size.shortestSide / 2).toDouble();
    const inset = _highlightInset;
    final arcRadius = cornerRadius > inset ? cornerRadius - inset : 0.0;
    final path = Path()..moveTo(inset, inset + arcRadius);
    if (arcRadius > 0) {
      path.arcToPoint(
        Offset(inset + arcRadius, inset),
        radius: Radius.circular(arcRadius),
        clockwise: true,
      );
    }
    path.lineTo(size.width - inset - arcRadius, inset);
    if (arcRadius > 0) {
      path.arcToPoint(
        Offset(size.width - inset, inset + arcRadius),
        radius: Radius.circular(arcRadius),
        clockwise: true,
      );
    }
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = _highlightWidth
        ..strokeCap = StrokeCap.round
        ..color = highlightColor,
    );
  }

  @override
  bool shouldRepaint(covariant JournalTopHighlightPainter oldDelegate) =>
      oldDelegate.highlightColor != highlightColor ||
      oldDelegate.radius != radius;
}

class JournalGroupedCard extends StatelessWidget {
  const JournalGroupedCard({
    super.key,
    required this.children,
    this.title,
    this.headerKey,
    this.trailing,
    this.infoTitle,
    this.infoItems,
    this.dividerIndent = 16.0,
    this.borderRadius = JournalRadius.lg,
    this.backgroundColor,
    this.padding = EdgeInsets.zero,
    this.emphasized = false,
    this.pinnedSpine = false,
    this.elevated = true,
  });

  final List<Widget> children;
  final String? title;
  final Key? headerKey;
  final Widget? trailing;
  final String? infoTitle;
  final List<String>? infoItems;
  final double dividerIndent;
  final double borderRadius;
  final Color? backgroundColor;
  final EdgeInsetsGeometry padding;
  final bool emphasized;
  final bool pinnedSpine;
  final bool elevated;

  @override
  Widget build(BuildContext context) {
    final journal = Journal.of(context);
    final hasHeader =
        title != null ||
        trailing != null ||
        (infoItems != null && infoItems!.isNotEmpty);
    final hasInfo = infoItems?.isNotEmpty ?? false;
    final compactTrailingHeader = trailing != null && !hasInfo;
    final headerFill = journal.sectionHeaderFill;

    final cardSurface = Material(
      color: backgroundColor ?? journal.sheet,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(borderRadius),
        side: BorderSide(
          color: emphasized ? journal.sageBorder : journal.cardBorder,
          width: 0.9,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: CustomPaint(
        painter: emphasized || pinnedSpine
            ? JournalCardAccentPainter(
                tintStart: emphasized ? journal.cardEmphasisTintStart : null,
                tintEnd: emphasized ? journal.cardEmphasisTintEnd : null,
                spineColor: pinnedSpine ? journal.cardEmphasisBar : null,
              )
            : null,
        foregroundPainter: JournalTopHighlightPainter(
          highlightColor: journal.cardTopHighlight,
          radius: borderRadius,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (hasHeader)
              Container(
                key: headerKey,
                constraints: compactTrailingHeader
                    ? const BoxConstraints(minHeight: 43)
                    : null,
                decoration: BoxDecoration(
                  color: headerFill,
                  border: Border(
                    bottom: BorderSide(color: journal.divider, width: 0.6),
                  ),
                ),
                padding: compactTrailingHeader
                    ? const EdgeInsets.fromLTRB(
                        JournalSpacing.lg,
                        0,
                        JournalSpacing.sm,
                        0,
                      )
                    : hasInfo
                    ? const EdgeInsetsDirectional.fromSTEB(16, 6, 14, 4)
                    : const EdgeInsets.fromLTRB(
                        JournalSpacing.lg,
                        JournalSpacing.md,
                        JournalSpacing.md,
                        10,
                      ),
                child: Row(
                  children: [
                    if (title != null)
                      Expanded(
                        child: Semantics(
                          header: true,
                          child: Text(title!, style: journal.section),
                        ),
                      )
                    else
                      const Spacer(),
                    if (trailing != null) trailing!,
                    if (hasInfo)
                      JournalInfoButton(
                        alignTrailing: true,
                        title: infoTitle ?? title ?? '说明',
                        items: infoItems!,
                      ),
                  ],
                ),
              ),
            if (padding == EdgeInsets.zero)
              ..._withDividers(journal)
            else
              Padding(
                padding: padding,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: _withDividers(journal),
                ),
              ),
          ],
        ),
      ),
    );
    if (!elevated) return cardSurface;
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(borderRadius),
        boxShadow: JournalCardChrome.shadows(journal),
      ),
      child: cardSurface,
    );
  }

  List<Widget> _withDividers(JournalPalette journal) {
    if (children.isEmpty) return const [];
    final out = <Widget>[];
    for (var i = 0; i < children.length; i++) {
      out.add(children[i]);
      if (i != children.length - 1) {
        out.add(
          Divider(
            height: 0.6,
            thickness: 0.6,
            indent: dividerIndent,
            endIndent: 16,
            color: journal.divider,
          ),
        );
      }
    }
    return out;
  }
}

/// The surrounding Material clips accents to the visible card corners.
class JournalCardAccentPainter extends CustomPainter {
  const JournalCardAccentPainter({
    this.tintStart,
    this.tintEnd,
    this.spineColor,
  });

  final Color? tintStart;
  final Color? tintEnd;
  final Color? spineColor;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final start = tintStart;
    final end = tintEnd;
    if (start != null && end != null) {
      final rect = Offset.zero & size;
      canvas.drawRect(
        rect,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [start, end],
          ).createShader(rect),
      );
    }
    final spine = spineColor;
    if (spine == null) return;
    canvas.drawRect(
      Rect.fromLTWH(0, 0, 4, size.height),
      Paint()..color = spine,
    );
    final glow = Rect.fromLTWH(4, 0, 7, size.height);
    canvas.drawRect(
      glow,
      Paint()
        ..shader = LinearGradient(
          colors: [spine.withValues(alpha: 0.30), spine.withValues(alpha: 0)],
        ).createShader(glow),
    );
  }

  @override
  bool shouldRepaint(covariant JournalCardAccentPainter oldDelegate) =>
      oldDelegate.tintStart != tintStart ||
      oldDelegate.tintEnd != tintEnd ||
      oldDelegate.spineColor != spineColor;
}

class JournalGroupTile extends StatelessWidget {
  const JournalGroupTile({
    super.key,
    required this.title,
    this.titleColor,
    this.icon,
    this.iconColor,
    this.subtitle,
    this.trailingText,
    this.trailing,
    this.showChevron = true,
    this.onTap,
    this.padding,
  });

  final String title;
  final Color? titleColor;
  final IconData? icon;
  final Color? iconColor;
  final String? subtitle;
  final String? trailingText;
  final Widget? trailing;
  final bool showChevron;
  final VoidCallback? onTap;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    final journal = Journal.of(context);
    final hasChevron = trailing == null && onTap != null && showChevron;
    final hasTrailingText = trailingText != null && trailingText!.isNotEmpty;
    final trailingStyle = journal.metadata;
    final row = hasTrailingText
        ? LayoutBuilder(
            builder: (context, constraints) {
              // When the current value would take more than about a quarter of
              // the row (large text, long values), move it under the title so
              // the description keeps the full width.
              final painter = TextPainter(
                text: TextSpan(text: trailingText, style: trailingStyle),
                textScaler: MediaQuery.textScalerOf(context),
                textDirection: Directionality.of(context),
                maxLines: 1,
              )..layout();
              final valueWidth = painter.width;
              painter.dispose();
              final stacked =
                  constraints.maxWidth.isFinite &&
                  valueWidth > constraints.maxWidth * 0.24;
              return _buildRow(
                journal,
                hasChevron,
                trailingStyle,
                stackedTrailing: stacked,
              );
            },
          )
        : _buildRow(journal, hasChevron, trailingStyle, stackedTrailing: false);

    if (onTap == null) return row;
    return Material(
      color: Colors.transparent,
      child: InkWell(onTap: onTap, child: row),
    );
  }

  Widget _buildRow(
    JournalPalette journal,
    bool hasChevron,
    TextStyle trailingStyle, {
    required bool stackedTrailing,
  }) {
    final effectiveIconColor = iconColor ?? journal.ink;
    final hasTrailingText = trailingText != null && trailingText!.isNotEmpty;
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 50),
      child: Padding(
        // The 20dp chevron glyph leaves 7dp of blank space on its end.
        padding:
            padding ??
            EdgeInsetsDirectional.fromSTEB(16, 13, hasChevron ? 9 : 16, 13),
        child: Row(
          children: [
            if (icon != null) ...[
              SizedBox(
                width: 24,
                child: Icon(icon, size: 21, color: effectiveIconColor),
              ),
              const SizedBox(width: JournalSpacing.md),
            ],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    title,
                    style: titleColor == null
                        ? journal.entryTitle
                        : journal.entryTitle.copyWith(color: titleColor),
                  ),
                  if (hasTrailingText && stackedTrailing) ...[
                    const SizedBox(height: JournalSpacing.xxs),
                    Text(
                      trailingText!,
                      key: const ValueKey('journal-group-tile-stacked-value'),
                      style: trailingStyle.copyWith(color: journal.ink),
                    ),
                  ],
                  if (subtitle != null && subtitle!.isNotEmpty) ...[
                    const SizedBox(height: JournalSpacing.xxs),
                    Text(subtitle!, style: journal.metadata),
                  ],
                ],
              ),
            ),
            if (hasTrailingText && !stackedTrailing) ...[
              const SizedBox(width: JournalSpacing.sm),
              Expanded(
                child: Text(
                  trailingText!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.end,
                  style: trailingStyle,
                ),
              ),
            ],
            if (trailing != null) ...[
              const SizedBox(width: JournalSpacing.sm),
              trailing!,
            ] else if (hasChevron) ...[
              const SizedBox(width: JournalSpacing.xs),
              Icon(Icons.chevron_right_rounded, size: 20, color: journal.muted),
            ],
          ],
        ),
      ),
    );
  }
}

/// Unified external section label placed above a [JournalGroupedCard] to
/// establish consistent framing without heavy shaded card header bars.
class JournalSectionLabel extends StatelessWidget {
  const JournalSectionLabel({
    super.key,
    required this.title,
    this.trailing,
    this.topPadding = 16.0,
    this.bottomPadding = 6.0,
  });

  final String title;
  final Widget? trailing;
  final double topPadding;
  final double bottomPadding;

  @override
  Widget build(BuildContext context) {
    final journal = Journal.of(context);
    return Semantics(
      header: true,
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          JournalSpacing.xs,
          topPadding,
          JournalSpacing.xs,
          bottomPadding,
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(
                title,
                style: journal.caption.copyWith(
                  color: journal.subtle,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            if (trailing != null) trailing!,
          ],
        ),
      ),
    );
  }
}

/// Soft tonal callout strip for contextual privacy/status disclosures so
/// explanatory prose stays anchored rather than floating bare on the canvas.
class JournalCalloutBanner extends StatelessWidget {
  const JournalCalloutBanner({
    super.key,
    required this.icon,
    required this.message,
    this.toneColor,
    this.backgroundColor,
  });

  final IconData icon;
  final String message;
  final Color? toneColor;
  final Color? backgroundColor;

  @override
  Widget build(BuildContext context) {
    final journal = Journal.of(context);
    final fg = toneColor ?? journal.muted;
    final bg = backgroundColor ?? journal.parchment;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: bg,
        borderRadius: JournalRadius.mdBorder,
        border: Border.all(color: journal.rule, width: 0.7),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: JournalSpacing.md,
          vertical: 10,
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 1.5),
              child: Icon(icon, size: 16, color: fg),
            ),
            const SizedBox(width: JournalSpacing.sm),
            Expanded(
              child: Text(message, style: journal.metadata.copyWith(color: fg)),
            ),
          ],
        ),
      ),
    );
  }
}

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
          blurRadius: 0,
          offset: const Offset(0, 2),
        ),
        BoxShadow(
          color: journal.cardShadowAmbient,
          blurRadius: 16,
          spreadRadius: -4,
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
    final hasHeader = title != null ||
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
                    ? const EdgeInsets.fromLTRB(16, 0, 8, 0)
                    : hasInfo
                        ? const EdgeInsetsDirectional.fromSTEB(16, 6, 14, 4)
                        : const EdgeInsets.fromLTRB(16, 12, 12, 10),
                child: Row(
                  children: [
                    if (title != null)
                      Expanded(
                        child: Semantics(
                          header: true,
                          child: Text(
                            title!,
                            style: journal.section,
                          ),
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
        out.add(Divider(
          height: 0.6,
          thickness: 0.6,
          indent: dividerIndent,
          endIndent: 16,
          color: journal.divider,
        ));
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
        Rect.fromLTWH(0, 0, 4, size.height), Paint()..color = spine);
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
              final stacked = constraints.maxWidth.isFinite &&
                  valueWidth > constraints.maxWidth * 0.24;
              return _buildRow(journal, hasChevron, trailingStyle,
                  stackedTrailing: stacked);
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
        padding: padding ??
            EdgeInsetsDirectional.fromSTEB(16, 13, hasChevron ? 9 : 16, 13),
        child: Row(
          children: [
            if (icon != null) ...[
              SizedBox(
                width: 24,
                child: Icon(icon, size: 21, color: effectiveIconColor),
              ),
              const SizedBox(width: 12),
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
                    const SizedBox(height: 2),
                    Text(
                      trailingText!,
                      key: const ValueKey('journal-group-tile-stacked-value'),
                      style: trailingStyle.copyWith(color: journal.ink),
                    ),
                  ],
                  if (subtitle != null && subtitle!.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      subtitle!,
                      style: journal.metadata,
                    ),
                  ],
                ],
              ),
            ),
            if (hasTrailingText && !stackedTrailing) ...[
              const SizedBox(width: 8),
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
              const SizedBox(width: 8),
              trailing!,
            ] else if (hasChevron) ...[
              const SizedBox(width: 4),
              Icon(
                Icons.chevron_right_rounded,
                size: 20,
                color: journal.muted,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

import 'package:flutter/material.dart';

import '../../app/journal.dart';
import '../../app/journal_motion.dart';
import '../../app/transient_feedback.dart';
import 'package:journal_core/journal_core.dart';
import '../../domain/scope/journal_scope.dart';
import 'journal_grouped_card.dart';

Future<void> saveDisplaySetting(
  BuildContext context,
  DisplayPreferencesActions displayActions,
  DisplayPreferences next,
) async {
  final error = await displayActions.saveDisplay(next);
  if (error != null &&
      context.mounted &&
      identical(displayActions.display, next)) {
    showJournalMessage(context, error);
  }
}

class AppearanceControls extends StatelessWidget {
  const AppearanceControls({super.key, this.display, this.onMore});

  final DisplayPreferencesActions? display;
  final VoidCallback? onMore;

  @override
  Widget build(BuildContext context) {
    final journal = Journal.of(context);
    final displayActions = this.display ?? JournalScope.displayOf(context);
    final display = displayActions.display;
    final largeText = JournalLayout.isLargeText(context);
    final systemDark =
        MediaQuery.platformBrightnessOf(context) == Brightness.dark;
    final subtitleStyle = journal.metadata;

    return JournalGroupedCard(
      key: const ValueKey('appearance-and-interaction'),
      title: '外观与交互',
      dividerIndent: 52,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
            JournalSpacing.lg,
            JournalSpacing.md,
            JournalSpacing.lg,
            14,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('主题', style: journal.metadata),
              const SizedBox(height: 10),
              KeyedSubtree(
                key: const ValueKey('display-theme-mode-selector'),
                child: largeText
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (
                            var i = 0;
                            i < JournalThemeMode.values.length;
                            i++
                          ) ...[
                            if (i > 0)
                              const SizedBox(height: JournalSpacing.sm),
                            _ThemeSwatch(
                              mode: JournalThemeMode.values[i],
                              systemDark: systemDark,
                              selected:
                                  display.themeMode ==
                                  JournalThemeMode.values[i],
                              largeText: true,
                              journal: journal,
                              onTap: () {
                                JournalMotion.selectionTick(
                                  displayActions.display,
                                );
                                saveDisplaySetting(
                                  context,
                                  displayActions,
                                  displayActions.display.copyWith(
                                    themeMode: JournalThemeMode.values[i],
                                  ),
                                );
                              },
                            ),
                          ],
                        ],
                      )
                    : Row(
                        children: [
                          for (
                            var i = 0;
                            i < JournalThemeMode.values.length;
                            i++
                          ) ...[
                            if (i > 0) const SizedBox(width: 10),
                            Expanded(
                              child: _ThemeSwatch(
                                mode: JournalThemeMode.values[i],
                                systemDark: systemDark,
                                selected:
                                    display.themeMode ==
                                    JournalThemeMode.values[i],
                                largeText: false,
                                journal: journal,
                                onTap: () {
                                  JournalMotion.selectionTick(
                                    displayActions.display,
                                  );
                                  saveDisplaySetting(
                                    context,
                                    displayActions,
                                    displayActions.display.copyWith(
                                      themeMode: JournalThemeMode.values[i],
                                    ),
                                  );
                                },
                              ),
                            ),
                          ],
                        ],
                      ),
              ),
            ],
          ),
        ),
        SwitchListTile(
          contentPadding: journalSwitchTilePadding,
          secondary: Icon(
            Icons.volume_up_rounded,
            color: journal.ink,
            size: 21,
          ),
          title: Text('交互音效', style: journal.entryTitle),
          subtitle: Text('跟随媒体音量', style: subtitleStyle),
          value: display.soundEnabled,
          enableFeedback: false,
          onChanged: (value) {
            final next = displayActions.display.copyWith(soundEnabled: value);
            if (value) {
              InteractionFeedback.trigger(
                next.copyWith(hapticsEnabled: false),
                preview: true,
              );
            }
            saveDisplaySetting(context, displayActions, next);
          },
        ),
        SwitchListTile(
          contentPadding: journalSwitchTilePadding,
          secondary: Icon(
            Icons.vibration_rounded,
            color: journal.ink,
            size: 21,
          ),
          title: Text('触感反馈', style: journal.entryTitle),
          subtitle: Text('轻触按钮时短振一下', style: subtitleStyle),
          value: display.hapticsEnabled,
          enableFeedback: false,
          onChanged: (value) {
            final next = displayActions.display.copyWith(hapticsEnabled: value);
            if (value) {
              InteractionFeedback.trigger(
                next.copyWith(soundEnabled: false),
                preview: true,
              );
            }
            saveDisplaySetting(context, displayActions, next);
          },
        ),
        if (onMore != null)
          JournalGroupTile(
            icon: Icons.widgets_rounded,
            title: '显示与小组件',
            subtitle: '时间轴密度、倒计时、桌面小组件',
            onTap: onMore,
          ),
      ],
    );
  }
}

class _ThemeSwatch extends StatelessWidget {
  const _ThemeSwatch({
    required this.mode,
    required this.systemDark,
    required this.selected,
    required this.largeText,
    required this.journal,
    required this.onTap,
  });

  final JournalThemeMode mode;
  final bool systemDark;
  final bool selected;
  final bool largeText;
  final JournalPalette journal;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final label = mode == JournalThemeMode.system
        ? (largeText
              ? '跟随系统 · 当前${systemDark ? '深色' : '浅色'}'
              : '跟随系统·${systemDark ? '深' : '浅'}')
        : mode.label;
    final semanticLabel = mode == JournalThemeMode.system
        ? '跟随系统，当前${systemDark ? '深色' : '浅色'}'
        : mode.label;
    final labelStyle =
        (largeText
                ? (selected ? journal.entryTitle : journal.metadata)
                : journal.dayHeading)
            .copyWith(
              fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
              color: selected ? journal.ink : journal.muted,
            );

    final preview = _SwatchPreview(
      mode: mode,
      selected: selected,
      compact: largeText,
      journal: journal,
      showBadge: !largeText && selected,
    );

    return Semantics(
      key: ValueKey('theme-swatch-${mode.name}'),
      button: true,
      selected: selected,
      label: semanticLabel,
      excludeSemantics: true,
      onTap: onTap,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: largeText
              ? ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 48),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 6,
                    ),
                    child: Row(
                      children: [
                        SizedBox(width: 56, height: 40, child: preview),
                        const SizedBox(width: JournalSpacing.md),
                        Expanded(child: Text(label, style: labelStyle)),
                        if (selected) ...[
                          const SizedBox(width: JournalSpacing.sm),
                          _SelectedBadge(journal: journal),
                        ],
                      ],
                    ),
                  ),
                )
              : ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 48),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SizedBox(
                        width: double.infinity,
                        height: 56,
                        child: preview,
                      ),
                      const SizedBox(height: 6),
                      Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: labelStyle,
                      ),
                    ],
                  ),
                ),
        ),
      ),
    );
  }
}

class _SwatchPreview extends StatelessWidget {
  const _SwatchPreview({
    required this.mode,
    required this.selected,
    required this.compact,
    required this.journal,
    required this.showBadge,
  });

  final JournalThemeMode mode;
  final bool selected;
  final bool compact;
  final JournalPalette journal;
  final bool showBadge;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(12);
    final Widget surface = switch (mode) {
      JournalThemeMode.light => _miniPage(JournalPalette.light),
      JournalThemeMode.dark => _miniPage(JournalPalette.dark),
      JournalThemeMode.system => Stack(
        fit: StackFit.expand,
        children: [
          _miniPage(JournalPalette.dark),
          ClipPath(
            clipper: const _TopLeftDiagonalClipper(),
            child: _miniPage(JournalPalette.light),
          ),
        ],
      ),
    };

    return Container(
      decoration: BoxDecoration(borderRadius: radius),
      foregroundDecoration: BoxDecoration(
        borderRadius: radius,
        border: Border.all(
          color: selected ? journal.accent : journal.rule,
          width: selected ? 2 : 1,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        fit: StackFit.expand,
        children: [
          surface,
          if (showBadge)
            Positioned(
              top: 5,
              right: 5,
              child: _SelectedBadge(journal: journal),
            ),
        ],
      ),
    );
  }

  Widget _miniPage(JournalPalette palette) {
    return ColoredBox(
      color: palette.paper,
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: compact ? 9 : 12),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            FractionallySizedBox(
              widthFactor: 0.68,
              child: Container(
                height: compact ? 3 : 3.5,
                decoration: BoxDecoration(
                  color: palette.ink,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            SizedBox(height: compact ? 5 : 7),
            FractionallySizedBox(
              widthFactor: 0.44,
              child: Container(
                height: compact ? 2.5 : 3,
                decoration: BoxDecoration(
                  color: palette.muted,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SelectedBadge extends StatelessWidget {
  const _SelectedBadge({required this.journal});

  final JournalPalette journal;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 18,
      height: 18,
      decoration: BoxDecoration(
        color: journal.accent,
        shape: BoxShape.circle,
        border: Border.all(color: journal.sheet, width: 1),
      ),
      alignment: Alignment.center,
      child: Icon(
        Icons.check_rounded,
        size: 12,
        color: journal.isDark ? journal.paper : journal.sheet,
      ),
    );
  }
}

class _TopLeftDiagonalClipper extends CustomClipper<Path> {
  const _TopLeftDiagonalClipper();

  @override
  Path getClip(Size size) => Path()
    ..moveTo(0, 0)
    ..lineTo(size.width, 0)
    ..lineTo(0, size.height)
    ..close();

  @override
  bool shouldReclip(_TopLeftDiagonalClipper oldClipper) => false;
}

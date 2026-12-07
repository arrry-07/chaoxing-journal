import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_assistant_mobile/src/app/journal.dart';
import 'package:study_assistant_mobile/src/app/study_assistant_theme.dart';
import 'package:study_assistant_mobile/src/features/widgets/journal_buttons.dart';

void main() {
  testWidgets(
    'disabled primary and secondary buttons differ visibly from enabled secondary button in light and dark themes',
    (tester) async {
      for (final (label, theme) in [
        ('light', StudyAssistantTheme.light),
        ('dark', StudyAssistantTheme.dark),
      ]) {
        final journal = theme.extension<JournalPalette>()!;
        final expectedDisabledBg = journal.parchment.withValues(
          alpha: journal.isDark ? 0.45 : 0.55,
        );
        final expectedDisabledFg = journal.subtle.withValues(alpha: 0.48);
        final expectedDisabledSide = BorderSide(
          color: journal.rule,
          width: 0.8,
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: theme,
            themeAnimationDuration: Duration.zero,
            home: Scaffold(
              body: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  const JournalPrimaryButton(
                    buttonKey: ValueKey('primary-disabled'),
                    label: '主按钮禁用',
                    onPressed: null,
                  ),
                  JournalPrimaryButton(
                    buttonKey: const ValueKey('primary-enabled'),
                    label: '主按钮可点',
                    onPressed: () {},
                  ),
                  JournalPrimaryButton(
                    buttonKey: const ValueKey('primary-loading'),
                    label: '主按钮加载',
                    loading: true,
                    onPressed: () {},
                  ),
                  const JournalSecondaryButton(
                    buttonKey: ValueKey('secondary-filled-disabled'),
                    label: '实底次按钮禁用',
                    onPressed: null,
                  ),
                  JournalSecondaryButton(
                    buttonKey: const ValueKey('secondary-filled-enabled'),
                    label: '实底次按钮可点',
                    onPressed: () {},
                  ),
                  const JournalSecondaryButton(
                    buttonKey: ValueKey('secondary-outlined-disabled'),
                    label: '镂空次按钮禁用',
                    outlined: true,
                    onPressed: null,
                  ),
                  JournalSecondaryButton(
                    buttonKey: const ValueKey('secondary-outlined-enabled'),
                    label: '镂空次按钮可点',
                    outlined: true,
                    onPressed: () {},
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pump();

        // 1) JournalPrimaryButton (disabled)
        final primaryDisabled = tester.widget<FilledButton>(
          find.byKey(const ValueKey('primary-disabled')),
        );
        final primaryDisabledStyle = primaryDisabled.style!;
        final primaryDisabledBg = primaryDisabledStyle.backgroundColor!.resolve(
          const {WidgetState.disabled},
        );
        final primaryDisabledFg = primaryDisabledStyle.foregroundColor!.resolve(
          const {WidgetState.disabled},
        );
        final primaryDisabledSide = primaryDisabledStyle.side!.resolve(const {
          WidgetState.disabled,
        });
        expect(primaryDisabledBg, expectedDisabledBg, reason: label);
        expect(primaryDisabledBg, isNot(journal.parchment), reason: label);
        expect(primaryDisabledFg, expectedDisabledFg, reason: label);
        expect(primaryDisabledFg, isNot(journal.muted), reason: label);
        expect(primaryDisabledSide, expectedDisabledSide, reason: label);

        final primaryDisabledText = tester.widget<Text>(find.text('主按钮禁用'));
        expect(
          primaryDisabledText.style?.color,
          expectedDisabledFg,
          reason: label,
        );

        // 2) JournalPrimaryButton (enabled keeps no border)
        final primaryEnabled = tester.widget<FilledButton>(
          find.byKey(const ValueKey('primary-enabled')),
        );
        expect(
          primaryEnabled.style!.side!.resolve(const <WidgetState>{}),
          BorderSide.none,
          reason: label,
        );

        // 3) JournalPrimaryButton (loading keeps visible muted spinner)
        final primaryLoading = tester.widget<FilledButton>(
          find.byKey(const ValueKey('primary-loading')),
        );
        expect(primaryLoading.onPressed, isNull, reason: label);
        expect(
          primaryLoading.style!.backgroundColor!.resolve(const {
            WidgetState.disabled,
          }),
          expectedDisabledBg,
          reason: label,
        );
        expect(
          primaryLoading.style!.side!.resolve(const {WidgetState.disabled}),
          expectedDisabledSide,
          reason: label,
        );
        final spinner = tester.widget<CircularProgressIndicator>(
          find.descendant(
            of: find.byKey(const ValueKey('primary-loading')),
            matching: find.byType(CircularProgressIndicator),
          ),
        );
        expect(spinner.color, journal.muted, reason: label);

        // 4) JournalSecondaryButton (filled, disabled vs enabled)
        final secFilledDisabled = tester.widget<OutlinedButton>(
          find.byKey(const ValueKey('secondary-filled-disabled')),
        );
        final secFilledEnabled = tester.widget<OutlinedButton>(
          find.byKey(const ValueKey('secondary-filled-enabled')),
        );
        final secDisabledBg = secFilledDisabled.style!.backgroundColor!.resolve(
          const {WidgetState.disabled},
        );
        final secEnabledBg = secFilledEnabled.style!.backgroundColor!.resolve(
          const <WidgetState>{},
        );
        expect(secDisabledBg, expectedDisabledBg, reason: label);
        expect(secDisabledBg, isNot(secEnabledBg), reason: label);
        expect(
          secFilledDisabled.style!.foregroundColor!.resolve(const {
            WidgetState.disabled,
          }),
          expectedDisabledFg,
          reason: label,
        );
        expect(
          secFilledDisabled.style!.side!.resolve(const {WidgetState.disabled}),
          expectedDisabledSide,
          reason: label,
        );
        expect(
          secFilledEnabled.style!.side!.resolve(const <WidgetState>{}),
          BorderSide.none,
          reason: label,
        );

        // 5) JournalSecondaryButton (outlined: true keeps transparent disabled bg)
        final secOutlinedDisabled = tester.widget<OutlinedButton>(
          find.byKey(const ValueKey('secondary-outlined-disabled')),
        );
        final secOutlinedEnabled = tester.widget<OutlinedButton>(
          find.byKey(const ValueKey('secondary-outlined-enabled')),
        );
        expect(
          secOutlinedDisabled.style!.backgroundColor!.resolve(const {
            WidgetState.disabled,
          }),
          Colors.transparent,
          reason: label,
        );
        expect(
          secOutlinedDisabled.style!.foregroundColor!.resolve(const {
            WidgetState.disabled,
          }),
          expectedDisabledFg,
          reason: label,
        );
        expect(
          secOutlinedDisabled.style!.side!.resolve(const {
            WidgetState.disabled,
          }),
          expectedDisabledSide,
          reason: label,
        );
        expect(
          secOutlinedEnabled.style!.side!.resolve(const <WidgetState>{}),
          BorderSide(color: journal.ruleStrong, width: 1.0),
          reason: label,
        );

        // 6) Theme defaults match disabled style contract
        final themeOutlined = theme.outlinedButtonTheme.style!;
        expect(
          themeOutlined.backgroundColor!.resolve(const {WidgetState.disabled}),
          expectedDisabledBg,
          reason: label,
        );
        expect(
          themeOutlined.foregroundColor!.resolve(const {WidgetState.disabled}),
          expectedDisabledFg,
          reason: label,
        );
        expect(
          themeOutlined.side!.resolve(const {WidgetState.disabled}),
          expectedDisabledSide,
          reason: label,
        );
        expect(
          themeOutlined.side!.resolve(const <WidgetState>{}),
          BorderSide(color: journal.controlBorder, width: 1.0),
          reason: label,
        );

        final themeFilled = theme.filledButtonTheme.style!;
        expect(
          themeFilled.backgroundColor!.resolve(const {WidgetState.disabled}),
          expectedDisabledBg,
          reason: label,
        );
        expect(
          themeFilled.foregroundColor!.resolve(const {WidgetState.disabled}),
          expectedDisabledFg,
          reason: label,
        );
        expect(
          themeFilled.side!.resolve(const {WidgetState.disabled}),
          expectedDisabledSide,
          reason: label,
        );
        expect(
          themeFilled.side!.resolve(const <WidgetState>{}),
          BorderSide.none,
          reason: label,
        );
      }
    },
  );
}

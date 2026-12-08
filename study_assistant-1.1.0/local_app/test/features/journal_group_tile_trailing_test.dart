import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_assistant_mobile/src/app/app_shell.dart';
import 'package:study_assistant_mobile/src/features/widgets/journal_grouped_card.dart';

Future<void> _pump(WidgetTester tester, double scale) async {
  tester.view.physicalSize = const Size(360 * 3, 800 * 3);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: StudyAssistantTheme.light,
      home: MediaQuery(
        data: MediaQueryData(
          size: const Size(360, 800),
          textScaler: TextScaler.linear(scale),
        ),
        child: Scaffold(
          body: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: JournalGroupTile(
              title: '像素伙伴 Clawd',
              subtitle: '在首页文字舞台与日历、统计、我的顶栏展示 Clawd',
              trailingText: '全部主页面',
              icon: Icons.pets_outlined,
              onTap: () {},
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('trailing value stays on the right at default text size', (
    tester,
  ) async {
    await _pump(tester, 1.0);
    expect(
      find.byKey(const ValueKey('journal-group-tile-stacked-value')),
      findsNothing,
    );
    final title = tester.getTopLeft(find.text('像素伙伴 Clawd'));
    final value = tester.getTopLeft(find.text('全部主页面'));
    expect(value.dx, greaterThan(title.dx));
    expect(tester.takeException(), isNull);
  });

  testWidgets('trailing value moves under the title at large text', (
    tester,
  ) async {
    await _pump(tester, 1.35);
    expect(
      find.byKey(const ValueKey('journal-group-tile-stacked-value')),
      findsOneWidget,
    );
    final title = tester.getRect(find.text('像素伙伴 Clawd'));
    final value = tester.getRect(find.text('全部主页面'));
    final subtitle = tester.getRect(find.text('在首页文字舞台与日历、统计、我的顶栏展示 Clawd'));
    expect(value.top, greaterThanOrEqualTo(title.bottom));
    expect(subtitle.top, greaterThanOrEqualTo(value.bottom));
    // The description gets the full content width (nothing to its right).
    expect(subtitle.width, greaterThan(200));
    expect(tester.takeException(), isNull);
  });
}

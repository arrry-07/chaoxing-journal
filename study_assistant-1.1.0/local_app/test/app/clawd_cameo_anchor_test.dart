import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_assistant_mobile/src/app/clawd_cameo_anchor.dart';

void main() {
  testWidgets('tracks one scroll position and measures the cameo anchor', (
    tester,
  ) async {
    final anchor = ClawdCameoAnchorController();
    addTearDown(anchor.dispose);

    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: SizedBox(
          width: 300,
          height: 300,
          child: Stack(
            key: anchor.stackKey,
            children: [
              SingleChildScrollView(
                controller: anchor.scrollController,
                child: Column(
                  children: [
                    SizedBox(key: anchor.titleRowKey, height: 20),
                    const SizedBox(height: 40),
                    SizedBox(key: anchor.cameoKey, width: 20, height: 30),
                    const SizedBox(height: 600),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );

    anchor.measureNow();
    expect(anchor.anchor.dx, closeTo(10, 0.01));
    expect(anchor.anchor.dy, closeTo(90, 0.01));

    anchor.scrollController.jumpTo(40);
    await tester.pump();
    expect(anchor.scrollOffset, closeTo(40, 0.01));

    anchor.scheduleMeasure();
    await tester.pump();
    expect(anchor.anchor.dy, closeTo(90, 0.01));
  });

  test('measuring before mounting and after disposal is safe', () {
    final anchor = ClawdCameoAnchorController();
    anchor.measureNow();
    anchor.scheduleMeasure();
    anchor.dispose();
    anchor.measureNow();
    anchor.scheduleMeasure();
  });
}

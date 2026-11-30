import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

double paintedSwitchTrackRight(WidgetTester tester, Finder toggle) {
  final paint = tester.renderObject<RenderCustomPaint>(
    find.descendant(of: toggle, matching: find.byType(CustomPaint)),
  );
  final canvas = TestRecordingCanvas();
  paint.painter!.paint(canvas, paint.size);
  // The track fill is drawn before its optional outline and the thumb.
  final trackFill = canvas.invocations
      .map((record) => record.invocation)
      .firstWhere((call) => call.memberName == #drawRRect);
  final track = trackFill.positionalArguments.first as RRect;
  return paint.localToGlobal(Offset(track.right, track.center.dy)).dx;
}

import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

/// Owns the geometry seam shared by pages that render the Clawd cameo.
///
/// Pages provide three keys and a scrollable viewport through this module. The
/// module owns scroll tracking, RenderBox validation, post-frame scheduling and
/// resource disposal. Page-specific state snapshots stay in the page.
class ClawdCameoAnchorController {
  ClawdCameoAnchorController({Offset initialAnchor = const Offset(156.0, 48.0)})
    : _anchor = ValueNotifier<Offset>(initialAnchor) {
    scrollController.addListener(_onScroll);
  }

  final GlobalKey cameoKey = GlobalKey();
  final GlobalKey titleRowKey = GlobalKey();
  final GlobalKey stackKey = GlobalKey();
  final ScrollController scrollController = ScrollController();
  final ValueNotifier<double> _scrollOffset = ValueNotifier<double>(0.0);
  final ValueNotifier<Offset> _anchor;
  bool _measureScheduled = false;
  bool _disposed = false;

  ValueListenable<double> get scrollOffsetListenable => _scrollOffset;

  double get scrollOffset => _scrollOffset.value;

  ValueListenable<Offset> get anchorListenable => _anchor;

  Offset get anchor => _anchor.value;

  void measureNow() {
    if (_disposed) return;
    final cameoBox = cameoKey.currentContext?.findRenderObject() as RenderBox?;
    final stackBox = stackKey.currentContext?.findRenderObject() as RenderBox?;
    if (cameoBox == null ||
        !cameoBox.attached ||
        !cameoBox.hasSize ||
        stackBox == null ||
        !stackBox.attached ||
        !stackBox.hasSize) {
      return;
    }

    final currentOffset = _currentScrollOffset();
    _setScrollOffset(currentOffset);
    final topLeft = cameoBox.localToGlobal(Offset.zero, ancestor: stackBox);
    var bottomInStack = topLeft.dy + cameoBox.size.height;
    final rowBox = titleRowKey.currentContext?.findRenderObject() as RenderBox?;
    if (rowBox != null && rowBox.attached && rowBox.hasSize) {
      final rowTopLeft = rowBox.localToGlobal(Offset.zero, ancestor: stackBox);
      bottomInStack = math.max(
        bottomInStack,
        rowTopLeft.dy + rowBox.size.height,
      );
    }
    final nextAnchor = Offset(
      topLeft.dx + cameoBox.size.width * 0.5,
      bottomInStack + currentOffset,
    );
    if ((nextAnchor - _anchor.value).distance > 0.5) {
      _anchor.value = nextAnchor;
    }
  }

  void scheduleMeasure() {
    if (_disposed || _measureScheduled) return;
    _measureScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _measureScheduled = false;
      measureNow();
    });
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    scrollController.removeListener(_onScroll);
    scrollController.dispose();
    _scrollOffset.dispose();
    _anchor.dispose();
  }

  double _currentScrollOffset() {
    if (scrollController.hasClients && scrollController.positions.length == 1) {
      return scrollController.offset;
    }
    return _scrollOffset.value;
  }

  void _onScroll() {
    if (_disposed ||
        !scrollController.hasClients ||
        scrollController.positions.length != 1) {
      return;
    }
    _setScrollOffset(scrollController.offset);
  }

  void _setScrollOffset(double next) {
    if ((next - _scrollOffset.value).abs() >= 0.5 ||
        (next == 0.0 && _scrollOffset.value != 0.0)) {
      _scrollOffset.value = next;
    }
  }
}

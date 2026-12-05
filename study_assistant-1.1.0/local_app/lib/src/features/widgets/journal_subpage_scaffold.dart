import 'package:flutter/material.dart';

import '../../app/journal.dart';
import '../../app/journal_motion.dart';

/// Unified scaffold for secondary routes with subtle scrolled-under hairline
/// divider elevation (`UI-136`, `UI-137`).
class JournalSubpageScaffold extends StatefulWidget {
  const JournalSubpageScaffold({
    super.key,
    required this.title,
    required this.body,
    this.actions,
    this.leading,
    this.floatingActionButton,
    this.bottomNavigationBar,
    this.backgroundColor,
    this.onPopInvokedWithResult,
  });

  final String title;
  final Widget body;
  final List<Widget>? actions;
  final Widget? leading;
  final Widget? floatingActionButton;
  final Widget? bottomNavigationBar;
  final Color? backgroundColor;
  final PopInvokedWithResultCallback<Object?>? onPopInvokedWithResult;

  @override
  State<JournalSubpageScaffold> createState() => _JournalSubpageScaffoldState();
}

class _JournalSubpageScaffoldState extends State<JournalSubpageScaffold> {
  final ValueNotifier<bool> _scrolled = ValueNotifier<bool>(false);

  @override
  void dispose() {
    _scrolled.dispose();
    super.dispose();
  }

  bool _handleScroll(ScrollNotification notification) {
    if (notification.depth == 0) {
      final next = notification.metrics.pixels > 4.0;
      if (_scrolled.value != next) {
        _scrolled.value = next;
      }
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final journal = Journal.of(context);
    final bg = widget.backgroundColor ?? journal.paper;
    final scaffold = Scaffold(
      backgroundColor: bg,
      appBar: AppBar(
        backgroundColor: bg,
        surfaceTintColor: Colors.transparent,
        leading: widget.leading,
        title: Text(widget.title),
        actions: widget.actions,
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(1.0),
          child: ValueListenableBuilder<bool>(
            valueListenable: _scrolled,
            builder: (context, scrolled, _) => AnimatedOpacity(
              opacity: scrolled ? 1.0 : 0.0,
              duration: JournalMotion.duration(
                context,
                const Duration(milliseconds: 140),
              ),
              child: Divider(
                height: 1.0,
                thickness: 1.0,
                color: journal.cardBorder,
              ),
            ),
          ),
        ),
      ),
      body: NotificationListener<ScrollNotification>(
        onNotification: _handleScroll,
        child: widget.body,
      ),
      floatingActionButton: widget.floatingActionButton,
      bottomNavigationBar: widget.bottomNavigationBar,
    );

    if (widget.onPopInvokedWithResult != null) {
      return PopScope<Object?>(
        canPop: false,
        onPopInvokedWithResult: widget.onPopInvokedWithResult,
        child: scaffold,
      );
    }
    return scaffold;
  }
}

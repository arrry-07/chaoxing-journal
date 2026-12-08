import 'dart:async';
import 'package:flutter/material.dart';

import 'journal.dart';
import 'journal_motion.dart';

Duration feedbackDuration({bool action = false, bool accessible = false}) =>
    Duration(seconds: accessible ? (action ? 12 : 6) : (action ? 6 : 3));

/// One-off text feedback for pages that do not own a
/// [TransientFeedbackController]. A new message replaces the visible one
/// instead of queueing behind it, and shares the app-wide duration, close
/// affordance, and bounded accessibility dismissal timer.
void showJournalMessage(
  BuildContext context,
  String message, {
  SnackBarAction? action,
  bool? showCloseIcon,
}) {
  final messenger = ScaffoldMessenger.maybeOf(context);
  if (messenger == null) return;
  TransientFeedbackController.revokeOwner(messenger);
  final accessible = MediaQuery.accessibleNavigationOf(context);
  final duration = feedbackDuration(
    action: action != null,
    accessible: accessible,
  );
  messenger
    ..clearSnackBars()
    ..removeCurrentSnackBar();
  final current = messenger.showSnackBar(
    SnackBar(
      content: Text(message),
      action: action,
      duration: duration,
      showCloseIcon: showCloseIcon ?? (accessible || action != null),
    ),
  );
  if (accessible && action != null) {
    TransientFeedbackController.trackOneOff(messenger, current, duration);
  }
}

/// Rounded floating container shared by the banners stacked above the
/// floating nav bar, so they match the capsule language instead of reading
/// as full-bleed Material strips.
class JournalFloatingBanner extends StatelessWidget {
  const JournalFloatingBanner({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.only(left: JournalSpacing.lg),
  });

  final Widget child;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final journal = Journal.of(context);
    final duration = JournalMotion.duration(context, JournalDurations.normal);
    final surface = Padding(
      padding: const EdgeInsets.fromLTRB(
        JournalSpacing.md,
        0,
        JournalSpacing.md,
        JournalSpacing.sm,
      ),
      child: Material(
        color: journal.sheetElevated,
        shape: RoundedRectangleBorder(
          borderRadius: JournalRadius.mdBorder,
          side: BorderSide(color: journal.cardBorder, width: 1.0),
        ),
        clipBehavior: Clip.antiAlias,
        child: Padding(padding: padding, child: child),
      ),
    );
    if (duration == Duration.zero) return surface;
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 0.0, end: 1.0),
      duration: duration,
      curve: JournalMotion.easeOut,
      builder: (context, t, bannerChild) => Opacity(
        opacity: t.clamp(0.0, 1.0),
        child: Transform.translate(
          offset: Offset(0, (1.0 - t) * 8.0),
          child: bannerChild,
        ),
      ),
      child: surface,
    );
  }
}

/// Owned by the presenting page; dispose when leaving it. The explicit timer
/// also bounds action snackbars when Flutter keeps them for accessibility.
class TransientFeedbackController {
  static final _owners = Expando<TransientFeedbackController>();
  static final _oneOffTimers = Expando<Timer>();
  static final _oneOffCurrents =
      Expando<ScaffoldFeatureController<SnackBar, SnackBarClosedReason>>();

  /// Revokes any live or disposing controller's ownership of [messenger] so its
  /// pending post-frame cleanup will not dismiss a replacement snackbar.
  static void revokeOwner(ScaffoldMessengerState messenger) {
    _owners[messenger]?._forget();
    _owners[messenger] = null;
    _cancelOneOff(messenger);
  }

  /// Tracks a one-off snackbar shown via [showJournalMessage] so accessible
  /// action snackbars cannot remain pinned indefinitely.
  static void trackOneOff(
    ScaffoldMessengerState messenger,
    ScaffoldFeatureController<SnackBar, SnackBarClosedReason> current,
    Duration duration,
  ) {
    _cancelOneOff(messenger);
    _oneOffCurrents[messenger] = current;
    _oneOffTimers[messenger] = Timer(duration, () {
      if (!identical(_oneOffCurrents[messenger], current)) return;
      _cancelOneOff(messenger);
      if (messenger.mounted) {
        messenger.removeCurrentSnackBar();
      }
    });
    unawaited(
      current.closed.then((_) {
        if (identical(_oneOffCurrents[messenger], current)) {
          _cancelOneOff(messenger);
        }
      }),
    );
  }

  static void _cancelOneOff(ScaffoldMessengerState messenger) {
    _oneOffTimers[messenger]?.cancel();
    _oneOffTimers[messenger] = null;
    _oneOffCurrents[messenger] = null;
  }

  Timer? _timer;
  ScaffoldMessengerState? _messenger;
  ScaffoldFeatureController<SnackBar, SnackBarClosedReason>? _current;
  bool _disposed = false;

  void show(BuildContext context, SnackBar bar) {
    if (_disposed) return;
    dismiss();
    final messenger = ScaffoldMessenger.of(context);
    // Revoke the previous presenter synchronously, before closing its bar can
    // complete `closed` in a microtask. Its dispose/timer must not touch ours.
    _owners[messenger]?._forget();
    _cancelOneOff(messenger);
    messenger.clearSnackBars();
    messenger.removeCurrentSnackBar();
    final accessible = MediaQuery.accessibleNavigationOf(context);
    final duration = feedbackDuration(
      action: bar.action != null,
      accessible: accessible,
    );
    final current = messenger.showSnackBar(
      SnackBar(
        key: bar.key,
        content: bar.content,
        action: bar.action,
        actionOverflowThreshold: bar.actionOverflowThreshold,
        duration: duration,
        behavior: bar.behavior,
        backgroundColor: bar.backgroundColor,
        margin: bar.margin,
        padding: bar.padding,
        width: bar.width,
        shape: bar.shape,
        elevation: bar.elevation,
        showCloseIcon: bar.showCloseIcon ?? (accessible || bar.action != null),
        closeIconColor: bar.closeIconColor,
        dismissDirection: bar.dismissDirection,
        clipBehavior: bar.clipBehavior,
        hitTestBehavior: bar.hitTestBehavior,
        onVisible: bar.onVisible,
      ),
    );
    _messenger = messenger;
    _owners[messenger] = this;
    _current = current;
    _timer = Timer(duration, () {
      if (identical(_current, current)) dismiss();
    });
    unawaited(
      current.closed.then((_) {
        if (identical(_current, current)) {
          _forget();
        }
      }),
    );
  }

  void dismiss() {
    final messenger = _messenger;
    final ownsMessage =
        messenger != null && identical(_owners[messenger], this);
    _forget();
    // Never call a stale feature controller's close(): Flutter binds it to
    // hideCurrentSnackBar, which could close a replacement or assert.
    if (messenger != null && ownsMessage && messenger.mounted) {
      messenger.removeCurrentSnackBar();
    }
  }

  void _forget() {
    _timer?.cancel();
    _timer = null;
    _current = null;
    final messenger = _messenger;
    if (messenger != null && identical(_owners[messenger], this)) {
      _owners[messenger] = null;
    }
    _messenger = null;
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _timer?.cancel();
    _timer = null;
    _current = null;
    final messenger = _messenger;
    _messenger = null;
    if (messenger == null || !identical(_owners[messenger], this)) return;
    // A mounted Messenger may still contain deactivated Scaffolds during
    // route unmount. Updating its animation now calls _isRoot on an inactive
    // ancestor. Wait until disposal/unregistration finishes, retaining only
    // a revocable ownership reservation so a new presenter is never removed.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!identical(_owners[messenger], this)) return;
      _owners[messenger] = null;
      if (messenger.mounted) messenger.removeCurrentSnackBar();
    });
    // A callback registered while idle does not request a frame itself. An
    // explicit dispose outside widget teardown must still finish its cleanup.
    WidgetsBinding.instance.ensureVisualUpdate();
  }
}

/// Value-keyed by the caller so unrelated Store notifications do not restart
/// the timeout and a replacement message gets its own full lifetime.
class TimedReturnCheck extends StatefulWidget {
  const TimedReturnCheck({
    super.key,
    required this.message,
    required this.onDismiss,
  });
  final String message;
  final VoidCallback onDismiss;

  @override
  State<TimedReturnCheck> createState() => _TimedReturnCheckState();
}

class _TimedReturnCheckState extends State<TimedReturnCheck> {
  Timer? _timer;
  bool? _accessible;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final accessible = MediaQuery.accessibleNavigationOf(context);
    if (_accessible == accessible) return;
    _accessible = accessible;
    _timer?.cancel();
    _timer = Timer(feedbackDuration(accessible: accessible), widget.onDismiss);
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => JournalFloatingBanner(
    child: Row(
      children: [
        Expanded(
          child: Semantics(
            liveRegion: true,
            child: Text(
              widget.message,
              style: Journal.of(
                context,
              ).metadata.copyWith(color: Journal.of(context).ink),
            ),
          ),
        ),
        IconButton(
          tooltip: '关闭核对提示',
          onPressed: widget.onDismiss,
          icon: const Icon(Icons.close_rounded),
        ),
      ],
    ),
  );
}

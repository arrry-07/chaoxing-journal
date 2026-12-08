import 'dart:async';

import 'package:flutter/foundation.dart';

/// Shared application-wide serial operation queue and busy-state coordinator
/// (construction ruling P3-1).
///
/// Operations across session, sync, reminders, personal state, and cloud sync
/// that read in-memory projections, compute next snapshots, persist to
/// repositories, and publish updated projections MUST serialize through the
/// same queue instance so concurrent read-modify-write actions on the active
/// account never overwrite one another.
///
/// Independent lightweight queues (`_displayWrites`, `_filterWrites`) stay
/// separate as in the baseline.
class SerialOperationQueue {
  final ValueNotifier<bool> _isBusy = ValueNotifier<bool>(false);
  Future<void>? _operations;
  bool _disposed = false;

  /// Reactive busy flag corresponding to the baseline `isLoading` state.
  ValueListenable<bool> get isBusyListenable => _isBusy;

  /// Synchronous snapshot of whether a foreground-tracked operation is running.
  bool get isBusy => _isBusy.value;

  /// Appends [action] to the serial tail without toggling [isBusy].
  ///
  /// Used by optimistic pin mutations, cloud sync flights, recovery-code export,
  /// and post-login hydration that share serialization order without entering
  /// the global loading indicator.
  Future<T> enqueue<T>(Future<T> Function() action) {
    final previous = _operations ?? Future<void>.value();
    final result = previous.then((_) => action());
    _operations = result.then<void>(
      (_) {},
      onError: (Object _, StackTrace __) {},
    );
    return result;
  }

  /// Appends [action] to the serial tail while bracketed by [isBusy] (`true`
  /// on entry, `false` in `finally`).
  Future<void> run(
    Future<void> Function() action, {
    required bool Function() isDisposed,
    VoidCallback? onStart,
    Future<void> Function(Object error, StackTrace stackTrace)? onError,
    VoidCallback? onFinally,
  }) => enqueue(() async {
    if (_disposed || isDisposed()) return;
    _isBusy.value = true;
    onStart?.call();
    try {
      await action();
    } catch (error, stackTrace) {
      if (onError != null) {
        await onError(error, stackTrace);
      } else {
        rethrow;
      }
    } finally {
      if (!_disposed) {
        _isBusy.value = false;
      }
      onFinally?.call();
    }
  });

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _isBusy.dispose();
  }
}

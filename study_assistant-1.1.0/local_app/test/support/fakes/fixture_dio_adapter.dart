import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';

typedef FixtureDioHandler =
    FutureOr<ResponseBody> Function(
      RequestOptions options,
      Stream<Uint8List>? requestStream,
      Future<void>? cancelFuture,
    );

/// Shared deterministic [HttpClientAdapter] for offline Dio tests, supporting
/// either a request-routing handler or a FIFO queue of scripted responses.
class FixtureDioAdapter implements HttpClientAdapter {
  FixtureDioAdapter(FixtureDioHandler handler, {this.onClose})
    : _handler = handler,
      _queue = null;

  FixtureDioAdapter.request(
    FutureOr<ResponseBody> Function(RequestOptions options) handler, {
    this.onClose,
  }) : _handler = ((options, _, _) => handler(options)),
       _queue = null;

  FixtureDioAdapter.queue(List<ResponseBody> replies, {this.onClose})
    : _handler = null,
      _queue = List<ResponseBody>.from(replies);

  final FixtureDioHandler? _handler;
  final List<ResponseBody>? _queue;
  final void Function(bool force)? onClose;

  final List<RequestOptions> seen = [];
  bool closed = false;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    seen.add(options);
    if (_handler != null) {
      return await _handler(options, requestStream, cancelFuture);
    }
    if (_queue == null || _queue.isEmpty) {
      throw StateError(
        'FixtureDioAdapter queue exhausted for ${options.method} ${options.uri}',
      );
    }
    return _queue.removeAt(0);
  }

  @override
  void close({bool force = false}) {
    closed = true;
    onClose?.call(force);
  }
}

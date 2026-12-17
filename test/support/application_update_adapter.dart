import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:venera_next/network/app_dio.dart';

/// Controls response and native cleanup separately, like RHttp cancellation.
class ApplicationUpdateAdapter extends RHttpAdapter {
  final entered = Completer<void>();
  final response = Completer<ResponseBody>();
  final draining = Completer<void>();
  final released = Completer<void>();
  final paths = <String>[];
  int closes = 0;
  Object? closeError;
  bool _hasPayload = false;
  Object? _payload;
  int _status = 200;
  Map<String, List<String>> _headers = const {};

  ResponseBody _body() => ResponseBody.fromString(
    jsonEncode(_payload),
    _status,
    headers: {
      Headers.contentTypeHeader: ['application/json'],
      ..._headers,
    },
  );

  void complete(
    Object data, {
    int status = 200,
    Map<String, List<String>> headers = const {},
  }) {
    _hasPayload = true;
    _payload = data;
    _status = status;
    _headers = headers;
    response.complete(_body());
  }

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) {
    paths.add(options.path);
    if (!entered.isCompleted) entered.complete();
    return Future.any([
      // Every HTTP attempt gets a fresh body stream, as a real server does.
      response.future.then((body) => _hasPayload ? _body() : body),
      if (cancelFuture != null)
        cancelFuture.then<ResponseBody>(
          (_) => throw options.cancelToken!.cancelError!,
        ),
    ]);
  }

  @override
  void close({bool force = false}) {
    closes++;
    if (closeError != null) throw closeError!;
  }

  @override
  Future<void> waitForIdle() {
    if (!draining.isCompleted) draining.complete();
    return released.future;
  }
}

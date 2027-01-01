import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:rhttp/rhttp.dart';
import 'package:venera_next/foundation/operation_failure.dart';
import 'package:venera_next/network/cloudflare.dart';

/// One run owns its retry timers. Connectivity events shorten a wait, but never
/// reset the attempt budget or restart a paused/cancelled run.
class DownloadRetry {
  DownloadRetry({required this.isActive, required this.onWaitingChanged});

  final bool Function() isActive;
  final void Function() onWaitingChanged;
  static const delays = [
    Duration(seconds: 2),
    Duration(seconds: 5),
    Duration(seconds: 10),
    Duration(seconds: 20),
    Duration(seconds: 30),
    Duration(seconds: 60),
  ];

  final _waits = <Completer<void>, Timer>{};
  bool _cancelled = false;

  bool get isWaiting => _waits.isNotEmpty;

  void wake() {
    for (final entry in _waits.entries.toList()) {
      entry.value.cancel();
      if (!entry.key.isCompleted) entry.key.complete();
    }
  }

  void cancel() {
    _cancelled = true;
    wake();
  }

  void _checkActive() {
    if (_cancelled || !isActive()) {
      throw OperationFailure.message('Canceled', kind: FailureKind.cancelled);
    }
  }

  Future<T> run<T>(
    Future<T> Function() action, {
    bool retryUnknown = false,
  }) async {
    for (var attempt = 0; ; attempt++) {
      _checkActive();
      try {
        return await action();
      } catch (error) {
        _checkActive();
        final kind = _classify(error);
        final Duration? delay;
        if (kind == _Failure.connection) {
          delay = attempt < delays.length ? delays[attempt] : null;
        } else if (kind == _Failure.unknown && retryUnknown && attempt < 2) {
          // Legacy source scripts can return untyped messages. Keep their
          // short retries without treating arbitrary strings as a disconnect.
          delay = Duration(seconds: attempt + 1);
        } else {
          delay = null;
        }
        if (delay == null) rethrow;
        final done = Completer<void>();
        _waits[done] = Timer(delay, done.complete);
        onWaitingChanged();
        try {
          await done.future;
        } finally {
          _waits.remove(done)?.cancel();
          onWaitingChanged();
        }
      }
    }
  }
}

enum _Failure { connection, terminal, unknown }

enum DownloadQueueFailure { network, login }

// The source API uses this marker. Never match translated messages, generic
// permission errors or a 403, which can just mean the site blocked a request.
final _loginMarker = RegExp(
  r'^(?:JSException: )?(?:(?:Error|Exception): )?Login expired(?:$|[.: ,])',
);

bool _loginExpired(String message) => _loginMarker.hasMatch(message.trim());

bool _isResponseBodyDecodeFailure(Object error) =>
    error is RhttpUnknownException &&
    error.message.toLowerCase().contains('error decoding response body');

/// Only a terminal failure of a remote request may advance the whole queue.
DownloadQueueFailure? downloadQueueFailure(Object? error, [int depth = 0]) {
  if (error == null || depth > 8) return null;
  // A challenge implements DioException but has no ordinary HTTP response.
  if (error is CloudflareException) return DownloadQueueFailure.network;
  if (error is FailureDetails) {
    if (error.kind != FailureKind.failed) return null;
    if (error.cause != null) {
      return downloadQueueFailure(error.cause, depth + 1);
    }
    return _loginExpired(error.message) ? DownloadQueueFailure.login : null;
  }
  if (error is DioException) {
    if (error.type == DioExceptionType.badResponse) {
      final status = error.response?.statusCode;
      if (status == 401) return DownloadQueueFailure.login;
      return const {403, 404, 408, 410, 429}.contains(status) ||
              (status != null && status >= 500 && status < 600)
          ? DownloadQueueFailure.network
          : null;
    }
    if (error.type == DioExceptionType.unknown) {
      return downloadQueueFailure(error.error, depth + 1);
    }
  } else if ((error is String || error is Exception) &&
      _loginExpired(error.toString())) {
    return DownloadQueueFailure.login;
  }
  return error is TlsException || canSkipUnavailableDownloadImage(error)
      ? DownloadQueueFailure.network
      : null;
}

/// Only used for explicit continuation. A missing page is not a successful
/// download, and does not grant permission to retry or ignore TLS validation.
bool canSkipUnavailableDownloadImage(Object error, [int depth = 0]) {
  if (depth > 8) return false;
  if (error is FailureDetails) {
    if (error.kind == FailureKind.unsupported) return true;
    final cause = error.cause;
    return error.kind == FailureKind.failed &&
        cause != null &&
        canSkipUnavailableDownloadImage(cause, depth + 1);
  }
  if (error is CloudflareException ||
      error is RhttpInvalidCertificateException) {
    return true;
  }
  if (error is DioException) {
    if (error.type == DioExceptionType.badResponse) {
      return const [404, 410].contains(error.response?.statusCode);
    }
    // Dio wraps native adapter failures as unknown. Never unwrap cancellation
    // or HTTP errors even if they carry an earlier certificate error.
    if (error.type == DioExceptionType.badCertificate ||
        (error.type == DioExceptionType.unknown &&
            error.error is RhttpInvalidCertificateException)) {
      return true;
    }
  }
  return _classify(error) == _Failure.connection;
}

_Failure _classify(Object error, [int depth = 0]) {
  if (depth > 8) return _Failure.terminal;
  if (error is FailureDetails) {
    if (error.kind != FailureKind.failed) return _Failure.terminal;
    final cause = error.cause;
    if (_loginExpired(error.message)) return _Failure.terminal;
    return cause == null ? _Failure.unknown : _classify(cause, depth + 1);
  }
  if (error is String && _loginExpired(error)) return _Failure.terminal;
  if (error is DioException) {
    switch (error.type) {
      case DioExceptionType.connectionTimeout:
      case DioExceptionType.sendTimeout:
      case DioExceptionType.receiveTimeout:
        return _Failure.connection;
      case DioExceptionType.connectionError:
        final cause = error.error;
        return cause != null && _classify(cause, depth + 1) == _Failure.terminal
            ? _Failure.terminal
            : _Failure.connection;
      case DioExceptionType.unknown:
        final cause = error.error;
        return cause == null ? _Failure.unknown : _classify(cause, depth + 1);
      case DioExceptionType.badCertificate:
      case DioExceptionType.transformTimeout:
      case DioExceptionType.badResponse:
      case DioExceptionType.cancel:
        return _Failure.terminal;
    }
  }
  if (error is SocketException ||
      error is TimeoutException ||
      error is RhttpConnectionException ||
      error is RhttpTimeoutException) {
    return _Failure.connection;
  }
  if (error is RhttpInterceptorException) {
    return _classify(error.error, depth + 1);
  }
  // Rhttp reports a response-body stream interruption as an unknown exception.
  // Match the native error kind only; other unknown exceptions may be local
  // implementation failures and must not advance the queue.
  if (_isResponseBodyDecodeFailure(error)) return _Failure.connection;
  if (error is RhttpException ||
      error is FileSystemException ||
      error is TlsException ||
      error is Error) {
    return _Failure.terminal;
  }
  return _Failure.unknown;
}

import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:rhttp/rhttp.dart' as rhttp;
import 'package:venera_next/foundation/log.dart';
import 'package:venera_next/network/image_http3_fallback.dart';
import 'package:venera_next/network/image_request_trace.dart';

const _delays = [2, 4, 8, 15, 30];
final _certificateError = RegExp(
  r'certificate|unknownissuer',
  caseSensitive: false,
);
final _sendInterruption = RegExp(
  r'\bError\(SendRequest,\s*hyper::Error\(Io,\s*(?:'
  r'Kind\(\s*(?:ConnectionAborted|ConnectionReset|UnexpectedEof)\s*\)|'
  r'(?:Custom\s*\{\s*|Os\s*\{\s*(?:code:\s*-?\d+\s*,\s*)?)'
  r'kind:\s*(?:ConnectionAborted|ConnectionReset|UnexpectedEof)\s*[,}]'
  r')',
);
final _sourceStatus = RegExp(r'Invalid Status Code: (\d{3})\b');

/// Reader pages can be retried explicitly while waiting. Speculative work gets
/// only one extra attempt and never retries an access denial on its own.
Duration? readerImageRetryDelay(
  Object error,
  int retries, {
  bool preload = false,
}) {
  final limit = preload ? 1 : _delays.length;
  Duration? decide(String reason, [Duration? wait]) {
    // Never include the raw exception, image URL or request headers.
    final action = wait == null
        ? 'skipped retries=$retries/$limit'
        : 'scheduled retry=${retries + 1}/$limit delayMs=${wait.inMilliseconds}';
    final id = ImageRequestTrace.idFor(error);
    Log.info(
      'Reader image retry',
      "${preload ? 'preload' : 'page'} $action reason=$reason"
          "${id == null ? '' : ' image=$id'}",
      retain: true,
    );
    return wait;
  }

  if (retries >= limit) return decide('limit');
  final dio = error is DioException ? error : null;
  final cause = dio?.error ?? error;
  if (dio?.type == DioExceptionType.cancel ||
      cause is rhttp.RhttpCancelException) {
    return decide('cancelled');
  }
  if (dio?.type == DioExceptionType.badCertificate ||
      cause is rhttp.RhttpInvalidCertificateException) {
    return decide('certificate');
  }
  if ((dio != null && dio.requestOptions.method.toUpperCase() != 'GET') ||
      (cause is rhttp.RhttpException &&
          cause.request.method.value.toUpperCase() != 'GET')) {
    return decide('non-get');
  }
  if (cause is TlsException) return decide('tls');
  var status = dio?.response?.statusCode;
  // Source scripts may report the status as text. Never parse a native
  // exception's URL or message as an HTTP response.
  if (status == null && cause is! rhttp.RhttpException) {
    status = int.tryParse(
      _sourceStatus.firstMatch(error.toString())?.group(1) ?? '',
    );
  }
  final delay = Duration(seconds: _delays[retries]);
  switch (status) {
    case 403:
      return decide(
        'http-403',
        !preload && retries == 0 ? const Duration(seconds: 4) : null,
      );
    case 429:
    case 503:
      final values = dio?.response?.headers['retry-after'];
      final header = values?.firstOrNull?.trim();
      if (header == null || header.isEmpty) {
        return decide(
          'http-$status',
          status == 429 && delay.inSeconds < 15
              ? const Duration(seconds: 15)
              : delay,
        );
      }
      // A server may request a longer wait than this reader session allows.
      // In that case leave it to a deliberate retry, never retry too early.
      final seconds = int.tryParse(header);
      if (seconds != null && seconds > 300) {
        return decide('retry-after-too-long');
      }
      try {
        final wait = seconds == null
            ? HttpDate.parse(header).difference(DateTime.now().toUtc())
            : Duration(seconds: seconds);
        if (wait > const Duration(minutes: 5)) {
          return decide('retry-after-too-long');
        }
        return decide('http-$status', wait > delay ? wait : delay);
      } on HttpException {
        return decide('invalid-retry-after');
      }
    case 502:
    case 504:
      return decide('http-$status', delay);
    case null:
      if (cause is ImageHttp3FallbackFailure) {
        return readerImageRetryDelay(
          cause.fallbackError,
          retries,
          preload: preload,
        );
      }
      if (cause is rhttp.RhttpUnknownException) {
        // Rhttp classifies post-connect I/O errors as unknown. Match only the
        // transport error kind inside Hyper's SendRequest, not arbitrary EOFs.
        final message = cause.message;
        if (_certificateError.hasMatch(message)) return decide('certificate');
        return _sendInterruption.hasMatch(message)
            ? decide('send-interrupted', delay)
            : decide('unknown');
      }
      if (cause is rhttp.RhttpConnectionException) {
        if (_certificateError.hasMatch(cause.message)) {
          return decide('certificate');
        }
        if (cause.message.toLowerCase().contains('handshake') &&
            !isImageTlsConnectionInterruption(cause)) {
          return decide('tls');
        }
        return decide('connection', delay);
      }
      return cause is SocketException ||
              cause is TimeoutException ||
              cause is rhttp.RhttpTimeoutException ||
              dio?.type == DioExceptionType.connectionTimeout ||
              dio?.type == DioExceptionType.receiveTimeout ||
              dio?.type == DioExceptionType.sendTimeout ||
              dio?.type == DioExceptionType.connectionError
          ? decide('network', delay)
          : decide('unsupported');
    default:
      return decide('http-$status');
  }
}

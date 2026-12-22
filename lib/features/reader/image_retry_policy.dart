import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:rhttp/rhttp.dart' as rhttp;
import 'package:venera_next/network/image_http3_fallback.dart';

const _delays = [2, 4, 8, 15, 30];
final _sourceStatus = RegExp(r'Invalid Status Code: (\d{3})\b');

/// Reader pages can be retried explicitly while waiting. Speculative work gets
/// only one extra attempt and never retries an access denial on its own.
Duration? readerImageRetryDelay(
  Object error,
  int retries, {
  bool preload = false,
}) {
  if (retries >= (preload ? 1 : _delays.length)) return null;
  final dio = error is DioException ? error : null;
  if (dio != null &&
      (dio.type == DioExceptionType.cancel ||
          dio.type == DioExceptionType.badCertificate ||
          dio.requestOptions.method.toUpperCase() != 'GET')) {
    return null;
  }
  final status =
      dio?.response?.statusCode ??
      int.tryParse(_sourceStatus.firstMatch(error.toString())?.group(1) ?? '');
  final delay = Duration(seconds: _delays[retries]);
  switch (status) {
    case 403:
      return !preload && retries == 0 ? const Duration(seconds: 4) : null;
    case 429:
    case 503:
      final values = dio?.response?.headers['retry-after'];
      final header = values?.firstOrNull?.trim();
      if (header == null || header.isEmpty) {
        return status == 429 && delay.inSeconds < 15
            ? const Duration(seconds: 15)
            : delay;
      }
      // A server may request a longer wait than this reader session allows.
      // In that case leave it to a deliberate retry, never retry too early.
      final seconds = int.tryParse(header);
      if (seconds != null && seconds > 300) return null;
      try {
        final wait = seconds == null
            ? HttpDate.parse(header).difference(DateTime.now().toUtc())
            : Duration(seconds: seconds);
        if (wait > const Duration(minutes: 5)) return null;
        return wait > delay ? wait : delay;
      } on HttpException {
        return null;
      }
    case 502:
    case 504:
      return delay;
    case null:
      final cause = dio?.error ?? error;
      if (cause is rhttp.RhttpInvalidCertificateException ||
          cause is TlsException) {
        return null;
      }
      if (cause is ImageHttp3FallbackFailure) {
        return readerImageRetryDelay(
          cause.fallbackError,
          retries,
          preload: preload,
        );
      }
      if (cause is rhttp.RhttpConnectionException) {
        final message = cause.message.toLowerCase();
        if (message.contains('certificate') ||
            message.contains('unknownissuer')) {
          return null;
        }
        if (message.contains('handshake') &&
            !isImageTlsConnectionInterruption(cause)) {
          return null;
        }
        return delay;
      }
      return cause is SocketException ||
              cause is TimeoutException ||
              cause is rhttp.RhttpTimeoutException ||
              dio?.type == DioExceptionType.connectionTimeout ||
              dio?.type == DioExceptionType.receiveTimeout ||
              dio?.type == DioExceptionType.sendTimeout ||
              dio?.type == DioExceptionType.connectionError
          ? delay
          : null;
    default:
      return null;
  }
}

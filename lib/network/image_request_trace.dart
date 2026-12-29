import 'package:dio/dio.dart';
import 'package:venera_next/foundation/log.dart';

/// Correlate a shared comic request, its listeners, and subsequent attempts.
/// Only short-lived numeric identifiers are retained, never keys or URLs.
class ImageRequestTrace {
  ImageRequestTrace(String cacheKey) : id = Object.hash(_session, cacheKey) {
    if (_failed.contains(id)) _log('started');
  }

  static final _session = Object();
  static final _failed = <int>{};
  static final _failureIds = Expando<int>();
  static int? idFor(Object error) =>
      error is DioException ? _failureIds[error] : null;

  final int id;
  final _start = DateTime.now();
  final _elapsed = Stopwatch()..start();
  int? _headersMs;

  void receivedHeaders() => _headersMs = _elapsed.elapsedMilliseconds;

  void failed(Object error) {
    if (error is DioException) {
      if (CancelToken.isCancel(error)) return;
      _failureIds[error] = id;
    }
    _failed.remove(id);
    _failed.add(id);
    if (_failed.length > 64) _failed.remove(_failed.first);
    _log('failed');
  }

  void succeeded() {
    if (_failed.remove(id)) _log('succeeded');
  }

  void _log(String event) {
    Log.info(
      'Reader image retry',
      'request $event image=$id start=${_start.toIso8601String()} '
          'elapsedMs=${_elapsed.elapsedMilliseconds} headersMs=${_headersMs ?? "-"}',
      retain: true,
    );
  }
}

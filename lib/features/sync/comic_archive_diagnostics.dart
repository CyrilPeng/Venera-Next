import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:venera_next/foundation/app.dart';
import 'package:venera_next/foundation/log.dart';

/// One archive-list operation. Timings include async waits, not CPU usage or
/// server-only latency. No URLs, filenames, credentials or payloads are logged.
class ComicArchiveListingDiagnostics extends Interceptor {
  final _clock = Stopwatch()..start();
  int? _clientReady;
  int? _firstRequest;
  int? _lastResponse;
  int? _directoryReady;
  int? _mappingReady;
  int? _cleanupStarted;
  int? _status;
  int? _files;
  int _requests = 0;

  void clientReady() => _clientReady = _clock.elapsedMicroseconds;
  void directoryReady() => _directoryReady = _clock.elapsedMicroseconds;
  void mappingReady(int files) {
    _mappingReady = _clock.elapsedMicroseconds;
    _files = files;
  }

  void beginCleanup() => _cleanupStarted = _clock.elapsedMicroseconds;

  @override
  void onRequest(RequestOptions options, RequestInterceptorHandler handler) {
    _requests++;
    _firstRequest ??= _clock.elapsedMicroseconds;
    handler.next(options);
  }

  @override
  void onResponse(Response response, ResponseInterceptorHandler handler) {
    _lastResponse = _clock.elapsedMicroseconds;
    _status = response.statusCode;
    handler.next(response);
  }

  @override
  void onError(DioException err, ErrorInterceptorHandler handler) {
    _lastResponse = _clock.elapsedMicroseconds;
    _status = err.response?.statusCode;
    handler.next(err);
  }

  int? _between(int? start, int? end) =>
      start == null || end == null || end < start ? null : end - start;

  void finish({required bool success}) {
    _clock.stop();
    Log.info(
      'ComicArchiveListing',
      jsonEncode({
        'schema_version': 1,
        'platform': Platform.operatingSystem,
        'app_version': App.version,
        'success': success,
        'client_setup_us': _clientReady,
        'http_wait_us': _between(_firstRequest, _lastResponse),
        'response_to_list_us': _between(_lastResponse, _directoryReady),
        'list_mapping_us': _between(_directoryReady, _mappingReady),
        'client_cleanup_us': _between(
          _cleanupStarted,
          _clock.elapsedMicroseconds,
        ),
        'total_us': _clock.elapsedMicroseconds,
        'request_count': _requests,
        'http_status': _status,
        'file_count': _files,
      }),
    );
  }
}

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:venera_next/network/app_dio.dart'
    show Dio, DioException, DioExceptionType, Options, RHttpAdapter;
import 'package:venera_next/network/request_scope.dart';

import 'operation_failure.dart';
import 'release_version.dart';
import 'application_release.dart';
import 'application_update_download.dart';
import 'application_update_installation.dart';
import 'application_update_reminder.dart';

/// Owns actual HTTP completion independently of the page showing its result.
class ApplicationUpdateService {
  ApplicationUpdateService({
    required Dio Function() createClient,
    required String Function() currentVersion,
    this.forAndroidTv = false,
    this.forHarmonyOS = false,
    this.requestTimeout = const Duration(seconds: 30),
    this.attemptTimeout = const Duration(seconds: 7),
    this.installation,
    this.reminder,
    ApplicationUpdateDownloader? downloader,
  }) : _createClient = createClient,
       _currentVersion = currentVersion,
       _downloader =
           downloader ??
           ApplicationUpdateDownloader(createClient: createClient);

  final Dio Function() _createClient;
  final String Function() _currentVersion;
  final bool forAndroidTv;
  final bool forHarmonyOS;
  final Duration requestTimeout;
  final Duration attemptTimeout;
  final ApplicationUpdateInstallation? installation;
  final ApplicationUpdateReminder? reminder;
  final ApplicationUpdateDownloader _downloader;
  final _pending = <RequestScope, Future<void>>{};
  final _cleanupFailures = <ApplicationUpdateCleanupFailure>[];
  bool _closed = false;
  Future<void>? _closing;
  bool _downloading = false;

  Future<String?> check({RequestScope? scope}) =>
      checkRelease(scope: scope).then((release) => release?.version);

  Future<ApplicationRelease?> checkRelease({RequestScope? scope}) =>
      _own(scope, _check);

  Future<File> download(
    ApplicationReleaseAsset asset, {
    RequestScope? scope,
    void Function(ApplicationUpdateDownloadProgress)? onProgress,
  }) {
    if (_downloading) {
      return Future.error(StateError('An update is already downloading'));
    }
    final platform = installation;
    if (platform == null) {
      return Future.error(StateError('Update installation is unavailable'));
    }
    _downloading = true;
    return _own(
      scope,
      (owned) => _downloader.download(
        asset,
        directory: platform.cacheDirectory,
        scope: owned,
        onProgress: onProgress,
      ),
    ).whenComplete(() => _downloading = false);
  }

  Future<void> verifyPackage(
    File file,
    ApplicationReleaseAsset asset, {
    RequestScope? scope,
  }) => _own(scope, (owned) => _downloader.verify(file, asset, owned));

  Future<void> installPackage(
    ApplicationUpdatePackage package,
    File file, {
    RequestScope? scope,
  }) => _own(scope, (owned) async {
    owned.check();
    final platform = installation;
    if (platform == null || package.requiresExit) {
      throw StateError('This installation requires the platform shutdown flow');
    }
    await platform.install(package, file, scope: owned);
  });

  Future<T> _own<T>(
    RequestScope? scope,
    Future<T> Function(RequestScope) action,
  ) {
    if (_closed) {
      return Future.error(StateError('Application updates are closed'));
    }
    final owned = RequestScope(parent: scope);
    final completion = Completer<T>();
    final settled = completion.future
        .then<void>((_) {}, onError: (Object _, StackTrace _) {})
        .whenComplete(() {
          owned.dispose();
          _pending.remove(owned);
        });
    // Registration precedes injected callbacks, which may reenter close.
    _pending[owned] = settled;
    Future<T>.sync(() => action(owned)).then(
      (value) {
        try {
          owned.check();
          completion.complete(value);
        } catch (error, stack) {
          completion.completeError(error, stack);
        }
      },
      onError: (Object error, StackTrace stack) {
        if (error is ApplicationUpdateDownloadCleanupFailure) {
          _cleanupFailures.add(
            ApplicationUpdateCleanupFailure(
              error.failures,
              cause: error,
              stackTrace: stack,
            ),
          );
        }
        completion.completeError(error, stack);
      },
    );
    return completion.future;
  }

  Future<ApplicationRelease?> _check(RequestScope scope) async {
    scope.check();
    final version = _currentVersion();
    scope.check();
    final dio = _createClient();
    final adapter = dio.httpClientAdapter;
    Object? cause;
    StackTrace? causeStack;
    ApplicationRelease? available;
    Timer? deadline;
    var timedOut = false;
    var cancelled = false;
    final failures = <({Object error, StackTrace stack})>[];
    final includePrerelease = allowsPrereleaseUpdates(version);
    final githubUrl = includePrerelease
        ? 'https://api.github.com/repos/$applicationReleaseRepository/releases?per_page=20'
        : 'https://api.github.com/repos/$applicationReleaseRepository/releases/latest';
    var requestUrl = githubUrl;
    try {
      scope.check();
      // Cancel the actual request on expiry, then join native cleanup below.
      // A Future.timeout alone would leave the HTTP operation running.
      deadline = Timer(requestTimeout, () {
        if (!scope.isCancelled) {
          timedOut = true;
          scope.cancel();
        }
      });
      Object? lastError;
      // Package digests must come from an official origin. The download
      // mirrors only transport bytes that are checked against these digests.
      for (final url in [githubUrl, applicationReleaseIndexUrl]) {
        scope.check();
        requestUrl = url;
        final attempt = RequestScope(parent: scope, timeout: attemptTimeout);
        try {
          final response = await dio.get<Object?>(
            requestUrl,
            cancelToken: attempt.cancelToken,
            options: Options(
              followRedirects: false,
              headers: {
                'Accept': url == githubUrl
                    ? 'application/vnd.github+json'
                    : 'application/json',
                'Cache-Control': 'no-cache',
              },
            ),
          );
          scope.check();
          attempt.check();
          if (response.statusCode != 200) {
            throw FormatException(
              'Unexpected release status: ${response.statusCode}',
            );
          }
          var data = response.data is String
              ? jsonDecode(response.data as String)
              : response.data;
          if (url == applicationReleaseIndexUrl) {
            if (data is! Map ||
                data['schemaVersion'] != 1 ||
                data['latest'] is! Map ||
                data['releases'] is! List) {
              throw const FormatException('Invalid official release index');
            }
            data = includePrerelease ? data['releases'] : data['latest'];
          }
          if (data is! Map && data is! List) {
            throw const FormatException('Invalid release response');
          }
          final releases = data is List ? data : [data];
          for (final release in releases) {
            if (release is! Map ||
                release['tag_name'] is! String ||
                !RegExp(
                  r'^[vV]?\d+\.\d+\.\d+(?:-[A-Za-z0-9.\-]+)?(?:\+[A-Za-z0-9.\-]+)?$',
                ).hasMatch(release['tag_name'] as String)) {
              throw const FormatException('Invalid release metadata');
            }
          }
          final candidates = forHarmonyOS
              ? releases.where(_hasHarmonyPackage).toList()
              : forAndroidTv
              ? releases.where(_hasTvPackage).toList()
              : releases;
          final latest = selectPublishedReleaseVersion(
            candidates,
            includePrerelease: includePrerelease,
          );
          if (latest != null && shouldNotifyRelease(latest, version)) {
            final selected = candidates.whereType<Map>().firstWhere(
              (release) =>
                  release['draft'] != true &&
                  (includePrerelease || release['prerelease'] != true) &&
                  (release['tag_name'] as String).replaceFirst(
                        RegExp(r'^[vV]'),
                        '',
                      ) ==
                      latest,
            );
            available = ApplicationRelease.fromJson(selected);
          }
          lastError = null;
          break;
        } catch (error) {
          scope.check();
          if (attempt.isCancelled) {
            try {
              attempt.check();
            } catch (reason) {
              lastError = reason;
            }
          } else {
            lastError = error;
          }
        } finally {
          attempt.dispose();
        }
      }
      if (lastError != null) throw lastError;
    } catch (error, stack) {
      cause = timedOut
          ? TimeoutException(
              'Application update request timed out',
              requestTimeout,
            )
          : error;
      causeStack = stack;
      cancelled = scope.isCancelled && !timedOut;
    } finally {
      deadline?.cancel();
      Future<void> release(FutureOr<void> Function() action) async {
        try {
          await action();
        } catch (error, stack) {
          failures.add((error: error, stack: stack));
        }
      }

      await release(() => dio.close(force: true));
      if (adapter is RHttpAdapter) await release(adapter.waitForIdle);
    }
    if (failures.isNotEmpty) {
      final failure = ApplicationUpdateCleanupFailure(
        failures,
        cause: cause,
        stackTrace: causeStack,
      );
      _cleanupFailures.add(failure);
      throw failure;
    }
    if (cancelled) throw const RequestCancelled();
    if (cause != null) {
      Error.throwWithStackTrace(
        ApplicationUpdateFailure(
          error: cause,
          stack: causeStack!,
          requestUrl: requestUrl,
        ),
        causeStack,
      );
    }
    scope.check();
    return available;
  }

  static bool _hasTvPackage(Object? release) {
    if (release is! Map || release['assets'] is! List) return false;
    final version = (release['tag_name'] as String).replaceFirst(
      RegExp(r'^[vV]'),
      '',
    );
    // Require the published TV fallback; actual ABI selection happens later.
    return (release['assets'] as List).whereType<Map>().any(
      (asset) =>
          asset['name'] == 'VeneraNext-$version-android-tv.apk' &&
          asset['state'] == 'uploaded' &&
          asset['size'] is num &&
          (asset['size'] as num) > 0,
    );
  }

  static bool _hasHarmonyPackage(Object? release) {
    if (release is! Map || release['assets'] is! List) return false;
    final version = (release['tag_name'] as String).replaceFirst(
      RegExp(r'^[vV]'),
      '',
    );
    final uploaded = (release['assets'] as List).whereType<Map>().where(
      (asset) =>
          asset['state'] == 'uploaded' &&
          asset['size'] is num &&
          (asset['size'] as num) > 0,
    );
    return [
      'VeneraNext-$version-harmonyos-arm64-unsigned.hap',
      'harmonyos-manifest.json',
    ].every((name) => uploaded.any((asset) => asset['name'] == name));
  }

  Future<void> closeAndWait() {
    final closing = _closing;
    if (closing != null) return closing;
    _closed = true;
    final done = Completer<void>();
    _closing = done.future;
    for (final scope in _pending.keys.toList()) {
      scope.cancel();
    }
    _drain().then(done.complete, onError: done.completeError);
    return done.future;
  }

  Future<void> _drain() async {
    while (_pending.isNotEmpty) {
      await Future.wait(_pending.values.toList());
    }
    if (_cleanupFailures.isNotEmpty) {
      throw ApplicationUpdateCleanupFailure([
        for (final failure in _cleanupFailures)
          (error: failure, stack: failure.stackTrace ?? StackTrace.current),
      ]);
    }
  }
}

enum ApplicationUpdateFailureReason {
  timeout,
  connection,
  rateLimit,
  http,
  metadata,
  unknown,
}

class ApplicationUpdateFailure extends OperationFailure {
  ApplicationUpdateFailure({
    required Object error,
    required StackTrace stack,
    required String requestUrl,
  }) : reason = _reason(error),
       statusCode = error is DioException ? error.response?.statusCode : null,
       super(
         message:
             'Failed to check application updates\nGET $requestUrl\n$error'
             '${_responseDiagnostics(error)}',
         cause: error,
         stackTrace: stack,
       );

  final ApplicationUpdateFailureReason reason;
  final int? statusCode;

  static ApplicationUpdateFailureReason _reason(Object error) {
    if (error is TimeoutException) {
      return ApplicationUpdateFailureReason.timeout;
    }
    if (error is FormatException) {
      return ApplicationUpdateFailureReason.metadata;
    }
    if (error is! DioException) return ApplicationUpdateFailureReason.unknown;
    final response = error.response;
    final data = response?.data;
    if (response?.statusCode == 429 ||
        (response?.statusCode == 403 &&
            (response?.headers.map['x-ratelimit-remaining']?.contains('0') ==
                    true ||
                (data is Map &&
                    data['message'] is String &&
                    (data['message'] as String).toLowerCase().contains(
                      'rate limit',
                    ))))) {
      return ApplicationUpdateFailureReason.rateLimit;
    }
    if (error.error is FormatException) {
      return ApplicationUpdateFailureReason.metadata;
    }
    return switch (error.type) {
      DioExceptionType.connectionTimeout ||
      DioExceptionType.sendTimeout ||
      DioExceptionType.receiveTimeout => ApplicationUpdateFailureReason.timeout,
      DioExceptionType.connectionError || DioExceptionType.badCertificate =>
        ApplicationUpdateFailureReason.connection,
      DioExceptionType.badResponse => ApplicationUpdateFailureReason.http,
      _ => ApplicationUpdateFailureReason.unknown,
    };
  }

  static String _responseDiagnostics(Object error) {
    if (error is! DioException || error.response == null) return '';
    final response = error.response!;
    final diagnostics = ['HTTP ${response.statusCode}'];
    for (final name in [
      'x-ratelimit-remaining',
      'x-ratelimit-reset',
      'retry-after',
    ]) {
      final values = response.headers.map[name];
      if (values != null) diagnostics.add('$name: ${values.join(', ')}');
    }
    final data = response.data;
    if (data is Map && data['message'] is String) {
      diagnostics.add(data['message'] as String);
    }
    return '\n${diagnostics.join('\n')}';
  }
}

class ApplicationUpdateCleanupFailure implements FailureDetails {
  ApplicationUpdateCleanupFailure(
    Iterable<({Object error, StackTrace stack})> failures, {
    this.cause,
    this.stackTrace,
  }) : failures = List.unmodifiable(failures);

  final List<({Object error, StackTrace stack})> failures;
  @override
  final Object? cause;
  @override
  final StackTrace? stackTrace;
  @override
  FailureKind get kind => FailureKind.failed;
  @override
  String get message =>
      'Application update cleanup failed: '
      '${failures.map((failure) => failure.error).join('; ')}';
  @override
  String toString() => message;
}

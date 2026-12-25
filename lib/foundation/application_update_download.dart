import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart' as crypto;
import 'package:path/path.dart' as p;
import 'package:venera_next/network/app_dio.dart';
import 'package:venera_next/network/request_scope.dart';

import 'application_release.dart';
import 'operation_failure.dart';

enum ApplicationUpdateDownloadStage { connecting, downloading, verifying }

class ApplicationUpdateDownloadProgress {
  const ApplicationUpdateDownloadProgress({
    required this.stage,
    required this.received,
    required this.total,
    required this.source,
    this.bytesPerSecond = 0,
  });

  final ApplicationUpdateDownloadStage stage;
  final int received;
  final int total;
  final String source;
  final int bytesPerSecond;
}

/// Sequential streaming avoids multiplying traffic on a public mirror. Partial
/// files belong to one digest; only verified bytes are promoted to an installer.
class ApplicationUpdateDownloader {
  ApplicationUpdateDownloader({
    required this.createClient,
    this.firstByteTimeout = const Duration(seconds: 8),
    this.idleTimeout = const Duration(seconds: 20),
  });

  final Dio Function() createClient;
  final Duration firstByteTimeout;
  final Duration idleTimeout;

  Future<File> download(
    ApplicationReleaseAsset asset, {
    required Directory directory,
    required RequestScope scope,
    void Function(ApplicationUpdateDownloadProgress)? onProgress,
  }) async {
    scope.check();
    _validateAsset(asset);
    await directory.create(recursive: true);
    scope.check();
    final root = await directory.resolveSymbolicLinks();
    final complete = File(p.join(root, asset.name));
    final partial = File(p.join(root, '${asset.sha256}.part'));
    for (final file in [complete, partial]) {
      if (await FileSystemEntity.type(file.path, followLinks: false) ==
          FileSystemEntityType.link) {
        throw const FormatException('An update cache file is a symbolic link');
      }
    }

    void progress(
      ApplicationUpdateDownloadStage stage,
      int bytes,
      String source, [
      int speed = 0,
    ]) {
      scope.check();
      onProgress?.call(
        ApplicationUpdateDownloadProgress(
          stage: stage,
          received: bytes,
          total: asset.size,
          source: source,
          bytesPerSecond: speed,
        ),
      );
    }

    if (await complete.exists()) {
      progress(ApplicationUpdateDownloadStage.verifying, asset.size, '');
      if (await _matches(complete, asset, scope)) return complete;
      await complete.delete();
    }
    if (await partial.exists() && await partial.length() > asset.size) {
      await partial.delete();
    }
    if (await partial.exists() && await partial.length() == asset.size) {
      progress(ApplicationUpdateDownloadStage.verifying, asset.size, '');
      if (await _matches(partial, asset, scope)) {
        return partial.rename(complete.path);
      }
      await partial.delete();
    }

    Object? lastError;
    StackTrace? lastStack;
    for (final url in applicationUpdateUrls(asset.downloadUrl)) {
      scope.check();
      final source = Uri.parse(url).host;
      // A partial file can disappear between exists() and length(). Finish
      // local I/O before acquiring resources for this attempt.
      var received = await partial.exists() ? await partial.length() : 0;
      scope.check();
      final dio = createClient();
      final adapter = dio.httpClientAdapter;
      final attempt = RequestScope(parent: scope);
      RandomAccessFile? output;
      Timer? deadline;
      Object? transferError;
      StackTrace? transferStack;
      final cleanupFailures = <({Object error, StackTrace stack})>[];
      void armDeadline(Duration duration) {
        deadline?.cancel();
        deadline = Timer(duration, () {
          attempt.cancel(TimeoutException('Update transfer stalled', duration));
        });
      }

      try {
        progress(ApplicationUpdateDownloadStage.connecting, received, source);
        armDeadline(firstByteTimeout);
        final response = await dio.get<ResponseBody>(
          url,
          cancelToken: attempt.cancelToken,
          options: Options(
            responseType: ResponseType.stream,
            receiveTimeout: idleTimeout,
            headers: {
              'Accept': 'application/octet-stream',
              'Accept-Encoding': 'identity',
              if (received > 0) 'Range': 'bytes=$received-',
            },
          ),
        );
        attempt.check();
        armDeadline(idleTimeout);
        final body = response.data;
        if (body == null) throw const FormatException('Empty update response');
        final status = response.statusCode;
        if (status == 206) {
          final range = RegExp(
            r'^bytes (\d+)-(\d+)/(\d+)$',
          ).firstMatch(response.headers.value('content-range') ?? '');
          if (range == null ||
              int.parse(range.group(1)!) != received ||
              int.parse(range.group(3)!) != asset.size ||
              int.parse(range.group(2)!) != asset.size - 1) {
            throw const FormatException('Invalid update Content-Range');
          }
        } else if (status == 200) {
          // A server ignoring Range sends the whole file. Replace, never append.
          received = 0;
        } else {
          throw FormatException('Unexpected update status: $status');
        }
        final length = response.headers.value('content-length');
        if (length != null && int.tryParse(length) != asset.size - received) {
          throw const FormatException('Incorrect update response size');
        }
        output = await partial.open(mode: FileMode.append);
        await output.truncate(received);
        await output.setPosition(received);
        final clock = Stopwatch()..start();
        var lastProgress = 0;
        var lastBytes = received;
        progress(ApplicationUpdateDownloadStage.downloading, received, source);
        await for (final chunk in body.stream) {
          attempt.check();
          if (received + chunk.length > asset.size) {
            throw const FormatException('Update response exceeds asset size');
          }
          await output.writeFrom(chunk);
          received += chunk.length;
          attempt.check();
          armDeadline(idleTimeout);
          final now = clock.elapsedMilliseconds;
          final elapsed = now - lastProgress;
          if (elapsed >= 200) {
            progress(
              ApplicationUpdateDownloadStage.downloading,
              received,
              source,
              ((received - lastBytes) * 1000 / elapsed).round(),
            );
            lastProgress = now;
            lastBytes = received;
          }
        }
        attempt.check();
        await output.flush();
        await output.close();
        output = null;
        if (received != asset.size) {
          throw const FormatException(
            'Update response ended before completion',
          );
        }
        deadline?.cancel();
        progress(ApplicationUpdateDownloadStage.verifying, received, source);
        if (!await _matches(partial, asset, scope)) {
          await partial.delete();
          throw const ApplicationUpdateIntegrityFailure();
        }
      } catch (error, stack) {
        if (scope.isCancelled) {
          transferError = const RequestCancelled();
        } else if (attempt.isCancelled) {
          try {
            attempt.check();
          } catch (reason) {
            transferError = reason;
          }
        } else {
          transferError = error;
        }
        transferStack = stack;
      } finally {
        deadline?.cancel();
        Future<void> release(FutureOr<void> Function() action) async {
          try {
            await action();
          } catch (error, stack) {
            cleanupFailures.add((error: error, stack: stack));
          }
        }

        await release(() async {
          await output?.close();
        });
        await release(() => dio.close(force: true));
        if (adapter is RHttpAdapter) await release(adapter.waitForIdle);
        attempt.dispose();
      }
      if (cleanupFailures.isNotEmpty) {
        throw ApplicationUpdateDownloadCleanupFailure(
          cleanupFailures,
          cause: transferError,
          stackTrace: transferStack,
        );
      }
      scope.check();
      if (transferError == null) return partial.rename(complete.path);
      if (transferError is FileSystemException) {
        Error.throwWithStackTrace(transferError, transferStack!);
      }
      lastError = transferError;
      lastStack = transferStack;
    }
    Error.throwWithStackTrace(
      ApplicationUpdateDownloadFailure(lastError!),
      lastStack!,
    );
  }

  Future<void> verify(
    File file,
    ApplicationReleaseAsset asset,
    RequestScope scope,
  ) async {
    _validateAsset(asset);
    if (!await _matches(file, asset, scope)) {
      throw const ApplicationUpdateIntegrityFailure();
    }
  }

  static Future<bool> _matches(
    File file,
    ApplicationReleaseAsset asset,
    RequestScope scope,
  ) async {
    scope.check();
    if (!await file.exists() || await file.length() != asset.size) return false;
    final digest = await crypto.sha256
        .bind(
          file.openRead().map((chunk) {
            scope.check();
            return chunk;
          }),
        )
        .first;
    scope.check();
    return digest.toString() == asset.sha256;
  }

  static void _validateAsset(ApplicationReleaseAsset asset) {
    final url = Uri.tryParse(asset.downloadUrl);
    final tag = url != null && url.pathSegments.length == 6
        ? url.pathSegments[4]
        : '';
    final parsed = ApplicationReleaseAsset.fromJson({
      'name': asset.name,
      'state': 'uploaded',
      'size': asset.size,
      'browser_download_url': asset.downloadUrl,
      'digest': 'sha256:${asset.sha256}',
    }, tag);
    if (parsed == null || parsed.version != asset.version || !asset.canVerify) {
      throw const FormatException('Missing or invalid verified release asset');
    }
  }
}

class ApplicationUpdateIntegrityFailure extends OperationFailure {
  const ApplicationUpdateIntegrityFailure()
    : super(message: 'The update package does not match its SHA-256 digest');
}

class ApplicationUpdateDownloadFailure extends OperationFailure {
  ApplicationUpdateDownloadFailure(Object error)
    : super(
        message: 'Failed to download the update package: $error',
        cause: error,
      );
}

class ApplicationUpdateDownloadCleanupFailure extends OperationFailure {
  ApplicationUpdateDownloadCleanupFailure(
    this.failures, {
    super.cause,
    super.stackTrace,
  }) : super(message: 'Update download cleanup failed: $failures');
  final List<({Object error, StackTrace stack})> failures;
}

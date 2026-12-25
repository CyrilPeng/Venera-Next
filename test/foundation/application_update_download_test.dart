import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:venera_next/foundation/application_update_download.dart';
import 'package:venera_next/foundation/application_update_service.dart';
import 'package:venera_next/network/app_dio.dart';
import 'package:venera_next/network/request_scope.dart';

import '../support/application_update_adapter.dart';
import '../support/application_update_fixture.dart';

void main() {
  late Directory directory;
  setUp(() {
    directory = Directory.systemTemp.createTempSync(
      'application-update-download-',
    );
  });
  tearDown(() async {
    await directory.delete(recursive: true);
  });
  final asset = updateTestAsset('VeneraNext-2.0.0-windows.zip');
  test(
    'local write failures stop without repeatedly downloading from mirrors',
    () async {
      await Directory(p.join(directory.path, '${asset.sha256}.part')).create();
      var requests = 0;
      final downloader = ApplicationUpdateDownloader(
        createClient: () => Dio()
          ..httpClientAdapter = UpdateTestAdapter((_) {
            requests++;
            return ResponseBody.fromBytes(
              updateTestBytes,
              200,
              headers: {
                'content-length': ['${asset.size}'],
              },
            );
          }),
      );
      final scope = RequestScope();
      await expectLater(
        downloader.download(asset, directory: directory, scope: scope),
        throwsA(isA<FileSystemException>()),
      );
      expect(requests, 1);
      scope.dispose();
    },
  );
  ResponseBody complete([List<int>? bytes]) => ResponseBody.fromBytes(
    bytes ?? updateTestBytes,
    200,
    headers: {
      'content-length': ['${asset.size}'],
    },
  );

  test(
    'a write failure joined by a close failure keeps both causes and stacks',
    () async {
      await Directory(p.join(directory.path, '${asset.sha256}.part')).create();
      final adapter = ApplicationUpdateAdapter()
        ..closeError = const SocketException('native close failed');
      adapter.released.complete();
      adapter.response.complete(complete());
      final downloader = ApplicationUpdateDownloader(
        createClient: () => Dio()..httpClientAdapter = adapter,
      );
      final scope = RequestScope();
      await expectLater(
        downloader.download(asset, directory: directory, scope: scope),
        throwsA(
          isA<ApplicationUpdateDownloadCleanupFailure>()
              .having(
                (error) => error.cause,
                'transfer cause',
                isA<FileSystemException>(),
              )
              .having((error) => error.stackTrace, 'transfer stack', isNotNull)
              .having(
                (error) => error.failures.map((failure) => failure.error),
                'cleanup failures',
                [isA<SocketException>()],
              ),
        ),
      );
      expect(adapter.paths, hasLength(1));
      expect(await File(p.join(directory.path, asset.name)).exists(), isFalse);
      expect(adapter.closes, 1);
      expect(adapter.draining.isCompleted, isTrue);
      scope.dispose();
    },
  );

  test(
    'a cleanup-only failure keeps a verified partial file without promoting it',
    () async {
      final downloader = ApplicationUpdateDownloader(
        createClient: () => Dio()
          ..httpClientAdapter = UpdateTestAdapter(
            (_) => complete(),
            onClose: () => throw const SocketException('native close failed'),
          ),
      );
      final scope = RequestScope();
      await expectLater(
        downloader.download(asset, directory: directory, scope: scope),
        throwsA(
          isA<ApplicationUpdateDownloadCleanupFailure>()
              .having((error) => error.cause, 'transfer cause', isNull)
              .having((error) => error.stackTrace, 'transfer stack', isNull)
              .having(
                (error) => error.failures.single.error,
                'close failure',
                isA<SocketException>(),
              ),
        ),
      );
      expect(await File(p.join(directory.path, asset.name)).exists(), isFalse);
      expect(
        await File(
          p.join(directory.path, '${asset.sha256}.part'),
        ).readAsBytes(),
        updateTestBytes,
      );
      scope.dispose();
    },
  );

  test(
    'direct failure switches to v4 and only promotes a SHA-256 verified package',
    () async {
      final hosts = <String>[];
      final downloader = ApplicationUpdateDownloader(
        createClient: () =>
            Dio()
              ..httpClientAdapter = UpdateTestAdapter((options) {
                hosts.add(options.uri.host);
                if (hosts.length == 1) {
                  throw DioException(
                    requestOptions: options,
                    type: DioExceptionType.connectionError,
                  );
                }
                return complete();
              }),
      );
      final scope = RequestScope();
      final file = await downloader.download(
        asset,
        directory: directory,
        scope: scope,
      );
      expect(hosts, ['github.com', 'v4.gh-proxy.org']);
      expect(await file.readAsBytes(), updateTestBytes);
      expect(
        await File(p.join(directory.path, '${asset.sha256}.part')).exists(),
        isFalse,
      );
      await downloader.verify(file, asset, scope);
      scope.dispose();
    },
  );

  test(
    'a stalled/incomplete stream resumes at the written offset on the next node',
    () async {
      final ranges = <Object?>[];
      var attempt = 0;
      final downloader = ApplicationUpdateDownloader(
        createClient: () =>
            Dio()
              ..httpClientAdapter = UpdateTestAdapter((options) {
                ranges.add(options.headers['Range']);
                if (++attempt == 1) {
                  late StreamController<Uint8List> body;
                  body = StreamController<Uint8List>(
                    onListen: () {
                      body.add(
                        Uint8List.fromList(updateTestBytes.take(2000).toList()),
                      );
                      body.addError(const SocketException('connection lost'));
                      unawaited(body.close());
                    },
                  );
                  return ResponseBody(
                    body.stream,
                    200,
                    headers: {
                      'content-length': ['${asset.size}'],
                    },
                  );
                }
                return ResponseBody.fromBytes(
                  updateTestBytes.skip(2000).toList(),
                  206,
                  headers: {
                    'content-range': ['bytes 2000-4095/4096'],
                    'content-length': ['2096'],
                  },
                );
              }),
      );
      final scope = RequestScope();
      final file = await downloader.download(
        asset,
        directory: directory,
        scope: scope,
      );
      expect(ranges, [null, 'bytes=2000-']);
      expect(await file.readAsBytes(), updateTestBytes);
      scope.dispose();
    },
  );

  test(
    'a server ignoring Range replaces the partial file instead of appending',
    () async {
      await File(
        p.join(directory.path, '${asset.sha256}.part'),
      ).writeAsBytes(updateTestBytes.take(2000).toList());
      final downloader = ApplicationUpdateDownloader(
        createClient: () =>
            Dio()
              ..httpClientAdapter = UpdateTestAdapter((options) {
                expect(options.headers['Range'], 'bytes=2000-');
                return complete();
              }),
      );
      final scope = RequestScope();
      final file = await downloader.download(
        asset,
        directory: directory,
        scope: scope,
      );
      expect(await file.readAsBytes(), updateTestBytes);
      scope.dispose();
    },
  );

  test(
    'invalid ranges are not written and all four sources are tried in order',
    () async {
      await File(
        p.join(directory.path, '${asset.sha256}.part'),
      ).writeAsBytes(updateTestBytes.take(2000).toList());
      final hosts = <String>[];
      final downloader = ApplicationUpdateDownloader(
        createClient: () =>
            Dio()
              ..httpClientAdapter = UpdateTestAdapter((options) {
                hosts.add(options.uri.host);
                return ResponseBody.fromBytes(
                  updateTestBytes.skip(2000).toList(),
                  206,
                  headers: {
                    'content-range': ['bytes 0-2095/4096'],
                  },
                );
              }),
      );
      final scope = RequestScope();
      await expectLater(
        downloader.download(asset, directory: directory, scope: scope),
        throwsA(isA<ApplicationUpdateDownloadFailure>()),
      );
      expect(hosts, [
        'github.com',
        'v4.gh-proxy.org',
        'v6.gh-proxy.org',
        'gh-proxy.org',
      ]);
      expect(
        await File(p.join(directory.path, '${asset.sha256}.part')).length(),
        2000,
      );
      expect(await File(p.join(directory.path, asset.name)).exists(), isFalse);
      scope.dispose();
    },
  );

  test(
    'a bad digest is never promoted or reused as a completed installer',
    () async {
      final bytes = List<int>.of(updateTestBytes)..[0] = 99;
      final downloader = ApplicationUpdateDownloader(
        createClient: () =>
            Dio()
              ..httpClientAdapter = UpdateTestAdapter((_) => complete(bytes)),
      );
      final scope = RequestScope();
      await expectLater(
        downloader.download(asset, directory: directory, scope: scope),
        throwsA(
          isA<ApplicationUpdateDownloadFailure>().having(
            (error) => error.cause,
            'digest failure',
            isA<ApplicationUpdateIntegrityFailure>(),
          ),
        ),
      );
      expect(await File(p.join(directory.path, asset.name)).exists(), isFalse);
      expect(
        await File(p.join(directory.path, '${asset.sha256}.part')).exists(),
        isFalse,
      );
      scope.dispose();
    },
  );

  test(
    'a cached package is rechecked and changed bytes are refused before installation',
    () async {
      final cached = File(p.join(directory.path, asset.name));
      await cached.writeAsBytes(updateTestBytes);
      final downloader = ApplicationUpdateDownloader(
        createClient: () => throw StateError('cached file should not download'),
      );
      final scope = RequestScope();
      expect(
        (await downloader.download(
          asset,
          directory: directory,
          scope: scope,
        )).path,
        cached.path,
      );
      await cached.writeAsBytes(List<int>.of(updateTestBytes)..[0] = 99);
      await expectLater(
        downloader.verify(cached, asset, scope),
        throwsA(isA<ApplicationUpdateIntegrityFailure>()),
      );
      scope.dispose();
    },
  );

  test(
    'application shutdown cancels the download and joins native cleanup',
    () async {
      final adapter = ApplicationUpdateAdapter();
      final service = ApplicationUpdateService(
        currentVersion: () => '1.0.0',
        installation: UpdateTestInstallation(directory),
        createClient: () => Dio()..httpClientAdapter = adapter,
      );
      final result = expectLater(
        service.download(asset),
        throwsA(isA<RequestCancelled>()),
      );
      await adapter.entered.future;
      var closed = false;
      final closing = service.closeAndWait().then((_) => closed = true);
      await adapter.draining.future;
      expect(closed, isFalse);
      adapter.released.complete();
      await Future.wait([result, closing]);
      expect(closed, isTrue);
      expect(await File(p.join(directory.path, asset.name)).exists(), isFalse);
    },
  );
}

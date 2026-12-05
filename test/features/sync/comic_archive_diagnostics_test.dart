import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:venera_next/features/sync/comic_backup.dart';
import 'package:venera_next/foundation/app.dart';
import 'package:venera_next/foundation/log.dart';
import 'package:venera_next/network/app_dio.dart';
import 'package:venera_next/network/webdav.dart';

const _directoryXml = '''<?xml version="1.0"?>
<d:multistatus xmlns:d="DAV:">
  <d:response><d:href>/archive/</d:href><d:propstat><d:prop>
    <d:resourcetype><d:collection/></d:resourcetype>
  </d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>
  <d:response><d:href>/archive/private-title.cbz</d:href><d:propstat><d:prop>
    <d:getcontentlength>12</d:getcontentlength>
    <d:getlastmodified>Sat, 05 Dec 2026 00:00:00 GMT</d:getlastmodified>
    <d:resourcetype/>
  </d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>
</d:multistatus>''';

final class _TimedAdapter extends RHttpAdapter {
  final requested = Completer<void>();
  final response = Completer<ResponseBody>();
  final closing = Completer<void>();
  final release = Completer<void>();
  Object? closeError;
  int closes = 0;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) {
    expect(options.method, 'PROPFIND');
    if (!requested.isCompleted) requested.complete();
    return response.future;
  }

  @override
  void close({bool force = false}) {
    closes++;
    if (closeError != null) throw closeError!;
  }

  @override
  Future<void> waitForIdle() {
    if (!closing.isCompleted) closing.complete();
    return release.future;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late bool wasInitialized;
  late bool wasMuted;

  setUp(() {
    wasInitialized = App.isInitialized;
    wasMuted = Log.isMuted;
    App.isInitialized = false;
    Log.isMuted = false;
    Log.clear();
  });
  tearDown(() {
    Log.clear();
    App.isInitialized = wasInitialized;
    Log.isMuted = wasMuted;
  });

  WebDavComicBackupOps operations(_TimedAdapter adapter) =>
      WebDavComicBackupOps(
        createClient: (config) =>
            config.endpoint.createClient(adapter: adapter),
      );
  final config = BackupConfig(
    url: 'https://private-host.example/dav',
    user: 'private-account',
    pass: 'private-password',
    remotePath: '/archive/',
  );

  Map<String, dynamic> report() =>
      jsonDecode(
            Log.logs
                .singleWhere((entry) => entry.title == 'ComicArchiveListing')
                .content,
          )
          as Map<String, dynamic>;

  test(
    'archive timings distinguish HTTP waits from owned client cleanup',
    () async {
      final adapter = _TimedAdapter();
      var completed = false;
      final listing = operations(
        adapter,
      ).list(config).whenComplete(() => completed = true);
      addTearDown(() async {
        if (!adapter.response.isCompleted) {
          adapter.response.complete(
            ResponseBody.fromString(_directoryXml, 207),
          );
        }
        if (!adapter.release.isCompleted) adapter.release.complete();
        await listing;
      });
      await adapter.requested.future;
      await Future<void>.delayed(const Duration(milliseconds: 15));
      adapter.response.complete(ResponseBody.fromString(_directoryXml, 207));
      await adapter.closing.future;
      expect(completed, isFalse);
      expect(
        Log.logs.where((entry) => entry.title == 'ComicArchiveListing'),
        isEmpty,
      );
      await Future<void>.delayed(const Duration(milliseconds: 15));
      adapter.release.complete();
      final files = await listing;
      expect(files.single.name, 'private-title.cbz');
      expect(adapter.closes, 1);
      final data = report();
      expect(data['success'], isTrue);
      expect(data['request_count'], 1);
      expect(data['http_status'], 207);
      expect(data['file_count'], 1);
      expect(data['http_wait_us'], greaterThan(0));
      expect(data['client_cleanup_us'], greaterThan(0));
      expect(data['response_to_list_us'], greaterThanOrEqualTo(0));
      expect(data['list_mapping_us'], greaterThanOrEqualTo(0));
      expect(
        data['total_us'],
        greaterThanOrEqualTo(data['http_wait_us'] + data['client_cleanup_us']),
      );
      expect(jsonEncode(data), isNot(contains('private-')));
    },
  );

  test(
    'a directory HTTP failure records its status without inventing parsing',
    () async {
      final adapter = _TimedAdapter()
        ..response.complete(ResponseBody.fromString('private-response', 404))
        ..release.complete();
      await expectLater(
        operations(adapter).list(config),
        throwsA(isA<DioException>()),
      );
      final data = report();
      expect(data['success'], isFalse);
      expect(data['http_status'], 404);
      expect(data['response_to_list_us'], isNull);
      expect(data['file_count'], isNull);
      expect(jsonEncode(data), isNot(contains('private-')));
    },
  );

  test(
    'failed cleanup remains a failure after the directory was received',
    () async {
      final adapter = _TimedAdapter()
        ..response.complete(ResponseBody.fromString(_directoryXml, 207))
        ..release.complete()
        ..closeError = StateError('private-cleanup-error');
      await expectLater(
        operations(adapter).list(config),
        throwsA(isA<WebDavClientCleanupFailure>()),
      );
      final data = report();
      expect(data['success'], isFalse);
      expect(data['http_status'], 207);
      expect(data['file_count'], 1);
      expect(jsonEncode(data), isNot(contains('private-')));
    },
  );
}

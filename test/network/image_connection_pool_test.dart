import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rhttp/rhttp.dart' as http;
import 'package:venera_next/foundation/app.dart';
import 'package:venera_next/foundation/appdata.dart';
import 'package:venera_next/network/app_dio.dart';
import 'package:venera_next/network/image_connection_pool.dart';
import 'package:venera_next/network/image_http_client.dart';
import 'package:venera_next/network/images.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    App.version = 'image-pool-test';
    final previousProxy = appdata.settings['proxy'];
    appdata.settings['proxy'] = 'direct';
    addTearDown(() => appdata.settings['proxy'] = previousProxy);
    await http.Rhttp.init();
  });
  late HttpServer server;
  late String origin;
  final sockets = <int>[];
  final requestHeaders = <String?>[];
  setUp(() async {
    sockets.clear();
    requestHeaders.clear();
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    origin = 'http://127.0.0.1:${server.port}';
  });
  tearDown(() async {
    ImageConnectionPool.shared.clear();
    await server.close(force: true);
  });

  void serve() {
    server.listen((request) async {
      sockets.add(request.connectionInfo!.remotePort);
      requestHeaders.add(request.headers.value('x-page'));
      await request.drain<void>();
      request.response.add([1, 2, 3]);
      await request.response.close();
    });
  }

  Future<void> page(
    String path, {
    String? source = 'a',
    Map<String, String>? headers,
    bool follow = true,
  }) async {
    final owner = ImageHttpClient(
      AppDio.forImages(
        BaseOptions(
          headers: headers,
          followRedirects: follow,
          responseType: ResponseType.stream,
        ),
        source,
      ),
    );
    final body = await owner
        .run<List<int>>((dio) async* {
          final result = await dio.get<ResponseBody>('$origin/$path');
          yield* result.data!.stream;
        })
        .expand((chunk) => chunk)
        .toList();
    expect(body, [1, 2, 3]);
  }

  test(
    'independent image owners keep one socket, not the headers or a stale exit session',
    () async {
      serve();
      await page('1', headers: {'x-page': 'first'});
      await page('2');
      expect(sockets.toSet(), hasLength(1));
      expect(requestHeaders, ['first', null]);
      final resume = await ImageDownloader.prepareForExit();
      resume();
      await page('3');
      expect(sockets.toSet(), hasLength(2));
    },
  );
  test(
    'other sources, credentials, redirect policies and unscoped callers are isolated',
    () async {
      serve();
      await page('1');
      await page('2', source: 'b');
      await page('3', follow: false);
      await page('4', headers: {'Authorization': 'Bearer test'});
      await page('5', headers: {'Cookie': 'id=test'});
      await page('6', source: null);
      await page('7');
      expect(sockets.toSet(), hasLength(6));
      expect(sockets.first, sockets.last);
    },
  );
  test(
    'cancelling one active response and clearing the pool leave its sibling usable',
    () async {
      final release = Completer<void>();
      addTearDown(() {
        if (!release.isCompleted) release.complete();
      });
      server.listen((r) async {
        await r.drain<void>();
        r.response.bufferOutput = false;
        r.response.add([1]);
        await r.response.flush();
        await release.future;
        try {
          r.response.add([2]);
          await r.response.close();
        } on IOException {
          // The cancelled socket may have already closed.
        }
      });
      final owners = List.generate(
        2,
        (_) => ImageHttpClient(
          AppDio.forImages(BaseOptions(responseType: ResponseType.stream), 'a'),
        ),
      );
      addTearDown(() => Future.wait(owners.map((owner) => owner.close())));
      final results = await Future.wait([
        for (var i = 0; i < owners.length; i++)
          owners[i].dio.get<ResponseBody>('$origin/$i'),
      ]);
      final other = results.last.data!.stream.expand((chunk) => chunk).toList();
      await results.first.data!.stream.first;
      ImageConnectionPool.shared.clear();
      await owners.first.close().timeout(const Duration(seconds: 5));
      release.complete();
      expect(await other, [1, 2]);
    },
  );

  test(
    'shared creation, eviction, idle timeout and network settings isolate native clients',
    () async {
      final pool = ImageConnectionPool(capacity: 1, idle: Duration.zero);
      addTearDown(pool.clear);
      const settings = http.ClientSettings(
        proxySettings: http.ProxySettings.noProxy(),
        redirectSettings: http.RedirectSettings.limited(5),
        throwOnStatusCode: false,
        dnsSettings: http.DnsSettings.static(),
        tlsSettings: http.TlsSettings(),
      );
      final request = RequestOptions(path: 'https://images.example.test/1');
      final leases = await Future.wait([
        for (int i = 0; i < 2; i++) pool.acquire('a', request, settings),
      ]);
      final original = leases.first!.client;
      expect(leases.last!.client, same(original));
      final changed = await pool.acquire(
        'a',
        request,
        settings.copyWith(
          dnsSettings: const http.DnsSettings.static(
            overrides: {
              'images.example.test': ['127.0.0.1'],
            },
          ),
        ),
      );
      expect(changed!.client, isNot(same(original)));
      leases.first!.release();
      leases.first!.release();
      // ignore: invalid_use_of_internal_member
      expect(original.ref.isDisposed, isFalse);
      leases.last!.release();
      // ignore: invalid_use_of_internal_member
      expect(original.ref.isDisposed, isTrue);
      changed.release();
      await pumpEventQueue();
      // ignore: invalid_use_of_internal_member
      expect(changed.client.ref.isDisposed, isTrue);
    },
  );
}

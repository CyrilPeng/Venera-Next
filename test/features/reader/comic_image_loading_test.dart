import 'dart:io';
import 'dart:ui' as ui;

import 'package:dio/dio.dart';
import 'package:rhttp/rhttp.dart' as rhttp;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera_next/features/reader/comic_image.dart';
import 'package:venera_next/features/reader/image_retry.dart';
import 'package:venera_next/features/reader/image_retry_policy.dart';
import 'package:venera_next/foundation/log.dart';
import 'package:venera_next/network/image_request_trace.dart';

class _ProgressStream extends ImageStreamCompleter {
  void progress(int bytes) => reportImageChunkEvent(
    ImageChunkEvent(cumulativeBytesLoaded: bytes, expectedTotalBytes: 1000),
  );

  void complete() {
    final recorder = ui.PictureRecorder();
    ui.Canvas(recorder).drawColor(Colors.grey, ui.BlendMode.src);
    final picture = recorder.endRecording();
    setImage(ImageInfo(image: picture.toImageSync(20, 20)));
    picture.dispose();
  }

  void fail([Object? error]) =>
      reportError(exception: error ?? StateError('controlled failure'));
}

class _Provider extends ImageProvider<_Provider> {
  late _ProgressStream stream;
  int resolutions = 0;

  @override
  Future<_Provider> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture(this);

  @override
  void resolveStreamForKey(
    ImageConfiguration configuration,
    ImageStream stream,
    _Provider key,
    ImageErrorListener handleError,
  ) {
    resolutions++;
    stream.setCompleter(this.stream = _ProgressStream());
  }
}

Widget _host(_Provider image) => MaterialApp(home: ComicImage(image: image));

void main() {
  final interrupted = DioException(
    requestOptions: RequestOptions(path: '/page'),
    error: rhttp.RhttpConnectionException(
      rhttp.HttpRequest(
        method: rhttp.HttpMethod.get,
        url: 'https://example.test/page',
      ),
      'UnexpectedEof: tls handshake eof',
    ),
  );

  const sendEof =
      'hyper_util::client::legacy::Error(SendRequest, '
      'hyper::Error(Io, Custom { kind: UnexpectedEof, error: '
      '"peer closed connection without sending TLS close_notify: [redacted]" }))';
  const sendAborted =
      'hyper_util::client::legacy::Error(SendRequest, '
      'hyper::Error(Io, Kind(ConnectionAborted)))';
  rhttp.HttpRequest request([String method = 'GET']) => rhttp.HttpRequest(
    method: rhttp.HttpMethod(method),
    url: 'https://example.test/private-page',
  );
  rhttp.RhttpUnknownException unknown(
    String message, {
    String method = 'GET',
  }) => rhttp.RhttpUnknownException(request(method), message);
  DioException unknownDio(
    Object error, {
    String method = 'GET',
    DioExceptionType type = DioExceptionType.unknown,
    Response<dynamic>? response,
  }) => DioException(
    requestOptions: RequestOptions(path: '/private-page', method: method),
    type: type,
    response: response,
    error: error,
  );
  final closed = unknownDio(unknown(sendEof));
  final aborted = unknownDio(unknown(sendAborted));
  final timeout = unknownDio(rhttp.RhttpTimeoutException(request()));

  test(
    'retry diagnostics separate attempts and skipped errors without image details',
    () {
      Log.clear();
      addTearDown(Log.clear);
      readerImageRetryDelay(closed, 1);
      readerImageRetryDelay(
        unknown('private failure: $sendEof'),
        0,
        preload: true,
      );
      readerImageRetryDelay(closed, 1, preload: true);
      readerImageRetryDelay(unknown('private failure'), 0);
      final records = Log.logs
          .where((item) => item.title == 'Reader image retry')
          .map((item) => item.content)
          .toList();
      expect(records, hasLength(4));
      expect(records[0], contains('page scheduled retry=2/5 delayMs=4000'));
      expect(records[1], contains('preload scheduled retry=1/1 delayMs=2000'));
      expect(records[2], contains('skipped retries=1/1 reason=limit'));
      expect(records[3], contains('reason=unknown'));
      expect(records.join(), isNot(contains('private')));
    },
  );

  test('interrupted GETs and timeouts respect the page and preload budgets', () {
    for (final failure in [
      closed,
      aborted,
      timeout,
      rhttp.RhttpTimeoutException(request()),
    ]) {
      expect(
        readerImageRetryDelay(failure, 0, preload: true),
        const Duration(seconds: 2),
      );
      expect(readerImageRetryDelay(failure, 1, preload: true), isNull);
      for (final (attempt, wait) in [2, 4, 8, 15, 30].indexed) {
        expect(
          readerImageRetryDelay(failure, attempt),
          Duration(seconds: wait),
        );
      }
      expect(readerImageRetryDelay(failure, 5), isNull);
    }
    for (final kind in [
      'ConnectionAborted',
      'ConnectionReset',
      'UnexpectedEof',
    ]) {
      for (final detail in [
        'Kind($kind)',
        'Custom { kind: $kind, error: "interrupted" }',
        'Os { code: 103, kind: $kind, message: "interrupted" }',
      ]) {
        final message =
            'hyper_util::client::legacy::Error(SendRequest, hyper::Error(Io, $detail))';
        expect(
          readerImageRetryDelay(unknown(message), 0),
          const Duration(seconds: 2),
          reason: message,
        );
      }
    }
    for (final other in [
      unknown('malformed request'),
      unknown('connection reset'),
      unknown('ConnectionAborted'),
      unknown('Invalid Status Code: 503'),
      unknown(sendEof.replaceFirst('UnexpectedEof', 'InvalidData')),
      unknown(sendAborted.replaceFirst('ConnectionAborted', 'InvalidData')),
      unknown(sendAborted.replaceFirst('ConnectionAborted', 'BrokenPipe')),
      unknown(sendAborted.replaceFirst('ConnectionAborted', 'TimedOut')),
      unknown(
        'hyper_util::client::legacy::Error(SendRequest, '
        'hyper::Error(Io, Custom { kind: Other, error: "kind: ConnectionAborted" }))',
      ),
      unknown(
        'hyper_util::client::legacy::Error(SendRequest, '
        'hyper::Error(Io, Os { code: 22, kind: InvalidInput, '
        'message: "kind: ConnectionReset" }))',
      ),
      unknown(
        'hyper_util::client::legacy::Error(SendRequest, '
        'hyper::Error(Io, Kind(ConnectionAbortedExtra)))',
      ),
      unknownDio(
        unknown(sendEof),
        response: Response(
          requestOptions: closed.requestOptions,
          statusCode: 404,
        ),
      ),
      unknownDio(
        unknown(sendAborted),
        response: Response(
          requestOptions: aborted.requestOptions,
          statusCode: 404,
        ),
      ),
      unknown(sendEof.replaceFirst('SendRequest', 'Body')),
      unknown(sendAborted.replaceFirst('SendRequest', 'Body')),
      unknown(
        'hyper_util::client::legacy::Error(SendRequest, '
        'hyper::Error(Body, Kind(ConnectionAborted)))',
      ),
      unknown(
        'hyper_util::client::legacy::Error(Connect, '
        'hyper::Error(Io, Kind(ConnectionAborted)))',
      ),
      unknown(
        'hyper::Error(Body, Custom { kind: UnexpectedEof, error: "truncated" })',
      ),
      unknown('hyper::Error(IncompleteMessage)'),
      unknown('InvalidCertificate: $sendEof'),
      unknown('UnknownIssuer: $sendAborted'),
      unknown(sendEof, method: 'POST'),
      unknown(sendAborted, method: 'POST'),
      unknownDio(unknown(sendEof), method: 'POST'),
      unknownDio(unknown(sendAborted), method: 'POST'),
      unknownDio(unknown(sendEof), type: DioExceptionType.cancel),
      unknownDio(unknown(sendAborted), type: DioExceptionType.cancel),
      rhttp.RhttpCancelException(request()),
      unknownDio(unknown(sendEof), type: DioExceptionType.badCertificate),
      unknownDio(unknown(sendAborted), type: DioExceptionType.badCertificate),
      rhttp.RhttpInvalidCertificateException(
        request: request(),
        message: sendAborted,
      ),
      const TlsException('handshake failed'),
      StateError(sendEof),
      StateError(sendAborted),
    ]) {
      expect(readerImageRetryDelay(other, 0), isNull, reason: other.toString());
    }
  });

  test('cancelled requests and non-GET timeouts do not retry', () {
    for (final other in [
      rhttp.RhttpTimeoutException(request('POST')),
      unknownDio(rhttp.RhttpTimeoutException(request()), method: 'POST'),
      unknownDio(
        rhttp.RhttpTimeoutException(request()),
        type: DioExceptionType.cancel,
      ),
    ]) {
      expect(readerImageRetryDelay(other, 0), isNull, reason: other.toString());
    }
  });

  for (final (label, failure) in [
    ('a send EOF', closed),
    ('a SendRequest abort', aborted),
    ('a native timeout', timeout),
    (
      'a response header timeout',
      DioException.receiveTimeout(
        requestOptions: closed.requestOptions,
        timeout: const Duration(seconds: 15),
      ),
    ),
  ]) {
    testWidgets(
      'an idle image recovers after $label without scrolling',
      (tester) async {
        final image = _Provider();
        final retries = ReaderImageRetries();
        addTearDown(retries.dispose);
        await tester.pumpWidget(
          MaterialApp(
            home: ReaderImageRetryScope(
              retries: retries,
              child: ComicImage(image: image),
            ),
          ),
        );
        const key = 'private-test-image';
        Log.clear();
        addTearDown(Log.clear);
        ImageRequestTrace(key).failed(failure);
        image.stream.fail(failure);
        await tester.pump();
        expect(
          find.text('Image failed to load. Retrying automatically.'),
          findsOneWidget,
        );
        await tester.pump(const Duration(milliseconds: 1999));
        expect(image.resolutions, 1);
        await tester.pump(const Duration(milliseconds: 1));
        expect(image.resolutions, 2);
        ImageRequestTrace(key).succeeded();
        final events = Log.logs
            .where((e) => e.title == 'Reader image retry')
            .map((e) => e.content);
        expect(
          events,
          everyElement(contains('image=${ImageRequestTrace.idFor(failure)}')),
        );
        expect(events, contains(contains('page executing')));
        image.stream.complete();
        await tester.pump();
        expect(retries.value, 0);
        expect(tester.widget<RawImage>(find.byType(RawImage)).image, isNotNull);
        await tester.pumpWidget(const SizedBox());
      },
      variant: TargetPlatformVariant(<TargetPlatform>{
        TargetPlatform.android,
        TargetPlatform.windows,
      }),
    );
  }

  DioException response(int status, {String? wait, String method = 'GET'}) {
    final options = RequestOptions(path: '/page', method: method);
    return DioException.badResponse(
      requestOptions: options,
      statusCode: status,
      response: Response(
        requestOptions: options,
        statusCode: status,
        headers: Headers.fromMap({
          if (wait != null) 'Retry-After': [wait],
        }),
      ),
    );
  }

  test(
    'reader respects access failures, method, rate limits and certificate errors',
    () {
      expect(readerImageRetryDelay(response(403), 0, preload: true), isNull);
      expect(
        readerImageRetryDelay(response(403), 0),
        const Duration(seconds: 4),
      );
      expect(readerImageRetryDelay(response(403), 1), isNull);
      expect(readerImageRetryDelay(response(404), 0), isNull);
      expect(readerImageRetryDelay(response(502, method: 'POST'), 0), isNull);
      expect(
        readerImageRetryDelay(response(429, wait: '43'), 0),
        const Duration(seconds: 43),
      );
      expect(readerImageRetryDelay(response(429, wait: '1800'), 0), isNull);
      expect(readerImageRetryDelay(response(503, wait: 'bad'), 0), isNull);
      expect(
        readerImageRetryDelay(response(504), 4),
        const Duration(seconds: 30),
      );
      expect(
        readerImageRetryDelay(
          DioException(
            requestOptions: RequestOptions(path: '/page'),
            error: rhttp.RhttpConnectionException(
              rhttp.HttpRequest(
                method: rhttp.HttpMethod.get,
                url: 'https://example.test/page',
              ),
              'tls handshake eof: invalid certificate',
            ),
          ),
          0,
        ),
        isNull,
      );
    },
  );

  testWidgets('an idle page retries TLS EOF five times, then stays manual', (
    tester,
  ) async {
    final image = _Provider();
    final retries = ReaderImageRetries();
    addTearDown(retries.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: ReaderImageRetryScope(
          retries: retries,
          child: ComicImage(image: image),
        ),
      ),
    );
    for (final (index, wait) in [2, 4, 8, 15, 30].indexed) {
      image.stream.fail(interrupted);
      await tester.pump();
      expect(retries.value, 1);
      expect(
        find.text('Image failed to load. Retrying automatically.'),
        findsOneWidget,
      );
      expect(find.text('Retry'), findsOneWidget);
      await tester.pump(Duration(milliseconds: wait * 1000 - 1));
      expect(image.resolutions, index + 1);
      await tester.pump(const Duration(milliseconds: 1));
      expect(image.resolutions, index + 2);
    }
    image.stream.fail(interrupted);
    await tester.pump(const Duration(minutes: 2));
    expect(image.resolutions, 6);
    expect(
      find.text('Image failed to load. Retrying automatically.'),
      findsNothing,
    );
    retries.retryAll();
    await tester.pump();
    image.stream.complete();
    await tester.pump();
    expect(retries.value, 0);
    expect(tester.widget<RawImage>(find.byType(RawImage)).image, isNotNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'manual retry interrupts backoff and replacement cancels timers',
    (tester) async {
      final first = _Provider();
      final second = _Provider();
      await tester.pumpWidget(_host(first));
      first.stream.fail(interrupted);
      await tester.pump();
      await tester.tap(find.text('Retry'));
      await tester.pump();
      expect(first.resolutions, 2);
      first.stream.fail(StateError('stop'));
      await tester.pump(const Duration(seconds: 5));
      expect(first.resolutions, 2);
      await tester.tap(find.text('Retry'));
      await tester.pump();
      first.stream.fail(interrupted);
      await tester.pumpWidget(_host(second));
      await tester.pump(const Duration(seconds: 3));
      expect(first.resolutions, 3);
      expect(second.resolutions, 1);
      second.stream.fail(interrupted);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'retry prioritizes visible failures and leaves other streams alone',
    (tester) async {
      final retries = ReaderImageRetries();
      addTearDown(retries.dispose);
      final images = List.generate(5, (_) => _Provider());
      final scroll = ScrollController(initialScrollOffset: 900);
      addTearDown(scroll.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ReaderImageRetryScope(
              retries: retries,
              child: Stack(
                children: [
                  SingleChildScrollView(
                    controller: scroll,
                    child: Column(
                      children: [
                        for (final image in images)
                          SizedBox(
                            height: 300,
                            width: 400,
                            child: ComicImage(image: image),
                          ),
                      ],
                    ),
                  ),
                  ReaderRetryImagesButton(retries: retries),
                ],
              ),
            ),
          ),
        ),
      );
      expect(find.byIcon(Icons.refresh), findsNothing);
      images[0].stream.fail();
      images[1].stream.complete();
      // Image 2 is still loading, images 3 and 4 are on screen.
      images[3].stream.fail();
      images[4].stream.fail();
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Retry failed images (3)'));
      retries.retryAll();
      await tester.pumpAndSettle();
      expect(images.map((i) => i.resolutions), [1, 1, 1, 2, 2]);
      images[3].stream.complete();
      await tester.pumpAndSettle();
      expect(images.map((i) => i.resolutions), [2, 1, 1, 2, 2]);
      images[0].stream.complete();
      images[4].stream.fail();
      await tester.pumpAndSettle();
      expect(find.byTooltip('Retry failed images (1)'), findsOneWidget);
      expect(scroll.offset, 900);
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();
      images[4].stream.complete();
      await tester.pumpAndSettle();
      expect(images.map((i) => i.resolutions), [2, 1, 1, 2, 3]);
      expect(find.byIcon(Icons.refresh), findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('switching chapters drops queued and active retry targets', (
    tester,
  ) async {
    final retries = ReaderImageRetries();
    addTearDown(retries.dispose);
    final old = List.generate(3, (_) => _Provider());
    final fresh = _Provider();
    Widget view(List<_Provider> pages) => MaterialApp(
      home: ReaderImageRetryScope(
        retries: retries,
        child: Row(
          children: [
            for (final page in pages) Expanded(child: ComicImage(image: page)),
          ],
        ),
      ),
    );
    await tester.pumpWidget(view(old));
    for (final page in old) {
      page.stream.fail();
    }
    await tester.pumpAndSettle();
    retries.retryAll();
    await tester.pumpAndSettle();
    expect(old.map((i) => i.resolutions), [2, 2, 1]);
    await tester.pumpWidget(view([fresh]));
    fresh.stream.fail();
    await tester.pumpAndSettle();
    expect(retries.value, 1);
    retries.retryAll();
    await tester.pumpAndSettle();
    expect(fresh.resolutions, 2);
    expect(old.map((i) => i.resolutions), [2, 2, 1]);
    await tester.pumpWidget(const SizedBox());
    expect(retries.value, 0);
  });

  testWidgets(
    'bursty progress presents the latest value and cannot overwrite completion',
    (tester) async {
      final image = _Provider();
      await tester.pumpWidget(_host(image));
      for (var value = 10; value <= 800; value += 10) {
        image.stream.progress(value);
      }
      expect(
        tester
            .widget<CircularProgressIndicator>(
              find.byType(CircularProgressIndicator),
            )
            .value,
        0,
      );
      await tester.pump();
      expect(
        tester
            .widget<CircularProgressIndicator>(
              find.byType(CircularProgressIndicator),
            )
            .value,
        0.8,
      );
      image.stream.progress(900);
      image.stream.complete();
      await tester.pump();
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(tester.widget<RawImage>(find.byType(RawImage)).image, isNotNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('failure, replacement and disposal retire queued progress', (
    tester,
  ) async {
    final first = _Provider();
    final second = _Provider();
    await tester.pumpWidget(_host(first));
    first.stream.progress(800);
    first.stream.fail();
    await tester.pump();
    expect(find.textContaining('controlled failure'), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);
    await tester.pumpWidget(_host(second));
    expect(
      tester
          .widget<CircularProgressIndicator>(
            find.byType(CircularProgressIndicator),
          )
          .value,
      0,
    );
    second.stream.progress(200);
    await tester.pump();
    expect(
      tester
          .widget<CircularProgressIndicator>(
            find.byType(CircularProgressIndicator),
          )
          .value,
      0.2,
    );
    second.stream.progress(400);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    expect(tester.takeException(), isNull);
  });
}

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera_next/foundation/image_provider/base_image_provider.dart';
import 'package:venera_next/foundation/image_provider/reader_image.dart';
import 'package:venera_next/foundation/log.dart';

class _EmptyReaderImage extends ReaderImageProvider {
  _EmptyReaderImage(ValueNotifier<bool> automatic)
    : super(
        'empty',
        'source',
        'comic',
        'chapter',
        1,
        retryLoadErrors: false,
        automaticImageRetry: automatic,
      );
  int attempts = 0;

  @override
  Future<Uint8List> load(chunkEvents, checkStop) async {
    attempts++;
    return Uint8List(0);
  }
}

class _TestImage extends BaseImageProvider<_TestImage> {
  _TestImage({this.emptyCount = 1, this.error});
  final Object? error;
  final int emptyCount;
  int attempts = 0;
  @override
  String get key => 'test-${identityHashCode(hash)}';
  final Object hash = Object();
  @override
  Future<_TestImage> obtainKey(ImageConfiguration configuration) async => this;
  @override
  Future<Uint8List> load(chunkEvents, checkStop) async {
    attempts++;
    if (error case final failure?) throw failure;
    if (attempts <= emptyCount) return Uint8List(0);
    return base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAACklEQVR4nGMAAQAABQABDQottAAAAABJRU5ErkJggg==',
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<Object?> resolveImage(ImageProvider provider) async {
    final result = Completer<Object?>();
    final stream = provider.resolve(ImageConfiguration.empty);
    final listener = ImageStreamListener(
      (image, synchronous) {
        image.dispose();
        if (!result.isCompleted) result.complete();
      },
      onError: (Object error, StackTrace? stack) {
        if (!result.isCompleted) result.complete(error);
      },
    );
    stream.addListener(listener);
    try {
      return await result.future.timeout(const Duration(seconds: 20));
    } finally {
      stream.removeListener(listener);
      await provider.evict();
    }
  }

  testWidgets('transient image failures stop after the 2, 4, 8 second waits', (
    tester,
  ) async {
    final failure = TimeoutException('interrupted');
    final provider = _TestImage(error: failure);
    final result = resolveImage(provider);
    await tester.pump();
    expect(provider.attempts, 1);
    for (final (index, seconds) in [2, 4, 8].indexed) {
      await tester.pump(Duration(milliseconds: seconds * 1000 - 1));
      expect(provider.attempts, index + 1);
      await tester.pump(const Duration(milliseconds: 1));
      expect(provider.attempts, index + 2);
    }
    expect(await result, same(failure));
    await tester.pump(const Duration(minutes: 1));
    expect(provider.attempts, 4);
  });

  for (final status in [403, 404]) {
    testWidgets(
      'HTTP $status does not depend on a localized exception message',
      (tester) async {
        final request = RequestOptions(path: '/image');
        final failure = DioException.badResponse(
          statusCode: status,
          requestOptions: request,
          response: Response(requestOptions: request, statusCode: status),
        );
        final provider = _TestImage(error: failure);
        final result = resolveImage(provider);
        await tester.pump();
        await tester.pump(const Duration(seconds: 15));
        expect(provider.attempts, 1);
        expect(await result, same(failure));
      },
    );
  }

  for (final disabledAtStart in [false, true]) {
    testWidgets(
      'empty reader data stops after one load when disabled at start=$disabledAtStart',
      (tester) async {
        final automatic = ValueNotifier(!disabledAtStart);
        addTearDown(automatic.dispose);
        final provider = _EmptyReaderImage(automatic);
        final result = resolveImage(provider);
        await tester.pump(const Duration(milliseconds: 100));
        expect(provider.attempts, 1);
        automatic.value = false;
        automatic.value = true;
        await tester.pump(const Duration(seconds: 1));
        expect(provider.attempts, 1);
        expect((await result).toString(), 'Empty image data');
      },
    );
  }

  test('empty bytes retry automatically and eventually decode', () async {
    final provider = _TestImage();
    expect(await resolveImage(provider), isNull);
    expect(provider.attempts, 2);
  });

  test('permanently empty bytes stop after three attempts', () async {
    final provider = _TestImage(emptyCount: 99);
    final muted = Log.isMuted;
    Log.isMuted = true;
    addTearDown(() => Log.isMuted = muted);
    final error = await resolveImage(provider);
    expect(error.toString(), contains('Empty image data'));
    expect(provider.attempts, 3);
  });

  test('retry delay completes when cancel signal fires', () async {
    final cancel = Completer<void>();
    var completed = false;

    final wait =
        BaseImageProvider.debugWaitForRetryDelay(
          const Duration(seconds: 30),
          cancel.future,
        ).then((_) {
          completed = true;
        });

    await pumpEventQueue();
    expect(completed, isFalse);

    cancel.complete();
    await wait.timeout(const Duration(seconds: 1));

    expect(completed, isTrue);
  });

  test('retry delay still completes normally without cancel', () async {
    await BaseImageProvider.debugWaitForRetryDelay(
      Duration.zero,
      Completer<void>().future,
    ).timeout(const Duration(seconds: 1));
  });
}

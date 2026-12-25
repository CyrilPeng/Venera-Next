import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera_next/components/image.dart';
import 'package:venera_next/foundation/image_provider/cached_image.dart';

class _Thumbnail extends CachedImageProvider {
  _Thumbnail(String id)
    : super('https://example.test/$id', sourceKey: 'source');
  final pending = Completer<Uint8List>();
  @override
  Future<Uint8List> load(chunkEvents, checkStop) => pending.future;

  void fail() {
    final request = RequestOptions(path: url);
    pending.completeError(
      DioException.badResponse(
        statusCode: 403,
        requestOptions: request,
        response: Response(requestOptions: request, statusCode: 403),
      ),
    );
  }
}

void main() {
  final calls = <Object>[];
  setUp(calls.clear);
  Widget show(_Thumbnail image, {bool enabled = true}) => MaterialApp(
    home: TickerMode(
      enabled: enabled,
      child: AnimatedImage(
        image: image,
        onError: (Object error, StackTrace? stack) => calls.add(error),
      ),
    ),
  );

  for (final action in ['remove', 'replace', 'hide']) {
    testWidgets('late thumbnail failure after list item: $action', (
      tester,
    ) async {
      final original = _Thumbnail(action);
      final next = _Thumbnail('next');
      await tester.pumpWidget(show(original));
      await tester.pumpWidget(switch (action) {
        'remove' => const SizedBox(),
        'replace' => show(next),
        _ => show(original, enabled: false),
      });
      original.fail();
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(calls, isEmpty);
      if (action == 'replace') {
        expect(find.byIcon(Icons.error), findsNothing);
        next.fail();
        await tester.pumpAndSettle();
        expect(calls.single, isA<DioException>());
        expect(find.byIcon(Icons.error), findsOneWidget);
      }
    });
  }

  testWidgets(
    'changing a thumbnail while hidden never reports to a stale tile',
    (tester) async {
      final first = _Thumbnail('hidden-first');
      final second = _Thumbnail('hidden-replacement');
      await tester.pumpWidget(show(first));
      await tester.pumpWidget(show(first, enabled: false));
      await tester.pumpWidget(show(second, enabled: false));
      first.fail();
      second.fail();
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(calls, isEmpty);
    },
  );

  testWidgets('a remaining tile still shows the shared failure once', (
    tester,
  ) async {
    final image = _Thumbnail('shared');
    Widget tiles(int count) => MaterialApp(
      home: Column(
        children: [
          for (var i = 0; i < count; i++)
            AnimatedImage(
              image: image,
              onError: (Object error, StackTrace? stack) => calls.add(error),
            ),
        ],
      ),
    );
    await tester.pumpWidget(tiles(2));
    await tester.pumpWidget(tiles(1));
    image.fail();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(calls.single, isA<DioException>());
    expect(find.byIcon(Icons.error), findsOneWidget);
  });
}

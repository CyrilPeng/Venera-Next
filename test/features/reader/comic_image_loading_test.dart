import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera_next/features/reader/comic_image.dart';
import 'package:venera_next/features/reader/image_retry.dart';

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

  void fail() => reportError(exception: StateError('controlled failure'));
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

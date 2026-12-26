import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera_next/features/reader/auto_reading.dart';
import 'package:venera_next/features/reader/comic_image.dart';
import 'package:venera_next/features/reader/image_retry.dart';
import 'package:venera_next/features/reader/image_retry_policy.dart';
import 'package:venera_next/features/reader/reader_tap_scope.dart';

class _FailedImage extends ImageProvider<_FailedImage> {
  int resolutions = 0;

  @override
  Future<_FailedImage> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture(this);

  @override
  void resolveStreamForKey(
    ImageConfiguration configuration,
    ImageStream stream,
    _FailedImage key,
    ImageErrorListener handleError,
  ) {
    resolutions++;
    stream.setCompleter(
      OneFrameImageStreamCompleter(
        Future<ImageInfo>.error(StateError('image failed')),
      ),
    );
  }
}

class _ControllableStream extends ImageStreamCompleter {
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

class _ControllableImage extends ImageProvider<_ControllableImage> {
  late _ControllableStream stream;
  int resolutions = 0;

  @override
  Future<_ControllableImage> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture(this);

  @override
  void resolveStreamForKey(
    ImageConfiguration configuration,
    ImageStream stream,
    _ControllableImage key,
    ImageErrorListener handleError,
  ) {
    resolutions++;
    stream.setCompleter(this.stream = _ControllableStream());
  }
}

class _GalleryLikePage extends StatefulWidget {
  const _GalleryLikePage({super.key, required this.error});

  final Object error;

  @override
  State<_GalleryLikePage> createState() => _GalleryLikePageState();
}

class _GalleryLikePageState extends State<_GalleryLikePage>
    with ReaderImageRetry<_GalleryLikePage> {
  bool failed = false;
  int attempts = 0;

  void fail() => setState(() => failed = true);

  void resolve() {
    imageResolved();
    setState(() => failed = false);
  }

  void rebuild() => setState(() {});

  @override
  void retryImage() {
    attempts++;
    setState(() => failed = false);
  }

  @override
  Widget build(BuildContext context) {
    if (failed) {
      imageFailed(widget.error);
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(retryMessage(widget.error)),
          if (!retryQueued)
            TextButton(
              onPressed: requestImageRetry,
              child: const Text('Retry'),
            ),
        ],
      );
    }
    return Text(retryProgressMessage ?? 'loaded');
  }
}

void main() {
  testWidgets('image retries without a reader or global gesture state', (
    tester,
  ) async {
    final image = _FailedImage();
    await tester.pumpWidget(MaterialApp(home: ComicImage(image: image)));
    await tester.pumpAndSettle();
    final before = image.resolutions;
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(image.resolutions, greaterThan(before));
    expect(tester.takeException(), isNull);
  });

  testWidgets('retry targets the nearest reader and follows a replaced owner', (
    tester,
  ) async {
    var outer = 0;
    var first = 0;
    var second = 0;
    final ancestorObservations = <int>[];
    final image = _FailedImage();
    Future<void> show(VoidCallback callback) async {
      await tester.pumpWidget(
        MaterialApp(
          home: ReaderTapScope(
            ignoreNextTap: () => outer++,
            child: ReaderTapScope(
              ignoreNextTap: callback,
              child: Listener(
                onPointerDown: (_) => ancestorObservations.add(first + second),
                child: ComicImage(image: image),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    await show(() => first++);
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(first, 1);
    expect(outer, 0);
    expect(ancestorObservations, [1]);
    await show(() => second++);
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(first, 1);
    expect(second, 1);
    expect(outer, 0);
    expect(ancestorObservations, [1, 2]);
    await tester.pumpWidget(const SizedBox());
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    '8 simultaneous failures cap concurrency at 2, keep top bar visible, and distinguish retry states',
    (tester) async {
      final transient = TimeoutException('timed out');
      final firstDelay = readerImageRetryDelay(transient, 0)!;
      final retries = ReaderImageRetries();
      addTearDown(retries.dispose);
      final images = List.generate(8, (_) => _ControllableImage());
      final scroll = ScrollController(initialScrollOffset: 1800);
      addTearDown(scroll.dispose);
      await tester.binding.setSurfaceSize(const Size(400, 600));
      addTearDown(() => tester.binding.setSurfaceSize(null));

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

      // Normal loading does not display retrying text or top bar button.
      expect(find.text('Retrying image.'), findsNothing);
      expect(find.byType(IconButton), findsNothing);

      for (final image in images) {
        image.stream.fail(transient);
      }
      await tester.pump();

      expect(retries.value, 8);
      expect(retries.activeCount, 0);
      expect(find.byTooltip('Retry failed images (8)'), findsOneWidget);
      expect(
        tester.widget<IconButton>(find.byType(IconButton)).onPressed,
        isNotNull,
      );
      expect(
        find.text('Image failed to load. Retrying automatically.'),
        findsNWidgets(8),
      );

      final states = tester
          .stateList<ComicImageState>(find.byType(ComicImage))
          .toList();
      expect(states[6].awaitingRetry, isTrue);
      expect(states[6].autoReadingImageState, AutoReadingImageState.loading);

      // All 8 timers fire together: visible pages 6 and 7 run first, 6 stay queued.
      await tester.pump(firstDelay);
      expect(images.map((i) => i.resolutions), [1, 1, 1, 1, 1, 1, 2, 2]);
      expect(retries.value, 0);
      expect(retries.runningCount, 2);
      expect(retries.queuedCount, 6);
      expect(retries.activeCount, 8);
      expect(find.byTooltip('Retrying images (8)'), findsOneWidget);
      expect(
        tester.widget<IconButton>(find.byType(IconButton)).onPressed,
        isNull,
      );
      expect(find.text('Retrying image.'), findsNWidgets(2));
      expect(find.text('Retry queued.'), findsNWidgets(6));
      expect(
        find.text('Image failed to load. Retrying automatically.'),
        findsNothing,
      );

      final queuedButtons = tester.widgetList<FilledButton>(
        find.byWidgetPredicate((widget) => widget is FilledButton),
      );
      expect(queuedButtons, hasLength(6));
      expect(queuedButtons.every((button) => button.onPressed == null), isTrue);
      expect(states[0].retryQueued, isTrue);
      expect(states[0].autoReadingImageState, AutoReadingImageState.loading);
      expect(states[6].retrying, isTrue);

      // Duplicate retry requests on queued/running pages or top bar are ignored.
      states[0].requestImageRetry();
      states[6].requestImageRetry();
      retries.retryAll();
      await tester.pump();
      expect(images.map((i) => i.resolutions), [1, 1, 1, 1, 1, 1, 2, 2]);

      // Completing running pages drains queued pages while keeping <= 2 active.
      images[6].stream.complete();
      await tester.pump();
      expect(images.map((i) => i.resolutions), [2, 1, 1, 1, 1, 1, 2, 2]);
      expect(retries.runningCount, 2);
      expect(retries.queuedCount, 5);
      expect(find.byTooltip('Retrying images (7)'), findsOneWidget);

      images[7].stream.complete();
      await tester.pump();
      expect(images.map((i) => i.resolutions), [2, 2, 1, 1, 1, 1, 2, 2]);
      expect(retries.runningCount, 2);
      expect(retries.queuedCount, 4);
      expect(find.byTooltip('Retrying images (6)'), findsOneWidget);

      for (final index in [0, 1, 2, 3, 4, 5]) {
        images[index].stream.complete();
        await tester.pump();
        expect(retries.runningCount, lessThanOrEqualTo(2));
      }

      expect(images.map((i) => i.resolutions), List.filled(8, 2));
      expect(retries.value, 0);
      expect(retries.activeCount, 0);
      expect(find.byType(IconButton), findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'disabling automatic retries returns timed and queued pages to manual retry only',
    (tester) async {
      final automatic = ValueNotifier(true);
      addTearDown(automatic.dispose);
      final retries = ReaderImageRetries(automatic: automatic);
      addTearDown(retries.dispose);
      final images = List.generate(5, (_) => _ControllableImage());
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ReaderImageRetryScope(
              retries: retries,
              child: Row(
                children: [
                  for (final image in images)
                    Expanded(child: ComicImage(image: image)),
                  ReaderRetryImagesButton(retries: retries),
                ],
              ),
            ),
          ),
        ),
      );
      final pages = tester
          .stateList<ComicImageState>(find.byType(ComicImage))
          .toList();
      final failure = TimeoutException('offline');
      for (final image in images.take(3)) {
        image.stream.fail(failure);
      }
      await tester.pump(const Duration(seconds: 2));
      images[3].stream.fail(failure);
      pages[3].requestImageRetry();
      images[4].stream.fail(failure);
      await tester.pump();
      expect(retries.runningCount, 2);
      expect(retries.queuedCount, 2);
      expect(pages[4].awaitingRetry, isTrue);

      automatic.value = false;
      await tester.pump();
      expect(pages[2].autoReadingImageState, AutoReadingImageState.failed);
      expect(pages[4].autoReadingImageState, AutoReadingImageState.failed);
      expect(retries.queuedCount, 1);
      expect(pages[3].retryQueued, isTrue);
      expect(find.byTooltip('Retry failed images (2)'), findsOneWidget);
      images[0].stream.complete();
      images[1].stream.complete();
      await tester.pump();
      images[3].stream.fail(failure);
      await tester.pump(const Duration(seconds: 10));
      expect(images.map((image) => image.resolutions), [2, 2, 1, 2, 1]);
      expect(pages[3].retryPending, isFalse);

      await tester.tap(find.text('Retry').first);
      await tester.pump();
      expect(images[2].resolutions, 2);
      images[2].stream.complete();
      await tester.pump();
      await tester.tap(find.byTooltip('Retry failed images (2)'));
      await tester.pump();
      expect(images.map((image) => image.resolutions), [2, 2, 2, 3, 2]);
      images[3].stream.fail(failure);
      images[4].stream.fail(failure);
      automatic.value = true;
      await tester.pump(const Duration(seconds: 10));
      expect(images.map((image) => image.resolutions), [2, 2, 2, 3, 2]);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'queuing does not consume an attempt and repeat retryAll keeps backoff of active tasks',
    (tester) async {
      final transient = TimeoutException('timed out');
      final firstDelay = readerImageRetryDelay(transient, 0)!;
      final secondDelay = readerImageRetryDelay(transient, 1)!;
      expect(secondDelay, greaterThan(firstDelay));

      final retries = ReaderImageRetries();
      addTearDown(retries.dispose);
      final images = List.generate(4, (_) => _ControllableImage());

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ReaderImageRetryScope(
              retries: retries,
              child: Column(
                children: [
                  ReaderRetryImagesButton(retries: retries),
                  Expanded(
                    child: Row(
                      children: [
                        for (final image in images)
                          Expanded(child: ComicImage(image: image)),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );

      for (var i = 0; i < 3; i++) {
        images[i].stream.fail(transient);
      }
      await tester.pump();
      await tester.pump(firstDelay);

      // Pages 0 and 1 are running (attempt 1); page 2 is queued (not yet executed).
      expect(images.map((i) => i.resolutions), [2, 2, 1, 1]);
      expect(retries.value, 0);
      expect(retries.runningCount, 2);
      expect(retries.queuedCount, 1);

      // Page 3 fails while others are queued/running; top bar becomes actionable for it.
      images[3].stream.fail(transient);
      await tester.pump();
      expect(retries.value, 1);
      expect(retries.activeCount, 3);
      expect(find.byTooltip('Retry failed images (1)'), findsOneWidget);

      await tester.tap(find.byTooltip('Retry failed images (1)'));
      retries.retryAll();
      await tester.pump();
      expect(images.map((i) => i.resolutions), [2, 2, 1, 1]);
      expect(retries.value, 0);
      expect(retries.runningCount, 2);
      expect(retries.queuedCount, 2);
      expect(find.byTooltip('Retrying images (4)'), findsOneWidget);

      // Failing page 0 frees a slot for page 2 (which executes its first auto retry).
      images[0].stream.fail(transient);
      await tester.pump();
      expect(images.map((i) => i.resolutions), [2, 2, 2, 1]);

      // Failing page 2 frees a slot for page 3.
      images[2].stream.fail(transient);
      await tester.pump();
      expect(images.map((i) => i.resolutions), [2, 2, 2, 2]);

      images[1].stream.complete();
      images[3].stream.complete();
      await tester.pump();
      expect(retries.value, 2);
      expect(retries.activeCount, 0);

      // Neither running page 0 nor previously queued page 2 had its backoff reset,
      // and queuing did not advance page 2 past secondDelay.
      await tester.pump(secondDelay - const Duration(milliseconds: 1));
      expect(images[0].resolutions, 2);
      expect(images[2].resolutions, 2);
      await tester.pump(const Duration(milliseconds: 1));
      expect(images[0].resolutions, 3);
      expect(images[2].resolutions, 3);
      expect(retries.value, 0);
      expect(retries.runningCount, 2);

      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'provider replacement, disposal, and owner replacement release queue slots',
    (tester) async {
      final retriesA = ReaderImageRetries();
      final retriesB = ReaderImageRetries();
      addTearDown(retriesA.dispose);
      addTearDown(retriesB.dispose);

      final images = List.generate(4, (_) => _ControllableImage());
      final replacement = _ControllableImage();

      Widget buildTree({
        required ReaderImageRetries firstOwner,
        required _ControllableImage secondImage,
        required bool includeThird,
      }) => MaterialApp(
        home: Row(
          children: [
            Expanded(
              flex: 1,
              child: ReaderImageRetryScope(
                retries: firstOwner,
                child: ComicImage(image: images[0]),
              ),
            ),
            Expanded(
              flex: 3,
              child: ReaderImageRetryScope(
                retries: retriesA,
                child: Row(
                  children: [
                    Expanded(
                      key: const ValueKey('second'),
                      child: ComicImage(image: secondImage),
                    ),
                    if (includeThird)
                      Expanded(
                        key: const ValueKey('third'),
                        child: ComicImage(image: images[2]),
                      ),
                    Expanded(
                      key: const ValueKey('fourth'),
                      child: ComicImage(image: images[3]),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      );

      await tester.pumpWidget(
        buildTree(
          firstOwner: retriesA,
          secondImage: images[1],
          includeThird: true,
        ),
      );
      for (final image in images) {
        image.stream.fail();
      }
      await tester.pump();
      retriesA.retryAll();
      await tester.pump();
      expect(images.map((i) => i.resolutions), [2, 2, 1, 1]);
      expect(retriesA.runningCount, 2);
      expect(retriesA.queuedCount, 2);

      // Moving running image 0 to retriesB frees its slot in retriesA for image 2.
      await tester.pumpWidget(
        buildTree(
          firstOwner: retriesB,
          secondImage: images[1],
          includeThird: true,
        ),
      );
      await tester.pump();
      expect(images.map((i) => i.resolutions), [2, 2, 2, 1]);
      expect(retriesA.runningCount, 2);
      expect(retriesA.queuedCount, 1);
      expect(retriesB.runningCount, 1);
      expect(retriesB.activeCount, 1);

      // Completing image 0 releases its slot in retriesB.
      images[0].stream.complete();
      await tester.pump();
      expect(retriesB.runningCount, 0);
      expect(retriesB.activeCount, 0);

      // Replacing image 1's provider frees its slot in retriesA for image 3.
      await tester.pumpWidget(
        buildTree(
          firstOwner: retriesB,
          secondImage: replacement,
          includeThird: true,
        ),
      );
      await tester.pump();
      expect(images[3].resolutions, 2);
      expect(replacement.resolutions, 1);
      expect(retriesA.runningCount, 2);
      expect(retriesA.queuedCount, 0);

      // Disposing running image 2 updates retriesA counts cleanly.
      await tester.pumpWidget(
        buildTree(
          firstOwner: retriesB,
          secondImage: replacement,
          includeThird: false,
        ),
      );
      await tester.pump();
      expect(retriesA.runningCount, 1);
      expect(retriesA.activeCount, 1);

      await tester.pumpWidget(const SizedBox());
      await tester.pump();
      expect(retriesA.value, 0);
      expect(retriesA.activeCount, 0);
      expect(retriesB.value, 0);
      expect(retriesB.activeCount, 0);
    },
  );

  testWidgets(
    'gallery error rebuilds keep queued state stable and release slots on resolve',
    (tester) async {
      final transient = TimeoutException('timed out');
      final firstDelay = readerImageRetryDelay(transient, 0)!;
      final retries = ReaderImageRetries();
      addTearDown(retries.dispose);
      final keys = List.generate(3, (_) => GlobalKey<_GalleryLikePageState>());

      await tester.pumpWidget(
        MaterialApp(
          home: ReaderImageRetryScope(
            retries: retries,
            child: Row(
              children: [
                for (final key in keys)
                  Expanded(
                    child: _GalleryLikePage(key: key, error: transient),
                  ),
              ],
            ),
          ),
        ),
      );

      for (final key in keys) {
        key.currentState!.fail();
      }
      await tester.pump();
      keys[0].currentState!.rebuild();
      await tester.pump();
      expect(retries.value, 3);
      expect(
        find.text('Image failed to load. Retrying automatically.'),
        findsNWidgets(3),
      );

      await tester.pump(firstDelay);
      expect(keys[0].currentState!.attempts, 1);
      expect(keys[1].currentState!.attempts, 1);
      expect(keys[2].currentState!.attempts, 0);
      expect(keys[2].currentState!.retryQueued, isTrue);
      expect(find.text('Retrying image.'), findsNWidgets(2));
      expect(find.text('Retry queued.'), findsOneWidget);
      expect(find.text('Retry'), findsNothing);

      // Rebuilding the failed gallery page while queued must not duplicate or reset state.
      keys[2].currentState!.rebuild();
      await tester.pump();
      expect(keys[2].currentState!.retryQueued, isTrue);
      expect(keys[2].currentState!.attempts, 0);
      expect(retries.queuedCount, 1);
      expect(retries.runningCount, 2);

      keys[0].currentState!.resolve();
      await tester.pump();
      expect(keys[2].currentState!.attempts, 1);
      expect(keys[2].currentState!.retrying, isTrue);

      keys[1].currentState!.resolve();
      keys[2].currentState!.resolve();
      await tester.pump();
      expect(retries.value, 0);
      expect(retries.activeCount, 0);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'non-retryable failure still reports failed for auto-reading while manual retry stays clickable',
    (tester) async {
      final image = _ControllableImage();
      await tester.pumpWidget(MaterialApp(home: ComicImage(image: image)));
      final state = tester.state<ComicImageState>(find.byType(ComicImage));
      expect(state.autoReadingImageState, AutoReadingImageState.loading);

      image.stream.fail(StateError('permanent'));
      await tester.pump();
      expect(state.autoReadingImageState, AutoReadingImageState.failed);
      expect(find.text('Retry'), findsOneWidget);

      await tester.tap(find.text('Retry'));
      await tester.pump();
      expect(image.resolutions, 2);
      expect(find.text('Retrying image.'), findsOneWidget);
      expect(state.autoReadingImageState, AutoReadingImageState.loading);

      image.stream.complete();
      await tester.pump();
      expect(state.autoReadingImageState, AutoReadingImageState.ready);
      await tester.pumpWidget(const SizedBox());
    },
  );
}

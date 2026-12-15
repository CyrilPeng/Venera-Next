import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:venera_next/features/reader/comic_image.dart';
import 'package:venera_next/features/reader/continuous_data.dart';
import 'package:venera_next/features/reader/continuous_view.dart';
import 'package:venera_next/features/reader/display_image_provider.dart';
import 'package:venera_next/features/reader/image_position.dart';
import 'package:venera_next/foundation/image_work.dart';
import 'package:venera_next/features/reader/reader_controller.dart';
import 'package:venera_next/features/reader/reader_viewport.dart';
import 'package:venera_next/network/request_scope.dart';

void main() {
  final binding = _FrameGateBinding();

  for (final compact in [false, true]) {
    testWidgets(
      'hidden chapter hints preserve prefetch anchors and chapter navigation; compact=$compact',
      (tester) async {
        final fixture = _Fixture(
          chapter: 2,
          showChapterDividers: false,
          size: compact ? const Size(375, 667) : const Size(800, 600),
          textScale: compact ? 2 : 1,
        );
        tester.view.physicalSize = fixture.size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final previous = Completer<List<String>>();
        fixture.load = (_, _) => previous.future;
        try {
          await fixture.mount(tester);
          expect(find.text('Continue to Title 2'), findsNothing);
          expect(fixture.loads, [1]);
          Finder firstImage() => find.byWidgetPredicate(
            (widget) =>
                widget is ComicImage &&
                widget.image is ReaderDisplayImageProvider &&
                (widget.image as ReaderDisplayImageProvider).image.eid ==
                    'id-2' &&
                (widget.image as ReaderDisplayImageProvider).image.page == 1,
          );
          final before = tester.getRect(firstImage());
          previous.complete(List.filled(3, fixture.imageKey));
          await fixture.waitForImages(tester);
          expect(tester.getRect(firstImage()).top, closeTo(before.top, .01));
          expect(fixture.navigation.state.chapter, 2);
          expect(fixture.navigation.toChapter(1), isTrue);
          await fixture.waitForImages(tester);
          expect(fixture.state.currentChapter, 1);
          expect(fixture.state.currentPage, 1);
          expect(find.text('Continue to Title 1'), findsNothing);
          fixture.showChapterDividers = true;
          await tester.pumpWidget(fixture.build());
          await fixture.waitForImages(tester);
          expect(find.text('Continue to Title 1'), findsOneWidget);
          expect(fixture.navigation.state.chapter, 1);
          expect(fixture.state.currentPage, 1);
          expect(tester.takeException(), isNull);
        } finally {
          if (!previous.isCompleted) previous.complete([fixture.imageKey]);
          await fixture.dispose(tester);
        }
      },
    );

    testWidgets(
      'chapter title exists before previous prefetch and does not shift the first image: compact=$compact',
      (tester) async {
        final fixture = _Fixture(
          chapter: 2,
          size: compact ? const Size(375, 667) : const Size(800, 600),
          textScale: compact ? 2.0 : 1.0,
        );
        tester.view.physicalSize = fixture.size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final previous = Completer<List<String>>();
        fixture.load = (_, _) => previous.future;
        try {
          await tester.pumpWidget(fixture.build());
          expect(find.text('Continue to Title 2'), findsOneWidget);
          await fixture.waitForImages(tester);
          expect(fixture.loads, [1]);
          expect(find.text('Continue to Title 2'), findsOneWidget);
          Finder firstImage() => find.byWidgetPredicate((widget) {
            if (widget is! ComicImage ||
                widget.image is! ReaderDisplayImageProvider) {
              return false;
            }
            final image = (widget.image as ReaderDisplayImageProvider).image;
            return image.eid == 'id-2' && image.page == 1;
          });
          final before = tester.getRect(firstImage());
          previous.complete(List.filled(3, fixture.imageKey));
          await fixture.waitForImages(tester);
          expect(find.text('Continue to Title 2'), findsOneWidget);
          expect(tester.getRect(firstImage()).top, closeTo(before.top, 0.01));
          expect(fixture.navigation.state.chapter, 2);
          expect(tester.takeException(), isNull);
        } finally {
          if (!previous.isCompleted) previous.complete([fixture.imageKey]);
          await fixture.dispose(tester);
        }
      },
    );
  }

  testWidgets(
    'waterfall image and margin hits preserve the displayed chapter and duplicate source index',
    (tester) async {
      final fixture = _Fixture(shortPages: true, sideMargin: 20);
      try {
        await fixture.mount(tester);
        for (var i = 0; i < 20 && !fixture.loads.contains(2); i++) {
          fixture.state.onPositionChanged();
          await tester.pump();
        }
        await fixture.waitForImages(tester);
        final state = fixture.state;
        expect(fixture.navigation.toChapter(1), isTrue);
        await fixture.waitForImages(tester);
        // Keep chapter 1 selected while the next chapter is also visible.
        state.itemScrollController.jumpTo(index: 3, alignment: 0.4);
        await fixture.waitForImages(tester);
        expect(state.currentChapter, 1);
        final updates = fixture.updates;
        for (var i = 0; i < 5; i++) {
          state.onPositionChanged();
        }
        expect(fixture.updates, updates);
        final visible = state.imageStates
            .whereType<ComicImageState>()
            .where((image) => image.visibleInReader)
            .toList();
        ComicImageState at(String chapter, int page) =>
            visible.singleWhere((state) {
              final image =
                  (state.widget.image as ReaderDisplayImageProvider).image;
              return image.eid == chapter && image.page == page;
            });
        final next = at('id-2', 1);
        final nextPoint = tester.getCenter(find.byWidget(next.widget));
        final nextRead = state.getImageReadByOffset(nextPoint)!;
        expect(nextRead.address.chapterId, 'id-2');
        expect(nextRead.imageNumber, 1);
        await tester.runAsync(() => state.getImageByOffset(nextPoint));
        expect(fixture.reads.single.chapterId, 'id-2');
        expect(fixture.reads.single.imageKey, fixture.imageKey);
        expect(state.getImageIndexByOffset(nextPoint), isNull);
        final current = at('id-1', 3);
        final point = tester.getCenter(find.byWidget(current.widget));
        expect(state.getImageIndexByOffset(point), 2);
        final currentRead = state.getImageReadByOffset(point)!;
        expect(currentRead.address.chapterId, 'id-1');
        expect(currentRead.imageNumber, 3);
        await tester.runAsync(() => state.getImageByOffset(point));
        expect(fixture.reads.last.chapterId, 'id-1');
        final reader = tester.getRect(find.byType(ReaderContinuousView));
        for (final (image, chapter, index) in [
          (current, 'id-1', 2),
          (next, 'id-2', null),
        ]) {
          final imageBounds = tester.getRect(find.byWidget(image.widget));
          for (final x in [reader.left + 4, reader.right - 4]) {
            final marginPoint = Offset(x, imageBounds.center.dy);
            expect(reader.contains(marginPoint), isTrue);
            expect(imageBounds.contains(marginPoint), isFalse);
            expect(state.getImageIndexByOffset(marginPoint), index);
            final selected = state.getImageReadByOffset(marginPoint)!;
            expect(selected.address.chapterId, chapter);
            expect(selected.imageNumber, index == null ? 1 : index + 1);
            await tester.runAsync(() => state.getImageByOffset(marginPoint));
            expect(fixture.reads.last.chapterId, chapter);
            expect(fixture.reads.last.imageKey, fixture.imageKey);
          }
        }
        final divider = tester.getCenter(find.text('Continue to Title 2'));
        expect(await state.getImageByOffset(divider), isNull);
        expect(state.getImageReadByOffset(divider), isNull);
        expect(state.getImageIndexByOffset(divider), isNull);
        final outside = Offset(reader.left - 4, point.dy);
        expect(await state.getImageByOffset(outside), isNull);
        expect(state.getImageReadByOffset(outside), isNull);
        expect(state.getImageIndexByOffset(outside), isNull);
        await tester.pumpWidget(const SizedBox());
        expect(await state.getImageByOffset(point), isNull);
        expect(state.getImageReadByOffset(point), isNull);
        expect(state.getImageIndexByOffset(point), isNull);
        expect(fixture.reads, hasLength(6));
      } finally {
        await fixture.dispose(tester);
      }
    },
  );

  testWidgets('owner replacement releases the old navigation frame hold', (
    tester,
  ) async {
    final fixture = _Fixture();
    try {
      await fixture.mount(tester);
      // Complete real navigation without running its next frame callback.
      await tester.runAsync(() async {
        expect(fixture.state.toChapter(2), isTrue);
        await pumpEventQueue();
      });
      expect(fixture.navigation.state.chapter, 2);
      final retained = fixture.state;
      fixture.replaceOwner();
      await tester.pumpWidget(fixture.build());
      await fixture.waitForImages(tester);
      expect(fixture.state, same(retained));
      expect(fixture.state.autoReadingReady, isTrue);
      expect(tester.takeException(), isNull);
    } finally {
      await fixture.dispose(tester);
    }
  });

  testWidgets(
    'comic replacement within the same work retires the old chapter load',
    (tester) async {
      final fixture = _Fixture();
      final pending = Completer<List<String>>();
      RequestScope? originalScope;
      try {
        await fixture.mount(tester);
        fixture.load = (_, scope) {
          originalScope = scope;
          return pending.future;
        };
        final retained = fixture.state;
        expect(retained.toChapter(2), isTrue);
        await tester.idle();
        expect(originalScope, isNotNull);
        fixture.comicId = 'replacement-book';
        await tester.pumpWidget(fixture.build());
        expect(fixture.state, same(retained));
        expect(originalScope!.isCancelled, isTrue);
        pending.complete([fixture.imageKey]);
        await fixture.waitForImages(tester);
        expect(fixture.navigation.state.chapter, 1);
        expect(fixture.loading[0], [true, false]);
        expect(tester.takeException(), isNull);
      } finally {
        if (!pending.isCompleted) pending.complete([fixture.imageKey]);
        await fixture.dispose(tester);
      }
    },
  );

  testWidgets('old prepend frame cannot move the replacement owner', (
    tester,
  ) async {
    final fixture = _Fixture(chapter: 2);
    final before = Completer<List<String>>();
    fixture.load = (chapter, scope) => before.future;
    try {
      await fixture.mount(tester);
      expect(fixture.loads, [1]);
      final oldFrames = await binding.capture(() async {
        before.complete(List.filled(5, fixture.imageKey));
        await tester.idle();
      });
      expect(oldFrames, isNotEmpty);
      fixture.replaceOwner();
      fixture.load = (_, _) async => [fixture.imageKey];
      // Keep new source work held so only the retired callback can move it.
      final release = fixture.imageWork.holdForExit();
      await tester.pumpWidget(fixture.build());
      final previousOffset = fixture.state.scrollController.offset;
      final previousPage = fixture.navigation.state.page;
      await binding.replay(tester, oldFrames);
      expect(fixture.state.scrollController.offset, previousOffset);
      expect(fixture.navigation.state.page, previousPage);
      expect(fixture.navigation.state.chapter, 2);
      release();
      expect(tester.takeException(), isNull);
    } finally {
      if (!before.isCompleted) before.complete([fixture.imageKey]);
      await fixture.dispose(tester);
    }
  });

  testWidgets('old prepend completion cannot release a new prepend hold', (
    tester,
  ) async {
    final fixture = _Fixture(chapter: 2);
    final oldBefore = Completer<List<String>>();
    final newBefore = Completer<List<String>>();
    fixture.load = (_, _) => oldBefore.future;
    try {
      await fixture.mount(tester);
      final oldFrames = await binding.capture(() async {
        oldBefore.complete([fixture.imageKey]);
        await tester.idle();
      });
      // The first callback restores the anchor; retain its completion callback
      // across the owner change, where both controllers have revision zero.
      final oldCompletions = await binding.capture(
        () => binding.replay(tester, oldFrames),
      );
      expect(oldCompletions, isNotEmpty);
      fixture.replaceOwner();
      fixture.load = (_, _) => newBefore.future;
      await tester.pumpWidget(fixture.build());
      // Prepending is driven by the visible image, not offscreen list entries.
      fixture.state.itemScrollController.jumpTo(index: 1);
      await tester.pump();
      await tester.idle();
      fixture.state.onPositionChanged();
      await tester.idle();
      expect(fixture.loads, [1, 1]);
      final newFrames = await binding.capture(() async {
        newBefore.complete([fixture.imageKey]);
        await tester.idle();
      });
      expect(newFrames, isNotEmpty);
      await fixture.waitForImages(tester, expectReady: false);
      expect(fixture.state.autoReadingReady, isFalse);
      await binding.replay(tester, oldCompletions);
      expect(fixture.state.autoReadingReady, isFalse);
      await binding.replay(tester, newFrames);
      await fixture.waitForImages(tester);
      expect(fixture.state.autoReadingReady, isTrue);
      expect(tester.takeException(), isNull);
    } finally {
      if (!oldBefore.isCompleted) oldBefore.complete([fixture.imageKey]);
      if (!newBefore.isCompleted) newBefore.complete([fixture.imageKey]);
      await fixture.dispose(tester);
    }
  });

  testWidgets('pending navigation releases only its original owner loading', (
    tester,
  ) async {
    final fixture = _Fixture();
    final oldLoad = Completer<List<String>>();
    final newLoad = Completer<List<String>>();
    try {
      await fixture.mount(tester);
      fixture.load = (_, _) => oldLoad.future;
      fixture.state.toChapter(2);
      await tester.idle();
      expect(fixture.loading[0], [true]);
      fixture.replaceOwner();
      fixture.load = (_, _) => newLoad.future;
      await tester.pumpWidget(fixture.build());
      expect(fixture.loading[0], [true, false]);
      expect(fixture.loading[1], isNull);
      fixture.state.toChapter(2);
      await tester.idle();
      expect(fixture.loading[1], [true]);

      oldLoad.complete([fixture.imageKey]);
      await tester.idle();
      expect(fixture.loading[0], [true, false]);
      expect(fixture.loading[1], [true]);
      expect(fixture.navigation.state.chapter, 1);
      newLoad.complete([fixture.imageKey]);
      await fixture.waitForImages(tester);
      expect(fixture.navigation.state.chapter, 2);
      expect(fixture.loading[1], [true, false]);
      expect(tester.takeException(), isNull);
    } finally {
      if (!oldLoad.isCompleted) oldLoad.complete([fixture.imageKey]);
      if (!newLoad.isCompleted) newLoad.complete([fixture.imageKey]);
      await fixture.dispose(tester);
    }
  });

  testWidgets('unmount does not publish readiness over replacement content', (
    tester,
  ) async {
    final fixture = _Fixture();
    final load = Completer<List<String>>();
    try {
      await fixture.mount(tester);
      fixture.load = (_, _) => load.future;
      fixture.state.toChapter(2);
      await tester.idle();
      expect(fixture.loading[0], [true]);
      // ReaderImages starts the main load before its build removes this view.
      // Disposal must retire the old signal without a false/ready notification.
      await tester.pumpWidget(const CircularProgressIndicator());
      load.complete([fixture.imageKey]);
      await tester.idle();
      expect(fixture.loading[0], [true]);
      expect(tester.takeException(), isNull);
    } finally {
      if (!load.isCompleted) load.complete([fixture.imageKey]);
      await fixture.dispose(tester);
    }
  });
}

/// Hold actual callbacks registered by the real scrolling widget. Capturing a
/// narrow completion window lets old and new controller callbacks interleave
/// without exposing private production state or replacing image work.
class _FrameGateBinding extends AutomatedTestWidgetsFlutterBinding {
  List<FrameCallback>? _captured;

  @override
  void addPostFrameCallback(
    FrameCallback callback, {
    String debugLabel = 'callback',
  }) {
    final captured = _captured;
    if (captured == null || debugLabel != 'callback') {
      super.addPostFrameCallback(callback, debugLabel: debugLabel);
    } else {
      captured.add(callback);
    }
  }

  Future<List<FrameCallback>> capture(Future<void> Function() action) async {
    assert(_captured == null);
    final callbacks = _captured = <FrameCallback>[];
    try {
      await action();
    } finally {
      _captured = null;
    }
    return callbacks;
  }

  Future<void> replay(
    WidgetTester tester,
    List<FrameCallback> callbacks,
  ) async {
    for (final callback in callbacks) {
      super.addPostFrameCallback(callback);
    }
    // Registering a post-frame callback does not request a frame by itself.
    scheduleFrame();
    await tester.pump();
  }
}

class _Fixture {
  _Fixture({
    int chapter = 1,
    this.shortPages = false,
    this.sideMargin = 0,
    this.size = const Size(800, 600),
    this.textScale = 1.0,
    this.showChapterDividers = true,
  }) {
    navigation =
        ReaderController(
            pageCount: () => 3,
            chapterCount: () => 2,
            animationEnabled: () => false,
            viewport: () => viewport.current,
            onChanged: () {},
            onPageChanged: () {},
            onError: (error, _) => fail('$error'),
          )
          ..restoreChapter(chapter)
          ..replaceChapterImages(List.filled(3, imageKey));
  }

  final directory = Directory.systemTemp.createTempSync('continuous-owner-');
  final bool shortPages;
  final double sideMargin;
  final Size size;
  final double textScale;
  bool showChapterDividers;
  var comicId = 'book';
  final reads = <ReaderImageAddress>[];
  late final File file = File('${directory.path}/page.png')
    ..writeAsBytesSync(
      img.encodePng(img.Image(width: 40, height: shortPages ? 4 : 80)),
    );
  late final imageKey = 'file://${file.path}';
  final viewport = ReaderViewportBinding();
  final owners = [ImageWork()];
  ImageWork get imageWork => owners.last;
  late final ReaderController navigation;
  final loads = <int>[];
  var updates = 0;
  final loading = <int, List<bool>>{};
  Future<List<String>> Function(int, RequestScope)? load;
  ContinuousModeState get state => viewport.current! as ContinuousModeState;

  void replaceOwner() => owners.add(ImageWork());

  void Function(bool) _loadingCallback() {
    final owner = owners.length - 1;
    return (value) => loading.putIfAbsent(owner, () => []).add(value);
  }

  Widget build() => MaterialApp(
    theme: ThemeData(
      brightness: textScale > 1 ? Brightness.dark : Brightness.light,
    ),
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context).copyWith(
        textScaler: TextScaler.linear(textScale),
        disableAnimations: true,
      ),
      child: child!,
    ),
    home: Material(
      child: ReaderContinuousView(
        imageWork: imageWork,
        data: ReaderContinuousData(
          vertical: true,
          reverse: false,
          crossChapter: true,
          firstChapter: true,
          lastChapter: false,
          maxChapter: 2,
          preloadCount: 0,
          splitWideImages: false,
          invertSplit: false,
          scrollSpeed: 1,
          limitImageWidth: false,
          sideMargin: sideMargin,
          doubleTapCollect: false,
          centerLongPressZoom: true,
          sourceKey: null,
          comicId: comicId,
          showChapterDividers: showChapterDividers,
        ),
        navigation: navigation,
        loadChapter: (chapter, scope) {
          loads.add(chapter);
          return load?.call(chapter, scope) ?? Future.value([imageKey]);
        },
        chapterId: (chapter) => 'id-$chapter',
        chapterTitle: (chapter) => 'Title $chapter',
        onViewportChanged: viewport.update,
        onUpdate: () => updates++,
        onFloatingButton: (_) {},
        onCollectImage: () {},
        onActiveChapterChanged: () {},
        onContentLoading: _loadingCallback(),
        onPreviousError: (error, _) => fail('$error'),
        onNavigationError: (_, error, _) => fail('$error'),
        readerSize: () => size,
        readImage: (image) {
          reads.add(image);
          return file.readAsBytes();
        },
      ),
    ),
  );

  Future<void> mount(WidgetTester tester) async {
    await tester.pumpWidget(build());
    await waitForImages(tester);
  }

  Future<void> waitForImages(
    WidgetTester tester, {
    bool expectReady = true,
  }) async {
    for (var i = 0; i < 100; i++) {
      await tester.pump(const Duration(milliseconds: 20));
      await tester.runAsync(() => pumpEventQueue());
      final images = state.imageStates.whereType<ComicImageState>().where(
        (image) => image.visibleInReader,
      );
      if (i >= 4 &&
          images.isNotEmpty &&
          images.every((image) => image.readyForAutoReading) &&
          (!expectReady || state.autoReadingReady)) {
        await tester.pump();
        return;
      }
    }
    fail(
      'Visible native images did not become ready: '
      'chapter=${state.currentChapter}, page=${state.currentPage}, '
      'auto=${state.autoReadingImages.state}, '
      'zoom=${state.isZoomedIn}, fingers=${state.fingers}, scrolling=${state.scrollController.position.isScrollingNotifier.value}, '
      'images=${state.imageStates.whereType<ComicImageState>().map((image) => '${image.visibleInReader}:${image.autoReadingImageState}').join(',')}',
    );
  }

  Future<void> dispose(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    var closed = false;
    final closing = Future.wait(owners.map((owner) => owner.dispose()));
    unawaited(closing.then((_) => closed = true));
    while (!closed) {
      await tester.pump();
      await tester.runAsync(() => pumpEventQueue());
    }
    await closing;
    navigation.dispose();
    directory.deleteSync(recursive: true);
  }
}

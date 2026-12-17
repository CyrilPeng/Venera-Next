import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:venera_next/features/comic_source/comic_source_api.dart'
    show ComicChapters, ComicSourceManager, configureComicSourceRegistry;
import 'package:venera_next/features/local_comics/local.dart';
import 'package:venera_next/features/reader/comic_image.dart';
import 'package:venera_next/features/reader/auto_reading.dart';
import 'package:venera_next/features/reader/continuous_view.dart';
import 'package:venera_next/features/reader/images_host.dart';
import 'package:venera_next/features/reader/reader_page.dart';
import 'package:venera_next/foundation/appdata.dart';
import 'package:venera_next/foundation/res.dart';

import 'support/reader_integration_fixture.dart';

Future<void> writeLongImages(
  WidgetTester tester,
  ReaderIntegrationFixture fixture,
) async {
  await tester.runAsync(() async {
    final png = img.encodePng(img.Image(width: 100, height: 600));
    for (var page = 1; page <= fixture.imageCount; page++) {
      File('${LocalManager().path}/book/one/$page.png').writeAsBytesSync(png);
    }
  });
}

void configurePaging(ReaderMode mode, {bool animated = false}) {
  appdata.settings['readerMode'] = mode.key;
  appdata.settings['enableTapToTurnPages'] = true;
  appdata.settings['enableDoubleTapToZoom'] = false;
  appdata.settings['enablePageAnimation'] = animated;
}

void main() {
  setUpReaderIntegration();

  for (final mode in [
    ReaderMode.continuousTopToBottom,
    ReaderMode.waterfallTopToBottom,
  ]) {
    testWidgets('desktop keys scroll a long image once in ${mode.key}', (
      tester,
    ) async {
      final fixture = await ReaderIntegrationFixture.create(tester);
      try {
        await writeLongImages(tester, fixture);
        configurePaging(mode);
        appdata.settings['enableTapToTurnPages'] = false;
        await fixture.mount(tester, pushed: true, withWindow: false);
        final reader = fixture.readerKey.currentState!;
        final flow = reader.imageViewController! as ContinuousModeState;
        final scroll = flow.scrollController;
        final start = scroll.offset;
        final screen = scroll.position.viewportDimension;
        await tester.sendKeyDownEvent(LogicalKeyboardKey.space);
        await tester.sendKeyRepeatEvent(LogicalKeyboardKey.space);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.space);
        await tester.pumpAndSettle();
        expect(scroll.offset - start, closeTo(screen * 0.85, 1));
        expect(reader.page, 1);
        await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.space);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
        await tester.pumpAndSettle();
        expect(scroll.offset, closeTo(start, 1));
        await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
        await tester.pumpAndSettle();
        expect(scroll.offset - start, closeTo(screen * 0.85, 1));
        await tester.sendKeyEvent(LogicalKeyboardKey.pageUp);
        await tester.pumpAndSettle();
        expect(scroll.offset, closeTo(start, 1));
      } finally {
        await fixture.dispose(tester);
      }
    });

    for (final animated in [false, true]) {
      testWidgets(
        'edge taps read a long image before advancing in ${mode.key}; animated=$animated',
        (tester) async {
          await tester.binding.setSurfaceSize(
            animated ? const Size(900, 500) : const Size(400, 800),
          );
          addTearDown(() => tester.binding.setSurfaceSize(null));
          final fixture = await ReaderIntegrationFixture.create(tester);
          try {
            await writeLongImages(tester, fixture);
            configurePaging(mode, animated: animated);
            if (animated) appdata.settings['readerSideMargin'] = 12.0;
            await fixture.mount(tester, pushed: true, withWindow: false);
            final reader = fixture.readerKey.currentState!;
            final flow = tester.state<ContinuousModeState>(
              find.byType(ReaderContinuousView),
            );
            final bounds = tester.getRect(find.byType(ReaderImagesHost));
            final before = tester.getRect(find.byType(ComicImage).first).top;
            final distance =
                flow.scrollController.position.viewportDimension * 0.85;
            await tester.tapAt(
              Offset(bounds.center.dx, bounds.top + bounds.height * 0.85),
            );
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 250));
            expect(
              reader.page,
              1,
              reason: 'The long first image is still unread.',
            );
            expect(flow.scrollController.offset, greaterThan(0));
            expect(
              before - tester.getRect(find.byType(ComicImage).first).top,
              closeTo(distance, 1),
              reason: 'The physical turn leaves 15% overlap.',
            );
            await tester.pump(const Duration(milliseconds: 350));
            await tester.tapAt(
              Offset(bounds.center.dx, bounds.top + bounds.height * 0.15),
            );
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 250));
            expect(
              tester.getRect(find.byType(ComicImage).first).top,
              closeTo(before, 1),
            );
            expect(reader.page, 1);
            final leaving = reader.requestExit();
            await pumpReaderUntil(
              tester,
              () => fixture.readerKey.currentState == null,
            );
            await leaving;
            expect(fixture.history.progress.last.page, 1);
            expect(tester.takeException(), isNull);
          } finally {
            await fixture.dispose(tester);
          }
        },
      );
    }

    testWidgets('the last long image remains scrollable in ${mode.key}', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(400, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final fixture = await ReaderIntegrationFixture.create(
        tester,
        imageCount: 1,
      );
      try {
        await writeLongImages(tester, fixture);
        configurePaging(mode);
        await fixture.mount(tester, pushed: true, withWindow: false);
        final reader = fixture.readerKey.currentState!;
        final flow = tester.state<ContinuousModeState>(
          find.byType(ReaderContinuousView),
        );
        final scroll = flow.scrollController;
        var moves = 0;
        while (reader.toNextPage() && moves < 12) {
          moves++;
          await tester.pump();
          expect(reader.page, 1);
        }
        expect(moves, greaterThan(1));
        expect(moves, lessThan(12));
        expect(scroll.offset, closeTo(scroll.position.maxScrollExtent, 0.5));
        expect(reader.toNextPage(), false);
        expect(reader.toPrevPage(), true);
        await tester.pump();
        expect(scroll.offset, lessThan(scroll.position.maxScrollExtent));
        expect(reader.page, 1);
        expect(tester.takeException(), isNull);
      } finally {
        await fixture.dispose(tester);
      }
    });

    testWidgets('volume turns scroll within a long image in ${mode.key}', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(400, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final fixture = await ReaderIntegrationFixture.create(tester);
      final leases = <ReaderFixtureVolumeLease>[];
      try {
        await writeLongImages(tester, fixture);
        configurePaging(mode);
        await fixture.mount(
          tester,
          pushed: true,
          withWindow: false,
          volumeConnect: (send) {
            final lease = ReaderFixtureVolumeLease(send);
            leases.add(lease);
            return lease;
          },
        );
        final reader = fixture.readerKey.currentState!;
        final flow = tester.state<ContinuousModeState>(
          find.byType(ReaderContinuousView),
        );
        final before = flow.scrollController.offset;
        expect(leases, hasLength(1));
        leases.single.send(2);
        await tester.pump();
        expect(flow.scrollController.offset, greaterThan(before));
        expect(reader.page, 1);
        leases.single.send(1);
        await tester.pump();
        expect(flow.scrollController.offset, closeTo(before, 0.5));
        expect(reader.page, 1);
        expect(tester.takeException(), isNull);
      } finally {
        await fixture.dispose(tester);
      }
    });
  }

  testWidgets(
    'waterfall turns wait for the next chapter and preserve its reading progress',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(400, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final fixture = await ReaderIntegrationFixture.create(tester);
      final manager = ComicSourceManager();
      final nextChapter = Completer<Res<List<String>>>();
      final calls = <String?>[];
      final first = 'file://${LocalManager().path}/book/one/1.png';
      final second = 'file://${LocalManager().path}/book/one/2.png';
      final third = 'file://${LocalManager().path}/book/one/3.png';
      final source = ReaderFixturePagesSource((_, chapter) {
        calls.add(chapter);
        return chapter == 'two'
            ? nextChapter.future
            : Future.value(Res([first, second]));
      });
      configureComicSourceRegistry(
        all: manager.all,
        find: (key) => key == 'replacement' ? source : manager.find(key),
        fromIntKey: (key) => key == 42 ? source : manager.fromIntKey(key),
        isEmpty: () => false,
      );
      try {
        await writeLongImages(tester, fixture);
        configurePaging(ReaderMode.waterfallTopToBottom);
        fixture.imageCount = 2;
        await fixture.mount(
          tester,
          pushed: true,
          withWindow: false,
          comicType: const ReaderFixtureOtherComicType(),
          chapters: const ComicChapters({'one': 'First', 'two': 'Second'}),
        );
        final reader = fixture.readerKey.currentState!;
        final flow = tester.state<ContinuousModeState>(
          find.byType(ReaderContinuousView),
        );
        for (var turn = 0; turn < 12; turn++) {
          expect(reader.toNextPage(), true);
          await tester.pump();
        }
        expect(reader.chapter, 1);
        expect(calls, ['one', 'two']);
        expect(
          flow.scrollController.offset,
          closeTo(flow.scrollController.position.maxScrollExtent, 1),
        );
        nextChapter.complete(Res([third]));
        await pumpReaderUntil(
          tester,
          () => find.text('Loading next chapter').evaluate().isEmpty,
        );
        await pumpReaderUntil(
          tester,
          () => flow.imageStates.whereType<ComicImageState>().every(
            (image) =>
                image.autoReadingImageState != AutoReadingImageState.loading,
          ),
        );
        for (var turn = 0; turn < 8 && reader.chapter == 1; turn++) {
          expect(reader.toNextPage(), true);
          await tester.pump();
        }
        expect(reader.chapter, 2);
        expect(reader.page, 1);
        expect(calls, ['one', 'two']);
        final leaving = reader.requestExit();
        await pumpReaderUntil(
          tester,
          () => fixture.readerKey.currentState == null,
        );
        await leaving;
        expect(fixture.history.progress.last.ep, 2);
        expect(fixture.history.progress.last.page, 1);
        expect(tester.takeException(), isNull);
      } finally {
        if (!nextChapter.isCompleted) nextChapter.complete(Res([third]));
        await fixture.dispose(tester);
        configureComicSourceRegistry(
          all: manager.all,
          find: manager.find,
          fromIntKey: manager.fromIntKey,
          isEmpty: () => manager.isEmpty,
        );
      }
    },
  );

  testWidgets(
    'rapid animated turns do not queue unread screens or alter explicit image selection',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(400, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final fixture = await ReaderIntegrationFixture.create(tester);
      try {
        await writeLongImages(tester, fixture);
        configurePaging(ReaderMode.continuousTopToBottom, animated: true);
        await fixture.mount(tester, pushed: true, withWindow: false);
        final reader = fixture.readerKey.currentState!;
        final flow = tester.state<ContinuousModeState>(
          find.byType(ReaderContinuousView),
        );
        final before = flow.scrollController.offset;
        final distance =
            flow.scrollController.position.viewportDimension * 0.85;
        expect(reader.toNextPage(), true);
        expect(reader.toNextPage(), true);
        expect(reader.toNextPage(), true);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));
        expect(flow.scrollController.offset - before, closeTo(distance, 1));
        expect(reader.page, 1);
        expect(reader.toPage(2, animated: false), true);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));
        expect(reader.page, 2);
        expect(reader.history!.page, 2);
        expect(tester.takeException(), isNull);
      } finally {
        await fixture.dispose(tester);
      }
    },
  );

  testWidgets(
    'zoomed turns use visible distance and reveal the last clipped tail',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(400, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final fixture = await ReaderIntegrationFixture.create(
        tester,
        imageCount: 1,
      );
      try {
        await writeLongImages(tester, fixture);
        configurePaging(ReaderMode.continuousTopToBottom);
        await fixture.mount(tester, pushed: true, withWindow: false);
        final reader = fixture.readerKey.currentState!;
        final flow = tester.state<ContinuousModeState>(
          find.byType(ReaderContinuousView),
        );
        flow.photoViewController.updateMultiple(
          scale: 2,
          position: Offset.zero,
        );
        await tester.pump();
        final scroll = flow.scrollController;
        final before = tester.getRect(find.byType(ComicImage).first).top;
        final distance = scroll.position.viewportDimension * 0.85;
        expect(reader.toNextPage(), true);
        await tester.pump();
        expect(
          before - tester.getRect(find.byType(ComicImage).first).top,
          closeTo(distance, 1),
        );
        expect(reader.page, 1);
        scroll.jumpTo(scroll.position.maxScrollExtent);
        flow.photoViewController.updateMultiple(position: Offset.zero);
        await tester.pump();
        expect(reader.toNextPage(), true);
        await tester.pump();
        expect(flow.photoViewController.position.dy, lessThan(0));
        expect(reader.toNextPage(), false);
        expect(reader.page, 1);
        expect(tester.takeException(), isNull);
      } finally {
        await fixture.dispose(tester);
      }
    },
  );

  testWidgets('reduced motion uses an immediate bounded scroll turn', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(400, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final fixture = await ReaderIntegrationFixture.create(tester);
    try {
      await writeLongImages(tester, fixture);
      configurePaging(ReaderMode.continuousTopToBottom, animated: true);
      await fixture.mount(
        tester,
        pushed: true,
        withWindow: false,
        reducedMotion: true,
      );
      final reader = fixture.readerKey.currentState!;
      final flow = tester.state<ContinuousModeState>(
        find.byType(ReaderContinuousView),
      );
      final before = flow.scrollController.offset;
      final distance = flow.scrollController.position.viewportDimension * 0.85;
      expect(reader.toNextPage(), true);
      expect(flow.scrollController.offset - before, closeTo(distance, 0.5));
      await tester.pump();
      expect(reader.page, 1);
      expect(tester.takeException(), isNull);
    } finally {
      await fixture.dispose(tester);
    }
  });
}

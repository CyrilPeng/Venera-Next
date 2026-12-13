import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_qjs/flutter_qjs.dart' show JSError;
import 'package:venera_next/features/comic_source/comic_source_api.dart'
    show ComicChapters, ComicSourceManager, configureComicSourceRegistry;
import 'package:venera_next/features/local_comics/local.dart';
import 'package:venera_next/features/reader/reader_page.dart';
import 'package:venera_next/foundation/appdata.dart';
import 'package:venera_next/foundation/res.dart';

import 'support/reader_integration_fixture.dart';

void main() {
  setUpReaderIntegration();

  for (final waterfall in [false, true]) {
    for (final windowClose in [false, true]) {
      testWidgets(
        '${waterfall ? 'waterfall' : 'gallery'} ${windowClose ? 'window close' : 'reader back'} survives a cancelled QuickJS source HTTP failure and preserves progress',
        (tester) async {
          final fixture = await ReaderIntegrationFixture.create(tester);
          final manager = ComicSourceManager();
          final response = Completer<Res<List<String>>>();
          final started = Completer<void>();
          final image = 'file://${LocalManager().path}/book/one/1.png';
          final source = ReaderFixturePagesSource((_, episode) {
            if (episode == 'two') {
              if (!started.isCompleted) started.complete();
              return response.future;
            }
            return Future.value(Res(List.filled(3, image)));
          });
          configureComicSourceRegistry(
            all: manager.all,
            find: (key) => key == 'replacement' ? source : manager.find(key),
            fromIntKey: (key) => key == 42 ? source : manager.fromIntKey(key),
            isEmpty: () => false,
          );
          try {
            appdata.settings['readerMode'] = waterfall
                ? ReaderMode.waterfallTopToBottom.key
                : ReaderMode.galleryLeftToRight.key;
            appdata.settings['preloadImageCount'] = 0;
            await fixture.mount(
              tester,
              pushed: !windowClose,
              comicType: const ReaderFixtureOtherComicType(),
              chapters: const ComicChapters({'one': 'One', 'two': 'Two'}),
            );
            final reader = fixture.readerKey.currentState!;
            reader.toPage(2, animated: false);
            await tester.pump();
            reader.controller.toChapter(2);
            await pumpReaderUntil(tester, () => started.isCompleted);
            final savedPage = reader.history!.page;
            Future<void>? leaving;
            if (windowClose) {
              fixture.closeWindow(tester);
            } else {
              leaving = reader.requestExit();
            }
            await tester.pump(const Duration(milliseconds: 300));
            expect(fixture.readerKey.currentState, same(reader));
            expect(fixture.exits, 0);
            response.complete(
              Res.fromException(
                JSError(
                  'Error: Source reading page failed (HTTP 400)',
                  'at load (chapter-source.js:581:101)',
                ),
                StackTrace.fromString('original source rejection stack'),
              ),
            );
            await pumpReaderUntil(
              tester,
              () => windowClose
                  ? fixture.exits == 1
                  : fixture.readerKey.currentState == null,
            );
            await leaving;
            if (windowClose) {
              // The real window has exited. This fixture leaves the root
              // mounted, including its interrupted loading animation.
              await tester.pump();
            } else {
              await tester.pumpAndSettle();
            }
            expect(fixture.history.progress, isNotEmpty);
            expect(fixture.history.progress.last.page, savedPage);
            expect(
              find.text('Unable to close. Please try again.'),
              findsNothing,
            );
            if (!windowClose) {
              expect(find.text('Library home'), findsOneWidget);
              fixture.closeWindow(tester);
              await pumpReaderUntil(tester, () => fixture.exits == 1);
            }
            expect(fixture.exits, 1);
            expect(tester.takeException(), isNull);
          } finally {
            if (!response.isCompleted) response.complete(Res([image]));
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
    }
  }
}

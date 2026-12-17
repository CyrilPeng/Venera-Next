import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:venera_next/features/comic_source/comic_source_api.dart'
    show ComicSourceManager;
import 'package:venera_next/features/reader/chapter_comments.dart';
import 'package:venera_next/foundation/res.dart';
import 'package:venera_next/features/comic_source/models.dart';
import 'package:venera_next/features/comic_source/source_comment_capabilities.dart';
import 'package:venera_next/features/reader/gallery_view.dart';
import 'package:venera_next/features/reader/scaffold.dart';
import 'package:venera_next/routing/app_navigation.dart';
import 'package:venera_next/foundation/appdata.dart';

import 'support/reader_integration_fixture.dart';

void main() {
  setUpReaderIntegration();

  for (final embedded in [false, true]) {
    testWidgets(
      'actual reader binds optional submissions and actions to its source, chapter and account; embedded=$embedded',
      (tester) async {
        final fixture = await ReaderIntegrationFixture.create(tester);
        final source = ReaderFixtureCommentSource()
          ..load = () async => Res([
            Comment.fromJson({
              'id': 'original',
              'userName': 'Reader',
              'content': 'Original',
              'actions': [
                {'id': 'delete', 'label': 'Delete'},
              ],
            }),
          ], subData: 1);
        final sends = <(String, String?, String, String?, bool)>[];
        final actions = <(String, String?, String, String)>[];
        source.capabilities = SourceCommentCapabilities(
          spoiler: const CommentSpoilerOption(),
          sendChapter: (comic, chapter, text, reply, options) async {
            sends.add((comic, chapter, text, reply, options.spoiler));
            return const Res(true);
          },
          actChapter: (comic, chapter, id, action) async {
            actions.add((comic, chapter, id, action));
            return const Res(CommentActionResult(remove: true));
          },
        );
        final restore = readerFixtureCommentRegistry(() => source);
        try {
          appdata.settings['showChapterComments'] = true;
          appdata.settings['showChapterCommentsAtEnd'] = true;
          await fixture.mount(tester, pushed: false);
          final reader = fixture.readerKey.currentState!;
          final original = reader.createChapterCommentsRequest()!;
          if (embedded) {
            reader.toPage(reader.maxPage + 1, animated: false);
          } else {
            tester
                .state<ReaderScaffoldState>(find.byType(ReaderScaffold))
                .openChapterComments();
          }
          await tester.pumpAndSettle();
          await tester.tap(
            find.byKey(const ValueKey('comment-spoiler-option')),
          );
          await tester.enterText(find.byType(TextField), 'Folded draft');
          // Page Up moves the caret using the last laid-out text.
          await tester.pump();
          final pageBeforeTyping = reader.page;
          await tester.sendKeyEvent(LogicalKeyboardKey.space);
          await tester.sendKeyEvent(LogicalKeyboardKey.keyM);
          await tester.sendKeyEvent(LogicalKeyboardKey.pageUp);
          await tester.pumpAndSettle();
          expect(reader.page, pageBeforeTyping);
          expect(reader.scaffoldKey.currentState!.isOpen, isFalse);
          expect(find.text('Folded draft'), findsOneWidget);
          await tester.tap(find.byIcon(Icons.send));
          await tester.pumpAndSettle();
          expect(sends, [('book', 'one', 'Folded draft', null, true)]);
          await tester.tap(find.byTooltip('Comment actions'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Delete'));
          await tester.pumpAndSettle();
          expect(actions, [('book', 'one', 'original', 'delete')]);
          expect(find.text('Original'), findsNothing);
          source.revision++;
          expect(original.isCurrent(), isFalse);
          reader.update();
          await tester.pumpAndSettle();
          expect(
            reader.createChapterCommentsRequest()!.identity,
            isNot(original.identity),
          );
          expect(tester.takeException(), isNull);
        } finally {
          await fixture.dispose(tester);
          restore();
        }
      },
    );
  }

  testWidgets(
    'embedded comments exit returns home and exposes background save errors',
    (tester) async {
      final fixture = await ReaderIntegrationFixture.create(tester);
      final source = ReaderFixtureCommentSource();
      final restore = readerFixtureCommentRegistry(() => source);
      final saving = Completer<void>();
      try {
        appdata.settings['showChapterComments'] = true;
        appdata.settings['showChapterCommentsAtEnd'] = true;
        await fixture.mount(tester, pushed: true);
        final reader = fixture.readerKey.currentState!;
        reader.toPage(reader.maxPage + 1, animated: false);
        await tester.pumpAndSettle();
        final exit = find.descendant(
          of: find.byType(EmbeddedChapterCommentsPage),
          matching: find.byTooltip('Exit'),
        );
        expect(exit, findsOneWidget);
        fixture.history.onProgress = (_) => saving.future;
        await tester.tap(exit);
        await pumpReaderUntil(
          tester,
          () => fixture.readerKey.currentState == null,
        );
        expect(find.text('Library home'), findsOneWidget);
        final page = fixture.history.progress.last.page;
        saving.completeError(StateError('Comments exit save failed'));
        final failed = find.byTooltip('Reading progress save failed');
        await pumpReaderUntil(tester, () => failed.evaluate().isNotEmpty);
        await tester.tap(failed);
        await tester.pumpAndSettle();
        expect(
          find.textContaining('Comments exit save failed'),
          findsOneWidget,
        );
        fixture.history.onProgress = null;
        await tester.tap(find.text('Retry'));
        await pumpReaderUntil(
          tester,
          () => failed.evaluate().isEmpty && fixture.notifications > 0,
        );
        expect(fixture.history.progress.last.page, page);
        expect(find.text('Library home'), findsOneWidget);
        expect(tester.takeException(), isNull);
      } finally {
        if (!saving.isCompleted) saving.complete();
        await fixture.dispose(tester);
        restore();
      }
    },
  );

  for (final embedded in [false, true]) {
    for (final changeSource in [false, true]) {
      testWidgets(
        'reader retires replies on original target change; embedded=$embedded source=$changeSource',
        (tester) async {
          final fixture = await ReaderIntegrationFixture.create(tester);
          final titles = {'one': 'One'};
          var source = ReaderFixtureCommentSource()
            ..load = () async => Res([
              Comment.fromJson({
                'id': 'root',
                'userName': 'Reader',
                'content': 'Original comment',
                'replyCount': 1,
              }),
            ], subData: 1);
          final restore = readerFixtureCommentRegistry(() => source);
          try {
            appdata.settings['showChapterComments'] = true;
            appdata.settings['showChapterCommentsAtEnd'] = true;
            await fixture.mount(
              tester,
              pushed: false,
              chapters: ComicChapters(titles),
            );
            final reader = fixture.readerKey.currentState!;
            if (embedded) {
              reader.toPage(reader.maxPage + 1, animated: false);
            } else {
              tester
                  .state<ReaderScaffoldState>(find.byType(ReaderScaffold))
                  .openChapterComments();
            }
            await tester.pumpAndSettle();
            await tester.tap(find.byTooltip('Replies').hitTestable().last);
            await tester.pumpAndSettle();
            expect(
              find.byType(ChapterCommentsPage),
              findsNWidgets(embedded ? 1 : 2),
            );
            if (changeSource) {
              source = ReaderFixtureCommentSource()
                ..load = () async => Res([
                  readerFixtureComment('Replacement source'),
                ], subData: 1);
              // Source publication must retire the original route without a
              // manual ReaderState.update or an unrelated widget rebuild.
              ComicSourceManager.current!.notifyStateChange();
            } else {
              titles['one'] = 'Renamed chapter';
              reader.update();
            }
            await tester.pumpAndSettle();
            expect(find.byType(ChapterCommentsPage), findsNothing);
            expect(
              appNavigation.rootNavigatorKey.currentState!.canPop(),
              false,
            );
            if (embedded && changeSource) {
              expect(find.text('Replacement source'), findsOneWidget);
            }
            expect(tester.takeException(), isNull);
          } finally {
            await fixture.dispose(tester);
            restore();
          }
        },
      );
    }
  }

  testWidgets(
    'actual gallery replaces comment source while keeping its viewport',
    (tester) async {
      final fixture = await ReaderIntegrationFixture.create(tester);
      final pending = Completer<Res<List<Comment>>>();
      var source = ReaderFixtureCommentSource()..load = () => pending.future;
      final restore = readerFixtureCommentRegistry(() => source);
      try {
        appdata.settings['showChapterComments'] = true;
        appdata.settings['showChapterCommentsAtEnd'] = true;
        await fixture.mount(tester, pushed: false);
        final reader = fixture.readerKey.currentState!;
        reader.toPage(reader.maxPage + 1, animated: false);
        await tester.pump();
        final gallery = tester.state<GalleryModeState>(
          find.byType(ReaderGalleryView),
        );
        final original = reader.createChapterCommentsRequest()!;
        source = ReaderFixtureCommentSource()
          ..load = () async =>
              Res([readerFixtureComment('New source comment')], subData: 1);
        reader.update();
        await tester.pumpAndSettle();
        expect(
          tester.state<GalleryModeState>(find.byType(ReaderGalleryView)),
          same(gallery),
        );
        expect(original.isCurrent(), isFalse);
        expect(find.text('New source comment'), findsOneWidget);
        pending.complete(
          Res([readerFixtureComment('Old source comment')], subData: 1),
        );
        await tester.pumpAndSettle();
        expect(find.text('Old source comment'), findsNothing);
        expect(tester.takeException(), isNull);
      } finally {
        if (!pending.isCompleted) pending.complete(Res([], subData: 1));
        await fixture.dispose(tester);
        restore();
      }
    },
  );

  for (final detached in [false, true]) {
    testWidgets('comment send delays actual core close; detached=$detached', (
      tester,
    ) async {
      final fixture = await ReaderIntegrationFixture.create(tester);
      final pending = Completer<Res<bool>>();
      var calls = 0, closes = 0;
      final source = ReaderFixtureCommentSource()
        ..send = () {
          calls++;
          return pending.future;
        };
      final restore = readerFixtureCommentRegistry(() => source);
      final host = await readerFixtureHost(() => closes++);
      try {
        appdata.settings['showChapterComments'] = true;
        appdata.settings['showChapterCommentsAtEnd'] = true;
        await fixture.mount(
          tester,
          pushed: false,
          withWindow: false,
          registry: host.selections,
        );
        final reader = fixture.readerKey.currentState!;
        reader.toPage(reader.maxPage + 1, animated: false);
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byType(TextField),
          'Pending chapter comment',
        );
        await tester.tap(find.byIcon(Icons.send));
        expect(calls, 1);
        if (detached) await tester.pumpWidget(const SizedBox());
        var closed = false;
        final closing = host.close().then((_) => closed = true);
        await tester.pump();
        expect(closed, isFalse);
        expect(closes, 0);
        pending.complete(const Res(true));
        await pumpReaderUntil(tester, () => closed);
        await closing;
        expect(closes, 1);
        expect(calls, 1);
        expect(tester.takeException(), isNull);
      } finally {
        if (!pending.isCompleted) pending.complete(const Res(true));
        await fixture.dispose(tester);
        restore();
        await host.close();
      }
    });
  }
}

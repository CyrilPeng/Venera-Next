import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera_next/components/loading.dart';
import 'package:venera_next/components/rich_comment_content.dart';
import 'package:venera_next/features/comic_details/comments_page.dart';
import 'package:venera_next/features/reader/chapter_comments.dart';
import 'package:venera_next/features/comic_source/comic_source.dart';
import 'package:venera_next/foundation/appdata.dart';
import 'package:venera_next/foundation/log.dart';
import 'package:venera_next/foundation/res.dart';
import 'package:venera_next/foundation/image_work.dart';
import 'package:venera_next/foundation/translations.dart';
import 'package:venera_next/features/reader/comments_controller.dart';

class _Source extends Fake implements ComicSource {
  final work = ImageWork();
  ReaderChapterCommentsRequest request() => ReaderChapterCommentsRequest(
    identity: this,
    sourceKey: key,
    comicTitle: 'Book',
    chapterTitle: 'Chapter',
    isCurrent: () => true,
    load: (page, reply) => chapterCommentsLoader('book', 'ep', page, reply),
    send: (text, reply) => sendChapterCommentFunc('book', 'ep', text, reply),
    like: (id, liked) => likeCommentFunc('book', 'ep', id, liked),
    vote: (id, up, cancel) => voteCommentFunc('book', 'ep', id, up, cancel),
  );
  @override
  Future<void> closeDataWrites() async {}

  Future<Res<List<Comment>>> Function(int) load = (_) async =>
      Res([], subData: 1);
  Future<Res<bool>> Function() send = () async => const Res(true);
  Future<Res<int?>> Function() react = () async => const Res(2);
  @override
  String get key => 'test';
  @override
  CommentsLoader get commentsLoader =>
      (_, sub, page, reply) => load(page);
  @override
  ChapterCommentsLoader get chapterCommentsLoader =>
      (_, ep, page, reply) => load(page);
  @override
  SendCommentFunc get sendCommentFunc =>
      (_, sub, text, reply) => send();
  @override
  SendChapterCommentFunc get sendChapterCommentFunc =>
      (_, ep, text, reply) => send();
  @override
  LikeCommentFunc get likeCommentFunc =>
      (_, sub, id, like) => react();
  @override
  VoteCommentFunc get voteCommentFunc =>
      (_, sub, id, up, cancel) => react();
}

Comment comment(String content) => Comment.fromJson({
  'userName': 'Reader',
  'content': content,
  'id': content,
  'score': 1,
});

void main() {
  setUp(() {
    final muted = Log.isMuted;
    final words = appdata.settings['blockedCommentWords'];
    Log.isMuted = true;
    appdata.settings['blockedCommentWords'] = [];
    addTearDown(() {
      Log.isMuted = muted;
      appdata.settings['blockedCommentWords'] = words;
    });
  });

  test(
    'user keyword filters inspect structured text including hidden spoilers, not image URLs',
    () {
      appdata.settings['blockedCommentWords'] = ['blocked'];
      Comment structured(List<Object?> blocks) =>
          Comment.fromJson({'userName': 'Reader', 'content': blocks});
      expect(
        shouldBlockComment(
          structured([
            {
              'type': 'spoiler',
              'children': [
                {'type': 'text', 'text': 'Blocked secret'},
              ],
            },
          ]),
        ),
        isTrue,
      );
      expect(
        shouldBlockComment(
          structured([
            {'type': 'text', 'text': 'Visible'},
            {'type': 'image', 'url': 'https://example.test/blocked.png'},
          ]),
        ),
        isFalse,
      );
      expect(shouldBlockComment(comment('<b>Blocked legacy text</b>')), isTrue);
    },
  );
  for (final kind in ['comic', 'chapter', 'embedded']) {
    Widget page(_Source source) => switch (kind) {
      'comic' => CommentsPage(
        source: source,
        data: ComicDetails.fromJson({
          'title': 'Book',
          'cover': '',
          'tags': {},
          'sourceKey': 'test',
          'comicId': 'book',
        }),
      ),
      'chapter' => ChapterCommentsPage(
        request: source.request(),
        work: source.work,
      ),
      _ => EmbeddedChapterCommentsPage(
        request: source.request(),
        work: source.work,
        onExit: () async {},
      ),
    };
    Future<void> show(WidgetTester tester, _Source source) =>
        tester.pumpWidget(MaterialApp(home: Scaffold(body: page(source))));

    testWidgets(
      '$kind renders source blocks literally and keeps spoilers hidden',
      (tester) async {
        final source = _Source()
          ..load = (_) async => Res([
            Comment.fromJson({
              'id': 'structured',
              'userName': 'Reader',
              'content': [
                {'type': 'text', 'text': '<b>Literal source text</b>'},
                {
                  'type': 'spoiler',
                  'children': [
                    {'type': 'text', 'text': 'Hidden source text'},
                  ],
                },
              ],
            }),
          ], subData: 1);
        await show(tester, source);
        await tester.pumpAndSettle();
        expect(find.byType(CommentContent), findsOneWidget);
        expect(
          find.text('<b>Literal source text</b>', findRichText: true),
          findsWidgets,
        );
        expect(
          find.text('Hidden source text', findRichText: true),
          findsNothing,
        );
        await tester.tap(find.text('Show spoiler'.tl));
        await tester.pumpAndSettle();
        expect(
          find.text('Hidden source text', findRichText: true),
          findsWidgets,
        );
        expect(tester.takeException(), isNull);
      },
    );

    if (kind != 'comic') {
      testWidgets('$kind loads beyond a fully blocked first page', (
        tester,
      ) async {
        appdata.settings['blockedCommentWords'] = ['blocked'];
        final pages = <int>[];
        final source = _Source()
          ..load = (page) async {
            pages.add(page);
            return Res([
              comment(page == 1 ? 'Blocked' : 'Visible'),
            ], subData: 2);
          };
        await show(tester, source);
        await tester.pumpAndSettle();
        expect(pages, [1, 2]);
        expect(find.text('Visible'), findsOneWidget);
        expect(find.text('Blocked'), findsNothing);
      });

      testWidgets('$kind keeps an ABA draft after send completion', (
        tester,
      ) async {
        final pending = Completer<Res<bool>>();
        final source = _Source()..send = () => pending.future;
        await show(tester, source);
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField), 'Same draft');
        await tester.tap(find.byIcon(Icons.send));
        await tester.enterText(find.byType(TextField), 'Edited');
        await tester.enterText(find.byType(TextField), 'Same draft');
        pending.complete(const Res(true));
        await tester.pumpAndSettle();
        expect(
          tester.widget<TextField>(find.byType(TextField)).controller!.text,
          'Same draft',
        );
      });

      testWidgets('$kind old send cannot clear replacement source draft', (
        tester,
      ) async {
        final pending = Completer<Res<bool>>();
        final source = _Source()..send = () => pending.future;
        await show(tester, source);
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField), 'Old');
        await tester.tap(find.byIcon(Icons.send));
        await show(tester, _Source());
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField), 'New');
        pending.complete(const Res(true));
        await tester.pumpAndSettle();
        expect(
          tester.widget<TextField>(find.byType(TextField)).controller!.text,
          'New',
        );
      });

      testWidgets('$kind retired reaction cannot update replacement row', (
        tester,
      ) async {
        final pending = Completer<Res<int?>>();
        final source = _Source();
        source.load = (_) async => Res([comment('Original')], subData: 1);
        source.react = () => pending.future;
        await show(tester, source);
        await tester.pumpAndSettle();
        await tester.tap(find.byIcon(Icons.favorite_border));
        source.load = (_) async => Res([comment('Replacement')], subData: 1);
        await tester.enterText(find.byType(TextField), 'Refresh after send');
        await tester.tap(find.byIcon(Icons.send));
        await tester.pumpAndSettle();
        pending.complete(const Res(2));
        await tester.pumpAndSettle();
        expect(find.text('Replacement'), findsOneWidget);
        expect(find.byIcon(Icons.favorite_border), findsOneWidget);
        expect(find.byIcon(Icons.favorite), findsNothing);
        expect(tester.takeException(), isNull);
      });

      testWidgets('$kind keeps a newer draft when an earlier send completes', (
        tester,
      ) async {
        final source = _Source();
        final pending = Completer<Res<bool>>();
        source.send = () => pending.future;
        await show(tester, source);
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField), 'Submitted');
        await tester.tap(find.byIcon(Icons.send));
        await tester.enterText(find.byType(TextField), 'New draft');
        pending.complete(const Res(true));
        await tester.pumpAndSettle();
        expect(
          tester.widget<TextField>(find.byType(TextField)).controller!.text,
          'New draft',
        );
      });

      testWidgets('$kind replaces pending source reads with the new target', (
        tester,
      ) async {
        final old = Completer<Res<List<Comment>>>();
        final source = _Source()..load = (_) => old.future;
        await show(tester, source);
        final replacement = _Source()
          ..load = (_) async => Res([comment('Replacement')], subData: 1);
        await show(tester, replacement);
        old.complete(Res([comment('Old source')], subData: 1));
        await tester.pumpAndSettle();
        expect(find.text('Replacement'), findsOneWidget);
        expect(find.text('Old source'), findsNothing);
      });
    }

    testWidgets(
      '$kind first-load deduplication and late failure after unmount',
      (tester) async {
        final source = _Source();
        final pending = Completer<Res<List<Comment>>>();
        var calls = 0;
        source.load = (_) {
          calls++;
          return pending.future;
        };
        await show(tester, source);
        await show(tester, source);
        expect(calls, 1);
        await tester.pumpWidget(const SizedBox());
        pending.completeError(StateError('late'));
        await tester.pump();
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('$kind synchronous first-load error can retry successfully', (
      tester,
    ) async {
      final source = _Source()..load = (_) => throw StateError('initial');
      await show(tester, source);
      await tester.pump();
      expect(find.byType(NetworkError), findsOneWidget);
      source.load = (_) async => Res([comment('Recovered')], subData: 1);
      tester.widget<NetworkError>(find.byType(NetworkError)).retry!();
      await tester.pumpAndSettle();
      expect(find.text('Recovered'), findsOneWidget);
      expect(find.byType(NetworkError), findsNothing);
    });

    testWidgets(
      '$kind send failure resets busy and duplicate taps submit once',
      (tester) async {
        final source = _Source();
        final pending = Completer<Res<bool>>();
        var calls = 0;
        source.send = () {
          calls++;
          return pending.future;
        };
        await show(tester, source);
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField), 'Draft');
        await tester.tap(find.byIcon(Icons.send));
        await tester.tap(find.byIcon(Icons.send));
        expect(calls, 1);
        pending.completeError(StateError('send'));
        await tester.pumpAndSettle();
        expect(find.byIcon(Icons.send), findsOneWidget);
        expect(
          tester.widget<TextField>(find.byType(TextField)).controller!.text,
          'Draft',
        );
        source.send = () async {
          calls++;
          return const Res(true);
        };
        await tester.tap(find.byIcon(Icons.send));
        await tester.pumpAndSettle();
        expect(calls, 2);
        expect(
          tester.widget<TextField>(find.byType(TextField)).controller!.text,
          '',
        );
      },
    );

    for (final failed in [false, true]) {
      testWidgets('$kind send completion after unmount; failed=$failed', (
        tester,
      ) async {
        final source = _Source();
        final pending = Completer<Res<bool>>();
        source.send = () => pending.future;
        await show(tester, source);
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField), 'Draft');
        await tester.tap(find.byIcon(Icons.send));
        await tester.pumpWidget(const SizedBox());
        if (failed) {
          pending.completeError(StateError('late'));
        } else {
          pending.complete(const Res(true));
        }
        await tester.pump();
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets(
      '$kind pagination deduplicates, retries and ignores results before refresh',
      (tester) async {
        final source = _Source();
        var pageTwoCalls = 0;
        var pending = Completer<Res<List<Comment>>>();
        source.load = (page) {
          if (page == 1) {
            return Future.value(Res([comment('Initial')], subData: 2));
          }
          pageTwoCalls++;
          return pending.future;
        };
        await show(tester, source);
        await tester.pump();
        await tester.pump();
        await show(tester, source);
        expect(pageTwoCalls, 1);
        pending.completeError(StateError('more'));
        await tester.pumpAndSettle();
        expect(find.text('Bad state: more'), findsOneWidget);
        pending = Completer<Res<List<Comment>>>();
        await tester.tap(find.text('Bad state: more'));
        await tester.pump();
        expect(pageTwoCalls, 2);
        source.load = (_) async => Res([comment('Refreshed')], subData: 1);
        await tester.enterText(find.byType(TextField), 'Send');
        await tester.tap(find.byIcon(Icons.send));
        await tester.pumpAndSettle();
        pending.complete(Res([comment('Stale')], subData: 2));
        await tester.pumpAndSettle();
        expect(find.text('Refreshed'), findsOneWidget);
        expect(find.text('Stale'), findsNothing);
      },
    );

    for (final icon in [Icons.favorite_border, Icons.arrow_upward]) {
      testWidgets(
        '$kind reaction error retries and late success is safe: $icon',
        (tester) async {
          final source = _Source()
            ..load = (_) async => Res([comment('React')], subData: 1);
          var pending = Completer<Res<int?>>();
          var calls = 0;
          source.react = () {
            calls++;
            return pending.future;
          };
          await show(tester, source);
          await tester.pumpAndSettle();
          await tester.tap(find.byIcon(icon));
          await tester.tap(find.byIcon(icon));
          expect(calls, 1);
          pending.completeError(StateError('reaction'));
          await tester.pumpAndSettle();
          pending = Completer<Res<int?>>();
          await tester.tap(find.byIcon(icon));
          expect(calls, 2);
          await tester.pumpWidget(const SizedBox());
          pending.complete(const Res(2));
          await tester.pump();
          expect(tester.takeException(), isNull);
        },
      );
    }
  }
}

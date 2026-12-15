import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera_next/components/loading.dart';
import 'package:venera_next/components/rich_comment_content.dart';
import 'package:venera_next/components/window_selection_task.dart';
import 'package:venera_next/features/comic_details/comments_page.dart';
import 'package:venera_next/features/reader/chapter_comments.dart';
import 'package:venera_next/features/comic_source/comic_source.dart';
import 'package:venera_next/foundation/appdata.dart';
import 'package:venera_next/foundation/log.dart';
import 'package:venera_next/foundation/res.dart';
import 'package:venera_next/foundation/image_work.dart';
import 'package:venera_next/foundation/translations.dart';
import 'package:venera_next/foundation/selection_operation.dart';
import 'package:venera_next/features/reader/comments_controller.dart';

class _Source extends Fake implements ComicSource {
  final work = ImageWork();
  SourceCommentCapabilities? capabilities;
  @override
  SourceCommentCapabilities? get commentCapabilities => capabilities;
  int revision = 0;
  @override
  int get accountRevision => revision;
  ReaderChapterCommentsRequest request() {
    final account = revision, send = sendChapterCommentFunc;
    return ReaderChapterCommentsRequest(
      identity: this,
      sourceKey: key,
      comicTitle: 'Book',
      chapterTitle: 'Chapter',
      isCurrent: () => revision == account,
      load: (page, reply) => chapterCommentsLoader('book', 'ep', page, reply),
      send: send == null
          ? null
          : (text, reply) => send('book', 'ep', text, reply),
      spoiler: capabilities?.spoiler,
      sendWithOptions: capabilities?.sendChapter == null
          ? null
          : (text, reply, options) =>
                capabilities!.sendChapter!('book', 'ep', text, reply, options),
      act: capabilities?.actChapter == null
          ? null
          : (id, action) => capabilities!.actChapter!('book', 'ep', id, action),
      like: (id, liked) => likeCommentFunc('book', 'ep', id, liked),
      vote: (id, up, cancel) => voteCommentFunc('book', 'ep', id, up, cancel),
    );
  }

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
  bool sendingSupported = true;
  @override
  SendCommentFunc? get sendCommentFunc =>
      sendingSupported ? (_, sub, text, reply) => send() : null;
  @override
  SendChapterCommentFunc? get sendChapterCommentFunc =>
      sendingSupported ? (_, ep, text, reply) => send() : null;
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

SourceCommentCapabilities capable({
  SendCommentWithOptions? send,
  PerformCommentAction? act,
}) => SourceCommentCapabilities(
  spoiler: const CommentSpoilerOption(
    label: 'Post folded',
    collapsedLabel: 'Read hidden',
    expandedLabel: 'Fold again',
  ),
  send: send,
  sendChapter: send,
  act: act,
  actChapter: act,
);

Comment actionable({String? id = 'original', bool confirmation = false}) =>
    Comment.fromJson({
      'id': id,
      'userName': 'Reader',
      'content': 'Original',
      'score': 1,
      'replyCount': 1,
      'actions': [
        {
          'id': 'delete',
          'label': 'Delete',
          if (confirmation) 'confirmation': 'Delete this comment?',
        },
      ],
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

    if (kind == 'comic') {
      for (final failed in [false, true]) {
        testWidgets(
          'details retains accepted actions with the original host after unmount; failure=$failed',
          (tester) async {
            final registry = SelectionTaskRegistry(),
                pending = Completer<Res<CommentActionResult>>();
            var calls = 0, closed = false;
            final source = _Source()
              ..load = (_) async => Res([actionable()], subData: 1);
            source.capabilities = capable(
              act: (_, _, _, _) {
                calls++;
                return pending.future;
              },
            );
            await tester.pumpWidget(
              MaterialApp(
                home: SelectionTasksScope(
                  registry: registry,
                  child: page(source),
                ),
              ),
            );
            await tester.pumpAndSettle();
            await tester.tap(find.byTooltip('Comment actions'.tl));
            await tester.pumpAndSettle();
            await tester.tap(find.text('Delete'));
            await tester.pump();
            expect(calls, 1);
            await tester.pumpWidget(const SizedBox());
            final error = StateError('Original action failed');
            final closing = registry.closeAndWait().then((_) => closed = true);
            final checked = failed
                ? expectLater(
                    closing,
                    throwsA(
                      isA<SelectionCleanupFailure>().having(
                        (failure) => failure.failures
                            .whereType<({Object error, StackTrace stack})>()
                            .any(
                              (item) =>
                                  item.error is ImageWorkFailure &&
                                  (item.error as ImageWorkFailure).failures.any(
                                    (item) => identical(item.error, error),
                                  ),
                            ),
                        'original write failure',
                        isTrue,
                      ),
                    ),
                  )
                : closing;
            await tester.pump();
            expect(closed, isFalse);
            if (failed) {
              pending.complete(Res.fromException(error, StackTrace.current));
            } else {
              pending.complete(const Res(CommentActionResult(remove: true)));
            }
            await checked;
            expect(calls, 1);
            expect(tester.takeException(), isNull);
          },
        );
      }
    }

    testWidgets('$kind opt-in folding keeps unchecked submissions unchanged', (
      tester,
    ) async {
      final source = _Source();
      var legacy = 0;
      final submitted = <(String, String?, String, String?, bool)>[];
      source.send = () async {
        legacy++;
        return const Res(true);
      };
      source.capabilities = capable(
        send: (id, scope, text, reply, options) async {
          submitted.add((id, scope, text, reply, options.spoiler));
          return const Res(true);
        },
      );
      await show(tester, source);
      await tester.pumpAndSettle();
      final option = find.byKey(const ValueKey('comment-spoiler-option'));
      expect(tester.widget<CheckboxListTile>(option).value, isFalse);
      await tester.enterText(find.byType(TextField), 'Plain draft');
      await tester.tap(find.byIcon(Icons.send));
      await tester.pumpAndSettle();
      expect(legacy, 1);
      expect(submitted, isEmpty);
      await tester.tap(option);
      await tester.enterText(find.byType(TextField), 'Hidden draft');
      await tester.tap(find.byIcon(Icons.send));
      await tester.pumpAndSettle();
      expect(submitted, [
        ('book', kind == 'comic' ? null : 'ep', 'Hidden draft', null, true),
      ]);
      expect(legacy, 1);
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        isEmpty,
      );
      expect(tester.widget<CheckboxListTile>(option).value, isFalse);
    });

    testWidgets(
      '$kind source labels render on read-only comments without a composer',
      (tester) async {
        final source = _Source()..sendingSupported = false;
        source.capabilities = capable();
        source.load = (_) async => Res([
          Comment.fromJson({
            'userName': 'Reader',
            'content': [
              {
                'type': 'spoiler',
                'children': [
                  {'type': 'text', 'text': 'Secret'},
                ],
              },
              {
                'type': 'spoiler',
                'label': 'Block label',
                'expandedLabel': 'Block folded',
                'children': [
                  {'type': 'text', 'text': 'Another secret'},
                ],
              },
            ],
          }),
        ], subData: 1);
        await show(tester, source);
        await tester.pumpAndSettle();
        expect(find.byType(TextField), findsNothing);
        expect(
          find.byKey(const ValueKey('comment-spoiler-option')),
          findsNothing,
        );
        expect(find.text('Read hidden'), findsOneWidget);
        expect(find.text('Block label'), findsOneWidget);
        expect(find.text('Secret', findRichText: true), findsNothing);
        await tester.tap(find.text('Read hidden'));
        await tester.pumpAndSettle();
        expect(find.text('Fold again'), findsOneWidget);
        expect(find.text('Secret', findRichText: true), findsWidgets);
      },
    );

    testWidgets(
      '$kind folding option edits during send preserve the newer draft',
      (tester) async {
        final source = _Source();
        final pending = Completer<Res<bool>>();
        source.capabilities = capable(send: (_, _, _, _, _) => pending.future);
        await show(tester, source);
        await tester.pumpAndSettle();
        final option = find.byKey(const ValueKey('comment-spoiler-option'));
        await tester.tap(option);
        await tester.enterText(find.byType(TextField), 'Same draft');
        await tester.tap(find.byIcon(Icons.send));
        await tester.tap(option);
        await tester.pump();
        await tester.tap(option);
        pending.complete(const Res(true));
        await tester.pumpAndSettle();
        expect(
          tester.widget<TextField>(find.byType(TextField)).controller!.text,
          'Same draft',
        );
        expect(tester.widget<CheckboxListTile>(option).value, isTrue);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      '$kind custom actions keep reactions, reject repeats and preserve failed rows',
      (tester) async {
        final source = _Source()
          ..load = (_) async => Res([actionable()], subData: 1);
        var pending = Completer<Res<CommentActionResult>>();
        final calls = <(String, String?, String, String)>[];
        source.capabilities = capable(
          act: (id, scope, comment, action) {
            calls.add((id, scope, comment, action));
            return pending.future;
          },
        );
        await show(tester, source);
        await tester.pumpAndSettle();
        expect(find.byTooltip('Like'.tl), findsOneWidget);
        expect(find.byTooltip('Upvote'.tl), findsOneWidget);
        expect(find.byTooltip('Replies'.tl), findsOneWidget);
        await tester.tap(find.byTooltip('Comment actions'.tl));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Delete'));
        await tester.pump();
        await tester.tap(find.byTooltip('Comment actions'.tl));
        expect(calls, [
          ('book', kind == 'comic' ? null : 'ep', 'original', 'delete'),
        ]);
        pending.complete(const Res.error('Site rejected the action'));
        await tester.pumpAndSettle();
        expect(find.text('Original'), findsOneWidget);
        pending = Completer<Res<CommentActionResult>>();
        await tester.tap(find.byTooltip('Comment actions'.tl));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Delete'));
        pending.complete(const Res(CommentActionResult(remove: true)));
        await tester.pumpAndSettle();
        expect(calls, hasLength(2));
        expect(find.text('Original'), findsNothing);
        expect(find.text('No comments yet'.tl), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      '$kind empty actions, missing handler and missing ID show no custom menu',
      (tester) async {
        for (final scenario in [0, 1, 2]) {
          final source = _Source()
            ..load = (_) async => Res([
              scenario == 2
                  ? comment('Ordinary')
                  : actionable(id: scenario == 0 ? null : 'original'),
            ], subData: 1);
          if (scenario != 1) {
            source.capabilities = capable(
              act: (_, _, _, _) async => const Res(CommentActionResult()),
            );
          }
          await show(tester, source);
          await tester.pumpAndSettle();
          expect(find.byTooltip('Comment actions'.tl), findsNothing);
        }
      },
    );

    testWidgets('$kind an open menu cannot dispatch after account changes', (
      tester,
    ) async {
      var calls = 0;
      final source = _Source()
        ..load = (_) async => Res([actionable()], subData: 1);
      source.capabilities = capable(
        act: (_, _, _, _) async {
          calls++;
          return const Res(CommentActionResult(remove: true));
        },
      );
      await show(tester, source);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Comment actions'.tl));
      await tester.pumpAndSettle();
      source.revision++;
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      expect(calls, 0);
      expect(find.text('Original'), findsOneWidget);
    });

    testWidgets(
      '$kind retained menu and send callbacks cannot operate behind another route',
      (tester) async {
        var actions = 0, sends = 0;
        final source = _Source()
          ..load = (_) async => Res([actionable()], subData: 1);
        source.send = () async {
          sends++;
          return const Res(true);
        };
        source.capabilities = capable(
          act: (_, _, _, _) async {
            actions++;
            return const Res(CommentActionResult(remove: true));
          },
        );
        await show(tester, source);
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField), 'Draft');
        final send = tester
            .widget<IconButton>(
              find.byWidgetPredicate(
                (widget) => widget is IconButton && widget.tooltip == 'Send'.tl,
              ),
            )
            .onPressed!;
        await tester.tap(find.byTooltip('Comment actions'.tl));
        await tester.pumpAndSettle();
        final action = tester
            .widget<MenuItemButton>(find.byType(MenuItemButton))
            .onPressed!;
        final navigator = Navigator.of(tester.element(find.text('Original')));
        unawaited(
          navigator.push(
            MaterialPageRoute<void>(
              builder: (_) => const Scaffold(body: Text('Covering route')),
            ),
          ),
        );
        await tester.pumpAndSettle();
        action();
        send();
        await tester.pumpAndSettle();
        expect(actions, 0);
        expect(sends, 0);
        expect(find.text('Covering route'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      '$kind cancelling confirmation sends no action and retiring its row closes only that dialog',
      (tester) async {
        var calls = 0;
        final source = _Source()
          ..load = (_) async =>
              Res([actionable(confirmation: true)], subData: 1);
        source.capabilities = capable(
          act: (_, _, _, _) async {
            calls++;
            return const Res(CommentActionResult(remove: true));
          },
        );
        await show(tester, source);
        await tester.pumpAndSettle();
        Future<void> confirm() async {
          await tester.tap(find.byTooltip('Comment actions'.tl));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Delete'));
          await tester.pumpAndSettle();
          expect(find.byType(AlertDialog), findsOneWidget);
        }

        await confirm();
        await tester.tap(find.text('Cancel'.tl));
        await tester.pumpAndSettle();
        expect(calls, 0);
        expect(find.text('Original'), findsOneWidget);
        await confirm();
        await show(
          tester,
          _Source()
            ..load = (_) async => Res([comment('Replacement')], subData: 1),
        );
        await tester.pumpAndSettle();
        expect(calls, 0);
        expect(find.byType(AlertDialog), findsNothing);
        expect(find.text('Replacement'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      '$kind accepting the original confirmation performs its action once',
      (tester) async {
        var calls = 0;
        final source = _Source()
          ..load = (_) async =>
              Res([actionable(confirmation: true)], subData: 1);
        source.capabilities = capable(
          act: (_, _, _, _) async {
            calls++;
            return const Res(CommentActionResult(remove: true));
          },
        );
        await show(tester, source);
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Comment actions'.tl));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Delete'));
        await tester.pumpAndSettle();
        expect(find.byType(AlertDialog), findsOneWidget);
        await tester.tap(find.text('Confirm'.tl));
        await tester.pumpAndSettle();
        expect(calls, 1);
        expect(find.text('Original'), findsNothing);
        expect(find.byType(AlertDialog), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      '$kind reply composer binds the original parent and preserves folding state',
      (tester) async {
        final replies = <String?>[];
        final source = _Source()
          ..load = (_) async => Res([actionable()], subData: 1);
        source.capabilities = capable(
          send: (_, _, _, reply, options) async {
            replies.add(reply);
            expect(options.spoiler, isTrue);
            return const Res(true);
          },
        );
        await show(tester, source);
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Replies'.tl));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('comment-spoiler-option')).last,
        );
        await tester.enterText(find.byType(TextField).last, 'Hidden reply');
        await tester.tap(find.byTooltip('Send'.tl).last);
        await tester.pumpAndSettle();
        expect(replies, ['original']);
        expect(tester.takeException(), isNull);
      },
    );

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

    testWidgets('$kind loads beyond a fully blocked first page', (
      tester,
    ) async {
      appdata.settings['blockedCommentWords'] = ['blocked'];
      final pages = <int>[];
      final source = _Source()
        ..load = (page) async {
          pages.add(page);
          return Res([comment(page == 1 ? 'Blocked' : 'Visible')], subData: 2);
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

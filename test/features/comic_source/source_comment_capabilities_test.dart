import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:venera_next/features/comic_source/comic_source_api.dart';
import 'package:venera_next/features/comic_source/source_comments_parser.dart';
import 'package:venera_next/features/comic_source/source_parser_context.dart';
import 'package:venera_next/foundation/app.dart';
import 'package:venera_next/foundation/comment_body.dart';
import 'package:venera_next/foundation/js_engine.dart';
import 'package:venera_next/foundation/log.dart';
import 'package:venera_next/foundation/res.dart';
import 'package:venera_next/network/request_scope.dart';

import '../../support/quickjs_test_environment.dart';

const _key = 'comment_capabilities_test';

class _RuntimeSource extends Fake implements ComicSource {
  _RuntimeSource(this.runtimeIdentity);
  @override
  final JsSourceIdentity runtimeIdentity;
  @override
  String get key => _key;
  int relogins = 0;
  @override
  Future<bool> reLogin() async {
    relogins++;
    return true;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('per-comment actions detach source lists and reject duplicate IDs', () {
    final raw = <Object?>[
      {'id': 'delete', 'label': 'Delete', 'confirmation': 'Confirm?'},
    ];
    final comment = Comment.fromJson({
      'id': 'one',
      'userName': 'Reader',
      'content': 'Text',
      'actions': raw,
    });
    (raw.single as Map)['label'] = 'Changed';
    raw.clear();
    expect(comment.actions.single.label, 'Delete');
    expect(() => comment.actions.clear(), throwsUnsupportedError);
    expect(
      Comment.fromJson({'userName': 'Reader', 'content': 'No ID'}).id,
      isNull,
    );
    for (final actions in <Object?>[
      'delete',
      [null],
      [
        {'id': 'bad id', 'label': 'Delete'},
      ],
      [
        {'id': 'delete', 'label': ''},
      ],
      [
        {'id': 'delete', 'label': 'x' * 121},
      ],
      [
        {'id': 'delete', 'label': 'Delete', 'confirmation': 'x' * 513},
      ],
      List.filled(2, {'id': 'delete', 'label': 'Delete'}),
      [
        for (var i = 0; i < 9; i++) {'id': 'action$i', 'label': 'Action'},
      ],
    ]) {
      expect(
        () => CommentAction.listFromSource(actions),
        throwsFormatException,
      );
    }
  });

  group(
    'optional comments in actual QuickJS',
    () {
      late JsEngine engine;
      late JsCallbackScope callbacks;
      late SourceCommentsParser parser;
      late _RuntimeSource source;

      void bind() {
        final context = SourceParserContext(
          key: _key,
          name: 'Comments test',
          callbacks: callbacks,
        );
        parser = SourceCommentsParser(context);
        source = _RuntimeSource(context.identity);
        configureComicSourceRegistry(
          all: () => [source],
          find: (key) => key == _key ? source : null,
          fromIntKey: (_) => null,
          isEmpty: () => false,
        );
      }

      void install(String methods) {
        engine.runCode(
          'void (ComicSource.sources.$_key = {comic: {$methods}})',
        );
        bind();
      }

      setUp(() async {
        App.version = 'test';
        App.isInitialized = false;
        Log.isMuted = true;
        JsEngine.cacheJsInit(await File('assets/init.js').readAsBytes());
        engine = JsEngine();
        await engine.init();
        callbacks = JsCallbackScope();
      });
      tearDown(() {
        expect(engine.debugOwnedReferenceCount, 0);
        callbacks.dispose();
        engine.dispose();
        configureComicSourceRegistry(
          all: () => [],
          find: (_) => null,
          fromIntKey: (_) => null,
          isEmpty: () => true,
        );
        Log.isMuted = false;
      });

      test('undeclared and disabled options do not alter capabilities', () {
        for (final option in ['', 'commentOptions: {spoiler: false},']) {
          install('$option sendComment: () => undefined');
          expect(parser.parseCapabilities(), isNull);
          expect(parser.parseSendCommentFunc(), isNotNull);
        }
      });

      test(
        'configuration detaches optional labels and unused shared callbacks',
        () {
          install(
            '''commentOptions: {spoiler: {label: 'Post folded', collapsedLabel: 'Open', expandedLabel: 'Fold',
          extra: () => 1}}, sendComment: () => undefined''',
          );
          final cap = parser.parseCapabilities()!;
          expect(cap.spoiler!.label, 'Post folded');
          expect(cap.spoiler!.collapsedLabel, 'Open');
          expect(cap.spoiler!.expandedLabel, 'Fold');
          expect(cap.send, isNotNull);
          expect(cap.sendChapter, isNull);
          expect(engine.debugOwnedReferenceCount, 0);
          install('commentOptions: {spoiler: {label: () => 1}}');
          expect(parser.parseCapabilities, throwsFormatException);
          expect(engine.debugOwnedReferenceCount, 0);
        },
      );

      for (final chapter in [false, true]) {
        final method = chapter ? 'sendChapterComment' : 'sendComment';
        test(
          'original four arguments and opt-in fifth argument; chapter=$chapter',
          () async {
            install(
              '''commentOptions: {spoiler: true}, $method: function(...args) {
          globalThis.sent = args; return Promise.resolve({unused: () => 1}); }''',
            );
            final legacy = chapter
                ? parser.parseSendChapterCommentFunc()!
                : parser.parseSendCommentFunc()!;
            expect(
              (await legacy('book', 'scope', 'Plain text', 'reply')).success,
              isTrue,
            );
            expect(
              engine.runCode('JSON.stringify(sent)'),
              '["book","scope","Plain text","reply"]',
            );
            final cap = parser.parseCapabilities()!;
            final send = chapter ? cap.sendChapter! : cap.send!;
            expect(
              (await send(
                'book',
                'scope',
                'Hidden text',
                'reply',
                const CommentSubmissionOptions(spoiler: true),
              )).success,
              isTrue,
            );
            expect(
              engine.runCode('JSON.stringify(sent)'),
              '["book","scope","Hidden text","reply",{"spoiler":true}]',
            );
            expect(engine.debugOwnedReferenceCount, 0);
          },
        );

        final actionMethod = chapter
            ? 'performChapterCommentAction'
            : 'performCommentAction';
        test(
          'action arguments and replacement comment detach complete result graph; chapter=$chapter',
          () async {
            install('''$actionMethod: (comic, scope, id, action) => {
          const extra = () => 1;
          globalThis.acted = [comic, scope, id, action];
          return Promise.resolve({message: 'Done', comment: new Comment({id, userName: 'Reader',
            content: [{type: 'spoiler', label: 'Read', expandedLabel: 'Fold', children: [{type:'text',text:'Hidden'}]}],
            actions: [{id: 'again', label: 'Again', extra}]}), extra, alias: [extra]});
        }''');
            final cap = parser.parseCapabilities()!;
            final act = chapter ? cap.actChapter! : cap.act!;
            final result = await act('book', 'scope', 'one', 'change');
            expect(result.success, isTrue);
            expect(
              engine.runCode('JSON.stringify(acted)'),
              '["book","scope","one","change"]',
            );
            expect(result.data.message, 'Done');
            expect(result.data.comment!.actions.single.id, 'again');
            expect(
              (result.data.comment!.body.blocks.single as CommentSpoilerBlock)
                  .label,
              'Read',
            );
            expect(engine.debugOwnedReferenceCount, 0);
          },
        );

        test(
          'uncertain enhanced writes never automatically re-login or replay; chapter=$chapter',
          () async {
            install(
              '''commentOptions: {spoiler: true},
          $method: () => { globalThis.sendCalls = (globalThis.sendCalls || 0) + 1; throw 'Login expired'; },
          $actionMethod: () => { globalThis.actCalls = (globalThis.actCalls || 0) + 1; return Promise.reject('Login expired'); }''',
            );
            final cap = parser.parseCapabilities()!;
            final send = chapter ? cap.sendChapter! : cap.send!;
            final act = chapter ? cap.actChapter! : cap.act!;
            expect(
              (await send(
                'book',
                'scope',
                'Text',
                null,
                const CommentSubmissionOptions(spoiler: true),
              )).error,
              isTrue,
            );
            expect((await act('book', 'scope', 'one', 'delete')).error, isTrue);
            expect(engine.runCode('sendCalls'), 1);
            expect(engine.runCode('actCalls'), 1);
            expect(source.relogins, 0);
          },
        );
      }

      for (final (index, value) in [
        '{remove: 1, extra}',
        '{message: extra}',
        '{comment: {id: "other", userName: "Reader", content: "Text", extra}}',
        '{remove: true, comment: {id, userName: "Reader", content: "Text", extra}}',
      ].indexed) {
        test(
          'invalid action effect releases the borrowed graph; case=$index',
          () async {
            install(
              'performCommentAction: (_, __, id) => {const extra = () => 1; return $value;}',
            );
            final result = await parser.parseCapabilities()!.act!(
              'book',
              null,
              'one',
              'delete',
            );
            expect(result.error, isTrue);
            expect(result.failure, isNotNull);
            expect(engine.debugOwnedReferenceCount, 0);
          },
        );
      }

      for (final action in [false, true]) {
        for (final reject in [false, true]) {
          test(
            'cancellation waits for the original write and keeps late failure; action=$action reject=$reject',
            () async {
              install('''commentOptions: {spoiler: true},
            ${action ? 'performCommentAction' : 'sendComment'}: () => {
              globalThis.calls = (globalThis.calls || 0) + 1;
              return new Promise((resolve, reject) => {globalThis.finish = resolve; globalThis.fail = reject;});
            }''');
              final cap = parser.parseCapabilities()!;
              final scope = RequestScope();
              Res<dynamic>? observed;
              var finished = false;
              final pending = scope.runToCompletion(() async {
                observed = action
                    ? await cap.act!('book', null, 'one', 'delete')
                    : await cap.send!(
                        'book',
                        null,
                        'Text',
                        null,
                        const CommentSubmissionOptions(spoiler: true),
                      );
              });
              final checked = expectLater(
                pending,
                throwsA(isA<RequestCancelled>()),
              ).then((_) => finished = true);
              scope.cancel();
              await pumpEventQueue();
              expect(finished, isFalse);
              engine.runCode(
                reject
                    ? 'void fail("Original write failed")'
                    : 'void finish({extra: () => 1})',
              );
              await checked;
              expect(observed!.error, reject);
              if (reject) {
                expect(observed!.failure!.cause, 'Original write failed');
              }
              expect(engine.runCode('calls'), 1);
              expect(engine.debugOwnedReferenceCount, 0);
              scope.dispose();
            },
          );
        }
      }

      test(
        'source replacement rejects old action and releases late result',
        () async {
          install(
            'performCommentAction: () => new Promise(resolve => globalThis.finish = resolve)',
          );
          final act = parser.parseCapabilities()!.act!;
          final pending = act('book', null, 'one', 'delete');
          engine.runCode('void (ComicSource.sources.$_key = {})');
          engine.runCode('void finish({remove: true, extra: () => 1})');
          expect((await pending).error, isTrue);
          expect((await act('book', null, 'one', 'delete')).error, isTrue);
          expect(engine.debugOwnedReferenceCount, 0);
        },
      );

      test(
        'complete source example persists folding and per-row actions on independent reads',
        () async {
          engine.runCode(
            '${await File('doc/examples/comment_capabilities_source.js').readAsString()}\n'
            'void (ComicSource.sources.$_key = new CommentCapabilitiesExample());',
          );
          bind();
          final cap = parser.parseCapabilities()!;
          final load = parser.parseCommentsLoader()!,
              loadChapter = parser.parseChapterCommentsLoader()!;
          expect(
            (await cap.send!(
              'book',
              null,
              'Submitted secret',
              null,
              const CommentSubmissionOptions(spoiler: true),
            )).success,
            isTrue,
          );
          final rows = (await load('book', null, 1, null)).data;
          final added = rows.singleWhere(
            (row) => row.content.contains('Submitted secret'),
          );
          expect(added.body.blocks.single, isA<CommentSpoilerBlock>());
          expect(added.actions.single.id, 'delete');
          expect(
            (await cap.act!('book', null, added.id!, 'delete')).data.remove,
            isTrue,
          );
          expect(
            (await load(
              'book',
              null,
              1,
              null,
            )).data.any((row) => row.id == added.id),
            isFalse,
          );
          final reported = await cap.act!('book', null, 'demo-1', 'report');
          expect(reported.data.comment!.actions, isEmpty);
          expect(
            (await load('book', null, 1, null)).data.single.actions,
            isEmpty,
          );
          expect(
            (await cap.sendChapter!(
              'book',
              'chapter-1',
              'Reply secret',
              'demo-2',
              const CommentSubmissionOptions(spoiler: true),
            )).success,
            isTrue,
          );
          final reply = (await loadChapter(
            'book',
            'chapter-1',
            1,
            'demo-2',
          )).data.single;
          expect(reply.body.blocks.single, isA<CommentSpoilerBlock>());
          expect(
            (await cap.act!('book', null, reply.id!, 'delete')).error,
            isTrue,
          );
          expect(
            (await cap.actChapter!(
              'book',
              'chapter-1',
              reply.id!,
              'delete',
            )).data.remove,
            isTrue,
          );
          expect(
            (await loadChapter('book', 'chapter-1', 1, 'demo-2')).data,
            isEmpty,
          );
          expect(engine.debugOwnedReferenceCount, 0);
        },
      );
    },
    skip: quickJsTestAvailable() ? false : 'QuickJS native library unavailable',
  );
}

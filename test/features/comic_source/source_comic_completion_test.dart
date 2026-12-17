import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_qjs/flutter_qjs.dart';
import 'package:venera_next/features/comic_source/models.dart';
import 'package:venera_next/features/comic_source/source_comic_parser.dart';
import 'package:venera_next/features/comic_source/comic_metadata.dart';
import 'package:venera_next/features/comic_source/source_parser_context.dart';
import 'package:venera_next/foundation/app.dart';
import 'package:venera_next/foundation/js_engine.dart';
import 'package:venera_next/foundation/log.dart';
import 'package:venera_next/foundation/res.dart';
import 'package:venera_next/network/request_scope.dart';

import '../../support/quickjs_test_environment.dart';

const _key = 'comic_completion_test';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final nativeAvailable = quickJsTestAvailable();

  group(
    'owned comic details',
    () {
      late JsEngine engine;
      late JsCallbackScope callbacks;
      late SourceComicParser parser;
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
        configureComicMetadataPublication();
        expect(engine.debugOwnedReferenceCount, 0);
        callbacks.dispose();
        engine.dispose();
        Log.isMuted = false;
      });

      void install(String body) {
        engine.runCode('''
        void (ComicSource.sources.$_key = {comic: {
          loadInfo: () => { $body }
        }});
      ''');
        parser = SourceComicParser(
          SourceParserContext(
            key: _key,
            name: 'Owned details',
            callbacks: callbacks,
          ),
        );
      }

      test(
        'cover publication captures identity before reading and runs after native results are released',
        () async {
          final events = <String>[];
          configureComicMetadataPublication((source, id) {
            events.add('capture:$source:$id');
            return (cover) async {
              expect(engine.debugOwnedReferenceCount, 0);
              events.add('publish:$cover');
            };
          });
          install(
            'return {title: "Book", cover: "https://fixture.invalid/new.png", tags: {}, extra: () => 42};',
          );
          final result = await parser.parseLoadComicFunc()!('original-id');
          expect(result.error, false);
          expect(events, [
            'capture:$_key:original-id',
            'publish:https://fixture.invalid/new.png',
          ]);
        },
      );

      test(
        'a local cover publication failure preserves the successful source result',
        () async {
          configureComicMetadataPublication(
            (_, _) =>
                (_) async => throw StateError('local persistence failed'),
          );
          install(
            'return {title: "Available", cover: "https://fixture.invalid/new.png", tags: {}};',
          );
          final result = await parser.parseLoadComicFunc()!('book');
          expect(result.error, false);
          expect(result.data.title, 'Available');
          expect(engine.debugOwnedReferenceCount, 0);
        },
      );

      test(
        'models detach nested collections before unused JS references are released',
        () async {
          install('''
        const extra = () => 42;
        return {
          title: 'Book', cover: 'cover', tags: {genre: ['tag']},
          chapters: {group: {chapter: 'Chapter'}}, thumbnails: ['thumb'],
          recommend: [{id: 'recommended', title: 'Other', cover: 'other', tags: ['rec'], extra}],
          comments: [{userName: 'Reader', content: 'Text', time: 1, extra}],
          unused: [extra, {alias: extra}]
        };
      ''');
          final result = await parser.parseLoadComicFunc()!('book');
          expect(result.error, false);
          expect(engine.debugOwnedReferenceCount, 0);
          final details = result.data;
          expect(details.tags, {
            'genre': ['tag'],
          });
          expect(details.chapters!.ids, ['chapter']);
          expect(details.chapters!.titles, ['Chapter']);
          expect(details.thumbnails, ['thumb']);
          expect(details.recommend!.single.tags, ['rec']);
          expect(details.comments!.single.content, 'Text');
        },
      );

      test(
        'source arrays keep numeric chapter IDs in source order through JS and JSON round trips',
        () async {
          install('''
          const extra = () => 42;
          return new ComicDetails({title: "Ordered", cover: "cover", tags: {},
            chapters: [
              {id: "20", title: "First", extra},
              {id: "3", title: "Second", extra},
              {id: "1", title: "Third", extra}
            ], comments: [new Comment({userName: "Reader", content: [
              {type: "text", text: "Literal <b>text</b>", extra}
            ]})]});
        ''');
          final result = await parser.parseLoadComicFunc()!('book');
          expect(result.error, false);
          final chapters = result.data.chapters!;
          expect(chapters.ids, ['20', '3', '1']);
          expect(chapters.titles, ['First', 'Second', 'Third']);
          expect(result.data.comments!.single.body.isStructured, true);
          expect(result.data.comments!.single.content, 'Literal <b>text</b>');
          final serialized = jsonEncode(chapters.toJson());
          expect(
            engine.runCode(
              'JSON.parse(${jsonEncode(serialized)}).map(chapter => chapter.id)',
            ),
            ['20', '3', '1'],
          );
          expect(engine.debugOwnedReferenceCount, 0);
        },
      );

      test(
        'malformed ordered chapters release nested unused native references',
        () async {
          install('''
          const extra = () => 42;
          return {title: "Invalid", cover: "cover", tags: {},
            chapters: [{id: "one", title: "One", extra},
              {id: "one", title: "Duplicate", extra}], unused: [extra]};
        ''');
          final result = await parser.parseLoadComicFunc()!('book');
          expect(result.error, true);
          expect(result.failure, isNotNull);
          expect(engine.debugOwnedReferenceCount, 0);
        },
      );

      test(
        'invalid model input releases references in both consumed and unused fields',
        () async {
          install('''
        const callback = () => 42;
        return {title: callback, cover: '', tags: {}, extra: callback};
      ''');
          final result = await parser.parseLoadComicFunc()!('book');
          expect(result.error, true);
          expect(result.failure, isNotNull);
          expect(engine.debugOwnedReferenceCount, 0);
        },
      );

      for (final asynchronous in [false, true]) {
        test(
          'thrown reference graph is released; asynchronous=$asynchronous',
          () async {
            install(
              asynchronous
                  ? 'return Promise.reject({callback: () => 42});'
                  : 'throw {callback: () => 42};',
            );
            final result = await parser.parseLoadComicFunc()!('book');
            expect(result.error, true);
            final error = result.failure!.cause as Map;
            expect(error['callback'], isA<JSInvokable>());
            expect(
              () => (error['callback'] as JSInvokable)([]),
              throwsA(isA<JsDisposedError>()),
            );
            expect(engine.debugOwnedReferenceCount, 0);
          },
        );
      }

      for (final reject in [false, true]) {
        test(
          'cancelled details still join their original Promise; reject=$reject',
          () async {
            engine.runCode('void (globalThis.detailsCalls = 0)');
            install('''
          ++detailsCalls;
          return new Promise((resolve, reject) => {
            globalThis.finishDetails = resolve;
            globalThis.failDetails = reject;
          });
        ''');
            final scope = RequestScope();
            Res<ComicDetails>? observed;
            var settled = false;
            final pending = scope.runToCompletion(() async {
              observed = await parser.parseLoadComicFunc()!('book');
            });
            final checked = expectLater(
              pending,
              throwsA(isA<RequestCancelled>()),
            ).then((_) => settled = true);
            expect(engine.runCode('detailsCalls'), 1);
            scope.cancel();
            await pumpEventQueue();
            expect(settled, false);
            engine.runCode(
              reject
                  ? 'void failDetails("Connection reset by peer")'
                  : 'void finishDetails({title: "Book", cover: "", tags: {}, extra: () => 42})',
            );
            await checked;
            expect(observed!.error, true);
            expect(
              observed!.failure!.cause,
              reject ? 'Connection reset by peer' : isA<RequestCancelled>(),
            );
            expect(engine.runCode('detailsCalls'), 1);
            expect(engine.debugOwnedReferenceCount, 0);
            scope.dispose();
          },
        );
      }
    },
    skip: !nativeAvailable ? 'QuickJS native library unavailable' : false,
  );
}

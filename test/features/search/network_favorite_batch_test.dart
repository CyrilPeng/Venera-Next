import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera_next/features/comic_source/comic_source_api.dart';
import 'package:venera_next/foundation/appdata.dart';
import 'package:venera_next/foundation/translations.dart';
import 'package:venera_next/features/search/network_favorite_batch.dart';
import 'package:venera_next/foundation/res.dart';

Comic comic(String id) =>
    Comic(id, 'cover', id, null, const [], '', 'source', null, null);

FavoriteData data(Future<Res<bool>> Function(String) add) => FavoriteData(
  key: 'source',
  title: 'Source',
  multiFolder: true,
  loadComic: (_, [folder]) async => const Res([]),
  loadNext: (_, [folder]) async => const Res([]),
  loadFolders: ([folder]) async => const Res({'folder': 'Folder'}),
  addOrDelFavorite: (id, folder, adding, favoriteId) => add(id),
);

class _Source extends Fake implements ComicSource {
  _Source(this.favoriteData);
  @override
  final FavoriteData favoriteData;
  @override
  String get key => 'source';
  @override
  String get name => 'Example';
  @override
  int accountRevision = 0;
  @override
  bool isLogged = true;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(AppTranslation.init);
  setUp(() {
    final language = appdata.settings['language'];
    appdata.settings['language'] = 'en-US';
    addTearDown(() => appdata.settings['language'] = language);
  });

  test(
    'single folder writes an empty folder id, mixed sources write nothing',
    () async {
      final calls = <(String, String, bool)>[];
      final single = FavoriteData(
        key: 'source',
        title: 'Source',
        multiFolder: false,
        loadComic: null,
        loadNext: null,
        addOrDelFavorite: (id, folder, adding, _) async {
          calls.add((id, folder, adding));
          return const Res(true);
        },
      );
      expect(supportsNetworkFavoriteBatch(single), isTrue);
      const readOnly = FavoriteData(
        key: 'source',
        title: 'Source',
        multiFolder: false,
        loadComic: null,
        loadNext: null,
      );
      expect(supportsNetworkFavoriteBatch(readOnly), isFalse);
      await addComicsToNetworkFavorite(
        data: single,
        isLogged: () => true,
        folderId: 'unused',
        comics: [comic('a'), comic('a'), comic('b')],
      );
      expect(calls, [('a', '', true), ('b', '', true)]);
      calls.clear();
      final result = await addComicsToNetworkFavorite(
        data: single,
        isLogged: () => true,
        folderId: '',
        comics: [
          comic('a'),
          const Comic('X', '', 'a', null, null, '', 'other', null, null),
        ],
      );
      expect(calls, isEmpty);
      expect(result.failedCount, 2);
    },
  );

  test(
    'exclusive folders do not move or duplicate existing favorites',
    () async {
      final writes = <String>[];
      final items = <String, List<String>?>{
        'new': [],
        'same': ['target'],
        'elsewhere': ['before'],
        'unknown': null,
      };
      var logged = true;
      final exclusive = FavoriteData(
        key: 'source',
        title: 'Source',
        multiFolder: true,
        loadComic: null,
        loadNext: null,
        singleFolderForSingleComic: true,
        loadFolders: ([id]) async {
          if (id == 'switch') logged = false;
          return Res({'target': 'Folder'}, subData: items[id]);
        },
        addOrDelFavorite: (id, folder, adding, _) async {
          writes.add(id);
          return const Res(true);
        },
      );
      final result = await addComicsToNetworkFavorite(
        data: exclusive,
        isLogged: () => logged,
        folderId: 'target',
        comics: [...items.keys.map(comic), comic('switch'), comic('last')],
      );
      expect(writes, ['new']);
      expect(result.successCount, 1);
      expect(result.alreadyAddedCount, 1);
      expect(result.failedCount, 2);
      expect(result.requiresLoginCount, 2);
    },
  );

  test(
    'login expiration stops the rest of a batch even before logout is published',
    () async {
      final calls = <String>[];
      final result = await addComicsToNetworkFavorite(
        data: data((id) async {
          calls.add(id);
          return const Res.error('Login expired and re-login failed');
        }),
        isLogged: () => true,
        folderId: 'target',
        comics: [comic('a'), comic('b')],
      );
      expect(calls, ['a']);
      expect(result.requiresLoginCount, 2);
    },
  );
  for (final switchAt in ['never', 'confirm', 'result']) {
    testWidgets(
      'default folder confirmation and result details, switch account: $switchAt',
      (tester) async {
        final writes = <String>[];
        final source = _Source(
          FavoriteData(
            key: 'source',
            title: 'Example',
            multiFolder: false,
            loadComic: null,
            loadNext: null,
            addOrDelFavorite: (id, folder, adding, _) async {
              writes.add(id);
              return id == 'B'
                  ? const Res.error('Blocked by source')
                  : const Res(true);
            },
          ),
        );
        configureComicSourceRegistry(
          all: () => [source],
          find: (_) => source,
          fromIntKey: (_) => source,
          isEmpty: () => false,
        );
        Set<Comic>? done;
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () async {
                    done = await showNetworkFavoriteBatchDialog(
                      context,
                      source: source,
                      comics: [comic('A'), comic('B')],
                      isCurrent: () => true,
                    );
                  },
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        );
        Future<void> tap(String text) async {
          await tester.tap(find.text(text));
          await tester.pumpAndSettle();
        }

        await tap('Open');
        await tap('Cancel');
        expect(done, isEmpty);
        expect(writes, isEmpty);
        await tap('Open');
        if (switchAt == 'confirm') source.accountRevision++;
        await tap('Add');
        if (switchAt == 'confirm') {
          expect(writes, isEmpty);
          expect(find.text('Please login first'), findsNWidgets(2));
        } else {
          expect(writes, ['A', 'B']);
          expect(find.text('Blocked by source'), findsOneWidget);
          expect(find.text('B'), findsOneWidget);
        }
        if (switchAt == 'result') source.accountRevision++;
        await tap('OK');
        expect(done, switchAt == 'never' ? equals({comic('A')}) : isEmpty);
      },
    );
  }

  test('adds selected comics one by one and preserves order', () async {
    final calls = <String>[];
    final result = await addComicsToNetworkFavorite(
      data: data((id) async {
        calls.add(id);
        return const Res(true);
      }),
      isLogged: () => true,
      folderId: 'folder',
      comics: [comic('a'), comic('b')],
    );

    expect(calls, ['a', 'b']);
    expect(result.successCount, 2);
    expect(result.failedCount, 0);
  });

  test('keeps partial failure in the result', () async {
    final result = await addComicsToNetworkFavorite(
      data: data(
        (id) async => id == 'b' ? const Res.error('failed') : const Res(true),
      ),
      isLogged: () => true,
      folderId: 'folder',
      comics: [comic('a'), comic('b'), comic('c')],
    );

    expect(result.successCount, 2);
    expect(result.failedCount, 1);
    expect(result.items[1].comic.id, 'b');
  });

  test('marks all items as requiring login without calling source', () async {
    var calls = 0;
    final result = await addComicsToNetworkFavorite(
      data: data((_) async {
        calls++;
        return const Res(true);
      }),
      isLogged: () => false,
      folderId: 'folder',
      comics: [comic('a'), comic('b')],
    );

    expect(calls, 0);
    expect(result.requiresLoginCount, 2);
  });

  test('stops when selection is no longer current', () async {
    var current = true;
    final calls = <String>[];
    final result = await addComicsToNetworkFavorite(
      data: data((id) async {
        calls.add(id);
        current = false;
        return const Res(true);
      }),
      isLogged: () => true,
      folderId: 'folder',
      comics: [comic('a'), comic('b')],
      isCurrent: () => current,
    );

    expect(calls, ['a']);
    expect(result.successCount, 1);
  });
}

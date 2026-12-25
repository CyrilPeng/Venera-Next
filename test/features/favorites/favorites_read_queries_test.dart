import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:venera_next/features/favorites/favorite_models.dart';
import 'package:venera_next/features/favorites/favorites_read_queries.dart';
import 'package:venera_next/features/favorites/favorites_repository.dart';
import 'package:venera_next/foundation/comic_type.dart';

import '../../support/sqlite_test_environment.dart';

void main() {
  final skip = sqliteTestAvailable()
      ? false
      : 'sqlite3 native library is unavailable';
  late Directory directory;
  late String path;

  setUp(() {
    directory = Directory.systemTemp.createTempSync('favorites-read-queries-');
    path = '${directory.path}/local_favorite.db';
  });
  tearDown(() => directory.deleteSync(recursive: true));

  FavoriteItem item(String id, {ComicType type = ComicType.local}) =>
      FavoriteItem(
        id: id,
        name: 'Comic $id',
        coverPath: 'cover-$id.jpg',
        author: 'Author',
        type: type,
        tags: ['tag'],
      );

  void seed(void Function(FavoritesRepository repository) build) {
    final db = sqlite3.open(path);
    try {
      final repository = FavoritesRepository(db)
        ..initializeMetadata()
        ..initializeHierarchy();
      build(repository);
    } finally {
      db.dispose();
    }
  }

  void add(
    FavoritesRepository repository,
    String folder,
    FavoriteItem comic, {
    bool append = true,
  }) => repository.addComic(folder, comic, translatedTags: '', append: append);

  test(
    'identity counts aggregate references across folders and types',
    () async {
      final shared = item('shared');
      final unique = item('unique');
      final otherType = item('shared', type: const ComicType(17));
      seed((repository) {
        for (final folder in ['a', 'b', 'empty']) {
          repository.createFolder(folder);
        }
        add(repository, 'a', shared);
        add(repository, 'b', shared);
        add(repository, 'a', unique);
        add(repository, 'a', otherType);
      });

      final counts = await FavoritesReadQueries.identityCounts([
        'a',
        'b',
        'empty',
      ], path);
      expect(counts, {
        ('shared', ComicType.local.value): 2,
        ('unique', ComicType.local.value): 1,
        ('shared', 17): 1,
      });
      expect(await FavoritesReadQueries.identityCounts([], path), isEmpty);
    },
    skip: skip,
  );

  test('folder comics keep display order and stored fields', () async {
    final first = item('first');
    final second = item('second');
    seed((repository) {
      repository.createFolder('folder');
      add(repository, 'folder', first);
      add(repository, 'folder', second, append: false);
    });

    final comics = await FavoritesReadQueries.folderComics('folder', path);
    expect(comics.map((comic) => comic.id), ['second', 'first']);
    expect(comics.first.name, 'Comic second');
    expect(comics.first.author, 'Author');
    expect(comics.first.coverPath, 'cover-second.jpg');
    expect(comics.first.tags, ['tag']);
    expect(comics.first.time, second.time);
  }, skip: skip);

  test('all comics deduplicate identities shared across folders', () async {
    final shared = item('shared');
    final unique = item('unique');
    final otherType = item('shared', type: const ComicType(17));
    seed((repository) {
      repository.createFolder('a');
      repository.createFolder('b');
      add(repository, 'a', shared);
      add(repository, 'b', shared);
      add(repository, 'b', unique);
      add(repository, 'a', otherType);
    });

    final comics = await FavoritesReadQueries.allComics(['a', 'b'], path);
    expect(
      comics.map((comic) => (comic.id, comic.type.value)),
      unorderedEquals([
        ('shared', ComicType.local.value),
        ('unique', ComicType.local.value),
        ('shared', 17),
      ]),
    );
    expect(await FavoritesReadQueries.allComics([], path), isEmpty);
  }, skip: skip);

  test(
    'reads coexist with an open writer and leave the file untouched',
    () async {
      final db = sqlite3.open(path);
      try {
        final repository = FavoritesRepository(db)
          ..initializeMetadata()
          ..initializeHierarchy();
        repository.createFolder('a');
        add(repository, 'a', item('one'));
        final before = File(path).readAsBytesSync();
        expect(await FavoritesReadQueries.identityCounts(['a'], path), {
          ('one', ComicType.local.value): 1,
        });
        expect(
          (await FavoritesReadQueries.folderComics('a', path)).single.id,
          'one',
        );
        expect(
          (await FavoritesReadQueries.allComics(['a'], path)).single.id,
          'one',
        );
        expect(File(path).readAsBytesSync(), before);
      } finally {
        db.dispose();
      }
    },
    skip: skip,
  );

  test('a missing database surfaces the open failure', () async {
    await expectLater(
      FavoritesReadQueries.folderComics('a', path),
      throwsA(isA<SqliteException>()),
    );
    expect(File(path).existsSync(), isFalse);
  }, skip: skip);
}

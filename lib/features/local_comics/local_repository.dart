import 'dart:convert';
import 'package:venera_next/foundation/sqlite_transaction.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:venera_next/foundation/comic_type.dart';
import 'local_comic_model.dart';
import 'local_comic_row.dart';
import 'local_sort_type.dart';

/// A persisted page conversion; null fields mark an already natural-sorted book.
class LocalPageMigration {
  const LocalPageMigration(this.historyTime, this.oldPage, this.newPage);

  final int? historyTime;
  final int? oldPage;
  final int? newPage;
}

/// Local comic persistence on a caller-owned connection.
class LocalRepository {
  LocalRepository(this.db);
  final Database db;
  void initialize() => runSqliteTransaction(db, () {
    db.execute('''
      CREATE TABLE IF NOT EXISTS comics (
        id TEXT NOT NULL,
        title TEXT NOT NULL,
        subtitle TEXT NOT NULL,
        tags TEXT NOT NULL,
        directory TEXT NOT NULL,
        chapters TEXT NOT NULL,
        cover TEXT NOT NULL,
        comic_type INTEGER NOT NULL,
        downloadedChapters TEXT NOT NULL,
        created_at INTEGER,
        incomplete_pages TEXT NOT NULL DEFAULT '{}',
        PRIMARY KEY (id, comic_type)
      );
    ''');
    if (!db
        .select('PRAGMA table_info(comics)')
        .any((row) => row['name'] == 'incomplete_pages')) {
      db.execute(
        "ALTER TABLE comics ADD COLUMN incomplete_pages TEXT NOT NULL DEFAULT '{}'",
      );
    }
    db.execute('''
      CREATE TABLE IF NOT EXISTS natural_sort_migration (
        id TEXT NOT NULL,
        comic_type INTEGER NOT NULL,
        history_time INTEGER,
        old_page INTEGER,
        new_page INTEGER,
        PRIMARY KEY (id, comic_type)
      );
    ''');
    if (db
        .select(
          "SELECT 1 FROM sqlite_master WHERE type='table' AND name='subtitle_owners'",
        )
        .isEmpty) {
      db.execute(
        'CREATE TABLE subtitle_owners (book TEXT PRIMARY KEY, owner TEXT NOT NULL UNIQUE DEFAULT (lower(hex(randomblob(16)))), legacy INTEGER NOT NULL DEFAULT 0)',
      );
      db.execute(
        'INSERT INTO subtitle_owners (book,legacy) SELECT id,1 FROM comics WHERE comic_type=?',
        [ComicType.local.value],
      );
    }
    db.execute(
      'CREATE TABLE IF NOT EXISTS subtitle_chapters ('
      'book TEXT NOT NULL, chapter TEXT NOT NULL, token TEXT NOT NULL, '
      'acbf BLOB NOT NULL, manifest BLOB, choices TEXT NOT NULL, fingerprints TEXT, PRIMARY KEY(book,chapter))',
    );
  });

  ({String key, bool legacy})? subtitleOwner(String book) {
    final row = db.select(
      'SELECT owner,legacy FROM subtitle_owners WHERE book=?',
      [book],
    ).firstOrNull;
    return row == null
        ? null
        : (key: row['owner'] as String, legacy: row['legacy'] == 1);
  }

  LocalPageMigration? findPageMigration(String id, ComicType type) {
    final rows = db.select(
      'SELECT history_time, old_page, new_page FROM natural_sort_migration WHERE id = ? AND comic_type = ?',
      [id, type.value],
    );
    if (rows.isEmpty) return null;
    final row = rows.single;
    return LocalPageMigration(
      row['history_time'] as int?,
      row['old_page'] as int?,
      row['new_page'] as int?,
    );
  }

  /// The first persisted mapping wins, including a new-import marker inserted
  /// while the caller was asynchronously enumerating images.
  LocalPageMigration recordPageMigration(
    String id,
    ComicType type,
    LocalPageMigration migration,
  ) => runSqliteTransaction(db, () {
    db.execute(
      'INSERT INTO natural_sort_migration (id, comic_type, history_time, old_page, new_page) VALUES (?, ?, ?, ?, ?) ON CONFLICT(id, comic_type) DO NOTHING',
      [
        id,
        type.value,
        migration.historyTime,
        migration.oldPage,
        migration.newPage,
      ],
    );
    return findPageMigration(id, type)!;
  });

  String findValidId(
    ComicType type, {
    Iterable<String> reservedIds = const [],
  }) {
    var highest = BigInt.zero;
    final ids = db
        .select('SELECT id FROM comics WHERE comic_type = ?', [type.value])
        .map((row) => row['id'] as String);
    for (final id in ids.followedBy(reservedIds)) {
      if (!RegExp(r'^[0-9]+$').hasMatch(id)) continue;
      final value = BigInt.parse(id);
      if (value > highest) highest = value;
    }
    return (highest + BigInt.one).toString();
  }

  void add(LocalComic comic, [String? id]) => runSqliteTransaction(db, () {
    final targetId = id ?? comic.id;
    final old = find(targetId, comic.comicType);
    if (comic.comicType == ComicType.local) {
      db.execute('INSERT OR IGNORE INTO subtitle_owners (book) VALUES (?)', [
        targetId,
      ]);
    }
    if (old == null) {
      db.execute(
        'INSERT OR REPLACE INTO natural_sort_migration (id, comic_type) VALUES (?, ?)',
        [targetId, comic.comicType.value],
      );
    }
    final downloaded = [
      ...comic.downloadedChapters,
      ...?old?.downloadedChapters,
    ];
    final incomplete = {...?old?.incompleteChapters};
    for (final chapter
        in comic.chapters == null ? [''] : comic.downloadedChapters) {
      incomplete.remove(chapter);
    }
    incomplete.addAll(comic.incompleteChapters);
    db.execute(
      'INSERT OR REPLACE INTO comics (id, title, subtitle, tags, directory, chapters, cover, comic_type, downloadedChapters, created_at, incomplete_pages) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);',
      [
        targetId,
        comic.title,
        comic.subtitle,
        jsonEncode(comic.tags),
        comic.directory,
        jsonEncode(comic.chapters),
        comic.cover,
        comic.comicType.value,
        jsonEncode(downloaded),
        comic.createdAt.millisecondsSinceEpoch,
        jsonEncode({
          for (final entry in incomplete.entries)
            entry.key: entry.value.toJson(),
        }),
      ],
    );
  });

  void remove(String id, ComicType type) =>
      runSqliteTransaction(db, () => _remove(id, type));

  void removeAll(Iterable<LocalComic> comics) => runSqliteTransaction(db, () {
    for (final comic in comics) {
      _remove(comic.id, comic.comicType);
    }
  });

  /// Read the current stored chapters so stale UI models cannot discard a
  /// chapter downloaded after the page was opened.
  void removeChapters(String id, ComicType type, List<String> chapters) {
    if (chapters.isEmpty) return;
    final selected = chapters.toSet();
    runSqliteTransaction(db, () {
      final comic = find(id, type);
      if (comic == null) return;
      final remaining = comic.downloadedChapters
          .where((chapter) => !selected.contains(chapter))
          .toList();
      if (remaining.isEmpty) {
        _remove(id, type);
      } else {
        if (type == ComicType.local) {
          for (final chapter in selected) {
            db.execute(
              'DELETE FROM subtitle_chapters WHERE book=(SELECT owner FROM subtitle_owners WHERE book=?) AND chapter=?',
              [id, chapter],
            );
          }
        }
        db.execute(
          'UPDATE comics SET downloadedChapters = ?, incomplete_pages = ? WHERE id = ? AND comic_type = ?',
          [
            jsonEncode(remaining),
            jsonEncode({
              for (final entry in comic.incompleteChapters.entries)
                if (!selected.contains(entry.key))
                  entry.key: entry.value.toJson(),
            }),
            id,
            type.value,
          ],
        );
      }
    });
  }

  void _remove(String id, ComicType type) {
    if (type == ComicType.local) {
      db.execute(
        'DELETE FROM subtitle_chapters WHERE book=(SELECT owner FROM subtitle_owners WHERE book=?)',
        [id],
      );
      db.execute('DELETE FROM subtitle_owners WHERE book=?', [id]);
    }
    db.execute(
      'DELETE FROM natural_sort_migration WHERE id = ? AND comic_type = ?',
      [id, type.value],
    );
    db.execute('DELETE FROM comics WHERE id = ? AND comic_type = ?', [
      id,
      type.value,
    ]);
  }

  /// Detect record/ownership changes while filesystem staging awaits I/O.
  String deletionSnapshot() => jsonEncode(
    db
        .select(
          'SELECT id, comic_type, directory, downloadedChapters, incomplete_pages FROM comics ORDER BY id, comic_type',
        )
        .map(
          (row) => [
            row['id'],
            row['comic_type'],
            row['directory'],
            row['downloadedChapters'],
            row['incomplete_pages'],
          ],
        )
        .toList(),
  );

  /// Directory ownership does not require decoding display/reading metadata.
  List<String> directoryReferences({
    (String, ComicType)? excluding,
    Iterable<(String, ComicType)> excludingMany = const [],
  }) {
    final excluded = {
      if (excluding != null) (excluding.$1, excluding.$2.value),
      for (final identity in excludingMany) (identity.$1, identity.$2.value),
    };
    return [
      for (final row in db.select(
        'SELECT id, comic_type, directory FROM comics',
      ))
        if (!excluded.contains((row['id'], row['comic_type'])))
          row['directory'] as String,
    ];
  }

  List<List<Object?>> directoryBindings() => [
    for (final row in db.select(
      'SELECT id, comic_type, directory FROM comics ORDER BY id, comic_type',
    ))
      [row['id'], row['comic_type'], row['directory']],
  ];

  void replaceDirectory(
    String id,
    ComicType type,
    String before,
    String after,
  ) {
    db.execute(
      'UPDATE comics SET directory = ? WHERE id = ? AND comic_type = ? AND directory = ?',
      [after, id, type.value, before],
    );
    if (db.updatedRows != 1) {
      throw StateError('Comic directory changed during relocation');
    }
  }

  List<LocalComic> getComics(LocalSortType sortType) {
    var res = db.select('''
      SELECT * FROM comics
      ORDER BY
        ${sortType.value == 'name' ? 'title' : 'created_at'}
        ${sortType.value == 'time_asc' ? 'ASC' : 'DESC'}
      ;
    ''');
    return res.map((row) => localComicFromRow(row)).toList();
  }

  LocalComic? find(String id, ComicType comicType) {
    final res = db.select(
      'SELECT * FROM comics WHERE id = ? AND comic_type = ?;',
      [id, comicType.value],
    );
    if (res.isEmpty) {
      return null;
    }
    return localComicFromRow(res.first);
  }

  List<LocalComic> findByDirectory(String directory) => db
      .select('SELECT * FROM comics WHERE directory = ?', [directory])
      .map(localComicFromRow)
      .toList();

  List<LocalComic> getRecent() {
    final res = db.select('''
      SELECT * FROM comics
      ORDER BY created_at DESC
      LIMIT 20;
    ''');
    return res.map((row) => localComicFromRow(row)).toList();
  }

  int get count {
    final res = db.select('''
      SELECT COUNT(*) AS total FROM comics;
    ''');
    return res.first['total'] as int;
  }

  LocalComic? findByName(String name) {
    final res = db.select(
      '''
      SELECT * FROM comics
      WHERE title = ? OR directory = ?;
    ''',
      [name, name],
    );
    if (res.isEmpty) {
      return null;
    }
    return localComicFromRow(res.first);
  }

  List<LocalComic> search(String keyword) {
    final res = db.select(
      '''
      SELECT * FROM comics
      WHERE title LIKE ? OR tags LIKE ? OR subtitle LIKE ?
      ORDER BY created_at DESC;
    ''',
      ['%$keyword%', '%$keyword%', '%$keyword%'],
    );
    return res.map((row) => localComicFromRow(row)).toList();
  }
}

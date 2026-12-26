import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:sqlite3/sqlite3.dart';
import 'package:uuid/uuid.dart';

import 'binding.dart';
import 'document.dart';

class SubtitleRevision {
  const SubtitleRevision(
    this.acbf,
    this.manifest,
    this.choices,
    this.token, [
    this.fingerprints = const {},
  ]);
  final Uint8List acbf;
  final Uint8List? manifest;
  final Map<String, SubtitleChoice> choices;
  final String? token;
  final Map<String, SubtitleFingerprint> fingerprints;

  SubtitleDocument parse() => SubtitleDocument.parse(acbf, manifest: manifest);
}

class SubtitleStore {
  const SubtitleStore(this.path);
  final String path;

  T _withDatabase<T>(T Function(Database) action, {bool readOnly = false}) {
    final database = sqlite3.open(
      path,
      mode: readOnly ? OpenMode.readOnly : OpenMode.readWrite,
    );
    try {
      database.execute('PRAGMA busy_timeout=5000');
      return action(database);
    } finally {
      database.dispose();
    }
  }

  List<String> chapters(String book) => !File(path).existsSync()
      ? []
      : _withDatabase(
          (db) => [
            for (final row in db.select(
              'SELECT chapter FROM subtitle_chapters WHERE book=?',
              [book],
            ))
              row['chapter'] as String,
          ],
          readOnly: true,
        );

  SubtitleRevision? read(String book, String chapter) {
    if (!File(path).existsSync()) return null;
    return _withDatabase((db) {
      final row = db.select(
        'SELECT * FROM subtitle_chapters WHERE book=? AND chapter=?',
        [book, chapter],
      ).firstOrNull;
      if (row == null) return null;
      final saved = jsonDecode(row['choices'] as String) as Map;
      final encoded = row.keys.contains('fingerprints')
          ? row['fingerprints'] as String?
          : null;
      final fingerprints = encoded == null ? {} : jsonDecode(encoded) as Map;
      return SubtitleRevision(
        row['acbf'] as Uint8List,
        row['manifest'] as Uint8List?,
        {
          for (final entry in saved.entries)
            entry.key as String: (
              path: entry.value[0] as String,
              digest: entry.value[1] as String,
            ),
        },
        row['token'] as String,
        {
          for (final entry in fingerprints.entries)
            entry.key as String: (
              digest: entry.value[0] as String,
              size: entry.value[1] as int,
              modified: entry.value[2] as int,
              changed: entry.value[3] as int,
            ),
        },
      );
    }, readOnly: true);
  }

  String _encodeFingerprints(Map<String, SubtitleFingerprint> values) =>
      jsonEncode({
        for (final entry in values.entries)
          entry.key: [
            entry.value.digest,
            entry.value.size,
            entry.value.modified,
            entry.value.changed,
          ],
      });

  void cacheScan(
    String book,
    String chapter,
    String token,
    Map<String, SubtitleFingerprint> fingerprints,
  ) {
    _withDatabase(
      (db) => db.execute(
        'UPDATE subtitle_chapters SET fingerprints=? WHERE book=? AND chapter=? AND token=?',
        [_encodeFingerprints(fingerprints), book, chapter, token],
      ),
    );
  }

  void replace(
    String book,
    String chapter,
    String? expected,
    SubtitleRevision? revision,
  ) {
    final choices = jsonEncode({
      for (final entry
          in (revision?.choices ?? <String, SubtitleChoice>{}).entries)
        entry.key: [entry.value.path, entry.value.digest],
    });
    _withDatabase((db) {
      db.execute('BEGIN IMMEDIATE');
      try {
        if (db.select('SELECT 1 FROM subtitle_owners WHERE owner=?', [
          book,
        ]).isEmpty) {
          throw StateError('The original book is no longer in the library.');
        }
        final current = db.select(
          'SELECT token FROM subtitle_chapters WHERE book=? AND chapter=?',
          [book, chapter],
        ).firstOrNull;
        if (current?['token'] != expected) {
          throw StateError('Subtitle revision changed. Reopen the chapter.');
        }
        if (revision == null) {
          db.execute(
            'DELETE FROM subtitle_chapters WHERE book=? AND chapter=?',
            [book, chapter],
          );
        } else {
          db.execute(
            'INSERT OR REPLACE INTO subtitle_chapters (book,chapter,token,acbf,manifest,choices,fingerprints) VALUES (?,?,?,?,?,?,?)',
            [
              book,
              chapter,
              const Uuid().v4(),
              revision.acbf,
              revision.manifest,
              choices,
              _encodeFingerprints(revision.fingerprints),
            ],
          );
        }
        db.execute('COMMIT');
      } catch (_) {
        db.execute('ROLLBACK');
        rethrow;
      }
    });
  }
}

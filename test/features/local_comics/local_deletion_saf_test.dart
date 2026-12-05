import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:venera_next/features/local_comics/local_deletion_journal.dart';
import 'package:venera_next/foundation/sqlite_transaction.dart';
import 'package:venera_saf/src/backend.dart';
import 'package:venera_saf/venera_saf.dart';

const _library = 'android://primary:漫画/授权根';
const _book = '$_library/书籍';

final class _DirectoryBackend extends SafBackend {
  final directories = <String>{_library, _book, '$_book/章节'};
  final renamed = <(String, String)>[];
  final deleted = <String>[];
  bool refuseRename = false;
  bool refuseDelete = false;

  @override
  Map<String, dynamic> invoke(Map<String, dynamic> request) {
    final path = request['path'] as String;
    if (path != _library && !path.startsWith('$_library/')) {
      throw FileSystemException('No directory permission', path);
    }
    switch (request['op']) {
      case 'stat':
        return {
          'type': directories.contains(path) ? 'directory' : 'notFound',
          'identity': path,
        };
      case 'rename':
        if (refuseRename) {
          throw FileSystemException('Provider cannot rename', path);
        }
        final target = request['target'] as String;
        if (!directories.contains(path) || directories.contains(target)) {
          throw FileSystemException('Invalid rename', path);
        }
        final moving = directories
            .where((value) => value == path || value.startsWith('$path/'))
            .toList();
        directories.removeAll(moving);
        directories.addAll(
          moving.map((value) => '$target${value.substring(path.length)}'),
        );
        renamed.add((path, target));
        return {};
      case 'delete':
        if (refuseDelete) {
          throw FileSystemException('Provider cannot delete', path);
        }
        directories.removeWhere(
          (value) => value == path || value.startsWith('$path/'),
        );
        deleted.add(path);
        return {};
      default:
        throw StateError('Unexpected operation ${request['op']}');
    }
  }

  @override
  RandomAccessFile openSync(String path, FileMode mode) =>
      throw StateError('Deletion must not read file contents');
}

void main() {
  late Database database;
  late _DirectoryBackend backend;
  late SafBackend previousBackend;

  setUp(() {
    database = sqlite3.openInMemory();
    database.execute(
      'CREATE TABLE records(id INTEGER); INSERT INTO records VALUES(1);',
    );
    backend = _DirectoryBackend();
    previousBackend = setSafBackendForTesting(backend);
  });
  tearDown(() {
    setSafBackendForTesting(previousBackend);
    database.dispose();
  });

  Future<void> withStorage(
    Future<void> Function(LocalDeletionJournal journal) run,
  ) => IOOverrides.runWithIOOverrides(() async {
    final journal = LocalDeletionJournal(
      database,
      exists: (path) => Directory(path).exists(),
    )..initialize();
    await run(journal);
  }, SafIOOverrides(enabled: true));

  Future<void> commit(void Function() mark) async {
    runSqliteTransaction(database, () {
      database.execute('DELETE FROM records');
      mark();
    });
  }

  test('SAF deletion stages and removes files with their original scheme', () {
    return withStorage((journal) async {
      await journal.run([Directory(_book), Directory('$_book/章节')], commit);
      expect(backend.directories, {_library});
      expect(backend.renamed, hasLength(1));
      expect(backend.renamed.single.$1, _book);
      expect(
        backend.renamed.single.$2,
        startsWith('$_library/.venera-delete-'),
      );
      expect(backend.deleted, [backend.renamed.single.$2]);
      expect(database.select('SELECT * FROM records'), isEmpty);
      expect(database.select('SELECT * FROM local_deletion_journal'), isEmpty);
    });
  });

  test('SAF transaction failure restores the book and every chapter', () {
    return withStorage((journal) async {
      await expectLater(
        journal.run([Directory(_book)], (mark) async {
          runSqliteTransaction(database, () {
            database.execute('DELETE FROM records');
            mark();
            throw StateError('Database failure');
          });
        }),
        throwsStateError,
      );
      expect(backend.directories, {_library, _book, '$_book/章节'});
      expect(backend.renamed, hasLength(2));
      expect(backend.renamed.last.$2, _book);
      expect(backend.deleted, isEmpty);
      expect(database.select('SELECT * FROM records'), hasLength(1));
      expect(database.select('SELECT * FROM local_deletion_journal'), isEmpty);
    });
  });

  test('SAF cleanup retry preserves a newly created book at the old path', () {
    return withStorage((journal) async {
      backend.refuseDelete = true;
      await expectLater(
        journal.run([Directory(_book)], commit),
        throwsA(isA<FileSystemException>()),
      );
      final pending = database.select('SELECT * FROM local_deletion_journal');
      expect(pending, hasLength(1));
      expect(pending.single['committed'], 1);
      backend.directories.addAll({_book, '$_book/新章节'});
      backend.refuseDelete = false;
      await journal.recover();
      expect(backend.directories, {_library, _book, '$_book/新章节'});
      expect(database.select('SELECT * FROM local_deletion_journal'), isEmpty);
    });
  });

  test('a provider that refuses rename keeps the book and database record', () {
    return withStorage((journal) async {
      backend.refuseRename = true;
      await expectLater(
        journal.run([Directory(_book)], commit),
        throwsA(isA<FileSystemException>()),
      );
      expect(backend.directories, {_library, _book, '$_book/章节'});
      expect(database.select('SELECT * FROM records'), hasLength(1));
      expect(database.select('SELECT * FROM local_deletion_journal'), isEmpty);
    });
  });

  test('a SAF recovery entry cannot designate another grant', () {
    return withStorage((journal) async {
      database.execute(
        'INSERT INTO local_deletion_journal(original_path,quarantine_path,committed) VALUES(?,?,1)',
        [_book, 'android://secondary:漫画/授权根/.venera-delete-other'],
      );
      await expectLater(journal.recover(), throwsStateError);
      expect(backend.deleted, isEmpty);
      expect(backend.directories, {_library, _book, '$_book/章节'});
      expect(
        database.select('SELECT * FROM local_deletion_journal'),
        hasLength(1),
      );
    });
  });
}

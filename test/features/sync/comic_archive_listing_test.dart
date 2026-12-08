import 'dart:async';
import 'dart:io' as io;

import 'package:flutter_test/flutter_test.dart';
import 'package:venera_next/features/local_comics/local.dart';
import 'package:venera_next/features/sync/comic_backup.dart';
import 'package:venera_next/foundation/app.dart';
import 'package:venera_next/foundation/comic_type.dart';

import 'support/comic_archive_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late io.Directory cacheRoot;
  setUpAll(() async {
    cacheRoot = await io.Directory.systemTemp.createTemp(
      'archive-listing-cache-',
    );
    final parent = await io.Directory.systemTemp.resolveSymbolicLinks();
    final target = await cacheRoot.resolveSymbolicLinks();
    expect(
      target.toLowerCase(),
      startsWith('${parent.toLowerCase()}${io.Platform.pathSeparator}'),
    );
    App.cachePath = cacheRoot.path;
  });
  tearDownAll(() => _deleteFixtureDirectory(cacheRoot));

  test(
    'successful listings are immutable and reusable for two minutes',
    () async {
      var now = DateTime(2026, 12, 8);
      final ops = ArchiveListingFakeOps()
        ..files = [
          archiveFixtureFile('a.cbz'),
          archiveFixtureFile('notes.txt'),
        ];
      final manager = ComicBackupManager(
        operations: ops,
        readConfig: archiveFixtureConfig,
        now: () => now,
      );
      final listing = (await manager.refreshListing()).data;
      expect(listing.files.map((file) => file.name), ['a.cbz']);
      expect(() => listing.files.clear(), throwsUnsupportedError);
      ops.files.clear();
      expect(manager.cachedListing(), same(listing));
      expect(ops.listCalls, 1);
      now = now.add(const Duration(seconds: 119));
      expect(manager.cachedListing(), same(listing));
      now = now.add(const Duration(seconds: 1));
      expect(manager.cachedListing(), isNull);
    },
  );

  test('a clock rollback expires a listing instead of extending it', () async {
    var now = DateTime(2026, 12, 8);
    final manager = ComicBackupManager(
      operations: ArchiveListingFakeOps(),
      readConfig: archiveFixtureConfig,
      now: () => now,
    );
    await manager.refreshListing();
    now = now.subtract(const Duration(seconds: 1));
    expect(manager.cachedListing(), isNull);
  });

  for (final changed in ['url', 'user', 'password', 'directory']) {
    test(
      '$changed isolates cached names and invalidates old action contexts',
      () async {
        var config = archiveFixtureConfig();
        final ops = ArchiveListingFakeOps()
          ..files = [archiveFixtureFile('a.cbz')];
        final manager = ComicBackupManager(
          operations: ops,
          readConfig: () => config,
        );
        final original = (await manager.refreshListing()).data;
        config = archiveFixtureConfig(
          url: changed == 'url' ? 'https://other.example.invalid' : config.url,
          user: changed == 'user' ? 'other-user' : config.user,
          pass: changed == 'password' ? 'other-password' : config.pass,
          path: changed == 'directory' ? '/other/' : config.remotePath,
        );
        expect(manager.cachedListing(), isNull);
        expect(manager.isListingCurrent(original), isFalse);
        expect(
          (await manager.deleteBackup(
            original.files.single,
            listing: original,
          )).error,
          isTrue,
        );
        final restore = manager.createRestoreBatch(
          original.files,
          listing: original,
        );
        await restore.run();
        expect(restore.items.single.state.name, 'failed');
        expect(restore.items.single.canRetry, isFalse);
        restore.dispose();
        expect(ops.deleteCalls, 0);
        expect(ops.downloadCalls, 0);
        config = archiveFixtureConfig();
        expect(manager.cachedListing(), isNull);
      },
    );
  }

  test('concurrent readers join one request', () async {
    final gate = Completer<List<BackupFile>>();
    final ops = ArchiveListingFakeOps()..onList = (_) => gate.future;
    final manager = ComicBackupManager(
      operations: ops,
      readConfig: archiveFixtureConfig,
    );
    final first = manager.refreshListing();
    final second = manager.refreshListing();
    expect(second, same(first));
    expect(ops.listCalls, 1);
    gate.complete([archiveFixtureFile('a.cbz')]);
    expect((await first).data, same((await second).data));
    expect(manager.cachedListing()!.files.single.name, 'a.cbz');
  });

  for (final finishOldFirst in [true, false]) {
    test(
      'configuration race never publishes the old account: oldFirst=$finishOldFirst',
      () async {
        var config = archiveFixtureConfig(path: '/old/');
        final old = Completer<List<BackupFile>>();
        final fresh = Completer<List<BackupFile>>();
        final ops = ArchiveListingFakeOps()
          ..onList = (config) =>
              config.remotePath == '/old/' ? old.future : fresh.future;
        final manager = ComicBackupManager(
          operations: ops,
          readConfig: () => config,
        );
        final oldRequest = manager.refreshListing();
        config = archiveFixtureConfig(path: '/new/');
        final newRequest = manager.refreshListing();
        if (finishOldFirst) {
          old.complete([archiveFixtureFile('old.cbz')]);
          expect((await oldRequest).error, isTrue);
          expect(manager.refreshListing(), same(newRequest));
        }
        fresh.complete([archiveFixtureFile('new.cbz')]);
        expect((await newRequest).success, isTrue);
        if (!finishOldFirst) {
          old.complete([archiveFixtureFile('old.cbz')]);
          expect((await oldRequest).error, isTrue);
        }
        expect(manager.cachedListing()!.files.single.name, 'new.cbz');
        expect(ops.listCalls, 2);
      },
    );
  }

  test(
    'failed refresh retains the successful snapshot and its error cause',
    () async {
      final ops = ArchiveListingFakeOps()
        ..files = [archiveFixtureFile('a.cbz')];
      final manager = ComicBackupManager(
        operations: ops,
        readConfig: archiveFixtureConfig,
      );
      final original = (await manager.refreshListing()).data;
      final cause = StateError('offline');
      ops.onList = (_) async => throw cause;
      final result = await manager.refreshListing();
      expect(result.failure!.cause, same(cause));
      expect(manager.cachedListing(), same(original));
      expect((await manager.listBackups()).failure!.cause, same(cause));
    },
  );

  test(
    'delete and late listing completion cannot restore invalidated names',
    () async {
      final file = archiveFixtureFile('a.cbz');
      final ops = ArchiveListingFakeOps()..files = [file];
      final manager = ComicBackupManager(
        operations: ops,
        readConfig: archiveFixtureConfig,
      );
      final listing = (await manager.refreshListing()).data;
      final listingGate = Completer<List<BackupFile>>();
      final deleteGate = Completer<void>();
      ops.onList = (_) => listingGate.future;
      ops.onDelete = () => deleteGate.future;
      final late = manager.refreshListing();
      final deleting = manager.deleteBackup(file, listing: listing);
      expect(manager.cachedListing(), isNull);
      deleteGate.complete();
      expect((await deleting).success, isTrue);
      listingGate.complete([file]);
      expect((await late).error, isTrue);
      expect(manager.cachedListing(), isNull);
    },
  );

  test(
    'failed deletion also invalidates possibly changed remote data',
    () async {
      final ops = ArchiveListingFakeOps()
        ..files = [archiveFixtureFile('a.cbz')];
      final manager = ComicBackupManager(
        operations: ops,
        readConfig: archiveFixtureConfig,
      );
      final listing = (await manager.refreshListing()).data;
      ops.onDelete = () async =>
          throw StateError('connection closed after deletion');
      expect((await manager.deleteBackup(listing.files.single)).error, isTrue);
      expect(manager.cachedListing(), isNull);
    },
  );

  for (final fails in [false, true]) {
    test(
      'upload attempts invalidate listings even when completion is uncertain: fails=$fails',
      () async {
        final workspace = await io.Directory.systemTemp.createTemp(
          'archive-listing-upload-',
        );
        final tempRoot = await io.Directory.systemTemp.resolveSymbolicLinks();
        final target = await workspace.resolveSymbolicLinks();
        expect(
          target.toLowerCase(),
          startsWith('${tempRoot.toLowerCase()}${io.Platform.pathSeparator}'),
        );
        final previousCachePath = App.cachePath;
        App.cachePath = workspace.path;
        addTearDown(() async {
          App.cachePath = previousCachePath;
          await _deleteFixtureDirectory(workspace);
        });
        final entered = Completer<void>();
        final finish = Completer<void>();
        final ops = ArchiveListingFakeOps()
          ..onUpload = () {
            entered.complete();
            return finish.future;
          };
        final manager = ComicBackupManager(
          operations: ops,
          readConfig: archiveFixtureConfig,
          exportComic: (_, path) async {
            await io.File(path).writeAsString('fixture');
          },
        );
        await manager.refreshListing();
        final batch = manager.createBackupBatch([
          LocalComic(
            id: 'fixture',
            title: 'Fixture',
            subtitle: '',
            tags: const [],
            directory: workspace.path,
            chapters: null,
            cover: 'cover.jpg',
            comicType: ComicType.local,
            downloadedChapters: const [],
            createdAt: DateTime(2026),
          ),
        ]);
        final running = batch.run();
        await entered.future;
        expect(manager.cachedListing(), isNull);
        if (fails) {
          finish.completeError(StateError('connection lost after upload'));
        } else {
          finish.complete();
        }
        await running;
        expect(batch.items.single.state.name, fails ? 'failed' : 'success');
        expect(manager.cachedListing(), isNull);
        batch.dispose();
      },
    );
  }

  test(
    'oversized directories remain available without retaining a global cache',
    () async {
      final ops = ArchiveListingFakeOps()
        ..files = [
          for (var i = 0; i < 10001; i++) archiveFixtureFile('$i.cbz'),
        ];
      final manager = ComicBackupManager(
        operations: ops,
        readConfig: archiveFixtureConfig,
      );
      expect((await manager.refreshListing()).data.files, hasLength(10001));
      expect(manager.cachedListing(), isNull);
    },
  );
}

Future<void> _deleteFixtureDirectory(io.Directory directory) async {
  final parent = await io.Directory.systemTemp.resolveSymbolicLinks();
  final target = await directory.resolveSymbolicLinks();
  if (!target.toLowerCase().startsWith(
        '${parent.toLowerCase()}${io.Platform.pathSeparator}',
      ) ||
      !target
          .split(io.Platform.pathSeparator)
          .last
          .startsWith('archive-listing-')) {
    throw StateError('Unexpected fixture cleanup path');
  }
  await directory.delete(recursive: true);
}

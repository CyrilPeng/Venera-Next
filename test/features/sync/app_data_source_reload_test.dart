import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:webdav_client/webdav_client.dart' as webdav;
import 'package:venera_next/app_runtime/data_sync.dart';
import 'package:venera_next/app_runtime/data_sync_transfer.dart';
import 'package:venera_next/features/comic_source/comic_source_api.dart';
import 'package:venera_next/features/sync/app_data_archive.dart';
import 'package:venera_next/features/sync/app_data_transfer.dart';
import 'package:venera_next/features/sync/data_sync_commit.dart';
import 'package:venera_next/foundation/app.dart';
import 'package:venera_next/foundation/appdata.dart';

import '../../support/quickjs_test_environment.dart';
import 'support/sync_library.dart';

class _ArchiveClient extends Fake implements webdav.Client {
  _ArchiveClient(this.archive, this.version);
  final File archive;
  final int version;
  final written = <String, Uint8List>{};
  int reads = 0;
  @override
  final c = webdav.WdDio();
  @override
  Future<List<webdav.File>> readDir(
    String path, [
    CancelToken? cancelToken,
  ]) async => [
    webdav.File(name: '1-$version.venera', isDir: false),
    for (final name in written.keys) webdav.File(name: name, isDir: false),
  ];
  @override
  Future<void> write(
    String path,
    Uint8List data, {
    void Function(int, int)? onProgress,
    CancelToken? cancelToken,
  }) async {
    written[path] = data;
  }

  @override
  Future<void> read2File(
    String path,
    String savePath, {
    void Function(int, int)? onProgress,
    CancelToken? cancelToken,
  }) async {
    reads++;
    if (written[path] case final data?) {
      await File(savePath).writeAsBytes(data);
      return;
    }
    await archive.copy(savePath);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  group(
    'application source reload during actual archive import',
    () {
      late Directory root;
      late ComicSourceManager manager;
      setUp(() async {
        root = Directory.systemTemp.createTempSync('app-data-source-reload-');
        addTearDown(() => root.delete(recursive: true));
        await openSyncLibrary(root);
        manager = ComicSourceManager();
      });

      Future<File> snapshot({
        bool duplicate = true,
        bool renamed = false,
        String? badInput,
        int version = 8,
        int page = 5,
      }) async {
        final desktop = Directory(p.join(root.path, 'desktop-$version'))
          ..createSync();
        writeSyncLibrary(
          desktop.path,
          owner: 'desktop',
          newComic: true,
          page: page,
        );
        final sources = Directory(p.join(desktop.path, 'comic_source'))
          ..createSync();
        File(
          p.join(sources.path, renamed ? 'b-copy_manga.js' : 'z-copy_manga.js'),
        ).writeAsStringSync(
          badInput == 'script'
              ? 'not a valid source'
              : syncSourceScript(
                  '2.0.0',
                  key: badInput == 'identity'
                      ? 'different_source'
                      : syncSourceKey,
                ),
        );
        if (duplicate) {
          File(
            p.join(
              sources.path,
              renamed ? 'c-copy_manga.js' : 'a-copy_manga.js',
            ),
          ).writeAsStringSync(syncSourceScript('3.0.0'));
        }
        File(p.join(sources.path, 'copy_manga.data')).writeAsStringSync(
          badInput == 'data'
              ? 'invalid JSON'
              : jsonEncode({'testValue': 'desktop'}),
        );
        final archive = File(p.join(root.path, 'snapshot-$version.venera'));
        await AppDataArchive.create(
          dataPath: desktop.path,
          cachePath: App.cachePath,
          destinationPath: archive.path,
          settingsJson: jsonEncode({
            'settings': {'dataVersion': version},
            'searchHistory': ['desktop'],
          }),
        );
        return archive;
      }

      void expectNoStaging() {
        expect(Directory(App.cachePath).listSync(), isEmpty);
        expect(
          Directory(App.dataPath).listSync().where(
            (file) => p.basename(file.path).startsWith('.app-data-import-'),
          ),
          isEmpty,
        );
      }

      for (final duplicate in [false, true]) {
        test(
          'sync applies new comics and reading progress; duplicate script=$duplicate',
          () async {
            final archive = await snapshot(duplicate: duplicate);
            final contents = ZipDecoder().decodeBytes(
              archive.readAsBytesSync(),
            );
            expect(
              contents.where((file) => file.name.endsWith('.js')),
              hasLength(duplicate ? 2 : 1),
            );
            expect(
              await importSyncAppData(archive, checkActive: () {}),
              DataSyncCommitState.applied,
            );
            expectLibrary('desktop', newComic: true);
            expect(manager.find(syncSourceKey)!.version, '2.0.0');
            expect(
              p.basename(manager.find(syncSourceKey)!.filePath),
              'z-copy_manga.js',
            );
            expect(
              (await manager.find(syncSourceKey)!.loadComicInfo!(
                'new-comic',
              )).data.title,
              '2.0.0',
            );
            expect(appdata.settings['dataVersion'], 8);
            expect(appdata.searchHistory, ['desktop']);
            expectNoStaging();
            expect(
              await importSyncAppData(archive, checkActive: () {}),
              DataSyncCommitState.notApplied,
            );
            expectLibrary('desktop', newComic: true);
          },
        );
      }

      test(
        'verified stable archive round trip preserves libraries and does not re-upload bookkeeping',
        () async {
          final client = _ArchiveClient(await snapshot(), 8);
          final transfer = createV117DataSyncTransfer(
            createClient: (_) => client,
          );
          final sync = createApplicationDataSync(transfer: () => transfer);
          try {
            final upload = await sync.uploadData();
            expect(upload.success, isTrue, reason: upload.errorMessage);
            expect(appdata.settings['dataVersion'], 9);
            final outgoing = ZipDecoder().decodeBytes(
              client.written.values.single,
            );
            final contents = jsonDecode(
              utf8.decode(outgoing.findFile('appdata.json')!.content),
            );
            expect(contents['settings']['dataVersion'], 9);
            expect(contents.containsKey('webdavSyncSnapshot'), isFalse);
            expect(
              await importSyncAppData(
                client.archive,
                force: true,
                checkActive: () {},
              ),
              DataSyncCommitState.applied,
            );
            expectLibrary('desktop', newComic: true);
            final download = await sync.downloadData(force: true);
            expect(download.success, isTrue, reason: download.errorMessage);
            expectLibrary('phone', newComic: false);
            expect(appdata.searchHistory, ['phone']);
            expect(appdata.settings['dataVersion'], 9);
            appdata.implicitData['webdavSyncMode'] = 'realtime';
            sync.start();
            await sync.waitForDownload();
            await sync.waitForUpload();
            expect(sync.lastError, isNull);
            expect(client.written, hasLength(1));
            expectNoStaging();
          } finally {
            await sync.closeAndWait();
          }
        },
      );

      test(
        'default WebDAV controller clears the red sync error after a duplicate-source import',
        () async {
          final client = _ArchiveClient(await snapshot(), 8);
          final transfer = createV117DataSyncTransfer(
            createClient: (_) => client,
          );
          final sync = createApplicationDataSync(transfer: () => transfer);
          try {
            final result = await sync.downloadData();
            expect(result.success, isTrue, reason: result.errorMessage);
            expect(sync.lastError, isNull);
            expect(sync.isDownloading, isFalse);
            expect(client.reads, 1);
            expectLibrary('desktop', newComic: true);
            expect(appdata.settings['lastSyncTime'], isA<int>());
            expectNoStaging();
          } finally {
            await sync.closeAndWait();
          }
        },
      );

      test(
        'later snapshots with duplicate scripts remain importable',
        () async {
          expect(
            await importSyncAppData(await snapshot(), checkActive: () {}),
            DataSyncCommitState.applied,
          );
          expect(
            await importSyncAppData(
              await snapshot(version: 9, page: 7),
              checkActive: () {},
            ),
            DataSyncCommitState.applied,
          );
          expectLibrary('desktop', newComic: true, page: 7);
          expect(manager.find(syncSourceKey)!.version, '2.0.0');
          expectNoStaging();
        },
      );

      test(
        'an archive with renamed source files loads a deterministic replacement',
        () async {
          expect(
            await importSyncAppData(
              await snapshot(renamed: true),
              checkActive: () {},
            ),
            DataSyncCommitState.applied,
          );
          expectLibrary('desktop', newComic: true);
          expect(
            p.basename(manager.find(syncSourceKey)!.filePath),
            'b-copy_manga.js',
          );
          expect(manager.find(syncSourceKey)!.version, '2.0.0');
          expectNoStaging();
        },
      );

      for (final badInput in ['script', 'identity', 'data']) {
        test(
          'an active source $badInput failure still rolls back every imported resource',
          () async {
            await expectLater(
              importSyncAppData(
                await snapshot(badInput: badInput),
                checkActive: () {},
              ),
              throwsA(
                isA<DataSyncImportFailure>().having(
                  (failure) => failure.commitState,
                  'rollback completed',
                  DataSyncCommitState.notApplied,
                ),
              ),
            );
            expectLibrary('phone', newComic: false);
            expect(manager.find(syncSourceKey)!.version, '1.0.0');
            expect(
              (await manager.find(syncSourceKey)!.loadComicInfo!(
                'old-comic',
              )).data.title,
              '1.0.0',
            );
            expect(appdata.settings['dataVersion'], 7);
            expect(appdata.searchHistory, ['phone']);
            expectNoStaging();
          },
        );
      }
    },
    skip: quickJsTestAvailable() ? false : 'QuickJS native library unavailable',
  );
}

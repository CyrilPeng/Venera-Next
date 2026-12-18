import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:webdav_client/webdav_client.dart' as webdav;
import 'package:venera_next/app_runtime/data_sync.dart';
import 'package:venera_next/app_runtime/data_sync_transfer.dart';
import 'package:venera_next/features/comic_source/comic_source_api.dart';
import 'package:venera_next/features/favorites/favorite_models.dart';
import 'package:venera_next/features/favorites/favorites_manager.dart';
import 'package:venera_next/features/favorites/favorites_repository.dart';
import 'package:venera_next/features/history/history_manager.dart';
import 'package:venera_next/features/history/history_model.dart';
import 'package:venera_next/features/history/history_repository.dart';
import 'package:venera_next/features/sync/app_data_archive.dart';
import 'package:venera_next/features/sync/app_data_transfer.dart';
import 'package:venera_next/features/sync/data_sync_commit.dart';
import 'package:venera_next/foundation/app.dart';
import 'package:venera_next/foundation/appdata.dart';
import 'package:venera_next/foundation/comic_type.dart';
import 'package:venera_next/foundation/js_engine.dart';
import 'package:venera_next/foundation/log.dart';
import 'package:venera_next/network/cookie_jar.dart';

import '../../support/quickjs_test_environment.dart';

const _sourceKey = 'copy_manga';
final _cookieUri = Uri.parse('https://example.test/');

String _script(String version, {String key = _sourceKey}) =>
    '''
class SyncSource extends ComicSource {
  name = 'Sync test source'; key = '$key'; version = '$version'; minAppVersion = '1.0.0';
  comic = {loadInfo: async () => ({title: '$version', cover: '', tags: {}})};
}
''';

History _history(String id, int page) => History(
  type: ComicType(_sourceKey.hashCode),
  time: DateTime.now(),
  title: id,
  subtitle: '',
  cover: '',
  ep: 1,
  page: page,
  id: id,
  readEpisode: {'1'},
  maxPage: 20,
  readDurationMs: 0,
);

void _writeLibrary(
  String directory, {
  required String owner,
  required bool newComic,
  int page = 5,
}) {
  final history = sqlite3.open(p.join(directory, 'history.db'));
  try {
    final repository = HistoryRepository(history)..initialize();
    repository.importHistory(_history('old-comic', 2));
    if (newComic) repository.importHistory(_history('new-comic', page));
  } finally {
    history.dispose();
  }
  final favorites = sqlite3.open(p.join(directory, 'local_favorite.db'));
  try {
    final repository = FavoritesRepository(favorites)..initializeMetadata();
    repository.createFolder('Library');
    repository.addComic(
      'Library',
      FavoriteItem(
        id: owner,
        name: owner,
        coverPath: '',
        author: '',
        type: ComicType(_sourceKey.hashCode),
        tags: [],
      ),
      translatedTags: '',
      append: true,
    );
  } finally {
    favorites.dispose();
  }
  final cookies = CookieJarSql(p.join(directory, 'cookie.db'));
  try {
    cookies.saveFromResponse(_cookieUri, [Cookie('test_session', owner)]);
  } finally {
    cookies.dispose();
  }
}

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
      late HistoryManager history;
      late JsEngine engine;
      late Map previousSettings;
      late Map<String, dynamic> previousImplicit;
      late List<String> previousSearch;
      late SingleInstanceCookieJar? previousCookies;
      late String previousVersion;
      late bool previousMuted;
      setUp(() async {
        previousVersion = App.version;
        previousMuted = Log.isMuted;
        previousSettings =
            jsonDecode(jsonEncode(appdata.toJson()['settings'])) as Map;
        previousImplicit = Map.of(appdata.implicitData);
        previousSearch = List.of(appdata.searchHistory);
        previousCookies = SingleInstanceCookieJar.instance;
        SingleInstanceCookieJar.instance = null;
        root = Directory.systemTemp.createTempSync('app-data-source-reload-');
        App.dataPath = (Directory(
          p.join(root.path, 'phone'),
        )..createSync()).path;
        App.cachePath = (Directory(
          p.join(root.path, 'cache'),
        )..createSync()).path;
        App.version = '9.0.0';
        Log.isMuted = true;
        JsEngine.cacheJsInit(await File('assets/init.js').readAsBytes());
        engine = JsEngine();
        await engine.init();
        await appdata.init();
        appdata.settings['dataVersion'] = 7;
        appdata.settings['disableSyncFields'] = '';
        appdata.settings['webdav'] = ['https://example.test/dav', '', ''];
        appdata.implicitData['webdavSyncMode'] = 'manual';
        appdata.searchHistory = ['phone'];
        final sources = Directory(p.join(App.dataPath, 'comic_source'))
          ..createSync();
        File(
          p.join(sources.path, 'z-copy_manga.js'),
        ).writeAsStringSync(_script('1.0.0'));
        File(
          p.join(sources.path, 'copy_manga.data'),
        ).writeAsStringSync(jsonEncode({'testValue': 'phone'}));
        _writeLibrary(App.dataPath, owner: 'phone', newComic: false);
        manager = ComicSourceManager();
        await manager.init();
        history = HistoryManager();
        await history.init();
        await LocalFavoritesManager().init();
        await LocalFavoritesManager().debugWaitForHashedIdsRefresh();
        SingleInstanceCookieJar(p.join(App.dataPath, 'cookie.db'));
        await appdata.saveData(false);
      });
      tearDown(() async {
        await history.waitForAsyncWrites();
        history.close();
        await LocalFavoritesManager().closeAndWait();
        SingleInstanceCookieJar.instance?.dispose();
        SingleInstanceCookieJar.instance = previousCookies;
        await manager.closeAndWait();
        expect(engine.debugOwnedReferenceCount, 0);
        await engine.closeAndWait();
        await appdata.saveData(false);
        await root.delete(recursive: true);
        previousSettings.forEach(
          (key, value) => appdata.settings[key as String] = value,
        );
        appdata.implicitData = previousImplicit;
        appdata.searchHistory = previousSearch;
        App.version = previousVersion;
        Log.isMuted = previousMuted;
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
        _writeLibrary(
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
              : _script(
                  '2.0.0',
                  key: badInput == 'identity' ? 'different_source' : _sourceKey,
                ),
        );
        if (duplicate) {
          File(
            p.join(
              sources.path,
              renamed ? 'c-copy_manga.js' : 'a-copy_manga.js',
            ),
          ).writeAsStringSync(_script('3.0.0'));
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

      void expectLibrary(String owner, {required bool newComic, int page = 5}) {
        expect(
          history.find('old-comic', ComicType(_sourceKey.hashCode))!.page,
          2,
        );
        expect(
          history.find('new-comic', ComicType(_sourceKey.hashCode))?.page,
          newComic ? page : null,
        );
        expect(
          LocalFavoritesManager().getFolderComics('Library').single.id,
          owner,
        );
        expect(
          SingleInstanceCookieJar.instance!
              .loadForRequest(_cookieUri)
              .single
              .value,
          owner,
        );
        expect(manager.all(), hasLength(1));
        expect(manager.find(_sourceKey)!.data['testValue'], owner);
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
            expect(manager.find(_sourceKey)!.version, '2.0.0');
            expect(
              p.basename(manager.find(_sourceKey)!.filePath),
              'z-copy_manga.js',
            );
            expect(
              (await manager.find(_sourceKey)!.loadComicInfo!(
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
          expect(manager.find(_sourceKey)!.version, '2.0.0');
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
            p.basename(manager.find(_sourceKey)!.filePath),
            'b-copy_manga.js',
          );
          expect(manager.find(_sourceKey)!.version, '2.0.0');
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
            expect(manager.find(_sourceKey)!.version, '1.0.0');
            expect(
              (await manager.find(_sourceKey)!.loadComicInfo!(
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

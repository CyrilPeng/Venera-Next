import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:venera_next/features/comic_source/comic_source_api.dart';
import 'package:venera_next/features/favorites/favorite_models.dart';
import 'package:venera_next/features/favorites/favorites_manager.dart';
import 'package:venera_next/features/favorites/favorites_repository.dart';
import 'package:venera_next/features/history/history_manager.dart';
import 'package:venera_next/features/history/history_model.dart';
import 'package:venera_next/features/history/history_repository.dart';
import 'package:venera_next/foundation/app.dart';
import 'package:venera_next/foundation/appdata.dart';
import 'package:venera_next/foundation/comic_type.dart';
import 'package:venera_next/foundation/js_engine.dart';
import 'package:venera_next/foundation/log.dart';
import 'package:venera_next/network/cookie_jar.dart';

const syncSourceKey = 'copy_manga';
final _cookieUri = Uri.parse('https://example.test/');

String syncSourceScript(String version, {String key = syncSourceKey}) =>
    '''
class SyncSource extends ComicSource {
  name = 'Sync test source'; key = '$key'; version = '$version'; minAppVersion = '1.0.0';
  comic = {loadInfo: async () => ({title: '$version', cover: '', tags: {}})};
}
''';

History syncHistory(String id, int page) => History(
  type: ComicType(syncSourceKey.hashCode),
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

void writeSyncLibrary(
  String directory, {
  required String owner,
  required bool newComic,
  int page = 5,
}) {
  final history = sqlite3.open(p.join(directory, 'history.db'));
  try {
    final repository = HistoryRepository(history)..initialize();
    repository.importHistory(syncHistory('old-comic', 2));
    if (newComic) repository.importHistory(syncHistory('new-comic', page));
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
        type: ComicType(syncSourceKey.hashCode),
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

/// Opens an isolated application store. The caller owns the temporary root.
Future<void> openSyncLibrary(
  Directory root, {
  String owner = 'phone',
  bool reopen = false,
}) async {
  final previousVersion = App.version;
  final previousMuted = Log.isMuted;
  final previousSettings =
      jsonDecode(jsonEncode(appdata.toJson()['settings'])) as Map;
  final previousImplicit = Map<String, dynamic>.of(appdata.implicitData);
  final previousSearch = List.of(appdata.searchHistory);
  final previousCookies = SingleInstanceCookieJar.instance;
  SingleInstanceCookieJar.instance = null;
  App.dataPath = (Directory(p.join(root.path, owner))..createSync()).path;
  App.cachePath = (Directory(p.join(root.path, 'cache'))..createSync()).path;
  App.version = '9.0.0';
  Log.isMuted = true;
  JsEngine.cacheJsInit(await File('assets/init.js').readAsBytes());
  final engine = JsEngine();
  await engine.init();
  await appdata.init();
  if (!reopen) {
    appdata.settings['dataVersion'] = 7;
    appdata.settings['disableSyncFields'] = '';
    appdata.settings['webdav'] = ['https://example.test/dav', '', ''];
    appdata.implicitData['webdavSyncMode'] = 'manual';
    appdata.searchHistory = [owner];
    final sources = Directory(p.join(App.dataPath, 'comic_source'))
      ..createSync();
    File(
      p.join(sources.path, 'z-copy_manga.js'),
    ).writeAsStringSync(syncSourceScript('1.0.0'));
    File(
      p.join(sources.path, 'copy_manga.data'),
    ).writeAsStringSync(jsonEncode({'testValue': owner}));
    writeSyncLibrary(App.dataPath, owner: owner, newComic: owner == 'desktop');
  }
  final manager = ComicSourceManager();
  await manager.init();
  final history = HistoryManager();
  await history.init();
  await LocalFavoritesManager().init();
  await LocalFavoritesManager().debugWaitForHashedIdsRefresh();
  SingleInstanceCookieJar(p.join(App.dataPath, 'cookie.db'));
  await appdata.saveData(false);

  addTearDown(() async {
    await history.waitForAsyncWrites();
    history.close();
    await LocalFavoritesManager().closeAndWait();
    SingleInstanceCookieJar.instance?.dispose();
    SingleInstanceCookieJar.instance = previousCookies;
    await manager.closeAndWait();
    expect(engine.debugOwnedReferenceCount, 0);
    await engine.closeAndWait();
    await appdata.saveData(false);
    previousSettings.forEach(
      (key, value) => appdata.settings[key as String] = value,
    );
    appdata.implicitData = previousImplicit;
    appdata.searchHistory = previousSearch;
    App.version = previousVersion;
    Log.isMuted = previousMuted;
  });
}

void expectLibrary(String owner, {required bool newComic, int page = 5}) {
  expect(
    HistoryManager().find('old-comic', ComicType(syncSourceKey.hashCode))!.page,
    2,
  );
  expect(
    HistoryManager().find('new-comic', ComicType(syncSourceKey.hashCode))?.page,
    newComic ? page : null,
  );
  expect(LocalFavoritesManager().getFolderComics('Library').single.id, owner);
  expect(
    SingleInstanceCookieJar.instance!.loadForRequest(_cookieUri).single.value,
    owner,
  );
  expect(ComicSourceManager().all(), hasLength(1));
  expect(ComicSourceManager().find(syncSourceKey)!.data['testValue'], owner);
}

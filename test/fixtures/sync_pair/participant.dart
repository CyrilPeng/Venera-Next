import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:rhttp/rhttp.dart' as rhttp;
import 'package:venera_next/app_runtime/data_sync.dart';
import 'package:venera_next/features/favorites/favorites_manager.dart';
import 'package:venera_next/features/history/history_manager.dart';
import 'package:venera_next/features/sync/app_data_transfer.dart';
import 'package:venera_next/features/sync/data_sync_commit.dart';
import 'package:venera_next/features/sync/data_sync_controller.dart';
import 'package:venera_next/features/sync/data_sync_snapshot.dart';
import 'package:venera_next/foundation/appdata.dart';

import '../../features/sync/support/sync_library.dart';
import '../../support/quickjs_test_environment.dart';
import '../../support/sync_webdav_server.dart';

// Each participant is a separate Flutter test host. Only the endpoint, stage
// signals and remote archives are shared, never appdata or an open database.
final _root = Platform.environment['VENERA_PAIR_DIRECTORY']!;
File _file(String name) => File(p.join(_root, name));

void _signal(String name, [String value = 'ok']) {
  _file('$name.tmp')
    ..writeAsStringSync(value)
    ..renameSync(_file(name).path);
}

Future<String> _waitFor(String name) async {
  final file = _file(name);
  final elapsed = Stopwatch()..start();
  while (!file.existsSync()) {
    if (elapsed.elapsed > const Duration(seconds: 30)) {
      throw TimeoutException('Missing peer signal: $name');
    }
    await Future<void>.delayed(const Duration(milliseconds: 25));
  }
  return file.readAsStringSync();
}

Future<void> _automatic(DataSyncController sync) async {
  appdata.implicitData['webdavSyncMode'] = 'realtime';
  sync.start();
  await sync.waitForDownload();
  await sync.waitForUpload();
  await sync.flushPersistence();
  // Detach scheduling while editing offline, keeping actual change observers.
  sync.stop();
}

void _expectBranch(bool desktop) {
  expectLibrary('desktop', newComic: true, page: desktop ? 16 : 18);
  final favorites = LocalFavoritesManager();
  expect(favorites.existsFolder('shared'), isTrue);
  expect(favorites.existsFolder('desktop'), desktop);
  expect(favorites.existsFolder('phone'), !desktop);
}

Future<void> _restoreCopies() async {
  final owners = <bool>{};
  for (final index in [0, 1]) {
    final state = await importSyncAppData(
      _file('copy-$index.venera'),
      force: true,
      checkActive: () {},
    );
    expect(state, DataSyncCommitState.applied);
    final fromDesktop = LocalFavoritesManager().existsFolder('desktop');
    _expectBranch(fromDesktop);
    owners.add(fromDesktop);
  }
  expect(owners, hasLength(2));
}

void runParticipant({required bool desktop}) {
  TestWidgetsFlutterBinding.ensureInitialized();
  final device = desktop ? 'desktop' : 'phone';
  final phase = Platform.environment['VENERA_PAIR_PHASE']!;
  test('WebDAV $device: $phase', () async {
    expect(quickJsTestAvailable(), isTrue);
    await rhttp.Rhttp.init();
    final data = Directory(p.join(_root, 'store-$device'));
    if (phase == 'reopen') {
      await openSyncLibrary(data, owner: device, reopen: true);
      _expectBranch(desktop);
      expect(appdata.implicitData['webdavSyncPending'], isTrue);
      if (desktop) await _restoreCopies();
    } else {
      await data.create();
      await openSyncLibrary(data, owner: device);
      await _syncPair(desktop, device);
    }
    _signal('$phase-$device');
  }, timeout: const Timeout(Duration(minutes: 2)));
}

Future<void> _syncPair(bool desktop, String device) async {
  late SyncWebDavServer server;
  if (desktop) {
    server = await SyncWebDavServer.start();
    addTearDown(server.close);
    server.requireConditions = false;
    server.emitEtags = false;
    _signal('endpoint', server.url);
  }
  final url = await _waitFor('endpoint');
  expect(Uri.parse(url).host, '127.0.0.1');
  appdata.settings['webdav'] = [url, '', ''];
  await appdata.saveData(false);
  final sync = createApplicationDataSync();
  addTearDown(sync.closeAndWait);
  sync.start(); // Initially manual. Establish a known common baseline first.
  sync.stop();
  if (desktop) {
    final result = await sync.uploadData();
    expect(result.success, isTrue, reason: result.errorMessage);
    _signal('uploaded', pid.toString());
    await _waitFor('restored');
  } else {
    expect(await _waitFor('uploaded'), isNot(pid.toString()));
    final result = await sync.downloadData(force: true);
    expect(result.success, isTrue, reason: result.errorMessage);
    expectLibrary('desktop', newComic: true);
    _signal('restored');
  }
  final history = HistoryManager();
  final favorites = LocalFavoritesManager();
  if (desktop) {
    await history.addHistory(syncHistory('new-comic', 13));
    await favorites.createFolder('shared');
    expect(sync.hasPendingChanges, isTrue);
    final previous = server.files.values.single.bytes.toList();
    // The provider refuses the next upload with HTTP 507.
    server.requests.clear();
    server.failure = 'rejected';
    await _automatic(sync);
    expect(sync.lastError, isNotNull);
    expect(server.byMethod('PUT'), hasLength(1));
    expect(sync.hasPendingChanges, isTrue);
    expect(server.byMethod('DELETE'), isEmpty);
    expect(server.files.values.single.bytes, orderedEquals(previous));
    server.failure = null;
    await _automatic(sync);
    expect(sync.lastError, isNull);
    _signal('updated');
  } else {
    await _waitFor('updated');
    expect(sync.hasPendingChanges, isFalse);
    await _automatic(sync);
    expect(sync.lastError, isNull);
  }
  expect(sync.hasPendingChanges, isFalse);
  expectLibrary('desktop', newComic: true, page: 13);
  expect(favorites.existsFolder('shared'), isTrue);

  await history.addHistory(syncHistory('new-comic', desktop ? 16 : 18));
  await favorites.createFolder(device);
  await sync.flushPersistence();
  expect(sync.hasPendingChanges, isTrue);
  late Map<String, List<int>> baseline;
  if (desktop) {
    await _waitFor('phone-ready');
    baseline = server.files.map(
      (key, value) => MapEntry(key, value.bytes.toList()),
    );
    server.requests.clear();
    // Both writers must see exactly the same listing before either PUT is stored.
    final gate = Completer<void>();
    var arrivals = 0;
    server.beforePut = () async {
      if (++arrivals == 2) gate.complete();
      await gate.future.timeout(const Duration(seconds: 15));
    };
    _signal('race');
  } else {
    _signal('phone-ready');
    await _waitFor('race');
  }
  await _automatic(sync);
  expect(sync.statusSnapshot.conflict, SyncConflict.changed);
  expect(sync.hasPendingChanges, isTrue);
  _expectBranch(desktop);
  if (desktop) {
    await _waitFor('sync-phone');
    expect(server.errors, isEmpty);
    expect(server.byMethod('PUT'), hasLength(2));
    expect(server.byMethod('DELETE'), isEmpty);
    for (final entry in baseline.entries) {
      expect(server.files[entry.key]?.bytes, orderedEquals(entry.value));
    }
    final added = server.files.keys
        .where((name) => !baseline.containsKey(name))
        .toList();
    expect(added, hasLength(2));
    for (final (index, name) in added.indexed) {
      await _file('copy-$index.venera').writeAsBytes(server.files[name]!.bytes);
    }
  }
}

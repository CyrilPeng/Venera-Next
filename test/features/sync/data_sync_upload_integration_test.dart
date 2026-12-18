import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:dio/io.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:rhttp/rhttp.dart' as rhttp;
import 'package:venera_next/features/sync/data_sync_commit.dart';
import 'package:venera_next/features/sync/data_sync_controller.dart';
import 'package:venera_next/features/sync/data_sync_operation.dart';
import 'package:venera_next/features/sync/data_sync_recovery.dart';
import 'package:venera_next/features/sync/data_sync_remote.dart';
import 'package:venera_next/features/sync/data_sync_snapshot.dart';
import 'package:venera_next/features/sync/data_sync_transfer.dart';
import 'package:venera_next/features/sync/data_sync_upload_journal.dart';
import 'package:venera_next/foundation/sync_preference_store.dart';
import 'package:venera_next/foundation/sync_configuration.dart';
import 'package:venera_next/foundation/app.dart';
import 'package:venera_next/foundation/appdata.dart';
import 'package:venera_next/network/request_scope.dart';

import '../../support/directory_alias.dart';

void main() {
  Future<_Fixture> stable({
    String mode = 'realtime',
    bool confirm = true,
  }) async {
    final f = await _Fixture.create(useV117WebDav: true);
    addTearDown(f.close);
    f.server.requireConditions = false;
    f.server.emitEtags = false;
    f.implicit['webdavSyncMode'] = mode;
    if (confirm) {
      final result = await f.controller.uploadData();
      expect(result.success, isTrue, reason: result.errorMessage);
      f.server.requests.clear();
    }
    return f;
  }

  for (final mode in ['realtime', 'scheduled']) {
    test(
      '$mode: old pending data cannot replace a new remote on upgrade',
      () async {
        final f = await stable(mode: mode, confirm: false);
        f.settings['dataVersion'] = 100;
        f.server.snapshot(102, 'phone');
        f.controller.start();
        await f.controller.waitForUpload();
        expect(f.controller.statusSnapshot.conflict, SyncConflict.unconfirmed);
        expect(f.controller.hasPendingChanges, isTrue);
        expect(f.server.requests.map((r) => r.method), ['PROPFIND']);
        expect(f.settings['dataVersion'], 100);
        expect(f.exports, 0);
      },
    );

    test(
      '$mode: after restart both sides changed, retain both copies',
      () async {
        final f = await stable(mode: mode);
        f.localData = 'offline PC';
        f.controller.onDataChanged();
        await f.controller.flushPersistence();
        await f.rebuild();
        f.implicit.remove('webdavSyncLastAttempt');
        f.server.snapshot(10, 'phone');
        f.controller.start();
        await f.controller.waitForUpload();
        expect(f.controller.statusSnapshot.conflict, SyncConflict.changed);
        expect(f.durableImplicit['webdavSyncPending'], isTrue);
        expect(f.server.byMethod('PUT'), isEmpty);
        expect(f.server.byMethod('DELETE'), isEmpty);
        expect(f.imports, 0);
        expect(f.server.files, hasLength(2));
        final manual = await f.controller.uploadData();
        expect(manual.success, isTrue, reason: manual.errorMessage);
        expect(f.settings['dataVersion'], 11);
        expect(f.server.files, hasLength(3));
        expect(f.controller.hasPendingChanges, isFalse);
      },
    );
  }

  test(
    'unchanged source save does not mask a newer numeric remote version',
    () async {
      final f = await stable();
      f.server.snapshot(9, 'nine');
      f.server.snapshot(10, 'ten');
      f.server.snapshot(7, 'stale', day: 99999);
      f.controller.onDataChanged();
      f.controller.start();
      await f.controller.waitForUpload();
      expect(f.controller.lastError, isNull);
      expect(f.localData, 'ten');
      expect(f.controller.hasPendingChanges, isFalse);
      expect(f.server.byMethod('PUT'), isEmpty);
    },
  );

  test('local-only edit uploads; a later no-op trigger sends no PUT', () async {
    final f = await stable();
    f.controller.start();
    await f.controller.waitForDownload();
    f.localData = 'updated';
    f.controller.onDataChanged();
    await f.controller.waitForUpload();
    expect(f.controller.lastError, isNull);
    expect(f.settings['dataVersion'], 9);
    expect(f.server.files, hasLength(2));
    f.controller.onDataChanged();
    await f.controller.waitForUpload();
    expect(f.controller.statusSnapshot.phase, SyncPhase.current);
    expect(f.server.byMethod('PUT'), hasLength(1));
    expect(f.controller.hasPendingChanges, isFalse);
  });

  for (final failure in ['listing', 'rejected', 'tampered', 'concurrent']) {
    test(
      '$failure upload does not advance local version or delete old backups',
      () async {
        final f = await stable();
        final old = f.server.files.keys.single;
        f.localData = 'new';
        f.controller.onDataChanged();
        f.server.failure = failure;
        f.controller.start();
        await f.controller.waitForUpload();
        expect(f.controller.lastError, isNotNull);
        expect(f.durableImplicit['webdavSyncPending'], isTrue);
        expect(f.settings['dataVersion'], 8);
        expect(f.server.files.containsKey(old), isTrue);
        expect(f.server.byMethod('DELETE'), isEmpty);
        if (failure == 'concurrent') expect(f.server.files, hasLength(3));
        if (failure == 'listing') expect(f.server.byMethod('PUT'), isEmpty);
      },
    );
  }

  test(
    'new local edit during GET prevents import and automatic follow-up PUT',
    () async {
      final f = await stable();
      f.server.snapshot(10, 'remote');
      f.server.onRead = () {
        f.localData = 'changed during GET';
        f.controller.onDataChanged();
      };
      f.controller.start();
      await f.controller.waitForDownload();
      expect(f.controller.statusSnapshot.conflict, SyncConflict.localEdit);
      expect(f.imports, 0);
      expect(f.controller.hasPendingChanges, isTrue);
      expect(f.server.byMethod('PUT'), isEmpty);
    },
  );

  test(
    'same version forks and missing snapshots never select a side',
    () async {
      final f = await stable();
      f.server.snapshot(8, 'other', suffix: '-b');
      f.controller.start();
      await f.controller.waitForDownload();
      expect(f.controller.statusSnapshot.conflict, SyncConflict.ambiguous);
      f.server.files.clear();
      f.controller.checkForAutomaticSync(startup: true);
      await f.controller.waitForDownload();
      expect(f.controller.statusSnapshot.conflict, SyncConflict.missing);
      expect(f.server.requests.map((r) => r.method), ['PROPFIND', 'PROPFIND']);
    },
  );

  test(
    'same legacy name and size do not establish identical content',
    () async {
      final f = await stable(confirm: false);
      f.server.snapshot(8, 'first');
      expect((await f.controller.downloadData(force: true)).success, isTrue);
      f.server.snapshot(8, 'other');
      f.localData = 'local edit';
      f.controller.onDataChanged();
      f.controller.start();
      await f.controller.waitForUpload();
      expect(f.controller.statusSnapshot.conflict, SyncConflict.changed);
      expect(f.server.byMethod('PUT'), isEmpty);
      expect(f.localData, 'local edit');
    },
  );

  for (final mode in ['no tag', 'tag', 'refused']) {
    test('verified upload rotates only identified backups: $mode', () async {
      final f = await stable();
      f.server.emitEtags = mode != 'no tag';
      for (var i = 10; i < 20; i++) {
        f.server.store('20000-$i-${'a' * 32}-${'a' * 64}.venera', [i]);
      }
      f.server.failure = mode;
      final result = await f.controller.uploadData();
      expect(result.success, isTrue, reason: result.errorMessage);
      expect(f.controller.lastError, isNull);
      final requests = f.server.requests;
      if (mode == 'no tag') {
        expect(f.server.byMethod('DELETE'), isEmpty);
      } else {
        expect(
          requests.indexWhere((r) => r.method == 'DELETE'),
          greaterThan(requests.indexWhere((r) => r.method == 'GET')),
        );
        expect(f.server.byMethod('DELETE').first.ifMatch, isNotNull);
      }
      expect(f.server.files, hasLength(mode == 'tag' ? 10 : 12));
    });
  }

  test('saving an existing schedule does not replay initial upload', () async {
    final f = await stable();
    final result = await f.controller.configure(
      config: [f.server.url, '', ''],
      excludedFields: '',
      syncMode: DataSyncMode.scheduled,
      minutes: 60,
      initialUpload: true,
    );
    expect(result.success, isTrue);
    expect(f.server.requests, isEmpty);
    expect(f.controller.currentIntervalMinutes, 60);
    expect(f.durableImplicit['webdavSyncSnapshot'], isNotNull);
  });

  test(
    'changed sync filters cannot reuse a previous content comparison',
    () async {
      final f = await stable();
      f.settings['disableSyncFields'] = 'theme';
      f.localData = 'filtered';
      f.controller.onDataChanged();
      f.controller.start();
      await f.controller.waitForUpload();
      expect(f.controller.statusSnapshot.conflict, SyncConflict.unconfirmed);
      expect(f.server.byMethod('PUT'), isEmpty);
      expect(f.controller.hasPendingChanges, isTrue);
    },
  );

  test(
    'v1.17 SDK upload and redirected download use the real native rhttp adapter',
    () async {
      await rhttp.Rhttp.init();
      App.version = 'v117-sync-test';
      final previousProxy = appdata.settings['proxy'];
      appdata.settings['proxy'] = 'direct';
      addTearDown(() => appdata.settings['proxy'] = previousProxy);
      final fixture = await _Fixture.create(useV117WebDav: true);
      addTearDown(fixture.close);
      fixture.useNativeRhttp = true;
      fixture.server.requireConditions = false;
      fixture.server.emitEtags = false;
      fixture.server.redirectDownloads = true;
      fixture.server.requireAuthentication = true;
      fixture.settings['webdav'] = [fixture.server.url, 'user', 'password'];
      final day =
          fixture.now.millisecondsSinceEpoch ~/ Duration.millisecondsPerDay;
      fixture.server.store('$day-7.venera', [9]);
      final uploaded = await fixture.controller.uploadData();
      expect(uploaded.success, isTrue, reason: uploaded.errorMessage);
      expect(fixture.server.byMethod('GET'), hasLength(2));
      expect(fixture.server.byMethod('PUT').single.name, startsWith('$day-8-'));
      expect(fixture.server.files, hasLength(2));
      fixture.server.requests.clear();
      fixture.server.downloadQueries.clear();
      fixture.server.store('99999-100.venera', [4, 5, 6]);
      final downloaded = await fixture.controller.downloadData();
      expect(downloaded.success, isTrue, reason: downloaded.errorMessage);
      expect(fixture.importedBytes, [4, 5, 6]);
      expect(fixture.server.byMethod('GET'), hasLength(2));
      expect(fixture.server.downloadQueries, ['sign=Mixed%20Token']);
      expect(fixture.controller.lastError, isNull);
      expect(fixture.implicit['webdavSyncOperation'], isNull);
      expect(fixture.server.errors, isEmpty);
    },
    skip: !Platform.isWindows,
  );

  test(
    'stable SDK verifies the new upload and preserves legacy archives without ETags',
    () async {
      final fixture = await _Fixture.create(useV117WebDav: true);
      addTearDown(fixture.close);
      fixture.server.requireConditions = false;
      fixture.server.emitEtags = false;
      final day =
          fixture.now.millisecondsSinceEpoch ~/ Duration.millisecondsPerDay;
      for (var offset = 1; offset <= 9; offset++) {
        fixture.server.store('${day - offset}-7.venera', [offset]);
      }
      final today = '$day-6.venera';
      final oldest = '${day - 9}-7.venera';
      fixture.server.store(today, [42]);

      final result = await fixture.controller.uploadData();
      expect(result.success, isTrue, reason: result.errorMessage);
      expect(
        fixture.server.byMethod('GET').single.name,
        fixture.server.byMethod('PUT').single.name,
      );
      expect(fixture.server.byMethod('DELETE'), isEmpty);
      expect(fixture.server.files.keys, containsAll([today, oldest]));
      final put = fixture.server.byMethod('PUT').single;
      expect(put.name, startsWith('$day-8-'));
      expect(put.ifNoneMatch, isNull);
      expect(fixture.server.files[put.name]!.bytes, fixture.exportedBytes);
      expect(fixture.server.files, hasLength(11));
      expect(fixture.controller.hasPendingChanges, isFalse);
      expect(fixture.timeWrites, 1);
      expect(fixture.implicit['webdavSyncOperation'], isNull);
      expect(
        File(p.join(fixture.dataPath, '.data-sync-upload.sqlite')).existsSync(),
        isFalse,
      );
      expect(File(fixture.destinations.single).existsSync(), isFalse);
      expect(fixture.server.errors, isEmpty);
    },
  );

  test(
    'v1.17 sync preserves stale RC markers and evidence across restart',
    () async {
      final fixture = await _Fixture.create(useV117WebDav: true);
      addTearDown(fixture.close);
      fixture.server.requireConditions = false;
      final stale = {'id': 'retained-rc4-operation', 'version': 4};
      fixture.implicit['webdavSyncOperation'] = stale;
      final evidence = File(
        p.join(fixture.dataPath, '.data-sync-upload.sqlite'),
      )..writeAsStringSync('preserved RC recovery evidence');
      final content = File(
        p.join(fixture.dataPath, '.data-sync-content.sqlite'),
      )..writeAsStringSync('preserved RC content evidence');

      expect((await fixture.controller.uploadData()).success, isTrue);
      expect(fixture.durableImplicit['webdavSyncOperation'], stale);
      await fixture.rebuild();
      expect((await fixture.controller.uploadData()).success, isTrue);
      expect(fixture.prepareCalls, 2);
      expect(fixture.server.byMethod('PUT'), hasLength(2));
      expect(fixture.durableImplicit['webdavSyncOperation'], stale);
      expect(evidence.readAsStringSync(), 'preserved RC recovery evidence');
      expect(content.readAsStringSync(), 'preserved RC content evidence');
      expect(fixture.controller.lastError, isNull);
      expect(fixture.server.errors, isEmpty);
    },
  );

  for (final force in [false, true]) {
    test(
      'v1.17 SDK download follows 302 and imports without a content baseline force=$force',
      () async {
        final fixture = await _Fixture.create(useV117WebDav: true);
        addTearDown(fixture.close);
        fixture.server.requireConditions = false;
        fixture.server.emitEtags = false;
        fixture.server.redirectDownloads = true;
        fixture.server.store('99999-${force ? 7 : 8}.venera', [4, 5, 6]);
        fixture.implicit['webdavSyncPending'] = false;

        final result = await fixture.controller.downloadData(force: force);
        expect(result.success, isTrue, reason: result.errorMessage);
        expect(fixture.importedBytes, [4, 5, 6]);
        expect(fixture.imports, 1);
        expect(fixture.notifications, 1);
        expect(fixture.timeWrites, 1);
        expect(fixture.server.byMethod('GET'), hasLength(2));
        expect(fixture.server.downloadQueries, ['sign=Mixed%20Token']);
        expect(fixture.server.byMethod('PUT'), isEmpty);
        expect(fixture.implicit['webdavSyncOperation'], isNull);
        expect(fixture.server.errors, isEmpty);
      },
    );
  }

  test(
    'v1.17 SDK download skips a non-newer version without GET or import',
    () async {
      final fixture = await _Fixture.create(useV117WebDav: true);
      addTearDown(fixture.close);
      fixture.server.store('99999-7.venera', [4, 5, 6]);
      final result = await fixture.controller.downloadData();
      expect(result.success, isTrue, reason: result.errorMessage);
      expect(fixture.server.byMethod('GET'), isEmpty);
      expect(fixture.imports, 0);
      expect(fixture.timeWrites, 0);
      expect(fixture.controller.hasPendingChanges, isTrue);
    },
  );

  test(
    'an aliased data root permits recovery initialization and a real WebDAV upload',
    () async {
      final fixture = await _Fixture.create();
      addTearDown(fixture.close);
      await fixture.useDataPathAlias();

      final result = await fixture.controller.uploadData();
      expect(result.success, isTrue);
      expect(fixture.prepareCalls, 1);
      expect(fixture.exports, 1);
      expect(fixture.timeWrites, 1);
      expect(fixture.server.byMethod('PUT'), hasLength(1));
      expect(fixture.markerClearedWithTerminalReceipt, isTrue);
      expect(fixture.durableImplicit['webdavSyncOperation'], isNull);
      expect(fixture.records, isEmpty);
      expect(File(fixture.destinations.single).existsSync(), isFalse);
      expect(fixture.server.errors, isEmpty);
    },
  );

  test(
    'real upload clears its durable marker before acknowledging the terminal receipt',
    () async {
      final fixture = await _Fixture.create();
      addTearDown(fixture.close);
      final day =
          fixture.now.millisecondsSinceEpoch ~/ Duration.millisecondsPerDay;
      for (var offset = 1; offset <= 9; offset++) {
        fixture.server.store(
          '${day - offset}-7.venera',
          utf8.encode('old archive $offset'),
        );
      }
      final today = '$day-6.venera';
      final oldest = '${day - 9}-7.venera';
      fixture.server.store(
        today,
        utf8.encode('same day archive from another device'),
      );

      final result = await fixture.controller.uploadData();
      expect(result.success, isTrue);
      expect(fixture.prepareCalls, 1);
      expect(fixture.exports, 1);
      expect(fixture.timeWrites, 1);
      expect(fixture.settings['dataVersion'], 8);
      expect(fixture.controller.hasPendingChanges, isFalse);
      final puts = fixture.server.byMethod('PUT');
      expect(puts, hasLength(1));
      final name = puts.single.name;
      expect(name, startsWith('$day-8-'));
      expect(puts.single.ifNoneMatch, '*');
      expect(fixture.server.files[name]!.bytes, fixture.exportedBytes);
      expect(
        fixture.server.byMethod('DELETE').map((r) => r.name),
        unorderedEquals([today, oldest]),
      );
      expect(
        fixture.server.byMethod('DELETE').every((r) => r.ifMatch != null),
        isTrue,
      );
      expect(fixture.server.files, hasLength(9));
      expect(fixture.markerClearedWithTerminalReceipt, isTrue);
      expect(fixture.lastTerminal?.phase, 'finished');
      expect(fixture.lastTerminal?.commitState, DataSyncCommitState.applied);
      expect(fixture.durableImplicit['webdavSyncOperation'], isNull);
      expect(fixture.records, isEmpty);
      expect(
        Directory(p.dirname(fixture.destinations.single)).existsSync(),
        isFalse,
      );
      expect(fixture.server.errors, isEmpty);
    },
  );

  test(
    'saved PUT with a lost response recovers through a rebuilt controller without another export or PUT',
    () async {
      final fixture = await _Fixture.create();
      addTearDown(fixture.close);
      fixture.server.loseNextPutResponse = true;
      final first = await fixture.controller.uploadData();
      expect(first.error, isTrue);
      expect(
        (first.failure as DataSyncFailure).commitState,
        DataSyncCommitState.recoveryRequired,
      );
      final before = fixture.records.single;
      expect(before.phase, 'putPending');
      expect(before.sourceCleaned, isFalse);
      final marker = DataSyncOperation.fromJson(
        fixture.durableImplicit['webdavSyncOperation'],
      );
      expect(marker.id, before.operationId);
      expect(marker.version, 3);
      expect(marker.commitState, DataSyncCommitState.recoveryRequired);
      expect(
        fixture.server.files[before.remoteName]!.bytes,
        fixture.exportedBytes,
      );
      expect(File(fixture.destinations.single).existsSync(), isTrue);
      expect(fixture.timeWrites, 0);

      await fixture.rebuild();
      final recovered = await fixture.controller.downloadData();
      expect(recovered.success, isTrue);
      expect(fixture.controllersCreated, 2);
      expect(fixture.transfersCreated, 2);
      expect(fixture.prepareCalls, 1);
      expect(fixture.exports, 1);
      expect(fixture.settings['dataVersion'], 8);
      expect(fixture.timeWrites, 1);
      expect(fixture.server.byMethod('PUT'), hasLength(1));
      expect(fixture.server.byMethod('PROPFIND'), hasLength(1));
      expect(
        fixture.server
            .byMethod('GET')
            .where((r) => r.name == before.remoteName),
        hasLength(2),
      );
      expect(fixture.markerClearedWithTerminalReceipt, isTrue);
      expect(fixture.lastTerminal?.operationId, before.operationId);
      expect(fixture.durableImplicit['webdavSyncOperation'], isNull);
      expect(fixture.controller.hasPendingChanges, isTrue);
      expect(fixture.records, isEmpty);
      expect(File(fixture.destinations.single).existsSync(), isFalse);
      expect(fixture.server.errors, isEmpty);
    },
  );

  test(
    'rebuilt upload recovery refuses different content at its original remote name',
    () async {
      final fixture = await _Fixture.create();
      addTearDown(fixture.close);
      fixture.server.loseNextPutResponse = true;
      expect((await fixture.controller.uploadData()).error, isTrue);
      final before = fixture.records.single;
      final replacement = Uint8List.fromList(
        utf8.encode('concurrent remote replacement'),
      );
      fixture.server.store(before.remoteName!, replacement);

      await fixture.rebuild();
      final result = await fixture.controller.uploadData();
      expect(result.error, isTrue);
      expect(
        (result.failure as DataSyncFailure).commitState,
        DataSyncCommitState.recoveryRequired,
      );
      expect(fixture.server.files[before.remoteName]!.bytes, replacement);
      expect(fixture.server.byMethod('PUT'), hasLength(1));
      expect(fixture.server.byMethod('DELETE'), isEmpty);
      expect(fixture.prepareCalls, 1);
      expect(fixture.exports, 1);
      expect(fixture.timeWrites, 0);
      final retained = fixture.records.single;
      expect(retained.operationId, before.operationId);
      expect(retained.phase, 'putPending');
      expect(
        retained.sha256,
        sha256.convert(fixture.exportedBytes!).toString(),
      );
      expect(
        File(fixture.destinations.single).readAsBytesSync(),
        fixture.exportedBytes,
      );
      final marker = DataSyncOperation.fromJson(
        fixture.durableImplicit['webdavSyncOperation'],
      );
      expect(marker.id, before.operationId);
      expect(marker.commitState, DataSyncCommitState.recoveryRequired);
      expect(marker.followUpComplete, isFalse);
      expect(fixture.markerClearedWithTerminalReceipt, isFalse);
      fixture.expectUnresolvedRecoveryOnClose = true;
      expect(fixture.server.errors, isEmpty);
    },
  );
}

class _Fixture {
  _Fixture(this.root, this.server);
  final Directory root;
  final _WebDavServer server;
  final now = DateTime.utc(2026, 10, 5, 12);
  late Map<String, dynamic> settings;
  late Map<String, dynamic> implicit;
  DataSyncController? _controller;
  int controllersCreated = 0;
  int transfersCreated = 0;
  int prepareCalls = 0;
  int exports = 0;
  int timeWrites = 0;
  Uint8List? exportedBytes;
  final destinations = <String>[];
  bool markerClearedWithTerminalReceipt = false;
  DataSyncUploadRecord? lastTerminal;
  bool expectUnresolvedRecoveryOnClose = false;
  bool useV117WebDav = false;
  bool useNativeRhttp = false;
  String localData = 'local';
  int imports = 0;
  int notifications = 0;
  Uint8List? importedBytes;
  Link? _dataAlias;

  String get dataPath => p.join(_dataAlias?.path ?? root.path, 'data');
  File get settingsFile => File(p.join(root.path, 'settings.json'));
  File get implicitFile => File(p.join(root.path, 'implicit.json'));
  Map<String, dynamic> get durableImplicit =>
      jsonDecode(implicitFile.readAsStringSync()) as Map<String, dynamic>;

  Future<void> useDataPathAlias() async {
    _dataAlias = await createDirectoryAlias(
      p.join(root.path, 'data-alias'),
      root.path,
    );
  }

  static Future<_Fixture> create({bool useV117WebDav = false}) async {
    final server = await _WebDavServer.start();
    final root = Directory.systemTemp.createTempSync('upload-integration-');
    final fixture = _Fixture(root, server)..useV117WebDav = useV117WebDav;
    Directory(fixture.dataPath).createSync();
    fixture.settings = {
      'webdav': [server.url, '', ''],
      'disableSyncFields': '',
      'dataVersion': 7,
      'lastSyncTime': 0,
    };
    fixture.implicit = {'webdavSyncMode': 'manual', 'webdavSyncPending': true};
    await fixture.saveSettings();
    await fixture.persistImplicit();
    return fixture;
  }

  List<DataSyncUploadRecord> get records {
    final journal = DataSyncUploadJournal.open(dataPath);
    try {
      return journal.records;
    } finally {
      journal.close();
    }
  }

  Future<void> saveSettings() =>
      settingsFile.writeAsString(jsonEncode(settings), flush: true);

  Future<void> persistImplicit() async {
    await implicitFile.writeAsString(jsonEncode(implicit), flush: true);
    if (!useV117WebDav && implicit['webdavSyncOperation'] == null) {
      final terminals = records.where((record) => record.isTerminal).toList();
      if (terminals.isNotEmpty) {
        markerClearedWithTerminalReceipt = true;
        lastTerminal = terminals.single;
      }
    }
  }

  DataSyncController get controller {
    if (_controller case final existing?) return existing;
    final participant = _Participant(this);
    final DataSyncTransfer transfer = useV117WebDav
        ? V117WebDavDataSyncTransfer(
            participant: participant,
            createClient: (endpoint) => useNativeRhttp
                ? endpoint.createClient()
                : endpoint.createClient(adapter: IOHttpClientAdapter()),
            now: () => now,
          )
        : WebDavDataSyncTransfer(
            participant: participant,
            openRemote: (connection) => WebDavDataSyncRemote(
              connection,
              createClient: (endpoint) =>
                  endpoint.createClient(adapter: IOHttpClientAdapter()),
            ),
            uploadJournalPath: () => dataPath,
            now: () => now,
          );
    transfersCreated++;
    controllersCreated++;
    return _controller = DataSyncController(
      useV117WebDav: useV117WebDav,
      preferences: SyncPreferenceStore(
        readSetting: (key) => settings[key],
        writeSetting: (key, value) => settings[key] = value,
        implicitData: () => implicit,
      ),
      transfer: () => transfer,
      uploadRecovery: transfer is DataSyncUploadRecovery
          ? transfer as DataSyncUploadRecovery
          : null,
      saveSettings: saveSettings,
      persistImplicit: persistImplicit,
      observeChanges: (_) => () {},
      now: () => now,
    );
  }

  Future<void> rebuild() async {
    _controller?.dispose();
    await _controller?.flushPersistence();
    _controller = null;
    settings =
        jsonDecode(settingsFile.readAsStringSync()) as Map<String, dynamic>;
    implicit = durableImplicit;
  }

  Future<void> close() async {
    try {
      _controller?.dispose();
      if (expectUnresolvedRecoveryOnClose) {
        await expectLater(
          _controller!.flushPersistence(),
          throwsA(
            isA<DataSyncFailure>().having(
              (failure) => failure.commitState,
              'unresolved outcome',
              DataSyncCommitState.recoveryRequired,
            ),
          ),
        );
      } else {
        await _controller?.flushPersistence();
      }
    } finally {
      await server.close();
      await _dataAlias?.delete();
      root.deleteSync(recursive: true);
    }
  }
}

class _Participant implements DataSyncParticipant, SnapshotParticipant {
  @override
  Future<String> fingerprint() async =>
      sha256.convert(utf8.encode(fixture.localData)).toString();

  @override
  Future<String> exportSnapshot(
    File file,
    int version,
    bool excludeFields,
  ) async {
    fixture.prepareCalls++;
    fixture.exports++;
    fixture.destinations.add(file.path);
    final bytes = Uint8List.fromList(
      utf8.encode(jsonEncode({'version': version, 'data': fixture.localData})),
    );
    fixture.exportedBytes = bytes;
    await file.writeAsBytes(bytes);
    return fingerprint();
  }

  @override
  Future<String?> importSnapshot(
    File file, {
    required int? expectedVersion,
    required bool force,
    required String before,
    required void Function() checkActive,
    required void Function(void Function())? publishImported,
  }) async {
    checkActive();
    if (await fingerprint() != before) throw SyncConflict.localEdit;
    fixture.imports++;
    final bytes = fixture.importedBytes = await file.readAsBytes();
    if (bytes.first == 123) {
      final doc = jsonDecode(utf8.decode(bytes));
      fixture.settings['dataVersion'] = doc['version'];
      fixture.localData = doc['data'];
    }
    return fingerprint();
  }

  @override
  Future<void> confirmSnapshot(int version, int milliseconds) async {
    fixture.settings['dataVersion'] = version;
    await recordSyncTime(milliseconds);
  }

  _Participant(this.fixture);
  final _Fixture fixture;

  @override
  String get cachePath => fixture.root.path;
  @override
  int get version => fixture.settings['dataVersion'] as int;
  @override
  Future<int> prepareUploadVersion() async {
    fixture.prepareCalls++;
    fixture.settings['dataVersion'] = version + 1;
    await fixture.saveSettings();
    return version;
  }

  @override
  Future<void> exportData(
    bool excludeFields,
    File destination, {
    String? syncOperationId,
  }) async {
    fixture.exports++;
    fixture.destinations.add(destination.path);
    expect(p.basename(destination.path), 'snapshot.venera');
    expect(
      p.isWithin(
        Directory(
          fixture.useV117WebDav ? fixture.root.path : fixture.dataPath,
        ).resolveSymbolicLinksSync(),
        destination.path,
      ),
      isTrue,
    );
    expect(
      p.basename(destination.parent.path),
      startsWith(fixture.useV117WebDav ? 'data-sync-' : '.data-sync-upload-'),
    );
    final bytes = Uint8List.fromList(
      utf8.encode(
        jsonEncode({
          'version': version,
          'snapshot': List.generate(2048, (i) => i % 251),
        }),
      ),
    );
    fixture.exportedBytes = bytes;
    await destination.writeAsBytes(bytes, flush: true);
  }

  @override
  Future<void> recordSyncTime(int milliseconds) async {
    fixture.timeWrites++;
    fixture.settings['lastSyncTime'] = milliseconds;
    await fixture.saveSettings();
  }

  @override
  Future<DataSyncCommitState> importData(
    File file, {
    required RequestScope scope,
    bool force = false,
    void Function(void Function())? publishImported,
    String? syncOperationId,
  }) async {
    if (!fixture.useV117WebDav) {
      throw StateError('Recovery must not begin a download/import');
    }
    expect(syncOperationId, isNull);
    fixture.imports++;
    fixture.importedBytes = await file.readAsBytes();
    return DataSyncCommitState.applied;
  }

  @override
  void notifyImported() {
    if (!fixture.useV117WebDav) {
      throw StateError('Upload cannot publish an import');
    }
    fixture.notifications++;
  }
}

typedef _Request = ({
  String method,
  String name,
  String? ifNoneMatch,
  String? ifMatch,
});
typedef _Stored = ({Uint8List bytes, String etag});

class _WebDavServer {
  _WebDavServer(this.server);
  final HttpServer server;
  final files = <String, _Stored>{};
  final requests = <_Request>[];
  final errors = <Object>[];
  String? failure;
  void Function()? onRead;
  void snapshot(
    int version,
    String data, {
    int day = 20731,
    String suffix = '',
  }) {
    store(
      '$day-$version$suffix.venera',
      utf8.encode(jsonEncode({'version': version, 'data': data})),
    );
  }

  bool loseNextPutResponse = false;
  bool requireConditions = true;
  bool emitEtags = true;
  bool redirectDownloads = false;
  bool requireAuthentication = false;
  final downloadQueries = <String>[];
  var _revision = 0;
  static const path = '/dav/MixedRoot/';

  String get url =>
      'http://127.0.0.1:${server.port}${path.substring(0, path.length - 1)}';
  List<_Request> byMethod(String method) =>
      requests.where((request) => request.method == method).toList();

  static Future<_WebDavServer> start() async {
    final fixture = _WebDavServer(
      await HttpServer.bind(InternetAddress.loopbackIPv4, 0),
    );
    fixture.server.listen(fixture._handle);
    return fixture;
  }

  void store(String name, List<int> bytes) => files[name] = (
    bytes: Uint8List.fromList(bytes),
    etag: '"revision-${++_revision}"',
  );

  Future<void> _handle(HttpRequest request) async {
    var detached = false;
    try {
      final downloading = request.uri.path.startsWith('/download/');
      final name = downloading
          ? request.uri.path.substring('/download/'.length)
          : request.uri.path.startsWith(path)
          ? request.uri.path.substring(path.length)
          : 'invalid-root';
      requests.add((
        method: request.method,
        name: name,
        ifNoneMatch: request.headers.value(HttpHeaders.ifNoneMatchHeader),
        ifMatch: request.headers.value(HttpHeaders.ifMatchHeader),
      ));
      final body = await request.fold<BytesBuilder>(
        BytesBuilder(),
        (all, chunk) => all..add(chunk),
      );
      if (requireAuthentication &&
          request.headers.value(HttpHeaders.authorizationHeader) !=
              'Basic dXNlcjpwYXNzd29yZA==') {
        request.response.statusCode = HttpStatus.unauthorized;
        request.response.headers.set(
          HttpHeaders.wwwAuthenticateHeader,
          'Basic realm="VeneraNext"',
        );
        return;
      }
      switch (request.method) {
        case 'OPTIONS':
          request.response.statusCode = HttpStatus.ok;
        case 'PROPFIND':
          if (failure == 'listing') {
            request.response.statusCode = 503;
            return;
          }
          if (name.isNotEmpty) throw StateError('Wrong listing root');
          request.response.statusCode = HttpStatus.multiStatus;
          request.response.headers.contentType = ContentType(
            'application',
            'xml',
          );
          request.response.write(_listing());
        case 'GET':
          onRead?.call();
          final entry = files[name];
          if (entry == null) {
            request.response.statusCode = HttpStatus.notFound;
          } else if (redirectDownloads && !downloading) {
            request.response.statusCode = HttpStatus.found;
            request.response.headers.set(
              HttpHeaders.locationHeader,
              '/download/$name?sign=Mixed%20Token',
            );
          } else {
            if (downloading) downloadQueries.add(request.uri.query);
            if (emitEtags) {
              request.response.headers.set(HttpHeaders.etagHeader, entry.etag);
            }
            request.response.contentLength = entry.bytes.length;
            request.response.add(entry.bytes);
          }
        case 'PUT':
          if (failure == 'rejected') {
            request.response.statusCode = 507;
            return;
          }
          if (requireConditions &&
              request.headers.value(HttpHeaders.ifNoneMatchHeader) != '*') {
            throw StateError('Unconditional PUT is forbidden');
          }
          if (files.containsKey(name) && requireConditions) {
            request.response.statusCode = HttpStatus.preconditionFailed;
          } else {
            store(name, failure == 'tampered' ? [1, 2, 3] : body.takeBytes());
            if (failure == 'concurrent') snapshot(9, 'other', suffix: '-other');
            if (loseNextPutResponse) {
              loseNextPutResponse = false;
              final socket = await request.response.detachSocket(
                writeHeaders: false,
              );
              detached = true;
              socket.destroy();
            } else {
              request.response.statusCode = HttpStatus.created;
            }
          }
        case 'DELETE':
          if (failure == 'refused') {
            request.response.statusCode = HttpStatus.preconditionFailed;
            return;
          }
          final condition = request.headers.value(HttpHeaders.ifMatchHeader);
          if (requireConditions && (condition == null || condition == '*')) {
            throw StateError('Unconditional DELETE is forbidden');
          }
          final entry = files[name];
          if (entry == null) {
            request.response.statusCode = HttpStatus.notFound;
          } else if (requireConditions && condition != entry.etag) {
            request.response.statusCode = HttpStatus.preconditionFailed;
          } else {
            files.remove(name);
            request.response.statusCode = HttpStatus.noContent;
          }
        default:
          throw StateError('Unexpected HTTP ${request.method}');
      }
    } catch (error) {
      errors.add(error);
      if (!detached) {
        request.response.statusCode = HttpStatus.internalServerError;
      }
    } finally {
      if (!detached) await request.response.close();
    }
  }

  String _listing() =>
      '''<?xml version="1.0"?>
<D:multistatus xmlns:D="DAV:">
<D:response><D:href>$path</D:href><D:propstat><D:prop><D:resourcetype><D:collection/></D:resourcetype></D:prop><D:status>HTTP/1.1 200 OK</D:status></D:propstat></D:response>
${files.entries.map((entry) => '<D:response><D:href>$path${entry.key}</D:href><D:propstat><D:prop><D:resourcetype/>${emitEtags ? '<D:getetag>${entry.value.etag}</D:getetag>' : ''}<D:getcontentlength>${entry.value.bytes.length}</D:getcontentlength></D:prop><D:status>HTTP/1.1 200 OK</D:status></D:propstat></D:response>').join()}
</D:multistatus>''';

  Future<void> close() => server.close(force: true);
}

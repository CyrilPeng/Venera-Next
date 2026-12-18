import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:venera_next/app_runtime/application_host.dart';
import 'package:venera_next/app_runtime/application_update_completion.dart';
import 'package:venera_next/app_runtime/core_bootstrap.dart';
import 'package:venera_next/features/comic_source/source_update_service.dart';
import 'package:venera_next/foundation/app.dart';
import 'package:venera_next/foundation/app_data_operations.dart';
import 'package:venera_next/foundation/appdata.dart';
import 'package:venera_next/foundation/application_update_completion.dart';

import '../support/data_sync_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  App.dataPath = Directory.systemTemp.path;
  late Directory directory;
  late String previousPath;
  late String previousVersion;
  late Map<String, dynamic> previousImplicit;

  setUp(() {
    directory = Directory.systemTemp.createTempSync('venera-update-completed-');
    previousPath = App.dataPath;
    previousVersion = App.version;
    previousImplicit = Map.of(appdata.implicitData);
    App.dataPath = directory.path;
    App.version = '1.20.0';
    appdata.implicitData = {};
  });
  tearDown(() {
    App.dataPath = previousPath;
    App.version = previousVersion;
    appdata.implicitData = previousImplicit;
    directory.deleteSync(recursive: true);
  });

  Future<void> loadExistingData({bool backup = false}) async {
    File(
      '${directory.path}/${backup ? 'syncdata.json' : 'appdata.json'}',
    ).writeAsStringSync(jsonEncode({'settings': {}, 'searchHistory': []}));
    await appdata.loadDataForTesting(directory.path);
  }

  Map<String, dynamic> persisted() =>
      jsonDecode(File('${directory.path}/implicitData.json').readAsStringSync())
          as Map<String, dynamic>;

  test(
    'new device data is identified before startup creates settings',
    () async {
      await appdata.loadDataForTesting(directory.path);
      expect(appdata.hadExistingData, isFalse);
      await initializeApplicationUpdateBaseline();
      await appdata.saveData(false);
      final completion = createApplicationUpdateCompletion();
      await completion.initialize();
      expect(completion.hasPendingAcknowledgment, isFalse);
      expect(persisted()[ApplicationUpdateCompletion.storageKey], {
        'version': '1.20.0',
        'pending': null,
      });
    },
  );

  test(
    'valid legacy data without a device ID gets one migration notice; unrelated local state is preserved',
    () async {
      await loadExistingData(backup: true);
      expect(appdata.hadExistingData, isTrue);
      await initializeApplicationUpdateBaseline();
      expect(File('${directory.path}/implicitData.json').existsSync(), isFalse);
      appdata.implicitData['unrelatedPreference'] = {'enabled': true};
      final completion = createApplicationUpdateCompletion();
      await completion.initialize();
      expect(completion.hasPendingAcknowledgment, isTrue);
      expect(persisted()['unrelatedPreference'], {'enabled': true});
      expect(
        appdata.toJson().containsKey(ApplicationUpdateCompletion.storageKey),
        isFalse,
      );
      expect(
        createApplicationUpdateCompletion().hasPendingAcknowledgment,
        isTrue,
      );
      await completion.acknowledge();
      appdata.implicitData = persisted();
      expect(
        createApplicationUpdateCompletion().hasPendingAcknowledgment,
        isFalse,
      );
    },
  );

  test(
    'fresh baseline failure does not block startup and can retry later',
    () async {
      await appdata.loadDataForTesting(directory.path);
      final blocked = Directory('${directory.path}/implicitData.json.tmp')
        ..createSync();
      await initializeApplicationUpdateBaseline();
      expect(
        appdata.implicitData.containsKey(
          ApplicationUpdateCompletion.storageKey,
        ),
        isFalse,
      );
      blocked.deleteSync();
      await initializeApplicationUpdateBaseline();
      expect(persisted()[ApplicationUpdateCompletion.storageKey], {
        'version': '1.20.0',
        'pending': null,
      });
      expect(
        createApplicationUpdateCompletion().hasPendingAcknowledgment,
        isFalse,
      );
    },
  );

  test(
    'failed file writes publish neither a baseline nor a dismissal; both can retry',
    () async {
      await loadExistingData();
      final blocked = Directory('${directory.path}/implicitData.json.tmp')
        ..createSync();
      final completion = createApplicationUpdateCompletion();
      await expectLater(
        completion.initialize(),
        throwsA(isA<FileSystemException>()),
      );
      expect(
        appdata.implicitData.containsKey(
          ApplicationUpdateCompletion.storageKey,
        ),
        isFalse,
      );
      blocked.deleteSync();
      await completion.initialize();
      blocked.createSync();
      await expectLater(
        completion.acknowledge(),
        throwsA(isA<FileSystemException>()),
      );
      expect(completion.hasPendingAcknowledgment, isTrue);
      expect(
        (appdata.implicitData[ApplicationUpdateCompletion.storageKey]
            as Map)['pending'],
        '1.20.0',
      );
      blocked.deleteSync();
      await completion.acknowledge();
      expect(
        (persisted()[ApplicationUpdateCompletion.storageKey] as Map)['pending'],
        isNull,
      );
    },
  );

  test(
    'host waits for queued acknowledgment before closing core stores',
    () async {
      await loadExistingData();
      final completion = createApplicationUpdateCompletion();
      await completion.initialize();
      final permit = Completer<void>();
      final held = AppDataOperations.instance.run(() => permit.future);
      var storesClosed = false;
      final core = CoreBootstrap(
        environment: () async {},
        settings: () async {},
        infrastructure: () async {},
        sources: () async {},
        stores: () async {},
        finish: () async {},
        failureCleanup: [
          (
            name: 'stores',
            close: () {
              expect(
                (persisted()[ApplicationUpdateCompletion.storageKey]
                    as Map)['pending'],
                isNull,
              );
              storesClosed = true;
            },
          ),
        ],
      );
      await core.start();
      final fixture = SyncTestFixture();
      final host = ApplicationHost(
        core: core,
        sync: fixture.controller,
        sourceUpdates: SourceUpdateService(),
        updateCompletion: completion,
        dataOperations: AppDataOperations(),
      );
      addTearDown(() async {
        if (!permit.isCompleted) permit.complete();
        await held;
        await host.close();
      });
      final acknowledged = completion.acknowledge();
      final closing = host.close();
      await pumpEventQueue();
      expect(storesClosed, isFalse);
      expect(
        (persisted()[ApplicationUpdateCompletion.storageKey] as Map)['pending'],
        '1.20.0',
      );
      permit.complete();
      await Future.wait([held, acknowledged, closing]);
      expect(storesClosed, isTrue);
    },
  );
}

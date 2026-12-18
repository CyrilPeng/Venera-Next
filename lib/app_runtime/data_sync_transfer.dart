import 'dart:convert';
import 'dart:isolate';
import 'package:venera_next/network/request_scope.dart';
import 'package:venera_next/foundation/app_data_operations.dart';
import 'package:venera_next/features/sync/data_sync_content_fingerprint.dart';
import 'package:venera_next/features/comic_source/source_transaction_journal.dart';
import 'dart:io';
import 'package:venera_next/features/sync/data_sync_snapshot.dart';
import 'package:venera_next/features/sync/data_sync_transfer.dart';
import 'package:venera_next/features/sync/data_sync_commit.dart';
import 'package:venera_next/features/sync/data_sync_recovery.dart';
import 'package:venera_next/features/sync/app_data_import_journal.dart';
import 'package:venera_next/features/sync/data_sync_remote.dart';
import 'package:venera_next/features/sync/app_data_transfer.dart'
    show exportSyncAppData, importSyncAppData;
import 'package:venera_next/features/history/history_manager.dart';
import 'package:venera_next/features/history/image_favorites.dart';
import 'package:venera_next/features/favorites/favorites_manager.dart';
import 'package:venera_next/foundation/app.dart';
import 'package:venera_next/foundation/appdata.dart';
import 'package:venera_next/foundation/sync_configuration.dart';
import 'package:venera_next/network/webdav.dart';
import 'package:webdav_client/webdav_client.dart' as webdav;

V117WebDavDataSyncTransfer createV117DataSyncTransfer({
  webdav.Client Function(WebDavEndpoint)? createClient,
}) => V117WebDavDataSyncTransfer(
  participant: _ApplicationSyncParticipant(),
  createClient: createClient,
);

WebDavDataSyncTransfer createDataSyncTransfer({
  DataSyncRemote Function(WebDavEndpoint)? openRemote,
  DataSyncImportRecovery? importRecovery,
}) => WebDavDataSyncTransfer(
  participant: _ApplicationSyncParticipant(),
  openRemote: openRemote ?? WebDavDataSyncRemote.new,
  uploadJournalPath: () => App.dataPath,
  readImportCommitTime: (operationId) async {
    final recovery = importRecovery ?? createDataSyncImportRecovery();
    final matches = (await recovery.readReceipts())
        .where((receipt) => receipt.syncOperationId == operationId)
        .toList();
    if (matches.length != 1 ||
        matches.single.commitState != DataSyncCommitState.applied ||
        !matches.single.hasValidCommitTime) {
      throw StateError('Missing or ambiguous applied import timestamp');
    }
    return matches.single.committedAt!;
  },
);

DataSyncImportRecovery createDataSyncImportRecovery() =>
    _ApplicationImportRecovery(_ApplicationSyncParticipant());

class _ApplicationImportRecovery implements DataSyncImportRecovery {
  _ApplicationImportRecovery(this.participant);
  final DataSyncParticipant participant;

  @override
  Future<List<DataSyncImportReceipt>> readReceipts() async {
    final journal = AppDataImportJournal.open(App.dataPath);
    try {
      return [
        for (final receipt in journal.receipts)
          DataSyncImportReceipt(
            id: receipt.id,
            syncOperationId: receipt.syncOperationId,
            commitState: receipt.commitState,
            committedAt: receipt.committedAt,
          ),
      ];
    } finally {
      journal.close();
    }
  }

  @override
  Future<void> acknowledge(String receiptId) async {
    final journal = AppDataImportJournal.open(App.dataPath);
    try {
      await journal.acknowledge(receiptId);
    } finally {
      journal.close();
    }
  }

  @override
  void notifyImported() => participant.notifyImported();
  @override
  Future<void> recordSyncTime(int milliseconds) =>
      participant.recordSyncTime(milliseconds);
}

class _ApplicationSyncParticipant
    implements DataSyncParticipant, SnapshotParticipant {
  @override
  int get version =>
      SyncConfiguration.requireDataVersion(appdata.settings['dataVersion']);

  @override
  String get cachePath => App.cachePath;

  @override
  Future<String> fingerprint() => AppDataOperations.instance.run(() async {
    final path = App.dataPath;
    await SourceTransactionJournal.checkReadyForTransfer(path);
    await HistoryManager.cache?.waitForAsyncWrites();
    final memory = jsonEncode(appdata.toJson());
    final excluded = SyncConfiguration.readExcludedFields(
      appdata.settings['disableSyncFields'],
    );
    return Isolate.run(
      () => DataSyncContentFingerprint.capture(
        path,
        excludedFields: excluded,
        memorySettingsJson: memory,
        importGuard: true,
      ),
    );
  });

  @override
  Future<String> exportSnapshot(File file, int version, bool excludeFields) =>
      AppDataOperations.instance.run(() async {
        await exportSyncAppData(
          excludeFields: excludeFields,
          destination: file,
          snapshotVersion: version,
        );
        return fingerprint();
      });

  @override
  Future<String?> importSnapshot(
    File file, {
    required int? expectedVersion,
    required bool force,
    required String before,
    required void Function() checkActive,
    required void Function(void Function())? publishImported,
  }) => AppDataOperations.instance.run(() async {
    checkActive();
    if (await fingerprint() != before) throw SyncConflict.localEdit;
    final result = await importSyncAppData(
      file,
      checkActive: checkActive,
      force: force,
      expectedVersion: expectedVersion,
      publishImported: publishImported,
    );
    if (result != DataSyncCommitState.applied) return null;
    return fingerprint();
  });

  @override
  Future<void> confirmSnapshot(int version, int milliseconds) =>
      appdata.updateSettings((settings) {
        settings['dataVersion'] = version;
        settings['lastSyncTime'] = milliseconds;
      }, sync: false);

  @override
  Future<int> prepareUploadVersion() => appdata.updateSettings((settings) {
    final version =
        SyncConfiguration.requireDataVersion(settings['dataVersion']) + 1;
    settings['dataVersion'] = version;
    return version;
  }, sync: false);

  @override
  Future<void> exportData(
    bool excludeFields,
    File destination, {
    String? syncOperationId,
  }) => exportSyncAppData(
    excludeFields: excludeFields,
    destination: destination,
    syncOperationId: syncOperationId,
  );

  @override
  Future<DataSyncCommitState> importData(
    File file, {
    required RequestScope scope,
    bool force = false,
    void Function(void Function())? publishImported,
    String? syncOperationId,
  }) => importSyncAppData(
    file,
    checkActive: scope.check,
    force: force,
    publishImported: publishImported,
    syncOperationId: syncOperationId,
  );

  @override
  void notifyImported() {
    HistoryManager().notifyChanges();
    LocalFavoritesManager().notifyChanges();
    ImageFavoriteManager().notifyChanges();
  }

  @override
  Future<void> recordSyncTime(int milliseconds) =>
      appdata.updateSettings((settings) {
        settings['lastSyncTime'] = milliseconds;
      }, sync: false);
}

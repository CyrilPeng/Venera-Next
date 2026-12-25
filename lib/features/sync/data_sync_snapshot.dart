import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:uuid/uuid.dart';
import 'package:venera_next/foundation/app_data_sync_fields.dart';
import 'package:venera_next/foundation/log.dart';
import 'package:venera_next/network/request_scope.dart';
import 'package:venera_next/network/webdav.dart';
import 'package:webdav_client/webdav_client.dart' as webdav;

import 'data_sync_archive_order.dart';
import 'data_sync_remote.dart';
import 'data_sync_transfer.dart' show DataSyncTransfer, DataSyncArchiveNotFound;

/// Capture fingerprints under the same exclusive admission as export/import.
abstract interface class SnapshotParticipant {
  String get cachePath;
  int get version;
  Future<String> fingerprint();
  Future<String> exportSnapshot(File file, int version, bool excludeFields);
  Future<String?> importSnapshot(
    File file, {
    required int? expectedVersion,
    required bool force,
    required String before,
    required void Function() checkActive,
    required void Function(void Function())? publishImported,
  });
  Future<void> confirmSnapshot(int version, int milliseconds);
  void notifyImported();
}

enum SyncPhase { checking, uploading, downloading, current }

enum SnapshotIntent { automatic, upload, downloadNewer, restore }

enum SyncConflict implements Exception {
  unconfirmed(
    'Choose Upload or Download once to start automatic sync. Back up both copies first.',
  ),
  changed(
    'Local and cloud data may differ. Back up both copies, then choose Upload or Download.',
  ),
  ambiguous(
    'Multiple cloud backups have the same version. Keep the one you want in the sync folder before downloading.',
  ),
  missing(
    'The previous cloud backup is missing. Check the folder before uploading.',
  ),
  localEdit('Local data changed during download. The backup was not imported.'),
  verification(
    'The uploaded backup could not be verified. Check the cloud folder before retrying.',
  );

  const SyncConflict(this.message);
  final String message;
  @override
  String toString() => message;
}

final _digest = RegExp(r'^[a-f0-9]{64}$');
final _numbered = RegExp(r'^(\d+)-(\d+)(?:-[a-zA-Z0-9-]+)?\.venera$');
final _managed = RegExp(r'^\d+-\d+-([a-f0-9]{32})-([a-f0-9]{64})\.venera$');

/// Only confirmed, local evidence. The directory, account and filter must all
/// match. An old dataVersion or a pending flag cannot establish a baseline.
class SyncSnapshot {
  const SyncSnapshot(
    this.endpoint,
    this.name,
    this.digest,
    this.local,
    this.version,
  );
  final String endpoint;
  final String name;
  final String digest;
  final String local;
  final int version;

  Map<String, Object> toJson() => {
    'endpoint': endpoint,
    'name': name,
    'sha256': digest,
    'local': local,
    'version': version,
  };

  static SyncSnapshot? read(Object? value, String endpoint) {
    if (value case {
      'endpoint': String id,
      'name': String name,
      'sha256': String hash,
      'local': String local,
      'version': int version,
    }) {
      if (id == endpoint &&
          _digest.hasMatch(hash) &&
          _digest.hasMatch(local) &&
          version >= 0 &&
          _version(name) == version) {
        return SyncSnapshot(id, name, hash, local, version);
      }
    }
    return null;
  }
}

int? _version(String name) {
  final parts = _numbered.firstMatch(name);
  return parts == null ? null : int.tryParse(parts[2]!);
}

/// A later calendar day cannot make an older data version more recent.
/// A tied version is not ordered by its random suffix.
class _Listing {
  _Listing(List<webdav.File> files) {
    for (final file in files) {
      final name = file.name;
      if (name == null || file.isDir == true || !name.endsWith('.venera')) {
        continue;
      }
      if (name.contains(RegExp(r'[/\\\x00-\x1f\x7f]'))) {
        throw SyncConflict.changed;
      }
      if (entries.containsKey(name)) throw SyncConflict.ambiguous;
      entries[name] = file;
    }
    names = entries.keys.toList()
      ..sort((a, b) {
        final byVersion = (_version(b) ?? -1).compareTo(_version(a) ?? -1);
        return byVersion != 0 ? byVersion : compareDataSyncArchiveNames(b, a);
      });
  }

  final entries = <String, webdav.File>{};
  late final List<String> names;
  String? get latest => names.firstOrNull;
  int? get version => latest == null ? null : _version(latest!);
  bool get ambiguous => names.length > 1 && _version(names[1]) == version;

  void requireUnchanged(_Listing next, {String? addition}) {
    if (next.names.length != names.length + (addition == null ? 0 : 1) ||
        (addition != null && next.latest != addition)) {
      throw SyncConflict.changed;
    }
    for (final name in names) {
      final a = entries[name]!;
      final b = next.entries[name];
      if (b == null ||
          a.size != b.size ||
          a.eTag != b.eTag ||
          a.mTime != b.mTime) {
        throw SyncConflict.changed;
      }
    }
  }
}

/// Keep SDK authentication and 302/CDN support without relying on
/// conditional writes, strong entity tags or the retired RC journals.
class V117WebDavDataSyncTransfer implements DataSyncTransfer {
  V117WebDavDataSyncTransfer({
    required SnapshotParticipant participant,
    webdav.Client Function(WebDavEndpoint)? createClient,
    DateTime Function()? now,
  }) : _participant = participant,
       _createClient =
           createClient ??
           ((endpoint) => endpoint.createClient(logRequests: true)),
       _now = now ?? DateTime.now;

  final SnapshotParticipant _participant;
  final webdav.Client Function(WebDavEndpoint) _createClient;
  final DateTime Function() _now;

  Future<T> _withClient<T>(
    WebDavEndpoint connection,
    RequestScope scope,
    Future<T> Function(webdav.Client client) action,
  ) async {
    scope.check();
    final client = _createClient(connection);
    Future<void>? closing;
    Future<void> close() => closing ??= closeWebDavClient(client);
    unawaited(
      scope.whenCancelled.then((_) {
        unawaited(close().catchError((Object _, StackTrace _) {}));
      }),
    );
    try {
      return await action(client);
    } finally {
      await close();
    }
  }

  @override
  Future<void> upload(
    WebDavEndpoint connection, {
    required bool excludeFields,
    required RequestScope scope,
    String? syncOperationId,
  }) async {
    await synchronize(
      connection,
      scope: scope,
      intent: SnapshotIntent.upload,
      excludeFields: excludeFields,
    );
  }

  @override
  Future<bool> download(
    WebDavEndpoint connection, {
    required RequestScope scope,
    bool force = false,
    void Function(void Function())? publishImported,
    String? syncOperationId,
  }) async =>
      await synchronize(
        connection,
        scope: scope,
        intent: force ? SnapshotIntent.restore : SnapshotIntent.downloadNewer,
        publishImported: publishImported,
      ) !=
      null;

  Future<SyncSnapshot?> synchronize(
    WebDavEndpoint connection, {
    required RequestScope scope,
    required SnapshotIntent intent,
    String exclusions = '',
    bool excludeFields = false,
    Object? previous,
    void Function()? checkLocal,
    void Function(SyncPhase)? onPhase,
    void Function(void Function())? publishImported,
  }) => _withClient(connection, scope, (client) async {
    final automatic = intent == SnapshotIntent.automatic;
    final force = intent == SnapshotIntent.restore;
    var upload = intent == SnapshotIntent.upload;
    final fields = splitAppDataFields(exclusions).toSet().toList()..sort();
    final endpoint = sha256
        .convert(
          utf8.encode(
            jsonEncode([
              connection.url,
              connection.user,
              connection.password,
              fields,
            ]),
          ),
        )
        .toString();
    final baseline = SyncSnapshot.read(previous, endpoint);
    final remote = _SnapshotDirectory(client, scope);
    final listing = await remote.list();
    final latest = listing.latest;
    final version = listing.version;
    final current = _participant.version;
    scope.check();
    if (automatic) {
      if (baseline == null) throw SyncConflict.unconfirmed;
      if (latest == null) throw SyncConflict.missing;
      if (listing.ambiguous) throw SyncConflict.ambiguous;
      if (version == null ||
          version < baseline.version ||
          current != baseline.version ||
          (version == baseline.version && latest != baseline.name)) {
        throw SyncConflict.changed;
      }
    } else if (!upload) {
      if (latest == null) throw const DataSyncArchiveNotFound();
      if (listing.ambiguous) throw SyncConflict.ambiguous;
      if (!force && version != null && version <= current) return null;
    }

    // The flag schedules work; only the actual synchronized content establishes
    // a local edit. This also catches a write with a lost pending notification.
    final before = upload ? null : await _participant.fingerprint();
    final directory = await Directory(
      _participant.cachePath,
    ).createTemp('data-sync-');
    final archive = File('${directory.path}/snapshot.venera');
    void checkImport() {
      scope.check();
      checkLocal?.call();
    }

    try {
      if (automatic) {
        final localChanged = baseline!.local != before;
        if (latest != baseline.name && localChanged) throw SyncConflict.changed;
        if (latest == baseline.name) {
          // Legacy names can be reused even when version and size match.
          if (localChanged || !_managed.hasMatch(latest!)) {
            if (await remote.read(latest!, archive) != baseline.digest) {
              throw SyncConflict.changed;
            }
            await archive.delete();
          }
          if (!localChanged) {
            checkImport();
            onPhase?.call(SyncPhase.current);
            return baseline;
          }
        }
        upload = localChanged;
      }
      if (upload) {
        onPhase?.call(SyncPhase.uploading);
        final next = max(current, version ?? 0) + 1;
        if (next <= 0) throw SyncConflict.changed;
        final local = await _participant.exportSnapshot(
          archive,
          next,
          excludeFields || exclusions.isNotEmpty,
        );
        scope.check();
        final bytes = await archive.readAsBytes();
        final hash = sha256.convert(bytes).toString();
        final day =
            _now().millisecondsSinceEpoch ~/ Duration.millisecondsPerDay;
        final id = const Uuid().v4().replaceAll('-', '');
        final name = '$day-$next-$id-$hash.venera';
        listing.requireUnchanged(await remote.list());
        scope.check();
        await client.write(name, bytes, cancelToken: scope.cancelToken);
        scope.check();
        final verified = await remote.read(
          name,
          File('${directory.path}/verify.venera'),
        );
        if (verified != hash) throw SyncConflict.verification;
        listing.requireUnchanged(await remote.list(), addition: name);
        scope.check();
        await _participant.confirmSnapshot(next, _now().millisecondsSinceEpoch);
        await remote.prune(connection, listing);
        return SyncSnapshot(endpoint, name, hash, local, next);
      }

      checkImport();
      onPhase?.call(SyncPhase.downloading);
      final hash = await remote.read(latest!, archive);
      listing.requireUnchanged(await remote.list());
      checkImport();
      final local = await _participant.importSnapshot(
        archive,
        expectedVersion: _managed.hasMatch(latest) ? version : null,
        force: force,
        before: before!,
        checkActive: checkImport,
        publishImported: publishImported,
      );
      if (local == null) {
        if (automatic) throw SyncConflict.changed;
        return null;
      }
      if (publishImported == null) {
        _participant.notifyImported();
      } else {
        publishImported(_participant.notifyImported);
      }
      final applied = _participant.version;
      await _participant.confirmSnapshot(
        applied,
        _now().millisecondsSinceEpoch,
      );
      return SyncSnapshot(endpoint, latest, hash, local, applied);
    } finally {
      await _deleteV117Temporary(directory);
    }
  });
}

Future<void> _deleteV117Temporary(Directory directory) async {
  try {
    if (await directory.exists()) await directory.delete(recursive: true);
  } catch (_) {
    // v1.17.0 treats cache cleanup as best effort, not a failed synchronization.
  }
}

class _SnapshotDirectory {
  _SnapshotDirectory(this.client, this.scope);
  final webdav.Client client;
  final RequestScope scope;

  Future<_Listing> list() async {
    scope.check();
    return _Listing(await client.readDir('/', scope.cancelToken));
  }

  Future<String> read(String name, File file) async {
    scope.check();
    await client.read2File(name, file.path, cancelToken: scope.cancelToken);
    scope.check();
    final hash = (await sha256.bind(file.openRead()).first).toString();
    final expected = _managed.firstMatch(name)?[2];
    if (expected != null && expected != hash) throw SyncConflict.verification;
    return hash;
  }

  // Retain the previous snapshot even for multiple writes on the same day.
  // Only rotate our own uniquely named snapshots from the preflight listing.
  // Never clean up legacy files, competing versions, or a new arrival.
  Future<void> prune(WebDavEndpoint connection, _Listing before) async {
    if (before.names.length < 10) return;
    WebDavDataSyncRemote? cleanup;
    final counts = <int?, int>{};
    for (final name in before.names) {
      counts.update(_version(name), (value) => value + 1, ifAbsent: () => 1);
    }
    for (final name in before.names.where(_managed.hasMatch).skip(9)) {
      if (scope.isCancelled) return;
      final tag = before.entries[name]!.eTag;
      if (counts[_version(name)] != 1 ||
          tag == null ||
          !isStrongDataSyncEtag(tag)) {
        continue;
      }
      try {
        // Reuse the authenticated SDK client. _withClient owns its lifetime.
        // A 412 is final for this candidate; never retry unconditionally.
        cleanup ??= WebDavDataSyncRemote(
          connection,
          createClient: (_) => client,
        );
        await cleanup.removeArchiveIfUnchanged(name, strongEtag: tag);
      } catch (error, stack) {
        Log.error('Data Sync cleanup', error, stack);
        return;
      }
    }
  }
}

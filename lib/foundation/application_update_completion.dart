import 'dart:async';

import 'release_version.dart';

const applicationUpdateCompletionRouteName = '/application-update-completed';

/// Device-local upgrade acknowledgment. Opening a link never consumes it.
/// The highest version is retained across downgrades and build-only updates.
class ApplicationUpdateCompletion {
  ApplicationUpdateCompletion({
    required String currentVersion,
    required bool hadExistingData,
    required Object? storedState,
    required Future<void> Function(Map<String, Object?> state) writeState,
  }) : version = _version(currentVersion),
       _writeState = writeState {
    final previous = _CompletionRecord.fromJson(storedState);
    final current = version;
    _record = current == null
        ? previous
        : previous == null
        ? _CompletionRecord(current, hadExistingData ? current : null)
        : isNewerReleaseVersion(current, previous.version)
        ? _CompletionRecord(current, current)
        : previous;
    _needsSave = current != null && _record != previous;
    suppressesAutomaticReminder = hasPendingAcknowledgment;
  }

  static const storageKey = 'applicationUpdateCompletion';

  final String? version;
  final Future<void> Function(Map<String, Object?> state) _writeState;
  late final bool suppressesAutomaticReminder;
  _CompletionRecord? _record;
  bool _needsSave = false;
  bool _closed = false;
  Future<void>? _initializing;
  Future<void>? _acknowledging;

  bool get hasPendingAcknowledgment =>
      version != null && _record?.pending == version;

  /// Called only once the interactive main page is ready. Admitted writes are
  /// joined during shutdown, including a baseline for a fresh installation.
  Future<void> initialize() {
    if (_closed) return Future.error(StateError('Upgrade state is closed'));
    if (!_needsSave) return Future.value();
    final pending = _initializing;
    if (pending != null) return pending;
    final done = Completer<void>();
    _initializing = done.future;
    Future<void>.sync(() => _writeState(_record!.toJson())).then(
      (_) {
        _needsSave = false;
        _initializing = null;
        done.complete();
      },
      onError: (Object error, StackTrace stack) {
        _initializing = null;
        done.completeError(error, stack);
      },
    );
    return done.future;
  }

  /// Persist before closing the dialog. A failed write remains retryable even
  /// if a storage adapter published its in-memory draft before the I/O failed.
  Future<void> acknowledge() {
    if (_closed) return Future.error(StateError('Upgrade state is closed'));
    final pending = _acknowledging;
    if (pending != null) return pending;
    final done = Completer<void>();
    _acknowledging = done.future;
    Future<void>.sync(() async {
      await initialize();
      if (!hasPendingAcknowledgment) return;
      final next = _CompletionRecord(_record!.version, null);
      await _writeState(next.toJson());
      _record = next;
    }).then(
      (_) {
        _acknowledging = null;
        done.complete();
      },
      onError: (Object error, StackTrace stack) {
        _acknowledging = null;
        done.completeError(error, stack);
      },
    );
    return done.future;
  }

  Future<void> closeAndWait() {
    _closed = true;
    return Future.wait<void>([?_initializing, ?_acknowledging]).then((_) {});
  }
}

String? _version(String value) {
  final version = value
      .trim()
      .replaceFirst(RegExp(r'^[vV]'), '')
      .split('+')
      .first;
  return version != '0.0.0' &&
          RegExp(
            r'^\d+\.\d+\.\d+(?:-[0-9A-Za-z]+(?:[.-][0-9A-Za-z]+)*)?$',
          ).hasMatch(version)
      ? version
      : null;
}

class _CompletionRecord {
  const _CompletionRecord(this.version, this.pending);

  final String version;
  final String? pending;

  static _CompletionRecord? fromJson(Object? json) {
    if (json is! Map || json['version'] is! String) return null;
    final version = _version(json['version'] as String);
    if (version == null) return null;
    return _CompletionRecord(
      version,
      json['pending'] == version ? version : null,
    );
  }

  Map<String, Object?> toJson() => {'version': version, 'pending': pending};

  @override
  bool operator ==(Object other) =>
      other is _CompletionRecord &&
      other.version == version &&
      other.pending == pending;

  @override
  int get hashCode => Object.hash(version, pending);
}

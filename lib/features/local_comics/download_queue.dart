import 'dart:collection';
import 'dart:async';
import 'package:venera_next/foundation/comic_type.dart';
import 'download_task.dart';
import 'local_comic_model.dart';

/// Ordered task coordination, independent of global managers and concrete
/// download implementations. Storage/notification adapters are supplied by owner.
class DownloadQueue {
  DownloadQueue({
    required this.commitComic,
    required this.notifyChanged,
    required this.requestSave,
    required this.reportError,
  });

  final void Function(LocalComic) commitComic;
  final void Function() notifyChanged;
  final void Function() requestSave;
  final void Function(Object, StackTrace) reportError;
  Future<void>? _pendingStop;
  int? _scheduledResumeRevision;
  DownloadTask? _scheduledRetry;
  bool _pausedByUser = false;
  Completer<void>? _suspension;

  bool get isSuspended => _suspension != null;

  final List<DownloadTask> _tasks = [];
  late final List<DownloadTask> tasks = UnmodifiableListView(_tasks);
  DownloadTask? get currentTask =>
      tasks.where((task) => !task.isRetained).firstOrNull;
  final _completing = Set<DownloadTask>.identity();
  final _canceling = Set<DownloadTask>.identity();
  int _revision = 0;

  /// Publish a complete paused snapshot during initialization/recovery, without
  /// starting tasks, notifying listeners or writing the snapshot back to disk.
  void restorePausedTasks(Iterable<DownloadTask> restored) {
    if (_suspension != null) throw StateError('Download queue is suspended');
    final revision = _revision;
    final snapshot = <DownloadTask>[];
    final identities = <(String, int)>{};
    for (final task in restored) {
      if (!task.isPaused) throw StateError('Cannot restore a running task');
      if (identities.add((task.id, task.comicType.value))) snapshot.add(task);
    }
    if (_pendingStop != null ||
        revision != _revision ||
        _completing.isNotEmpty ||
        _tasks.any((task) => !task.isPaused)) {
      throw StateError('Cannot replace an active or changed download queue');
    }
    _tasks
      ..clear()
      ..addAll(snapshot);
    _pausedByUser = false;
    _scheduledRetry = null;
    _revision++;
  }

  bool contains(String id, ComicType type) =>
      tasks.any((task) => task.id == id && task.comicType == type);

  int _indexOf(DownloadTask task) =>
      tasks.indexWhere((current) => identical(current, task));

  void _publish() {
    notifyChanged();
    requestSave();
  }

  void add(DownloadTask task) {
    if (_suspension != null) throw StateError('Download queue is suspended');
    if (contains(task.id, task.comicType)) return;
    // A newly published head is still paused until its listeners return.
    // Only an explicit pause should prevent additions from starting it.
    if (currentTask == null) _pausedByUser = false;
    final retry = isResumePending ? _scheduledRetry : null;
    _tasks.add(task);
    final revision = ++_revision;
    _publish();
    if (!_pausedByUser) _resumeIfUnchanged(revision, retry: retry);
  }

  void complete(DownloadTask task) {
    if (_suspension != null) return;
    if (task.isSkipped || _indexOf(task) < 0 || !_completing.add(task)) return;
    try {
      final comic = task.toLocalComic();
      if (_indexOf(task) < 0) return;
      // Commit adapters and task methods may synchronously reenter the queue.
      // Never reuse an index captured before calling them.
      commitComic(comic);
      final index = _indexOf(task);
      if (index < 0) return;
      _tasks.removeAt(index);
      final revision = ++_revision;
      _publish();
      _resumeIfUnchanged(revision);
    } finally {
      _completing.remove(task);
    }
  }

  void retainIncomplete(DownloadTask task) {
    if (_suspension != null || _indexOf(task) < 0) return;
    if (!task.isPaused || !task.isAwaitingMissingPages) {
      throw StateError('Only settled incomplete downloads may be retained');
    }
    if (!_completing.add(task)) return;
    try {
      commitComic(task.toLocalComic());
      if (_indexOf(task) < 0) return;
      _stopBeforeScheduling(task, () {});
      final revision = ++_revision;
      _publish();
      _resumeIfUnchanged(revision);
    } finally {
      _completing.remove(task);
    }
  }

  /// Only a previous library entry can be updated by a failed repair. A
  /// failed first run never creates a comic. Drain transfers before advancing.
  void skipFailed(DownloadTask task) {
    if (_suspension != null ||
        !identical(currentTask, task) ||
        !task.isPaused ||
        !task.isError ||
        isResumePending ||
        _canceling.contains(task) ||
        _completing.contains(task)) {
      return;
    }
    if (task.restoreFailedPageRepair()) {
      try {
        retainIncomplete(task);
      } catch (error, stack) {
        task.prepareMissingPageRetry();
        reportError(error, stack);
      }
      return;
    }
    _stopBeforeScheduling(task, () {});
    task.isSkipped = true;
    final revision = ++_revision;
    _publish();
    _resumeIfUnchanged(revision);
  }

  Future<void> retryIncomplete(DownloadTask task) =>
      task.isAwaitingMissingPages ? _retryRetained(task) : Future.value();

  Future<void> retrySkipped(DownloadTask task) =>
      task.isSkipped ? _retryRetained(task) : Future.value();

  Future<void> _retryRetained(DownloadTask task) {
    if (_suspension != null) return _suspension!.future;
    if (_indexOf(task) < 0 || !task.isPaused || _canceling.contains(task)) {
      return Future.value();
    }
    final first = currentTask;
    final beforePause = _revision;
    final stopped = _stopBeforeScheduling(task, () {});
    if (first != null) {
      _stopBeforeScheduling(first, first.isPaused ? () {} : first.pause);
    }
    if (beforePause != _revision || _indexOf(task) < 0) return stopped;
    if (task.isSkipped) {
      task.isSkipped = false;
    } else {
      task.prepareMissingPageRetry();
    }
    _tasks.removeAt(_indexOf(task));
    _tasks.insert(0, task);
    final revision = ++_revision;
    _publish();
    _resumeIfUnchanged(revision, retry: task);
    return _pendingStop ?? stopped;
  }

  void _resumeIfUnchanged(int revision, {DownloadTask? retry}) {
    // A nested queue operation owns the final scheduling decision.
    if (_suspension != null || revision != _revision) return;
    final task = currentTask;
    _scheduledRetry = null;
    if (task == null || (task.isError && !identical(retry, task))) return;
    _pausedByUser = false;
    final stop = _pendingStop;
    if (stop == null) {
      _scheduledResumeRevision = null;
      task.resume();
    } else {
      _scheduledResumeRevision = revision;
      _scheduledRetry = retry;
      unawaited(
        stop
            .then<void>(
              (_) => _resumeIfUnchanged(revision, retry: retry),
              onError: (Object error, StackTrace stack) {},
            )
            .catchError(reportError),
      );
    }
  }

  /// A queued start is still cancellable while an older task is stopping.
  bool get isResumePending =>
      _pendingStop != null && _scheduledResumeRevision == _revision;

  void resume(DownloadTask task) {
    if (_suspension != null ||
        !identical(currentTask, task) ||
        !task.isPaused ||
        isResumePending) {
      return;
    }
    final revision = ++_revision;
    _scheduledResumeRevision = revision;
    notifyChanged();
    _resumeIfUnchanged(revision, retry: task);
  }

  Future<void> pause(DownloadTask task) {
    if (_suspension != null) return _suspension!.future;
    if (!identical(currentTask, task)) return Future.value();
    _pausedByUser = true;
    _revision++;
    _scheduledResumeRevision = null;
    _scheduledRetry = null;
    final stopped = _stopBeforeScheduling(task, task.pause);
    notifyChanged();
    return stopped;
  }

  Future<void> cancel(DownloadTask task) {
    if (_suspension != null) return _suspension!.future;
    if (_indexOf(task) < 0 || !_canceling.add(task)) return Future.value();
    final before = _revision;
    final keepPendingStart = isResumePending && !identical(currentTask, task);
    final retry = _scheduledRetry;
    final stopped = _stopBeforeScheduling(task, () {
      try {
        task.cancel();
        // Concrete tasks currently remove themselves through the manager.
        // Identity-based removal is also safe for tasks that do not.
        remove(task);
      } finally {
        _canceling.remove(task);
      }
    });
    // Do not replace a newer listener action with the pre-cancel start intent.
    if (keepPendingStart && _revision == before + 1) {
      _resumeIfUnchanged(_revision, retry: retry);
    }
    return stopped;
  }

  void remove(DownloadTask task) {
    final index = _indexOf(task);
    if (index < 0) return;
    _tasks.removeAt(index);
    if (identical(_scheduledRetry, task)) _scheduledRetry = null;
    _revision++;
    _publish();
  }

  Future<void> moveToFirst(DownloadTask task) {
    if (_suspension != null) return _suspension!.future;
    if (_indexOf(task) < 0 || task.isRetained) {
      return Future.value();
    }
    final first = currentTask;
    if (first == null || identical(first, task)) return Future.value();
    final shouldResume =
        !first.isPaused || _scheduledResumeRevision == _revision;
    final beforePause = _revision;
    final stopped = _stopBeforeScheduling(first, first.pause);
    if (beforePause != _revision || !identical(currentTask, first)) {
      return stopped;
    }
    final index = _indexOf(task);
    if (index <= 0) return stopped;
    _tasks.removeAt(index);
    _tasks.insert(0, task);
    final revision = ++_revision;
    _publish();
    if (shouldResume) _resumeIfUnchanged(revision);
    return stopped;
  }

  /// Freeze admissions/scheduling and drain all accepted pause/cancel work.
  /// The owner releases the suspension if shutdown is abandoned.
  Future<void> suspend({bool notify = true}) {
    if (_suspension != null) return _suspension!.future;
    final completion = _suspension = Completer<void>();
    completion.future.ignore();
    _revision++;
    _scheduledResumeRevision = null;
    _scheduledRetry = null;
    for (final task in List<DownloadTask>.of(tasks)) {
      _stopBeforeScheduling(task, task.pause);
    }
    if (notify) notifyChanged();
    unawaited(() async {
      try {
        while (_pendingStop != null) {
          await _pendingStop;
        }
        completion.complete();
      } catch (error, stack) {
        completion.completeError(error, stack);
      }
    }());
    return completion.future;
  }

  void releaseSuspension(Future<void> preparation, {bool notify = true}) {
    final suspension = _suspension;
    if (suspension == null || !identical(suspension.future, preparation)) {
      return;
    }
    if (!suspension.isCompleted) {
      throw StateError('Download cleanup has not completed');
    }
    _suspension = null;
    _revision++;
    _scheduledResumeRevision = null;
    if (notify) notifyChanged();
  }

  Future<void> _stopBeforeScheduling(DownloadTask task, void Function() stop) {
    final previous = _pendingStop;
    final gate = Completer<void>();
    final stopped = _pendingStop = gate.future;
    // UI callers may ignore the result; failures are also sent to the owner.
    stopped.ignore();
    void finish([Object? error, StackTrace? stack]) {
      final isLatest = identical(_pendingStop, stopped);
      if (isLatest) _pendingStop = null;
      if (error == null) {
        gate.complete();
      } else {
        gate.completeError(error, stack);
        if (isLatest) {
          _scheduledResumeRevision = null;
          _scheduledRetry = null;
          notifyChanged();
        }
        reportError(error, stack!);
      }
    }

    // Install the barrier before stop can notify/reenter queue operations.
    try {
      stop();
      unawaited(
        Future.wait<void>([?previous, task.pendingCleanup]).then<void>(
          (_) => finish(),
          onError: (Object error, StackTrace stack) => finish(error, stack),
        ),
      );
    } catch (error, stack) {
      scheduleMicrotask(() => finish(error, stack));
    }
    return stopped;
  }
}

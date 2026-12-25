import 'dart:async';

import 'package:venera_next/foundation/log.dart';
import 'package:venera_next/network/image_http_client.dart';
import 'package:venera_next/network/image_loading_config.dart';
import 'package:venera_next/network/image_stream.dart';
import 'package:venera_next/network/images.dart';
import 'package:venera_next/network/request_scope.dart';

import 'package:venera_next/foundation/image_work.dart';
import 'package:venera_next/foundation/missing_download_page.dart';

import 'image_retry_policy.dart';

typedef ReaderDownloadKey = (String, String?, String, String);

class _Preload {
  bool started = false;
  bool retried = false;
  Timer? timer;
}

/// A view owns its subscriptions; the reading session owns their actual finish.
class ReaderImageDownloads {
  ReaderImageDownloads({
    required ImageWork work,
    this.maximumConcurrent = 2,
    Stream<ImageDownloadProgress> Function(String, String?, String, String)?
    loader,
  }) : assert(maximumConcurrent > 0 && maximumConcurrent <= 3),
       _work = work,
       _loader = loader ?? ImageDownloader.loadComicImage {
    _work.automaticImageRetry?.addListener(_automaticRetryChanged);
  }

  final ImageWork _work;
  final int maximumConcurrent;
  var _window = <ReaderDownloadKey, _Preload>{};
  final Stream<ImageDownloadProgress> Function(String, String?, String, String)
  _loader;
  final _pending =
      <ReaderDownloadKey, ({ImageWorkTask task, RequestScope scope})>{};
  Future<void>? _disposal;
  void Function()? _removeResume;

  void _automaticRetryChanged() {
    if (_work.automaticImageRetry?.value != false) return;
    for (final slot in _window.values) {
      if (slot.timer == null) continue;
      slot.timer!.cancel();
      slot.timer = null;
      // The timer may have fired while all download slots were occupied.
      slot.started = true;
    }
  }

  /// Keep only the next few pages, nearest first. A promoted page may still
  /// share a live download with the display, but never its speculative timer.
  void replace(
    Iterable<ReaderDownloadKey> keys, {
    Set<ReaderDownloadKey> retain = const {},
  }) {
    if (_disposal != null) return;
    _removeResume ??= _work.addResumeListener(_pump);
    final previous = _window;
    _window = {
      for (final key in keys)
        if (!key.$1.startsWith('file://') &&
            !key.$1.startsWith(missingDownloadPagePrefix))
          key: previous[key] ?? _Preload(),
    };
    for (final key in previous.keys) {
      if (!_window.containsKey(key)) previous[key]!.timer?.cancel();
    }
    for (final key in _pending.keys.toList()) {
      if (!_window.containsKey(key) && !retain.contains(key)) {
        _pending[key]?.task.cancel();
      }
    }
    _pump();
  }

  void _pump() {
    for (final key in _window.keys) {
      if (_pending.length >= maximumConcurrent) return;
      if (_window[key]!.started || _pending.containsKey(key)) continue;
      preload(key.$1, key.$2, key.$3, key.$4);
    }
  }

  void preload(String imageKey, String? sourceKey, String cid, String eid) {
    final key = (imageKey, sourceKey, cid, eid);
    if (_disposal != null ||
        imageKey.startsWith('file://') ||
        _pending.containsKey(key) ||
        _pending.length >= maximumConcurrent) {
      return;
    }
    final scope = RequestScope();
    final task = _work.start(onCancel: scope.cancel);
    if (task == null) {
      scope.dispose();
      return;
    }
    final download = (task: task, scope: scope);
    _pending[key] = download;
    final slot = _window[key];
    slot?.timer?.cancel();
    slot?.timer = null;
    slot?.started = true;
    unawaited(_download(key, download, slot));
  }

  Future<void> _download(
    ReaderDownloadKey key,
    ({ImageWorkTask task, RequestScope scope}) download,
    _Preload? slot,
  ) async {
    try {
      download.task.check();
      final stream = _loader(key.$1, key.$2, key.$3, key.$4);
      download.task.check();
      await readImageStream(
        stream,
        cancelSignal: download.scope.whenCancelled,
        checkStop: download.scope.check,
      );
    } on RequestCancelled {
      // Only this view's subscription is released on cancellation.
    } on ImageWorkTaskCancelled {
      // Admission can be cancelled reentrantly by an injected loader.
    } catch (error, stack) {
      if (download.task.isCancelled ||
          error is ImageStreamCleanupFailure ||
          error is ImageHttpCleanupFailure ||
          error is ImageLoadingConfigFailure ||
          error is ImageLoadingConfigCleanupFailure) {
        download.task.recordFailure(error, stack);
      } else {
        Log.error('Reader preload', error, stack);
        if (slot != null &&
            identical(_window[key], slot) &&
            _work.automaticImageRetry?.value != false) {
          final delay = readerImageRetryDelay(
            error,
            slot.retried ? 1 : 0,
            preload: true,
          );
          if (delay != null) {
            slot.retried = true;
            slot.timer = Timer(delay, () {
              slot.started = false;
              _pump();
            });
          }
        }
      }
    } finally {
      download.scope.dispose();
      _pending.remove(key);
      download.task.finish();
      if (download.task.isCancelled) slot?.started = false;
      if (_window.isNotEmpty) scheduleMicrotask(_pump);
    }
  }

  Future<void> dispose() {
    if (_disposal != null) return _disposal!;
    final pending = _pending.values.toList();
    final completion = Completer<void>();
    _disposal = completion.future;
    _work.automaticImageRetry?.removeListener(_automaticRetryChanged);
    _removeResume?.call();
    for (final slot in _window.values) {
      slot.timer?.cancel();
    }
    _window = {};
    for (final download in pending) {
      download.task.cancel();
    }
    completion.complete(
      Future.wait(pending.map((e) => e.task.done)).then((_) {}),
    );
    return completion.future;
  }
}

import 'dart:async';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:venera_next/foundation/log.dart';
import 'package:venera_next/foundation/translations.dart';
import 'package:venera_next/network/image_request_trace.dart';

import 'image_retry_policy.dart';

/// One queue per open reader. Only mounted display pages participate; this
/// never drives chapter navigation, downloads, or speculative prefetch.
class ReaderImageRetries extends ValueNotifier<int> {
  ReaderImageRetries({ValueListenable<bool>? automatic})
    : _automatic = automatic,
      super(0) {
    _automatic?.addListener(_automaticChanged);
  }

  static const int maxConcurrent = 2;

  final ValueListenable<bool>? _automatic;
  final _failed = <ReaderImageRetry>{};
  final _queued = <ReaderImageRetry>{};
  final _running = <ReaderImageRetry>{};
  int _queuedCount = 0;
  int _runningCount = 0;
  bool _scheduled = false;
  bool _disposed = false;

  int get queuedCount => _queuedCount;
  int get runningCount => _runningCount;
  int get activeCount => _queuedCount + _runningCount;

  void _automaticChanged() {
    if (_automatic?.value != false) return;
    // Leave active requests and explicit retries alone. Return queued pages
    // to the failed set so both retry buttons are available again.
    for (final page in [..._failed, ..._queued]) {
      page._cancelAutomaticRetry();
    }
  }

  void _markFailed(ReaderImageRetry page) {
    if (_disposed) return;
    final removedQueued = _queued.remove(page);
    final removedRunning = _running.remove(page);
    final addedFailed = _failed.add(page);
    if (removedQueued || removedRunning || addedFailed) {
      _schedule();
    }
  }

  void _remove(ReaderImageRetry page) {
    final removedFailed = _failed.remove(page);
    final removedQueued = _queued.remove(page);
    final removedRunning = _running.remove(page);
    if (removedFailed || removedQueued || removedRunning) {
      _schedule();
    }
  }

  void retryAll() {
    if (_disposed || _failed.isEmpty) return;
    final pending = _failed.toList(growable: false);
    _failed.clear();
    for (final page in pending) {
      if (!page.mounted) continue;
      page._queueManualRetry();
      _queued.add(page);
    }
    _schedule();
  }

  void _enqueue(ReaderImageRetry page) {
    if (_disposed || _running.contains(page)) return;
    _failed.remove(page);
    if (_queued.add(page)) _schedule(batchTimers: page._queuedAutomatic);
  }

  void _attachRunning(ReaderImageRetry page) {
    if (_disposed) return;
    _failed.remove(page);
    _queued.remove(page);
    if (_running.add(page)) _schedule();
  }

  // A cached frame, an error builder and disposal can all happen during build.
  // Drain after the tree settles, and never enqueue a fresh failure implicitly.
  void _schedule({bool batchTimers = false}) {
    if (_scheduled || _disposed) return;
    _scheduled = true;
    void drain() {
      if (_disposed) return;
      _scheduled = false;
      while (!_disposed &&
          _running.length < maxConcurrent &&
          _queued.isNotEmpty) {
        final next = _queued.firstWhere(
          (page) => page.visibleInReader,
          orElse: () => _queued.first,
        );
        _queued.remove(next);
        if (!next.mounted) continue;
        _running.add(next);
        next._startRetry();
      }
      if (!_disposed) _publish();
    }

    // Each timer runs in a separate event. Admit the whole batch together so
    // a hidden page's earlier timer cannot take a visible page's slot.
    if (batchTimers) {
      WidgetsBinding.instance.scheduleFrameCallback((_) => drain());
    } else {
      scheduleMicrotask(drain);
    }
  }

  void _publish() {
    final retryable = _failed.length;
    final queued = _queued.length;
    final running = _running.length;
    if (value == retryable &&
        _queuedCount == queued &&
        _runningCount == running) {
      return;
    }
    _queuedCount = queued;
    _runningCount = running;
    if (value != retryable) {
      value = retryable;
    } else {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _automatic?.removeListener(_automaticChanged);
    for (final page in [..._failed, ..._queued, ..._running]) {
      page._detachFromRetries(this);
    }
    _failed.clear();
    _queued.clear();
    _running.clear();
    _queuedCount = 0;
    _runningCount = 0;
    super.dispose();
  }
}

class ReaderImageRetryScope extends InheritedWidget {
  const ReaderImageRetryScope({
    super.key,
    required this.retries,
    required super.child,
  });

  final ReaderImageRetries retries;

  @override
  bool updateShouldNotify(ReaderImageRetryScope oldWidget) =>
      retries != oldWidget.retries;
}

enum _ReaderImageRetryPhase { idle, failed, queued, retrying }

mixin ReaderImageRetry<T extends StatefulWidget> on State<T> {
  ReaderImageRetries? _retries;
  _ReaderImageRetryPhase _phase = _ReaderImageRetryPhase.idle;
  Timer? _retryTimer;
  int _attempts = 0;
  bool _queuedAutomatic = false;
  int? _imageId;
  Stopwatch? _sinceFailure;

  bool get awaitingRetry =>
      _phase == _ReaderImageRetryPhase.failed && _retryTimer != null;

  bool get retryQueued => _phase == _ReaderImageRetryPhase.queued;

  bool get retrying => _phase == _ReaderImageRetryPhase.retrying;

  bool get retryPending => awaitingRetry || retryQueued || retrying;

  String? get retryProgressMessage => retrying ? 'Retrying image.'.tl : null;

  String retryMessage(Object error) {
    if (retrying) return 'Retrying image.'.tl;
    if (retryQueued) return 'Retry queued.'.tl;
    if (awaitingRetry) {
      return 'Image failed to load. Retrying automatically.'.tl;
    }
    return error.toString();
  }

  bool get visibleInReader {
    if (!mounted) return false;
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return false;
    final bounds = MatrixUtils.transformRect(
      box.getTransformTo(null),
      Offset.zero & box.size,
    );
    final screen = Offset.zero & MediaQuery.sizeOf(context);
    final visible = bounds.intersect(screen);
    return visible.width > 1 && visible.height > 1;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final retries = context
        .dependOnInheritedWidgetOfExactType<ReaderImageRetryScope>()
        ?.retries;
    if (retries == _retries) return;
    _retries?._remove(this);
    _retries = retries;
    if (retries?._automatic?.value == false) _cancelAutomaticRetry();
    switch (_phase) {
      case _ReaderImageRetryPhase.idle:
        break;
      case _ReaderImageRetryPhase.failed:
        retries?._markFailed(this);
      case _ReaderImageRetryPhase.queued:
        if (retries != null) {
          retries._enqueue(this);
        } else {
          _queuedAutomatic = false;
          _phase = _ReaderImageRetryPhase.failed;
        }
      case _ReaderImageRetryPhase.retrying:
        retries?._attachRunning(this);
    }
  }

  void imageFailed(Object error) {
    // Gallery error builders may rebuild repeatedly for the same failed stream.
    if (_phase == _ReaderImageRetryPhase.failed ||
        _phase == _ReaderImageRetryPhase.queued) {
      return;
    }
    _cancelRetryTimer();
    _queuedAutomatic = false;
    _phase = _ReaderImageRetryPhase.failed;
    _retries?._markFailed(this);
    _imageId = ImageRequestTrace.idFor(error);
    _sinceFailure = _imageId == null ? null : (Stopwatch()..start());
    if (_retries?._automatic?.value == false) return;
    final delay = readerImageRetryDelay(error, _attempts);
    if (delay == null) return;
    _retryTimer = Timer(delay, () {
      _retryTimer = null;
      if (!mounted || _phase != _ReaderImageRetryPhase.failed) return;
      _enqueueRetry(automatic: true);
    });
  }

  void _cancelRetryTimer() {
    _retryTimer?.cancel();
    _retryTimer = null;
  }

  void _cancelAutomaticRetry() {
    if (!awaitingRetry && !_queuedAutomatic) return;
    _cancelRetryTimer();
    if (_queuedAutomatic) {
      _queuedAutomatic = false;
      _phase = _ReaderImageRetryPhase.failed;
      _retries?._markFailed(this);
    }
    setState(() {});
  }

  void _resetBackoff() {
    _cancelRetryTimer();
    _attempts = 0;
    _queuedAutomatic = false;
  }

  void _detachFromRetries(ReaderImageRetries retries) {
    if (!identical(_retries, retries)) return;
    _retries = null;
    _resetBackoff();
    if (_phase == _ReaderImageRetryPhase.queued) {
      _phase = _ReaderImageRetryPhase.failed;
    }
  }

  void imageResolved() {
    _imageId = null;
    _sinceFailure = null;
    _resetBackoff();
    if (_phase == _ReaderImageRetryPhase.idle) return;
    _phase = _ReaderImageRetryPhase.idle;
    _retries?._remove(this);
  }

  void requestImageRetry() {
    if (!mounted || _phase != _ReaderImageRetryPhase.failed) return;
    _resetBackoff();
    _enqueueRetry(automatic: false);
  }

  void _queueManualRetry() {
    _resetBackoff();
    _phase = _ReaderImageRetryPhase.queued;
    if (mounted) setState(() {});
  }

  void _enqueueRetry({required bool automatic}) {
    if (!mounted || _phase != _ReaderImageRetryPhase.failed) return;
    _cancelRetryTimer();
    _queuedAutomatic = automatic;
    final retries = _retries;
    if (retries == null) {
      _startRetry();
      return;
    }
    _phase = _ReaderImageRetryPhase.queued;
    retries._enqueue(this);
    setState(() {});
  }

  void _startRetry() {
    _cancelRetryTimer();
    if (_queuedAutomatic) {
      _attempts++;
      _queuedAutomatic = false;
    }
    _phase = _ReaderImageRetryPhase.retrying;
    if (_imageId != null) {
      Log.info(
        'Reader image retry',
        'page executing image=$_imageId attempt=$_attempts waitMs=${_sinceFailure!.elapsedMilliseconds}',
        retain: true,
      );
    }
    retryImage();
  }

  void retryImage();

  @override
  void dispose() {
    _resetBackoff();
    _phase = _ReaderImageRetryPhase.idle;
    _retries?._remove(this);
    _retries = null;
    super.dispose();
  }
}

class ReaderRetryImagesButton extends StatelessWidget {
  const ReaderRetryImagesButton({super.key, required this.retries});
  final ReaderImageRetries retries;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<int>(
    valueListenable: retries,
    builder: (context, count, _) {
      final active = retries.activeCount;
      if (count == 0 && active == 0) return const SizedBox.shrink();
      final retryable = count > 0;
      final badgeCount = retryable ? count : active;
      return IconButton(
        tooltip:
            (retryable
                    ? 'Retry failed images (@count)'
                    : 'Retrying images (@count)')
                .tlParams({'count': '$badgeCount'}),
        onPressed: retryable ? retries.retryAll : null,
        icon: Badge.count(
          count: badgeCount,
          child: Icon(retryable ? Icons.refresh : Icons.sync),
        ),
      );
    },
  );
}

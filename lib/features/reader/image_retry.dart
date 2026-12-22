import 'dart:async';

import 'package:flutter/material.dart';
import 'package:venera_next/foundation/translations.dart';

import 'image_retry_policy.dart';

/// One queue per open reader. Only mounted display pages participate; this
/// never drives chapter navigation, downloads, or speculative prefetch.
class ReaderImageRetries extends ValueNotifier<int> {
  ReaderImageRetries() : super(0);

  final _failed = <ReaderImageRetry>{};
  final _queued = <ReaderImageRetry>{};
  final _running = <ReaderImageRetry>{};
  bool _scheduled = false;
  bool _disposed = false;

  void _failedAgain(ReaderImageRetry page) {
    if (!_failed.add(page)) return;
    _running.remove(page);
    _schedule();
  }

  void _remove(ReaderImageRetry page) {
    if (_failed.remove(page) || _running.remove(page)) {
      _queued.remove(page);
      _schedule();
    }
  }

  void retryAll() {
    for (final page in _failed) {
      page._resetBackoff();
    }
    _queued.addAll(_failed);
    _schedule();
  }

  void _retryOne(ReaderImageRetry page) {
    if (_failed.contains(page) && _queued.add(page)) _schedule();
  }

  // A cached frame, an error builder and disposal can all happen during build.
  // Drain after the tree settles, and never enqueue a fresh failure implicitly.
  void _schedule() {
    if (_scheduled || _disposed) return;
    _scheduled = true;
    scheduleMicrotask(() {
      if (_disposed) return;
      _scheduled = false;
      while (_running.length < 2 && _queued.isNotEmpty) {
        final next = _queued.firstWhere(
          (page) => page.visibleInReader,
          orElse: () => _queued.first,
        );
        _queued.remove(next);
        _failed.remove(next);
        _running.add(next);
        next._startRetry();
      }
      value = _failed.length - _queued.length;
    });
  }

  @override
  void dispose() {
    _disposed = true;
    for (final page in _failed) {
      page._resetBackoff();
    }
    _failed.clear();
    _queued.clear();
    _running.clear();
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

mixin ReaderImageRetry<T extends StatefulWidget> on State<T> {
  ReaderImageRetries? _retries;
  bool _failed = false;
  Timer? _retryTimer;
  int _attempts = 0;

  bool get awaitingRetry => _retryTimer != null;

  String retryMessage(Object error) => awaitingRetry
      ? 'Image failed to load. Retrying automatically.'.tl
      : error.toString();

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
    if (_failed) retries?._failedAgain(this);
  }

  void imageFailed(Object error) {
    // Gallery error builders may rebuild repeatedly for the same failed stream.
    if (_failed) return;
    _failed = true;
    _retries?._failedAgain(this);
    final delay = readerImageRetryDelay(error, _attempts);
    if (delay == null) return;
    _retryTimer = Timer(delay, () {
      if (!mounted || !_failed) return;
      _attempts++;
      _enqueueRetry();
    });
  }

  void _resetBackoff() {
    _retryTimer?.cancel();
    _retryTimer = null;
    _attempts = 0;
  }

  void imageResolved() {
    _resetBackoff();
    _failed = false;
    _retries?._remove(this);
  }

  void requestImageRetry() {
    if (!mounted || !_failed) return;
    _resetBackoff();
    _enqueueRetry();
  }

  void _enqueueRetry() {
    final retries = _retries;
    if (retries == null) {
      _startRetry();
    } else {
      retries._retryOne(this);
    }
  }

  void _startRetry() {
    _retryTimer = null;
    _failed = false;
    retryImage();
  }

  void retryImage();

  @override
  void dispose() {
    _resetBackoff();
    _retries?._remove(this);
    super.dispose();
  }
}

class ReaderRetryImagesButton extends StatelessWidget {
  const ReaderRetryImagesButton({super.key, required this.retries});
  final ReaderImageRetries retries;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<int>(
    valueListenable: retries,
    builder: (context, count, _) => count == 0
        ? const SizedBox.shrink()
        : IconButton(
            tooltip: 'Retry failed images (@count)'.tlParams({
              'count': '$count',
            }),
            onPressed: retries.retryAll,
            icon: Badge.count(count: count, child: const Icon(Icons.refresh)),
          ),
  );
}

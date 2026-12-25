import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter/scheduler.dart';
import 'package:venera_next/foundation/image_provider/base_image_provider.dart';
import 'package:venera_next/foundation/image_provider/image_provider_lifecycle.dart';
import 'package:venera_next/foundation/image_provider/reader_image.dart';

import 'package:venera_next/foundation/image_work.dart';

import 'image_retry_policy.dart';

/// Decoded prefetch listeners, including queued work and native cleanup.
class ReaderImagePrecache {
  ReaderImagePrecache({required ImageWork work, this.maximumConcurrent = 1})
    : _work = work {
    RangeError.checkValueInInterval(
      maximumConcurrent,
      1,
      2,
      'maximumConcurrent',
    );
    _work.automaticImageRetry?.addListener(_automaticRetryChanged);
  }

  static const maximumPending = 4;
  final int maximumConcurrent;
  final ImageWork _work;
  final _pending = <ReaderImageProvider, _ReaderPrecacheEntry>{};
  final _active = <_ReaderPrecacheEntry>{};
  final _failed = <ReaderImageProvider>{};
  // A timer stays until the retry actually starts, even if it is waiting for
  // a decode slot. A null entry keeps the retry spent for the current window.
  final _backoff = <ReaderImageProvider, Timer?>{};
  Set<ReaderImageProvider> _retained = const {};
  List<ReaderImageProvider> _wanted = const [];
  ImageConfiguration _configuration = ImageConfiguration.empty;
  bool _pumping = false;
  Future<void>? _disposal;

  void _automaticRetryChanged() {
    if (_work.automaticImageRetry?.value != false) return;
    final queued = <ImageWorkTask>[];
    for (final provider in _backoff.keys) {
      final timer = _backoff[provider];
      if (timer == null) continue;
      timer.cancel();
      _backoff[provider] = null;
      _failed.add(provider);
      if (_pending[provider] case final entry?) queued.add(entry.task);
    }
    // Cancelling a queued entry may synchronously admit more work.
    for (final task in queued) {
      task.cancel();
    }
  }

  /// Replace the latest window without releasing an incoming/current decode.
  /// A cancelled entry keeps its admission until native cleanup completes.
  void replace(
    Iterable<ReaderImageProvider> providers,
    ImageConfiguration configuration, {
    Iterable<ReaderImageProvider> retain = const [],
  }) {
    if (_disposal != null) return;
    final wanted = providers.toSet().toList();
    _retained = retain.toSet();
    final changed =
        !listEquals(wanted, _wanted) || configuration != _configuration;
    // A changed direction is a fresh demand. Preserve a running cooldown
    // across reordering, but never carry it into a displayed page.
    for (final image in _backoff.keys.toList()) {
      if (!wanted.contains(image) ||
          _retained.contains(image) ||
          configuration != _configuration) {
        _backoff.remove(image)?.cancel();
      }
    }
    if (changed) {
      _failed.removeWhere((image) => !_backoff.containsKey(image));
    }
    _wanted = wanted;
    _configuration = configuration;
    for (final entry in _pending.values.toList()) {
      if (!wanted.contains(entry.provider) &&
          !(_active.contains(entry) && _retained.contains(entry.provider))) {
        entry.task.cancel();
      }
    }
    _startNext();
  }

  void preload(ReaderImageProvider provider, ImageConfiguration configuration) {
    if (_disposal != null ||
        _pending.containsKey(provider) ||
        _pending.length >= maximumPending ||
        PaintingBinding.instance.imageCache.statusForKey(provider).keepAlive) {
      return;
    }
    _enqueue(provider, configuration);
    _startNext();
  }

  bool _enqueue(
    ReaderImageProvider provider,
    ImageConfiguration configuration,
  ) {
    _ReaderPrecacheEntry? entry;
    final task = _work.start(onCancel: () => entry?.release());
    if (task == null) return false;
    entry = _ReaderPrecacheEntry(provider, task, configuration, () {
      if (identical(_pending[provider], entry)) _pending.remove(provider);
      _active.remove(entry);
      if (!task.isCancelled &&
          entry?._received == false &&
          _wanted.contains(provider)) {
        _failed.add(provider);
        final error = entry?._loadError;
        if (error != null && !_retained.contains(provider)) {
          _scheduleRetry(provider, error);
        }
      }
      _startNext();
    });
    _pending[provider] = entry;
    return true;
  }

  void _scheduleRetry(ReaderImageProvider provider, Object error) {
    if (_work.automaticImageRetry?.value == false) {
      _backoff[provider] = null;
      return;
    }
    final delay = readerImageRetryDelay(
      error,
      _backoff.containsKey(provider) ? 1 : 0,
      preload: true,
    );
    if (delay == null) return;
    _backoff[provider] = Timer(delay, () {
      _failed.remove(provider);
      _startNext();
    });
  }

  void _startNext() {
    if (_disposal != null || _pumping) return;
    _pumping = true;
    try {
      final cache = PaintingBinding.instance.imageCache;
      for (final provider in _wanted) {
        if (_pending.length >= maximumPending) break;
        if (_pending.containsKey(provider) ||
            _failed.contains(provider) ||
            cache.statusForKey(provider).keepAlive) {
          continue;
        }
        if (!_enqueue(provider, _configuration)) break;
      }
      final ordered = {
        for (final provider in _wanted) ?_pending[provider],
        ..._pending.values,
      };
      for (final entry in ordered) {
        if (_active.length >= maximumConcurrent) break;
        if (entry.task.isCancelled || _active.contains(entry)) continue;
        _active.add(entry);
        if (_backoff[entry.provider] case final timer?) {
          timer.cancel();
          _backoff[entry.provider] = null;
        }
        entry.resolve();
      }
    } finally {
      _pumping = false;
    }
  }

  Future<void> dispose() {
    if (_disposal != null) return _disposal!;
    final pending = _pending.values.toList();
    final completion = Completer<void>();
    _disposal = completion.future;
    _work.automaticImageRetry?.removeListener(_automaticRetryChanged);
    _wanted = const [];
    _failed.clear();
    for (final timer in _backoff.values) {
      timer?.cancel();
    }
    _backoff.clear();
    for (final entry in pending) {
      entry.task.cancel();
    }
    completion.complete(
      Future.wait(pending.map((e) => e.task.done)).then((_) {}),
    );
    return completion.future;
  }
}

class _ReaderPrecacheEntry {
  _ReaderPrecacheEntry(
    this.provider,
    this.task,
    this.configuration,
    this.onFinished,
  );

  final ReaderImageProvider provider;
  final ImageWorkTask task;
  final ImageConfiguration configuration;
  final void Function() onFinished;
  final _reported = Set<Object>.identity();
  ImageStream? _stream;
  ImageStreamListener? _listener;
  bool _initializing = false;
  bool _released = false;
  bool _received = false;
  Object? _loadError;

  void _record(Object error, StackTrace stack) {
    if (BaseImageProvider.isCancellation(error) || !_reported.add(error)) {
      return;
    }
    if (error is ImageProviderPreparationFailure) {
      for (final failure in error.failures) {
        _record(failure.error, failure.stack);
      }
      return;
    }
    task.recordFailure(error, stack);
  }

  void resolve() {
    if (_released) return;
    _initializing = true;
    try {
      final stream = _stream = provider.resolve(configuration);
      final listener = _listener = ImageStreamListener(
        (image, synchronous) {
          try {
            image.dispose();
          } catch (error, stack) {
            _record(error, stack);
          }
          if (_received) return;
          _received = true;
          // Retain the decoded image for one frame so a visible widget can use it.
          SchedulerBinding.instance.addPostFrameCallback((_) => release());
          SchedulerBinding.instance.ensureVisualUpdate();
        },
        onError: (Object error, StackTrace? stack) {
          if (task.isCancelled || BaseImageProvider.isCleanupFailure(error)) {
            _record(error, stack ?? StackTrace.current);
          } else {
            _loadError = error;
          }
          release();
        },
      );
      stream.addListener(listener);
    } catch (error, stack) {
      _record(error, stack);
      release();
    } finally {
      _initializing = false;
      if (_released) _releaseNow();
    }
  }

  void release() {
    if (_released) return;
    _released = true;
    if (!_initializing) _releaseNow();
  }

  void _releaseNow() {
    final stream = _stream;
    try {
      final cache = PaintingBinding.instance.imageCache;
      if (stream != null && cache.statusForKey(provider).pending) {
        // The synchronous pending branch only reads the existing completer.
        // An old entry must not evict a replacement registered under this key.
        final pending = cache.putIfAbsent(
          provider,
          () => throw StateError('Pending precache stream disappeared'),
        );
        if (identical(pending, stream.completer)) {
          cache.evict(provider, includeLive: false);
        }
      }
    } catch (error, stack) {
      _record(error, stack);
    }
    try {
      final listener = _listener;
      if (stream != null && listener != null) stream.removeListener(listener);
    } catch (error, stack) {
      _record(error, stack);
    }
    unawaited(_finish(stream));
  }

  Future<void> _finish(ImageStream? stream) async {
    try {
      if (stream != null) {
        await BaseImageProvider.waitForReleasedStream(stream);
      }
    } catch (error, stack) {
      _record(error, stack);
    } finally {
      task.finish();
      onFinished();
    }
  }
}

import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera_next/features/local_comics/download_queue.dart';
import 'package:venera_next/features/local_comics/download_task.dart';
import 'package:venera_next/features/local_comics/local_comic_model.dart';
import 'package:venera_next/foundation/comic_type.dart';

void main() {
  late List<String> events;
  late DownloadQueue queue;
  late bool failCommit;
  void Function()? onCommit;
  void Function()? onNotify;
  setUp(() {
    events = [];
    failCommit = false;
    onCommit = null;
    onNotify = null;
    queue = DownloadQueue(
      commitComic: (comic) {
        events.add('commit:${comic.id}');
        if (failCommit) throw StateError('injected');
        onCommit?.call();
      },
      notifyChanged: () {
        events.add('notify');
        onNotify?.call();
      },
      requestSave: () => events.add('save'),
      reportError: (error, stack) => events.add('error:$error'),
    );
  });

  test(
    'only the failed head can advance and cleanup precedes B then C',
    () async {
      final gate = Completer<void>();
      final a = _Task('book', events, type: 1)
        ..error = true
        ..cleanup = gate.future;
      final b = _Task('book', events, type: 2);
      final c = _Task('book', events, type: 3);
      queue.restorePausedTasks([a, b]);
      queue.add(c);
      expect(a.isPaused, isTrue);
      queue.skipFailed(_Task('book', events, type: 1)..error = true);
      queue.skipFailed(c..error = true);
      c.error = false;
      expect(queue.currentTask, same(a));
      queue.skipFailed(a);
      queue.skipFailed(a);
      queue.complete(a);
      await queue.moveToFirst(a);
      expect(queue.tasks, [a, b, c]);
      expect(queue.currentTask, same(b));
      expect(b.isPaused, isTrue);
      expect(events.where((e) => e.startsWith('commit:')), isEmpty);
      gate.complete();
      await pumpEventQueue();
      expect(b.isPaused, isFalse);
      expect(c.isPaused, isTrue);
      queue.complete(b);
      expect(c.isPaused, isFalse);
      queue.complete(c);
      expect(queue.currentTask, isNull);
      expect(queue.tasks, [a]);
      await queue.retrySkipped(a);
      await pumpEventQueue();
      expect(a.isSkipped, isFalse);
      expect(a.isPaused, isFalse);
      expect(events.where((e) => e.startsWith('resume:')), hasLength(3));
    },
  );

  test(
    'incomplete tasks remain readable without blocking or automatically retrying',
    () async {
      final gate = Completer<void>();
      final first = _Task('missing', events)..cleanup = gate.future;
      final second = _Task('second', events);
      queue.add(first);
      queue.add(second);
      first.pause();
      first.awaitingMissing = true;
      events.clear();
      queue.retainIncomplete(first);
      expect(queue.tasks, [first, second]);
      expect(queue.currentTask, second);
      expect(second.isPaused, isTrue);
      expect(events, ['commit:missing', 'notify', 'save']);
      gate.complete();
      await pumpEventQueue();
      expect(second.isPaused, isFalse);
      expect(events.where((event) => event == 'resume:missing'), isEmpty);
      queue.complete(second);
      expect(queue.currentTask, isNull);
      expect(queue.tasks, [first]);
      final last = _Task('last', events);
      queue.add(last);
      expect(queue.currentTask, last);
      expect(last.isPaused, isFalse);
      expect(events.where((event) => event == 'resume:missing'), isEmpty);
    },
  );

  test(
    'pause overrides a pending auto-skip and later additions cannot retry an error',
    () async {
      final gate = Completer<void>();
      final failed = _Task('a', events)
        ..error = true
        ..cleanup = gate.future;
      final next = _Task('b', events);
      queue.restorePausedTasks([failed, next]);
      queue.skipFailed(failed);
      final paused = queue.pause(next);
      gate.complete();
      await paused;
      await pumpEventQueue();
      expect(next.isPaused, isTrue);
      expect(failed.isSkipped, isTrue);
      queue.add(_Task('c', events));
      expect(events.where((e) => e.startsWith('resume:')), isEmpty);
      next.error = true;
      queue.add(_Task('d', events));
      expect(events.where((e) => e.startsWith('resume:')), isEmpty);
      queue.resume(next);
      expect(next.isPaused, isFalse);
    },
  );

  test(
    'explicit retry survives a tail cancellation and drains the active task once',
    () async {
      final gate = Completer<void>();
      final skipped = _Task('a', events)
        ..isSkipped = true
        ..error = true;
      final active = _Task('b', events)..cleanup = gate.future;
      final tail = _Task('c', events);
      queue.restorePausedTasks([skipped, active, tail]);
      queue.resume(active);
      final retry = queue.retrySkipped(skipped);
      await queue.retrySkipped(skipped);
      final canceled = queue.cancel(tail);
      expect(active.isPaused, isTrue);
      expect(skipped.isPaused, isTrue);
      gate.complete();
      await Future.wait([retry, canceled]);
      await pumpEventQueue();
      expect(queue.currentTask, same(skipped));
      expect(events.where((e) => e == 'resume:a'), hasLength(1));
      expect(events.where((e) => e == 'pause:b'), hasLength(1));
    },
  );

  test(
    'explicit missing-page retry drains work and is still cancellable',
    () async {
      final gate = Completer<void>();
      final missing = _Task('missing', events)..awaitingMissing = true;
      final active = _Task('active', events)..cleanup = gate.future;
      queue.restorePausedTasks([missing, active]);
      queue.resume(active);
      events.clear();
      final retry = queue.retryIncomplete(missing);
      expect(queue.currentTask, missing);
      expect(missing.awaitingMissing, isFalse);
      expect(active.isPaused, isTrue);
      expect(queue.isResumePending, isTrue);
      final paused = queue.pause(missing);
      gate.complete();
      await Future.wait([retry, paused]);
      await pumpEventQueue();
      expect(events.where((event) => event.startsWith('resume:')), isEmpty);
      queue.resume(missing);
      expect(events.where((event) => event.startsWith('resume:')), [
        'resume:missing',
      ]);
    },
  );

  test('restored missing-only queue requires explicit retry', () async {
    final missing = _Task('missing', events)..awaitingMissing = true;
    queue.restorePausedTasks([missing]);
    queue.resume(missing);
    expect(queue.currentTask, isNull);
    expect(events, isEmpty);
    await queue.retryIncomplete(missing);
    await pumpEventQueue();
    expect(queue.currentTask, missing);
    expect(events.where((event) => event.startsWith('resume:')), [
      'resume:missing',
    ]);
  });

  test(
    'move publishes immediately but all automatic starts wait for cleanup',
    () async {
      final gate = Completer<void>();
      final first = _Task('a', events)..cleanup = gate.future;
      final target = _Task('b', events);
      queue.add(first);
      queue.add(target);
      events.clear();
      final moved = queue.moveToFirst(target);
      expect(queue.tasks.first, target);
      expect(events, ['pause:a', 'notify', 'save']);
      expect(() => queue.restorePausedTasks([]), throwsStateError);
      queue.add(_Task('c', events));
      await pumpEventQueue();
      expect(events.where((event) => event.startsWith('resume:')), isEmpty);
      gate.complete();
      await moved;
      await pumpEventQueue();
      expect(events.where((event) => event.startsWith('resume:')), [
        'resume:b',
      ]);
    },
  );

  test(
    'overlapping moves retain running intent and wait for every old stop',
    () async {
      final gates = [Completer<void>(), Completer<void>()];
      final first = _Task('a', events)..cleanup = gates[0].future;
      final second = _Task('b', events)..cleanup = gates[1].future;
      final last = _Task('c', events);
      queue.add(first);
      queue.add(second);
      queue.add(last);
      events.clear();
      final moveSecond = queue.moveToFirst(second);
      final moveLast = queue.moveToFirst(last);
      gates[1].complete();
      await pumpEventQueue();
      expect(events.where((event) => event.startsWith('resume:')), isEmpty);
      gates[0].complete();
      await Future.wait([moveSecond, moveLast]);
      await pumpEventQueue();
      expect(queue.tasks.first, last);
      expect(events.where((event) => event.startsWith('resume:')), [
        'resume:c',
      ]);
    },
  );

  for (final throwsDuringPause in [false, true]) {
    test(
      'failed stop prevents automatic start (pause throws: $throwsDuringPause)',
      () async {
        final gate = Completer<void>();
        final first = _Task('a', events);
        if (throwsDuringPause) {
          first.onPause = () => throw StateError('stop failed');
        } else {
          first.cleanup = gate.future;
        }
        final target = _Task('b', events);
        queue.add(first);
        queue.add(target);
        events.clear();
        final moved = queue.moveToFirst(target);
        final failed = expectLater(moved, throwsStateError);
        if (!throwsDuringPause) gate.completeError(StateError('stop failed'));
        await failed;
        await pumpEventQueue();
        expect(events.where((event) => event.startsWith('resume:')), isEmpty);
        expect(
          events.where((event) => event.startsWith('error:')),
          hasLength(1),
        );
        expect(queue.tasks.first, target);
      },
    );
  }

  test(
    'manual pause cancels pending start and manual resume respects prior stop',
    () async {
      final gate = Completer<void>();
      final first = _Task('a', events)..cleanup = gate.future;
      final second = _Task('b', events);
      queue.add(first);
      queue.add(second);
      events.clear();
      final moved = queue.moveToFirst(second);
      expect(queue.isResumePending, isTrue);
      final paused = queue.pause(second);
      expect(queue.isResumePending, isFalse);
      queue.resume(second);
      queue.resume(second);
      expect(queue.isResumePending, isTrue);
      await pumpEventQueue();
      expect(events.where((event) => event.startsWith('resume:')), isEmpty);
      final canceledStart = queue.pause(second);
      gate.complete();
      await Future.wait([moved, paused, canceledStart]);
      await pumpEventQueue();
      expect(events.where((event) => event.startsWith('resume:')), isEmpty);
      expect(queue.isResumePending, isFalse);
      queue.resume(second);
      expect(events.where((event) => event.startsWith('resume:')), [
        'resume:b',
      ]);
    },
  );

  test(
    'manual controls ignore stale instances and tasks outside the head',
    () async {
      final first = _Task('a', events);
      final second = _Task('b', events);
      queue.restorePausedTasks([first, second]);
      queue.resume(_Task('a', events));
      queue.resume(second);
      await queue.pause(_Task('a', events));
      await queue.pause(second);
      expect(events, isEmpty);
      queue.resume(first);
      expect(events, ['notify', 'resume:a']);
      events.clear();
      queue.resume(first);
      expect(events, isEmpty);
    },
  );

  test(
    'notification pause invalidates a manual start before it reaches the task',
    () async {
      final task = _Task('a', events);
      queue.restorePausedTasks([task]);
      Future<void>? paused;
      onNotify = () {
        onNotify = null;
        paused = queue.pause(task);
      };
      queue.resume(task);
      await paused;
      await pumpEventQueue();
      expect(task.isPaused, isTrue);
      expect(queue.isResumePending, isFalse);
      expect(events.where((event) => event.startsWith('resume:')), isEmpty);
    },
  );

  test(
    'failed stop clears pending-start state and notifies controls',
    () async {
      final gate = Completer<void>();
      final first = _Task('a', events)..cleanup = gate.future;
      final second = _Task('b', events);
      queue.add(first);
      queue.add(second);
      final moved = queue.moveToFirst(second);
      expect(queue.isResumePending, isTrue);
      events.clear();
      final failure = expectLater(moved, throwsStateError);
      gate.completeError(StateError('cannot stop'));
      await failure;
      await pumpEventQueue();
      expect(queue.isResumePending, isFalse);
      expect(events.where((event) => event == 'notify'), hasLength(1));
      expect(second.isPaused, isTrue);
    },
  );

  test(
    'cancel tracks cleanup assigned after removal and gates a replacement start',
    () async {
      final gate = Completer<void>();
      final first = _Task('a', events);
      final replacement = _Task('a', events);
      first.onCancel = () {
        queue.remove(first);
        queue.add(replacement);
        first.cleanup = gate.future;
      };
      queue.add(first);
      events.clear();
      final canceled = queue.cancel(first);
      expect(identical(queue.tasks.single, replacement), isTrue);
      await pumpEventQueue();
      expect(events.where((event) => event.startsWith('resume:')), isEmpty);
      gate.complete();
      await canceled;
      await pumpEventQueue();
      expect(events.where((event) => event.startsWith('resume:')), [
        'resume:a',
      ]);
    },
  );

  test(
    'cancel retains no-auto-advance behavior and ignores stale or recursive requests',
    () async {
      final first = _Task('a', events);
      final next = _Task('b', events);
      var cancels = 0;
      first.onCancel = () {
        cancels++;
        queue.cancel(first);
      };
      queue.add(first);
      queue.add(next);
      events.clear();
      await queue.cancel(_Task('a', events));
      expect(events, isEmpty);
      await queue.cancel(first);
      await queue.cancel(first);
      expect(cancels, 1);
      expect(queue.tasks, [next]);
      expect(next.isPaused, isTrue);
      expect(events.where((event) => event.startsWith('resume:')), isEmpty);
    },
  );

  test(
    'canceling a tail retains pending head start but waits for its cleanup',
    () async {
      final gates = [Completer<void>(), Completer<void>()];
      final first = _Task('a', events)..cleanup = gates[0].future;
      final second = _Task('b', events);
      final tail = _Task('c', events)..cleanup = gates[1].future;
      queue.add(first);
      queue.add(second);
      queue.add(tail);
      events.clear();
      final moved = queue.moveToFirst(second);
      final canceled = queue.cancel(tail);
      gates[0].complete();
      await moved;
      await pumpEventQueue();
      expect(events.where((event) => event.startsWith('resume:')), isEmpty);
      gates[1].complete();
      await canceled;
      await pumpEventQueue();
      expect(events.where((event) => event.startsWith('resume:')), [
        'resume:b',
      ]);
    },
  );

  test('cancel listener pause overrides an older pending start', () async {
    final gate = Completer<void>();
    final first = _Task('a', events)..cleanup = gate.future;
    final second = _Task('b', events);
    final tail = _Task('c', events);
    queue.add(first);
    queue.add(second);
    queue.add(tail);
    final moved = queue.moveToFirst(second);
    Future<void>? paused;
    tail.onCancel = () => paused = queue.pause(second);
    events.clear();
    final canceled = queue.cancel(tail);
    gate.complete();
    await Future.wait([moved, canceled, paused!]);
    await pumpEventQueue();
    expect(second.isPaused, isTrue);
    expect(events.where((event) => event.startsWith('resume:')), isEmpty);
  });

  test(
    'suspension drains removed cancellation and freezes admission until release',
    () async {
      final gate = Completer<void>();
      final removed = _Task('a', events)..cleanup = gate.future;
      final next = _Task('b', events);
      queue.add(removed);
      queue.add(next);
      final canceled = queue.cancel(removed);
      final suspended = queue.suspend();
      expect(identical(suspended, queue.suspend()), isTrue);
      expect(() => queue.add(_Task('c', events)), throwsStateError);
      expect(() => queue.restorePausedTasks([]), throwsStateError);
      expect(() => queue.releaseSuspension(suspended), throwsStateError);
      events.clear();
      queue.resume(next);
      var completed = false;
      suspended.then((_) => completed = true);
      await pumpEventQueue();
      expect(completed, isFalse);
      gate.complete();
      await Future.wait([canceled, suspended]);
      expect(events.where((event) => event.startsWith('resume:')), isEmpty);
      queue.releaseSuspension(suspended);
      expect(next.isPaused, isTrue);
      queue.resume(next);
      expect(next.isPaused, isFalse);
    },
  );

  test(
    'suspension pauses every task and failed drain can be released and retried',
    () async {
      final first = _Task('a', events)
        ..cleanup = Future.error(StateError('cleanup'));
      final second = _Task('b', events);
      queue.restorePausedTasks([first, second]);
      final suspended = queue.suspend();
      await expectLater(suspended, throwsStateError);
      expect(events, containsAll(['pause:a', 'pause:b']));
      queue.releaseSuspension(suspended);
      first.cleanup = null;
      final retry = queue.suspend();
      await retry;
      queue.releaseSuspension(suspended);
      queue.resume(first);
      expect(first.isPaused, isTrue);
      queue.releaseSuspension(retry);
      queue.resume(first);
      expect(first.isPaused, isFalse);
    },
  );

  test('task view rejects mutations but reflects service updates', () {
    final view = queue.tasks;
    final task = _Task('a', events);
    expect(() => view.add(task), throwsUnsupportedError);
    queue.add(task);
    expect(view, [task]);
    expect(() => view.clear(), throwsUnsupportedError);
    expect(() => view[0] = _Task('b', events), throwsUnsupportedError);
    queue.remove(task);
    expect(view, isEmpty);
  });

  test(
    'paused restoration is complete, silent and deduplicated by source identity',
    () {
      final first = _Task('a', events);
      final other = _Task('a', events, type: 18);
      queue.restorePausedTasks([first, _Task('a', events), other]);
      expect(queue.tasks, [first, other]);
      expect(identical(queue.tasks.first, first), isTrue);
      expect(events, isEmpty);
      Iterable<DownloadTask> broken() sync* {
        yield _Task('new', events);
        throw StateError('injected decode failure');
      }

      expect(() => queue.restorePausedTasks(broken()), throwsStateError);
      expect(queue.tasks, [first, other]);
      queue.restorePausedTasks(queue.tasks);
      expect(queue.tasks, [first, other]);
      queue.restorePausedTasks([]);
      expect(queue.tasks, isEmpty);
      expect(events, isEmpty);
    },
  );

  test(
    'restoration rejects active current or incoming tasks without changing state',
    () {
      final running = _Task('a', events);
      queue.add(running);
      events.clear();
      expect(() => queue.restorePausedTasks([]), throwsStateError);
      expect(queue.tasks, [running]);
      running.pause();
      final incoming = _Task('b', events)..resume();
      events.clear();
      expect(() => queue.restorePausedTasks([incoming]), throwsStateError);
      expect(queue.tasks, [running]);
      expect(events, isEmpty);
      incoming.pause();
      queue.restorePausedTasks([incoming]);
      expect(queue.tasks, [incoming]);
    },
  );

  test(
    'pause listener removing the target cannot remove another task or reinsert it',
    () async {
      final first = _Task('a', events);
      final target = _Task('b', events);
      final last = _Task('c', events);
      queue.add(first);
      queue.add(target);
      queue.add(last);
      first.onPause = () => queue.remove(target);
      events.clear();
      await queue.moveToFirst(target);
      expect(queue.tasks, [first, last]);
      expect(events, ['pause:a', 'notify', 'save']);
      expect(last.isPaused, isTrue);
    },
  );

  test(
    'nested notification mutation owns scheduling and outer add does not resume twice',
    () {
      final first = _Task('a', events);
      final second = _Task('b', events);
      onNotify = () {
        onNotify = null;
        queue.add(second);
      };
      queue.add(first);
      expect(queue.tasks, [first, second]);
      expect(events.where((event) => event.startsWith('resume:')), [
        'resume:a',
      ]);
    },
  );

  test(
    'completion recalculates task index after commit callback changes queue',
    () {
      final first = _Task('a', events);
      final target = _Task('b', events);
      final last = _Task('c', events);
      queue.add(first);
      queue.add(target);
      queue.add(last);
      onCommit = () => queue.remove(first);
      events.clear();
      queue.complete(target);
      expect(queue.tasks, [last]);
      expect(events, [
        'commit:b',
        'notify',
        'save',
        'notify',
        'save',
        'resume:c',
      ]);
    },
  );

  test('same task completion cannot recursively commit twice', () {
    final task = _Task('a', events);
    queue.add(task);
    onCommit = () => queue.complete(task);
    events.clear();
    queue.complete(task);
    expect(queue.tasks, isEmpty);
    expect(events, ['commit:a', 'notify', 'save']);
  });

  test(
    'add publishes before resuming head and rejects duplicate source identity',
    () {
      final first = _Task('a', events);
      queue.add(first);
      expect(events, ['notify', 'save', 'resume:a']);
      events.clear();
      queue.add(_Task('a', events));
      expect(events, isEmpty);
      expect(queue.tasks, [first]);
      queue.add(_Task('a', events, type: 18));
      expect(queue.tasks, hasLength(2));
      expect(queue.contains('a', const ComicType(17)), isTrue);
      expect(queue.contains('a', const ComicType(18)), isTrue);
      expect(queue.contains('a', const ComicType(19)), isFalse);
      expect(events, ['notify', 'save', 'resume:a']);
    },
  );

  test(
    'move preserves running or paused state and ignores missing or first task',
    () async {
      final first = _Task('a', events);
      final second = _Task('b', events);
      await queue.moveToFirst(first);
      expect(events, isEmpty);
      queue.add(first);
      queue.add(second);
      events.clear();
      await queue.moveToFirst(second);
      expect(queue.tasks, [second, first]);
      expect(events, ['pause:a', 'notify', 'save', 'resume:b']);
      events.clear();
      await queue.moveToFirst(second);
      await queue.moveToFirst(_Task('b', events));
      expect(events, isEmpty);
      second.pause();
      events.clear();
      await queue.moveToFirst(first);
      expect(queue.tasks, [first, second]);
      expect(events, ['pause:b', 'notify', 'save']);
      expect(first.isPaused, isTrue);
    },
  );

  test(
    'stale callbacks cannot remove replacement and failed commit permits retry',
    () {
      final obsolete = _Task('a', events);
      final replacement = _Task('a', events);
      final next = _Task('b', events);
      queue.add(obsolete);
      queue.remove(obsolete);
      queue.add(replacement);
      queue.add(next);
      events.clear();
      queue.complete(obsolete);
      queue.remove(obsolete);
      queue.moveToFirst(obsolete);
      expect(events, isEmpty);
      expect(identical(queue.tasks.first, replacement), isTrue);
      failCommit = true;
      expect(() => queue.complete(replacement), throwsStateError);
      expect(events, ['commit:a']);
      expect(identical(queue.tasks.first, replacement), isTrue);
      failCommit = false;
      events.clear();
      queue.complete(replacement);
      expect(queue.tasks, [next]);
      expect(events, ['commit:a', 'notify', 'save', 'resume:b']);
      events.clear();
      queue.complete(replacement);
      expect(events, isEmpty);
    },
  );
}

class _Task extends DownloadTask {
  _Task(this.id, this.events, {int type = 17}) : comicType = ComicType(type);
  final List<String> events;
  @override
  final String id;
  @override
  final ComicType comicType;
  Future<void>? cleanup;
  @override
  Future<void> get pendingCleanup => cleanup ?? Future.value();
  bool _paused = true;
  bool awaitingMissing = false;
  @override
  bool get isAwaitingMissingPages => awaitingMissing;
  @override
  void prepareMissingPageRetry() => awaitingMissing = false;
  void Function()? onPause;
  void Function()? onCancel;
  @override
  bool get isPaused => _paused;
  @override
  bool get isError => error;
  bool error = false;
  @override
  double get progress => 1;
  @override
  int get speed => 0;
  @override
  String get title => id;
  @override
  String? get cover => null;
  @override
  String get message => '';
  @override
  void cancel() {
    pause();
    onCancel?.call();
  }

  @override
  void pause() {
    _paused = true;
    events.add('pause:$id');
    onPause?.call();
  }

  @override
  void resume() {
    _paused = false;
    events.add('resume:$id');
  }

  @override
  Map<String, dynamic> toJson() => {'id': id};
  @override
  LocalComic toLocalComic() => LocalComic(
    id: id,
    title: id,
    subtitle: '',
    tags: [],
    directory: id,
    chapters: null,
    cover: '',
    comicType: comicType,
    downloadedChapters: [],
    createdAt: DateTime(2026),
  );
}

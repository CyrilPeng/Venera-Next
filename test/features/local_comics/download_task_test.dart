import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:dio/dio.dart';
import 'package:rhttp/rhttp.dart' as rhttp;
import 'package:path/path.dart' as p;
import 'package:venera_next/foundation/res.dart';
import 'package:venera_next/foundation/operation_failure.dart';
import 'package:venera_next/foundation/app.dart';
import 'package:venera_next/foundation/appdata.dart';
import 'package:venera_next/features/comic_source/comic_source.dart';
import 'package:venera_next/features/local_comics/local_comics.dart';
import 'package:venera_next/network/app_dio.dart' show AppDio, RHttpAdapter;
import 'package:venera_next/network/cloudflare.dart';
import 'package:venera_next/network/images.dart';
import 'support/download_task_fixture.dart';

class _FailedImageAdapter extends RHttpAdapter {
  _FailedImageAdapter(Object error)
    : super(startStreamCall: (_, _, _) async => throw error);

  @override
  Future<rhttp.ClientSettings> get settings async =>
      const rhttp.ClientSettings();
}

void main() {
  const sourceKey = 'download_task_test_source';

  setUp(() {
    ComicSourceManager().remove(sourceKey);
    ComicSourceManager().add(downloadFixtureSource(sourceKey));
    appdata.settings['downloadThreads'] = 1;
    appdata.settings['skipUnavailableDownloadImages'] = false;
    appdata.settings['skipFailedDownloads'] = false;
  });

  tearDown(() {
    ComicSourceManager().remove(sourceKey);
    LocalManager.current?.dispose();
  });

  test(
    'a removed source does not prevent the next download from restoring',
    () async {
      final root = Directory.systemTemp.createTempSync(
        'download-removed-source-',
      );
      App.dataPath = root.path;
      final manager = LocalManager(initializeSources: () async {});
      final task = ImagesDownloadTask(
        storage: manager,
        source: downloadFixtureSource(sourceKey),
        comicId: 'available',
      );
      try {
        File(p.join(root.path, 'downloading_tasks.json')).writeAsStringSync(
          jsonEncode([
            {...task.toJson(), 'source': 'removed', 'comicId': 'unavailable'},
            task.toJson(),
          ]),
        );
        await manager.init();
        expect(manager.downloadingTasks.single.id, 'available');
        expect(manager.downloadingTasks.single.isPaused, isTrue);
      } finally {
        task.dispose();
        manager.dispose();
        root.deleteSync(recursive: true);
      }
    },
  );

  test(
    'global skip default applies only to new tasks, not restored or overridden tasks',
    () {
      final root = Directory.systemTemp.createTempSync('download-default-');
      final storage = DownloadStorageFixture(root.path);
      addTearDown(() => root.deleteSync(recursive: true));
      appdata.settings['skipUnavailableDownloadImages'] = true;
      final task = ImagesDownloadTask(
        storage: storage,
        source: downloadFixtureSource(sourceKey),
        comicId: 'one',
      );
      final override = ImagesDownloadTask(
        storage: storage,
        source: downloadFixtureSource(sourceKey),
        comicId: 'two',
        skipUnavailableImages: false,
      );
      expect(task.skipUnavailableImages, isTrue);
      expect(override.skipUnavailableImages, isFalse);
      final oldSnapshot = task.toJson()..remove('skipUnavailableImages');
      final restored = ImagesDownloadTask.fromJson(storage, oldSnapshot)!;
      expect(restored.skipUnavailableImages, isFalse);
      appdata.settings['skipUnavailableDownloadImages'] = false;
      expect(task.skipUnavailableImages, isTrue);
      expect(task.isPaused, isTrue);
      task.dispose();
      override.dispose();
      restored.dispose();
    },
  );

  test(
    'an expired source login advances once, preserving a sign-in hint after restore',
    () async {
      final root = Directory.systemTemp.createTempSync('download-account-');
      App.dataPath = root.path;
      App.cachePath = root.path;
      final manager = LocalManager(initializeSources: () async {});
      await manager.init();
      appdata.settings['skipFailedDownloads'] = true;
      var calls = 0;
      final task = ImagesDownloadTask(
        storage: manager,
        comicId: 'new',
        comicTitle: 'Not loaded',
        source: downloadFixtureSource(
          sourceKey,
          loadComicInfo: (_) async {
            calls++;
            return const Res.error('Login expired');
          },
        ),
      );
      final next = CompletionQueueTask('other');
      try {
        manager.restorePausedDownloads([task, next]);
        manager.resumeDownload(task);
        await task.debugResumeFuture;
        await pumpEventQueue();
        expect(calls, 1);
        expect(task.requiresLogin, isTrue);
        expect(next.resumes, 1);
        await manager.pendingDownloadTaskWrites;
        manager.restoreDownloadingTasks();
        final restored = manager.downloadingTasks.single;
        expect(restored.isSkipped, isTrue);
        expect(restored.requiresLogin, isTrue);
        expect(restored.title, 'Not loaded');
        restored.dispose();
      } finally {
        await manager.pendingDownloadTaskWrites;
        manager.dispose();
        task.dispose();
        next.dispose();
        root.deleteSync(recursive: true);
      }
    },
  );

  final blockedFailures = [
    (
      name: 'Cloudflare',
      error: CloudflareException('https://example.invalid'),
      attempts: 1,
    ),
    (
      name: 'response body decoding',
      error: rhttp.RhttpUnknownException(
        rhttp.HttpRequest(url: 'https://example.invalid/blocked'),
        'AnyhowException(error decoding response body)',
      ),
      attempts: 7,
    ),
  ];
  for (final failure in blockedFailures) {
    for (final auto in [true, false]) {
      test(
        'blocked first comic keeps its cursor and advances only by policy or menu: ${failure.name}, auto=$auto',
        () async {
          final root = Directory.systemTemp.createTempSync('download-skipped-');
          App.dataPath = root.path;
          App.cachePath = root.path;
          final manager = LocalManager(initializeSources: () async {});
          await manager.init();
          final output = Directory('${manager.path}/blocked')..createSync();
          final attempts = <String>[];
          var recovered = false;
          Stream<ImageDownloadProgress> load(
            String image,
            String? _,
            String _,
            String _,
          ) async* {
            attempts.add(image);
            if (!recovered) throw failure.error;
            final bytes = base64Decode(
              'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAusB9Wl6uwAAAABJRU5ErkJggg==',
            );
            yield ImageDownloadProgress(
              currentBytes: bytes.length,
              totalBytes: bytes.length,
              imageBytes: bytes,
            );
          }

          final task = ImagesDownloadTask.fromJson(manager, {
            'type': 'ImagesDownloadTask',
            'source': sourceKey,
            'comicId': 'blocked',
            'comic': archiveDownloadComic(sourceKey, id: 'blocked').toJson(),
            'path': output.path,
            'cover': 'cover.png',
            'images': {
              '': ['done', 'blocked'],
            },
            'downloadedCount': 1,
            'totalCount': 2,
            'index': 1,
            'chapter': 0,
          }, loadImage: load)!;
          final next = CompletionQueueTask('next');
          try {
            manager.restorePausedDownloads([task, next]);
            appdata.settings['skipFailedDownloads'] = auto;
            manager.resumeDownload(task);
            await waitForDownloadTask(
              () => task.isWaitingToRetry || task.isError,
            );
            for (var attempt = 2; attempt <= failure.attempts; attempt++) {
              task.retryNow();
              await waitForDownloadTask(() => attempts.length == attempt);
              await pumpEventQueue();
            }
            await task.debugResumeFuture;
            await pumpEventQueue();
            expect(task.isSkipped, auto);
            expect(next.resumes, auto ? 1 : 0);
            if (!auto) manager.skipFailedDownload(task);
            await pumpEventQueue();
            expect(next.resumes, 1);
            expect(manager.find(task.id, task.comicType), isNull);
            expect(task.isAwaitingMissingPages, isFalse);
            expect(task.progress, 0.5);
            await manager.pendingDownloadTaskWrites;
            manager.restoreDownloadingTasks();
            final restored = manager.downloadingTasks.single;
            expect(restored.isSkipped, isTrue);
            expect(restored.isPaused, isTrue);
            expect(manager.currentDownloadingTask, isNull);
            expect(restored.progress, 0.5);
            final retry = ImagesDownloadTask.fromJson(
              manager,
              restored.toJson(),
              loadImage: load,
            )!;
            manager.restorePausedDownloads([retry]);
            restored.dispose();
            recovered = true;
            await manager.retrySkippedDownload(retry);
            await pumpEventQueue();
            await retry.debugResumeFuture;
            expect(attempts, List.filled(failure.attempts + 1, 'blocked'));
            expect(manager.downloadingTasks, isEmpty);
            expect(manager.isDownloaded(task.id, task.comicType), isTrue);
            retry.dispose();
          } finally {
            await manager.pendingDownloadTaskWrites;
            manager.dispose();
            task.dispose();
            next.dispose();
            root.deleteSync(recursive: true);
          }
        },
      );
    }
  }

  test(
    'incomplete library pages retain positions across restart and repair without redownloading',
    () async {
      final root = Directory.systemTemp.createTempSync(
        'download-partial-library-',
      );
      App.dataPath = root.path;
      App.cachePath = root.path;
      var manager = LocalManager(initializeSources: () async {});
      await manager.init();
      final output = Directory('${manager.path}/partial')..createSync();
      final bytes = base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAusB9Wl6uwAAAABJRU5ErkJggg==',
      );
      File('${output.path}/cover.png').writeAsBytesSync(bytes);
      var recovered = false;
      final attempts = <String, int>{};
      Stream<ImageDownloadProgress> load(
        String image,
        String? _,
        String _,
        String _,
      ) async* {
        attempts[image] = (attempts[image] ?? 0) + 1;
        if (image == 'missing' && !recovered) {
          final request = RequestOptions(path: image);
          final status = attempts[image] == 1 ? 404 : 401;
          throw DioException.badResponse(
            statusCode: status,
            requestOptions: request,
            response: Response(requestOptions: request, statusCode: status),
          );
        }
        yield ImageDownloadProgress(
          currentBytes: bytes.length,
          totalBytes: bytes.length,
          imageBytes: bytes,
        );
      }

      var task = ImagesDownloadTask.fromJson(manager, {
        'type': 'ImagesDownloadTask',
        'source': sourceKey,
        'comicId': 'partial',
        'comic': archiveDownloadComic(sourceKey, id: 'partial').toJson(),
        'chapters': null,
        'path': output.path,
        'cover': 'file://${output.path}/cover.png',
        'images': {
          '': ['first', 'missing', 'last'],
        },
        'downloadedCount': 0,
        'totalCount': 3,
        'index': 0,
        'chapter': 0,
        'skipUnavailableImages': true,
      }, loadImage: load)!;
      try {
        final next = CompletionQueueTask('next');
        manager.restorePausedDownloads([task, next]);
        manager.resumeDownload(task);
        await task.debugResumeFuture;
        await pumpEventQueue();
        expect(task.isAwaitingMissingPages, isTrue);
        expect(next.resumes, 1);
        expect(manager.find(task.id, task.comicType)!.missingImageCount, 1);
        expect(manager.isDownloaded(task.id, task.comicType), isFalse);
        final images = await manager.getImages(task.id, task.comicType, 1);
        expect(images, [
          'file://${p.normalize(p.join(output.path, '0.png'))}',
          'missing-download://2',
          'file://${p.normalize(p.join(output.path, '2.png'))}',
        ]);
        await manager.saveCurrentDownloadingTasks();
        await manager.pendingDownloadTaskWrites;
        manager.dispose();
        task.dispose();
        manager = LocalManager(initializeSources: () async {});
        await manager.init();
        expect(manager.currentDownloadingTask, isNull);
        expect(manager.find('partial', task.comicType)!.isIncomplete, isTrue);
        expect(
          (await manager.getImages('partial', task.comicType, 1))[1],
          'missing-download://2',
        );
        final restored = manager.downloadingTasks.single as ImagesDownloadTask;
        expect(restored.isAwaitingMissingPages, isTrue);
        task = ImagesDownloadTask.fromJson(
          manager,
          restored.toJson(),
          loadImage: load,
        )!;
        restored.dispose();
        manager.restorePausedDownloads([task]);
        appdata.settings['skipFailedDownloads'] = true;
        await manager.retryMissingPages(task);
        await task.debugResumeFuture;
        await pumpEventQueue();
        expect(task.requiresLogin, isTrue);
        expect(task.isAwaitingMissingPages, isTrue);
        expect(task.isSkipped, isFalse);
        expect(manager.currentDownloadingTask, isNull);
        final afterLoginFailure = ImagesDownloadTask.fromJson(
          manager,
          task.toJson(),
          loadImage: load,
        )!;
        task.dispose();
        task = afterLoginFailure;
        manager.restorePausedDownloads([task]);
        expect(task.requiresLogin, isTrue);
        expect(task.isAwaitingMissingPages, isTrue);
        recovered = true;
        await manager.retryMissingPages(task);
        await task.debugResumeFuture;
        expect(attempts, {'first': 1, 'missing': 3, 'last': 1});
        expect(manager.downloadingTasks, isEmpty);
        expect(manager.find(task.id, task.comicType)!.isIncomplete, isFalse);
        expect(manager.isDownloaded(task.id, task.comicType), isTrue);
      } finally {
        task.pause();
        await task.pendingCleanup;
        await manager.pendingDownloadTaskWrites;
        task.dispose();
        manager.dispose();
        root.deleteSync(recursive: true);
      }
    },
  );

  for (final skip in [false, true]) {
    for (final restore in [false, true]) {
      test(
        'unavailable images retain an incomplete queue: skip=$skip restore=$restore',
        () async {
          final root = Directory.systemTemp.createTempSync('download-missing-');
          final storage = DownloadStorageFixture(root.path);
          final bytes = base64Decode(
            'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAusB9Wl6uwAAAABJRU5ErkJggg==',
          );
          var recovered = false;
          final attempts = <String, int>{};
          Stream<ImageDownloadProgress> load(
            String key,
            String? _,
            String _,
            String _,
          ) async* {
            attempts[key] = (attempts[key] ?? 0) + 1;
            if (key == 'missing.png' && !recovered) {
              final request = RequestOptions(path: key);
              throw DioException.badResponse(
                statusCode: 404,
                requestOptions: request,
                response: Response(requestOptions: request, statusCode: 404),
              );
            }
            yield ImageDownloadProgress(
              currentBytes: bytes.length,
              totalBytes: bytes.length,
              imageBytes: bytes,
            );
          }

          var task = ImagesDownloadTask(
            storage: storage,
            source: downloadFixtureSource(
              sourceKey,
              loadComicPages: (_, _) async =>
                  Res(['first.png', 'missing.png', 'last.png']),
            ),
            comicId: 'missing',
            comic: archiveDownloadComic(sourceKey, id: 'missing'),
            skipUnavailableImages: skip,
            loadThumbnail: (_, _) => Stream.value(
              ImageDownloadProgress(
                currentBytes: bytes.length,
                totalBytes: bytes.length,
                imageBytes: bytes,
              ),
            ),
            loadImage: load,
          );
          try {
            task.resume();
            await task.debugResumeFuture;
            expect(task.isError, !skip);
            expect(task.isAwaitingMissingPages, skip);
            expect(storage.comic?.isIncomplete, skip ? isTrue : isNull);
            expect(storage.completed, isEmpty);
            expect(attempts['last.png'], skip ? 1 : null);
            expect(task.missingImageCount, skip ? 1 : 0);
            expect(
              task.progress,
              skip ? closeTo(2 / 3, 0.001) : closeTo(1 / 3, 0.001),
            );
            if (skip) {
              expect(task.message, contains('Waiting for missing pages'));
            }
            if (restore) {
              await task.pendingCleanup;
              final snapshot =
                  jsonDecode(jsonEncode(task.toJson())) as Map<String, dynamic>;
              task.dispose();
              task = ImagesDownloadTask.fromJson(
                storage,
                snapshot,
                loadImage: load,
              )!;
              expect(task.skipUnavailableImages, skip);
              expect(task.missingImageCount, skip ? 1 : 0);
            }
            recovered = true;
            task.resume();
            await task.debugResumeFuture;
            expect(storage.completed, [same(task)]);
            expect(task.progress, 1);
            expect(task.missingImageCount, 0);
            expect(attempts, {'first.png': 1, 'missing.png': 2, 'last.png': 1});
            for (final index in [0, 1, 2]) {
              expect(File('${task.path}/$index.png').readAsBytesSync(), bytes);
            }
          } finally {
            task.pause();
            await task.pendingCleanup;
            task.dispose();
            root.deleteSync(recursive: true);
          }
        },
      );
    }
  }

  for (final failure in <({String name, Object error})>[
    (
      name: 'Cloudflare challenge',
      error: CloudflareException('https://example'),
    ),
    (
      name: 'invalid certificate',
      error: rhttp.RhttpInvalidCertificateException(
        request: rhttp.HttpRequest(url: 'https://example.invalid/image'),
        message: 'invalid',
      ),
    ),
  ]) {
    test(
      'explicit continuation records ${failure.name} and continues the queue',
      () async {
        final root = Directory.systemTemp.createTempSync('download-continue-');
        final storage = DownloadStorageFixture(root.path);
        final bytes = base64Decode(
          'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAusB9Wl6uwAAAABJRU5ErkJggg==',
        );
        final attempts = <String, int>{};
        Stream<ImageDownloadProgress> load(
          String key,
          String? _,
          String _,
          String _,
        ) async* {
          attempts[key] = (attempts[key] ?? 0) + 1;
          if (key == 'missing.png') {
            // Exercise Dio's wrapping of failures from the native transport.
            final client = AppDio.forImages(
              BaseOptions(responseType: ResponseType.stream),
            )..httpClientAdapter = _FailedImageAdapter(failure.error);
            try {
              await client.request<ResponseBody>(
                'https://example.invalid/image',
              );
            } finally {
              client.close(force: true);
            }
          }
          yield ImageDownloadProgress(
            currentBytes: bytes.length,
            totalBytes: bytes.length,
            imageBytes: bytes,
          );
        }

        final task = ImagesDownloadTask(
          storage: storage,
          source: downloadFixtureSource(
            sourceKey,
            loadComicPages: (_, _) async =>
                Res(['first.png', 'missing.png', 'last.png']),
          ),
          comicId: 'continue-${failure.name}',
          comic: archiveDownloadComic(
            sourceKey,
            id: 'continue-${failure.name}',
          ),
          skipUnavailableImages: true,
          loadThumbnail: (_, _) => Stream.value(
            ImageDownloadProgress(
              currentBytes: bytes.length,
              totalBytes: bytes.length,
              imageBytes: bytes,
            ),
          ),
          loadImage: load,
        );
        try {
          task.resume();
          await task.debugResumeFuture;
          expect(task.isError, isFalse);
          expect(task.isAwaitingMissingPages, isTrue);
          expect(task.missingImageCount, 1);
          expect(attempts, {'first.png': 1, 'missing.png': 1, 'last.png': 1});
          expect(storage.completed, isEmpty);
        } finally {
          task.pause();
          await task.pendingCleanup;
          task.dispose();
          root.deleteSync(recursive: true);
        }
      },
    );
  }

  for (final recovery in ['network', 'resume', 'exhausted']) {
    test(
      'transient image disconnect preserves completed pages: $recovery',
      () async {
        final root = Directory.systemTemp.createTempSync('download-recovery-');
        final storage = DownloadStorageFixture(root.path);
        final bytes = base64Decode(
          'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAusB9Wl6uwAAAABJRU5ErkJggg==',
        );
        var connected = false;
        final attempts = <String, int>{};
        final task = ImagesDownloadTask(
          storage: storage,
          source: downloadFixtureSource(
            sourceKey,
            loadComicPages: (_, _) async => Res(['first.png', 'second.png']),
          ),
          comicId: 'recovery',
          comic: archiveDownloadComic(sourceKey, id: 'recovery'),
          loadThumbnail: (_, _) => Stream.value(
            ImageDownloadProgress(
              currentBytes: bytes.length,
              totalBytes: bytes.length,
              imageBytes: bytes,
            ),
          ),
          loadImage: (key, _, _, _) async* {
            attempts[key] = (attempts[key] ?? 0) + 1;
            if (key == 'second.png' && !connected) {
              throw DioException(
                requestOptions: RequestOptions(
                  path: 'https://example.invalid/second.png',
                ),
                error: rhttp.RhttpConnectionException(
                  rhttp.HttpRequest(url: 'https://example.invalid/second.png'),
                  'offline',
                ),
              );
            }
            yield ImageDownloadProgress(
              currentBytes: bytes.length,
              totalBytes: bytes.length,
              imageBytes: bytes,
            );
          },
        );
        addTearDown(() async {
          task.pause();
          await task.pendingCleanup;
          await task.debugResumeFuture;
          task.dispose();
          root.deleteSync(recursive: true);
        });
        task.resume();
        await waitForDownloadTask(() => task.isWaitingToRetry);
        expect(task.isPaused, isFalse);
        expect(task.isError, isFalse);
        expect(task.message, contains('Waiting to retry'));
        expect(task.progress, 0.5);
        expect(task.toJson()['index'], 1);
        expect(File('${task.path}/0.png').readAsBytesSync(), bytes);
        if (recovery == 'resume') {
          task.pause();
          await task.pendingCleanup;
          await task.debugResumeFuture;
          task.retryNow();
          await pumpEventQueue();
          expect(attempts['second.png'], 1);
          expect(task.isWaitingToRetry, isFalse);
          connected = true;
          task.resume();
        } else if (recovery == 'exhausted') {
          for (var attempt = 2; attempt <= 7; attempt++) {
            task.retryNow();
            await waitForDownloadTask(() => attempts['second.png'] == attempt);
            await pumpEventQueue();
          }
          await task.debugResumeFuture;
          expect(task.isPaused, isTrue);
          expect(task.isError, isTrue);
          expect(task.isWaitingToRetry, isFalse);
          connected = true;
          task.retryNow();
          await pumpEventQueue();
          expect(attempts['second.png'], 7);
          expect(storage.completed, isEmpty);
          task.resume();
        } else {
          connected = true;
          task.retryNow();
        }
        await task.debugResumeFuture;
        expect(task.progress, 1);
        expect(task.isError, isFalse);
        expect(attempts['first.png'], 1);
        expect(attempts['second.png'], recovery == 'exhausted' ? 8 : 2);
        expect(storage.completed, [same(task)]);
        expect(File('${task.path}/0.png').readAsBytesSync(), bytes);
      },
    );
  }

  test(
    'image retry releases the old stream before waiting or opening a new one',
    () async {
      final root = Directory.systemTemp.createTempSync(
        'download-retry-cleanup-',
      );
      final storage = DownloadStorageFixture(root.path);
      final cancelling = Completer<void>();
      final release = Completer<void>();
      final controllers = <StreamController<ImageDownloadProgress>>[];
      var calls = 0;
      final task = ImagesDownloadTask(
        storage: storage,
        source: downloadFixtureSource(
          sourceKey,
          loadComicPages: (_, _) async => Res(['page.png']),
        ),
        comicId: 'cleanup',
        comic: archiveDownloadComic(sourceKey, id: 'cleanup'),
        loadThumbnail: (_, _) => Stream.value(
          ImageDownloadProgress(
            currentBytes: 3,
            totalBytes: 3,
            imageBytes: Uint8List.fromList([1, 2, 3]),
          ),
        ),
        loadImage: (_, _, _, _) {
          calls++;
          final controller = StreamController<ImageDownloadProgress>();
          controllers.add(controller);
          controller.onListen = () =>
              controller.addError(const SocketException('offline'));
          controller.onCancel = () async {
            if (!cancelling.isCompleted) cancelling.complete();
            await release.future;
          };
          return controller.stream;
        },
      );
      addTearDown(() async {
        if (!release.isCompleted) release.complete();
        task.pause();
        await task.pendingCleanup;
        await task.debugResumeFuture;
        task.dispose();
        for (final controller in controllers) {
          unawaited(controller.close());
        }
        root.deleteSync(recursive: true);
      });
      task.resume();
      await cancelling.future;
      task.retryNow();
      await pumpEventQueue();
      expect(calls, 1);
      expect(task.isWaitingToRetry, isFalse);
      release.complete();
      await waitForDownloadTask(() => task.isWaitingToRetry);
      task.cancel();
      await task.pendingCleanup;
      await task.debugResumeFuture;
      task.retryNow();
      await pumpEventQueue();
      expect(calls, 1);
      expect(storage.removed, [same(task)]);
    },
  );

  test(
    'image download retains its injected library across allocation',
    () async {
      final root = Directory.systemTemp.createTempSync('download-owner-');
      final storage = DownloadStorageFixture(root.path);
      final allocated = Completer<void>();
      final release = Completer<void>();
      storage.afterAllocate = () async {
        allocated.complete();
        await release.future;
      };
      final task = ImagesDownloadTask(
        storage: storage,
        source: downloadFixtureSource(
          sourceKey,
          loadComicPages: (_, _) async => Res([]),
        ),
        comicId: 'owned',
        comic: archiveDownloadComic(sourceKey, id: 'owned'),
        loadThumbnail: (_, _) => Stream.value(
          ImageDownloadProgress(
            currentBytes: 3,
            totalBytes: 3,
            imageBytes: Uint8List.fromList([1, 2, 3]),
          ),
        ),
      );
      addTearDown(() async {
        if (!release.isCompleted) release.complete();
        task.pause();
        await task.pendingCleanup;
        await task.debugResumeFuture;
        root.deleteSync(recursive: true);
      });
      task.resume();
      await allocated.future;
      expect(storage.completed, isEmpty);
      release.complete();
      await task.debugResumeFuture;
      expect(task.isError, isFalse);
      expect(storage.saves, 3);
      expect(storage.completed, [same(task)]);
      expect(storage.comic!.id, 'owned');
      expect(File('${task.path}/${storage.comic!.cover}').existsSync(), isTrue);
      task.cancel();
      await task.pendingCleanup;
      expect(storage.removed, [same(task)]);
      expect(Directory('${root.path}/output').existsSync(), isTrue);
    },
  );

  for (final kind in [FailureKind.cancelled, FailureKind.unsupported]) {
    test('download does not retry a structured $kind source result', () async {
      final root = Directory.systemTemp.createTempSync('download-failure-');
      var calls = 0;
      final task = ImagesDownloadTask(
        storage: DownloadStorageFixture(root.path),
        source: downloadFixtureSource(
          sourceKey,
          loadComicInfo: (_) async {
            calls++;
            return Res.failure(
              OperationFailure.message('source stopped', kind: kind),
            );
          },
        ),
        comicId: 'stopped',
      );
      addTearDown(() async {
        task.pause();
        await task.pendingCleanup;
        root.deleteSync(recursive: true);
      });
      task.resume();
      await task.debugResumeFuture;
      expect(calls, 1);
      expect(task.isError, isTrue);
      expect(task.message, contains('source stopped'));
    });
  }

  test('ImagesDownloadTask rejects unsupported image data', () async {
    final dataDir = Directory.systemTemp.createTempSync(
      'venera-download-data-',
    );
    final cacheDir = Directory.systemTemp.createTempSync(
      'venera-download-cache-',
    );
    final downloadDir = Directory.systemTemp.createTempSync(
      'venera-download-task-',
    );
    addTearDown(() {
      if (dataDir.existsSync()) {
        dataDir.deleteSync(recursive: true);
      }
      if (cacheDir.existsSync()) {
        cacheDir.deleteSync(recursive: true);
      }
      if (downloadDir.existsSync()) {
        downloadDir.deleteSync(recursive: true);
      }
    });

    App.dataPath = dataDir.path;
    App.cachePath = cacheDir.path;
    Stream<ImageDownloadProgress> loadImage(
      String imageKey,
      String? sourceKey,
      String cid,
      String eid,
    ) => Stream.value(
      ImageDownloadProgress(
        currentBytes: 1,
        totalBytes: 1,
        imageBytes: Uint8List.fromList([1]),
      ),
    );

    final task = ImagesDownloadTask.fromJson(LocalManager(), {
      'type': 'ImagesDownloadTask',
      'source': sourceKey,
      'comicId': 'comic-1',
      'comic': {
        'title': 'Test Comic',
        'subtitle': '',
        'cover': 'cover.jpg',
        'description': '',
        'tags': <String, List<String>>{},
        'chapters': null,
        'sourceKey': sourceKey,
        'comicId': 'comic-1',
      },
      'chapters': null,
      'path': downloadDir.path,
      'cover': 'cover.jpg',
      'images': {
        '': ['image-1'],
      },
      'downloadedCount': 0,
      'totalCount': 1,
      'index': 0,
      'chapter': 0,
    }, loadImage: loadImage)!;

    task.resume();
    await task.debugResumeFuture!.timeout(const Duration(seconds: 1));

    expect(task.isError, isTrue);
    expect(task.message, contains('Unsupported image data'));
    expect(
      File('${downloadDir.path}${Platform.pathSeparator}0.').existsSync(),
      isFalse,
    );
  });
}

import 'dart:async';
import 'dart:isolate';

import 'package:venera_saf/venera_saf.dart';
import 'package:venera_next/features/comic_storage/comic_storage.dart';
import 'package:venera_next/foundation/app.dart';
import 'package:venera_next/features/comic_source/comic_source_api.dart';
import 'package:venera_next/foundation/comic_type.dart';
import 'download_task_storage.dart';
import 'local_comic_model.dart';
import 'package:venera_next/foundation/log.dart';
import 'package:venera_next/foundation/translations.dart';
import 'package:venera_next/network/file_downloader.dart';
import 'package:venera_next/foundation/file_interaction.dart';
import 'package:zip_flutter/zip_flutter.dart';

import 'download_task.dart';
import 'download_retry.dart';

class ArchiveDownloadTask extends DownloadTask {
  final String archiveUrl;

  final ComicDetails comic;

  late ComicSource source;

  /// Download comic by archive url
  ///
  /// Currently only support zip file and comics without chapters
  ArchiveDownloadTask(
    this.archiveUrl,
    this.comic, {
    required DownloadTaskStorage storage,
    FileDownloader Function(String, String)? createDownloader,
    Future<void> Function(String, String)? extractArchive,
  }) : _storage = storage,
       _createDownloader =
           createDownloader ?? ((url, path) => FileDownloader(url, path)),
       _extract = extractArchive ?? _extractArchive {
    source = ComicSource.find(comic.sourceKey)!;
  }

  final FileDownloader Function(String, String) _createDownloader;
  final Future<void> Function(String, String) _extract;
  FileDownloader? _downloader;
  int _generation = 0;
  Future<void>? _runFuture;
  Future<void>? _stopFuture;
  Future<void>? _cleanup;
  Directory? _workspace;
  String? _ownedOutputPath;
  final DownloadTaskStorage _storage;
  DownloadRetry? _retry;

  @override
  bool get isWaitingToRetry => _isRunning && (_retry?.isWaiting ?? false);

  @override
  void retryNow() {
    if (_isRunning) _retry?.wake();
  }

  Future<void> _clearOwnedOutput() async {
    final outputPath = _ownedOutputPath;
    if (outputPath == null) return;
    // A successfully registered comic owns its files, even if cancellation
    // arrived while a prior run was finishing. Use the original manager.
    if (_storage.find(id, comicType) != null) {
      _ownedOutputPath = null;
      return;
    }
    final directory = Directory(outputPath);
    if (await directory.exists()) await directory.delete(recursive: true);
    _ownedOutputPath = null;
  }

  Future<void> _clearWorkspace() async {
    final workspace = _workspace;
    if (workspace == null) return;
    try {
      if (await workspace.exists()) await workspace.delete(recursive: true);
      if (identical(_workspace, workspace)) _workspace = null;
    } catch (error, stack) {
      // A completed database commit remains successful if temporary cleanup
      // fails. Retain the path so a later cleanup can retry.
      Log.error('Download', error, stack);
    }
  }

  bool _isCurrent(int generation) => _isRunning && generation == _generation;

  Future<void> get pendingRun => _runFuture ?? Future.value();

  @override
  Future<void> get pendingCleanup =>
      Future.wait<void>([?_runFuture, ?_stopFuture, ?_cleanup]).then((_) {});

  void _stop() {
    _generation++;
    _isRunning = false;
    _retry?.cancel();
    _speed = 0;
    final downloader = _downloader;
    _downloader = null;
    if (downloader != null) {
      _stopFuture = downloader.stop().catchError((
        Object error,
        StackTrace stack,
      ) {
        Log.error('Download', error, stack);
      });
    }
  }

  String _message = "Fetching comic info...".tl;

  bool _isRunning = false;

  bool _isError = false;

  void _setError(String message, {DownloadQueueFailure? remote}) {
    _stop();
    _isError = true;
    _message = message;
    requiresLogin = remote == DownloadQueueFailure.login;
    if (remote != null) _storage.onRemoteDownloadFailure(this);
    notifyListeners();
    Log.error("Download", message);
  }

  @override
  void cancel() {
    _stop();
    path = null;
    _storage.removeTask(this);
    final stopped = pendingCleanup;
    _cleanup =
        () async {
          await stopped;
          await _clearWorkspace();
          await _clearOwnedOutput();
        }().catchError((Object error, StackTrace stack) {
          Log.error('Download', error, stack);
        });
  }

  @override
  ComicType get comicType => ComicType(source.key.hashCode);

  @override
  String? get cover => comic.cover;

  @override
  String get id => comic.id;

  @override
  bool get isError => _isError;

  @override
  bool get isPaused => !_isRunning;

  @override
  void dispose() {
    _stop();
    super.dispose();
  }

  @override
  String get message => isWaitingToRetry
      ? 'Connection interrupted. Waiting to retry...'.tl
      : _message;

  int _currentBytes = 0;

  int _expectedBytes = 0;

  int _speed = 0;

  @override
  void pause() {
    _stop();
    _message = "Paused".tl;
    notifyListeners();
  }

  @override
  double get progress =>
      _expectedBytes == 0 ? 0 : _currentBytes / _expectedBytes;

  @override
  void resume() {
    if (_isRunning || isSkipped) return;
    requiresLogin = false;
    final prior = pendingCleanup;
    final generation = ++_generation;
    _isRunning = true;
    _retry = DownloadRetry(
      isActive: () => _isCurrent(generation),
      onWaitingChanged: () {
        if (_isCurrent(generation)) notifyListeners();
      },
    );
    _isError = false;
    _message = "Downloading...".tl;
    _runFuture = _resume(generation, prior).catchError((
      Object error,
      StackTrace stack,
    ) {
      if (!_isCurrent(generation)) return;
      Log.error('Download', error, stack);
      _setError('Error: $error');
    });
  }

  Future<void> _resume(int generation, Future<void> prior) async {
    // Native extraction cannot be interrupted; drain the previous run before
    // another run touches its archive or output directory.
    await prior;
    if (!_isCurrent(generation)) return;
    notifyListeners();
    if (!_isCurrent(generation)) return;
    if (path == null) {
      final manager = _storage;
      final allocation = await manager.allocateDownloadDirectory(
        comic.id,
        comicType,
        comic.title,
      );
      final dir = allocation.directory;
      if (allocation.isNew) {
        _ownedOutputPath = dir.path;
      }
      if (!_isCurrent(generation)) return;
      if (!(await dir.exists())) await dir.create();
      if (!_isCurrent(generation)) return;
      path = dir.path;
    }
    final outputPath = path!;
    // Retain this task-owned workspace across pause/resume for range-download
    // sidecars, but never share it with another task or task instance.
    final workspace = _workspace ??= await Directory(
      App.cachePath,
    ).createTemp('archive-download-');
    if (!_isCurrent(generation)) return;
    final archiveFile = File(FilePath.join(workspace.path, 'download.zip'));
    Log.info("Download", "Downloading $archiveUrl");
    final bool isDownloaded;
    try {
      isDownloaded = await _retry!.run(() async {
        final downloader = _downloader = _createDownloader(
          archiveUrl,
          archiveFile.path,
        );
        var completed = false;
        try {
          await for (final status in downloader.start()) {
            if (!_isCurrent(generation)) return false;
            _currentBytes = status.downloadedBytes;
            _expectedBytes = status.totalBytes;
            _message =
                "${bytesToReadableString(_currentBytes)}/${bytesToReadableString(_expectedBytes)}";
            _speed = status.bytesPerSecond;
            completed = status.isFinished;
            notifyListeners();
          }
          return completed;
        } finally {
          await downloader.stop();
          if (identical(_downloader, downloader)) _downloader = null;
          if (_isCurrent(generation)) _speed = 0;
        }
      });
    } catch (error, stack) {
      if (!_isCurrent(generation)) return;
      Log.error('Download', error, stack);
      _setError('Error: $error', remote: downloadQueueFailure(error));
      return;
    }
    if (!_isCurrent(generation)) return;
    if (!isDownloaded) {
      _setError("Error: Download failed");
      return;
    }
    try {
      await _extract(archiveFile.path, outputPath);
    } catch (error) {
      if (_isCurrent(generation)) {
        _setError("Failed to extract archive: $error");
      }
      return;
    }
    if (!_isCurrent(generation)) return;
    _storage.completeTask(this);
    _ownedOutputPath = null;
    _isRunning = false;
    _speed = 0;
    await _clearWorkspace();
  }

  static Future<void> _extractArchive(String archive, String outDir) async {
    var out = Directory(outDir);
    if (out is AndroidDirectory) {
      // Saf directory can't be accessed by native code.
      final staging = await File(archive).parent.createTemp('extract-');
      try {
        final cacheDir = staging.path;
        await Isolate.run(() {
          ZipFile.openAndExtract(archive, cacheDir);
        });
        await copyDirectoryIsolate(staging, out);
      } finally {
        await staging.deleteIgnoreError(recursive: true);
      }
    } else {
      await Isolate.run(() {
        ZipFile.openAndExtract(archive, outDir);
      });
    }
  }

  @override
  int get speed => _speed;

  @override
  String get title => comic.title;

  @override
  Map<String, dynamic> toJson() {
    return {
      "type": "ArchiveDownloadTask",
      "archiveUrl": archiveUrl,
      if (isSkipped) 'skipped': true,
      if (isSkipped && requiresLogin) 'requiresLogin': true,
      "comic": comic.toJson(),
      "path": path,
    };
  }

  static ArchiveDownloadTask? fromJson(
    DownloadTaskStorage storage,
    Map<String, dynamic> json,
  ) {
    if (json["type"] != "ArchiveDownloadTask") {
      return null;
    }
    final comic = ComicDetails.fromJson(json["comic"]);
    final archiveUrl = json['archiveUrl'] as String;
    final path = json['path'] as String?;
    if (ComicSource.find(comic.sourceKey) == null) return null;
    return ArchiveDownloadTask(archiveUrl, comic, storage: storage)
      ..path = path
      ..isSkipped = json['skipped'] == true
      ..requiresLogin =
          json['skipped'] == true && json['requiresLogin'] == true;
  }

  String _findCover() {
    final files = sortedComicImageEntries(
      Directory(path!).listSync().whereType<File>(),
      nameOf: (file) => file.name,
    );
    final cover = findNamedComicCover(files, nameOf: (file) => file.name);
    return (cover ?? files.first).name;
  }

  @override
  LocalComic toLocalComic() {
    return LocalComic(
      id: comic.id,
      title: title,
      subtitle: comic.subTitle ?? '',
      tags: comic.tags.entries.expand((e) {
        return e.value.map((v) => "${e.key}:$v");
      }).toList(),
      directory: Directory(path!).name,
      chapters: null,
      cover: _findCover(),
      comicType: ComicType(source.key.hashCode),
      downloadedChapters: [],
      createdAt: DateTime.now(),
    );
  }
}

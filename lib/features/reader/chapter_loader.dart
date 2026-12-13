import 'package:dio/dio.dart' show DioException;
import 'package:flutter_qjs/flutter_qjs.dart' show JSError;
import 'package:venera_next/features/comic_source/comic_source_api.dart';
import 'package:venera_next/features/local_comics/local.dart';
import 'package:venera_next/foundation/comic_type.dart';
import 'package:venera_next/foundation/log.dart';
import 'package:venera_next/foundation/operation_failure.dart';
import 'package:venera_next/foundation/translations.dart';
import 'package:venera_next/network/request_scope.dart';

import 'chapter_image_loader.dart';

class LocalComicFilesUnavailable implements Exception {
  const LocalComicFilesUnavailable(this.path);

  final String path;

  @override
  String toString() {
    final message =
        'Local comic files are unavailable. Check the storage location or restore the files.'
            .tl;
    return '$message\n$path';
  }
}

/// Resolve downloaded chapters by ID, independently of the current source's
/// chapter order. Database download records do not guarantee files still exist.
/// Each call owns a child of [scope], propagating cancellation to source calls
/// and checking it before publishing results or online recovery callbacks.
Future<List<String>> loadReaderChapterImages({
  required String comicId,
  required ComicType type,
  required int chapter,
  required ComicChapters? chapters,
  void Function()? onOnlineFallback,
  RequestScope? scope,
}) async {
  scope?.check();
  final chapterId = chapters?.ids.elementAtOrNull(chapter - 1);
  if (chapters != null && chapterId == null) {
    throw RangeError('Invalid chapter');
  }
  final manager = LocalManager();
  final local = manager.find(comicId, type);
  final source = type == ComicType.local
      ? null
      : ComicSource.fromIntKey(type.value);
  final downloaded =
      local != null &&
      (chapters == null
          ? local.chapters == null
          : local.downloadedChapters.contains(chapterId));
  return ChapterImageLoader(
    readLocal: type == ComicType.local || downloaded
        ? () => manager.getImages(comicId, type, chapterId ?? chapter)
        : null,
    loadOnline: source?.loadComicPages == null
        ? null
        : () async {
            final result = await source!.loadComicPages!(comicId, chapterId);
            if (result.error) {
              final failure = result.failure;
              final cause = failure is OperationFailure
                  ? failure.cause ?? failure
                  : failure ?? OperationFailure.message(result.errorMessage!);
              final stack = failure?.stackTrace ?? StackTrace.current;
              final request = RequestScope.current;
              if (request?.isCancelled == true && _isSourceReadFailure(cause)) {
                // The original call has finished. A late HTTP/JS rejection is
                // still diagnostic, but cannot become an unsaved-data error.
                // Resource release and persistence failures retain their type.
                Log.error('Cancelled chapter read', cause, stack);
                request!.check();
              }
              Error.throwWithStackTrace(cause, stack);
            }
            return result.data;
          },
    localPath: local?.baseDir ?? manager.path,
    onLocalFailure: (error, stack) => Log.error('Local chapter', {
      'comicId': comicId,
      'comicType': type.value,
      'chapterId': chapterId,
      'storageRoot': manager.path,
      'comicDirectory': local?.baseDir,
      'error': error.toString(),
    }, stack),
    localUnavailable: LocalComicFilesUnavailable.new,
    sourceUnavailable: OperationFailure.message(
      'Comic source is unavailable'.tl,
      kind: FailureKind.unsupported,
    ),
  ).load(scope: scope, onOnlineFallback: onOnlineFallback);
}

bool _isSourceReadFailure(Object error) {
  final visited = Set<Object>.identity();
  while (visited.add(error)) {
    if (error is OperationFailure) {
      final cause = error.cause;
      if (cause == null) return true;
      error = cause;
    } else if (error is DioException) {
      final cause = error.error;
      if (cause == null) return true;
      error = cause;
    } else {
      break;
    }
  }
  // QuickJS converts Error/RangeError rejections to JSError, not Dart Error.
  // Structured cleanup failures are kept above rather than reduced to a cause.
  return error is String ||
      error is JSError ||
      error is StateError ||
      error is ArgumentError ||
      error is FormatException ||
      error is UnsupportedError;
}

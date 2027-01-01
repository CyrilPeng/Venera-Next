import 'package:flutter/foundation.dart' show ChangeNotifier;
import 'package:venera_next/foundation/comic_type.dart';
import 'local_comic_model.dart';

abstract class DownloadTask with ChangeNotifier {
  /// 0-1
  double get progress;

  bool get isError;

  bool get isPaused;

  bool get isWaitingToRetry => false;

  bool get isAwaitingMissingPages => false;

  /// Only the queue and snapshot decoder change this flag. A failed comic
  /// keeps its cursor, but is never published as a readable local comic.
  bool isSkipped = false;
  bool requiresLogin = false;

  bool get isRetained => isAwaitingMissingPages || isSkipped;

  /// Queue-only preparation; publication and scheduling belong to the queue.
  void prepareMissingPageRetry() {}

  /// A failed repair still belongs to the library, unlike a failed first run.
  bool restoreFailedPageRepair() => false;

  /// A network/foreground hint may wake an existing wait, never resume a task.
  void retryNow() {}

  /// bytes per second
  int get speed;

  void cancel();

  void pause();

  /// Work already accepted by pause/cancel, including transfer and file cleanup.
  Future<void> get pendingCleanup;

  void resume();

  String get title;

  String? get cover;

  String get message;

  /// root path for the comic. If null, the task is not scheduled.
  String? path;

  /// convert current state to json, which can be used to restore the task
  Map<String, dynamic> toJson();

  LocalComic toLocalComic();

  String get id;

  ComicType get comicType;

  @override
  bool operator ==(Object other) {
    return other is DownloadTask &&
        other.id == id &&
        other.comicType == comicType;
  }

  @override
  int get hashCode => Object.hash(id, comicType);
}

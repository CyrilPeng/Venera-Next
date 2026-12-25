import 'dart:isolate';

import 'package:sqlite3/sqlite3.dart';

import 'favorite_models.dart';
import 'favorites_repository.dart';

/// Read-only favorite queries executed in an isolate on its own read-only
/// connection. Only plain data crosses the isolate boundary; the caller keeps
/// ownership of queueing, connection generations and result publication.
class FavoritesReadQueries {
  FavoritesReadQueries._();

  /// Reference counts per identity across the given folders.
  static Future<Map<(String, int), int>> identityCounts(
    List<String> folders,
    String dbPath,
  ) => _read(dbPath, (repository) {
    final identities = <(String, int), int>{};
    for (final folder in folders) {
      for (final identity in repository.identities(folder)) {
        identities[identity] = (identities[identity] ?? 0) + 1;
      }
    }
    return identities;
  });

  static Future<List<FavoriteItem>> folderComics(
    String folder,
    String dbPath,
  ) => _read(dbPath, (repository) => repository.getFolderComics(folder));

  static Future<List<FavoriteItem>> allComics(
    List<String> folders,
    String dbPath,
  ) => _read(dbPath, (repository) => repository.getAllComics(folders));

  static Future<T> _read<T>(
    String dbPath,
    T Function(FavoritesRepository repository) query,
  ) => Isolate.run(() {
    final db = sqlite3.open(dbPath, mode: OpenMode.readOnly);
    try {
      return query(FavoritesRepository(db));
    } finally {
      db.dispose();
    }
  });
}

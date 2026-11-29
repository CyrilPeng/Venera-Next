import 'package:venera_next/foundation/sqlite_transaction.dart';
import 'package:sqlite3/sqlite3.dart';
import 'favorite_models.dart';
import 'favorite_row.dart';
import 'favorite_folder.dart';
import 'favorite_folder_name.dart';
import 'package:uuid/uuid.dart';

/// Favorite persistence on a caller-owned connection; no cache or notifications.
class FavoritesRepository {
  FavoritesRepository(this.db);
  final Database db;

  void initializeMetadata() => _transaction(() {
    db.execute(
      'CREATE TABLE IF NOT EXISTS folder_order (folder_name TEXT PRIMARY KEY, order_value INT);',
    );
    db.execute(
      'CREATE TABLE IF NOT EXISTS folder_sync (folder_name TEXT PRIMARY KEY, source_key TEXT, source_folder TEXT);',
    );
  });

  bool get needsHierarchyMigration =>
      db.select('PRAGMA user_version;').single.values.single == 0;

  bool get _hasHierarchy => _columns('folder_order').contains('folder_id');

  void initializeHierarchy() => _transaction(() {
    final version = db.select('PRAGMA user_version;').single.values.single;
    if (version != 0 && version != 1) {
      throw const FormatException('Unsupported favorite hierarchy version');
    }
    if (version == 1) {
      if (!_columns('folder_order').containsAll(['folder_id', 'parent_id'])) {
        throw const FormatException('Missing favorite hierarchy metadata');
      }
      folderTree();
      return;
    }
    if (_hasHierarchy) {
      throw const FormatException('Incomplete favorite hierarchy migration');
    }
    final folders = folderNames();
    db.execute('ALTER TABLE folder_order ADD COLUMN folder_id TEXT;');
    db.execute('ALTER TABLE folder_order ADD COLUMN parent_id TEXT;');
    // Legacy metadata can contain duplicates and stale entries. Preserve its
    // effective order without moving or rewriting any comic table.
    db.execute('DELETE FROM folder_order;');
    for (final (index, name) in folders.indexed) {
      db.execute(
        'INSERT INTO folder_order (folder_name, order_value, folder_id, parent_id) VALUES (?, ?, ?, NULL);',
        [name, index, const Uuid().v4()],
      );
    }
    // Table constraints use SQLite's reserved autoindex namespace, so indexes
    // cannot claim a legitimate legacy or future comic-folder name.
    String migratedOrder;
    do {
      migratedOrder = '_favorite_hierarchy_${const Uuid().v4()}';
    } while (db.select(
      'SELECT 1 FROM sqlite_master WHERE name = ? COLLATE NOCASE;',
      [migratedOrder],
    ).isNotEmpty);
    db.execute('''
      CREATE TABLE ${_table(migratedOrder)} (
        folder_name TEXT PRIMARY KEY, order_value INT,
        folder_id TEXT NOT NULL UNIQUE, parent_id TEXT
      );
    ''');
    db.execute('''
      INSERT INTO ${_table(migratedOrder)}
        (folder_name, order_value, folder_id, parent_id)
      SELECT folder_name, order_value, folder_id, parent_id FROM folder_order;
    ''');
    db.execute('DROP TABLE folder_order;');
    db.execute('ALTER TABLE ${_table(migratedOrder)} RENAME TO folder_order;');
    db.execute('PRAGMA user_version = 1;');
    folderTree();
  });

  FavoriteFolderTree folderTree() {
    final names = _storedFolderNames();
    if (!_hasHierarchy) return FavoriteFolderTree.flat(folderNames());
    final rows = db.select(
      'SELECT folder_name, order_value, folder_id, parent_id FROM folder_order;',
    );
    if (rows.length != names.length ||
        rows.any((row) => !names.contains(row['folder_name']))) {
      throw const FormatException('Favorite hierarchy does not match folders');
    }
    return FavoriteFolderTree([
      for (final row in rows)
        if (row['folder_id'] is String &&
            row['folder_name'] is String &&
            row['order_value'] is int &&
            (row['parent_id'] == null || row['parent_id'] is String))
          FavoriteFolder(
            id: row['folder_id'] as String,
            name: row['folder_name'] as String,
            parentId: row['parent_id'] as String?,
            order: row['order_value'] as int,
          )
        else
          throw const FormatException('Invalid favorite hierarchy metadata'),
    ]);
  }

  void moveFolder(String name, String? parentId) => _transaction(() {
    final tree = folderTree();
    final folder = tree.named(name);
    if (folder == null) throw StateError('Favorite folder no longer exists');
    if (folder.parentId == parentId) return;
    if (parentId != null) {
      final parent = tree.identified(parentId);
      if (parent == null ||
          parent.parentId != null ||
          parent.id == folder.id ||
          tree.childrenOf(folder.id).isNotEmpty) {
        throw StateError('A favorite folder can have at most two levels');
      }
    }
    final siblings = tree.childrenOf(parentId);
    db.execute(
      'UPDATE folder_order SET parent_id = ?, order_value = ? WHERE folder_id = ?;',
      [parentId, siblings.isEmpty ? 0 : siblings.last.order + 1, folder.id],
    );
  });

  Set<String> _columns(String folder) => db
      .select('PRAGMA table_info(${_table(folder)});')
      .map((row) => row['name'] as String)
      .toSet();

  void migrateTranslatedTags(
    List<String> folders,
    String Function(List<String>) translate,
  ) => _transaction(() {
    for (final folder in folders) {
      if (_columns(folder).contains('translated_tags')) continue;
      db.execute(
        'ALTER TABLE ${_table(folder)} ADD COLUMN translated_tags TEXT;',
      );
      for (final item in getFolderComics(folder)) {
        db.execute(
          'UPDATE ${_table(folder)} SET translated_tags = ? WHERE id = ? AND type = ?;',
          [translate(item.tags), item.id, item.type.value],
        );
      }
    }
  });

  bool isPreparedForFollowUpdates(String folder) => _columns(
    folder,
  ).containsAll(['last_update_time', 'has_new_update', 'last_check_time']);

  void prepareForFollowUpdates(String folder, {required bool clearData}) =>
      _transaction(() {
        final columns = _columns(folder);
        for (final (name, type) in [
          ('last_update_time', 'TEXT'),
          ('has_new_update', 'INT'),
          ('last_check_time', 'INT'),
        ]) {
          if (!columns.contains(name)) {
            db.execute('ALTER TABLE ${_table(folder)} ADD COLUMN $name $type;');
          }
        }
        if (clearData) {
          db.execute('UPDATE ${_table(folder)} SET has_new_update = 0;');
        }
      });

  void createFolder(String folder, {String? parentId}) => _transaction(() {
    if (folder.isEmpty ||
        folder == 'folder_order' ||
        folder == 'folder_sync' ||
        folder.toLowerCase().startsWith('sqlite_')) {
      throw const FormatException('Invalid favorite folder name');
    }
    final hierarchical = _hasHierarchy;
    if (parentId != null &&
        (!hierarchical ||
            folderTree().identified(parentId) == null ||
            folderTree().identified(parentId)!.parentId != null)) {
      throw StateError('Parent must be a first-level favorite folder');
    }
    db.execute('''
      CREATE TABLE ${_table(folder)} (
        id TEXT, name TEXT, author TEXT, type INT, tags TEXT, cover_path TEXT,
        time TEXT, display_order INT, translated_tags TEXT,
        PRIMARY KEY (id, type)
      );
    ''');
    if (hierarchical) {
      final siblings = db.select(
        'SELECT MAX(order_value) AS value FROM folder_order WHERE parent_id IS ?;',
        [parentId],
      );
      db.execute(
        'INSERT INTO folder_order (folder_name, order_value, folder_id, parent_id) VALUES (?, ?, ?, ?);',
        [
          folder,
          (siblings.single['value'] as int? ?? -1) + 1,
          const Uuid().v4(),
          parentId,
        ],
      );
    }
  });

  void renameFolder(String before, String after) => _transaction(() {
    if (before == after) return;
    var source = before;
    if (favoriteFolderNameKey(before) == favoriteFolderNameKey(after)) {
      // SQLite rejects case-only ALTER TABLE. Both steps share this transaction.
      String temporary;
      do {
        temporary = '_favorite_rename_${const Uuid().v4()}';
      } while (db.select(
        'SELECT 1 FROM sqlite_master WHERE name = ? COLLATE NOCASE;',
        [temporary],
      ).isNotEmpty);
      db.execute(
        'ALTER TABLE ${_table(before)} RENAME TO ${_table(temporary)};',
      );
      source = temporary;
    }
    db.execute('ALTER TABLE ${_table(source)} RENAME TO ${_table(after)};');
    db.execute(
      'UPDATE folder_order SET folder_name = ? WHERE folder_name = ?;',
      [after, before],
    );
    db.execute(
      'UPDATE folder_sync SET folder_name = ? WHERE folder_name = ?;',
      [after, before],
    );
  });

  void linkFolderToNetwork(String folder, String source, String networkFolder) {
    db.execute(
      'INSERT OR REPLACE INTO folder_sync (folder_name, source_key, source_folder) VALUES (?, ?, ?);',
      [folder, source, networkFolder],
    );
  }

  bool isLinkedToNetworkFolder(
    String folder,
    String source,
    String networkFolder,
  ) => db.select(
    'SELECT 1 FROM folder_sync WHERE folder_name = ? AND source_key = ? AND source_folder = ?;',
    [folder, source, networkFolder],
  ).isNotEmpty;

  (String?, String?) findLinked(String folder) {
    final rows = db.select(
      'SELECT source_key, source_folder FROM folder_sync WHERE folder_name = ?;',
      [folder],
    );
    return rows.isEmpty
        ? (null, null)
        : (rows.first['source_key'], rows.first['source_folder']);
  }

  Map<String, List<(String, int)>> deleteComics(
    List<String> folders,
    Iterable<(String, int)> identities, {
    String? schema,
  }) => _transaction(() {
    final requested = identities.toSet();
    final removed = <String, List<(String, int)>>{};
    for (final folder in folders) {
      for (final (id, type) in requested) {
        _removeRecord(folder, id, type, schema: schema);
        if (db.updatedRows > 0) (removed[folder] ??= []).add((id, type));
      }
    }
    return removed;
  });

  void deleteFolder(String folder) => _transaction(() {
    if (_hasHierarchy) {
      final tree = folderTree();
      final target = tree.named(folder);
      if (target == null) throw StateError('Favorite folder no longer exists');
      if (tree.childrenOf(target.id).isNotEmpty) {
        throw StateError('Move subfolders before deleting this folder');
      }
    }
    db.execute('DROP TABLE ${_table(folder)};');
    db.execute('DELETE FROM folder_order WHERE folder_name = ?;', [folder]);
    db.execute('DELETE FROM folder_sync WHERE folder_name = ?;', [folder]);
  });

  bool addComic(
    String folder,
    FavoriteItem item, {
    required String translatedTags,
    required bool append,
    int? order,
    String? updateTime,
    String? schema,
  }) => _transaction(() {
    if (comicExists(folder, item.id, item.type.value, schema: schema)) {
      return false;
    }
    final position =
        order ??
        (append
            ? maxValue(folder, schema: schema) + 1
            : minValue(folder, schema: schema) - 1);
    db.execute(
      '''
      INSERT INTO ${_qualifiedTable(folder, schema)}
        (id, name, author, type, tags, cover_path, time, translated_tags, display_order)
      VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?);
    ''',
      [
        item.id,
        item.name,
        item.author,
        item.type.value,
        item.tags.join(','),
        item.coverPath,
        item.time,
        translatedTags,
        position,
      ],
    );
    if (updateTime != null &&
        db
            .select(
              'PRAGMA ${schema == null ? '' : '${_table(schema)}.'}table_info(${_table(folder)});',
            )
            .any((row) => row['name'] == 'last_update_time')) {
      db.execute(
        'UPDATE ${_qualifiedTable(folder, schema)} SET last_update_time = ? WHERE id = ? AND type = ?;',
        [updateTime, item.id, item.type.value],
      );
    }
    return true;
  });

  void updateOrder(List<String> folders) => _transaction(() {
    if (_hasHierarchy) {
      final tree = folderTree();
      if (folders.toSet().length != folders.length ||
          folders.any((name) => tree.named(name) == null)) {
        throw StateError('Favorite folder order is stale');
      }
      final positions = <String?, int>{};
      for (final name in folders) {
        final folder = tree.named(name)!;
        final order = positions.update(
          folder.parentId,
          (value) => value + 1,
          ifAbsent: () => 0,
        );
        db.execute(
          'UPDATE folder_order SET order_value = ? WHERE folder_id = ?;',
          [order, folder.id],
        );
      }
      return;
    }
    for (var i = 0; i < folders.length; i++) {
      db.execute(
        'INSERT OR REPLACE INTO folder_order (folder_name, order_value) VALUES (?, ?);',
        [folders[i], i],
      );
    }
  });

  void addTagTo(String folder, String id, String tag) {
    db.execute('UPDATE ${_table(folder)} SET tags = ? || tags WHERE id = ?;', [
      '$tag,',
      id,
    ]);
  }

  void updateInfo(String folder, FavoriteItem item, {bool updateCover = true}) {
    db.execute(
      'UPDATE ${_table(folder)} SET name = ?, author = ?, '
      'cover_path = COALESCE(?, cover_path), tags = ? WHERE id = ? AND type = ?;',
      [
        item.name,
        item.author,
        updateCover ? item.coverPath : null,
        item.tags.join(','),
        item.id,
        item.type.value,
      ],
    );
  }

  bool updateCoverIfCurrent(
    String folder,
    String id,
    int type,
    String previousCover,
    String time,
    String cover,
  ) {
    db.execute(
      'UPDATE ${_table(folder)} SET cover_path = ? '
      'WHERE id = ? AND type = ? AND cover_path = ? AND time = ? AND cover_path <> ?;',
      [cover, id, type, previousCover, time, cover],
    );
    return db.updatedRows > 0;
  }

  /// Metadata and tracking time are one logical commit. An unchanged time
  /// preserves an unread update flag from a previous check.
  bool applyFollowUpdate(
    String folder,
    FavoriteItem item,
    String? updateTime,
    int checkedAt,
  ) => _transaction(() {
    final row = db.select(
      'SELECT last_update_time FROM ${_table(folder)} WHERE id = ? AND type = ?;',
      [item.id, item.type.value],
    ).firstOrNull;
    if (row == null) throw StateError('Favorite no longer exists');
    // Cover refresh publishes the address after verifying the new image.
    updateInfo(folder, item, updateCover: false);
    if (updateTime == null || row['last_update_time'] == updateTime) {
      updateCheckTime(folder, item.id, item.type.value, checkedAt);
      return false;
    }
    return updateUpdateTime(
      folder,
      item.id,
      item.type.value,
      updateTime,
      checkedAt,
    );
  });

  void transferToFolders(
    String source,
    List<String> targets,
    List<(String, int)> identities, {
    required bool move,
  }) => _transaction(() {
    for (final target in targets) {
      copyMany(source, target, identities);
    }
    if (move) deleteComics([source], identities);
  });

  T _transaction<T>(T Function() action) => runSqliteTransaction(db, action);

  void _copyRecord(
    String source,
    String target,
    String id,
    int type,
    int order, {
    required bool ignoreExisting,
  }) {
    db.execute(
      '''
      INSERT ${ignoreExisting ? 'OR IGNORE ' : ''}INTO ${_table(target)}
        (id, name, author, type, tags, cover_path, time, display_order)
      SELECT id, name, author, type, tags, cover_path, time, ?
      FROM ${_table(source)} WHERE id = ? AND type = ?;
    ''',
      [order, id, type],
    );
  }

  void _removeRecord(String folder, String id, int type, {String? schema}) {
    final table = schema == null
        ? _table(folder)
        : '${_table(schema)}.${_table(folder)}';
    db.execute('DELETE FROM $table WHERE id = ? AND type = ?;', [id, type]);
  }

  /// Single moves leave the source intact when the destination already exists.
  bool moveFavorite(String source, String target, String id, int type) =>
      _transaction(() {
        if (comicExists(target, id, type)) return false;
        _copyRecord(
          source,
          target,
          id,
          type,
          minValue(target) - 1,
          ignoreExisting: false,
        );
        _removeRecord(source, id, type);
        return true;
      });

  void moveMany(
    String source,
    String target,
    Iterable<(String, int)> identities,
  ) => _transferMany(source, target, identities, removeSource: true);

  void copyMany(
    String source,
    String target,
    Iterable<(String, int)> identities,
  ) => _transferMany(source, target, identities, removeSource: false);

  void _transferMany(
    String source,
    String target,
    Iterable<(String, int)> identities, {
    required bool removeSource,
  }) {
    if (source == target) return;
    _transaction(() {
      var order = maxValue(target) + 1;
      for (final (id, type) in identities) {
        _copyRecord(source, target, id, type, order, ignoreExisting: true);
        // Batch moves preserve the existing merge policy: keep destination
        // metadata on conflicts and remove the matching source record.
        if (removeSource) _removeRecord(source, id, type);
        order++;
      }
    });
  }

  static String _table(String folder) => '"${folder.replaceAll('"', '""')}"';

  static String _qualifiedTable(String folder, String? schema) =>
      schema == null ? _table(folder) : '${_table(schema)}.${_table(folder)}';

  List<String> _storedFolderNames({String? schema}) => db
      .select(
        "SELECT name FROM ${_qualifiedTable('sqlite_master', schema)} WHERE type='table' AND name NOT GLOB 'sqlite_*';",
      )
      .map((row) => row['name'] as String)
      .where((name) => name != 'folder_sync' && name != 'folder_order')
      .toList();

  /// Read persisted identities, not display metadata or a refreshing UI index.
  List<String> comicIds(int type, {String? schema}) => [
    for (final folder in _storedFolderNames(schema: schema))
      for (final row in db.select(
        'SELECT id FROM ${_qualifiedTable(folder, schema)} WHERE type = ?;',
        [type],
      ))
        row['id'] as String,
  ];

  bool containsIdentity(String id, int type, {String? schema}) =>
      _storedFolderNames(
        schema: schema,
      ).any((folder) => comicExists(folder, id, type, schema: schema));

  List<String> folderNames() {
    if (_hasHierarchy) {
      return folderTree().flattened.map((folder) => folder.name).toList();
    }
    // SQLite-owned statistics and sequence tables are not favorite folders.
    final folders = _storedFolderNames();
    final knownFolders = folders.toSet();
    final orders = <String, int>{};
    for (final row in db.select(
      'SELECT folder_name, order_value FROM folder_order;',
    )) {
      final name = row['folder_name'];
      if (name is String && knownFolders.contains(name)) {
        orders.putIfAbsent(name, () => row['order_value'] as int);
      }
    }
    folders.sort((a, b) => (orders[a] ?? 0) - (orders[b] ?? 0));
    return folders;
  }

  int count(String folder) =>
      db.select('SELECT COUNT(*) AS c FROM ${_table(folder)};').first['c']
          as int;

  int maxValue(String folder, {String? schema}) =>
      db
              .select(
                'SELECT MAX(display_order) AS value FROM ${_qualifiedTable(folder, schema)};',
              )
              .first['value']
          as int? ??
      0;

  int minValue(String folder, {String? schema}) =>
      db
              .select(
                'SELECT MIN(display_order) AS value FROM ${_qualifiedTable(folder, schema)};',
              )
              .first['value']
          as int? ??
      0;

  List<FavoriteItem> getFolderComics(String folder, {int? limit}) => db
      .select(
        'SELECT * FROM ${_table(folder)} ORDER BY display_order${limit == null ? "" : " LIMIT ?"};',
        limit == null ? [] : [limit],
      )
      .map(favoriteItemFromRow)
      .toList();

  List<FavoriteItem> getAllComics(Iterable<String> folders) {
    final result = <FavoriteItem>{};
    for (final folder in folders) {
      result.addAll(
        db.select('SELECT * FROM ${_table(folder)};').map(favoriteItemFromRow),
      );
    }
    return result.toList();
  }

  List<FavoriteItemWithFolderInfo> allComics(Iterable<String> folders) => [
    for (final folder in folders)
      for (final row in db.select('SELECT * FROM ${_table(folder)};'))
        FavoriteItemWithFolderInfo(favoriteItemFromRow(row), folder),
  ];

  Map<(String, int), int> referenceCounts(
    Iterable<String> folders,
    Iterable<(String, int)> requested,
  ) {
    final identities = requested.toSet().toList();
    final counts = <(String, int), int>{};
    // Keep each statement below legacy SQLite's 999 bound-variable limit.
    for (final folder in folders) {
      for (var start = 0; start < identities.length; start += 400) {
        final chunk = identities.skip(start).take(400).toList();
        final placeholders = List.filled(chunk.length, '(?, ?)').join(',');
        final rows = db.select(
          'SELECT id, type FROM ${_table(folder)} WHERE (id, type) IN (VALUES $placeholders);',
          [
            for (final (id, type) in chunk) ...[id, type],
          ],
        );
        for (final row in rows) {
          final identity = (row['id'] as String, row['type'] as int);
          counts[identity] = (counts[identity] ?? 0) + 1;
        }
      }
    }
    return counts;
  }

  List<(String, int)> identities(
    String folder, {
    bool updatedOnly = false,
  }) => db
      .select(
        'SELECT id, type FROM ${_table(folder)}${updatedOnly ? " WHERE has_new_update = 1" : ""};',
      )
      .map((row) => (row['id'] as String, row['type'] as int))
      .toList();

  List<FavoriteItem> exportComics(String folder) => db
      .select('SELECT * FROM ${_table(folder)};')
      .map(favoriteItemFromRow)
      .toList();

  void editTags(String folder, String id, List<String> tags) {
    db.execute('UPDATE ${_table(folder)} SET tags = ? WHERE id = ?;', [
      tags.join(','),
      id,
    ]);
  }

  /// Returns folders actually changed, only after all writes commit.
  List<String> recordRead(
    Iterable<String> folders,
    String id,
    int type, {
    required String time,
    required String? movement,
    required String? trackingFolder,
  }) => _transaction(() {
    final changed = <String>[];
    for (final folder in folders) {
      if (!comicExists(folder, id, type)) continue;
      final position = switch (movement) {
        'start' => minValue(folder) - 1,
        'end' => maxValue(folder) + 1,
        _ => null,
      };
      db.execute(
        'UPDATE ${_table(folder)} SET ${position == null ? "" : "display_order = ?, "}${folder == trackingFolder ? "has_new_update = 0, " : ""}time = ? WHERE id = ? AND type = ?;',
        [?position, time, id, type],
      );
      changed.add(folder);
    }
    return changed;
  });

  bool updateUpdateTime(
    String folder,
    String id,
    int type,
    String updateTime,
    int checkedAt,
  ) => _transaction(() {
    final oldTime = db.select(
      'SELECT last_update_time FROM ${_table(folder)} WHERE id = ? AND type = ?;',
      [id, type],
    ).first['last_update_time'];
    final changed = oldTime != updateTime;
    db.execute(
      'UPDATE ${_table(folder)} SET last_update_time = ?, has_new_update = ?, last_check_time = ? WHERE id = ? AND type = ?;',
      [updateTime, changed ? 1 : 0, checkedAt, id, type],
    );
    return changed;
  });

  void updateCheckTime(String folder, String id, int type, int checkedAt) {
    db.execute(
      'UPDATE ${_table(folder)} SET last_check_time = ? WHERE id = ? AND type = ?;',
      [checkedAt, id, type],
    );
  }

  int countUpdates(String folder) =>
      db
              .select(
                'SELECT COUNT(*) AS c FROM ${_table(folder)} WHERE has_new_update = 1;',
              )
              .first['c']
          as int;

  List<FavoriteItemWithUpdateInfo> getComicsWithUpdatesInfo(
    String folder, {
    bool updatedOnly = false,
  }) => db
      .select(
        'SELECT * FROM ${_table(folder)}${updatedOnly ? " WHERE has_new_update = 1" : ""};',
      )
      .map(favoriteItemWithUpdateInfoFromRow)
      .toList();

  void markAsRead(String folder, String id, int type) {
    db.execute(
      'UPDATE ${_table(folder)} SET has_new_update = 0 WHERE id = ? AND type = ?;',
      [id, type],
    );
  }

  void markComicsAsRead(String folder, Iterable<(String, int)> identities) =>
      _transaction(() {
        for (final (id, type) in identities.toSet()) {
          markAsRead(folder, id, type);
        }
      });

  void reorder(
    String folder,
    Iterable<(String, int)> identities,
  ) => _transaction(() {
    var order = 0;
    for (final (id, type) in identities) {
      db.execute(
        'UPDATE ${_table(folder)} SET display_order = ? WHERE id = ? AND type = ?;',
        [order++, id, type],
      );
    }
  });

  List<FavoriteItem> _searchFirstToken(String folder, String token) => db
      .select(
        'SELECT * FROM ${_table(folder)} WHERE name LIKE ? OR author LIKE ? OR tags LIKE ? OR translated_tags LIKE ?;',
        List.filled(4, '%$token%'),
      )
      .map(favoriteItemFromRow)
      .toList();

  static bool _matches(FavoriteItem item, String token) =>
      item.name.contains(token) ||
      item.author.contains(token) ||
      item.tags.any((tag) => tag.contains(token));

  List<FavoriteItem> searchInFolder(String folder, String keyword) {
    final tokens = keyword.split(' ');
    return _searchFirstToken(folder, tokens.first)
        .where((item) => tokens.skip(1).every((token) => _matches(item, token)))
        .toList();
  }

  List<FavoriteItem> search(Iterable<String> folders, String keyword) {
    final tokens = keyword.split(' ');
    final candidates = <FavoriteItem>{};
    for (final folder in folders) {
      candidates.addAll(_searchFirstToken(folder, tokens.first));
      // Preserve the existing folder-level cutoff before secondary filtering.
      if (candidates.length > 200) break;
    }
    return candidates.where((item) {
      return tokens.skip(1).every((token) {
        token = token.trim();
        return token.isEmpty || _matches(item, token);
      });
    }).toList();
  }

  bool comicExists(
    String folder,
    String id,
    int type, {
    String? schema,
  }) => db.select(
    'SELECT 1 FROM ${_qualifiedTable(folder, schema)} WHERE id = ? AND type = ? LIMIT 1;',
    [id, type],
  ).isNotEmpty;

  FavoriteItem? findComic(String folder, String id, int type) {
    final rows = db.select(
      'SELECT * FROM ${_table(folder)} WHERE id = ? AND type = ?;',
      [id, type],
    );
    return rows.isEmpty ? null : favoriteItemFromRow(rows.first);
  }

  List<String> findFolders(Iterable<String> folders, String id, int type) => [
    for (final folder in folders)
      if (comicExists(folder, id, type)) folder,
  ];
}

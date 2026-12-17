import 'cache_scan.dart';
import 'cover_cache_record.dart';
import 'log.dart';

import 'package:crypto/crypto.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:venera_next/foundation/file_system.dart';
import 'package:venera_next/foundation/sqlite_connection.dart';

import 'app.dart';

class CacheManager {
  static CacheManager? instance;

  /// The compatibility singleton resolves paths once; owned instances can use
  /// independent directories and scanners without global test overrides.
  factory CacheManager() => instance ??= CacheManager.open(
    dataPath: App.dataPath,
    cacheRoot: App.cachePath,
  );

  late final Database _db;
  final String _dbPath;
  final String _cachePath;
  final CacheScanner _scan;
  Future<void> _operations = Future.value();
  Future<void>? _initialScanTask;
  Future<void>? _disposal;
  bool _closing = false;
  bool get isClosing => _closing;
  int _currentSize = 0;
  int get currentSize => _currentSize;
  int _directoryIndex = 0;
  int _limitSize = 2 * 1024 * 1024 * 1024;

  Future<T> _enqueue<T>(Future<T> Function() operation) {
    if (_closing) return Future.error(StateError('CacheManager is closing'));
    final next = _operations.then((_) => operation());
    _operations = next.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return next;
  }

  /// Start one initial scan. Later operations are ordered after it.
  Future<void> start() {
    if (_closing) return Future.error(StateError('CacheManager is closing'));
    return _initialScanTask ??= _enqueue(_runInitialScan);
  }

  /// Finish accepted operations before closing SQLite. No new work is accepted.
  Future<void> dispose() {
    _closing = true;
    return _disposal ??= _operations.then((_) {
      _db.dispose();
      // Do not reopen the singleton while accepted writes are still draining.
      if (identical(instance, this)) instance = null;
    });
  }

  CacheManager.open({
    required String dataPath,
    required String cacheRoot,
    CacheScanner scanner = scanCacheDirectory,
    Database Function(String)? openDatabase,
  }) : _dbPath = '$dataPath/cache.db',
       _cachePath = '$cacheRoot/cache',
       _scan = scanner {
    Directory(_cachePath).createSync(recursive: true);
    // The manager owns the returned connection, even if schema setup fails.
    final database = (openDatabase ?? openSqliteDatabase)(_dbPath);
    try {
      database.execute('''
      CREATE TABLE IF NOT EXISTS cache (
        key TEXT PRIMARY KEY NOT NULL,
        dir TEXT NOT NULL,
        name TEXT NOT NULL,
        expires INTEGER NOT NULL,
        type TEXT
      )
      ''');
      database.execute('''
        CREATE TABLE IF NOT EXISTS cover_validation (
          identity TEXT PRIMARY KEY NOT NULL,
          url TEXT NOT NULL,
          cache_key TEXT NOT NULL,
          checked_at INTEGER NOT NULL,
          request_key TEXT NOT NULL,
          etag TEXT,
          last_modified TEXT
        );
      ''');
      _db = database;
    } catch (_) {
      database.dispose();
      rethrow;
    }
  }

  Future<void> _runInitialScan() async {
    try {
      final result = await _scan(_dbPath, _cachePath);
      _currentSize = result.totalSize;
      for (final path in result.unmanagedFiles) {
        final file = File(path);
        final segments = file.uri.pathSegments;
        final name = segments.last;
        final directory = segments.elementAtOrNull(segments.length - 2) ?? '*';
        // Recheck ownership before deleting a file reported by the scan.
        if (_db.select('SELECT key FROM cache WHERE dir = ? AND name = ?', [
          directory,
          name,
        ]).isNotEmpty) {
          continue;
        }
        if (await file.exists()) await file.delete();
      }
      await _checkCache();
    } catch (error, stack) {
      // Preserve the size tracked by accepted writes when scanning fails.
      Log.error('Cache scan', error, stack);
    }
  }

  /// set cache size limit in MB
  void setLimitSize(int size) {
    if (_closing) throw StateError('CacheManager is closing');
    _limitSize = size * 1024 * 1024;
  }

  /// Write cache to disk.
  Future<void> writeCache(
    String key,
    List<int> data, [
    int duration = 7 * 24 * 60 * 60 * 1000,
  ]) {
    final bytes = Uint8List.fromList(data);
    return _enqueue(() => _writeCache(key, bytes, duration));
  }

  Future<void> _writeCache(
    String key,
    List<int> data, [
    int duration = 7 * 24 * 60 * 60 * 1000,
  ]) async {
    await _delete(key);
    _directoryIndex = (_directoryIndex + 1) % 100;
    final dir = _directoryIndex;
    var name = md5.convert(key.codeUnits).toString();
    var file = File('$_cachePath/$dir/$name');
    await file.create(recursive: true);
    await file.writeAsBytes(data);
    var expires = DateTime.now().millisecondsSinceEpoch + duration;
    _db.execute(
      '''
      INSERT OR REPLACE INTO cache (key, dir, name, expires) VALUES (?, ?, ?, ?)
    ''',
      [key, dir.toString(), name, expires],
    );
    _currentSize += data.length;
    if (_currentSize > _limitSize) await _checkCache();
  }

  /// Find cache by key.
  /// Discard missing, expired or empty entries before renewing valid files.
  Future<File?> findCache(String key) => _enqueue(() => _findCache(key));

  Future<File?> _findCache(String key) async {
    var res = _db.select(
      '''
      SELECT * FROM cache
      WHERE key = ?
    ''',
      [key],
    );
    if (res.isEmpty) {
      return null;
    }
    var row = res.first;
    var dir = row['dir'] as String;
    var name = row['name'] as String;
    var expires = row['expires'] as int;
    var file = File('$_cachePath/$dir/$name');
    var now = DateTime.now().millisecondsSinceEpoch;
    if (expires < now) {
      // expired
      _db.execute(
        '''
        DELETE FROM cache
        WHERE key = ?
      ''',
        [key],
      );
      if (await file.exists()) {
        await file.delete();
      }
      return null;
    }
    final stat = await file.stat();
    if (stat.type == FileSystemEntityType.file) {
      if (stat.size == 0) {
        await _delete(key);
        return null;
      }
      // update time
      var expires = now + 7 * 24 * 60 * 60 * 1000;
      _db.execute(
        '''
        UPDATE cache
        SET expires = ?
        WHERE key = ?
      ''',
        [expires, key],
      );
      return file;
    } else {
      _db.execute(
        '''
        DELETE FROM cache
        WHERE key = ?
      ''',
        [key],
      );
    }
    return null;
  }

  /// Check cache size and delete expired cache.
  /// If current size is greater than limit size,
  /// delete cache until current size is less than limit size.
  Future<void> checkCache() => _enqueue(_checkCache);

  Future<void> _checkCache() async {
    var res = _db.select(
      '''
        SELECT * FROM cache
        WHERE expires < ?
      ''',
      [DateTime.now().millisecondsSinceEpoch],
    );
    for (var row in res) {
      var dir = row['dir'] as String;
      var name = row['name'] as String;
      var file = File('$_cachePath/$dir/$name');
      if (await file.exists()) {
        var size = await file.length();
        _currentSize = _currentSize - size;
        await file.delete();
      }
    }
    if (res.isNotEmpty) {
      _db.execute(
        '''
        DELETE FROM cache
        WHERE expires < ?
      ''',
        [DateTime.now().millisecondsSinceEpoch],
      );
    }

    while (_currentSize > _limitSize) {
      var res = _db.select('''
          SELECT * FROM cache
          ORDER BY expires ASC
          limit 10
        ''');
      if (res.isEmpty) {
        // There are many files unmanaged by the cache manager.
        // Clear all cache.
        await Directory(_cachePath).delete(recursive: true);
        Directory(_cachePath).createSync(recursive: true);
        break;
      }
      for (var row in res) {
        var key = row['key'] as String;
        var dir = row['dir'] as String;
        var name = row['name'] as String;
        var file = File('$_cachePath/$dir/$name');
        if (await file.exists()) {
          var size = await file.length();
          await file.delete();
          _db.execute(
            '''
              DELETE FROM cache
              WHERE key = ?
            ''',
            [key],
          );
          _currentSize = _currentSize - size;
          if (_currentSize <= _limitSize) {
            break;
          }
        } else {
          _db.execute(
            '''
              DELETE FROM cache
              WHERE key = ?
            ''',
            [key],
          );
        }
      }
    }
  }

  /// Delete cache by key.
  Future<void> delete(String key) => _enqueue(() => _delete(key));

  Future<CoverCacheRecord?> readCoverRecord(String identity) =>
      _enqueue(() async {
        final row = _db.select(
          'SELECT * FROM cover_validation WHERE identity = ?;',
          [identity],
        ).firstOrNull;
        if (row == null) return null;
        return CoverCacheRecord(
          url: row['url'] as String,
          cacheKey: row['cache_key'] as String,
          checkedAt: DateTime.fromMillisecondsSinceEpoch(
            row['checked_at'] as int,
            isUtc: true,
          ),
          validators: ThumbnailValidators(
            requestKey: row['request_key'] as String,
            etag: row['etag'] as String?,
            lastModified: row['last_modified'] as String?,
          ),
        );
      });

  Future<void> writeCoverRecord(
    String identity,
    CoverCacheRecord record, {
    void Function()? checkActive,
  }) => _enqueue(() async {
    checkActive?.call();
    _db.execute(
      '''
          INSERT OR REPLACE INTO cover_validation
            (identity, url, cache_key, checked_at, request_key, etag, last_modified)
          VALUES (?, ?, ?, ?, ?, ?, ?);
        ''',
      [
        identity,
        record.url,
        record.cacheKey,
        record.checkedAt.millisecondsSinceEpoch,
        record.validators.requestKey,
        record.validators.etag,
        record.validators.lastModified,
      ],
    );
    // These are disposable validation receipts, not library metadata.
    _db.execute('''
          DELETE FROM cover_validation WHERE identity IN (
            SELECT identity FROM cover_validation
            ORDER BY checked_at DESC LIMIT -1 OFFSET 4096
          );
        ''');
  });

  Future<void> _delete(String key) async {
    var res = _db.select(
      '''
      SELECT * FROM cache
      WHERE key = ?
    ''',
      [key],
    );
    if (res.isEmpty) {
      return;
    }
    var row = res.first;
    var dir = row['dir'] as String;
    var name = row['name'] as String;
    var file = File('$_cachePath/$dir/$name');
    var fileSize = 0;
    if (await file.exists()) {
      fileSize = await file.length();
      await file.delete();
    }
    _db.execute(
      '''
      DELETE FROM cache
      WHERE key = ?
    ''',
      [key],
    );
    _currentSize -= fileSize;
  }

  /// Delete all cache.
  Future<void> clear() => _enqueue(_clear);

  Future<void> _clear() async {
    await Directory(_cachePath).delete(recursive: true);
    Directory(_cachePath).createSync(recursive: true);
    _db.execute('''
      DELETE FROM cache
    ''');
    _db.execute('DELETE FROM cover_validation;');
    _currentSize = 0;
  }
}

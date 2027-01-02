import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:path/path.dart' as p;

typedef _Model = ({int bytes, String digest});

/// App-private files outside the library, backups and WebDAV export tree.
class OcrModels {
  OcrModels(this.directory) : _models = _small, _url = _modelScope;

  @visibleForTesting
  OcrModels.forTesting(this.directory, this._url, this._models);

  final Directory directory;
  final String _url;
  final Map<String, _Model> _models;

  // Keep in sync with tool/comic_subtitles/ppocr.py. Never trust lengths or
  // checksums supplied by the download server to select the installed model.
  static const _modelScope =
      'https://www.modelscope.cn/models/RapidAI/RapidOCR/resolve/v3.10.0/onnx/PP-OCRv6';
  static const _small = {
    'det': (
      bytes: 9929594,
      digest:
          '090f04abcd9d9a7498bc4ebf677e4cb9bdce1fe4197ddb7e529f1ef44e1ff94f',
    ),
    'rec': (
      bytes: 21234383,
      digest:
          '6f327246b50388f3c176ae304bd95767ea6dc0c9ae92153ef8cbe210b3c14884',
    ),
  };

  File _file(String key) =>
      File(p.join(directory.path, 'PP-OCRv6_${key}_small.onnx'));

  Future<bool> isReady() async {
    for (final entry in _models.entries) {
      if (!await _matches(_file(entry.key), entry.value)) return false;
    }
    return true;
  }

  static Future<bool> _matches(File file, _Model model) async {
    if (!await _exists(file) || await file.length() != model.bytes) {
      return false;
    }
    // Hashing both weights on the UI isolate can stall reading on slower phones.
    return Isolate.run(() async {
      final hash = await sha256.bind(file.openRead()).single;
      return hash.toString() == model.digest;
    });
  }

  static Future<bool> _exists(File file) async {
    final type = await FileSystemEntity.type(file.path, followLinks: false);
    if (type == FileSystemEntityType.notFound) return false;
    if (type != FileSystemEntityType.file) {
      throw const FileSystemException('Invalid OCR model file');
    }
    return true;
  }

  // A second settings page must not truncate another download's partial file.
  static final _busy = <String>{};

  Future<void> _exclusive(Future<void> Function() action) async {
    final key = p.normalize(directory.absolute.path);
    if (!_busy.add(key)) throw StateError('OCR model files are busy');
    try {
      await action();
    } finally {
      _busy.remove(key);
    }
  }

  Future<void> delete() => _exclusive(() async {
    for (final key in _models.keys) {
      final file = _file(key);
      for (final target in [file, File('${file.path}.part')]) {
        if (await _exists(target)) await target.delete();
      }
    }
  });

  Future<void> install({
    required void Function(int received, int total) onProgress,
    required CancelToken cancelToken,
  }) => _exclusive(() async {
    void check() {
      if (cancelToken.isCancelled) throw cancelToken.cancelError!;
    }

    check();
    await directory.create(recursive: true);
    final total = _models.values.fold(0, (sum, m) => sum + m.bytes);
    var completed = 0;
    final dio = Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 20),
        receiveTimeout: const Duration(seconds: 45),
      ),
    );
    try {
      for (final entry in _models.entries) {
        check();
        final model = entry.value;
        final file = _file(entry.key);
        if (!await _matches(file, model)) {
          final partial = File('${file.path}.part');
          var offset = await _exists(partial) ? await partial.length() : 0;
          if (offset >= model.bytes && !await _matches(partial, model)) {
            await partial.delete();
            offset = 0;
          }
          check();
          if (offset < model.bytes) {
            await _download(
              dio,
              '$_url/${entry.key}/${p.basename(file.path)}',
              partial,
              offset,
              model.bytes,
              cancelToken,
              (n) => onProgress(completed + n, total),
            );
            check();
            if (!await _matches(partial, model)) {
              await partial.delete();
              throw const FormatException('OCR model SHA-256 mismatch');
            }
          }
          check();
          await partial.rename(file.path);
        }
        completed += model.bytes;
        onProgress(completed, total);
        check();
      }
    } finally {
      dio.close(force: true);
    }
  });

  static Future<void> _download(
    Dio dio,
    String url,
    File partial,
    int offset,
    int size,
    CancelToken token,
    void Function(int) progress,
  ) async {
    final response = await dio.get<ResponseBody>(
      url,
      cancelToken: token,
      options: Options(
        responseType: ResponseType.stream,
        headers: {
          'Accept-Encoding': 'identity',
          if (offset > 0) 'Range': 'bytes=$offset-',
        },
      ),
    );
    if (response.statusCode == 200) {
      // A CDN can ignore Range and return the entire model instead.
      offset = 0;
    } else if (response.statusCode != 206 ||
        response.headers.value('content-range') !=
            'bytes $offset-${size - 1}/$size') {
      throw const FormatException('Invalid OCR download range');
    }
    final length = response.headers.value('content-length');
    if (length != null && int.tryParse(length) != size - offset) {
      throw const FormatException('Incorrect OCR download size');
    }
    final output = await partial.open(
      mode: offset == 0 ? FileMode.write : FileMode.append,
    );
    try {
      progress(offset);
      final timer = Stopwatch()..start();
      await for (final chunk in response.data!.stream) {
        if (token.isCancelled) throw token.cancelError!;
        if (offset + chunk.length > size) {
          throw const FormatException('OCR download exceeds pinned size');
        }
        await output.writeFrom(chunk);
        offset += chunk.length;
        if (timer.elapsedMilliseconds >= 100) {
          progress(offset);
          timer.reset();
        }
      }
      if (token.isCancelled) throw token.cancelError!;
      if (offset != size) {
        throw const FormatException('Incomplete OCR download');
      }
    } finally {
      await output.close();
    }
  }
}

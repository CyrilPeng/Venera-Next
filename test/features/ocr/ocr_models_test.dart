import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:venera_next/features/ocr/ocr_models.dart';

void main() {
  const det = [1, 2, 3, 4];
  const rec = [5, 6, 7];
  late Directory dir;
  late HttpServer server;
  late OcrModels models;
  late File detector;
  late File part;
  late CancelToken token;
  late List<(int, int)> progress;

  Future<void> install() => models.install(
    onProgress: (received, total) => progress.add((received, total)),
    cancelToken: token,
  );

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('ppocr-models-');
    detector = File(p.join(dir.path, 'PP-OCRv6_det_small.onnx'));
    part = File('${detector.path}.part');
    token = CancelToken();
    progress = [];
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    models = OcrModels.forTesting(dir, 'http://127.0.0.1:${server.port}', {
      'det': (bytes: det.length, digest: sha256.convert(det).toString()),
      'rec': (bytes: rec.length, digest: sha256.convert(rec).toString()),
    });
  });

  tearDown(() async {
    await server.close(force: true);
    await models.delete();
    await dir.delete();
  });

  test(
    'resumes only a matching range, reuses complete files and detects corruption',
    () async {
      await part.writeAsBytes(det.take(2).toList());
      final requests = <String>[];
      server.listen((request) async {
        requests.add(request.uri.path);
        final response = request.response;
        if (request.uri.path.startsWith('/det/')) {
          expect(request.headers.value('range'), 'bytes=2-');
          response.statusCode = 206;
          response.headers.set('content-range', 'bytes 2-3/4');
          response.add(det.sublist(2));
        } else {
          response.add(rec);
        }
        await response.close();
      });
      await install();
      expect(progress.first, (2, 7));
      expect(progress.last, (7, 7));
      expect(await models.isReady(), isTrue);
      await install();
      expect(requests, [
        '/det/PP-OCRv6_det_small.onnx',
        '/rec/PP-OCRv6_rec_small.onnx',
      ]);
      await detector.writeAsBytes([0, 2, 3, 4]);
      expect(await models.isReady(), isFalse);
    },
  );

  test(
    'a full response replaces a partial; a bad digest is never installed',
    () async {
      await part.writeAsBytes([99]);
      server.listen((request) async {
        request.response.add(
          request.uri.path.startsWith('/det/') ? det : [7, 6, 5],
        );
        await request.response.close();
      });
      await expectLater(install(), throwsFormatException);
      expect(await detector.readAsBytes(), det);
      expect(await models.isReady(), isFalse);
      expect(await dir.list().map((file) => file.path).toList(), [
        detector.path,
      ]);
    },
  );

  test('an incorrect range does not overwrite a resumable download', () async {
    await part.writeAsBytes([1]);
    server.listen((request) async {
      request.response.statusCode = 206;
      request.response.headers.set('content-range', 'bytes 2-3/4');
      request.response.add([3, 4]);
      await request.response.close();
    });
    await expectLater(install(), throwsFormatException);
    expect(await part.readAsBytes(), [1]);
    expect(await detector.exists(), isFalse);
  });

  test(
    'cancellation keeps completed weights; deletion touches only OCR files',
    () async {
      final entered = Completer<void>();
      await part.writeAsBytes(det);
      server.listen((request) {
        expect(request.uri.path, '/rec/PP-OCRv6_rec_small.onnx');
        entered.complete();
      });
      final pending = expectLater(
        install(),
        throwsA(
          isA<DioException>().having(
            (e) => e.type,
            'type',
            DioExceptionType.cancel,
          ),
        ),
      );
      await entered.future;
      await expectLater(OcrModels(dir).delete(), throwsStateError);
      token.cancel();
      await pending;
      expect(await detector.readAsBytes(), det);
      final other = await File(p.join(dir.path, 'unrelated')).create();
      await part.writeAsBytes([1]);
      await models.delete();
      expect(await dir.list().map((file) => file.path).toList(), [other.path]);
      await other.delete();
    },
  );
}

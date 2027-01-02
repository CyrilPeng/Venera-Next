import 'dart:io';

import 'package:flutter/services.dart';

class OcrLine {
  const OcrLine(this.text, this.bounds, this.score);

  final String text;
  final Rect bounds;
  final double score;
}

class OcrPage {
  OcrPage.fromMap(Map<Object?, Object?> data)
    : width = data['width'] as int,
      height = data['height'] as int,
      elapsedMs = data['elapsedMs'] as int,
      peakPssKb = data['peakPssKb'] as int,
      tiles = data['tiles'] as int {
    if (width <= 0 || height <= 0 || tiles < 1) {
      throw const FormatException('Invalid image dimensions');
    }
    lines = List.unmodifiable(
      (data['lines'] as List).map((entry) {
        final line = entry as Map;
        double number(String key) => (line[key] as num).toDouble();
        final bounds = Rect.fromLTRB(
          number('left'),
          number('top'),
          number('right'),
          number('bottom'),
        );
        final score = number('score');
        if (!bounds.isFinite ||
            bounds.isEmpty ||
            bounds.left < 0 ||
            bounds.top < 0 ||
            bounds.right > width ||
            bounds.bottom > height ||
            !score.isFinite ||
            score < 0 ||
            score > 1) {
          throw const FormatException('Invalid OCR result');
        }
        return OcrLine(line['text'] as String, bounds, score);
      }),
    );
  }

  final int width, height, elapsedMs, peakPssKb, tiles;
  late final List<OcrLine> lines;
}

class DeviceOcr {
  static const _channel = MethodChannel('venera/ocr');

  Future<Directory> modelDirectory() async =>
      Directory((await _channel.invokeMethod<String>('modelDir'))!);

  Future<OcrPage> recognize(File image, Directory models) async {
    final data = await _channel.invokeMapMethod<Object?, Object?>('recognize', {
      'path': image.path,
      'modelDir': models.path,
    });
    return OcrPage.fromMap(data!);
  }

  Future<void> cancel() => _channel.invokeMethod<void>('cancel');
}

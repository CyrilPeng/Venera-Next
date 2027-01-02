import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:venera_next/foundation/file_interaction.dart';
import 'package:venera_next/foundation/translations.dart';

import 'device_ocr.dart';
import 'ocr_models.dart';

class OcrLab extends StatefulWidget {
  const OcrLab({
    super.key,
    this.createModels = OcrModels.new,
    this.pickImage = _pickImage,
  });

  final OcrModels Function(Directory) createModels;
  final Future<FileSelection?> Function() pickImage;

  static Future<FileSelection?> _pickImage() =>
      selectFile(ext: ['jpg', 'jpeg', 'png', 'webp']);

  @override
  State<OcrLab> createState() => _OcrLabState();
}

enum _Task { check, download, recognize, delete }

class _OcrLabState extends State<OcrLab> {
  final _engine = DeviceOcr();
  Directory? _directory;
  _Task? _task;
  bool _ready = false;
  bool _hasFiles = false;
  String? _error;
  CancelToken? _token;
  double? _progress;
  OcrPage? _page;

  @override
  void initState() {
    super.initState();
    unawaited(_run(_Task.check));
  }

  @override
  void dispose() {
    _cancel();
    super.dispose();
  }

  void _cancel() {
    if (_token == null || _token!.isCancelled) return;
    _token!.cancel();
    if (_task == _Task.recognize) {
      unawaited(_engine.cancel().catchError((Object _) {}));
    }
  }

  Future<void> _run(_Task task) async {
    if (_task != null) return;
    final token = CancelToken();
    setState(() {
      _task = task;
      _token = token;
      _error = null;
      _progress = null;
    });
    try {
      final directory = _directory ??= await _engine.modelDirectory();
      if (token.isCancelled) return;
      final models = widget.createModels(directory);
      switch (task) {
        case _Task.check:
          _ready = await models.isReady();
          _hasFiles =
              _ready ||
              (await directory.exists() && !await directory.list().isEmpty);
        case _Task.download:
          _hasFiles = true;
          await models.install(
            cancelToken: token,
            onProgress: (received, total) {
              if (!mounted || token.isCancelled || total <= 0) return;
              setState(() => _progress = (received / total).clamp(0, 1));
            },
          );
          _ready = true;
        case _Task.delete:
          _ready = false;
          await models.delete();
          _hasFiles = false;
        case _Task.recognize:
          final image = await widget.pickImage();
          if (image == null) return;
          await withSelectedFile(image, (selection) async {
            if (token.isCancelled) return;
            await selection.withFile((file) async {
              if (token.isCancelled) return;
              setState(() => _page = null);
              final page = await _engine.recognize(file, directory);
              if (!token.isCancelled) _page = page;
            });
          });
      }
    } catch (_) {
      if (!token.isCancelled) {
        _error = task == _Task.recognize
            ? 'Recognition failed. Try another PNG, JPEG or WebP image.'.tl
            : 'Could not prepare the model. Check your connection and storage.'
                  .tl;
      }
    } finally {
      if (mounted) {
        setState(() {
          _task = null;
          _token = null;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final page = _page;
    final busy = _task != null;
    return Scaffold(
      appBar: AppBar(title: Text('Comic OCR (experimental)'.tl)),
      body: SafeArea(
        child: ListView.builder(
          padding: const EdgeInsets.all(16),
          itemCount: 1 + (page?.lines.length ?? 0),
          itemBuilder: (context, index) {
            if (index > 0) {
              final line = page!.lines[index - 1];
              final box = line.bounds;
              return ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Text('$index'),
                title: SelectableText(line.text),
                subtitle: Text(
                  '${(line.score * 100).round()}%  ·  '
                  '(${box.left.round()}, ${box.top.round()}) – '
                  '(${box.right.round()}, ${box.bottom.round()})',
                ),
              );
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'PP-OCRv6 Small · 31.16 MB',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 8),
                Text(
                  'Choose a comic page to recognize text on this device. Images and results are not uploaded.'
                      .tl,
                ),
                const SizedBox(height: 16),
                if (_error != null)
                  Text(
                    _error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                if (busy) ...[
                  LinearProgressIndicator(value: _progress),
                  const SizedBox(height: 8),
                  Text(switch (_task) {
                    _Task.recognize => 'Recognizing text…'.tl,
                    _Task.download =>
                      '${'Download'.tl} ${_progress == null ? '' : '${(_progress! * 100).floor()}%'}',
                    _ => 'Loading'.tl,
                  }),
                  if (_task == _Task.recognize || _task == _Task.download)
                    TextButton(onPressed: _cancel, child: Text('Cancel'.tl)),
                ] else ...[
                  FilledButton.icon(
                    icon: Icon(
                      _ready ? Icons.image_outlined : Icons.download_outlined,
                    ),
                    label: Text(
                      _ready
                          ? 'Select a comic page'.tl
                          : 'Download OCR model'.tl,
                    ),
                    onPressed: () =>
                        _run(_ready ? _Task.recognize : _Task.download),
                  ),
                  if (_hasFiles)
                    TextButton(
                      onPressed: () => _run(_Task.delete),
                      child: Text('Remove OCR model and partial downloads'.tl),
                    ),
                ],
                if (page != null) ...[
                  const Divider(height: 32),
                  Text(
                    '${page.width} × ${page.height}  ·  ${page.elapsedMs} ms',
                  ),
                  Text(
                    '@tiles tiles · Peak sampled PSS: @memory MiB'.tlParams({
                      'tiles': page.tiles,
                      'memory': (page.peakPssKb / 1024).toStringAsFixed(1),
                    }),
                  ),
                  if (page.lines.isEmpty) Text('No text detected.'.tl),
                ],
              ],
            );
          },
        ),
      ),
    );
  }
}

import 'package:flutter/material.dart';
import 'package:venera_next/foundation/context.dart';
import 'package:venera_next/foundation/reader_border_crop.dart';
import 'package:venera_next/foundation/translations.dart';

import 'settings_effects.dart';

Future<ReaderBorderCrop?> showReaderBorderCropDialog(
  BuildContext context,
  ReaderBorderCrop crop,
  ReaderCropPreview? preview,
) {
  if (preview == null) {
    context.showMessage(message: 'No pages to preview'.tl);
    return Future.value();
  }
  return showDialog<ReaderBorderCrop>(
    context: context,
    useRootNavigator: false,
    builder: (_) => _ReaderBorderCropDialog(crop: crop, preview: preview),
  );
}

class _ReaderBorderCropDialog extends StatefulWidget {
  const _ReaderBorderCropDialog({required this.crop, required this.preview});

  final ReaderBorderCrop crop;
  final ReaderCropPreview preview;

  @override
  State<_ReaderBorderCropDialog> createState() =>
      _ReaderBorderCropDialogState();
}

class _ReaderBorderCropDialogState extends State<_ReaderBorderCropDialog> {
  late int _page = widget.preview.page;
  late ImageProvider _image = widget.preview.image(_page);
  late ReaderBorderInsets _insets = widget.crop.insetsForPage(_page);
  late bool _swapAlternatePages =
      widget.crop.swapSidesOn != ReaderBorderCropAlternation.none;

  String _percent(double value) => '${(value * 100).toStringAsFixed(1)}%';

  void _showPage(int page) {
    setState(() {
      if (_swapAlternatePages && _page.isOdd != page.isOdd) {
        _insets = (left: _insets.right, right: _insets.left);
      }
      _page = page;
      _image = widget.preview.image(page);
    });
  }

  void _setInset(bool left, double value) {
    final inset = value.clamp(0.0, ReaderBorderCrop.maxInset);
    setState(() {
      _insets = left
          ? (left: inset, right: _insets.right)
          : (left: _insets.left, right: inset);
    });
  }

  Widget _slider(bool left) {
    final label = (left ? 'Crop left' : 'Crop right').tl;
    final value = left ? _insets.left : _insets.right;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Text('$label · ${_percent(value)}'),
        ),
        Semantics(
          label: label,
          child: Slider(
            value: value,
            max: ReaderBorderCrop.maxInset,
            divisions: 90,
            label: _percent(value),
            semanticFormatterCallback: _percent,
            onChanged: (value) => _setInset(left, value),
          ),
        ),
      ],
    );
  }

  Widget _preview() => Column(
    children: [
      Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          IconButton(
            tooltip: 'Previous page'.tl,
            icon: const Icon(Icons.chevron_left),
            onPressed: _page > 1 ? () => _showPage(_page - 1) : null,
          ),
          Flexible(
            child: Text(
              'Page @page'.tlParams({
                'page': '$_page / ${widget.preview.pageCount}',
              }),
              textAlign: TextAlign.center,
            ),
          ),
          IconButton(
            tooltip: 'Next page'.tl,
            icon: const Icon(Icons.chevron_right),
            onPressed: _page < widget.preview.pageCount
                ? () => _showPage(_page + 1)
                : null,
          ),
        ],
      ),
      Expanded(
        child: LayoutBuilder(
          builder: (context, constraints) {
            const gutter = 24.0;
            final width = constraints.maxWidth - gutter * 2;
            if (width <= 0 || constraints.maxHeight <= 0) {
              return const SizedBox.shrink();
            }
            final leftEdge = gutter + width * _insets.left;
            final rightEdge = gutter + width * (1 - _insets.right);
            final colors = context.colorScheme;
            return Stack(
              fit: StackFit.expand,
              children: [
                Positioned.fill(
                  left: gutter,
                  right: gutter,
                  child: ColoredBox(
                    color: colors.surfaceContainerHighest,
                    child: SingleChildScrollView(
                      key: ValueKey(_page),
                      primary: false,
                      child: Image(
                        image: _image,
                        width: width,
                        fit: BoxFit.fitWidth,
                        excludeFromSemantics: true,
                        errorBuilder: (_, _, _) => Padding(
                          padding: const EdgeInsets.all(16),
                          child: Text('Could not load page preview'.tl),
                        ),
                      ),
                    ),
                  ),
                ),
                _shade(gutter, leftEdge - gutter),
                _shade(rightEdge, gutter + width - rightEdge),
                for (final edge in [leftEdge, rightEdge])
                  Positioned(
                    left: edge - 1,
                    top: 0,
                    bottom: 0,
                    width: 2,
                    child: IgnorePointer(
                      child: ColoredBox(color: colors.primary),
                    ),
                  ),
                _handle(
                  left: true,
                  edge: leftEdge,
                  width: width,
                  height: constraints.maxHeight,
                ),
                _handle(
                  left: false,
                  edge: rightEdge,
                  width: width,
                  height: constraints.maxHeight,
                ),
              ],
            );
          },
        ),
      ),
    ],
  );

  Widget _shade(double left, double width) => Positioned(
    left: left,
    top: 0,
    bottom: 0,
    width: width,
    child: const IgnorePointer(child: ColoredBox(color: Colors.black54)),
  );

  Widget _handle({
    required bool left,
    required double edge,
    required double width,
    required double height,
  }) {
    const tapSize = 48.0;
    final colors = context.colorScheme;
    final y = (height - tapSize).clamp(0.0, height) * (left ? 0.32 : 0.68);
    return Positioned(
      left: edge - tapSize / 2,
      top: y,
      width: tapSize,
      height: tapSize,
      child: MouseRegion(
        cursor: SystemMouseCursors.resizeLeftRight,
        child: GestureDetector(
          key: ValueKey(left ? 'crop-left-handle' : 'crop-right-handle'),
          behavior: HitTestBehavior.opaque,
          excludeFromSemantics: true,
          onHorizontalDragUpdate: (details) {
            final delta = details.delta.dx / width;
            _setInset(
              left,
              left ? _insets.left + delta : _insets.right - delta,
            );
          },
          child: Center(
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: colors.primary,
                shape: BoxShape.circle,
              ),
              child: Padding(
                padding: const EdgeInsets.all(5),
                child: Icon(
                  Icons.swap_horiz,
                  size: 18,
                  color: colors.onPrimary,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final controls = SingleChildScrollView(
      primary: false,
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        children: [
          SwitchListTile(
            title: Text('Swap crop sides every other page'.tl),
            value: _swapAlternatePages,
            onChanged: (value) => setState(() => _swapAlternatePages = value),
          ),
          _slider(true),
          _slider(false),
        ],
      ),
    );
    return Dialog(
      insetPadding: const EdgeInsets.all(12),
      clipBehavior: Clip.antiAlias,
      child: SizedBox(
        width: 720,
        height: 680,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsetsDirectional.only(start: 16, end: 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'Crop white side borders'.tl,
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                  IconButton(
                    tooltip: 'Cancel'.tl,
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),
            Expanded(
              child: LayoutBuilder(
                builder: (_, constraints) => constraints.maxWidth >= 560
                    ? Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Expanded(child: _preview()),
                          SizedBox(width: 232, child: controls),
                        ],
                      )
                    : Column(
                        children: [
                          Expanded(flex: 3, child: _preview()),
                          Flexible(flex: 2, child: controls),
                        ],
                      ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(8),
              child: OverflowBar(
                alignment: MainAxisAlignment.end,
                spacing: 8,
                children: [
                  TextButton(
                    onPressed: _insets.left == 0 && _insets.right == 0
                        ? null
                        : () => setState(() {
                            _insets = (left: 0, right: 0);
                          }),
                    child: Text('Restore full page'.tl),
                  ),
                  FilledButton(
                    onPressed: () {
                      // The current preview page keeps the insets being edited.
                      final swapSidesOn = switch ((
                        _swapAlternatePages,
                        _page.isOdd,
                      )) {
                        (false, _) => ReaderBorderCropAlternation.none,
                        (true, true) => ReaderBorderCropAlternation.even,
                        (true, false) => ReaderBorderCropAlternation.odd,
                      };
                      Navigator.of(context).pop(
                        ReaderBorderCrop.manual(
                          _insets.left,
                          _insets.right,
                          swapSidesOn: swapSidesOn,
                        ),
                      );
                    },
                    child: Text('Save'.tl),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

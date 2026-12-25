import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

/// Renders one paragraph whose inline spoiler ranges are masked or revealed.
class InlineSpoilerParagraph extends StatefulWidget {
  const InlineSpoilerParagraph({
    super.key,
    required this.span,
    required this.plainText,
    required this.hiddenRanges,
    required this.revealedRanges,
    required this.maskColor,
    required this.revealedColor,
  });

  final TextSpan span;
  final String plainText;
  final List<(int, int)> hiddenRanges;
  final List<(int, int)> revealedRanges;
  final Color maskColor;
  final Color revealedColor;

  @override
  State<InlineSpoilerParagraph> createState() => _InlineSpoilerParagraphState();
}

class _InlineSpoilerParagraphState extends State<InlineSpoilerParagraph> {
  late final _RedactingSelectionDelegate _delegate =
      _RedactingSelectionDelegate(
        plainText: widget.plainText,
        hiddenRanges: widget.hiddenRanges,
      );

  @override
  void didUpdateWidget(covariant InlineSpoilerParagraph oldWidget) {
    super.didUpdateWidget(oldWidget);
    final shouldClearSelection =
        oldWidget.plainText != widget.plainText ||
        !listEquals(oldWidget.hiddenRanges, widget.hiddenRanges);
    _delegate
      ..plainText = widget.plainText
      ..hiddenRanges = widget.hiddenRanges;
    if (shouldClearSelection) {
      _delegate.dispatchSelectionEvent(const ClearSelectionEvent());
    }
  }

  @override
  void dispose() {
    _delegate.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final defaultStyle = DefaultTextStyle.of(context);
    final selectionStyle = DefaultSelectionStyle.of(context);
    return SelectionArea(
      child: SelectionContainer(
        delegate: _delegate,
        child: Builder(
          builder: (context) {
            final registrar = SelectionContainer.maybeOf(context);
            Widget content = _SpoilerMaskBox(
              hiddenRanges: widget.hiddenRanges,
              revealedRanges: widget.revealedRanges,
              maskColor: widget.maskColor,
              revealedColor: widget.revealedColor,
              child: RichText(
                text: widget.span,
                textAlign: defaultStyle.textAlign ?? TextAlign.start,
                textScaler: MediaQuery.textScalerOf(context),
                textDirection: Directionality.of(context),
                locale: Localizations.maybeLocaleOf(context),
                softWrap: defaultStyle.softWrap,
                overflow: defaultStyle.overflow,
                maxLines: defaultStyle.maxLines,
                textWidthBasis: defaultStyle.textWidthBasis,
                textHeightBehavior:
                    defaultStyle.textHeightBehavior ??
                    DefaultTextHeightBehavior.maybeOf(context),
                selectionRegistrar: registrar,
                selectionColor:
                    selectionStyle.selectionColor ??
                    DefaultSelectionStyle.defaultColor,
              ),
            );
            if (registrar != null) {
              content = MouseRegion(
                cursor: selectionStyle.mouseCursor ?? SystemMouseCursors.text,
                child: content,
              );
            }
            return content;
          },
        ),
      ),
    );
  }
}

final class _RedactingSelectionDelegate
    extends MultiSelectableSelectionContainerDelegate {
  _RedactingSelectionDelegate({
    required this.plainText,
    required this.hiddenRanges,
  });

  String plainText;
  List<(int, int)> hiddenRanges;

  @override
  void ensureChildUpdated(Selectable selectable) {}

  @override
  SelectedContent? getSelectedContent() {
    if (hiddenRanges.isEmpty) {
      return super.getSelectedContent();
    }
    if (selectables.length != 1) {
      return null;
    }
    final range = selectables.first.getSelection();
    if (range == null) return null;

    final start = math
        .min(range.startOffset, range.endOffset)
        .clamp(0, plainText.length);
    final end = math
        .max(range.startOffset, range.endOffset)
        .clamp(0, plainText.length);
    if (start >= end) return null;

    final buffer = StringBuffer();
    var cursor = start;
    for (final (hStart, hEnd) in hiddenRanges) {
      if (hEnd <= cursor || hStart >= end) continue;
      if (hStart > cursor) {
        buffer.write(plainText.substring(cursor, hStart));
      }
      final slice = plainText.substring(
        math.max(cursor, hStart),
        math.min(end, hEnd),
      );
      buffer.write('\u2588' * slice.characters.length);
      cursor = math.min(end, hEnd);
    }
    if (cursor < end) {
      buffer.write(plainText.substring(cursor, end));
    }
    return SelectedContent(plainText: buffer.toString());
  }
}

final class _SpoilerMaskBox extends SingleChildRenderObjectWidget {
  const _SpoilerMaskBox({
    required this.hiddenRanges,
    required this.revealedRanges,
    required this.maskColor,
    required this.revealedColor,
    required super.child,
  });

  final List<(int, int)> hiddenRanges;
  final List<(int, int)> revealedRanges;
  final Color maskColor;
  final Color revealedColor;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderSpoilerMaskBox(
        hiddenRanges: hiddenRanges,
        revealedRanges: revealedRanges,
        maskColor: maskColor,
        revealedColor: revealedColor,
      );

  @override
  void updateRenderObject(
    BuildContext context,
    covariant _RenderSpoilerMaskBox renderObject,
  ) {
    renderObject
      ..hiddenRanges = hiddenRanges
      ..revealedRanges = revealedRanges
      ..maskColor = maskColor
      ..revealedColor = revealedColor;
  }
}

final class _RenderSpoilerMaskBox extends RenderProxyBox {
  _RenderSpoilerMaskBox({
    required List<(int, int)> hiddenRanges,
    required List<(int, int)> revealedRanges,
    required Color maskColor,
    required Color revealedColor,
  }) : _hiddenRanges = hiddenRanges,
       _revealedRanges = revealedRanges,
       _maskColor = maskColor,
       _revealedColor = revealedColor;

  List<(int, int)> _hiddenRanges;
  set hiddenRanges(List<(int, int)> value) {
    if (listEquals(_hiddenRanges, value)) return;
    _hiddenRanges = value;
    markNeedsPaint();
  }

  List<(int, int)> _revealedRanges;
  set revealedRanges(List<(int, int)> value) {
    if (listEquals(_revealedRanges, value)) return;
    _revealedRanges = value;
    markNeedsPaint();
  }

  Color _maskColor;
  set maskColor(Color value) {
    if (_maskColor == value) return;
    _maskColor = value;
    markNeedsPaint();
  }

  Color _revealedColor;
  set revealedColor(Color value) {
    if (_revealedColor == value) return;
    _revealedColor = value;
    markNeedsPaint();
  }

  static bool _isSameVisualLine(Rect a, Rect b) {
    final overlap = math.min(a.bottom, b.bottom) - math.max(a.top, b.top);
    final minHeight = math.min(a.height, b.height);
    return minHeight > 0 && overlap > minHeight * 0.5;
  }

  static List<Rect> _collectMergedRects(
    RenderParagraph paragraph,
    List<(int, int)> ranges,
  ) {
    final result = <Rect>[];
    for (final (start, end) in ranges) {
      final boxes = paragraph.getBoxesForSelection(
        TextSelection(baseOffset: start, extentOffset: end),
        boxHeightStyle: ui.BoxHeightStyle.max,
      );
      final rangeRects = <Rect>[
        for (final box in boxes)
          if (box.right > box.left && box.bottom > box.top) box.toRect(),
      ];
      if (rangeRects.isEmpty) continue;

      rangeRects.sort((a, b) => a.top.compareTo(b.top));
      final lines = <List<Rect>>[];
      for (final rect in rangeRects) {
        if (lines.isNotEmpty && _isSameVisualLine(lines.last.first, rect)) {
          lines.last.add(rect);
        } else {
          lines.add(<Rect>[rect]);
        }
      }

      for (final line in lines) {
        line.sort((a, b) => a.left.compareTo(b.left));
        Rect? current;
        for (final rect in line) {
          if (current == null) {
            current = rect;
          } else if (rect.left <= current.right + 1.5) {
            current = Rect.fromLTRB(
              math.min(current.left, rect.left),
              math.min(current.top, rect.top),
              math.max(current.right, rect.right),
              math.max(current.bottom, rect.bottom),
            );
          } else {
            result.add(current);
            current = rect;
          }
        }
        if (current != null) {
          result.add(current);
        }
      }
    }
    return result;
  }

  static Path _buildBarPath(List<Rect> rects) {
    final path = Path();
    for (final rect in rects) {
      final hInset = rect.width > 4.0 ? 0.5 : 0.0;
      final vInset = rect.height > 6.0 ? 1.2 : 0.0;
      path.addRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTRB(
            rect.left + hInset,
            rect.top + vInset,
            rect.right - hInset,
            rect.bottom - vInset,
          ),
          const Radius.circular(3),
        ),
      );
    }
    return path;
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final paragraph = child;
    if ((_hiddenRanges.isEmpty && _revealedRanges.isEmpty) ||
        paragraph is! RenderParagraph) {
      super.paint(context, offset);
      return;
    }

    if (_revealedRanges.isNotEmpty) {
      final revealedRects = _collectMergedRects(paragraph, _revealedRanges);
      if (revealedRects.isNotEmpty) {
        context.canvas.drawPath(
          _buildBarPath(revealedRects).shift(offset),
          Paint()..color = _revealedColor,
        );
      }
    }

    if (_hiddenRanges.isEmpty) {
      super.paint(context, offset);
      return;
    }

    final hiddenRects = _collectMergedRects(paragraph, _hiddenRanges);
    if (hiddenRects.isEmpty) {
      super.paint(context, offset);
      return;
    }

    context.canvas.save();
    for (final rect in hiddenRects) {
      context.canvas.clipRect(rect.shift(offset), clipOp: ui.ClipOp.difference);
    }
    super.paint(context, offset);
    context.canvas.restore();

    context.canvas.drawPath(
      _buildBarPath(hiddenRects).shift(offset),
      Paint()..color = _maskColor,
    );
  }
}

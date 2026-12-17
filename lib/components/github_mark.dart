import 'package:flutter/material.dart';

/// Uses the same GitHub mark as site/header.template.html, without adding a
/// raster asset or a runtime SVG dependency.
class GitHubMark extends StatelessWidget {
  const GitHubMark({this.size = 24, this.color, super.key});

  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: CustomPaint(
      size: Size.square(size),
      painter: _GitHubMarkPainter(
        color ??
            IconTheme.of(context).color ??
            Theme.of(context).colorScheme.onSurface,
      ),
    ),
  );
}

class _GitHubMarkPainter extends CustomPainter {
  const _GitHubMarkPainter(this.color);

  final Color color;

  static final _path = Path()
    ..moveTo(6.766, 11.328)
    ..relativeCubicTo(-2.063, -.25, -3.516, -1.734, -3.516, -3.656)
    ..relativeCubicTo(0, -.781, .281, -1.625, .75, -2.188)
    ..relativeCubicTo(-.203, -.515, -.172, -1.609, .063, -2.062)
    ..relativeCubicTo(.625, -.078, 1.468, .25, 1.968, .703)
    ..relativeCubicTo(.594, -.187, 1.219, -.281, 1.985, -.281)
    ..relativeCubicTo(.765, 0, 1.39, .094, 1.953, .265)
    ..relativeCubicTo(.484, -.437, 1.344, -.765, 1.969, -.687)
    ..relativeCubicTo(.218, .422, .25, 1.515, .046, 2.047)
    ..relativeCubicTo(.5, .593, .766, 1.39, .766, 2.203)
    ..relativeCubicTo(0, 1.922, -1.453, 3.375, -3.547, 3.64)
    ..relativeCubicTo(.531, .344, .89, 1.094, .89, 1.954)
    ..relativeLineTo(0, 1.625)
    ..relativeCubicTo(0, .468, .391, .734, .86, .547)
    ..cubicTo(13.781, 14.359, 16, 11.53, 16, 8.03)
    ..cubicTo(16, 3.61, 12.406, 0, 7.984, 0)
    ..cubicTo(3.563, 0, 0, 3.61, 0, 8.031)
    ..relativeArcToPoint(
      const Offset(5.172, 7.422),
      radius: const Radius.circular(7.88),
      clockwise: false,
    )
    ..relativeCubicTo(.422, .156, .828, -.125, .828, -.547)
    ..relativeLineTo(0, -1.25)
    ..relativeCubicTo(-.219, .094, -.5, .156, -.75, .156)
    ..relativeCubicTo(-1.031, 0, -1.64, -.562, -2.078, -1.609)
    ..relativeCubicTo(-.172, -.422, -.36, -.672, -.719, -.719)
    ..relativeCubicTo(-.187, -.015, -.25, -.093, -.25, -.187)
    ..relativeCubicTo(0, -.188, .313, -.328, .625, -.328)
    ..relativeCubicTo(.453, 0, .844, .281, 1.25, .86)
    ..relativeCubicTo(.313, .452, .64, .655, 1.031, .655)
    ..relativeCubicTo(.391, 0, .641, -.14, 1, -.5)
    ..relativeCubicTo(.266, -.265, .47, -.5, .657, -.656)
    ..close();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 16, size.height / 16);
    canvas.drawPath(_path, Paint()..color = color);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_GitHubMarkPainter oldDelegate) =>
      oldDelegate.color != color;
}

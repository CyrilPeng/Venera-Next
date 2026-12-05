import 'dart:math' as math;

import 'package:flutter/painting.dart';
import 'package:venera_next/foundation/reader_menu_lock.dart';

/// The allowed top-left coordinates of the entire 48-dp touch target.
class ReaderMenuLockGeometry {
  const ReaderMenuLockGeometry._(this.bounds, this.isLandscape);

  static const targetSize = 48.0;
  static const edgeGap = 8.0;

  final Rect bounds;
  final bool isLandscape;

  factory ReaderMenuLockGeometry.resolve({
    required Size size,
    EdgeInsets padding = EdgeInsets.zero,
    EdgeInsets viewPadding = EdgeInsets.zero,
    EdgeInsets systemGestureInsets = EdgeInsets.zero,
    double bottomClearance = 0,
  }) {
    double inset(double padding, double view, double gesture) =>
        math.max(padding, math.max(view, gesture)) + edgeGap;
    (double, double) axis(double extent, double before, double after) {
      final end = extent - after - targetSize;
      if (end >= before) return (before, end);
      // A small resized window may have no room for both native safe insets.
      final center = math.max(0.0, (extent - targetSize) / 2);
      return (center, center);
    }

    final (left, right) = axis(
      size.width,
      inset(padding.left, viewPadding.left, systemGestureInsets.left),
      inset(padding.right, viewPadding.right, systemGestureInsets.right),
    );
    final (top, bottom) = axis(
      size.height,
      inset(padding.top, viewPadding.top, systemGestureInsets.top),
      inset(padding.bottom, viewPadding.bottom, systemGestureInsets.bottom) +
          math.max(0.0, bottomClearance),
    );
    return ReaderMenuLockGeometry._(
      Rect.fromLTRB(left, top, right, bottom),
      size.width > size.height,
    );
  }

  Offset clamp(Offset offset) => Offset(
    offset.dx.clamp(bounds.left, bounds.right),
    offset.dy.clamp(bounds.top, bounds.bottom),
  );

  Offset offset(ReaderMenuLockPosition position) {
    final fraction = position.normalizedFraction;
    return switch (position.edge) {
      ReaderMenuLockEdge.left => Offset(
        bounds.left,
        bounds.top + bounds.height * fraction,
      ),
      ReaderMenuLockEdge.top => Offset(
        bounds.left + bounds.width * fraction,
        bounds.top,
      ),
      ReaderMenuLockEdge.right => Offset(
        bounds.right,
        bounds.top + bounds.height * fraction,
      ),
      ReaderMenuLockEdge.bottom => Offset(
        bounds.left + bounds.width * fraction,
        bounds.bottom,
      ),
    };
  }

  ReaderMenuLockPosition snap(
    Offset offset, {
    required ReaderMenuLockEdge preferredEdge,
  }) {
    final point = clamp(offset);
    double distance(ReaderMenuLockEdge edge) => switch (edge) {
      ReaderMenuLockEdge.left => point.dx - bounds.left,
      ReaderMenuLockEdge.top => point.dy - bounds.top,
      ReaderMenuLockEdge.right => bounds.right - point.dx,
      ReaderMenuLockEdge.bottom => bounds.bottom - point.dy,
    };
    var edge = preferredEdge;
    for (final candidate in ReaderMenuLockEdge.values) {
      // Preserve the previous edge at an exact corner tie.
      if (distance(candidate) < distance(edge) - 0.01) edge = candidate;
    }
    final vertical =
        edge == ReaderMenuLockEdge.left || edge == ReaderMenuLockEdge.right;
    final extent = vertical ? bounds.height : bounds.width;
    final fraction = extent == 0
        ? 0.5
        : vertical
        ? (point.dy - bounds.top) / extent
        : (point.dx - bounds.left) / extent;
    return ReaderMenuLockPosition(edge, fraction: fraction);
  }

  @override
  bool operator ==(Object other) =>
      other is ReaderMenuLockGeometry &&
      other.bounds == bounds &&
      other.isLandscape == isLandscape;

  @override
  int get hashCode => Object.hash(bounds, isLandscape);
}

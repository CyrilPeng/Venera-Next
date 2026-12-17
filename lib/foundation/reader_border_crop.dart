enum ReaderBorderCropMode { off, manual }

enum ReaderBorderCropAlternation { none, even, odd }

typedef ReaderBorderInsets = ({double left, double right});

/// Insets are fractions of the decoded page's original width. Leave room on
/// both sides of the original center so wide pages can still be split there.
class ReaderBorderCrop {
  const ReaderBorderCrop._(
    this.mode,
    this.left,
    this.right, [
    this.swapSidesOn = ReaderBorderCropAlternation.none,
  ]);

  static const overrideKey = 'readerBorderCropOverride';
  static const maxInset = 0.45;
  static const off = ReaderBorderCrop._(ReaderBorderCropMode.off, 0, 0);

  factory ReaderBorderCrop.manual(
    double left,
    double right, {
    ReaderBorderCropAlternation swapSidesOn = ReaderBorderCropAlternation.none,
  }) => ReaderBorderCrop._(
    ReaderBorderCropMode.manual,
    _inset(left),
    _inset(right),
    swapSidesOn,
  );

  final ReaderBorderCropMode mode;
  final double left;
  final double right;
  final ReaderBorderCropAlternation swapSidesOn;

  ReaderBorderCrop withMode(ReaderBorderCropMode mode) =>
      ReaderBorderCrop._(mode, left, right, swapSidesOn);

  ReaderBorderInsets insetsForPage(int imageNumber) {
    final swap = switch (swapSidesOn) {
      ReaderBorderCropAlternation.none => false,
      ReaderBorderCropAlternation.even => imageNumber.isEven,
      ReaderBorderCropAlternation.odd => imageNumber.isOdd,
    };
    return swap ? (left: right, right: left) : (left: left, right: right);
  }

  static double _inset(Object? value) =>
      value is num && value.isFinite ? value.toDouble().clamp(0, maxInset) : 0;

  static ReaderBorderCrop? fromStorage(Object? value) {
    if (value is! Map) return null;
    final mode = switch (value['mode']) {
      'off' || 'automatic' => ReaderBorderCropMode.off,
      'manual' => ReaderBorderCropMode.manual,
      _ => null,
    };
    if (mode == null) return null;
    final swapSidesOn = switch (value['swapSidesOn']) {
      'even' => ReaderBorderCropAlternation.even,
      'odd' => ReaderBorderCropAlternation.odd,
      _ => ReaderBorderCropAlternation.none,
    };
    return ReaderBorderCrop._(
      mode,
      _inset(value['left']),
      _inset(value['right']),
      swapSidesOn,
    );
  }

  Map<String, Object> toStorage() => {
    'mode': mode.name,
    if (left != 0) 'left': left,
    if (right != 0) 'right': right,
    if (swapSidesOn != ReaderBorderCropAlternation.none)
      'swapSidesOn': swapSidesOn.name,
  };
}

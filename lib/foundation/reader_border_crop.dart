enum ReaderBorderCropMode { off, automatic, manual }

/// Insets are fractions of the decoded page's original width. Leave room on
/// both sides of the original center so wide pages can still be split there.
class ReaderBorderCrop {
  const ReaderBorderCrop._(this.mode, this.left, this.right);

  static const overrideKey = 'readerBorderCropOverride';
  static const maxInset = 0.45;
  static const off = ReaderBorderCrop._(ReaderBorderCropMode.off, 0, 0);
  static const automatic = ReaderBorderCrop._(
    ReaderBorderCropMode.automatic,
    0,
    0,
  );

  factory ReaderBorderCrop.manual(double left, double right) =>
      ReaderBorderCrop._(
        ReaderBorderCropMode.manual,
        _inset(left),
        _inset(right),
      );

  final ReaderBorderCropMode mode;
  final double left;
  final double right;

  ReaderBorderCrop withMode(ReaderBorderCropMode mode) =>
      ReaderBorderCrop._(mode, left, right);

  static double _inset(Object? value) =>
      value is num && value.isFinite ? value.toDouble().clamp(0, maxInset) : 0;

  static ReaderBorderCrop? fromStorage(Object? value) {
    if (value is! Map) return null;
    final mode = switch (value['mode']) {
      'off' => ReaderBorderCropMode.off,
      'automatic' => ReaderBorderCropMode.automatic,
      'manual' => ReaderBorderCropMode.manual,
      _ => null,
    };
    return mode == null
        ? null
        : ReaderBorderCrop._(
            mode,
            _inset(value['left']),
            _inset(value['right']),
          );
  }

  Map<String, Object> toStorage() => {
    'mode': mode.name,
    if (left != 0) 'left': left,
    if (right != 0) 'right': right,
  };
}

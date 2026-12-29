import 'dart:ui';

/// The selection capabilities shared by gallery and continuous viewports.
abstract interface class ReaderImagePickingViewport {
  /// Zero-based, end-exclusive source images represented by the current page.
  (int start, int end)? get currentImageRange;

  /// Zero-based source index in the current chapter, preserving duplicate keys.
  int? getImageIndexByOffset(Offset offset);
}

class ReaderImagePickContext {
  const ReaderImagePickContext({
    required this.viewport,
    required this.images,
    required this.chapter,
    this.centeredIndex,
  });

  final ReaderImagePickingViewport viewport;
  final List<String> images;
  final int chapter;

  /// Zero-based index in [images]. The centered image may belong to a
  /// different chapter than the viewport's reading position.
  final int? centeredIndex;

  bool matches(ReaderImagePickContext? other) =>
      other != null &&
      identical(viewport, other.viewport) &&
      identical(images, other.images) &&
      centeredIndex == other.centeredIndex &&
      chapter == other.chapter;
}

class ReaderImagePick {
  const ReaderImagePick._(this.context, this.index);
  final ReaderImagePickContext context;
  final int index;

  bool isCurrent(ReaderImagePickContext? current) => context.matches(current);
}

/// Owns selection attempts; the shell supplies content and overlay adapters.
class ReaderImagePicker {
  ReaderImagePicker({required this.current, required this.selectPosition});

  final ReaderImagePickContext? Function() current;
  final Future<Offset?> Function() selectPosition;
  int _generation = 0;
  bool _disposed = false;

  Future<ReaderImagePick?> pick() async {
    if (_disposed) return null;
    final generation = ++_generation;
    final context = current();
    if (context == null || context.images.isEmpty) return null;
    final center = context.centeredIndex;
    final range = center == null
        ? context.viewport.currentImageRange
        : (center, center + 1);
    if (range != null && range.$2 - range.$1 == 1) {
      return range.$1 >= 0 && range.$2 <= context.images.length
          ? ReaderImagePick._(context, range.$1)
          : null;
    }

    final position = await selectPosition();
    if (_disposed ||
        generation != _generation ||
        position == null ||
        !context.matches(current())) {
      return null;
    }
    final index = context.viewport.getImageIndexByOffset(position);
    return index == null || index < 0 || index >= context.images.length
        ? null
        : ReaderImagePick._(context, index);
  }

  void dispose() {
    _disposed = true;
    _generation++;
  }
}

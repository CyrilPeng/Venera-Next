import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:venera_next/components/tv_navigation.dart';

import '../image_dimensions.dart';
import '../image_position.dart';
import 'document.dart';
import 'reading.dart';

class SubtitleDisplay extends ChangeNotifier {
  SubtitleDisplay(this.load);
  final Future<ChapterSubtitleIndex> Function(String) load;
  final indexes = <String, ChapterSubtitleIndex>{};
  final _loads = <String, Future<void>>{};
  final _failures = <String>{};
  bool visible = true;
  bool markersOnly = false;
  String? language;
  SubtitleHit? focus;
  bool _disposed = false;
  Timer? _timer;
  int _generation = 0;
  int _navigation = 0;
  int startNavigation() => ++_navigation;
  bool acceptsNavigation(int token) => !_disposed && _navigation == token;
  bool failed(String chapter) => _failures.contains(chapter);

  bool hasDialogues(String chapter, String imageKey) =>
      imageKey.startsWith('file://') &&
      indexes[chapter]?.byFile[imageKey.substring(7)]?.areas.isNotEmpty == true;

  Future<void> ensure(String chapter, {bool retryFailed = false}) {
    if (_disposed) return Future.value();
    if (retryFailed && _failures.remove(chapter)) _loads.remove(chapter);
    return _loads.putIfAbsent(chapter, () async {
      final generation = _generation;
      try {
        final index = await Future.sync(() => load(chapter));
        if (_disposed || generation != _generation) return;
        indexes[chapter] = index;
      } catch (_) {
        if (_disposed || generation != _generation) return;
        _failures.add(chapter);
      }
      notifyListeners();
    });
  }

  void refresh() {
    _generation++;
    _navigation++;
    _loads.clear();
    indexes.clear();
    _failures.clear();
    highlight(null);
  }

  void configure(bool show, String? selected) {
    visible = show;
    language = selected;
    notifyListeners();
  }

  void toggleMarkers() {
    markersOnly = !markersOnly;
    notifyListeners();
  }

  void highlight(SubtitleHit? hit) {
    _timer?.cancel();
    focus = hit;
    notifyListeners();
  }

  void reveal(BuildContext context, SubtitleHit hit) {
    if (!context.mounted ||
        !identical(focus, hit) ||
        _timer?.isActive == true) {
      return;
    }
    unawaited(Scrollable.ensureVisible(context, alignment: 0.5));
    _timer = Timer(const Duration(seconds: 3), () => highlight(null));
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    super.dispose();
  }
}

class SubtitleScope extends InheritedNotifier<SubtitleDisplay> {
  const SubtitleScope({
    super.key,
    required super.notifier,
    required super.child,
  });
  static SubtitleDisplay? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<SubtitleScope>()?.notifier;
}

Future<void> showSubtitleDialogue(BuildContext context, String text) =>
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        content: TvNavigation.enabledOf(context)
            ? Shortcuts(
                shortcuts: const {
                  SingleActivator(LogicalKeyboardKey.arrowUp): ScrollIntent(
                    direction: AxisDirection.up,
                    type: ScrollIncrementType.page,
                  ),
                  SingleActivator(LogicalKeyboardKey.arrowDown): ScrollIntent(
                    direction: AxisDirection.down,
                    type: ScrollIncrementType.page,
                  ),
                },
                child: Focus(
                  autofocus: true,
                  child: Text(
                    text,
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
              )
            : SelectableText(text),
      ),
    );

List<Rect> projectSubtitleArea({
  required SubtitleBounds area,
  required Size original,
  required Size decoded,
  required Rect crop,
  required Rect destination,
  required bool split,
  required bool invert,
}) {
  if (original.isEmpty ||
      decoded.isEmpty ||
      crop.isEmpty ||
      destination.isEmpty) {
    return [];
  }
  final rect = Rect.fromLTRB(
    area.left * decoded.width / original.width,
    area.top * decoded.height / original.height,
    area.right * decoded.width / original.width,
    area.bottom * decoded.height / original.height,
  );
  Rect? project(Rect source, Rect target) {
    final visible = rect.intersect(source);
    if (visible.isEmpty) return null;
    return Rect.fromLTRB(
      target.left + (visible.left - source.left) * target.width / source.width,
      target.top + (visible.top - source.top) * target.height / source.height,
      target.left + (visible.right - source.left) * target.width / source.width,
      target.top +
          (visible.bottom - source.top) * target.height / source.height,
    );
  }

  if (!split) return [?project(crop, destination)];
  final pieces = <Rect>[];
  for (final slice in splitWideImageSlices(invert: invert)) {
    final region = slice.paintedRegion(
      crop: crop,
      center: decoded.width / 2,
      destination: destination,
    );
    final visible = project(region.source, region.target);
    if (visible != null) pieces.add(visible);
  }
  return pieces;
}

class PageSubtitleLayer extends StatelessWidget {
  const PageSubtitleLayer({
    super.key,
    required this.chapter,
    required this.imageKey,
    required this.original,
    required this.decoded,
    required this.crop,
    required this.fit,
    required this.alignment,
    required this.split,
    required this.invert,
    required this.scale,
  });
  final String chapter, imageKey;
  final Size original, decoded;
  final Rect crop;
  final BoxFit fit;
  final Alignment alignment;
  final bool split, invert;
  final double scale;

  @override
  Widget build(BuildContext context) {
    final display = SubtitleScope.of(context);
    if (display == null || !imageKey.startsWith('file://')) {
      return const SizedBox.shrink();
    }
    unawaited(display.ensure(chapter));
    final file = imageKey.substring(7);
    final index = display.indexes[chapter];
    final page = index?.byFile[file];
    if (index == null || page == null) {
      return const SizedBox.shrink();
    }
    final focus = display.focus;
    final pageHit = focus?.chapter == chapter && focus?.page.id == page.id
        ? focus
        : null;
    if (!display.visible && pageHit == null) return const SizedBox.shrink();
    final dialogues = {
      for (final hit in index.dialoguesFor(file, display.language))
        hit.area.dialogue: hit.area,
    };
    if (pageHit != null) {
      dialogues.putIfAbsent(pageHit.area.dialogue, () => pageHit.area);
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = constraints.biggest;
        final sourceSize = split
            ? stackedImageSize(crop, decoded.width / 2)
            : crop.size;
        final fitted = applyBoxFit(fit, sourceSize / scale, size);
        final dest = alignment.inscribe(fitted.destination, Offset.zero & size);
        final source = split
            ? crop
            : alignment.inscribe(fitted.source * scale, crop);
        final pieces = <Widget>[];
        final described = <String>{};
        var anchorHit = pageHit;
        for (final area in page.areas) {
          final dialogue = dialogues[area.dialogue];
          if (dialogue == null || dialogue.language != area.language) continue;
          final matching = area.dialogue == pageHit?.area.dialogue;
          if (!display.visible && !matching) continue;
          void open() => showSubtitleDialogue(context, dialogue.text);

          final rects = projectSubtitleArea(
            area: area.bounds,
            original: original,
            decoded: decoded,
            crop: source,
            destination: dest,
            split: split,
            invert: invert,
          );
          for (final rect in rects) {
            final revealHit = matching ? anchorHit : null;
            if (revealHit != null) anchorHit = null;
            final marker = display.markersOnly || rects.length > 1;
            final first = described.add(area.dialogue);
            pieces.add(
              Positioned.fromRect(
                rect: rect,
                child: Builder(
                  builder: (context) {
                    if (revealHit != null) {
                      WidgetsBinding.instance.addPostFrameCallback(
                        (_) => display.reveal(context, revealHit),
                      );
                    }
                    final bubble = Material(
                      type: MaterialType.transparency,
                      child: InkWell(
                        onTap: open,
                        canRequestFocus: first,
                        child: display.visible && !marker
                            ? Align(
                                alignment: Alignment.topLeft,
                                child: _BubbleText(text: area.text),
                              )
                            : null,
                      ),
                    );
                    if (!first) return ExcludeSemantics(child: bubble);
                    return Semantics(
                      container: true,
                      button: true,
                      label: dialogue.text,
                      onTap: open,
                      excludeSemantics: true,
                      child: bubble,
                    );
                  },
                ),
              ),
            );
            if (display.visible && marker) {
              final diameter = size.shortestSide.clamp(0.0, 21.0);
              final radius = diameter / 2;
              pieces.add(
                Positioned(
                  left: (rect.left - radius).clamp(0.0, size.width - diameter),
                  top: (rect.top - radius).clamp(0.0, size.height - diameter),
                  width: diameter,
                  height: diameter,
                  child: ClipOval(
                    child: GestureDetector(
                      excludeFromSemantics: true,
                      behavior: HitTestBehavior.opaque,
                      onTap: open,
                      child: _BubbleText.marker,
                    ),
                  ),
                ),
              );
            }
            if (matching) {
              pieces.add(
                Positioned.fromRect(
                  rect: rect,
                  child: IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        border: Border.all(color: Colors.orange, width: 2),
                      ),
                    ),
                  ),
                ),
              );
            }
          }
        }
        return Stack(children: pieces);
      },
    );
  }
}

class _BubbleText extends StatelessWidget {
  const _BubbleText({required this.text});

  final String text;

  static const marker = FittedBox(
    fit: BoxFit.scaleDown,
    child: DecoratedBox(
      decoration: BoxDecoration(
        color: Color(0xDB20272B),
        shape: BoxShape.circle,
      ),
      child: Padding(
        padding: EdgeInsets.all(4),
        child: Icon(Icons.chat_bubble_outline, size: 13, color: Colors.white),
      ),
    ),
  );

  static final _closingMarks = RegExp(r'^[，。！？、：；…」』）》”’!?.,]+$');

  bool _orphanedEnding(TextPainter painter) {
    final line = painter.getLineBoundary(
      TextPosition(offset: text.length, affinity: TextAffinity.upstream),
    );
    return line.start > 0 &&
        text[line.start - 1] != '\n' &&
        _closingMarks.hasMatch(line.textInside(text));
  }

  @override
  Widget build(BuildContext context) {
    if (text.isEmpty || text.length > 2048) return marker;
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = constraints.biggest;
        if (size.width < 16 || size.height < 14) return marker;
        final style = DefaultTextStyle.of(
          context,
        ).style.copyWith(color: Colors.black, height: 1.15, letterSpacing: 0);
        final painter = TextPainter(
          textDirection: Directionality.of(context),
          locale: Localizations.maybeLocaleOf(context),
          textAlign: TextAlign.center,
        );
        const minimum = 8;
        var low = minimum;
        var high = MediaQuery.textScalerOf(
          context,
        ).scale(16).round().clamp(minimum, 24);
        var best = 0;
        bool fits(int fontSize) {
          painter.text = TextSpan(
            text: text,
            style: style.copyWith(fontSize: fontSize.toDouble()),
          );
          painter.layout(maxWidth: size.width);
          return painter.height <= size.height &&
              painter.minIntrinsicWidth <= size.width;
        }

        try {
          while (low <= high) {
            final fontSize = (low + high) ~/ 2;
            if (fits(fontSize)) {
              best = fontSize;
              low = fontSize + 1;
            } else {
              high = fontSize - 1;
            }
          }
          if (best == 0) return marker;
          if (_closingMarks.hasMatch(text[text.length - 1])) {
            final smallest = (best * 0.75).ceil().clamp(minimum, best);
            for (var size = best; size >= smallest; size--) {
              if (fits(size) && !_orphanedEnding(painter)) {
                best = size;
                break;
              }
            }
          }
        } finally {
          painter.dispose();
        }
        return ColoredBox(
          color: Colors.white,
          child: Center(
            child: Text(
              text,
              style: style.copyWith(fontSize: best.toDouble()),
              textAlign: TextAlign.center,
              textScaler: TextScaler.noScaling,
            ),
          ),
        );
      },
    );
  }
}

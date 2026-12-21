import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:venera_next/foundation/comment_body.dart';
import 'package:venera_next/foundation/image_provider/cached_image.dart';
import 'package:venera_next/foundation/translations.dart';

import 'comment_link.dart';
import 'inline_spoiler_paragraph.dart';

/// Renders the source's ordered blocks without interpreting text as markup.
class StructuredCommentContent extends StatefulWidget {
  const StructuredCommentContent({
    super.key,
    required this.blocks,
    this.showImages = true,
    this.imageProvider,
    this.spoilerLabel,
    this.expandedSpoilerLabel,
  });

  final List<CommentBlock> blocks;
  final bool showImages;
  final ImageProvider<Object> Function(String)? imageProvider;
  final String? spoilerLabel, expandedSpoilerLabel;

  @override
  State<StructuredCommentContent> createState() =>
      _StructuredCommentContentState();
}

class _StructuredCommentContentState extends State<StructuredCommentContent> {
  final _links = <CommentTextBlock, TapGestureRecognizer>{};
  final _images = <CommentImageBlock, ImageProvider<Object>>{};
  final _inlineSpoilers =
      Map<CommentSpoilerBlock, TapGestureRecognizer>.identity();
  final _revealedSpoilers = Set<CommentSpoilerBlock>.identity();
  int _generation = 0;

  void _releaseLinks() {
    _generation++;
    for (final recognizer in _links.values) {
      recognizer.dispose();
    }
    _links.clear();
    for (final recognizer in _inlineSpoilers.values) {
      recognizer.dispose();
    }
    _inlineSpoilers.clear();
    _revealedSpoilers.clear();
    _images.clear();
  }

  @override
  void didUpdateWidget(StructuredCommentContent oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.blocks, widget.blocks)) _releaseLinks();
    if (!identical(oldWidget.imageProvider, widget.imageProvider)) {
      _images.clear();
    }
  }

  @override
  void dispose() {
    _releaseLinks();
    super.dispose();
  }

  TapGestureRecognizer _link(CommentTextBlock block) =>
      _links.putIfAbsent(block, () {
        final generation = _generation;
        return TapGestureRecognizer()
          ..onTap = () {
            if (!mounted || generation != _generation) return;
            openCommentLink(
              context,
              block.link!,
              isActive: () => mounted && generation == _generation,
            );
          };
      });

  TapGestureRecognizer _inlineSpoiler(CommentSpoilerBlock block) =>
      _inlineSpoilers.putIfAbsent(block, () {
        final generation = _generation;
        return TapGestureRecognizer()
          ..onTap = () {
            if (!mounted || generation != _generation) return;
            setState(() {
              _revealedSpoilers.add(block);
            });
          };
      });

  ImageProvider<Object> _imageProvider(CommentImageBlock block) =>
      _images.putIfAbsent(
        block,
        () =>
            widget.imageProvider?.call(block.url) ??
            CachedImageProvider(block.url),
      );

  Widget _image(CommentImageBlock block) {
    final generation = _generation;
    final provider = _imageProvider(block);
    final label = block.alt?.isNotEmpty == true
        ? block.alt!
        : 'Comment image'.tl;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = math.min(constraints.maxWidth, 360.0);
          return SizedBox(
            width: width,
            height: math.min(width * .75, 240.0),
            child: Semantics(
              label: label,
              button: true,
              child: Material(
                clipBehavior: Clip.antiAlias,
                borderRadius: BorderRadius.circular(8),
                color: Theme.of(context).colorScheme.surfaceContainerLow,
                child: InkWell(
                  onTap: () {
                    if (!mounted || generation != _generation) return;
                    if (block.link case final link?) {
                      openCommentLink(
                        context,
                        link,
                        isActive: () => mounted && generation == _generation,
                      );
                    } else {
                      _showImage(provider, label);
                    }
                  },
                  child: Image(
                    image: provider,
                    fit: BoxFit.contain,
                    excludeFromSemantics: true,
                    errorBuilder: (_, _, _) => Center(
                      child: Icon(
                        Icons.broken_image_outlined,
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  void _showImage(ImageProvider<Object> provider, String label) {
    showDialog<void>(
      context: context,
      builder: (context) => Dialog.fullscreen(
        child: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.only(left: 16, right: 4),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        label,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    IconButton(
                      tooltip: 'Close'.tl,
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.close),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: InteractiveViewer(
                    minScale: .5,
                    maxScale: 5,
                    child: Image(
                      image: provider,
                      fit: BoxFit.contain,
                      width: double.infinity,
                      height: double.infinity,
                      semanticLabel: label,
                      errorBuilder: (_, _, _) => const Center(
                        child: Icon(Icons.broken_image_outlined),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final parts = <Widget>[];
    var spans = <InlineSpan>[];
    var hiddenRanges = <(int, int)>[];
    var revealedRanges = <(int, int)>[];
    var hasInlineSpoiler = false;

    int currentSpanOffset() {
      var length = 0;
      for (final span in spans) {
        length += span.toPlainText(includeSemanticsLabels: false).length;
      }
      return length;
    }

    void flush() {
      if (spans.isEmpty) return;
      if (!hasInlineSpoiler) {
        parts.add(
          SelectableText.rich(
            TextSpan(
              style: DefaultTextStyle.of(context).style,
              children: List<InlineSpan>.of(spans),
            ),
          ),
        );
      } else {
        final rootSpan = TextSpan(
          style: DefaultTextStyle.of(context).style,
          children: spans,
        );
        final maskColor = Theme.of(context).colorScheme.onSurfaceVariant;
        final isDark = Theme.of(context).brightness == Brightness.dark;
        parts.add(
          InlineSpoilerParagraph(
            span: rootSpan,
            plainText: rootSpan.toPlainText(includeSemanticsLabels: false),
            hiddenRanges: List.unmodifiable(hiddenRanges),
            revealedRanges: List.unmodifiable(revealedRanges),
            maskColor: maskColor,
            revealedColor: maskColor.withValues(alpha: isDark ? 0.28 : 0.18),
          ),
        );
      }
      spans = <InlineSpan>[];
      hiddenRanges = <(int, int)>[];
      revealedRanges = <(int, int)>[];
      hasInlineSpoiler = false;
    }

    for (var index = 0; index < widget.blocks.length; index++) {
      final block = widget.blocks[index];
      switch (block) {
        case CommentTextBlock():
          spans.add(
            TextSpan(
              text: block.text,
              style: block.link == null
                  ? null
                  : TextStyle(color: Theme.of(context).colorScheme.primary),
              recognizer: block.link == null ? null : _link(block),
            ),
          );
        case CommentBreakBlock():
          spans.add(const TextSpan(text: '\n'));
        case CommentImageBlock():
          flush();
          if (widget.showImages) parts.add(_image(block));
        case CommentSpoilerBlock():
          if (block.inlineText case final plainText?) {
            hasInlineSpoiler = true;
            final start = currentSpanOffset();
            final end = start + plainText.length;

            if (_revealedSpoilers.contains(block)) {
              revealedRanges.add((start, end));
              spans.add(TextSpan(text: plainText));
            } else {
              hiddenRanges.add((start, end));
              final blockLabel = block.label?.trim();
              final sourceLabel = widget.spoilerLabel?.trim();
              final collapsedLabel =
                  (blockLabel != null && blockLabel.isNotEmpty)
                  ? blockLabel
                  : (sourceLabel != null && sourceLabel.isNotEmpty)
                  ? sourceLabel
                  : 'Show spoiler'.tl;
              spans.add(
                TextSpan(
                  text: plainText,
                  semanticsLabel: collapsedLabel,
                  mouseCursor: SystemMouseCursors.click,
                  recognizer: _inlineSpoiler(block),
                ),
              );
            }
          } else {
            flush();
            parts.add(
              _CommentSpoiler(
                key: ValueKey((index, block)),
                block: block,
                showImages: widget.showImages,
                imageProvider: widget.imageProvider,
                spoilerLabel: widget.spoilerLabel,
                expandedSpoilerLabel: widget.expandedSpoilerLabel,
              ),
            );
          }
      }
    }
    flush();
    final content = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: parts,
    );
    return widget.showImages
        ? content
        : SingleChildScrollView(primary: false, child: content);
  }
}

class _CommentSpoiler extends StatefulWidget {
  const _CommentSpoiler({
    super.key,
    required this.block,
    required this.showImages,
    this.imageProvider,
    this.spoilerLabel,
    this.expandedSpoilerLabel,
  });

  final CommentSpoilerBlock block;
  final bool showImages;
  final ImageProvider<Object> Function(String)? imageProvider;
  final String? spoilerLabel, expandedSpoilerLabel;

  @override
  State<_CommentSpoiler> createState() => _CommentSpoilerState();
}

class _CommentSpoilerState extends State<_CommentSpoiler> {
  bool _expanded = false;

  Widget _content() => _expanded
      ? Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
          child: StructuredCommentContent(
            blocks: widget.block.children,
            showImages: widget.showImages,
            imageProvider: widget.imageProvider,
            spoilerLabel: widget.spoilerLabel,
            expandedSpoilerLabel: widget.expandedSpoilerLabel,
          ),
        )
      : const SizedBox(width: double.infinity);

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: Material(
      color: Theme.of(context).colorScheme.surfaceContainerLow,
      borderRadius: BorderRadius.circular(8),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          MergeSemantics(
            child: Semantics(
              expanded: _expanded,
              child: TextButton(
                style: TextButton.styleFrom(
                  minimumSize: const Size(0, 48),
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                ),
                onPressed: () => setState(() => _expanded = !_expanded),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        _expanded
                            ? widget.block.expandedLabel ??
                                  widget.expandedSpoilerLabel ??
                                  'Hide spoiler'.tl
                            : widget.block.label ??
                                  widget.spoilerLabel ??
                                  'Show spoiler'.tl,
                      ),
                    ),
                    ExcludeSemantics(
                      child: Icon(
                        _expanded ? Icons.expand_less : Icons.expand_more,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (MediaQuery.disableAnimationsOf(context))
            _content()
          else
            AnimatedSize(
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOut,
              child: _content(),
            ),
        ],
      ),
    ),
  );
}

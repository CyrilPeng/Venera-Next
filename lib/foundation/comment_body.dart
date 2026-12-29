import 'comment_interaction.dart';

/// Source-defined comment structure. Legacy strings keep their markup dialect;
/// structured text is literal and is never parsed as HTML.
class CommentBody {
  const CommentBody.text(String value)
    : legacyText = value,
      blocks = const [],
      text = value;

  CommentBody._structured(List<CommentBlock> value)
    : legacyText = null,
      blocks = List.unmodifiable(value),
      text = _plainText(value);

  factory CommentBody.fromSource(Object? value) {
    if (value is String) return CommentBody.text(value);
    if (value is! List) {
      throw const FormatException(
        'Comment content must be a string or a block list',
      );
    }
    return CommentBody._structured(_CommentBodyParser().read(value));
  }

  final String? legacyText;
  final List<CommentBlock> blocks;

  /// Text for existing keyword filters. Images do not contribute URLs;
  /// spoiler text remains filterable while visually hidden.
  final String text;

  bool get isStructured => legacyText == null;

  static String _plainText(List<CommentBlock> blocks) {
    final buffer = StringBuffer();
    void append(List<CommentBlock> children) {
      for (final block in children) {
        switch (block) {
          case CommentTextBlock():
            buffer.write(block.text);
          case CommentBreakBlock():
            buffer.writeln();
          case CommentImageBlock():
            buffer.writeln();
          case CommentSpoilerBlock():
            if (block.inlineText case final text?) {
              buffer.write(text);
            } else if (block.maskedImage != null) {
              buffer.writeln();
            } else {
              buffer.writeln();
              append(block.children);
              buffer.writeln();
            }
        }
      }
    }

    append(blocks);
    return buffer.toString();
  }
}

sealed class CommentBlock {
  const CommentBlock();
}

final class CommentTextBlock extends CommentBlock {
  const CommentTextBlock(this.text, {this.link});

  final String text;
  final String? link;
}

final class CommentImageBlock extends CommentBlock {
  const CommentImageBlock(this.url, {this.link, this.alt});

  final String url;
  final String? link;
  final String? alt;
}

final class CommentBreakBlock extends CommentBlock {
  const CommentBreakBlock();
}

final class CommentSpoilerBlock extends CommentBlock {
  CommentSpoilerBlock(
    List<CommentBlock> children, {
    this.inline = false,
    this.mask = false,
    this.label,
    this.expandedLabel,
  }) : children = List.unmodifiable(children);

  static final _hardBreak = RegExp(r'[\r\n\v\f\u0085\u2028\u2029]');
  static final _blankOnly = RegExp(
    r'^[\s\u200b-\u200f\u202a-\u202e\u2060-\u206f\ufeff]*$',
  );

  final List<CommentBlock> children;
  final bool inline;
  final bool mask;
  final String? label, expandedLabel;

  /// Eligible single-line plain text for inline masking; null falls back to
  /// the block-level spoiler.
  String? get inlineText {
    if (!inline || mask || children.isEmpty) return null;
    final buffer = StringBuffer();
    for (final child in children) {
      if (child is! CommentTextBlock || child.link != null) return null;
      if (_hardBreak.hasMatch(child.text)) return null;
      buffer.write(child.text);
    }
    final text = buffer.toString();
    return _blankOnly.hasMatch(text) ? null : text;
  }

  /// Eligible single image for in-place masking; null falls back to the
  /// block-level spoiler when the content is not exactly one image plus
  /// optional blank text.
  CommentImageBlock? get maskedImage {
    if (!mask || inline || children.isEmpty) return null;
    CommentImageBlock? image;
    for (final child in children) {
      switch (child) {
        case CommentImageBlock():
          if (image != null) return null;
          image = child;
        case CommentTextBlock(:final text, :final link):
          if (link != null || !_blankOnly.hasMatch(text)) return null;
        case CommentBreakBlock() || CommentSpoilerBlock():
          return null;
      }
    }
    return image;
  }
}

/// Structured links and images use absolute HTTP(S) URLs. The legacy renderer
/// retains its own link dialect.
bool isCommentHttpUrl(String value) {
  if (value.length > 8192 || RegExp(r'[\x00-\x20\x7f]').hasMatch(value)) {
    return false;
  }
  final uri = Uri.tryParse(value);
  return uri != null &&
      (uri.scheme == 'http' || uri.scheme == 'https') &&
      uri.hasAuthority &&
      uri.host.isNotEmpty &&
      uri.userInfo.isEmpty;
}

class _CommentBodyParser {
  static const _maximumBlocks = 1000;
  static const _maximumImages = 64;
  static const _maximumTextLength = 256 * 1024;
  static const _maximumDepth = 8;
  final _activeLists = Set<Object>.identity();
  int _blocks = 0;
  int _images = 0;
  int _textLength = 0;

  String _string(Object? value, String field) {
    if (value is! String) {
      throw FormatException('Comment block $field must be a string');
    }
    _textLength += value.length;
    if (_textLength > _maximumTextLength) {
      throw const FormatException('Comment block text exceeds the size limit');
    }
    return value;
  }

  String? _optionalString(Map value, String field) {
    final item = value[field];
    return item == null ? null : _string(item, field);
  }

  bool _optionalBool(Map value, String field) {
    final item = value[field];
    if (item == null) return false;
    if (item is! bool) {
      throw FormatException('Comment block $field must be a boolean');
    }
    return item;
  }

  String _url(Object? value, String field) {
    final url = _string(value, field);
    if (!isCommentHttpUrl(url)) {
      throw FormatException(
        'Comment block $field must be an absolute HTTP(S) URL',
      );
    }
    return url;
  }

  String? _link(Map value) =>
      value['link'] == null ? null : _url(value['link'], 'link');

  List<CommentBlock> read(List value, [int depth = 0]) {
    if (depth > _maximumDepth) {
      throw const FormatException('Comment spoiler nesting exceeds the limit');
    }
    if (!_activeLists.add(value)) {
      throw const FormatException('Comment blocks cannot contain cycles');
    }
    try {
      final result = <CommentBlock>[];
      for (final raw in value) {
        if (++_blocks > _maximumBlocks) {
          throw const FormatException('Comment block count exceeds the limit');
        }
        if (raw is! Map) {
          throw const FormatException('Comment blocks must be objects');
        }
        switch (raw['type']) {
          case 'text':
            result.add(
              CommentTextBlock(_string(raw['text'], 'text'), link: _link(raw)),
            );
          case 'image':
            if (++_images > _maximumImages) {
              throw const FormatException(
                'Comment image count exceeds the limit',
              );
            }
            result.add(
              CommentImageBlock(
                _url(raw['url'], 'url'),
                link: _link(raw),
                alt: _optionalString(raw, 'alt'),
              ),
            );
          case 'break':
            result.add(const CommentBreakBlock());
          case 'spoiler':
            final children = raw['children'];
            if (children is! List) {
              throw const FormatException(
                'Comment spoiler children must be a block list',
              );
            }
            // A mistyped presentation hint must not discard the discussion or
            // expose its content. Keep the ordinary collapsed spoiler instead.
            final mask = raw['mask'];
            final invalidMask = mask != null && mask is! bool;
            result.add(
              CommentSpoilerBlock(
                read(children, depth + 1),
                inline: !invalidMask && _optionalBool(raw, 'inline'),
                mask: mask == true,
                label: commentOptionalLabel(_optionalString(raw, 'label')),
                expandedLabel: commentOptionalLabel(
                  _optionalString(raw, 'expandedLabel'),
                ),
              ),
            );
          default:
            throw const FormatException('Unsupported comment block type');
        }
      }
      return result;
    } finally {
      _activeLists.remove(value);
    }
  }
}

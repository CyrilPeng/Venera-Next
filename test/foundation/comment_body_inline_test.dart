import 'package:flutter_test/flutter_test.dart';
import 'package:venera_next/foundation/comment_body.dart';

void main() {
  Map<String, Object?> block(
    String text, {
    Object? inline,
    Object? link,
    bool breakBefore = false,
  }) => {
    'type': 'spoiler',
    'inline': ?inline,
    'children': [
      if (breakBefore) {'type': 'break'},
      {'type': 'text', 'text': text, 'link': ?link},
    ],
  };

  test('eligible inline spoiler keeps keyword text continuous', () {
    final body = CommentBody.fromSource([
      {'type': 'text', 'text': '前面 '},
      block('主角的老师', inline: true),
      {'type': 'text', 'text': ' 后面'},
    ]);
    final s = body.blocks[1] as CommentSpoilerBlock;
    expect(s.inlineText, '主角的老师');
    expect(body.text, '前面 主角的老师 后面');
    expect(body.text.contains('\n'), isFalse);
  });

  test('block-level spoiler keeps the legacy newline wrapping', () {
    final body = CommentBody.fromSource([block('主角的老师')]);
    final s = body.blocks.single as CommentSpoilerBlock;
    expect(s.inlineText, isNull);
    expect(body.text, '\n主角的老师\n');
  });

  test('inline falls back when children contain link/break/image/newline', () {
    for (final raw in [
      block('带链接', inline: true, link: 'https://example.test/x'),
      block('换行文本', inline: true, breakBefore: true),
      block('第一行\n第二行', inline: true),
      {
        'type': 'spoiler',
        'inline': true,
        'children': [
          {'type': 'image', 'url': 'https://example.test/a.png'},
        ],
      },
      block('', inline: true),
      block(' \t\u200b\u2060\ufeff ', inline: true),
    ]) {
      final body = CommentBody.fromSource([raw]);
      final s = body.blocks.single as CommentSpoilerBlock;
      expect(s.inlineText, isNull, reason: '$raw');
      expect(s.inline, isTrue);
    }
  });

  test('inline must be a boolean when present', () {
    expect(
      () => CommentBody.fromSource([block('x', inline: 'true')]),
      throwsA(isA<FormatException>()),
    );
    expect(
      () => CommentBody.fromSource([block('x', inline: 1)]),
      throwsA(isA<FormatException>()),
    );
  });

  test('inline + block labels survive parsing together with size budget', () {
    final body = CommentBody.fromSource([
      {
        'type': 'spoiler',
        'inline': true,
        'label': '块级：点开看剧透',
        'expandedLabel': '块级：收起',
        'children': [
          {'type': 'text', 'text': '短词'},
        ],
      },
    ]);
    final s = body.blocks.single as CommentSpoilerBlock;
    expect(s.inlineText, '短词');
    expect(s.label, '块级：点开看剧透');
    expect(s.expandedLabel, '块级：收起');
  });

  test('keyword hits a word spanning an inline spoiler boundary', () {
    final body = CommentBody.fromSource([
      {'type': 'text', 'text': '真是幕'},
      block('后黑', inline: true),
      {'type': 'text', 'text': '手'},
    ]);
    expect(body.text, '真是幕后黑手');
    expect(body.text.contains('幕后黑手'), isTrue);
    final re = RegExp('幕后黑手');
    expect(re.hasMatch(body.text), isTrue);
  });

  test(
    'parser rejects blank labels; raw block keeps label for renderer trim',
    () {
      expect(
        () => CommentBody.fromSource([
          {
            'type': 'spoiler',
            'inline': true,
            'label': '   ',
            'children': [
              {'type': 'text', 'text': 'x'},
            ],
          },
        ]),
        throwsA(isA<FormatException>()),
      );
      final s = CommentSpoilerBlock(
        const [CommentTextBlock('x')],
        inline: true,
        label: '   ',
      );
      expect(s.inlineText, 'x');
      expect(s.label, '   ');
    },
  );
}

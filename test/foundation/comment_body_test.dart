import 'package:flutter_test/flutter_test.dart';
import 'package:venera_next/foundation/comment_body.dart';

void main() {
  test('legacy markup is retained verbatim', () {
    const text =
        '<div>Before<br><img src="https://example.test/a.png">After</div>';
    final body = CommentBody.fromSource(text);
    expect(body.isStructured, isFalse);
    expect(body.legacyText, text);
    expect(body.text, text);
    expect(body.blocks, isEmpty);
  });

  test(
    'spoiler labels are detached, validated and included in the text budget',
    () {
      final raw = {
        'type': 'spoiler',
        'label': 'Read',
        'expandedLabel': 'Fold',
        'children': [
          {'type': 'text', 'text': 'Secret'},
        ],
      };
      final body = CommentBody.fromSource([raw]);
      raw['label'] = 'Changed';
      final block = body.blocks.single as CommentSpoilerBlock;
      expect(block.label, 'Read');
      expect(block.expandedLabel, 'Fold');
      expect(body.text, contains('Secret'));
      expect(body.text, isNot(contains('Read')));
      for (final label in <Object>['', 'x' * 121, 1]) {
        expect(
          () => CommentBody.fromSource([
            {'type': 'spoiler', 'label': label, 'children': []},
          ]),
          throwsFormatException,
        );
      }
      CommentBody budget(int length) => CommentBody.fromSource([
        {
          'type': 'spoiler',
          'label': 'x' * 120,
          'children': [
            {'type': 'text', 'text': 'x' * length},
          ],
        },
      ]);
      expect(budget(256 * 1024 - 120).isStructured, isTrue);
      expect(() => budget(256 * 1024 - 119), throwsFormatException);
    },
  );

  test(
    'malformed mask keeps content collapsed without discarding the comment',
    () {
      expect(CommentSpoilerBlock(const []).mask, isFalse);
      final body = CommentBody.fromSource([
        {
          'type': 'spoiler',
          'children': [
            {'type': 'image', 'url': 'https://example.test/a.png'},
          ],
        },
      ]);
      final block = body.blocks.single as CommentSpoilerBlock;
      expect(block.mask, isFalse);
      expect(block.maskedImage, isNull);
      final nullMask =
          CommentBody.fromSource([
                {
                  'type': 'spoiler',
                  'mask': null,
                  'children': [
                    {'type': 'image', 'url': 'https://example.test/a.png'},
                  ],
                },
              ]).blocks.single
              as CommentSpoilerBlock;
      expect(nullMask.mask, isFalse);
      expect(nullMask.maskedImage, isNull);
      for (final value in <Object>[1, 'true', [], {}]) {
        final invalid = CommentBody.fromSource([
          {
            'type': 'spoiler',
            'inline': true,
            'mask': value,
            'children': [
              {'type': 'text', 'text': 'hidden'},
            ],
          },
          {'type': 'text', 'text': 'after'},
        ]);
        final spoiler = invalid.blocks.first as CommentSpoilerBlock;
        expect(spoiler.inlineText, isNull);
        expect(spoiler.maskedImage, isNull);
        expect((spoiler.children.single as CommentTextBlock).text, 'hidden');
        expect(invalid.blocks, hasLength(2));
      }
    },
  );

  for (final url in [
    'https://example.test/static.png',
    'https://example.test/animated.gif',
  ]) {
    test('masked single image is eligible with blank text siblings: $url', () {
      final body = CommentBody.fromSource([
        {'type': 'text', 'text': 'Before'},
        {
          'type': 'spoiler',
          'mask': true,
          'label': 'Open image',
          'children': [
            {'type': 'text', 'text': '  \u200b '},
            {
              'type': 'image',
              'url': url,
              'link': 'https://example.test/source',
              'alt': 'Final boss',
            },
            {'type': 'text', 'text': '\n\t'},
          ],
        },
        {'type': 'text', 'text': 'After'},
      ]);
      final block = body.blocks[1] as CommentSpoilerBlock;
      final image = block.maskedImage;
      expect(image, isNotNull);
      expect(image!.url, url);
      expect(image.link, 'https://example.test/source');
      expect(image.alt, 'Final boss');
      expect(block.inlineText, isNull);
      expect(body.text, 'Before\nAfter');
      expect(body.text, isNot(contains(url)));
      expect(body.text, isNot(contains('Final boss')));
    });
  }

  for (final (index, raw) in <Map<String, Object?>>[
    {'type': 'spoiler', 'mask': true, 'children': []},
    {
      'type': 'spoiler',
      'mask': true,
      'children': [
        {'type': 'text', 'text': 'Plain'},
      ],
    },
    {
      'type': 'spoiler',
      'mask': true,
      'children': [
        {'type': 'text', 'text': '  \u200b '},
      ],
    },
    {
      'type': 'spoiler',
      'mask': true,
      'children': [
        {'type': 'image', 'url': 'https://example.test/1.png'},
        {'type': 'image', 'url': 'https://example.test/2.png'},
      ],
    },
    {
      'type': 'spoiler',
      'mask': true,
      'children': [
        {'type': 'text', 'text': 'Caption'},
        {'type': 'image', 'url': 'https://example.test/1.png'},
      ],
    },
    {
      'type': 'spoiler',
      'mask': true,
      'children': [
        {'type': 'image', 'url': 'https://example.test/1.png'},
        {'type': 'text', 'text': 'Caption'},
      ],
    },
    {
      'type': 'spoiler',
      'mask': true,
      'children': [
        {'type': 'text', 'text': ' ', 'link': 'https://example.test/linked'},
        {'type': 'image', 'url': 'https://example.test/1.png'},
      ],
    },
    {
      'type': 'spoiler',
      'mask': true,
      'children': [
        {'type': 'image', 'url': 'https://example.test/1.png'},
        {'type': 'break'},
      ],
    },
    {
      'type': 'spoiler',
      'mask': true,
      'children': [
        {'type': 'image', 'url': 'https://example.test/1.png'},
        {
          'type': 'spoiler',
          'children': [
            {'type': 'text', 'text': 'Inner'},
          ],
        },
      ],
    },
    {
      'type': 'spoiler',
      'mask': true,
      'inline': true,
      'children': [
        {'type': 'text', 'text': 'Both flags text'},
      ],
    },
    {
      'type': 'spoiler',
      'inline': true,
      'mask': true,
      'children': [
        {'type': 'image', 'url': 'https://example.test/1.png'},
      ],
    },
  ].indexed) {
    test('ineligible mask falls back silently; case=$index', () {
      final body = CommentBody.fromSource([raw]);
      final block = body.blocks.single as CommentSpoilerBlock;
      expect(block.mask, isTrue);
      expect(block.maskedImage, isNull);
      expect(block.inlineText, isNull);
    });
  }

  test('structured blocks preserve order and detach nested source data', () {
    final hidden = <Object?>[
      {'type': 'text', 'text': 'Hidden'},
    ];
    final raw = <Object?>[
      {
        'type': 'text',
        'text': '<b>Before</b>',
        'link': 'https://example.test/book',
      },
      {
        'type': 'image',
        'url': 'https://example.test/image.png',
        'alt': 'Illustration',
      },
      {'type': 'text', 'text': 'After'},
      {'type': 'break'},
      {'type': 'spoiler', 'children': hidden},
    ];
    final body = CommentBody.fromSource(raw);
    (raw.first as Map)['text'] = 'Changed';
    (hidden.first as Map)['text'] = 'Changed secret';
    hidden.clear();
    raw.clear();
    expect(body.isStructured, isTrue);
    expect(body.legacyText, isNull);
    expect(body.blocks.map((block) => block.runtimeType), [
      CommentTextBlock,
      CommentImageBlock,
      CommentTextBlock,
      CommentBreakBlock,
      CommentSpoilerBlock,
    ]);
    expect((body.blocks.first as CommentTextBlock).text, '<b>Before</b>');
    expect((body.blocks[1] as CommentImageBlock).alt, 'Illustration');
    final spoiler = body.blocks.last as CommentSpoilerBlock;
    expect((spoiler.children.single as CommentTextBlock).text, 'Hidden');
    expect(body.text, contains('Hidden'));
    expect(body.text, isNot(contains('https://example.test/image.png')));
    expect(() => body.blocks.clear(), throwsUnsupportedError);
    expect(() => spoiler.children.clear(), throwsUnsupportedError);
  });

  test(
    'the same source list may be referenced twice without being a cycle',
    () {
      final children = [
        {'type': 'text', 'text': 'Shared'},
      ];
      final body = CommentBody.fromSource([
        {'type': 'spoiler', 'children': children},
        {'type': 'spoiler', 'children': children},
      ]);
      expect(body.text.split('Shared'), hasLength(3));
      final first = body.blocks.first as CommentSpoilerBlock;
      final last = body.blocks.last as CommentSpoilerBlock;
      expect(identical(first.children, last.children), isFalse);
    },
  );

  for (final url in [
    'https://example.test/image.png',
    'http://localhost:8080/a',
    'https://[::1]/image%20one.png?name=%E6%BC%AB%E7%94%BB',
  ]) {
    test('structured URLs accept absolute HTTP(S): $url', () {
      final body = CommentBody.fromSource([
        {'type': 'image', 'url': url, 'link': url},
        {'type': 'text', 'text': 'Link', 'link': url},
      ]);
      expect((body.blocks.first as CommentImageBlock).url, url);
    });
  }

  for (final (index, url) in [
    'javascript:alert(1)',
    'data:image/png;base64,a',
    'file:///tmp/image',
    'ftp://example.test/image',
    '//example.test/image',
    '/image.png',
    '',
    'https://example.test/a b',
    'https://example.test/\nimage',
    'https://user:password@example.test/image',
    'https://',
    'https://example.test/${'a' * 8192}',
  ].indexed) {
    test(
      'structured URLs reject unsupported or malformed URLs; case=$index',
      () {
        for (final block in [
          {'type': 'image', 'url': url},
          {'type': 'text', 'text': 'Link', 'link': url},
        ]) {
          expect(() => CommentBody.fromSource([block]), throwsFormatException);
        }
      },
    );
  }

  for (final (index, value) in <Object?>[
    null,
    1,
    {'type': 'text', 'text': 'Not a list'},
    [1],
    [
      {'type': 'unknown', 'text': 'Unknown'},
    ],
    [
      {'type': 'text'},
    ],
    [
      {'type': 'text', 'text': 1},
    ],
    [
      {'type': 'image', 'url': 1},
    ],
    [
      {'type': 'image', 'url': 'https://example.test/a', 'alt': false},
    ],
    [
      {'type': 'spoiler', 'children': 'Text'},
    ],
  ].indexed) {
    test('malformed structured content is rejected; case=$index', () {
      expect(() => CommentBody.fromSource(value), throwsFormatException);
    });
  }

  test('structured block, image and text budgets include nested spoilers', () {
    expect(
      CommentBody.fromSource(
        List.generate(1000, (_) => {'type': 'break'}),
      ).blocks,
      hasLength(1000),
    );
    expect(
      () =>
          CommentBody.fromSource(List.generate(1001, (_) => {'type': 'break'})),
      throwsFormatException,
    );
    List<Map<String, String>> images(int count) => List.generate(
      count,
      (_) => {'type': 'image', 'url': 'https://example.test/a.png'},
    );
    expect(CommentBody.fromSource(images(64)).blocks, hasLength(64));
    expect(
      () => CommentBody.fromSource([
        {'type': 'spoiler', 'children': images(65)},
      ]),
      throwsFormatException,
    );
    final text = 'a' * (256 * 1024);
    expect(
      CommentBody.fromSource([
        {'type': 'text', 'text': text},
      ]).text,
      text,
    );
    expect(
      () => CommentBody.fromSource([
        {'type': 'text', 'text': text},
        {
          'type': 'spoiler',
          'children': [
            {'type': 'text', 'text': 'b'},
          ],
        },
      ]),
      throwsFormatException,
    );
  });

  test('spoilers have a finite nesting depth and reject cycles', () {
    List<Object?> nested(int depth) {
      var children = <Object?>[
        {'type': 'text', 'text': 'Deep'},
      ];
      for (var i = 0; i < depth; i++) {
        children = [
          {'type': 'spoiler', 'children': children},
        ];
      }
      return children;
    }

    expect(CommentBody.fromSource(nested(8)).text, contains('Deep'));
    expect(() => CommentBody.fromSource(nested(9)), throwsFormatException);
    final cycle = <Object?>[];
    cycle.add({'type': 'spoiler', 'children': cycle});
    expect(() => CommentBody.fromSource(cycle), throwsFormatException);
  });
}

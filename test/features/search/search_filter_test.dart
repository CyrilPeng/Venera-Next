import 'package:flutter_test/flutter_test.dart';
import 'package:venera_next/features/comic_source/source_search_parser.dart';
import 'package:venera_next/features/search/search.dart';

void main() {
  test(
    'tag fields must be explicit and unique without shifting legacy arguments',
    () {
      final parsed = SourceSearchParser.parseOptions([
        {
          'label': 'Genre',
          'options': ['all-All', 'x-Other-genre'],
        },
        {'label': 'No field', 'type': 'tag-input', 'default': 'not submitted'},
        {
          'label': 'Tags',
          'type': 'tag-input',
          'field': 'tags',
          'default': '  a:日 文  ',
        },
        {'label': 'Duplicate', 'type': 'tag-input', 'field': ' tags '},
        {
          'label': 'Other tags',
          'type': 'tag-input',
          'field': 'other',
          'options': ['x-No preset'],
        },
        {
          'label': 'Lang',
          'type': 'multi-select',
          'options': ['en-English'],
          'default': ['en'],
        },
      ]);
      expect(parsed.map((o) => o.defaultValue), [
        'all',
        '',
        '  a:日 文  ',
        '',
        '',
        '["en"]',
      ]);
      expect(parsed.where((o) => o.isTagInput).map((o) => o.field), [
        'tags',
        'other',
      ]);
      expect(parsed.first.options['x'], 'Other-genre');
    },
  );
  group('applySearchLanguageFilter', () {
    test('keeps query unchanged when setting is none', () {
      expect(
        applySearchLanguageFilter('tag', sourceKey: 'nhentai', setting: 'none'),
        'tag',
      );
    });

    test('adds language filter for supported sources', () {
      expect(
        applySearchLanguageFilter(
          'tag',
          sourceKey: 'nhentai',
          setting: 'chinese',
        ),
        'tag language:chinese',
      );
    });

    test('does not add language filter for unsupported sources', () {
      expect(
        applySearchLanguageFilter(
          'tag',
          sourceKey: 'example',
          setting: 'chinese',
        ),
        'tag',
      );
    });

    test('does not duplicate existing language filter', () {
      expect(
        applySearchLanguageFilter(
          'tag language:english',
          sourceKey: 'ehentai',
          setting: 'chinese',
        ),
        'tag language:english',
      );
    });
  });
}

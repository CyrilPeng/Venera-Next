import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:venera_next/features/comic_source/models.dart';

void main() {
  test(
    'ordered chapter arrays preserve IDs and titles without numeric sorting',
    () {
      final raw = [
        {'id': '20', 'title': 'Last alphabetically'},
        {'id': '3', 'title': 'Chapter 10'},
        {'id': '1', 'title': 'First alphabetically'},
      ];
      final chapters = ComicChapters.fromJson(raw);
      raw.first['title'] = 'Changed';
      raw.clear();
      expect(chapters.ids, ['20', '3', '1']);
      expect(chapters.titles, [
        'Last alphabetically',
        'Chapter 10',
        'First alphabetically',
      ]);
      expect(chapters.positionAt(2).id, '3');
      expect(chapters.toJson(), isA<List>());
      final restored = ComicChapters.fromJson(jsonDecode(jsonEncode(chapters)));
      expect(restored.ids, chapters.ids);
      expect(restored.titles, chapters.titles);
    },
  );

  test(
    'ordered groups preserve empty groups and group-relative history positions',
    () {
      final chapters = ComicChapters.fromJson([
        {'title': 'empty', 'chapters': []},
        {
          'title': '20',
          'chapters': [
            {'id': '20', 'title': 'Twenty'},
          ],
        },
        {
          'title': '3',
          'chapters': [
            {'id': '3', 'title': 'Three'},
            {'id': '1', 'title': 'One'},
          ],
        },
      ]);
      expect(chapters.groups, ['empty', '20', '3']);
      expect(chapters.ids, ['20', '3', '1']);
      expect(chapters.positionAt(1).historyKey, '2-1');
      expect(chapters.positionAt(3).historyKey, '3-2');
      final restored = ComicChapters.fromJson(jsonDecode(jsonEncode(chapters)));
      expect(restored.groups, chapters.groups);
      expect(restored.ids, chapters.ids);
      expect(restored.positionAt(3).historyKey, '3-2');
    },
  );

  test(
    'legacy chapter maps retain their serialization and source ordering',
    () {
      final flat = ComicChapters.fromJson({'20': 'Twenty', '3': 'Three'});
      final grouped = ComicChapters.fromJson({
        '20': {'3': 'Three'},
        '3': {'1': 'One'},
      });
      expect(flat.ids, ['20', '3']);
      expect(flat.toJson(), {'20': 'Twenty', '3': 'Three'});
      expect(grouped.groups, ['20', '3']);
      expect(grouped.toJson(), {
        '20': {'3': 'Three'},
        '3': {'1': 'One'},
      });
      expect(ComicChapters.fromJson([]).length, 0);
      expect(ComicChapters.fromJsonOrNull(null), isNull);
    },
  );

  for (final (index, value) in [
    [1],
    [
      {'id': 1, 'title': 'One'},
    ],
    [
      {'id': '', 'title': 'Empty'},
    ],
    [
      {'id': 'one', 'title': 1},
    ],
    [
      {'id': 'one', 'title': 'One'},
      {'id': 'one', 'title': 'Again'},
    ],
    [
      {
        'title': 'group',
        'chapters': [
          {'id': 'one', 'title': 'One'},
        ],
      },
      {'id': 'two', 'title': 'Two'},
    ],
    [
      {'title': 'group', 'chapters': []},
      {'title': 'group', 'chapters': []},
    ],
    [
      {'title': '', 'chapters': []},
    ],
    [
      {'title': 'group', 'chapters': {}},
    ],
  ].indexed) {
    test(
      'malformed or ambiguous ordered chapter arrays fail explicitly; case=$index',
      () {
        expect(() => ComicChapters.fromJson(value), throwsFormatException);
      },
    );
  }

  test('ordered chapter snapshots cannot be mutated through map accessors', () {
    final flat = ComicChapters.fromJson([
      {'id': 'one', 'title': 'One'},
    ]);
    final grouped = ComicChapters.fromJson([
      {
        'title': 'group',
        'chapters': [
          {'id': 'one', 'title': 'One'},
        ],
      },
    ]);
    expect(() => flat.allChapters['two'] = 'Two', throwsUnsupportedError);
    expect(
      () => grouped.getGroup('group')['two'] = 'Two',
      throwsUnsupportedError,
    );
  });
}

import 'package:flutter_test/flutter_test.dart';
import 'package:venera_next/features/comic_details/actions.dart';
import 'package:venera_next/features/comic_details/last_reading.dart';
import 'package:venera_next/features/comic_source/comic_source_api.dart';
import 'package:venera_next/features/history/history_api.dart';

void main() {
  const grouped = ComicChapters.grouped({
    'Serial': {'one': 'First', 'two': 'Second'},
    'Empty': {},
    'Volumes': {'one': 'Volume one'},
  });

  test('details show group totals for both kinds of saved coordinates', () {
    for (final item in [
      _history(chapter: 1, page: 4, group: 3),
      _history(chapter: 3, page: 4),
    ]) {
      final target = (chapter: item.ep, page: item.page, group: item.group);
      expect(
        comicLastReadingText(item, grouped),
        'Last Reading: Volumes - Chapter 1/1 - Volume one - P4',
      );
      expect((_Actions(item)..continueRead()).target, target);
    }
    expect(
      comicLastReadingText(_history(chapter: 2, page: 9, group: 1), grouped),
      'Last Reading: Serial - Chapter 2/2 - Second - P9',
    );
  });

  test('reordered groups match the reader target, not stale saved names', () {
    final item = _history(chapter: 1, page: 7, group: 1)
      ..groupTitle = 'Volumes'
      ..chapterTitle = 'Volume one';
    final target = (_Actions(item)..continueRead()).target!;
    final index = grouped.chapterIndex(target.chapter!, group: target.group);
    expect(grouped.titles.elementAt(index - 1), 'First');
    expect(
      comicLastReadingText(item, grouped),
      'Last Reading: Serial - Chapter 1/2 - First - P7',
    );
    expect(item.group, 1);
    expect(item.groupTitle, 'Volumes');
  });

  test('absent and shortened groups never borrow a different chapter', () {
    for (final group in [0, 2, 7]) {
      final item = _history(chapter: 1, page: 0, group: group)
        ..groupTitle = 'Volumes'
        ..chapterTitle = 'Volume one';
      expect(comicLastReadingText(item, grouped), 'Last Reading: P1');
    }
    final item = _history(chapter: 3, page: 6, group: 1)
      ..chapterTitle = 'Third';
    expect(comicLastReadingText(item, grouped), 'Last Reading: P6');
  });

  test('flat and chapterless comics keep their original format', () {
    final item = _history(chapter: 2, page: 7, group: 1);
    const flat = ComicChapters({'one': 'First', 'two': 'Second'});
    expect(
      comicLastReadingText(item, flat),
      'Last Reading: Chapter 2/2 - Second - P7',
    );
    expect(comicLastReadingText(item, null), 'Last Reading: P7');
    expect(
      comicLastReadingText(item, const ComicChapters.grouped({})),
      'Last Reading: P7',
    );
  });

  test('continue reading without history uses the first chapter and page', () {
    final actions = _Actions(null)..continueRead();
    expect(actions.target, (chapter: 1, page: 1, group: null));
  });

  for (final page in [2, 1001]) {
    test('continue reading preserves an absent group at page $page', () {
      final history = _history(chapter: 1, page: page);
      final actions = _Actions(history)..continueRead();
      expect(actions.target, (chapter: 1, page: page, group: null));
      expect(history.group, isNull);
      expect(history.page, page);
    });
  }

  test('continue reading preserves legacy flattened chapter coordinates', () {
    final actions = _Actions(_history(chapter: 21, page: 162))..continueRead();
    expect(actions.target, (chapter: 21, page: 162, group: null));
  });

  test('continue reading preserves group-relative chapter coordinates', () {
    final actions = _Actions(_history(chapter: 2, page: 3, group: 4))
      ..continueRead();
    expect(actions.target, (chapter: 2, page: 3, group: 4));
  });
}

History _history({required int chapter, required int page, int? group}) =>
    History.fromMap({
      'id': 'book',
      'type': 0,
      'time': 1000,
      'title': 'Book',
      'subtitle': '',
      'cover': '',
      'ep': chapter,
      'page': page,
      'chapter_group': group,
    });

class _Actions extends Fake with ComicPageActions {
  _Actions(this.history);

  @override
  final History? history;

  ({int? chapter, int? page, int? group})? target;

  @override
  void read([int? ep, int? page, int? group]) {
    target = (chapter: ep, page: page, group: group);
  }
}

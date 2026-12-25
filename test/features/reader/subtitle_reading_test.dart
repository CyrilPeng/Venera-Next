import 'dart:async';
import 'dart:ui' show SemanticsAction, SemanticsActionEvent;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera_next/features/reader/subtitles/binding.dart';
import 'package:venera_next/features/reader/subtitles/document.dart';
import 'package:venera_next/features/reader/subtitles/overlay.dart';
import 'package:venera_next/features/reader/subtitles/reading.dart';
import 'package:venera_next/foundation/app_profile.dart';

const _region = (left: 50, top: 642, right: 150, bottom: 706);
const _page = SubtitlePage(
  'dawn',
  'dawn.png',
  null,
  'ja',
  [
    SubtitleArea('sunrise', 'ja', '入口の日出', _region),
    SubtitleArea('sunrise', 'zh', '入口日出', _region),
    SubtitleArea('sunrise', 'en', 'Sunrise', _region),
  ],
  192,
  768,
);
const _file = (path: 'dawn.png', digest: 'sample', number: 3);
const _layer = PageSubtitleLayer(
  chapter: 'one',
  imageKey: 'file://dawn.png',
  original: Size(192, 768),
  decoded: Size(192, 768),
  crop: Rect.fromLTWH(0, 0, 192, 768),
  fit: BoxFit.contain,
  alignment: Alignment.center,
  split: false,
  invert: false,
  scale: 1,
);
ChapterSubtitleIndex _index() => ChapterSubtitleIndex('one', [
  const SubtitleBinding(_page, [_file], _file),
]);

void _expectDialogue(WidgetTester tester, String expected) {
  if (AppProfile.current.isTv) {
    expect(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text(expected),
      ),
      findsOneWidget,
    );
  } else {
    expect(
      tester.widget<SelectableText>(find.byType(SelectableText)).data,
      expected,
    );
  }
}

void main() {
  test(
    'failed chapter loads wait for a retry and share the next scan',
    () async {
      final retry = Completer<ChapterSubtitleIndex>();
      final attempts = <String, int>{};
      final display = SubtitleDisplay((chapter) {
        attempts[chapter] = (attempts[chapter] ?? 0) + 1;
        if (attempts[chapter] == 1) throw const FormatException('Unavailable');
        return retry.future;
      });
      addTearDown(display.dispose);

      await display.ensure('one');
      await display.ensure('one');
      await display.ensure('two');
      expect(attempts, {'one': 1, 'two': 1});
      expect(display.failed('one'), isTrue);
      final first = display.ensure('one', retryFailed: true);
      final second = display.ensure('one', retryFailed: true);
      retry.complete(_index());
      await Future.wait([first, second]);
      await display.ensure('one', retryFailed: true);
      expect(attempts, {'one': 2, 'two': 1});
      expect(display.failed('one'), isFalse);
      expect(display.failed('two'), isTrue);
      expect(display.hasDialogues('one', 'file://dawn.png'), isTrue);
      expect(display.hasDialogues('one', 'file://other.png'), isFalse);
      expect(display.hasDialogues('one', 'https://dawn.png'), isFalse);
      display.refresh();
      expect(display.failed('two'), isFalse);
    },
  );

  testWidgets('adjacent markers only capture their bubble and visible icon', (
    tester,
  ) async {
    const page = SubtitlePage(
      'neighbours',
      'dawn.png',
      null,
      'en',
      [
        SubtitleArea('upper', 'en', 'Upper', (
          left: 50,
          top: 100,
          right: 110,
          bottom: 118,
        )),
        SubtitleArea('lower', 'en', 'Lower', (
          left: 50,
          top: 118,
          right: 110,
          bottom: 136,
        )),
      ],
      192,
      768,
    );
    final index = ChapterSubtitleIndex('one', [
      const SubtitleBinding(page, [_file], _file),
    ]);
    final display = SubtitleDisplay((_) async => index);
    await display.ensure('one');
    var pageTaps = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => pageTaps++,
          child: SubtitleScope(notifier: display, child: _layer),
        ),
      ),
    );
    final upper = tester.getRect(find.byType(InkWell).first);
    final lower = tester.getRect(find.byType(InkWell).last);
    display.toggleMarkers();
    await tester.pump();
    await tester.tapAt(upper.topCenter - const Offset(0, 5));
    await tester.pumpAndSettle();
    expect(pageTaps, 1);
    expect(find.byType(AlertDialog), findsNothing);
    for (final (point, expected) in [
      (upper.center, 'Upper'),
      (lower.center, 'Lower'),
      (upper.topLeft - const Offset(5, 5), 'Upper'),
    ]) {
      await tester.tapAt(point);
      await tester.pumpAndSettle();
      _expectDialogue(tester, expected);
      Navigator.pop(tester.element(find.byType(AlertDialog)));
      await tester.pumpAndSettle();
    }
    expect(pageTaps, 1);
    await tester.pumpWidget(const SizedBox());
    display.dispose();
  });

  testWidgets('markers leave artwork visible and keep translation search', (
    tester,
  ) async {
    final index = _index();
    final display = SubtitleDisplay((_) async => index)..configure(true, 'zh');
    await display.ensure('one');
    await tester.pumpWidget(
      MaterialApp(
        home: SubtitleScope(notifier: display, child: _layer),
      ),
    );
    expect(find.text('入口日出'), findsOneWidget);
    final bubble = tester.getRect(find.byType(InkWell));
    display.toggleMarkers();
    display.highlight(index.search('日出', 'zh').single);
    await tester.pump();
    expect(find.text('入口日出'), findsNothing);
    final marker = find.byIcon(Icons.chat_bubble_outline);
    expect(marker, findsOneWidget);
    expect(find.bySemanticsLabel('入口日出'), findsOneWidget);
    expect((tester.getCenter(marker) - bubble.topLeft).distance, lessThan(1));
    expect(tester.getRect(find.byType(DecoratedBox).last), bubble);
    expect(
      find.descendant(
        of: find.byType(PageSubtitleLayer),
        matching: find.byWidgetPredicate(
          (widget) => widget is ColoredBox && widget.color == Colors.white,
        ),
      ),
      findsNothing,
    );
    await tester.tap(marker);
    await tester.pumpAndSettle();
    _expectDialogue(tester, '入口日出');
    Navigator.pop(tester.element(find.byType(AlertDialog)));
    await tester.pumpAndSettle();
    await tester.tapAt(bubble.center);
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    display.dispose();
  });

  testWidgets('tall bubbles wrap without shrinking to a single line', (
    tester,
  ) async {
    const content = '山の下の駅で待っていてね。';
    const page = SubtitlePage(
      'tall',
      'dawn.png',
      null,
      'ja',
      [
        SubtitleArea('entry', 'ja', content, (
          left: 50,
          top: 20,
          right: 94,
          bottom: 170,
        )),
      ],
      192,
      768,
    );
    final index = ChapterSubtitleIndex('one', [
      const SubtitleBinding(page, [_file], _file),
    ]);
    final display = SubtitleDisplay((_) async => index);
    await display.ensure('one');
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(2)),
          child: SubtitleScope(notifier: display, child: _layer),
        ),
      ),
    );
    final label = find.text(content);
    final fontSize = tester.widget<Text>(label).style!.fontSize!;
    final size = tester.getSize(label);
    expect(fontSize, greaterThanOrEqualTo(8));
    expect(size.height, greaterThan(2 * fontSize));
    expect(size.height, lessThanOrEqualTo(150 * 600 / 768));
    expect(size.width, lessThanOrEqualTo(44 * 600 / 768));
    expect(
      find.ancestor(of: label, matching: find.byType(FittedBox)),
      findsNothing,
    );
    await tester.pumpWidget(const SizedBox());
    display.dispose();
  });

  testWidgets(
    'oversize translations open as scrollable text without truncation',
    (tester) async {
      final content = '山の下で待っています。' * 80;
      final page = SubtitlePage(
        'tall',
        'dawn.png',
        null,
        'ja',
        [SubtitleArea('entry', 'ja', content, _region)],
        192,
        768,
      );
      final index = ChapterSubtitleIndex('one', [
        SubtitleBinding(page, [_file], _file),
      ]);
      final display = SubtitleDisplay((_) async => index);
      await display.ensure('one');
      await tester.pumpWidget(
        MaterialApp(
          home: SubtitleScope(notifier: display, child: _layer),
        ),
      );
      await tester.tap(find.byIcon(Icons.chat_bubble_outline));
      await tester.pumpAndSettle();
      expect(
        tester.widget<AlertDialog>(find.byType(AlertDialog)).scrollable,
        isTrue,
      );
      _expectDialogue(tester, content);
      await tester.pumpWidget(const SizedBox());
      display.dispose();
    },
  );

  testWidgets(
    'a narrow marker opens the entire selected translation in reading order',
    (tester) async {
      const sample = SubtitlePage(
        'split',
        'dawn.png',
        null,
        'ja',
        [
          SubtitleArea('foot', 'ja', '山の下', (
            left: 10,
            top: 10,
            right: 30,
            bottom: 34,
          )),
          SubtitleArea('foot', 'en', 'Mountain ', (
            left: 10,
            top: 10,
            right: 30,
            bottom: 22,
          )),
          SubtitleArea('foot', 'en', 'foot', (
            left: 10,
            top: 22,
            right: 30,
            bottom: 34,
          )),
          SubtitleArea('foot', 'en-x-poetic', 'Beneath', (
            left: 10,
            top: 10,
            right: 30,
            bottom: 34,
          )),
        ],
        192,
        768,
      );
      final index = ChapterSubtitleIndex('one', [
        const SubtitleBinding(sample, [_file], _file),
      ]);
      expect(
        index.dialoguesFor(_file.path, 'en').single.area.text,
        'Mountain foot',
      );
      expect(index.search('tain f', 'en').single.area.text, 'Mountain foot');
      final display = SubtitleDisplay((_) async => index)
        ..configure(true, 'en');
      await display.ensure('one');
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 192,
                height: 384,
                child: SubtitleScope(notifier: display, child: _layer),
              ),
            ),
          ),
        ),
      );
      final markers = find.byIcon(Icons.chat_bubble_outline);
      expect(markers, findsNWidgets(2));
      final label = find.bySemanticsLabel('Mountain foot');
      expect(label, findsOneWidget);
      final node = tester.getSemantics(label);
      expect(node.flagsCollection.isButton, isTrue);
      expect(node.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
      tester.binding.performSemanticsAction(
        SemanticsActionEvent(
          type: SemanticsAction.tap,
          viewId: tester.view.viewId,
          nodeId: node.id,
        ),
      );
      await tester.pumpAndSettle();
      _expectDialogue(tester, 'Mountain foot');
      Navigator.pop(tester.element(find.byType(AlertDialog)));
      await tester.pumpAndSettle();
      await tester.tap(markers.last);
      await tester.pumpAndSettle();
      _expectDialogue(tester, 'Mountain foot');
      await tester.pumpWidget(const SizedBox());
      display.dispose();
    },
  );
  test(
    'canonically equivalent Japanese and Latin queries share lookup text',
    () {
      expect(subtitleSearchText('カ\u3099'), subtitleSearchText('ガ'));
      expect(subtitleSearchText('E\u0301'), subtitleSearchText('é'));
    },
  );
  test(
    'bilingual matches share identity and language selection restricts results',
    () {
      final index = _index();
      expect(index.search('入口', 'zh').single.file.number, 3);
      expect(index.search('の日', 'en').single.area.dialogue, 'sunrise');
      expect(index.search('ＳＵＮ', 'en').single.area.language, 'en');
      expect(index.search('sun', 'zh'), isEmpty);
      expect(index.search('入口日出', 'de'), isEmpty);
      expect(index.search('の日', 'de').single.area.language, 'ja');
      expect(index.search(' ', 'en'), isEmpty);
      expect(
        ChapterSubtitleIndex('one', [
          const SubtitleBinding(_page, [], null),
        ]).search('日', null),
        isEmpty,
      );
    },
  );

  test(
    'split, crop and downsample project from original pixels to the painted rectangle',
    () {
      List<Rect> halves(bool invert) => projectSubtitleArea(
        area: (left: 136, top: 46, right: 248, bottom: 108),
        original: const Size(384, 192),
        decoded: const Size(192, 96),
        crop: const Rect.fromLTWH(0, 0, 192, 96),
        destination: const Rect.fromLTWH(0, 0, 192, 384),
        split: true,
        invert: invert,
      );
      expect(halves(false), [
        const Rect.fromLTRB(0, 46, 56, 108),
        const Rect.fromLTRB(136, 238, 192, 300),
      ]);
      expect(halves(true), [
        const Rect.fromLTRB(136, 46, 192, 108),
        const Rect.fromLTRB(0, 238, 56, 300),
      ]);
      expect(
        projectSubtitleArea(
          area: (left: 0, top: 0, right: 40, bottom: 40),
          original: const Size(200, 200),
          decoded: const Size(100, 100),
          crop: const Rect.fromLTRB(10, 10, 90, 90),
          destination: const Rect.fromLTWH(20, 30, 160, 160),
          split: false,
          invert: false,
        ),
        [const Rect.fromLTRB(20, 30, 40, 50)],
      );
    },
  );

  test('asymmetric crops keep the original seam and center each half', () {
    List<Rect> halves(bool invert) => projectSubtitleArea(
      area: (left: 160, top: 20, right: 240, bottom: 60),
      original: const Size(400, 200),
      decoded: const Size(200, 100),
      crop: const Rect.fromLTRB(40, 0, 180, 100),
      destination: const Rect.fromLTWH(10, 20, 160, 400),
      split: true,
      invert: invert,
    );
    expect(halves(false), [
      const Rect.fromLTRB(10, 40, 50, 80),
      const Rect.fromLTRB(110, 240, 150, 280),
    ]);
    expect(halves(true), [
      const Rect.fromLTRB(110, 40, 150, 80),
      const Rect.fromLTRB(10, 240, 50, 280),
    ]);
  });

  testWidgets(
    'search scrolls the lower bubble into view and original mode removes text',
    (tester) async {
      final index = _index();
      final display = SubtitleDisplay((_) async => index);
      await display.ensure('one');
      final scroll = ScrollController();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 192,
                height: 200,
                child: SubtitleScope(
                  notifier: display,
                  child: SingleChildScrollView(
                    controller: scroll,
                    child: const SizedBox(
                      width: 192,
                      height: 768,
                      child: _layer,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      final query = index.search('日出', 'zh').single;
      expect(scroll.offset, 0);
      display.highlight(query);
      await tester.pump();
      await tester.pump();
      expect(scroll.offset, greaterThan(500));
      final viewport = tester.getRect(find.byType(SingleChildScrollView));
      expect(viewport.contains(tester.getCenter(find.text('入口日出'))), isTrue);
      await tester.pump(const Duration(seconds: 4));
      display.configure(false, null);
      await tester.pump();
      expect(find.text('入口日出'), findsNothing);
      await tester.pumpWidget(const SizedBox());
      display.dispose();
      scroll.dispose();
    },
  );

  testWidgets('only the focused untranslated dialogue shows its source', (
    tester,
  ) async {
    final page = SubtitlePage(
      'dawn',
      _page.image,
      null,
      'ja',
      [..._page.areas, const SubtitleArea('pass', 'ja', '峠', _region)],
      192,
      768,
    );
    final index = ChapterSubtitleIndex('one', [
      SubtitleBinding(page, [_file], _file),
    ]);
    final display = SubtitleDisplay((_) async => index)..configure(true, 'en');
    await display.ensure('one');
    await tester.pumpWidget(
      MaterialApp(
        home: SubtitleScope(notifier: display, child: _layer),
      ),
    );
    expect(find.text('Sunrise'), findsOneWidget);
    expect(find.text('峠'), findsNothing);
    final hit = index.search('峠', 'en').single;
    display.highlight(hit);
    await tester.pump();
    expect(find.text('峠'), findsOneWidget);
    expect(find.text('Sunrise'), findsOneWidget);
    display.highlight(SubtitleHit('other', _file, page, hit.area));
    await tester.pump();
    expect(find.text('峠'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    display.dispose();
  });

  test(
    'discarding a revision invalidates a pending index and navigation',
    () async {
      final pending = Completer<ChapterSubtitleIndex>();
      final display = SubtitleDisplay((_) => pending.future);
      final request = display.ensure('one');
      final token = display.startNavigation();
      display.refresh();
      pending.complete(_index());
      await request;
      expect(display.indexes, isEmpty);
      expect(display.acceptsNavigation(token), isFalse);
      display.dispose();
    },
  );
}

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:venera_next/features/local_comics/local_repository.dart';
import 'package:venera_next/features/comic_source/models.dart';
import 'package:venera_next/features/local_comics/local.dart';
import 'package:venera_next/features/reader/comic_image.dart';
import 'package:venera_next/features/reader/subtitles/document.dart';
import 'package:venera_next/features/reader/subtitles/overlay.dart';
import 'package:venera_next/features/reader/subtitles/store.dart';
import 'package:venera_next/foundation/appdata.dart';
import 'package:venera_next/foundation/comic_type.dart';
import 'package:xml/xml.dart';

import 'support/reader_integration_fixture.dart';

final _acbf = File(
  'spec/comic-subtitles/fixtures/three-pages.acbf',
).readAsStringSync();

void _saveChapter(
  ReaderIntegrationFixture fixture,
  String chapter,
  String source,
) {
  final resources = XmlDocument.parse(
    source,
  ).findAllElements('binary', namespace: subtitleNamespace);
  final folder = Directory('${fixture.directory.path}/comics/book/$chapter')
    ..createSync();
  for (final (index, binary) in resources.indexed) {
    File(
      '${folder.path}/${index + 1}.png',
    ).writeAsBytesSync(base64Decode(binary.innerText));
  }
  SubtitleStore('${fixture.directory.path}/local.db').replace(
    LocalManager().subtitleOwner('book')!.key,
    chapter,
    null,
    SubtitleRevision(utf8.encode(source), null, {}, null),
  );
}

Future<void> _press(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyEvent(key);
  await tester.pumpAndSettle();
}

Future<void> _openWithRemote(
  WidgetTester tester,
  ReaderIntegrationFixture fixture,
) async {
  final reader = fixture.readerKey.currentState!;
  if (!reader.scaffoldKey.currentState!.isOpen) {
    await _press(tester, LogicalKeyboardKey.select);
  }
  expect(reader.scaffoldKey.currentState!.isOpen, isTrue);
  await _press(tester, LogicalKeyboardKey.arrowUp);
  bool onSubtitles() =>
      FocusManager.instance.primaryFocus?.context
          ?.findAncestorWidgetOfExactType<IconButton>()
          ?.tooltip ==
      'Chapter subtitles';
  for (var step = 0; step < 8 && !onSubtitles(); step++) {
    await _press(tester, LogicalKeyboardKey.arrowRight);
  }
  expect(onSubtitles(), isTrue);
  await _press(tester, LogicalKeyboardKey.select);
  expect(find.widgetWithText(AlertDialog, 'Chapter subtitles'), findsOneWidget);
}

void main() {
  setUpReaderIntegration();
  testWidgets(
    'an upgraded installation can review and save its legacy chapter under its current registration',
    (tester) async {
      final fixture = await ReaderIntegrationFixture.create(tester);
      try {
        final data = File(
          'spec/comic-subtitles/fixtures/three-pages.acbf',
        ).readAsBytesSync();
        final nodes = XmlDocument.parse(
          utf8.decode(data),
        ).findAllElements('binary', namespace: subtitleNamespace);
        for (final (index, node) in nodes.indexed) {
          File(
            '${fixture.directory.path}/comics/book/one/${index + 1}.png',
          ).writeAsBytesSync(base64Decode(node.innerText));
        }
        final path = '${fixture.directory.path}/local.db';
        final db = sqlite3.open(path);
        try {
          db.execute('DROP TABLE subtitle_owners');
          LocalRepository(db).initialize();
        } finally {
          db.dispose();
        }
        final old = sqlite3.open(
          '${fixture.directory.path}/comic-subtitles.db',
        );
        try {
          old.execute(
            'CREATE TABLE subtitle_chapters(book TEXT, chapter TEXT, token TEXT, acbf BLOB, manifest BLOB, choices TEXT)',
          );
          old.execute(
            "INSERT INTO subtitle_chapters VALUES ('book','one','previous',?,NULL,'{}')",
            [data],
          );
        } finally {
          old.dispose();
        }
        final owner = LocalManager().subtitleOwner('book')!;
        expect(owner.legacy, isTrue);
        expect(SubtitleStore(path).read(owner.key, 'one'), isNull);
        appdata.settings['externalSubtitles'] = true;
        await fixture.mount(tester, pushed: false);
        final reader = fixture.readerKey.currentState!;
        if (!reader.scaffoldKey.currentState!.isOpen) {
          reader.scaffoldKey.currentState!.openOrClose();
        }
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Chapter subtitles'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Manage subtitles'));
        await pumpReaderUntil(
          tester,
          () => find.text('Review previous subtitles').evaluate().isNotEmpty,
        );
        await tester.tap(find.text('Review previous subtitles'));
        await pumpReaderUntil(
          tester,
          () => find.byIcon(Icons.check).evaluate().length == 3,
        );
        await tester.tap(find.text('Save'));
        await pumpReaderUntil(
          tester,
          () => SubtitleStore(path).read(owner.key, 'one') != null,
        );
        expect(
          SubtitleStore(path).read(owner.key, 'one')!.fingerprints,
          hasLength(3),
        );
      } finally {
        await fixture.dispose(tester);
      }
    },
  );
  testWidgets(
    'TV directional controls open and dismiss chapter subtitles from the reader',
    (tester) async {
      final fixture = await ReaderIntegrationFixture.create(tester);
      try {
        appdata.settings['externalSubtitles'] = true;
        await fixture.mount(tester, pushed: false, tvNavigation: true);
        await _openWithRemote(tester, fixture);
        expect(find.text('Page dialogue'), findsNothing);
        await _press(tester, LogicalKeyboardKey.escape);
        expect(find.byType(AlertDialog), findsNothing);
        expect(fixture.readerKey.currentState!.page, 1);
      } finally {
        await fixture.dispose(tester);
      }
    },
  );
  testWidgets(
    'TV remote scrolls the current spread in marker mode and returns to the same page',
    (tester) async {
      final fixture = await ReaderIntegrationFixture.create(tester);
      try {
        final longText = '入口处有一条山路。' * 80;
        _saveChapter(fixture, 'one', _acbf.replaceFirst('入口处', longText));
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(960, 540);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        appdata.settings['externalSubtitles'] = true;
        appdata.settings['readerScreenPicNumberForLandscape'] = 2;
        appdata.settings['showSingleImageOnFirstPage'] = true;
        await fixture.mount(
          tester,
          pushed: false,
          tvNavigation: true,
          initialPage: 2,
          textScale: 1.1,
        );
        final reader = fixture.readerKey.currentState!;
        expect(reader.page, 2);
        final display = tester
            .widget<SubtitleScope>(find.byType(SubtitleScope))
            .notifier!;
        await pumpReaderUntil(tester, () => display.indexes.containsKey('one'));
        await _openWithRemote(tester, fixture);
        expect(find.text('Page dialogue'), findsOneWidget);
        await _press(tester, LogicalKeyboardKey.arrowDown);
        await _press(tester, LogicalKeyboardKey.arrowRight);
        await _press(tester, LogicalKeyboardKey.select);
        expect(display.markersOnly, isTrue);
        await _press(tester, LogicalKeyboardKey.arrowUp);
        await _press(tester, LogicalKeyboardKey.select);
        final dialogue = find.text('$longText\n\n山口\n\n日出');
        expect(dialogue, findsOneWidget);
        final scroll = Scrollable.of(tester.element(dialogue)).position;
        expect(scroll.pixels, 0);
        await _press(tester, LogicalKeyboardKey.arrowDown);
        expect(scroll.pixels, greaterThan(0));
        await _press(tester, LogicalKeyboardKey.arrowUp);
        expect(scroll.pixels, 0);
        await _press(tester, LogicalKeyboardKey.escape);
        expect(dialogue, findsNothing);
        expect(find.text('Page dialogue'), findsOneWidget);
        await _press(tester, LogicalKeyboardKey.arrowDown);
        await _press(tester, LogicalKeyboardKey.arrowDown);
        await _press(tester, LogicalKeyboardKey.select);
        await _press(tester, LogicalKeyboardKey.arrowDown);
        await _press(tester, LogicalKeyboardKey.select);
        expect(display.language, 'ja');
        await _press(tester, LogicalKeyboardKey.arrowUp);
        await _press(tester, LogicalKeyboardKey.arrowUp);
        await _press(tester, LogicalKeyboardKey.select);
        expect(find.text('入口\n\n山口\n\n日出'), findsOneWidget);
        await _press(tester, LogicalKeyboardKey.escape);
        await _press(tester, LogicalKeyboardKey.escape);
        expect(find.byType(AlertDialog), findsNothing);
        await _press(tester, LogicalKeyboardKey.escape);
        expect(reader.scaffoldKey.currentState!.isOpen, isFalse);
        expect(reader.page, 2);
        expect(display.focus, isNull);
      } finally {
        await fixture.dispose(tester);
      }
    },
  );
  testWidgets(
    'search from an unsubtitled chapter waits for the target chapter and highlights its dialogue',
    (tester) async {
      final fixture = await ReaderIntegrationFixture.create(tester);
      try {
        const chapters = ComicChapters({'one': 'One', 'two': 'Two'});
        await LocalManager().add(
          LocalComic(
            id: 'book',
            title: 'Book',
            subtitle: '',
            tags: const [],
            directory: 'book',
            chapters: chapters,
            cover: '',
            comicType: ComicType.local,
            downloadedChapters: chapters.ids.toList(),
            createdAt: DateTime(2026),
          ),
          'book',
        );
        _saveChapter(fixture, 'two', _acbf);
        appdata.settings['externalSubtitles'] = true;
        await fixture.mount(tester, pushed: false, chapters: chapters);
        final reader = fixture.readerKey.currentState!;
        if (!reader.scaffoldKey.currentState!.isOpen) {
          reader.scaffoldKey.currentState!.openOrClose();
        }
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Chapter subtitles'));
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<SubtitleScope>(find.byType(SubtitleScope))
              .notifier!
              .indexes
              .containsKey('two'),
          isFalse,
        );
        await tester.enterText(find.byType(TextField), '入口');
        await pumpReaderUntil(
          tester,
          () => tester
              .widget<SubtitleScope>(find.byType(SubtitleScope))
              .notifier!
              .indexes
              .containsKey('two'),
        );
        await tester.pump();
        await tester.tap(find.textContaining('Two · Page 2'));
        await pumpReaderUntil(
          tester,
          () => reader.eid == 'two' && reader.page == 2,
        );
        expect(reader.page, 2);
        expect(
          tester
              .widget<SubtitleScope>(find.byType(SubtitleScope))
              .notifier!
              .focus
              ?.chapter,
          'two',
        );
      } finally {
        await fixture.dispose(tester);
      }
    },
  );
  testWidgets(
    'local gallery opens the saved ACBF, searches both languages and jumps to the original page',
    (tester) async {
      final fixture = await ReaderIntegrationFixture.create(tester);
      try {
        _saveChapter(fixture, 'one', _acbf);
        appdata.settings['externalSubtitles'] = true;
        await fixture.mount(tester, pushed: false);
        await pumpReaderUntil(
          tester,
          () => find.text('山脚下').evaluate().isNotEmpty,
        );
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        for (final size in [const Size(720, 560), const Size(1040, 680)]) {
          tester.view.physicalSize = size;
          await tester.pumpAndSettle();
          final subtitle = find.text('山脚下');
          final image = find.descendant(
            of: find.ancestor(of: subtitle, matching: find.byType(ComicImage)),
            matching: find.byType(RawImage),
          );
          final box = tester.renderObject<RenderBox>(image);
          final painted = tester
              .widget<RawImage>(image)
              .alignment
              .resolve(TextDirection.ltr)
              .inscribe(
                applyBoxFit(
                  BoxFit.contain,
                  const Size(192, 256),
                  box.size,
                ).destination,
                Offset.zero & box.size,
              );
          // Centre of the fixture's source rectangle [52, 32, 139, 119].
          final expected =
              painted.topLeft +
              Offset(painted.width * 95.5 / 192, painted.height * 75.5 / 256);
          final actual = box.globalToLocal(tester.getCenter(subtitle));
          expect((actual - expected).distance, lessThan(1));
        }
        final reader = fixture.readerKey.currentState!;
        if (!reader.scaffoldKey.currentState!.isOpen) {
          reader.scaffoldKey.currentState!.openOrClose();
        }
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Chapter subtitles'));
        await tester.pumpAndSettle();
        expect(find.text('Page dialogue'), findsNothing);
        final markers = find.byWidgetPredicate(
          (widget) =>
              widget is IconButton &&
              widget.tooltip == 'Show subtitle markers only',
        );
        await tester.tap(markers);
        await tester.pumpAndSettle();
        expect(tester.widget<IconButton>(markers).isSelected, isTrue);
        await tester.tap(markers);
        await tester.pumpAndSettle();
        expect(tester.widget<IconButton>(markers).isSelected, isFalse);
        await tester.enterText(find.byType(TextField), '入口');
        await tester.pump();
        final results = find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(ListTile),
        );
        final hit = results.evaluate().where(
          (item) => (item.widget as ListTile).subtitle is Text,
        );
        expect(hit, hasLength(1));
        await tester.tap(
          find.descendant(of: results, matching: find.textContaining('Page 2')),
        );
        await pumpReaderUntil(tester, () => reader.page == 2);
        expect(reader.page, 2);
        expect(tester.takeException(), isNull);
      } finally {
        await fixture.dispose(tester);
      }
    },
  );
}

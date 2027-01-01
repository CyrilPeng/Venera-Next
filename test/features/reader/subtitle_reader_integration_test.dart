import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:venera_next/features/local_comics/local_repository.dart';
import 'package:venera_next/features/comic_source/models.dart';
import 'package:venera_next/features/local_comics/local.dart';
import 'package:venera_next/features/local_comics/local_storage_guard.dart';
import 'package:venera_next/features/reader/comic_image.dart';
import 'package:venera_next/features/reader/subtitles/document.dart';
import 'package:venera_next/features/reader/subtitles/overlay.dart';
import 'package:venera_next/features/reader/subtitles/store.dart';
import 'package:venera_next/foundation/app_profile.dart';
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

const _chapters = ComicChapters({'one': 'One', 'two': 'Two'});

Future<void> _registerBothChapters() => LocalManager().add(
  LocalComic(
    id: 'book',
    title: 'Book',
    subtitle: '',
    tags: const [],
    directory: 'book',
    chapters: _chapters,
    cover: '',
    comicType: ComicType.local,
    downloadedChapters: _chapters.ids.toList(),
    createdAt: DateTime(2026),
  ),
  'book',
);

Future<SubtitleDisplay> _waitForSubtitles(WidgetTester tester) async {
  SubtitleDisplay? display() =>
      tester.widget<SubtitleScope>(find.byType(SubtitleScope)).notifier;
  await pumpReaderUntil(tester, () => display() != null);
  return display()!;
}

Future<void> _prepareSearch(
  WidgetTester tester,
  ReaderIntegrationFixture fixture,
) async {
  await _registerBothChapters();
  _saveChapter(fixture, 'one', _acbf);
  _saveChapter(fixture, 'two', _acbf.replaceFirst('入口处', '第二章'));
  appdata.settings['externalSubtitles'] = true;
  await fixture.mount(tester, pushed: false, chapters: _chapters);
  final display = await _waitForSubtitles(tester);
  await pumpReaderUntil(tester, () => display.indexes.containsKey('one'));
  final reader = fixture.readerKey.currentState!;
  if (!reader.scaffoldKey.currentState!.isOpen) {
    reader.scaffoldKey.currentState!.openOrClose();
  }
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
    'enabling and disabling subtitles during reading keeps the page and saved chapter',
    (tester) async {
      final fixture = await ReaderIntegrationFixture.create(tester);
      try {
        _saveChapter(fixture, 'one', _acbf);
        await fixture.mount(tester, pushed: false);
        final reader = fixture.readerKey.currentState!;
        if (!reader.scaffoldKey.currentState!.isOpen) {
          reader.scaffoldKey.currentState!.openOrClose();
        }
        await tester.pumpAndSettle();
        final scope = find.byType(SubtitleScope);
        final controls = find.byTooltip('Chapter subtitles');
        expect(tester.widget<SubtitleScope>(scope).notifier, isNull);
        expect(controls, findsNothing);
        expect(find.byType(PageSubtitleLayer), findsNothing);

        void toggle(bool enabled) {
          appdata.settings['externalSubtitles'] = enabled;
          reader.createSettingsRequest()!.apply(
            'externalSubtitles',
            applyShellEffect: (_) => fail('Unexpected shell-only effect'),
          );
        }

        final writer = sqlite3.open('${fixture.directory.path}/local.db');
        try {
          writer.execute('BEGIN EXCLUSIVE');
          toggle(true);
          await tester.pump();
          expect(tester.takeException(), isNull);
          toggle(false);
          await tester.pump();
          expect(controls, findsNothing);
        } finally {
          writer.dispose();
        }
        toggle(true);
        await pumpReaderUntil(
          tester,
          () => find.text('山脚下').evaluate().isNotEmpty,
        );
        expect(controls, findsOneWidget);
        reader.toPage(2, animated: false);
        await pumpReaderUntil(tester, () => reader.page == 2);
        toggle(false);
        await tester.pumpAndSettle();
        expect(tester.widget<SubtitleScope>(scope).notifier, isNull);
        expect(controls, findsNothing);
        expect(find.byType(PageSubtitleLayer), findsNothing);
        expect(reader.page, 2);
        reader.toPage(1, animated: false);
        await pumpReaderUntil(tester, () => reader.page == 1);
        toggle(true);
        await pumpReaderUntil(
          tester,
          () => find.text('山脚下').evaluate().isNotEmpty,
        );
        expect(tester.takeException(), isNull);
      } finally {
        await fixture.dispose(tester);
      }
    },
  );

  testWidgets(
    'the panel retries a damaged chapter without reopening the book',
    (tester) async {
      final fixture = await ReaderIntegrationFixture.create(tester);
      try {
        _saveChapter(fixture, 'one', _acbf);
        void setDocument(String text) {
          final database = sqlite3.open('${fixture.directory.path}/local.db');
          try {
            database.execute('UPDATE subtitle_chapters SET acbf=?', [
              utf8.encode(text),
            ]);
          } finally {
            database.dispose();
          }
        }

        setDocument('not an ACBF document');
        appdata.settings['externalSubtitles'] = true;
        await fixture.mount(tester, pushed: false);
        await _waitForSubtitles(tester);
        final reader = fixture.readerKey.currentState!;
        if (!reader.scaffoldKey.currentState!.isOpen) {
          reader.scaffoldKey.currentState!.openOrClose();
        }
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Chapter subtitles'));
        final retry = find.text('Retry loading subtitles');
        await pumpReaderUntil(tester, () => retry.evaluate().isNotEmpty);
        expect(find.textContaining('FormatException'), findsNothing);
        setDocument(_acbf);
        await tester.tap(retry);
        await pumpReaderUntil(
          tester,
          () => find.text('山脚下').evaluate().isNotEmpty,
        );
        expect(retry, findsNothing);
        expect(reader.page, 1);
        expect(tester.takeException(), isNull);
      } finally {
        await fixture.dispose(tester);
      }
    },
  );

  testWidgets(
    'the panel opens and cancels a cross-chapter search during a library write',
    (tester) async {
      final fixture = await ReaderIntegrationFixture.create(tester);
      try {
        await _prepareSearch(tester, fixture);
        final retry = find.text('Retry loading subtitles');
        final loading = find.byType(LinearProgressIndicator);
        final writer = sqlite3.open('${fixture.directory.path}/local.db');
        try {
          writer.execute('BEGIN EXCLUSIVE');
          await tester.tap(find.byTooltip('Chapter subtitles'));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(find.text('Manage subtitles'), findsOneWidget);
          await tester.enterText(find.byType(TextField), '入口');
          await tester.pump();
          expect(loading, findsOneWidget);
          expect(retry, findsNothing);
          await tester.enterText(find.byType(TextField), '');
          await tester.pumpAndSettle();
          expect(loading, findsNothing);
          expect(retry, findsNothing);
          await tester.tap(find.text('Manage subtitles'));
          await pumpReaderUntil(
            tester,
            () => find.text('Cancel').hitTestable().evaluate().isNotEmpty,
          );
          expect(loading, findsOneWidget);
          await tester.tap(find.text('Cancel'));
          await tester.pumpAndSettle();
          expect(find.text('Manage subtitles'), findsOneWidget);
        } finally {
          writer.execute('ROLLBACK');
          writer.dispose();
        }
        await tester.enterText(find.byType(TextField), '第二章');
        final result = find.textContaining('Two · Page 2');
        await pumpReaderUntil(tester, () => result.evaluate().isNotEmpty);
        expect(retry, findsNothing);
        await tester.tap(find.text('Close'));
        await tester.pumpAndSettle();
        expect(find.byType(AlertDialog), findsNothing);
        expect(tester.takeException(), isNull);
      } finally {
        await fixture.dispose(tester);
      }
    },
  );

  testWidgets(
    'a busy library skips the scan cache and lets the reader retry saving',
    (tester) async {
      final fixture = await ReaderIntegrationFixture.create(tester);
      final path = '${fixture.directory.path}/local.db';
      final writer = sqlite3.open(path);
      try {
        _saveChapter(fixture, 'one', _acbf);
        final owner = LocalManager().subtitleOwner('book')!.key;
        SubtitleRevision saved() => SubtitleStore(path).read(owner, 'one')!;
        final original = saved();
        expect(original.fingerprints, isEmpty);
        appdata.settings['externalSubtitles'] = false;
        await fixture.mount(tester, pushed: false);
        final reader = fixture.readerKey.currentState!;
        writer.execute('BEGIN IMMEDIATE');
        appdata.settings['externalSubtitles'] = true;
        reader.createSettingsRequest()!.apply(
          'externalSubtitles',
          applyShellEffect: (_) => fail('Unexpected shell-only effect'),
        );
        await pumpReaderUntil(
          tester,
          () => find.text('山脚下').evaluate().isNotEmpty,
        );
        expect(saved().fingerprints, isEmpty);
        if (!reader.scaffoldKey.currentState!.isOpen) {
          reader.scaffoldKey.currentState!.openOrClose();
        }
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Chapter subtitles'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Manage subtitles'));
        final save = find.widgetWithText(FilledButton, 'Save');
        await pumpReaderUntil(
          tester,
          () =>
              save.hitTestable().evaluate().isNotEmpty &&
              tester.widget<FilledButton>(save).onPressed != null,
        );
        await tester.pumpAndSettle();
        await tester.tap(save);
        await tester.pump();
        expect(find.byType(LinearProgressIndicator), findsOneWidget);
        expect(tester.widget<FilledButton>(save).onPressed, isNull);

        // SQLite's busy timeout uses real time, independent of fake frames.
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(seconds: 1)),
        );
        final busy = find.text('Local comic storage is busy. Try again later.');
        await pumpReaderUntil(tester, () => busy.evaluate().isNotEmpty);
        expect(saved().token, original.token);
        expect(tester.widget<FilledButton>(save).onPressed, isNotNull);
        writer.execute('ROLLBACK');
        await tester.pumpAndSettle();

        // Gate the retry at the library boundary, not against a second SQLite
        // timeout. The covering route must be active before the save completes.
        final gate = Completer<void>();
        final exclusive = LocalComicStorageGuard.instance.runExclusive(
          () => gate.future,
        );
        late final Future<void> overlay;
        try {
          await tester.tap(save);
          await tester.pump();
          expect(tester.widget<FilledButton>(save).onPressed, isNull);
          overlay = showDialog<void>(
            context: tester.element(save),
            builder: (_) => const AlertDialog(title: Text('Another dialog')),
          );
          await tester.pump();
        } finally {
          gate.complete();
          await exclusive;
        }
        await pumpReaderUntil(tester, () => save.evaluate().isEmpty);
        expect(find.text('Another dialog'), findsOneWidget);
        await tester.binding.handlePopRoute();
        await overlay;
        await pumpReaderUntil(
          tester,
          () => find.byType(LinearProgressIndicator).evaluate().isEmpty,
        );
        await tester.pumpAndSettle();
        expect(find.text('Manage subtitles'), findsOneWidget);
        expect(busy, findsNothing);
        final updated = saved();
        expect(updated.token, isNot(original.token));
        expect(updated.acbf, original.acbf);
        expect(updated.fingerprints, hasLength(3));
        expect(tester.takeException(), isNull);
      } finally {
        writer.dispose();
        await fixture.dispose(tester);
      }
    },
  );

  testWidgets(
    'retrying a failed subtitle list keeps the query and hides stale hits',
    (tester) async {
      final fixture = await ReaderIntegrationFixture.create(tester);
      try {
        await _prepareSearch(tester, fixture);
        await tester.tap(find.byTooltip('Chapter subtitles'));
        await tester.pumpAndSettle();
        final search = find.byType(TextField);
        final hit = find.textContaining('Two · Page 2');
        final retry = find.text('Retry loading subtitles');
        await tester.enterText(search, '第二章');
        await pumpReaderUntil(tester, () => hit.evaluate().isNotEmpty);
        await tester.enterText(search, '');
        await tester.pumpAndSettle();
        final db = sqlite3.open('${fixture.directory.path}/local.db');
        try {
          db.execute('ALTER TABLE subtitle_chapters RENAME TO unavailable');
          await tester.enterText(search, '第二章');
          await pumpReaderUntil(tester, () => retry.evaluate().isNotEmpty);
          expect(hit, findsNothing);
          expect(find.textContaining('SqliteException'), findsNothing);
          db.execute('ALTER TABLE unavailable RENAME TO subtitle_chapters');
        } finally {
          db.dispose();
        }
        await tester.tap(retry);
        await pumpReaderUntil(tester, () => hit.evaluate().isNotEmpty);
        expect(retry, findsNothing);
        expect(tester.takeException(), isNull);
      } finally {
        await fixture.dispose(tester);
      }
    },
  );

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
        await _waitForSubtitles(tester);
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
        await _waitForSubtitles(tester);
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
  for (final lowMemory in [false, if (AppProfile.current.isTv) true]) {
    testWidgets(
      'TV remote reads only the visible pages in marker mode (low memory: $lowMemory)',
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
          appdata.settings['tvLowMemoryMode'] = lowMemory;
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
          expect(reader.pageLayout.imagesPerPage, lowMemory ? 1 : 2);
          final display = await _waitForSubtitles(tester);
          await pumpReaderUntil(
            tester,
            () => display.indexes.containsKey('one'),
          );
          await _openWithRemote(tester, fixture);
          expect(find.text('Page dialogue'), findsOneWidget);
          await _press(tester, LogicalKeyboardKey.arrowDown);
          await _press(tester, LogicalKeyboardKey.arrowRight);
          await _press(tester, LogicalKeyboardKey.select);
          expect(display.markersOnly, isTrue);
          await _press(tester, LogicalKeyboardKey.arrowUp);
          await _press(tester, LogicalKeyboardKey.select);
          final dialogue = find.text(
            lowMemory ? longText : '$longText\n\n山口\n\n日出',
          );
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
          expect(
            find.descendant(
              of: find.byType(AlertDialog),
              matching: find.text(lowMemory ? '入口' : '入口\n\n山口\n\n日出'),
            ),
            findsOneWidget,
          );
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
  }
  testWidgets('a landscape phone can reach results above the keyboard', (
    tester,
  ) async {
    final fixture = await ReaderIntegrationFixture.create(tester);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(720, 360);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetViewInsets);
    try {
      _saveChapter(fixture, 'one', _acbf);
      appdata.settings['externalSubtitles'] = true;
      await fixture.mount(tester, pushed: false, withWindow: false);
      final reader = fixture.readerKey.currentState!;
      final display = await _waitForSubtitles(tester);
      await pumpReaderUntil(tester, () => display.indexes.containsKey('one'));
      if (!reader.scaffoldKey.currentState!.isOpen) {
        reader.scaffoldKey.currentState!.openOrClose();
      }
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Chapter subtitles'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '入口');
      await tester.pumpAndSettle();
      final result = find.textContaining('Page 2');
      expect(result, findsOneWidget);
      tester.view.viewInsets = const FakeViewPadding(bottom: 144);
      await tester.pumpAndSettle();
      final scrollable = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is Scrollable &&
              widget.axisDirection == AxisDirection.down,
        ),
      );
      await tester.scrollUntilVisible(result, 64, scrollable: scrollable);
      await tester.pumpAndSettle();
      expect(result.hitTestable(), findsOneWidget);
      await tester.tap(result);
      tester.view.resetViewInsets();
      await pumpReaderUntil(tester, () => reader.page == 2);
      expect(tester.takeException(), isNull);
    } finally {
      await fixture.dispose(tester);
    }
  });

  for (final tvNavigation in [false, true]) {
    testWidgets(
      'search from an unsubtitled chapter waits for the target chapter and highlights its dialogue (TV: $tvNavigation)',
      (tester) async {
        final fixture = await ReaderIntegrationFixture.create(tester);
        try {
          await _registerBothChapters();
          _saveChapter(fixture, 'two', _acbf);
          appdata.settings['externalSubtitles'] = true;
          await fixture.mount(
            tester,
            pushed: false,
            chapters: _chapters,
            tvNavigation: tvNavigation,
          );
          final display = await _waitForSubtitles(tester);
          final reader = fixture.readerKey.currentState!;
          if (tvNavigation) {
            await _openWithRemote(tester, fixture);
          } else {
            if (!reader.scaffoldKey.currentState!.isOpen) {
              reader.scaffoldKey.currentState!.openOrClose();
            }
            await tester.pumpAndSettle();
            await tester.tap(find.byTooltip('Chapter subtitles'));
            await tester.pumpAndSettle();
          }
          expect(display.indexes.containsKey('two'), isFalse);
          await tester.enterText(find.byType(TextField), '入口');
          await pumpReaderUntil(
            tester,
            () => display.indexes.containsKey('two'),
          );
          await tester.pump();
          final result = find.textContaining('Two · Page 2');
          expect(result, findsOneWidget);
          if (tvNavigation) {
            expect(
              tester
                  .widget<EditableText>(find.byType(EditableText))
                  .controller
                  .text,
              '入口',
            );
            await _press(tester, LogicalKeyboardKey.arrowDown);
            final tile = find.ancestor(
              of: result,
              matching: find.byType(ListTile),
            );
            expect(tester.widget<ListTile>(tile).focusNode!.hasFocus, isTrue);
            await tester.sendKeyEvent(LogicalKeyboardKey.select);
          } else {
            await tester.tap(result);
          }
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
  }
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
        expect(
          find.text('Page dialogue'),
          AppProfile.current.isTv ? findsOneWidget : findsNothing,
        );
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

import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera_next/features/comic_source/comic_source.dart';
import 'package:venera_next/features/comic_widgets/comic_widgets.dart';
import 'package:venera_next/foundation/appdata.dart';
import 'package:venera_next/foundation/res.dart';
import 'package:venera_next/foundation/translations.dart';

Comic _result(String title) =>
    Comic(title, '', title, null, null, '', 'search-source', null, null);

void _prepareSelection(String listMode) {
  final settings = appdata.settings;
  final values = {
    'language': 'en-US',
    'comicListDisplayMode': listMode,
    'comicDisplayMode': 'brief',
    'blockedWords': ['Hidden'],
    'showFavoriteStatusOnTile': false,
    'showHistoryStatusOnTile': false,
    'showUpdateStatusOnTile': false,
  };
  final previous = {for (final key in values.keys) key: settings[key]};
  values.forEach((key, value) => settings[key] = value);
  addTearDown(() {
    configureComicWidgets();
    previous.forEach((key, value) => settings[key] = value);
  });
}

Widget _selectionHost(ComicList list, Brightness brightness) => MaterialApp(
  theme: ThemeData(brightness: brightness),
  builder: (context, child) => MediaQuery(
    data: MediaQuery.of(
      context,
    ).copyWith(textScaler: const TextScaler.linear(2), disableAnimations: true),
    child: child!,
  ),
  home: Scaffold(body: list),
);

Widget _selectionEntry(VoidCallback? selectComics) => SliverToBoxAdapter(
  child: Align(
    alignment: AlignmentDirectional.centerEnd,
    child: IconButton(
      tooltip: 'Select comics',
      icon: const Icon(Icons.checklist),
      onPressed: selectComics,
    ),
  ),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(AppTranslation.init);

  testWidgets(
    'network favorite selection keeps failures and cancels later writes',
    (tester) async {
      _prepareSelection('paging');
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(340, 740);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final first = _result('Alpha');
      final second = _result('Beta');
      final gate = Completer<void>();
      final batches = <List<Comic>>[];
      bool Function()? active;
      var localWrites = 0;
      configureComicWidgets(
        addFavorite: (_, _, {isCurrent, onAdded}) async {
          localWrites++;
        },
      );
      await tester.pumpWidget(
        _selectionHost(
          ComicList(
            loadPage: (_) async => Res([first, second], subData: 1),
            buildFavoriteSelectionLeading: _selectionEntry,
            networkFavoriteSelection: (
              sourceKey: 'search-source',
              add: (_, comics, current, progress) async {
                batches.add(comics);
                if (batches.length == 1) return {first};
                active = current;
                progress(0);
                await gate.future;
                return {second};
              },
            ),
          ),
          Brightness.light,
        ),
      );
      await tester.pumpAndSettle();
      Future<void> tap(String tooltip) async {
        await tester.tap(find.byTooltip(tooltip));
        await tester.pumpAndSettle();
      }

      await tap('Select comics');
      await tap('Select this page');
      await tap('Add to network favorites');
      expect(find.text('Selected 1 comics'), findsOneWidget);
      await tap('Add to network favorites');
      expect(batches, [
        [first, second],
        [second],
      ]);
      expect(active!(), isTrue);
      expect(find.text('0 / 1'), findsOneWidget);
      await tap('Cancel');
      expect(active!(), isFalse);
      gate.complete();
      await tester.pumpAndSettle();
      expect(find.byTooltip('Select comics'), findsOneWidget);
      expect(localWrites, 0);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('ComicList stores mutable page data from unmodifiable results', (
    tester,
  ) async {
    final key = GlobalKey<ComicListState>();
    const comic = Comic(
      'Cat Eye',
      '',
      'cat-eye',
      null,
      null,
      '',
      'webdav_library',
      null,
      null,
    );
    final oldListMode = appdata.settings['comicListDisplayMode'];
    final oldDisplayMode = appdata.settings['comicDisplayMode'];
    final oldBlockedWords = appdata.settings['blockedWords'];
    final oldFavoriteStatus = appdata.settings['showFavoriteStatusOnTile'];
    final oldHistoryStatus = appdata.settings['showHistoryStatusOnTile'];
    final oldUpdateStatus = appdata.settings['showUpdateStatusOnTile'];

    appdata.settings['comicListDisplayMode'] = 'paging';
    appdata.settings['comicDisplayMode'] = 'brief';
    appdata.settings['blockedWords'] = <String>[];
    appdata.settings['showFavoriteStatusOnTile'] = false;
    appdata.settings['showHistoryStatusOnTile'] = false;
    appdata.settings['showUpdateStatusOnTile'] = false;
    addTearDown(() {
      appdata.settings['comicListDisplayMode'] = oldListMode;
      appdata.settings['comicDisplayMode'] = oldDisplayMode;
      appdata.settings['blockedWords'] = oldBlockedWords;
      appdata.settings['showFavoriteStatusOnTile'] = oldFavoriteStatus;
      appdata.settings['showHistoryStatusOnTile'] = oldHistoryStatus;
      appdata.settings['showUpdateStatusOnTile'] = oldUpdateStatus;
    });

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PageStorage(
            bucket: PageStorageBucket(),
            child: ComicList(
              key: key,
              enablePageStorage: true,
              loadPage: (_) async =>
                  Res(List<Comic>.unmodifiable([comic]), subData: 1),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    expect(find.text('Cat Eye'), findsOneWidget);
    expect(() => key.currentState!.remove(comic), returnsNormally);
    await tester.pump();
    expect(find.text('Cat Eye'), findsNothing);
  });

  for (final (size, brightness) in [
    (const Size(320, 760), Brightness.light),
    (const Size(812, 390), Brightness.dark),
  ]) {
    testWidgets('batch selection survives paging and honors filters at $size', (
      tester,
    ) async {
      _prepareSelection('paging');
      final semantics = tester.ensureSemantics();
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final first = _result('Alpha');
      final second = _result('Beta');
      final third = _result('Gamma');
      final submitted = <List<Comic>>[];
      bool Function()? stillCurrent;
      configureComicWidgets(
        addFavorite: (_, comics, {isCurrent, onAdded}) async {
          expect(isCurrent!(), isTrue);
          stillCurrent = isCurrent;
          submitted.add(comics);
          if (submitted.length == 2) onAdded!();
        },
      );
      await tester.pumpWidget(
        _selectionHost(
          ComicList(
            loadPage: (page) async => Res(
              page == 1 ? [first, second, _result('Hidden comic')] : [third],
              subData: 2,
            ),
            buildFavoriteSelectionLeading: _selectionEntry,
          ),
          brightness,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Hidden comic'), findsNothing);

      await tester.tap(find.byTooltip('Select comics'));
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.byTooltip('Select comics'), findsOneWidget);
      await tester.tap(find.byTooltip('Select comics'));
      await tester.pumpAndSettle();
      final add = find.byWidgetPredicate(
        (widget) =>
            widget is IconButton && widget.tooltip == 'Add to favorites',
      );
      expect(tester.widget<IconButton>(add).onPressed, isNull);
      final firstTitle = find.text('Alpha');
      expect(
        tester.getSemantics(firstTitle).flagsCollection.isSelected,
        ui.Tristate.isFalse,
      );
      await tester.tapAt(
        tester.getCenter(find.byIcon(Icons.radio_button_unchecked).first),
      );
      await tester.pumpAndSettle();
      expect(find.text('Selected 1 comics'), findsOneWidget);
      expect(find.byIcon(Icons.check_circle), findsOneWidget);
      expect(
        tester.getSemantics(firstTitle).flagsCollection.isSelected,
        ui.Tristate.isTrue,
      );
      semantics.dispose();

      await tester.tap(find.byTooltip('Select this page'));
      await tester.pumpAndSettle();
      expect(find.text('Selected 2 comics'), findsOneWidget);
      await tester.tap(find.byTooltip('Deselect this page'));
      await tester.pumpAndSettle();
      expect(find.text('Selected 0 comics'), findsOneWidget);
      await tester.tap(find.byTooltip('Select this page'));
      await tester.pumpAndSettle();
      await tester.tap(add);
      await tester.pumpAndSettle();
      expect(submitted.single, [first, second]);
      expect(find.text('Selected 2 comics'), findsOneWidget);

      appdata.settings['blockedWords'] = ['Hidden', 'Beta'];
      await tester.pumpAndSettle();
      expect(stillCurrent!(), isFalse);
      expect(find.text('Beta'), findsNothing);
      await tester.tap(add);
      await tester.pumpAndSettle();
      expect(submitted.last, [first]);
      expect(find.byTooltip('Select comics'), findsOneWidget);

      await tester.tap(find.byTooltip('Select comics'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Select this page'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Next').first);
      await tester.pumpAndSettle();
      expect(find.text('Gamma'), findsOneWidget);
      expect(find.text('Selected 1 comics'), findsOneWidget);
      await tester.tap(find.byTooltip('Select this page'));
      await tester.pumpAndSettle();
      expect(find.text('Selected: 2 · Pages: 2'), findsOneWidget);
      await tester.tap(add);
      await tester.pumpAndSettle();
      expect(submitted.last, [first, third]);
      await tester.tap(find.byTooltip('Deselect this page'));
      await tester.pumpAndSettle();
      expect(find.text('Selected 1 comics'), findsOneWidget);
      await tester.tap(find.text('Back').first);
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.check_circle), findsOneWidget);
      await tester.tap(find.byWidgetPredicate((w) => w is PopupMenuButton));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Clear all pages'));
      await tester.pumpAndSettle();
      expect(find.text('Selected 0 comics'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'selected results stay available through a failed page and retry',
    (tester) async {
      _prepareSelection('paging');
      final first = _result('First');
      final next = Completer<Res<List<Comic>>>();
      final added = <Comic>[];
      var requests = 0;
      configureComicWidgets(
        addFavorite: (_, comics, {isCurrent, onAdded}) async {
          expect(isCurrent!(), isTrue);
          added.addAll(comics);
        },
      );
      await tester.pumpWidget(
        _selectionHost(
          ComicList(
            loadPage: (page) async {
              if (page == 1) return Res([first], subData: 2);
              if (++requests == 1) return next.future;
              return Res([_result('Second')], subData: 2);
            },
            buildFavoriteSelectionLeading: _selectionEntry,
          ),
          Brightness.light,
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Select comics'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('First'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Next'));
      await tester.pump();
      expect(find.text('Selected 1 comics'), findsOneWidget);
      next.complete(const Res.error('Unavailable'));
      await tester.pumpAndSettle();
      expect(find.text('Unavailable'), findsOneWidget);
      await tester.tap(find.byTooltip('Add to favorites'));
      await tester.pumpAndSettle();
      expect(added, [first]);
      expect(requests, 1);
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();
      expect(find.text('Second'), findsOneWidget);
      expect(find.text('Selected 1 comics'), findsOneWidget);
      expect(requests, 2);
    },
  );

  testWidgets('ranges and inversion apply only to visible unique identities', (
    tester,
  ) async {
    _prepareSelection('paging');
    final pages = <int>[];
    final submitted = <List<Comic>>[];
    configureComicWidgets(
      addFavorite: (_, comics, {isCurrent, onAdded}) async {
        if (isCurrent!()) submitted.add(comics);
      },
    );
    final a = _result('A');
    final b = _result('B');
    final c = _result('C');
    final d = _result('D');
    await tester.pumpWidget(
      _selectionHost(
        ComicList(
          loadPage: (page) async {
            pages.add(page);
            return Res(
              page == 1 ? [a, b, _result('Hidden'), c] : [b, d, _result('D')],
              subData: 5,
            );
          },
          buildFavoriteSelectionLeading: _selectionEntry,
        ),
        Brightness.light,
      ),
    );
    await tester.pumpAndSettle();
    Future<void> tap(Finder finder) async {
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    await tap(find.byTooltip('Select comics'));
    await tap(find.text('C'));
    await tap(find.byTooltip('Select range'));
    expect(find.text('Select the end of the range'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Selected 1 comics'), findsOneWidget);
    await tap(find.byTooltip('Select range'));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('Selected 1 comics'), findsOneWidget);
    await tester.longPress(find.text('A'));
    await tester.pumpAndSettle();
    expect(find.text('Selected 3 comics'), findsOneWidget);
    await tap(find.text('Next'));
    expect(find.byTooltip('Select range'), findsNothing);
    expect(find.byIcon(Icons.check_circle), findsOneWidget);
    await tap(find.byWidgetPredicate((w) => w is PopupMenuButton));
    await tap(find.text('Invert this page'));
    // Korean puts the number of pages before the number of comics.
    appdata.settings['language'] = 'ko-KR';
    await tester.pumpAndSettle();
    expect(find.text('2개 페이지에서 3개 선택'), findsOneWidget);
    expect(find.byTooltip('이 페이지 모두 선택'), findsOneWidget);
    appdata.settings['language'] = 'en-US';
    await tester.pumpAndSettle();
    await tap(find.byTooltip('Add to favorites'));
    expect(submitted.single, unorderedEquals([a, c, d]));
    await tap(find.text('Back'));
    await tap(find.text('A'));
    await tap(find.text('C'));
    await tap(find.text('A'));
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tap(find.text('C'));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tap(find.byTooltip('Add to favorites'));
    expect(submitted.last, unorderedEquals([a, b, c, d]));
    expect(pages, [1, 2]);
  });

  testWidgets('replacing the query revokes a pending cross-page add', (
    tester,
  ) async {
    _prepareSelection('paging');
    final finish = Completer<void>();
    late bool Function() active;
    configureComicWidgets(
      addFavorite: (_, comics, {isCurrent, onAdded}) async {
        active = isCurrent!;
        await finish.future;
        onAdded!();
      },
    );
    Widget search(String query) => _selectionHost(
      ComicList(
        key: ValueKey(query),
        loadPage: (page) async => Res([_result('$query$page')], subData: 2),
        buildFavoriteSelectionLeading: _selectionEntry,
      ),
      Brightness.light,
    );
    await tester.pumpWidget(search('cat'));
    await tester.pumpAndSettle();
    Future<void> tap(Finder finder) async {
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    await tap(find.byTooltip('Select comics'));
    await tap(find.text('cat1'));
    await tap(find.text('Next'));
    await tap(find.text('cat2'));
    await tap(find.byTooltip('Add to favorites'));
    expect(active(), isTrue);
    await tester.pumpWidget(search('dog'));
    await tester.pumpAndSettle();
    expect(active(), isFalse);
    await tap(find.byTooltip('Select comics'));
    await tap(find.text('dog1'));
    finish.complete();
    await tester.pumpAndSettle();
    expect(find.text('Selected 1 comics'), findsOneWidget);
    expect(find.byIcon(Icons.check_circle), findsOneWidget);
  });

  testWidgets('continuous selection does not select results loaded later', (
    tester,
  ) async {
    _prepareSelection('continuous');
    final first = _result('Alpha');
    final nextPage = Completer<Res<List<Comic>>>();
    await tester.pumpWidget(
      _selectionHost(
        ComicList(
          loadPage: (page) => page == 1
              ? Future.value(Res([first], subData: 2))
              : nextPage.future,
          buildFavoriteSelectionLeading: _selectionEntry,
        ),
        Brightness.light,
      ),
    );
    await tester.pump();
    await tester.pump();
    await tester.tap(find.byTooltip('Select comics'));
    await tester.pump();
    await tester.tap(find.byTooltip('Select all'));
    await tester.pump();
    expect(find.text('Selected 1 comics'), findsOneWidget);

    nextPage.complete(Res([_result('Beta')], subData: 2));
    await tester.pumpAndSettle();
    expect(find.text('Beta'), findsOneWidget);
    expect(find.text('Selected 1 comics'), findsOneWidget);
    expect(find.byIcon(Icons.check_circle), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

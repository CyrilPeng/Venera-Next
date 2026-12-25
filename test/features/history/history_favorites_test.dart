import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera_next/components/button.dart';
import 'package:venera_next/features/comic_source/comic_source_api.dart';
import 'package:venera_next/features/comic_widgets/comic_widgets.dart';
import 'package:venera_next/features/favorites/favorite_actions.dart';
import 'package:venera_next/features/favorites/favorites_manager.dart';
import 'package:venera_next/features/favorites/favorites_scope.dart';
import 'package:venera_next/features/history/history_manager.dart';
import 'package:venera_next/features/history/history_model.dart';
import 'package:venera_next/features/history/history_page.dart';
import 'package:venera_next/foundation/app.dart';
import 'package:venera_next/foundation/appdata.dart';
import 'package:venera_next/foundation/comic_type.dart';
import 'package:venera_next/foundation/context.dart';

import '../../support/sidebar_test_support.dart';

class _Source extends Fake implements ComicSource {
  @override
  String get key => 'remote';
  @override
  int get intKey => key.hashCode;
  @override
  String get name => 'Remote';
  @override
  bool get enableTagsTranslate => false;
}

History _item(String title, int type) => History.fromMap({
  'id': 'same-id',
  'type': type,
  'time': 1000,
  'title': title,
  'subtitle': 'Author',
  'cover': '',
  'ep': 2,
  'page': 3,
});

class _History extends HistoryManager {
  _History() : super.create();
  final books = [
    _item('Local', 0),
    _item('Online', 'remote'.hashCode),
    _item('Retired', 730019),
    _item('Hidden', 730020),
  ];

  @override
  List<History> getAll() => books;
}

Future<void> _tap(WidgetTester tester, String tooltip) async {
  await tester.tap(find.byTooltip(tooltip));
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  App.dataPath = Directory.systemTemp.path;
  App.cachePath = Directory.systemTemp.path;
  late _History history;
  final source = _Source();
  setUp(() {
    history = _History();
    configureComicSourceRegistry(
      all: () => [source],
      find: (key) => key == source.key ? source : null,
      fromIntKey: (key) => key == source.intKey ? source : null,
      isEmpty: () => false,
    );
    final checkpoint = appdata.captureImportCheckpoint();
    appdata.settings['language'] = 'en-US';
    appdata.settings['blockedWords'] = ['Hidden'];
    appdata.settings['filterPersonalComicLists'] = true;
    addTearDown(() async {
      configureComicWidgets();
      configureComicSourceRegistry(
        all: () => [],
        find: (_) => null,
        fromIntKey: (_) => null,
        isEmpty: () => true,
      );
      await appdata.restoreImportCheckpoint(checkpoint, persist: false);
      history.dispose();
    });
  });

  testWidgets(
    'one folder receives only visible histories with their stored identities',
    (tester) async {
      tester.view.physicalSize = const Size(320, 760);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final root = Directory.systemTemp.createTempSync('history-favorites-');
      final previousData = App.dataPath;
      final previousCache = App.cachePath;
      App.dataPath = App.cachePath = root.path;
      final favorites = LocalFavoritesManager.independent();
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(favorites.closeAndWait);
        favorites.dispose();
        App.dataPath = previousData;
        App.cachePath = previousCache;
        root.deleteSync(recursive: true);
      });
      await tester.runAsync(() async {
        await favorites.init();
        await favorites.createFolder('Target');
        await favorites.createFolder('Other');
      });
      appdata.settings['quickFavorite'] = 'Other';
      var notifications = 0;
      favorites.addListener(() => notifications++);
      configureComicWidgets(addFavorite: addFavorite);
      await tester.pumpWidget(
        FavoritesScope(
          manager: favorites,
          child: MaterialApp(home: HistoryPage(manager: history)),
        ),
      );
      expect(history.books[2].sourceKey, 'Unknown:730019');
      expect(find.text('Hidden'), findsNothing);
      await _tap(tester, 'Multi-Select');
      await _tap(tester, 'Select All');
      await _tap(tester, 'Add to favorites');
      expect(find.text('Selected 3 comics'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.check_circle), findsNWidgets(3));
      expect(notifications, 0);
      await _tap(tester, 'Add to favorites');
      await tester.tap(find.text('Other'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Target'));
      await tester.pumpAndSettle();
      final confirm = tester
          .widget<Button>(find.widgetWithText(Button, 'Confirm'))
          .onPressed;
      await settleSidebarWork(
        tester,
        () => Future<void>.sync(() => Function.apply(confirm, const [])),
      );
      await tester.pumpAndSettle();
      expect(find.byTooltip('Multi-Select'), findsOneWidget);
      expect(notifications, 1);
      await tester.runAsync(() async {
        await favorites.closeAndWait();
        await favorites.init();
      });
      expect(favorites.count('Other'), 0);
      expect(favorites.count('Target'), 3);
      for (final type in [
        ComicType.local,
        ComicType(source.intKey),
        const ComicType(730019),
      ]) {
        expect(favorites.comicExists('Target', 'same-id', type), isTrue);
      }
      await tester.runAsync(() async {
        for (final folder in favorites.folderNames.toList()) {
          await favorites.deleteFolder(folder);
        }
      });
      final messages = <String>[];
      registerShowMessageHandler((_, message) => messages.add(message));
      addTearDown(() => registerShowMessageHandler((_, _) {}));
      await _tap(tester, 'Multi-Select');
      await _tap(tester, 'Select All');
      await _tap(tester, 'Add to favorites');
      expect(messages, ['No folders found']);
      expect(find.byIcon(Icons.check_circle), findsNWidgets(3));
      expect(tester.takeException(), isNull);
    },
  );

  for (final change in ['filter', 'manager', 'connection']) {
    testWidgets('a pending history batch loses ownership on $change change', (
      tester,
    ) async {
      final pending = Completer<void>();
      final replacement = _History();
      addTearDown(replacement.dispose);
      late bool Function() current;
      var attempts = 0;
      configureComicWidgets(
        addFavorite: (_, comics, {isCurrent, onAdded}) async {
          attempts++;
          current = isCurrent!;
          await pending.future;
          onAdded!();
        },
      );
      Widget view(_History manager) =>
          MaterialApp(home: HistoryPage(manager: manager));
      await tester.pumpWidget(view(history));
      await _tap(tester, 'Multi-Select');
      await _tap(tester, 'Select All');
      final action = tester
          .widget<IconButton>(
            find.widgetWithIcon(IconButton, Icons.favorite_border),
          )
          .onPressed!;
      action();
      action();
      await tester.pumpAndSettle();
      expect(attempts, 1);
      expect(current(), isTrue);
      if (change == 'filter') {
        appdata.settings['blockedWords'] = ['Hidden', 'Retired'];
        await tester.pumpAndSettle();
      } else {
        if (change == 'manager') {
          await tester.pumpWidget(view(replacement));
        } else {
          history.close();
          history.notifyListeners();
          await tester.pumpAndSettle();
        }
        await _tap(tester, 'Multi-Select');
        await _tap(tester, 'Select All');
      }
      expect(current(), isFalse);
      pending.complete();
      await tester.pumpAndSettle();
      expect(
        find.byIcon(Icons.check_circle),
        findsNWidgets(change == 'filter' ? 2 : 3),
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
}

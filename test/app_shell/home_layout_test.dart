import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera_next/app_shell/home_page.dart';
import 'package:venera_next/components/gesture.dart';
import 'package:venera_next/components/tv_navigation.dart';
import 'package:venera_next/features/favorites/favorites_manager.dart';
import 'package:venera_next/features/favorites/favorites_scope.dart';
import 'package:venera_next/features/follow_updates/follow_updates_runtime.dart';
import 'package:venera_next/features/follow_updates/follow_updates_scope.dart';
import 'package:venera_next/features/history/history.dart';
import 'package:venera_next/features/history/history_scope.dart';
import 'package:venera_next/features/local_comics/local_comics.dart';
import 'package:venera_next/features/settings/settings_page.dart';
import 'package:venera_next/features/sync/sync.dart';
import 'package:venera_next/foundation/app.dart';
import 'package:venera_next/foundation/appdata.dart';
import 'package:venera_next/foundation/application_preferences.dart';
import 'package:venera_next/foundation/comic_type.dart';
import 'package:venera_next/foundation/sync_preference_store.dart';

const _modules = [
  'history',
  'read-later',
  'local-comics',
  'follow-updates',
  'comic-sources',
  'image-favorites',
];

Finder _module(String id) => find.byKey(ValueKey(id));
Finder get _editor => find.widgetWithText(AppBar, 'Customize home');

Finder _toggle(String id) =>
    find.descendant(of: _module(id), matching: find.byType(SwitchListTile));

Finder _shortcut(String label) => find.widgetWithText(TextButton, label);
Finder get _layoutToggle =>
    find.widgetWithText(SwitchListTile, 'Show home layout shortcut');

Future<void> _open(WidgetTester tester) async {
  await tester.tap(_shortcut('Customize home'));
  await tester.pumpAndSettle();
  expect(_editor, findsOneWidget);
}

Future<void> _openFromSettings(
  WidgetTester tester,
  NavigatorState navigator,
) async {
  navigator.push<void>(MaterialPageRoute(builder: (_) => const SettingsPage()));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Appearance'));
  await tester.pumpAndSettle();
  await tester.tap(find.widgetWithText(ListTile, 'Customize home'));
  await tester.pumpAndSettle();
  expect(_editor, findsOneWidget);
}

Future<void> _save(WidgetTester tester) async {
  await tester.tap(find.widgetWithText(FilledButton, 'Save'));
  final deadline = Stopwatch()..start();
  final editor = _editor;
  while (editor.evaluate().isNotEmpty && deadline.elapsed.inSeconds < 5) {
    // Let writes complete on the real clock and process the resulting pop on
    // the widget clock, including the settings save guard and its cleanup.
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump(const Duration(milliseconds: 50));
  }
  expect(editor, findsNothing, reason: 'Saving should close the layout editor');
  await tester.pumpAndSettle();
}

class _ReadCountingHistory extends HistoryManager {
  _ReadCountingHistory() : super.create();
  int recentReads = 0;

  @override
  List<History> getRecent() {
    recentReads++;
    return super.getRecent();
  }
}

void main() {
  testWidgets(
    'hiding home layout moves sponsorship below the modules until restored',
    (tester) async {
      final directory = Directory.systemTemp.createTempSync(
        'venera-home-layout-',
      );
      App.dataPath = App.cachePath = directory.path;
      appdata.settings['language'] = 'en-US';
      tester.view.physicalSize = const Size(640, 740);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final navigatorKey = GlobalKey<NavigatorState>();
      final sponsor = _shortcut('Sponsor the project');
      final layoutShortcut = _shortcut('Customize home');

      final history = _ReadCountingHistory();
      final pictures = ImageFavoriteManager.create(history: history);
      final local = LocalManager(initializeSources: () async {});
      final favorites = LocalFavoritesManager.independent();
      final follow = FollowUpdatesRuntime(
        folder: () => null,
        isChecking: () => false,
        waitForDownload: () async {},
        createTask: (_) => throw StateError('Unexpected update check'),
        onError: (_, _) {},
        observeChanges: (_) => () {},
      );
      final sync = DataSyncController(
        preferences: SyncPreferenceStore(
          readSetting: (key) => key == 'webdav'
              ? ['https://example.invalid/dav/', 'test', 'test']
              : null,
          writeSetting: (_, _) {},
          implicitData: () => {},
        ),
        transfer: () => throw StateError('Unexpected backup transfer'),
        saveSettings: () async {},
        persistImplicit: () {},
        observeChanges: (_) => () {},
      );

      Widget app({bool tv = false}) => FavoritesScope(
        manager: favorites,
        child: HistoryScope(
          manager: history,
          imageFavorites: pictures,
          child: FollowUpdatesScope(
            runtime: follow,
            child: DataSyncScope(
              controller: sync,
              child: MaterialApp(
                navigatorKey: navigatorKey,
                builder: (_, child) => TvNavigation(enabled: tv, child: child!),
                home: const Scaffold(body: HomePage()),
              ),
            ),
          ),
        ),
      );

      try {
        await tester.runAsync(() async {
          await history.init();
          await local.init();
          await favorites.init();
        });
        await tester.pumpWidget(app());
        await tester.pumpAndSettle();
        expect(find.byType(HistorySummary), findsOneWidget);
        expect(sponsor.hitTestable(), findsOneWidget);
        expect(layoutShortcut.hitTestable(), findsOneWidget);
        expect(
          tester.getCenter(sponsor).dy,
          equals(tester.getCenter(layoutShortcut).dy),
        );
        expect(
          tester.getCenter(sponsor).dx,
          lessThan(tester.getCenter(layoutShortcut).dx),
        );
        expect(
          tester.getTopLeft(find.text('History')).dy,
          lessThan(tester.getTopLeft(find.text('Read later · 0')).dy),
        );
        await _open(tester);
        final drag = find.descendant(
          of: _module('image-favorites'),
          matching: find.byType(ReorderableDragStartListener),
        );
        await tester.ensureVisible(drag);
        await tester.pumpAndSettle();
        final start = tester.getCenter(drag, warnIfMissed: true);
        final firstRow = tester.getRect(_module('history'));
        final destination = Offset(start.dx, firstRow.top - firstRow.height);
        final gesture = await tester.startGesture(start);
        for (var step = 1; step <= 6; step++) {
          await gesture.moveTo(Offset.lerp(start, destination, step / 6)!);
          await tester.pump(const Duration(milliseconds: 60));
        }
        await gesture.up();
        await tester.pumpAndSettle();
        expect(
          tester.getTopLeft(_module('image-favorites')).dy,
          lessThan(tester.getTopLeft(_module('read-later')).dy),
        );
        await tester.tap(_toggle('history'));
        await tester.ensureVisible(_layoutToggle);
        await tester.tap(_layoutToggle);
        await _save(tester);
        expect(find.byType(HistorySummary), findsNothing);
        expect(layoutShortcut, findsNothing);
        await tester.ensureVisible(sponsor);
        await tester.pumpAndSettle();
        expect(sponsor.hitTestable(), findsOneWidget);
        final lastCard = find.widgetWithText(ClickInkWell, 'Comic Source');
        expect(
          tester.getTopLeft(sponsor).dy - tester.getBottomLeft(lastCard).dy,
          inInclusiveRange(0, 24),
        );

        tester.view.physicalSize = const Size(640, 360);
        await tester.pumpAndSettle();
        expect(sponsor.hitTestable(), findsNothing);
        await tester.scrollUntilVisible(
          sponsor,
          140,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        expect(sponsor.hitTestable(), findsOneWidget);
        expect(
          tester.getTopLeft(sponsor).dy - tester.getBottomLeft(lastCard).dy,
          inInclusiveRange(0, 24),
        );
        tester.view.physicalSize = const Size(640, 740);
        await tester.pumpAndSettle();

        final readsWhileHidden = history.recentReads;
        final comic = History(
          type: ComicType.local,
          time: DateTime.now(),
          id: 'test-comic',
          title: 'Read while the module is hidden',
          subtitle: '',
          cover: '',
          ep: 3,
          page: 8,
          readEpisode: {'3'},
          maxPage: 14,
          readDurationMs: 0,
        );
        await tester.runAsync(() => history.addHistory(comic));
        await tester.pump();
        expect(history.find(comic.id, comic.type)?.page, 8);
        expect(history.recentReads, readsWhileHidden);

        await tester.pumpWidget(const SizedBox());
        await tester.runAsync(() async {
          appdata.settings[HomePreferences.moduleOrder.key] = <String>[];
          appdata.settings[HomePreferences.hiddenModules.key] = <String>[];
          appdata.settings[HomePreferences.showLayoutShortcut.key] = true;
          await appdata.loadDataForTesting(directory.path);
        });
        await tester.pumpWidget(app(tv: true));
        await tester.pumpAndSettle();
        expect(find.byType(HistorySummary), findsNothing);
        expect(layoutShortcut, findsNothing);
        expect(
          tester.getTopLeft(find.text('Image Favorites')).dy,
          lessThan(tester.getTopLeft(find.text('Read later · 0')).dy),
        );
        final navigator = navigatorKey.currentState!;
        await _openFromSettings(tester, navigator);
        expect(find.byType(ReorderableDragStartListener), findsNothing);
        expect(tester.widget<SwitchListTile>(_layoutToggle).value, isFalse);
        expect(
          find.widgetWithText(SwitchListTile, 'Sponsor the project'),
          findsNothing,
        );
        for (final id in _modules.where((id) => id != 'history')) {
          await tester.ensureVisible(_toggle(id));
          await tester.tap(_toggle(id));
          await tester.pump();
        }
        await _save(tester);
        navigator.popUntil((route) => route.isFirst);
        await tester.pumpAndSettle();
        for (final id in _modules) {
          expect(_module(id), findsNothing);
        }
        expect(find.text('Search'), findsOneWidget);
        expect(find.text('Sync Data'), findsOneWidget);
        expect(layoutShortcut, findsNothing);
        expect(sponsor.hitTestable(), findsOneWidget);
        final syncTile = find.widgetWithText(ListTile, 'Sync Data');
        expect(
          tester.getTopLeft(sponsor).dy - tester.getBottomLeft(syncTile).dy,
          inInclusiveRange(0, 24),
        );
        await _openFromSettings(tester, navigator);
        await tester.tap(
          find.widgetWithText(OutlinedButton, 'Restore defaults'),
        );
        await tester.pumpAndSettle();
        final moveDown = find.descendant(
          of: _module('history'),
          matching: find.byIcon(Icons.arrow_downward),
        );
        final target = Focus.of(tester.element(moveDown));
        Focus.of(tester.element(find.text('History'))).requestFocus();
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pump();
        expect(target.hasPrimaryFocus, isTrue);
        await tester.sendKeyEvent(LogicalKeyboardKey.select);
        await tester.pumpAndSettle();
        await _save(tester);
        navigator.popUntil((route) => route.isFirst);
        await tester.pumpAndSettle();

        expect(find.byType(HistorySummary), findsOneWidget);
        expect(layoutShortcut.hitTestable(), findsOneWidget);
        expect(sponsor.hitTestable(), findsOneWidget);
        expect(
          tester.getBottomLeft(sponsor).dy,
          lessThan(tester.getTopLeft(find.text('Read later · 0')).dy),
        );
        expect(
          tester.getTopLeft(find.text('Read later · 0')).dy,
          lessThan(tester.getTopLeft(find.text('History')).dy),
        );
        expect(history.find(comic.id, comic.type)?.page, 8);
      } finally {
        await tester.pumpWidget(const SizedBox());
        await tester.runAsync(() async {
          await favorites.closeAndWait();
          pictures.dispose();
          history.close();
          history.dispose();
          local.dispose();
          follow.dispose();
          sync.dispose();
          await directory.delete(recursive: true);
        });
      }
    },
  );
}

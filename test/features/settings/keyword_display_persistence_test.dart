import 'package:venera_next/foundation/application_preferences.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera_next/components/pop_up_widget.dart';
import 'package:venera_next/components/window_frame.dart';
import 'package:venera_next/features/favorites/favorites.dart';
import 'package:venera_next/features/history/history_manager.dart';
import 'package:venera_next/features/history/history_page.dart';
import 'package:venera_next/components/layout.dart';
import 'package:venera_next/features/settings/keyword_blocking.dart';
import 'package:venera_next/foundation/app.dart';
import 'package:venera_next/foundation/app_data_operations.dart';
import 'package:venera_next/foundation/appdata.dart';
import 'package:venera_next/foundation/context.dart';
import 'package:venera_next/foundation/translations.dart';
import 'package:window_manager/window_manager.dart';

Directory _prepare() {
  final root = Directory.systemTemp.createTempSync('keyword-display-');
  final previousPath = App.dataPath;
  final previous = jsonDecode(jsonEncode(appdata.toJson()['settings'])) as Map;
  App.dataPath = root.path;
  appdata.settings['disableSyncFields'] = '';
  appdata.settings['blockedWords'] = <String>['alpha', 'beta'];
  appdata.settings['blockedCommentWords'] = <String>['comment'];
  appdata.settings[FavoritePreferences.displayMode.key] = 'list';
  appdata.settings[FavoritePreferences.galleryColumns.key] = 0;
  registerShowMessageHandler((context, message) {});
  addTearDown(() {
    App.dataPath = previousPath;
    previous.forEach((key, value) => appdata.settings[key] = value);
    root.deleteSync(recursive: true);
  });
  return root;
}

Widget _host(Widget child) => MaterialApp(home: Scaffold(body: child));

Future<void> _flush(WidgetTester tester, Future<void> operation) async {
  var done = false;
  Object? failure;
  operation.then(
    (_) => done = true,
    onError: (Object error) {
      failure = error;
      done = true;
    },
  );
  for (var i = 0; i < 500 && !done; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump();
  }
  expect(done, isTrue);
  expect(failure, isNull);
  await tester.pump();
}

Map<String, dynamic> _saved(Directory root) =>
    (jsonDecode(File('${root.path}/appdata.json').readAsStringSync())
            as Map)['settings']
        as Map<String, dynamic>;

Future<void> _openAdd(WidgetTester tester) async {
  await tester.tap(find.text('Add'));
  await tester.pumpAndSettle();
}

void _mockWindow() {
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(
        const MethodChannel('window_manager'),
        (_) async => false,
      );
  addTearDown(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('window_manager'), null),
  );
}

void main() {
  App.dataPath = Directory.systemTemp.path;

  testWidgets(
    'only comic keyword settings offer persistent personal filtering',
    (tester) async {
      final root = _prepare();
      appdata.settings[KeywordPreferences.filterPersonalLists.key] = null;
      const label = 'Also filter personal comic lists';
      await tester.pumpWidget(_host(const KeywordBlockingSettings()));
      final toggle = find.descendant(
        of: find.widgetWithText(ListTile, label),
        matching: find.byType(Switch),
      );
      expect(tester.widget<Switch>(toggle).value, isFalse);
      await tester.tap(toggle);
      await _flush(tester, appdata.saveData(false));
      expect(_saved(root)[KeywordPreferences.filterPersonalLists.key], isTrue);

      await tester.pumpWidget(
        _host(const KeywordBlockingSettings(comments: true)),
      );
      expect(find.text(label), findsNothing);
      expect(find.text('comment'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'favorite display save survives removal and holds the window open',
    (tester) async {
      final root = _prepare();
      _mockWindow();
      var showing = true;
      var exits = 0;
      late StateSetter update;
      await tester.pumpWidget(
        MaterialApp(
          builder: (_, child) => WindowFrame(child!, onExit: () => exits++),
          home: StatefulBuilder(
            builder: (_, setState) {
              update = setState;
              return Scaffold(
                body: showing
                    ? const Center(child: FavoriteDisplayButton())
                    : const Text('Removed'),
              );
            },
          ),
        ),
      );
      await tester.tap(find.byTooltip('Favorite display mode'));
      await tester.pumpAndSettle();
      final release = Completer<void>();
      final exclusive = AppDataOperations.instance.run(() => release.future);
      await tester.tap(find.text('Gallery'));
      update(() => showing = false);
      await tester.pumpAndSettle();
      (tester.state(find.byType(WindowFrame)) as WindowListener)
          .onWindowClose();
      await tester.pump();
      expect(exits, 0);
      release.complete();
      await _flush(tester, Future.wait([exclusive, appdata.saveData(false)]));
      for (var i = 0; i < 20 && exits == 0; i++) {
        await tester.pump(const Duration(milliseconds: 10));
      }
      expect(exits, 1);
      expect(_saved(root)[FavoritePreferences.displayMode.key], 'gallery');
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'keyword dialog and pending status fit a narrow dark large-text layout',
    (tester) async {
      _prepare();
      tester.view.physicalSize = const Size(375, 740);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(1.8)),
            child: child!,
          ),
          home: const Scaffold(body: KeywordBlockingSettings(comments: true)),
        ),
      );
      expect(tester.takeException(), isNull);
      await _openAdd(tester);
      await tester.enterText(find.byType(TextField), 'large text');
      final release = Completer<void>();
      final exclusive = AppDataOperations.instance.run(() => release.future);
      await tester.tap(find.widgetWithText(FilledButton, 'Add'));
      await tester.pump();
      final layoutFailure = tester.takeException();
      release.complete();
      await _flush(tester, Future.wait([exclusive, appdata.saveData(false)]));
      await tester.pumpAndSettle();
      expect(layoutFailure, isNull);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  for (final comments in [false, true]) {
    final key = comments ? 'blockedCommentWords' : 'blockedWords';
    testWidgets(
      'keyword deletion follows the word after queued reordering: $key',
      (tester) async {
        final root = _prepare();
        appdata.settings[key] = ['alpha', 'beta', 'alpha'];
        await tester.pumpWidget(
          _host(KeywordBlockingSettings(comments: comments)),
        );
        final remove = tester
            .widget<IconButton>(
              find.descendant(
                of: find.widgetWithText(ListTile, 'alpha').first,
                matching: find.byType(IconButton),
              ),
            )
            .onPressed!;
        final release = Completer<void>();
        final exclusive = AppDataOperations.instance.run(() => release.future);
        final earlier = appdata.updateSettings((draft) {
          (draft[key] as List).insert(0, 'earlier');
        });
        remove();
        await tester.pump();
        expect(appdata.settings[key], ['alpha', 'beta', 'alpha']);
        release.complete();
        await _flush(
          tester,
          Future.wait([exclusive, earlier, appdata.saveData(false)]),
        );
        expect(_saved(root)[key], ['earlier', 'beta']);
        expect(
          _saved(root)[comments ? 'blockedWords' : 'blockedCommentWords'],
          comments ? ['alpha', 'beta'] : ['comment'],
        );
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );

    testWidgets('keyword add checks duplicates and merges queued edits: $key', (
      tester,
    ) async {
      final root = _prepare();
      await tester.pumpWidget(
        _host(KeywordBlockingSettings(comments: comments)),
      );
      await _openAdd(tester);
      await tester.enterText(
        find.byType(TextField),
        comments ? 'comment' : 'alpha',
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Add'));
      await tester.pump();
      expect(find.text('Keyword already exists'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'new keyword');
      final release = Completer<void>();
      final exclusive = AppDataOperations.instance.run(() => release.future);
      final earlier = appdata.updateSettings((draft) {
        (draft[key] as List).add('concurrent');
      });
      await tester.tap(find.widgetWithText(FilledButton, 'Add'));
      await tester.pump();
      expect(find.byType(TextField), findsOneWidget);
      expect(appdata.settings[key], comments ? ['comment'] : ['alpha', 'beta']);
      release.complete();
      await _flush(
        tester,
        Future.wait([exclusive, earlier, appdata.saveData(false)]),
      );
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsNothing);
      expect(_saved(root)[key], [
        ...(comments ? ['comment'] : ['alpha', 'beta']),
        'concurrent',
        'new keyword',
      ]);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  for (final comments in [false, true]) {
    testWidgets(
      'editor delete persists the ${comments ? 'comment' : 'comic'} rule and its options',
      (tester) async {
        final root = _prepare();
        final wordsKey = comments ? 'blockedCommentWords' : 'blockedWords';
        final optionsKey = comments
            ? 'blockedCommentWordRules'
            : 'blockedWordRules';
        appdata.settings[wordsKey] = ['alpha', 'keep'];
        appdata.settings[optionsKey] = <String, String>{
          'alpha': 'wholeWord:insensitive',
          'keep': 'contains:insensitive',
        };
        await tester.pumpWidget(
          _host(KeywordBlockingSettings(comments: comments)),
        );
        await tester.tap(find.widgetWithText(ListTile, 'alpha'));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('keyword-rule-delete')),
          findsOneWidget,
        );
        await tester.tap(find.byKey(const ValueKey('keyword-rule-delete')));
        await tester.pumpAndSettle();
        expect(find.text('Delete rule'.tl), findsOneWidget);
        await tester.tap(find.widgetWithText(TextButton, 'Cancel'.tl));
        await tester.pumpAndSettle();
        expect(find.byType(KeywordRuleEditor), findsOneWidget);
        expect(appdata.settings[wordsKey], ['alpha', 'keep']);
        await tester.tap(find.byKey(const ValueKey('keyword-rule-delete')));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('keyword-rule-delete-confirm')),
        );
        await _flush(tester, appdata.saveData(false));
        await tester.pumpAndSettle();
        expect(find.byType(KeywordRuleEditor), findsNothing);
        expect(_saved(root)[wordsKey], ['keep']);
        expect(_saved(root)[optionsKey], {'keep': 'contains:insensitive'});
        expect(
          _saved(root)[comments ? 'blockedWords' : 'blockedCommentWords'],
          comments ? ['alpha', 'beta'] : ['comment'],
        );
        expect(find.text('alpha'), findsNothing);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  for (final deleted in [false, true]) {
    testWidgets('editor delete keeps a stale dialog open: deleted=$deleted', (
      tester,
    ) async {
      final root = _prepare();
      appdata.settings['blockedWords'] = ['alpha', 'keep'];
      appdata.settings['blockedWordRules'] = <String, String>{
        'alpha': 'contains:insensitive',
        'keep': 'contains:insensitive',
      };
      await tester.pumpWidget(_host(const KeywordBlockingSettings()));
      await tester.tap(find.widgetWithText(ListTile, 'alpha'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('keyword-rule-delete')));
      await tester.pumpAndSettle();
      if (deleted) {
        appdata.settings['blockedWords'] = ['keep'];
        appdata.settings['blockedWordRules'] = <String, String>{
          'keep': 'contains:insensitive',
        };
      } else {
        appdata.settings['blockedWordRules'] = <String, String>{
          'alpha': 'wholeWord:sensitive',
          'keep': 'contains:insensitive',
        };
      }
      await tester.tap(
        find.byKey(const ValueKey('keyword-rule-delete-confirm')),
      );
      await _flush(tester, appdata.saveData(false));
      expect(find.byType(KeywordRuleEditor), findsOneWidget);
      expect(
        find.text('The rule changed. Close and reopen the editor.'.tl),
        findsOneWidget,
      );
      expect(
        _saved(root)['blockedWords'],
        deleted ? ['keep'] : ['alpha', 'keep'],
      );
      expect(
        _saved(root)['blockedWordRules'],
        deleted
            ? <String, String>{'keep': 'contains:insensitive'}
            : <String, String>{
                'alpha': 'wholeWord:sensitive',
                'keep': 'contains:insensitive',
              },
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets(
    'editor delete and confirmation stay usable on a narrow large-text screen',
    (tester) async {
      _prepare();
      tester.view.physicalSize = const Size(375, 740);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: const TextScaler.linear(1.8),
              disableAnimations: true,
            ),
            child: child!,
          ),
          home: const Scaffold(body: KeywordBlockingSettings(comments: true)),
        ),
      );
      await tester.tap(find.widgetWithText(ListTile, 'comment'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('keyword-rule-delete')).hitTestable(),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('keyword-rule-delete')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('keyword-rule-delete-confirm')).hitTestable(),
        findsOneWidget,
      );
      expect(
        find.widgetWithText(TextButton, 'Cancel'.tl).hitTestable(),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'window owns a pending editor delete after its dialog route is removed',
    (tester) async {
      final root = _prepare();
      _mockWindow();
      var exits = 0;
      final navigator = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: navigator,
          builder: (_, child) => WindowFrame(child!, onExit: () => exits++),
          home: const Scaffold(body: KeywordBlockingSettings()),
        ),
      );
      await tester.tap(find.widgetWithText(ListTile, 'alpha'));
      await tester.pumpAndSettle();
      final route = ModalRoute.of(
        tester.element(find.byKey(const ValueKey('keyword-rule-delete'))),
      )!;
      await tester.tap(find.byKey(const ValueKey('keyword-rule-delete')));
      await tester.pumpAndSettle();
      final release = Completer<void>();
      addTearDown(() {
        if (!release.isCompleted) release.complete();
      });
      final exclusive = AppDataOperations.instance.run(() => release.future);
      await tester.tap(
        find.byKey(const ValueKey('keyword-rule-delete-confirm')),
      );
      await tester.pump();
      navigator.currentState!.removeRoute(route);
      await tester.pumpAndSettle();
      (tester.state(find.byType(WindowFrame)) as WindowListener)
          .onWindowClose();
      await tester.pump();
      expect(exits, 0);
      release.complete();
      await _flush(tester, Future.wait([exclusive, appdata.saveData(false)]));
      for (var i = 0; i < 20 && exits == 0; i++) {
        await tester.pump(const Duration(milliseconds: 10));
      }
      expect(exits, 1);
      expect(_saved(root)['blockedWords'], ['beta']);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('failed keyword save retries without appending the word twice', (
    tester,
  ) async {
    final root = _prepare();
    await tester.pumpWidget(_host(const KeywordBlockingSettings()));
    await _openAdd(tester);
    await tester.enterText(find.byType(TextField), 'retained');
    final blocked = Directory('${root.path}/appdata.json')..createSync();
    await tester.tap(find.widgetWithText(FilledButton, 'Add'));
    for (var i = 0; i < 500 && find.text('Retry').evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    expect(find.text('Retry'), findsOneWidget);
    expect(tester.widget<TextField>(find.byType(TextField)).enabled, isFalse);
    expect(appdata.settings['blockedWords'], ['alpha', 'beta', 'retained']);
    blocked.deleteSync();
    await tester.tap(find.text('Retry'));
    await _flush(tester, appdata.saveData(false));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsNothing);
    expect(_saved(root)['blockedWords'], ['alpha', 'beta', 'retained']);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'keyword popup back waits for deletion and preserves the home route',
    (tester) async {
      _prepare();
      await tester.pumpWidget(
        _host(
          Builder(
            builder: (context) => TextButton(
              onPressed: () =>
                  showPopUpWidget(context, const KeywordBlockingSettings()),
              child: const Text('Open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      final release = Completer<void>();
      final exclusive = AppDataOperations.instance.run(() => release.future);
      await tester.tap(
        find.descendant(
          of: find.widgetWithText(ListTile, 'alpha'),
          matching: find.byType(IconButton),
        ),
      );
      await tester.binding.handlePopRoute();
      await tester.pump();
      expect(find.text('Keyword blocking'), findsOneWidget);
      release.complete();
      await _flush(tester, Future.wait([exclusive, appdata.saveData(false)]));
      await tester.pumpAndSettle();
      expect(find.text('Keyword blocking'), findsNothing);
      expect(find.text('Open'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'window owns keyword add after its dialog route is forcibly removed',
    (tester) async {
      final root = _prepare();
      _mockWindow();
      var exits = 0;
      final navigator = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: navigator,
          builder: (_, child) => WindowFrame(child!, onExit: () => exits++),
          home: const Scaffold(body: KeywordBlockingSettings()),
        ),
      );
      await _openAdd(tester);
      await tester.enterText(find.byType(TextField), 'detached');
      final route = ModalRoute.of(tester.element(find.byType(TextField)))!;
      final release = Completer<void>();
      final exclusive = AppDataOperations.instance.run(() => release.future);
      await tester.tap(find.widgetWithText(FilledButton, 'Add'));
      navigator.currentState!.removeRoute(route);
      await tester.pumpAndSettle();
      (tester.state(find.byType(WindowFrame)) as WindowListener)
          .onWindowClose();
      await tester.pump();
      expect(exits, 0);
      release.complete();
      await _flush(tester, Future.wait([exclusive, appdata.saveData(false)]));
      for (var i = 0; i < 20 && exits == 0; i++) {
        await tester.pump(const Duration(milliseconds: 10));
      }
      expect(exits, 1);
      expect(_saved(root)['blockedWords'], ['alpha', 'beta', 'detached']);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'history gallery saves its own columns and restores the original view',
    (tester) async {
      final root = _prepare();
      final manager = HistoryManager.create();
      addTearDown(manager.close);
      await tester.runAsync(manager.init);
      appdata.settings['comicDisplayMode'] = 'brief';
      appdata.settings[FavoritePreferences.displayMode.key] = 'gallery';
      appdata.settings[FavoritePreferences.galleryColumns.key] = 2;
      SliverGridDelegateWithComics layout() =>
          tester
                  .widget<SliverGrid>(
                    find.byType(SliverGrid, skipOffstage: false),
                  )
                  .gridDelegate
              as SliverGridDelegateWithComics;
      Future<void> choose(String label) async {
        await tester.tap(find.byTooltip('History display mode'));
        await tester.pumpAndSettle();
        await tester.tap(find.text(label));
        await _flush(tester, appdata.saveData(false));
        await tester.pumpAndSettle();
      }

      await tester.pumpWidget(MaterialApp(home: HistoryPage(manager: manager)));
      expect(layout().galleryColumns, isNull);
      expect(layout().useBriefMode, isTrue);
      expect(layout().forceDetailed, isFalse);
      await choose('Gallery');
      expect(layout().galleryColumns, 0);
      await choose('Up to 4 columns');
      expect(layout().galleryColumns, 4);
      final saved = _saved(root);
      expect(saved[HistoryPreferences.displayMode.key], 'gallery');
      expect(saved[HistoryPreferences.galleryColumns.key], 4);
      expect(saved[FavoritePreferences.displayMode.key], 'gallery');
      expect(saved[FavoritePreferences.galleryColumns.key], 2);
      await choose('Default view');
      expect(layout().galleryColumns, isNull);
      expect(layout().forceDetailed, isFalse);
      expect(_saved(root)[HistoryPreferences.displayMode.key], 'default');
      await choose('Gallery');
      expect(layout().galleryColumns, 4);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('favorite display menu saves mode and columns after admission', (
    tester,
  ) async {
    final root = _prepare();
    await tester.pumpWidget(
      _host(const Center(child: FavoriteDisplayButton())),
    );
    await tester.tap(find.byTooltip('Favorite display mode'));
    await tester.pumpAndSettle();
    final release = Completer<void>();
    final exclusive = AppDataOperations.instance.run(() => release.future);
    await tester.tap(find.text('Gallery'));
    await tester.pump();
    expect(appdata.settings[FavoritePreferences.displayMode.key], 'list');
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    release.complete();
    await _flush(tester, Future.wait([exclusive, appdata.saveData(false)]));
    await tester.pumpAndSettle();
    expect(_saved(root)[FavoritePreferences.displayMode.key], 'gallery');
    await tester.tap(find.byTooltip('Favorite display mode'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('4 columns'));
    await _flush(tester, appdata.saveData(false));
    await tester.pumpAndSettle();
    expect(_saved(root)[FavoritePreferences.galleryColumns.key], 4);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'favorite display ignores a menu selection after its owner is removed',
    (tester) async {
      _prepare();
      var showing = true;
      late StateSetter update;
      await tester.pumpWidget(
        _host(
          StatefulBuilder(
            builder: (_, setState) {
              update = setState;
              return showing
                  ? const Center(child: FavoriteDisplayButton())
                  : const Text('Removed');
            },
          ),
        ),
      );
      await tester.tap(find.byTooltip('Favorite display mode'));
      await tester.pumpAndSettle();
      update(() => showing = false);
      await tester.pump();
      await tester.tap(find.text('Gallery'));
      await tester.pumpAndSettle();
      await _flush(tester, appdata.saveData(false));
      expect(appdata.settings[FavoritePreferences.displayMode.key], 'list');
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'favorite display reports persistence failure and retries in the same button',
    (tester) async {
      final root = _prepare();
      await tester.pumpWidget(
        _host(const Center(child: FavoriteDisplayButton())),
      );
      final blocked = Directory('${root.path}/appdata.json')..createSync();
      await tester.tap(find.byTooltip('Favorite display mode'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Gallery'));
      for (
        var i = 0;
        i < 500 && find.byTooltip('Retry').evaluate().isEmpty;
        i++
      ) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump();
      }
      expect(find.byTooltip('Retry'), findsOneWidget);
      blocked.deleteSync();
      await tester.tap(find.byTooltip('Retry'));
      await _flush(tester, appdata.saveData(false));
      expect(_saved(root)[FavoritePreferences.displayMode.key], 'gallery');
      expect(find.byTooltip('Retry'), findsNothing);
      expect(find.byTooltip('Favorite display mode'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}

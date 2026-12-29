import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show SemanticsAction;

import 'package:flex_seed_scheme/flex_seed_scheme.dart';
import 'package:dio/dio.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera_next/app_shell/main_page.dart';
import 'package:venera_next/components/message.dart';
import 'package:venera_next/components/appbar.dart';
import 'package:venera_next/components/settings_save_state.dart';
import 'package:venera_next/components/tv_navigation.dart';
import 'package:venera_next/features/discovery/categories_page.dart';
import 'package:venera_next/features/comic_source/comic_source.dart';
import 'package:venera_next/features/comic_source/source_repositories.dart';
import 'package:venera_next/components/discovery_options.dart';
import 'package:venera_next/routing/discovery_catalog.dart';
import 'package:venera_next/routing/discovery_management.dart';
import 'package:venera_next/components/discovery_picker.dart';
import 'package:venera_next/features/discovery/explore_page.dart';
import 'package:venera_next/features/favorites/favorites_page.dart';
import 'package:venera_next/features/favorites/favorites_scope.dart';
import 'package:venera_next/features/search/search_page.dart';
import 'package:venera_next/features/search/aggregated_search_page.dart';
import 'package:venera_next/features/search/search_result_page.dart';
import 'package:venera_next/components/select.dart';
import 'package:venera_next/foundation/app.dart';
import 'package:venera_next/foundation/app_data_operations.dart';
import 'package:venera_next/foundation/app_locale.dart';
import 'package:venera_next/foundation/discovery_switching.dart';
import 'package:venera_next/foundation/appdata.dart';
import 'package:venera_next/foundation/harmonyos.dart';
import 'package:venera_next/foundation/translations.dart';
import 'package:venera_next/routing/app_navigation.dart';

import '../../support/discovery_fixture.dart';
import '../../support/ui_regression_capture.dart';

Widget _host(
  DiscoveryFixture fixture, {
  Widget? page,
  GlobalKey? boundary,
  Brightness brightness = Brightness.light,
  double scale = 1,
  bool reducedMotion = false,
}) => RepaintBoundary(
  key: boundary,
  child: FavoritesScope(
    manager: fixture.favorites,
    child: MaterialApp(
      navigatorKey: appNavigation.rootNavigatorKey,
      debugShowCheckedModeBanner: false,
      locale: appLocale,
      supportedLocales: const [
        Locale('zh', 'CN'),
        Locale('zh', 'TW'),
        Locale('en', 'US'),
        Locale('de', 'DE'),
        Locale('ja', 'JP'),
      ],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: ThemeData(
        fontFamily: uiRegressionFont,
        colorScheme: SeedColorScheme.fromSeeds(
          primaryKey: Colors.blue,
          brightness: brightness,
          tones: FlexTones.vividBackground(brightness),
        ),
      ),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: TextScaler.linear(scale),
          disableAnimations: reducedMotion,
        ),
        child: child!,
      ),
      home: OverlayWidget(Scaffold(body: page ?? const MainPage())),
    ),
  ),
);

Future<void> _settle(WidgetTester tester) async {
  await tester.pumpAndSettle();
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 30)),
  );
  await tester.pumpAndSettle();
}

Future<void> _flush(WidgetTester tester, Future<void> work) async {
  var finished = false;
  Object? error;
  work.then(
    (_) => finished = true,
    onError: (Object value) {
      error = value;
      finished = true;
    },
  );
  for (var i = 0; i < 500 && !finished; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump();
  }
  expect(finished, isTrue);
  expect(error, isNull);
  await _settle(tester);
}

Future<void> _choose(WidgetTester tester, String query) async {
  await tester.tap(find.byType(DiscoveryPickerButton).first);
  await _settle(tester);
  final filter = find.descendant(
    of: find.byType(DiscoveryPickerList),
    matching: find.byType(TextField),
  );
  if (filter.evaluate().isNotEmpty) await tester.enterText(filter, query);
  await _settle(tester);
  final title = find.descendant(
    of: find.byType(DiscoveryPickerList),
    matching: find.text(query),
  );
  await tester.tap(title.last);
  await _settle(tester);
}

void _size(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  App.dataPath = Directory.systemTemp.path;
  App.cachePath = Directory.systemTemp.path;
  setUpAll(() async {
    await AppTranslation.init();
    await loadUiRegressionFonts();
  });
  tearDown(() => HarmonyOS.debugIsCurrent = null);

  testWidgets(
    'catalog retains multiple exploration pages and legacy enabled order',
    (tester) async {
      final fixture = DiscoveryFixture();
      await fixture.prepare(tester, count: 3);
      expect(discoveryCatalog(DiscoverySection.explore), hasLength(4));
      appdata.settings['explore_pages'] = [
        'missing',
        '公共画册 · 新上架',
        '公共画册 · 推荐',
        '公共画册 · 推荐',
      ];
      expect(
        enabledDiscoveryItems(DiscoverySection.explore).map((item) => item.id),
        ['公共画册 · 新上架', '公共画册 · 推荐'],
      );
      expect(appdata.settings['explore_pages'], [
        'missing',
        '公共画册 · 新上架',
        '公共画册 · 推荐',
        '公共画册 · 推荐',
      ]);
      expect(
        enabledDiscoveryItems(DiscoverySection.explore).first.subtitle,
        '公共画册',
      );
    },
  );

  testWidgets(
    'far selection, reorder, scroll restoration and removing the current page',
    (tester) async {
      final fixture = DiscoveryFixture();
      await fixture.prepare(tester);
      _size(tester, const Size(375, 812));
      await tester.pumpWidget(_host(fixture));
      await _settle(tester);
      final initial = Map.of(fixture.loads);
      await tester.tap(find.byType(DiscoveryPickerButton));
      await _settle(tester);
      expect(
        fixture.loads,
        initial,
        reason: 'Opening the selector must not fetch every source',
      );
      await tester.enterText(
        find.descendant(
          of: find.byType(DiscoveryPickerList),
          matching: find.byType(TextField),
        ),
        'no such source',
      );
      await tester.pump();
      expect(find.text('No matching pages or sources'), findsOneWidget);
      await tester.enterText(
        find.descendant(
          of: find.byType(DiscoveryPickerList),
          matching: find.byType(TextField),
        ),
        '示例源 32 · 推荐',
      );
      await _settle(tester);
      await tester.tap(find.text('示例源 32 · 推荐').last);
      await _settle(tester);
      expect(
        tester
            .widget<DiscoveryPickerButton>(find.byType(DiscoveryPickerButton))
            .current,
        '示例源 32 · 推荐',
      );
      final content = find
          .descendant(
            of: find.byType(ExplorePage),
            matching: find.byType(Scrollable),
          )
          .last;
      final position = tester.state<ScrollableState>(content).position;
      position.jumpTo(180);
      await _settle(tester);
      appdata.settings['explore_pages'] = [
        '示例源 32 · 推荐',
        '公共画册 · 推荐',
        '公共画册 · 新上架',
      ];
      await _settle(tester);
      expect(
        tester
            .widget<DiscoveryPickerButton>(find.byType(DiscoveryPickerButton))
            .current,
        '示例源 32 · 推荐',
      );
      await _choose(tester, '公共画册 · 推荐');
      await _choose(tester, '示例源 32 · 推荐');
      final restored = tester
          .state<ScrollableState>(
            find
                .descendant(
                  of: find.byType(ExplorePage),
                  matching: find.byType(Scrollable),
                )
                .last,
          )
          .position;
      expect(restored.pixels, closeTo(180, 1));
      appdata.settings['explore_pages'] = ['公共画册 · 推荐', '公共画册 · 新上架'];
      await _settle(tester);
      expect(
        tester
            .widget<DiscoveryPickerButton>(find.byType(DiscoveryPickerButton))
            .current,
        '公共画册 · 推荐',
      );
      appdata.settings['explore_pages'] = <String>[];
      await _settle(tester);
      expect(find.byType(DiscoveryManageButton), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'management saves independent sections while admission is blocked and closes after writes',
    (tester) async {
      final fixture = DiscoveryFixture();
      await fixture.prepare(tester, count: 3);
      _size(tester, const Size(375, 812));
      await tester.pumpWidget(_host(fixture));
      await _settle(tester);
      await tester.tap(find.byType(DiscoveryManageButton));
      await _settle(tester);
      final gate = Completer<void>();
      addTearDown(() {
        if (!gate.isCompleted) gate.complete();
      });
      final exclusive = AppDataOperations.instance.run(() => gate.future);
      await tester.tap(find.byTooltip('Hide').first);
      await tester.pump();
      await tester.tap(find.text('Search').last);
      await tester.pump();
      await tester.tap(find.byTooltip('Hide').first);
      await tester.pump();
      expect(appdata.settings['searchSources'], hasLength(3));
      expect(appdata.settings['explore_pages'], hasLength(4));
      final owner = tester.state<SettingsSaveState>(
        find.byType(DiscoveryManagementPanel),
      );
      owner.leaveSettings();
      await tester.pump();
      expect(find.byType(DiscoveryManagementPanel), findsOneWidget);
      gate.complete();
      await _flush(
        tester,
        Future.wait([exclusive, owner.waitForSettingsSave()]),
      );
      expect(appdata.settings['searchSources'], ['preview-1', 'preview-2']);
      expect(appdata.settings['explore_pages'], [
        '公共画册 · 新上架',
        '示例源 02 · 推荐',
        '示例源 03 · 推荐',
      ]);
      expect(appdata.settings['categories'], [
        'preview-0',
        'preview-1',
        'preview-2',
      ]);
      final stored =
          jsonDecode(
                File('${fixture.root.path}/appdata.json').readAsStringSync(),
              )['settings']
              as Map;
      expect(stored['searchSources'], ['preview-1', 'preview-2']);
      expect(find.byType(DiscoveryManagementPanel), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'installed search order can be changed without enabling hidden sources',
    (tester) async {
      final fixture = DiscoveryFixture();
      await fixture.prepare(tester, count: 3);
      final manager = ComicSourceManager();
      for (final source in fixture.sources) {
        manager.add(source);
      }
      final queue = SourceInstallations(
        manager: manager,
        repositories: SourceRepositories.instance,
        createClient: Dio.new,
      );
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(() async {
          await queue.closeAndWait();
          await manager.closeAndWait();
        });
      });
      _size(tester, const Size(430, 932));
      appdata.settings['searchSources'] = ['preview-2', 'preview-0'];
      await tester.pumpWidget(
        _host(
          fixture,
          page: SourceInstallationsScope(
            queue: queue,
            child: const ComicSourcePage(),
          ),
        ),
      );
      await _settle(tester);
      double y(String name) => tester.getTopLeft(find.text(name)).dy;
      expect(y('示例源 03'), lessThan(y('示例源 02')));
      expect(y('示例源 02'), lessThan(y('公共画册')));
      await tester.tap(find.byTooltip('Manage and sort'));
      await _settle(tester);
      final panel = find.byType(DiscoveryManagementPanel);
      expect(
        tester.widget<DiscoveryManagementPanel>(panel).initialSection,
        DiscoverySection.search,
      );
      await tester.tap(find.byTooltip('Reorder').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Move down'));
      final owner = tester.state<SettingsSaveState>(panel);
      await _flush(tester, owner.waitForSettingsSave());
      await _flush(tester, owner.leaveSettings());
      expect(appdata.settings['searchSources'], ['preview-0', 'preview-2']);
      final stored = jsonDecode(
        File('${fixture.root.path}/appdata.json').readAsStringSync(),
      )['settings'];
      expect(stored['searchSources'], ['preview-0', 'preview-2']);
      await tester.pumpWidget(_host(fixture, page: const SearchPage()));
      await _settle(tester);
      await tester.pumpWidget(
        _host(
          fixture,
          page: SourceInstallationsScope(
            queue: queue,
            child: const ComicSourcePage(),
          ),
        ),
      );
      await _settle(tester);
      expect(y('公共画册'), lessThan(y('示例源 02')));
      expect(y('示例源 02'), lessThan(y('示例源 03')));
      expect(fixture.searches, isEmpty);
    },
  );

  testWidgets('cross-source search uses the edited title and enabled order', (
    tester,
  ) async {
    final fixture = DiscoveryFixture();
    await fixture.prepare(tester, count: 3);
    _size(tester, const Size(375, 812));
    appdata.settings['searchSources'] = ['preview-0'];
    await tester.pumpWidget(
      _host(
        fixture,
        page: const CrossSourceSearchButton(
          title: '  春日车票  ',
          sourceKey: 'preview-0',
        ),
      ),
    );
    await _settle(tester);
    expect(find.text('Search across sources'), findsNothing);
    appdata.settings['searchSources'] = [
      'preview-2',
      'gone',
      'preview-0',
      'preview-2',
    ];
    await _settle(tester);
    expect(fixture.searches, isEmpty);
    await tester.tap(find.text('Search across sources'));
    await _settle(tester);
    expect(find.byType(AggregatedSearchPage), findsOneWidget);
    expect(fixture.searches, [('preview-2', '春日车票'), ('preview-0', '春日车票')]);
    await tester.enterText(find.byType(TextField), ' 别名 ');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await _settle(tester);
    expect(fixture.searches.skip(2), [
      ('preview-2', '别名'),
      ('preview-0', '别名'),
    ]);
    await tester.pageBack();
    await _settle(tester);
    expect(find.text('Search across sources'), findsOneWidget);
  });

  testWidgets(
    'a slow or failing source cannot replace a newer aggregate query',
    (tester) async {
      final fixture = DiscoveryFixture();
      await fixture.prepare(tester, count: 2);
      _size(tester, const Size(375, 812));
      final slow = Completer<void>();
      fixture.beforeSearch = (key, keyword) async {
        if (key == 'preview-0') {
          if (keyword == 'first') return slow.future;
          throw StateError('Offline source');
        }
      };
      await tester.pumpWidget(
        _host(fixture, page: const AggregatedSearchPage(keyword: 'first')),
      );
      await tester.pump();
      await tester.enterText(find.byType(TextField), 'second');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pump();
      slow.complete();
      await _settle(tester);
      expect(find.text('Unknown error'), findsOneWidget);
      expect(fixture.searches.last, ('preview-1', 'second'));
      expect(find.text('春日车票'), findsWidgets);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'result source picker follows search order and switches sources',
    (tester) async {
      final fixture = DiscoveryFixture();
      await fixture.prepare(tester, count: 3);
      _size(tester, const Size(375, 812));
      appdata.settings['searchSources'] = [
        'preview-2',
        'gone',
        'preview-0',
        'preview-2',
      ];
      await tester.pumpWidget(
        _host(
          fixture,
          page: const SearchResultPage(text: 'test', sourceKey: 'preview-0'),
        ),
      );
      // Drain the initial search history write while the test clock is active.
      await _flush(tester, appdata.saveData(false));
      await tester.tap(find.byIcon(Icons.tune));
      await _settle(tester);
      final choices = find
          .ancestor(of: find.text('示例源 03'), matching: find.byType(Wrap))
          .first;
      expect(
        tester
            .widgetList<OptionChip>(
              find.descendant(of: choices, matching: find.byType(OptionChip)),
            )
            .map((c) => c.text),
        ['示例源 03', '公共画册'],
      );
      await tester.tap(find.text('示例源 03'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Confirm'));
      await _settle(tester);
      expect(fixture.searches.last, ('preview-2', 'test'));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'switching result source keeps the previous result in the back stack',
    (tester) async {
      final fixture = DiscoveryFixture();
      await fixture.prepare(tester, count: 2);
      _size(tester, const Size(375, 812));
      appdata.settings['searchSources'] = ['preview-0', 'preview-1'];
      await tester.pumpWidget(
        _host(
          fixture,
          page: const SearchResultPage(text: 'test', sourceKey: 'preview-0'),
        ),
      );
      await _flush(tester, appdata.saveData(false));
      expect(fixture.searches, [('preview-0', 'test')]);

      await tester.tap(find.byIcon(Icons.tune));
      await _settle(tester);
      await tester.tap(find.text('示例源 02'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Confirm'));
      await _settle(tester);
      expect(fixture.searches, [('preview-0', 'test'), ('preview-1', 'test')]);

      await tester.pageBack();
      await _settle(tester);
      expect(
        fixture.searches,
        [('preview-0', 'test'), ('preview-1', 'test')],
        reason: 'Returning from a switched source must not start a new search',
      );

      await tester.tap(find.byIcon(Icons.tune));
      await _settle(tester);
      final selected = tester
          .widgetList<OptionChip>(find.byType(OptionChip))
          .where((chip) => chip.isSelected)
          .map((chip) => chip.text)
          .toList();
      expect(selected, contains('公共画册'));
      expect(selected, isNot(contains('示例源 02')));
      await tester.binding.handlePopRoute();
      await tester.pump(const Duration(milliseconds: 350));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('switching source uses edits made before opening filters', (
    tester,
  ) async {
    final fixture = DiscoveryFixture();
    await fixture.prepare(tester, count: 2);
    _size(tester, const Size(375, 812));
    await tester.pumpWidget(
      _host(
        fixture,
        page: const SearchResultPage(text: 'first', sourceKey: 'preview-0'),
      ),
    );
    await _flush(tester, appdata.saveData(false));
    await tester.enterText(find.byType(TextField), 'edited');
    await tester.tap(find.byIcon(Icons.tune));
    await _settle(tester);
    await tester.tap(find.text('示例源 02'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Confirm'));
    await _settle(tester);
    expect(fixture.searches.last, ('preview-1', 'edited'));
    await tester.pageBack();
    await _settle(tester);
    expect(fixture.searches, [('preview-0', 'first'), ('preview-1', 'edited')]);
    expect(find.text('edited'), findsOneWidget);
  });

  for (final query in ['test', 'test language:english']) {
    testWidgets('switching sources carries only the entered query: $query', (
      tester,
    ) async {
      final fixture = DiscoveryFixture();
      await fixture.prepare(tester, count: 2, firstKey: 'nhentai');
      _size(tester, const Size(375, 812));
      appdata.settings['autoAddLanguageFilter'] = 'chinese';
      await tester.pumpWidget(
        _host(
          fixture,
          page: SearchResultPage(text: query, sourceKey: 'nhentai'),
        ),
      );
      await _flush(tester, appdata.saveData(false));
      expect(
        fixture.searches.single.$2,
        query == 'test' ? 'test language:chinese' : query,
      );
      await tester.tap(find.byIcon(Icons.tune));
      await _settle(tester);
      await tester.tap(find.text('示例源 02'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Confirm'));
      await _settle(tester);
      expect(fixture.searches.last, ('preview-1', query));
    });
  }

  testWidgets('result filters commit together once and survive reopening', (
    tester,
  ) async {
    final fixture = DiscoveryFixture();
    await fixture.prepare(tester, count: 1);
    _size(tester, const Size(390, 850));
    fixture.sources.first.searchPageData!.searchOptions!.addAll([
      SearchOptions(
        LinkedHashMap.of({'a': 'Art', 'b': 'Travel'}),
        'Topics',
        'multi-select',
        '[]',
      ),
      SearchOptions(
        LinkedHashMap.of({'all': 'Any', 'ja': 'Japanese'}),
        'Language',
        'dropdown',
        'all',
      ),
    ]);
    await tester.pumpWidget(
      _host(
        fixture,
        page: const SearchResultPage(text: 'test', sourceKey: 'preview-0'),
      ),
    );
    await _flush(tester, appdata.saveData(false));
    await tester.tap(find.byIcon(Icons.tune));
    await _settle(tester);
    for (final label in ['已完结', 'Art', 'Travel', 'Any', 'Japanese']) {
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }
    const initial = ['all', '[]', 'all'];
    const selected = ['finished', '["a","b"]', 'ja'];
    expect(fixture.searchOptions, [initial]);
    await tester.tap(find.text('Confirm'));
    await _settle(tester);
    expect(fixture.searchOptions, [initial, selected]);
    await tester.tap(find.byIcon(Icons.tune));
    await _settle(tester);
    expect(
      tester
          .widgetList<SearchOptionWidget>(find.byType(SearchOptionWidget))
          .map((w) => w.value),
      selected,
    );
    await tester.tap(find.text('Confirm'));
    await _settle(tester);
    expect(fixture.searchOptions, [initial, selected]);
  });

  testWidgets(
    'single source search submits and remembers the exact tag input',
    (tester) async {
      final fixture = DiscoveryFixture();
      await fixture.prepare(tester, count: 1);
      _size(tester, const Size(390, 850));
      fixture.sources.single.searchPageData!.searchOptions!.add(
        SearchOptions(LinkedHashMap(), 'Tags', 'tag-input', 'initial', 'tags'),
      );
      appdata.settings['defaultSearchTarget'] = 'preview-0';
      await tester.pumpWidget(_host(fixture, page: const SearchPage()));
      await _settle(tester);
      const tags = '  a:日 文 -tag  ';
      await tester.enterText(
        find.descendant(
          of: find.byType(SearchOptionWidget),
          matching: find.byType(TextField),
        ),
        tags,
      );
      await tester.enterText(
        find.descendant(
          of: find.byType(SliverSearchBar),
          matching: find.byType(TextField),
        ),
        'test',
      );
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await _settle(tester);
      await _flush(tester, appdata.saveData(false));
      expect(fixture.searchOptions.single, ['all', tags]);
      final stored = jsonDecode(
        File('${fixture.root.path}/implicitData.json').readAsStringSync(),
      );
      expect(stored['searchTagFilters'], {
        'preview-0': {'tags': tags},
      });
    },
  );

  testWidgets(
    'tag filters persist only confirmed edits and stay with their source',
    (tester) async {
      final fixture = DiscoveryFixture();
      await fixture.prepare(tester, count: 2);
      _size(tester, const Size(390, 850));
      for (final source in fixture.sources) {
        source.searchPageData!.searchOptions!.add(
          SearchOptions(
            LinkedHashMap(),
            'Tags',
            'tag-input',
            'initial',
            'tags',
          ),
        );
      }
      await tester.pumpWidget(
        _host(
          fixture,
          page: const SearchResultPage(text: 'test', sourceKey: 'preview-0'),
        ),
      );
      await _flush(tester, appdata.saveData(false));
      final input = find.descendant(
        of: find.byType(SearchOptionWidget),
        matching: find.byType(TextField),
      );
      const raw = '  a:日 文 -tag  ';
      await tester.tap(find.byIcon(Icons.tune));
      await _settle(tester);
      await tester.enterText(input, raw);
      await tester.tap(find.text('Confirm'));
      await _flush(tester, appdata.writeImplicitData());
      expect(fixture.searchOptions.last, ['all', raw]);
      await tester.tap(find.byIcon(Icons.tune));
      await _settle(tester);
      await tester.tap(find.text('示例源 02'));
      await _settle(tester);
      expect(tester.widget<TextField>(input).controller!.text, 'initial');
      await tester.enterText(input, 'discard');
      await tester.binding.handlePopRoute();
      await _settle(tester);
      expect(fixture.searches, hasLength(2));
      await tester.pumpWidget(_host(fixture, page: const SearchPage()));
      await _settle(tester);
      await _choose(tester, '公共画册');
      expect(tester.widget<TextField>(input).controller!.text, raw);
      await _choose(tester, '示例源 02');
      expect(tester.widget<TextField>(input).controller!.text, 'initial');
    },
  );

  testWidgets(
    'aggregate previews and their expanded results use the source defaults',
    (tester) async {
      final fixture = DiscoveryFixture();
      await fixture.prepare(tester, count: 1);
      _size(tester, const Size(390, 850));
      fixture.sources.single.searchPageData!.searchOptions!.add(
        SearchOptions(LinkedHashMap(), 'Tags', 'tag-input', 'initial', 'tags'),
      );
      appdata.implicitData['searchTagFilters'] = {
        'preview-0': {'tags': 'saved'},
      };
      await tester.pumpWidget(
        _host(fixture, page: const AggregatedSearchPage(keyword: 'test')),
      );
      await _settle(tester);
      expect(fixture.searchOptions.single, ['all', 'initial']);
      await tester.tap(find.text('公共画册').first);
      await _settle(tester);
      await _flush(tester, appdata.saveData(false));
      expect(find.byType(SearchResultPage), findsOneWidget);
      expect(fixture.searchOptions, [
        ['all', 'initial'],
        ['all', 'initial'],
      ]);
      await tester.tap(find.byIcon(Icons.tune));
      await _settle(tester);
      await tester.tap(find.text('已完结'));
      await _settle(tester);
      await tester.tap(find.text('Confirm'));
      await _flush(tester, appdata.writeImplicitData());
      expect(fixture.searchOptions.last, ['finished', 'initial']);
      expect(appdata.implicitData['searchTagFilters'], {
        'preview-0': {'tags': 'saved'},
      });
      await tester.tap(find.byIcon(Icons.tune));
      await _settle(tester);
      await tester.enterText(
        find.descendant(
          of: find.byType(SearchOptionWidget),
          matching: find.byType(TextField),
        ),
        '',
      );
      await tester.tap(find.text('Confirm'));
      await _flush(tester, appdata.writeImplicitData());
      expect(fixture.searchOptions.last, ['finished', '']);
      expect(appdata.implicitData['searchTagFilters'], {
        'preview-0': {'tags': ''},
      });
    },
  );

  testWidgets('dismissing a source change discards its filters', (
    tester,
  ) async {
    final fixture = DiscoveryFixture();
    await fixture.prepare(tester, count: 2);
    _size(tester, const Size(375, 812));
    await tester.pumpWidget(
      _host(
        fixture,
        page: const SearchResultPage(text: 'test', sourceKey: 'preview-0'),
      ),
    );
    await _flush(tester, appdata.saveData(false));
    for (final dismiss in ['back', 'outside', 'confirm']) {
      await tester.tap(find.byIcon(Icons.tune));
      await _settle(tester);
      expect(
        tester
            .widget<SearchOptionWidget>(find.byType(SearchOptionWidget))
            .sourceKey,
        'preview-0',
      );
      await tester.tap(find.text('示例源 02'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('已完结'));
      await tester.pumpAndSettle();
      switch (dismiss) {
        case 'back':
          await tester.binding.handlePopRoute();
        case 'outside':
          await tester.tapAt(const Offset(4, 4));
        case 'confirm':
          await tester.tap(find.text('Confirm'));
      }
      await _settle(tester);
      if (dismiss != 'confirm') {
        expect(fixture.searches, [('preview-0', 'test')]);
      }
    }
    expect(fixture.searches, [('preview-0', 'test'), ('preview-1', 'test')]);
    expect(fixture.searchOptions, [
      ['all'],
      ['finished'],
    ]);
  });

  testWidgets(
    'search range retains aggregate behavior and resets source-specific options',
    (tester) async {
      final fixture = DiscoveryFixture();
      await fixture.prepare(tester);
      _size(tester, const Size(375, 812));
      await tester.pumpWidget(_host(fixture, page: const SearchPage()));
      await _settle(tester);
      expect(
        tester
            .widget<DiscoveryPickerButton>(find.byType(DiscoveryPickerButton))
            .current,
        '_aggregated_',
      );
      await _choose(tester, '示例源 32');
      expect(
        tester
            .widget<DiscoveryPickerButton>(find.byType(DiscoveryPickerButton))
            .current,
        'preview-31',
      );
      expect(find.text('连载状态'), findsOneWidget);
      await _choose(tester, 'Aggregated Search');
      expect(find.text('Search all enabled sources'), findsOneWidget);
      expect(find.text('连载状态'), findsNothing);
      appdata.settings['searchSources'] = <String>[];
      await _settle(tester);
      expect(find.byType(DiscoveryManageButton), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'management buttons, dragging, hidden filtering and showing persist the same order',
    (tester) async {
      final fixture = DiscoveryFixture();
      await fixture.prepare(tester, count: 3);
      _size(tester, const Size(375, 812));
      await tester.pumpWidget(_host(fixture));
      await _settle(tester);
      await tester.tap(find.byType(DiscoveryManageButton));
      await _settle(tester);
      final owner = tester.state<SettingsSaveState>(
        find.byType(DiscoveryManagementPanel),
      );
      await tester.tap(find.byTooltip('Reorder').at(1));
      await _settle(tester);
      await tester.tap(find.text('Move up'));
      await _flush(tester, owner.waitForSettingsSave());
      expect((appdata.settings['explore_pages'] as List).first, '公共画册 · 新上架');
      final beforeDrag = List.of(appdata.settings['explore_pages'] as List);
      await tester.drag(find.byTooltip('Reorder').first, const Offset(0, 150));
      await _settle(tester);
      await _flush(tester, owner.waitForSettingsSave());
      expect(
        appdata.settings['explore_pages'] as List,
        orderedEquals(beforeDrag),
      );
      final drag = await tester.startGesture(
        tester.getCenter(find.byTooltip('Reorder').first),
      );
      await tester.pump(kLongPressTimeout + const Duration(milliseconds: 50));
      await drag.moveBy(const Offset(0, 150));
      await tester.pump(const Duration(milliseconds: 300));
      await drag.up();
      await _settle(tester);
      await _flush(tester, owner.waitForSettingsSave());
      final afterDrag = List.of(appdata.settings['explore_pages'] as List);
      expect(afterDrag, isNot(orderedEquals(beforeDrag)));
      expect(afterDrag, unorderedEquals(beforeDrag));
      await tester.enterText(
        find.descendant(
          of: find.byType(DiscoveryManagementPanel),
          matching: find.byType(TextField),
        ),
        '示例源 02',
      );
      await _settle(tester);
      await tester.tap(find.byTooltip('Hide'));
      await _flush(tester, owner.waitForSettingsSave());
      expect(find.text('Hidden'), findsOneWidget);
      expect(
        (appdata.settings['explore_pages'] as List).contains('示例源 02 · 推荐'),
        isFalse,
      );
      await tester.tap(find.byTooltip('Show'));
      await _flush(tester, owner.waitForSettingsSave());
      expect((appdata.settings['explore_pages'] as List).last, '示例源 02 · 推荐');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'changing configured pages or disposing the picker retires its own popup',
    (tester) async {
      final fixture = DiscoveryFixture();
      await fixture.prepare(tester);
      _size(tester, const Size(375, 812));
      await tester.pumpWidget(_host(fixture));
      await _settle(tester);
      await tester.tap(find.byType(DiscoveryPickerButton));
      await _settle(tester);
      appdata.settings['explore_pages'] = ['公共画册 · 新上架'];
      await _settle(tester);
      expect(find.byType(DiscoveryPickerList), findsNothing);
      expect(
        tester
            .widget<DiscoveryPickerButton>(find.byType(DiscoveryPickerButton))
            .current,
        '公共画册 · 新上架',
      );
      await tester.tap(find.byType(DiscoveryPickerButton));
      await _settle(tester);
      await tester.pumpWidget(
        _host(fixture, page: const Text('Replacement page')),
      );
      await _settle(tester);
      expect(find.byType(DiscoveryPickerList), findsNothing);
      expect(find.text('Replacement page'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'switch modes in management while preserving current page, scroll and source order',
    (tester) async {
      final fixture = DiscoveryFixture();
      await fixture.prepare(tester);
      _size(tester, const Size(375, 812));
      await tester.pumpWidget(_host(fixture));
      await _settle(tester);
      await _choose(tester, '示例源 32 · 推荐');
      final beforeOrder = List.of(appdata.settings['explore_pages'] as List);
      final bodyController = tester
          .widget<TabBarView>(find.byType(TabBarView))
          .controller;
      final body = find
          .descendant(
            of: find.byType(ExplorePage),
            matching: find.byType(Scrollable),
          )
          .last;
      final position = tester.state<ScrollableState>(body).position;
      position.jumpTo(180);
      await _settle(tester);
      await tester.tap(find.byType(DiscoveryManageButton));
      await _settle(tester);
      final owner = tester.state<SettingsSaveState>(
        find.byType(DiscoveryManagementPanel),
      );
      await tester.tap(find.text('Horizontal tabs'));
      await _flush(tester, owner.waitForSettingsSave());
      expect(find.byType(DiscoveryManagementPanel), findsOneWidget);
      await _flush(tester, owner.leaveSettings());
      expect(find.byType(AppTabBar), findsOneWidget);
      expect(
        tester.widget<TabBarView>(find.byType(TabBarView)).controller,
        same(bodyController),
      );
      expect(
        tester
            .widget<DiscoveryPickerButton>(find.byType(DiscoveryPickerButton))
            .current,
        '示例源 32 · 推荐',
      );
      expect(position.pixels, closeTo(180, 1));
      final fixed = tester.getRect(find.byTooltip('All pages'));
      await tester.drag(find.byType(AppTabBar), const Offset(320, 0));
      await _settle(tester);
      expect(tester.getRect(find.byTooltip('All pages')), fixed);
      await _choose(tester, '公共画册 · 推荐');
      expect(bodyController!.index, 0);
      await _choose(tester, '示例源 32 · 推荐');
      expect(position.pixels, closeTo(180, 1));
      await tester.tap(find.byType(DiscoveryManageButton));
      await _settle(tester);
      final secondOwner = tester.state<SettingsSaveState>(
        find.byType(DiscoveryManagementPanel),
      );
      await tester.tap(find.text('Dropdown list'));
      await _flush(tester, secondOwner.waitForSettingsSave());
      await _flush(tester, secondOwner.leaveSettings());
      expect(find.byType(AppTabBar), findsNothing);
      expect(
        tester.widget<TabBarView>(find.byType(TabBarView)).controller,
        same(bodyController),
      );
      expect(
        tester
            .widget<DiscoveryPickerButton>(find.byType(DiscoveryPickerButton))
            .current,
        '示例源 32 · 推荐',
      );
      expect(position.pixels, closeTo(180, 1));
      expect(appdata.settings['explore_pages'], beforeOrder);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'mode assignments wait for admission, persist locally and remain independent after reopening',
    (tester) async {
      final fixture = DiscoveryFixture();
      await fixture.prepare(tester, count: 3);
      _size(tester, const Size(375, 812));
      await tester.pumpWidget(_host(fixture));
      await _settle(tester);
      await tester.tap(find.byType(DiscoveryManageButton));
      await _settle(tester);
      final owner = tester.state<SettingsSaveState>(
        find.byType(DiscoveryManagementPanel),
      );
      final gate = Completer<void>();
      addTearDown(() {
        if (!gate.isCompleted) gate.complete();
      });
      final exclusive = AppDataOperations.instance.run(() => gate.future);
      await tester.tap(find.text('Horizontal tabs'));
      await tester.pump();
      expect(
        readDiscoverySwitchMode(DiscoverySection.explore),
        DiscoverySwitchMode.dropdown,
      );
      await tester.tap(find.text('Categories'));
      await tester.pump();
      await tester.tap(find.text('Horizontal tabs'));
      await tester.pump();
      gate.complete();
      await _flush(
        tester,
        Future.wait([exclusive, owner.waitForSettingsSave()]),
      );
      expect(
        readDiscoverySwitchMode(DiscoverySection.explore),
        DiscoverySwitchMode.tabs,
      );
      expect(
        readDiscoverySwitchMode(DiscoverySection.categories),
        DiscoverySwitchMode.tabs,
      );
      await tester.tap(
        find.descendant(
          of: find.byType(DiscoveryManagementPanel),
          matching: find.text('Explore'),
        ),
      );
      await tester.pump();
      await tester.tap(find.text('Dropdown list'));
      await _flush(tester, owner.waitForSettingsSave());
      await _flush(tester, owner.leaveSettings());
      final stored =
          jsonDecode(
                File(
                  '${fixture.root.path}/implicitData.json',
                ).readAsStringSync(),
              )
              as Map<String, dynamic>;
      expect(stored['favoriteFolder'], {
        'name': 'preview-0',
        'isNetwork': true,
      });
      expect(stored[DiscoverySwitchPreferences.storageKey], {
        'version': 1,
        'explore': 'dropdown',
        'categories': 'tabs',
      });
      expect(
        jsonEncode(
          appdata.toJson(),
        ).contains(DiscoverySwitchPreferences.storageKey),
        isFalse,
      );
      await tester.pumpWidget(const SizedBox.shrink());
      appdata.implicitData = stored;
      appdata.settings['initialPage'] = '3';
      await tester.pumpWidget(_host(fixture));
      await _settle(tester);
      expect(find.byType(AppTabBar), findsOneWidget);
      await tester.tap(find.byType(DiscoveryManageButton));
      await _settle(tester);
      expect(
        tester
            .widget<SegmentedButton<DiscoverySwitchMode>>(
              find.byType(SegmentedButton<DiscoverySwitchMode>),
            )
            .selected,
        {DiscoverySwitchMode.tabs},
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'TV left skips the hidden folder list on narrow favorites pages',
    (tester) async {
      final fixture = DiscoveryFixture();
      await fixture.prepare(tester, count: 1);
      appdata.settings['initialPage'] = '1';
      appdata.implicitData.remove('favoriteFolder');
      _size(tester, const Size(640, 360));
      await tester.pumpWidget(
        _host(
          fixture,
          page: const TvNavigation(enabled: true, child: MainPage()),
        ),
      );
      await _settle(tester);
      final folders = Focus.of(tester.element(find.byIcon(Icons.menu)));
      folders.requestFocus();
      await tester.pumpAndSettle();
      expect(folders.hasPrimaryFocus, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pumpAndSettle();
      expect(
        Focus.of(
          tester.element(find.byIcon(Icons.home_outlined)),
        ).hasPrimaryFocus,
        isTrue,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(folders.hasPrimaryFocus, isTrue);
    },
  );

  testWidgets('open mode controls adapt when the window becomes narrow', (
    tester,
  ) async {
    final fixture = DiscoveryFixture();
    await fixture.prepare(tester, count: 3);
    appdata.settings['language'] = 'de-DE';
    _size(tester, const Size(1280, 900));
    await tester.pumpWidget(
      _host(
        fixture,
        page: const DiscoveryManagementPanel(
          initialSection: DiscoverySection.explore,
        ),
      ),
    );
    await _settle(tester);
    SegmentedButton<DiscoverySwitchMode> control() =>
        tester.widget<SegmentedButton<DiscoverySwitchMode>>(
          find.byType(SegmentedButton<DiscoverySwitchMode>),
        );
    expect(control().direction, Axis.horizontal);
    _size(tester, const Size(375, 812));
    await _settle(tester);
    expect(control().direction, Axis.vertical);
    expect(control().selected, {DiscoverySwitchMode.dropdown});
    expect(tester.takeException(), isNull);
    _size(tester, const Size(1280, 900));
    await _settle(tester);
    expect(control().direction, Axis.horizontal);
    expect(control().selected, {DiscoverySwitchMode.dropdown});
    expect(tester.takeException(), isNull);
  });

  for (final scenario in [
    (
      name: 'zh-phone',
      locale: 'zh-CN',
      size: const Size(375, 812),
      scale: 1.0,
      dark: false,
      reduced: false,
    ),
    (
      name: 'zh-desktop',
      locale: 'zh-CN',
      size: const Size(1280, 900),
      scale: 1.0,
      dark: false,
      reduced: false,
    ),
    (
      name: 'en-large',
      locale: 'en-US',
      size: const Size(375, 812),
      scale: 2.0,
      dark: true,
      reduced: true,
    ),
    (
      name: 'zh-tw-landscape',
      locale: 'zh-TW',
      size: const Size(812, 375),
      scale: 1.0,
      dark: false,
      reduced: true,
    ),
    (
      name: 'de-large',
      locale: 'de-DE',
      size: const Size(375, 812),
      scale: 2.0,
      dark: true,
      reduced: true,
    ),
    (
      name: 'ja-large',
      locale: 'ja-JP',
      size: const Size(375, 812),
      scale: 2.0,
      dark: false,
      reduced: true,
    ),
  ]) {
    testWidgets('real pages, picker and management fit ${scenario.name}', (
      tester,
    ) async {
      final previousShadows = debugDisableShadows;
      if (Platform.environment['UI_REGRESSION_QA_DIRECTORY'] != null) {
        debugDisableShadows = false;
      }
      try {
        final fixture = DiscoveryFixture();
        await fixture.prepare(tester);
        _size(tester, scenario.size);
        appdata.settings['language'] = scenario.locale;
        HarmonyOS.debugIsCurrent = scenario.size.width <= 812;
        final boundary = GlobalKey();
        Widget host(Widget page) => _host(
          fixture,
          boundary: boundary,
          page: page,
          brightness: scenario.dark ? Brightness.dark : Brightness.light,
          scale: scenario.scale,
          reducedMotion: scenario.reduced,
        );
        for (final (name, page) in [
          ('explore', const MainPage()),
          ('categories', const CategoriesPage()),
          ('search', const SearchPage()),
          ('favorites', const FavoritesPage()),
        ]) {
          await tester.pumpWidget(const SizedBox.shrink());
          appdata.settings['initialPage'] = switch (name) {
            'categories' => '3',
            'favorites' => '1',
            _ => '2',
          };
          await tester.pumpWidget(
            host(name == 'search' ? page : const MainPage()),
          );
          await _settle(tester);
          expect(find.byTooltip('Manage and sort'.tl), findsOneWidget);
          expect(tester.takeException(), isNull, reason: '$name at $scenario');
          await captureUiRegression(tester, boundary, '${scenario.name}-$name');
        }
        await tester.pumpWidget(const SizedBox.shrink());
        appdata.settings['initialPage'] = '2';
        await tester.pumpWidget(host(const MainPage()));
        await _settle(tester);
        final semantics = tester.ensureSemantics();
        try {
          final node = tester
              .getSemantics(find.byType(DiscoveryPickerButton))
              .getSemanticsData();
          expect(node.label, '${'Switch page'.tl}: 公共画册 · 推荐');
          expect(node.hasAction(SemanticsAction.tap), isTrue);
        } finally {
          semantics.dispose();
        }
        await tester.tap(find.byType(DiscoveryPickerButton));
        await _settle(tester);
        expect(find.byType(DiscoveryPickerList), findsOneWidget);
        expect(
          MediaQuery.textScalerOf(
            tester.element(find.byType(DiscoveryPickerList)),
          ).scale(16),
          16 * scenario.scale,
        );
        await captureUiRegression(tester, boundary, '${scenario.name}-picker');
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await _settle(tester);
        expect(find.byType(DiscoveryPickerList), findsNothing);
        await tester.tap(find.byType(DiscoveryManageButton));
        await _settle(tester);
        expect(find.text('Manage and sort'.tl), findsOneWidget);
        expect(
          MediaQuery.textScalerOf(
            tester.element(find.byType(DiscoveryManagementPanel)),
          ).scale(16),
          16 * scenario.scale,
        );
        await captureUiRegression(
          tester,
          boundary,
          '${scenario.name}-management',
        );
        if (find.text('Horizontal tabs'.tl).hitTestable().evaluate().isEmpty) {
          await tester.ensureVisible(find.text('Horizontal tabs'.tl));
        }
        await tester.tap(find.text('Horizontal tabs'.tl));
        final owner = tester.state<SettingsSaveState>(
          find.byType(DiscoveryManagementPanel),
        );
        await _flush(tester, owner.waitForSettingsSave());
        await captureUiRegression(
          tester,
          boundary,
          '${scenario.name}-mode-setting',
        );
        await _flush(tester, owner.leaveSettings());
        expect(find.byType(AppTabBar), findsOneWidget);
        await captureUiRegression(tester, boundary, '${scenario.name}-tabs');
        await tester.tap(find.byTooltip('All pages'.tl));
        await _settle(tester);
        expect(find.byType(DiscoveryPickerList), findsOneWidget);
        await captureUiRegression(
          tester,
          boundary,
          '${scenario.name}-tabs-picker',
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await _settle(tester);
        expect(tester.takeException(), isNull);
      } finally {
        debugDisableShadows = previousShadows;
      }
    });
  }
}

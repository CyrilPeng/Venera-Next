import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera_next/features/comic_source/comic_source.dart';
import 'package:venera_next/features/comic_widgets/comic_tile.dart';
import 'package:venera_next/features/favorites/favorites_manager.dart';
import 'package:venera_next/foundation/app.dart';
import 'package:venera_next/foundation/appdata.dart';
import 'package:venera_next/foundation/res.dart';

import 'comic_source_fixture.dart';

class DiscoveryFixture {
  final sources = <ComicSource>[];
  final loads = <String, int>{};
  final searches = <(String, String)>[];
  final searchOptions = <List<String>>[];
  Future<void> Function(String source, String keyword)? beforeSearch;
  final covers = <Uint8List>[];
  late Directory root;
  late LocalFavoritesManager favorites;

  Future<void> prepare(
    WidgetTester tester, {
    int count = 32,
    String? firstKey,
  }) async {
    root = Directory.systemTemp.createTempSync('venera-discovery-');
    final before = jsonDecode(jsonEncode(appdata.toJson()['settings'])) as Map;
    final implicit = Map<String, dynamic>.from(appdata.implicitData);
    App.dataPath = root.path;
    App.cachePath = root.path;
    await tester.runAsync(() async {
      final assets = Directory(
        Platform.environment['VENERA_DISCOVERY_FIXTURE_ASSETS'] ??
            'site/assets',
      );
      for (final path in [
        'ticket-cover.webp',
        'great-wave.webp',
        'red-fuji.webp',
        'demo-4.webp',
      ]) {
        covers.add(await File('${assets.path}/$path').readAsBytes());
      }
      favorites = LocalFavoritesManager.independent();
      await favorites.init();
      await favorites.createFolder('正在阅读');
      await favorites.createFolder('稍后阅读');
    });
    for (var index = 0; index < count; index++) {
      final name = index == 0
          ? '公共画册'
          : '示例源 ${(index + 1).toString().padLeft(2, '0')}';
      final key = index == 0 && firstKey != null ? firstKey : 'preview-$index';
      final titles = ['$name · 推荐', if (index == 0) '$name · 新上架'];
      final comics = [
        for (var comic = 0; comic < 12; comic++)
          Comic(
            ['春日车票', '神奈川冲浪里', '凯风快晴', '春日车票 · 续篇'][comic % 4],
            'https://fixture.invalid/$comic.webp',
            '$comic',
            '示例画册',
            const ['画册', '日常'],
            '本地预览数据',
            key,
            1,
            'zh',
          ),
      ];
      final pages = [
        for (final title in titles)
          ExplorePageData(
            title,
            ExplorePageType.singlePageWithMultiPart,
            null,
            null,
            () async {
              loads[title] = (loads[title] ?? 0) + 1;
              return Res([
                ExplorePagePart('精选画册', comics, null),
                ExplorePagePart('继续发现', comics, null),
              ]);
            },
            null,
          ),
      ];
      sources.add(
        _DiscoverySource(
          key: key,
          name: name,
          pages: pages,
          categories: CategoryData(
            key: key,
            title: name,
            enableRankingPage: false,
            categories: [
              for (final (title, labels) in [
                ('题材', ['日常', '冒险', '奇幻', '科幻', '悬疑', '历史', '校园', '风景']),
                ('连载状态', ['连载中', '已完结', '短篇']),
                ('语言', ['简体中文', '繁体中文', 'English', 'Deutsch', '日本語']),
              ])
                FixedCategoryPart(title, [
                  for (final label in labels)
                    CategoryItem(
                      label,
                      PageJumpTarget(key, 'search', {'text': label}),
                    ),
                ]),
            ],
          ),
          favoriteData: FavoriteData(
            key: key,
            title: name,
            multiFolder: false,
            loadComic: (page, [folder]) async => Res(comics),
            loadNext: null,
          ),
          searchData: SearchPageData(
            [
              SearchOptions(
                LinkedHashMap.of({'all': '全部', 'finished': '已完结'}),
                '连载状态',
                'select',
                'all',
              ),
            ],
            (keyword, page, options) async {
              searches.add((key, keyword));
              searchOptions.add(List.of(options));
              await beforeSearch?.call(key, keyword);
              return Res(comics);
            },
            null,
          ),
        ),
      );
    }
    configureComicSourceRegistry(
      all: () => List.of(sources),
      find: (key) => sources.where((source) => source.key == key).firstOrNull,
      fromIntKey: (key) =>
          sources.where((source) => source.intKey == key).firstOrNull,
      isEmpty: () => sources.isEmpty,
    );
    configureCategoryDataResolver(
      (key) => sources
          .firstWhere((source) => source.categoryData?.key == key)
          .categoryData!,
    );
    configureFavoriteDataResolver(
      (key) => sources
          .where((source) => source.favoriteData?.key == key)
          .firstOrNull
          ?.favoriteData,
    );
    configureComicWidgets(
      tileImageProviderResolver: (comic) =>
          MemoryImage(covers[int.parse(comic.id) % covers.length]),
      coverRefreshResolver: (_) => ComicTileCoverRefresh.disabled,
    );
    appdata.settings['language'] = 'en-US';
    appdata.settings['explore_pages'] = [
      for (final source in sources)
        ...source.explorePages.map((page) => page.title),
    ];
    appdata.settings['categories'] = sources
        .map((source) => source.categoryData!.key)
        .toList();
    appdata.settings['favorites'] = sources
        .map((source) => source.favoriteData!.key)
        .toList();
    appdata.settings['searchSources'] = sources
        .map((source) => source.key)
        .toList();
    appdata.settings['defaultSearchTarget'] = '_aggregated_';
    appdata.settings['initialPage'] = '2';
    appdata.settings['comicDisplayMode'] = 'brief';
    appdata.settings['comicTileScale'] = 1.0;
    appdata.settings['quickFavorite'] = null;
    appdata.settings['disableSyncFields'] = '';
    appdata.implicitData = {
      'favoriteFolder': {'name': sources.first.key, 'isNetwork': true},
    };
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 400));
      await tester.runAsync(() async {
        await appdata.saveData(false);
        await appdata.writeImplicitData();
        await favorites.closeAndWait();
        favorites.dispose();
      });
      configureComicWidgets();
      configureComicSourceRegistry(
        all: () => [],
        find: (_) => null,
        fromIntKey: (_) => null,
        isEmpty: () => true,
      );
      configureCategoryDataResolver(null);
      configureFavoriteDataResolver(null);
      before.forEach((key, value) => appdata.settings[key] = value);
      appdata.implicitData = implicit;
      root.deleteSync(recursive: true);
    });
  }
}

class _DiscoverySource extends ComicSourceFixture {
  _DiscoverySource({
    required super.key,
    required String name,
    required List<ExplorePageData> pages,
    required CategoryData categories,
    required FavoriteData favoriteData,
    required SearchPageData searchData,
  }) : _name = name,
       _pages = pages,
       _categories = categories,
       _favorites = favoriteData,
       _search = searchData;
  final String _name;
  final List<ExplorePageData> _pages;
  final CategoryData _categories;
  final FavoriteData _favorites;
  final SearchPageData _search;
  @override
  String get name => _name;
  @override
  List<ExplorePageData> get explorePages => _pages;
  @override
  CategoryData get categoryData => _categories;
  @override
  FavoriteData get favoriteData => _favorites;
  @override
  SearchPageData get searchPageData => _search;
}

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:photo_view/photo_view.dart';
import 'package:venera_next/components/comic_cover.dart';
import 'package:venera_next/components/image.dart';
import 'package:venera_next/features/comic_details/comic_details.dart';
import 'package:venera_next/features/comic_details/cover_viewer.dart';
import 'package:venera_next/features/comic_source/comic_source.dart';
import 'package:venera_next/features/comic_widgets/comic_tile.dart';
import 'package:venera_next/features/favorites/favorites_manager.dart';
import 'package:venera_next/features/favorites/favorites_scope.dart';
import 'package:venera_next/features/history/history.dart';
import 'package:venera_next/features/history/history_scope.dart';
import 'package:venera_next/foundation/appdata.dart';
import 'package:venera_next/foundation/cache_manager.dart';
import 'package:venera_next/foundation/comic_cover.dart';
import 'package:venera_next/foundation/comic_type.dart';
import 'package:venera_next/foundation/context.dart';
import 'package:venera_next/foundation/cover_cache_record.dart';
import 'package:venera_next/foundation/image_provider/cached_image.dart';
import 'package:venera_next/foundation/res.dart';
import 'package:venera_next/network/images.dart';

import '../../support/comic_source_fixture.dart';
import '../../support/cover_cache_fixture.dart';

class _EmptyHistory extends Fake implements HistoryManager {
  @override
  History? find(String id, ComicType type) => null;
}

class _CachedFile extends Fake implements File {
  _CachedFile(this.bytes);

  final Uint8List bytes;

  @override
  Future<Uint8List> readAsBytes() async => bytes;
}

class _MemoryCoverCache extends Fake implements CacheManager {
  final files = <String, Uint8List>{};
  final records = <String, CoverCacheRecord>{};

  @override
  Future<File?> findCache(String key) async {
    final bytes = files[key];
    return bytes == null ? null : _CachedFile(bytes);
  }

  @override
  Future<void> writeCache(
    String key,
    List<int> data, [
    int duration = 0,
  ]) async {
    files[key] = Uint8List.fromList(data);
  }

  @override
  Future<CoverCacheRecord?> readCoverRecord(String identity) async =>
      records[identity];

  @override
  Future<void> writeCoverRecord(
    String identity,
    CoverCacheRecord record, {
    void Function()? checkActive,
  }) async {
    checkActive?.call();
    records[identity] = record;
  }
}

void main() {
  test(
    'read-only comic info namespaces are not treated as searchable tags',
    () {
      expect(isReadOnlyComicInfoNamespace('views'), isTrue);
      expect(isReadOnlyComicInfoNamespace('浏览量'), isTrue);
      expect(isReadOnlyComicInfoNamespace('last update'), isTrue);

      expect(isReadOnlyComicInfoNamespace('artist'), isFalse);
      expect(isReadOnlyComicInfoNamespace('language'), isFalse);

      expect(isAuthorNamespace('author'), isTrue);
      expect(isAuthorNamespace('artist'), isTrue);
      expect(isAuthorNamespace('language'), isFalse);
    },
  );

  testWidgets('list cover stays in details, the viewer, and manual refresh', (
    tester,
  ) async {
    const id = 'comic';
    const sourceKey = 'source';
    const listUrl = 'https://fixture.invalid/list.png';
    const detailUrl = 'https://fixture.invalid/detail.png';
    const listComic = Comic(
      'Comic',
      listUrl,
      id,
      null,
      null,
      '',
      sourceKey,
      null,
      null,
    );
    const listIdentity = ComicCoverIdentity(sourceKey, id, listUrl: listUrl);
    const detailIdentity = ComicCoverIdentity(sourceKey, id);
    final cache = _MemoryCoverCache();
    var image = coverPng(100);
    var metadataCalls = 0;
    final manager = ComicCoverManager(
      cache: cache,
      validateImage: (_) async {},
      loadMetadata: (_, _) async {
        metadataCalls++;
        return ComicCoverMetadata(detailUrl, (_, _) async {});
      },
      loadImage: (_, _, _, _, _, _) async => ThumbnailRefreshResult(
        bytes: image,
        validators: const ThumbnailValidators(requestKey: 'test'),
        notModified: false,
      ),
    );
    final favorites = LocalFavoritesManager.independent();
    final previousLanguage = appdata.settings['language'];
    final previousCache = CacheManager.instance;
    final previousManager = ComicCoverManager.instance;
    appdata.settings['language'] = 'en-US';
    registerShowMessageHandler((_, _) {});
    CacheManager.instance = cache;
    ComicCoverManager.instance = manager;
    addTearDown(() {
      appdata.settings['language'] = previousLanguage;
      CacheManager.instance = previousCache;
      ComicCoverManager.instance = previousManager;
      configureComicWidgets();
      configureComicSourceRegistry(
        all: () => [],
        find: (_) => null,
        fromIntKey: (_) => null,
        isEmpty: () => true,
      );
    });
    for (final url in [listUrl, detailUrl]) {
      await cache.writeCache('$url@$sourceKey@$id', image);
    }
    await manager.refresh(detailIdentity, detailUrl);
    await manager.refresh(listIdentity, listUrl);
    final originalDetail = manager.snapshotFor(detailIdentity)!;
    final originalList = manager.snapshotFor(listIdentity)!;

    final source = stubComicSource(
      sourceKey,
      loadComicInfo: (id) async => Res(
        ComicDetails.fromJson({
          'title': 'Comic',
          'cover': detailUrl,
          'tags': <String, List<String>>{},
          'sourceKey': sourceKey,
          'comicId': id,
        }),
      ),
    );
    configureComicSourceRegistry(
      all: () => [source],
      find: (key) => key == sourceKey ? source : null,
      fromIntKey: (_) => null,
      isEmpty: () => false,
    );
    configureComicWidgets(
      tileImageProviderResolver: (_) => MemoryImage(coverPng(100)),
      coverRefreshResolver: (_) => ComicTileCoverRefresh.list,
      comicPageBuilder:
          ({
            required id,
            required sourceKey,
            cover,
            required useListCover,
            title,
            heroID,
          }) => ComicPage(
            id: id,
            sourceKey: sourceKey,
            cover: cover,
            useListCover: useListCover,
            title: title,
            heroID: heroID,
          ),
    );
    try {
      await tester.pumpWidget(
        FavoritesScope(
          manager: favorites,
          child: HistoryScope(
            manager: _EmptyHistory(),
            child: MaterialApp(
              home: Scaffold(
                body: Builder(
                  builder: (context) => Column(
                    children: [
                      const SimpleComicTile(comic: listComic),
                      TextButton(
                        onPressed: () => context.to(
                          () => const ComicPage(id: id, sourceKey: sourceKey),
                        ),
                        child: const Text('Direct link'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.byType(SimpleComicTile));
      await tester.pumpAndSettle();
      final details = find.byType(ComicPage);
      final cover = find.descendant(
        of: details,
        matching: find.byType(ComicCoverImage),
      );
      CachedImageProvider detailImage() =>
          tester
                  .widget<AnimatedImage>(
                    find.descendant(
                      of: cover,
                      matching: find.byType(AnimatedImage),
                    ),
                  )
                  .image
              as CachedImageProvider;
      expect(detailImage().url, listUrl);
      expect(detailImage().cacheKey, originalList.cacheKey);

      await tester.tapAt(tester.getCenter(cover));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pump();
      expect(find.byType(ComicCoverViewer), findsOneWidget);
      final enlarged =
          tester.widget<PhotoView>(find.byType(PhotoView)).imageProvider
              as CachedImageProvider;
      expect(enlarged.url, listUrl);
      expect(enlarged.cacheKey, originalList.cacheKey);
      await tester.tap(find.byIcon(Icons.close));
      await tester.pumpAndSettle();

      image = coverPng(180);
      await tester.tap(find.byIcon(Icons.more_horiz));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Refresh cover'));
      await tester.pumpAndSettle();
      expect(detailImage().url, listUrl);
      expect(detailImage().cacheKey, isNot(originalList.cacheKey));
      expect(
        manager.snapshotFor(detailIdentity)!.cacheKey,
        originalDetail.cacheKey,
      );
      expect(metadataCalls, 1);

      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Direct link'));
      await tester.pumpAndSettle();
      expect(detailImage().url, detailUrl);
      expect(detailImage().cacheKey, originalDetail.cacheKey);
      expect(tester.takeException(), isNull);
    } finally {
      await tester.pumpWidget(const SizedBox());
      favorites.close();
      await manager.dispose();
    }
  });
}

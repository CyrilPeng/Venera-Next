import 'package:flutter/material.dart';
import 'package:venera_next/components/scroll.dart';
import 'package:venera_next/features/comic_source/comic_source.dart';
import 'package:venera_next/features/favorites/favorites.dart';
import 'package:venera_next/features/favorites/favorites_scope.dart';
import 'package:venera_next/features/follow_updates/follow_updates.dart';
import 'package:venera_next/features/history/history.dart';
import 'package:venera_next/features/history/history_scope.dart';
import 'package:venera_next/features/image_favorites/image_favorites.dart';
import 'package:venera_next/features/local_comics/local_comics.dart';
import 'package:venera_next/features/search/search.dart';
import 'package:venera_next/features/settings/home_layout.dart';
import 'package:venera_next/features/settings/sponsors.dart';
import 'package:venera_next/features/sync/sync.dart';
import 'package:venera_next/foundation/appdata.dart';
import 'package:venera_next/foundation/consts.dart';
import 'package:venera_next/foundation/context.dart';
import 'package:venera_next/foundation/translations.dart';
import 'package:venera_next/foundation/widget_utils.dart';

class HomePage extends StatelessWidget {
  const HomePage({super.key});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: appdata.settings,
    builder: (context, _) {
      final layout = HomeLayout.read();
      final sponsorButton = TextButton.icon(
        icon: const Icon(Icons.favorite_border),
        label: Text('Sponsor the project'.tl),
        onPressed: () => context.to(() => const SponsorsPage()),
      );
      final view = SmoothCustomScrollView(
        slivers: [
          SliverPadding(padding: EdgeInsets.only(top: context.padding.top)),
          const SearchEntry(),
          const SyncStatusSummary(),
          if (layout.showLayoutShortcut)
            SliverToBoxAdapter(
              child: OverflowBar(
                alignment: MainAxisAlignment.spaceBetween,
                spacing: 8,
                children: [
                  sponsorButton,
                  TextButton.icon(
                    icon: const Icon(Icons.dashboard_customize_outlined),
                    label: Text('Customize home'.tl),
                    onPressed: () => context.to(() => const HomeLayoutPage()),
                  ),
                ],
              ).paddingHorizontal(8),
            ),
          for (final module in layout.order)
            if (!layout.hidden.contains(module))
              KeyedSubtree(
                key: ValueKey(module.id),
                child: _buildSummary(context, module),
              ),
          if (!layout.showLayoutShortcut)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
                child: Center(child: sponsorButton),
              ),
            ),
        ],
      );
      return context.width > changePoint ? view.paddingHorizontal(8) : view;
    },
  );
}

Widget _buildSummary(BuildContext context, HomeModule module) =>
    switch (module) {
      HomeModule.history => HistorySummary(
        manager: HistoryScope.read(context),
        favoriteChanges: FavoritesScope.read(context),
      ),
      HomeModule.readLater => const ReadLaterSummary(),
      HomeModule.localComics => const LocalComicsSummary(),
      HomeModule.followUpdates => const FollowUpdatesWidget(),
      HomeModule.comicSources => ComicSourceSummary(
        manager: ComicSourceManager.current,
      ),
      HomeModule.imageFavorites => const ImageFavoritesSummary(),
    };

import 'package:venera_next/foundation/application_preferences.dart';
import 'package:flutter/material.dart';
import 'package:venera_next/components/appbar.dart';
import 'package:venera_next/components/scroll.dart';
import 'package:venera_next/features/comic_source/comic_source.dart';
import 'package:venera_next/features/settings/setting_components.dart';
import 'package:venera_next/features/settings/keyword_blocking.dart';
import 'package:venera_next/foundation/translations.dart';
import 'package:venera_next/foundation/widget_utils.dart';
import 'package:venera_next/routing/app_navigation.dart';
import 'package:venera_next/components/discovery_options.dart';
import 'package:venera_next/routing/discovery_management.dart';

class ExploreSettings extends StatefulWidget {
  const ExploreSettings({super.key});

  @override
  State<ExploreSettings> createState() => _ExploreSettingsState();
}

class _ExploreSettingsState extends State<ExploreSettings> {
  @override
  Widget build(BuildContext context) {
    return SmoothCustomScrollView(
      slivers: [
        SliverAppbar(title: Text("Explore".tl)),
        SelectSetting.preference(
          title: "Display mode of comic tile".tl,
          preference: DiscoveryPreferences.comicDisplayMode,
          optionTranslation: {"detailed": "Detailed".tl, "brief": "Brief".tl},
        ).toSliver(),
        SliderSetting.preference(
          title: "Size of comic tile".tl,
          preference: DiscoveryPreferences.comicTileScale,
        ).toSliver(),
        SwitchSetting.preference(
          title: "Show favorite status on comic tile".tl,
          preference: DiscoveryPreferences.showFavoriteStatusOnTile,
        ).toSliver(),
        SwitchSetting.preference(
          title: "Show history on comic tile".tl,
          preference: DiscoveryPreferences.showHistoryStatusOnTile,
        ).toSliver(),
        SwitchSetting.preference(
          title: 'Show detailed reading progress'.tl,
          subtitle:
              'Show saved chapter totals and pages in the current chapter. No extra network requests.'
                  .tl,
          preference: DiscoveryPreferences.showDetailedReadingProgress,
          onChanged: appNavigation.forceRebuild,
        ).toSliver(),
        SwitchSetting.preference(
          title: "Show update status on comic tile".tl,
          preference: DiscoveryPreferences.showUpdateStatusOnTile,
        ).toSliver(),
        PopupWindowSetting(
          title: "Keyword blocking".tl,
          builder: () => const KeywordBlockingSettings(),
        ).toSliver(),
        PopupWindowSetting(
          title: "Comment keyword blocking".tl,
          builder: () => const KeywordBlockingSettings(comments: true),
        ).toSliver(),
        SelectSetting.preference(
          title: "Default Search Target".tl,
          preference: DiscoveryPreferences.defaultSearchTarget,
          optionTranslation: {
            '_aggregated_': "Aggregated".tl,
            ...(() {
              var map = <String, String>{};
              for (var c in ComicSource.all()) {
                map[c.key] = c.name;
              }
              return map;
            }()),
          },
        ).toSliver(),
        SelectSetting.preference(
          title: "Auto Language Filters".tl,
          preference: DiscoveryPreferences.autoAddLanguageFilter,
          optionTranslation: {
            'none': "None".tl,
            'chinese': "Chinese",
            'english': "English",
            'japanese': "Japanese",
          },
        ).toSliver(),
        SelectSetting.preference(
          title: "Initial Page".tl,
          preference: DiscoveryPreferences.initialPage,
          optionTranslation: {
            '0': "Home Page".tl,
            '1': "Favorites Page".tl,
            '2': "Explore Page".tl,
            '3': "Categories Page".tl,
          },
        ).toSliver(),
        SelectSetting.preference(
          title: "Display mode of comic list".tl,
          preference: DiscoveryPreferences.comicListDisplayMode,
          optionTranslation: {
            "paging": "Paging".tl,
            "Continuous": "Continuous".tl,
          },
        ).toSliver(),
      ],
    );
  }
}

Widget setExplorePagesWidget() {
  return const DiscoveryManagementPanel(
    initialSection: DiscoverySection.explore,
  );
}

Widget setCategoryPagesWidget() {
  return const DiscoveryManagementPanel(
    initialSection: DiscoverySection.categories,
  );
}

Widget setFavoritesPagesWidget() {
  return const DiscoveryManagementPanel(
    initialSection: DiscoverySection.favorites,
  );
}

Widget setSearchSourcesWidget() {
  return const DiscoveryManagementPanel(
    initialSection: DiscoverySection.search,
  );
}

import 'package:venera_next/foundation/application_preferences.dart';
import 'package:venera_next/foundation/discovery_switching.dart';
import 'package:venera_next/foundation/preferences.dart';
import 'package:venera_next/foundation/translations.dart';

enum DiscoverySection {
  explore,
  categories,
  favorites,
  search;

  String get label => switch (this) {
    explore => 'Explore'.tl,
    categories => 'Categories'.tl,
    favorites => 'Favorites'.tl,
    search => 'Search'.tl,
  };

  String get managementLabel =>
      this == favorites ? 'Network Favorites'.tl : label;

  DiscoverySwitchPage? get switchingPage => switch (this) {
    explore => DiscoverySwitchPage.explore,
    categories => DiscoverySwitchPage.categories,
    _ => null,
  };

  Preference<List<String>?> get preference => switch (this) {
    explore => DiscoveryPreferences.explorePages,
    categories => DiscoveryPreferences.categoryPages,
    favorites => DiscoveryPreferences.favoritePages,
    search => DiscoveryPreferences.searchSources,
  };
}

/// Keep the existing preference keys: exploration selects pages, not sources.
class DiscoveryItem {
  const DiscoveryItem({
    required this.id,
    required this.title,
    this.subtitle,
    this.owner,
  });

  final String id;
  final String title;
  final String? subtitle;
  final Object? owner;

  bool matches(String query) {
    final value = query.trim().toLowerCase();
    return title.toLowerCase().contains(value) ||
        (subtitle?.toLowerCase().contains(value) ?? false);
  }
}

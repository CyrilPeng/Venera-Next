import 'package:flutter/foundation.dart';
import 'package:venera_next/components/discovery_options.dart';
import 'package:venera_next/features/comic_source/comic_source.dart';
import 'package:venera_next/foundation/appdata.dart';
import 'package:venera_next/foundation/app_data_operations.dart';
import 'package:venera_next/foundation/discovery_switching.dart';
import 'package:venera_next/foundation/global_preference_store.dart';

class _DiscoverySwitchModeNotifier extends ChangeNotifier {
  void publish() => AppDataOperations.instance.publish(notifyListeners);
}

final _switchModeNotifier = _DiscoverySwitchModeNotifier();
Listenable get discoverySwitchModeChanges => _switchModeNotifier;

DiscoverySwitchMode readDiscoverySwitchMode(DiscoverySection section) {
  final page = section.switchingPage;
  return page == null
      ? DiscoverySwitchMode.dropdown
      : DiscoverySwitchPreferences.fromStorage(appdata.implicitData).mode(page);
}

Future<void> saveDiscoverySwitchMode(
  DiscoverySwitchPage page,
  DiscoverySwitchMode mode,
) async {
  try {
    await appdata.updateImplicit(
      (draft) => DiscoverySwitchPreferences.write(draft, page, mode),
    );
  } finally {
    // Appdata retains a published assignment after a write failure. The
    // original settings owner retains its retry; views read the live value.
    _switchModeNotifier.publish();
  }
}

/// Compose source capabilities into the four navigation/management lists.
List<DiscoveryItem> discoveryCatalog(DiscoverySection section) {
  final items = <String, DiscoveryItem>{};
  for (final source in ComicSource.all()) {
    void add(String id, String title) {
      // Legacy exploration IDs are titles. Match the existing first resolver.
      items.putIfAbsent(
        id,
        () => DiscoveryItem(
          id: id,
          title: title,
          subtitle: source.name == title ? null : source.name,
          owner: source,
        ),
      );
    }

    switch (section) {
      case DiscoverySection.explore:
        for (final page in source.explorePages) {
          add(page.title, page.title.ts(source.key));
        }
      case DiscoverySection.categories:
        if (source.categoryData case final data?) add(data.key, data.title);
      case DiscoverySection.favorites:
        if (source.favoriteData case final data?) add(data.key, data.title);
      case DiscoverySection.search:
        if (source.searchPageData != null) add(source.key, source.name);
    }
  }
  return items.values.toList();
}

List<T> _enabledItems<T>(DiscoverySection section, Map<String, T> catalog) {
  final configured = GlobalPreferenceStore(
    appdata.settings,
  ).read(section.preference);
  return [
    for (final id in (configured ?? const <String>[]).toSet()) ?catalog[id],
  ];
}

List<DiscoveryItem> enabledDiscoveryItems(DiscoverySection section) =>
    _enabledItems(section, {
      for (final item in discoveryCatalog(section)) item.id: item,
    });

List<ComicSource> enabledSearchSources() => [
  for (final item in enabledDiscoveryItems(DiscoverySection.search))
    if (item.owner case final ComicSource source) source,
];

/// Reorder only enabled search slots. Disabled and non-search sources still
/// need to be accessible here, without changing their installation order.
List<ComicSource> orderedInstalledSources(List<ComicSource> installed) {
  final ordered = _enabledItems(DiscoverySection.search, {
    for (final source in installed)
      if (source.searchPageData != null) source.key: source,
  });
  final enabled = ordered.toSet();
  var index = 0;
  return [
    for (final source in installed)
      enabled.contains(source) ? ordered[index++] : source,
  ];
}

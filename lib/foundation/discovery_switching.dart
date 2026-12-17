enum DiscoverySwitchPage { explore, categories }

enum DiscoverySwitchMode { dropdown, tabs }

/// These display preferences stay on this device, outside portable settings.
class DiscoverySwitchPreferences {
  const DiscoverySwitchPreferences({
    this.explore = DiscoverySwitchMode.dropdown,
    this.categories = DiscoverySwitchMode.dropdown,
  });

  static const storageKey = 'discoveryPageSwitching';
  final DiscoverySwitchMode explore;
  final DiscoverySwitchMode categories;

  factory DiscoverySwitchPreferences.fromStorage(Map<String, dynamic> data) {
    final value = data[storageKey];
    if (value is! Map || value['version'] != 1) {
      return const DiscoverySwitchPreferences();
    }
    DiscoverySwitchMode read(String key) =>
        DiscoverySwitchMode.values
            .where((mode) => mode.name == value[key])
            .firstOrNull ??
        DiscoverySwitchMode.dropdown;
    return DiscoverySwitchPreferences(
      explore: read('explore'),
      categories: read('categories'),
    );
  }

  DiscoverySwitchMode mode(DiscoverySwitchPage page) => switch (page) {
    DiscoverySwitchPage.explore => explore,
    DiscoverySwitchPage.categories => categories,
  };

  /// Merge only the accepted page at the persistence queue's head.
  static void write(
    Map<String, dynamic> draft,
    DiscoverySwitchPage page,
    DiscoverySwitchMode mode,
  ) {
    final previous = draft[storageKey];
    draft[storageKey] = <String, dynamic>{
      if (previous is Map && previous['version'] == 1)
        for (final entry in previous.entries)
          if (entry.key is String) entry.key as String: entry.value,
      'version': 1,
      page.name: mode.name,
    };
  }
}

import 'package:flutter_test/flutter_test.dart';
import 'package:venera_next/foundation/discovery_switching.dart';

void main() {
  test(
    'unknown local mode data reads as dropdown without rewriting storage',
    () {
      for (final value in [
        null,
        true,
        'tabs',
        [],
        {'version': 2, 'explore': 'tabs'},
      ]) {
        final data = <String, dynamic>{
          DiscoverySwitchPreferences.storageKey: value,
        };
        final before = Map<String, dynamic>.from(data);
        final preferences = DiscoverySwitchPreferences.fromStorage(data);
        expect(
          preferences.mode(DiscoverySwitchPage.explore),
          DiscoverySwitchMode.dropdown,
        );
        expect(
          preferences.mode(DiscoverySwitchPage.categories),
          DiscoverySwitchMode.dropdown,
        );
        expect(data, before);
      }
      final preferences = DiscoverySwitchPreferences.fromStorage({
        DiscoverySwitchPreferences.storageKey: {
          'version': 1,
          'explore': 'tabs',
          'categories': 'bad',
        },
      });
      expect(preferences.explore, DiscoverySwitchMode.tabs);
      expect(preferences.categories, DiscoverySwitchMode.dropdown);
    },
  );

  test(
    'local assignment merges independent page preferences and unrelated fields',
    () {
      final data = <String, dynamic>{
        'readerMenuLock': {'version': 1, 'hintShown': true},
        DiscoverySwitchPreferences.storageKey: {
          'version': 1,
          'categories': 'tabs',
          'future': 42,
        },
      };
      DiscoverySwitchPreferences.write(
        data,
        DiscoverySwitchPage.explore,
        DiscoverySwitchMode.tabs,
      );
      DiscoverySwitchPreferences.write(
        data,
        DiscoverySwitchPage.explore,
        DiscoverySwitchMode.dropdown,
      );
      expect(data['readerMenuLock'], {'version': 1, 'hintShown': true});
      expect(data[DiscoverySwitchPreferences.storageKey], {
        'version': 1,
        'categories': 'tabs',
        'explore': 'dropdown',
        'future': 42,
      });
    },
  );
}

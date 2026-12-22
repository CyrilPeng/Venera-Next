import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:venera_next/foundation/appdata.dart';
import 'package:venera_next/foundation/comic_layout.dart';
import 'package:venera_next/foundation/reader_settings.dart';

void main() {
  test(
    'only an explicit comic preload overrides the source; device and global remain fallbacks',
    () {
      final settings = appdata.settings;
      final previous =
          jsonDecode(jsonEncode(appdata.toJson()['settings'])) as Map;
      addTearDown(
        () => previous.forEach((key, value) => settings[key] = value),
      );
      settings['deviceId'] = 'device';
      settings['deviceSpecificSettings'] = {};
      settings['comicSpecificSettings'] = {};
      settings['sourcePreloadImageCounts'] = {
        'bad': 'invalid',
        'other': 7,
        'local': 13,
      };
      settings['preloadImageCount'] = 4;
      settings.setDeviceReaderSetting('preloadImageCount', 6);
      settings.setEnabledDeviceSpecificSettings(true);
      settings.setEnabledComicSpecificSettings('one', 'source', true);
      settings.setReaderSetting(
        'one',
        'source',
        'showPageNumberInReader',
        false,
      );
      settings.setSourcePreloadCount('source', 20);
      void count(String comic, String source, int expected) {
        expect(
          settings.readerSettings(comic, source).preloadImageCount,
          expected,
        );
        expect(
          settings.getReaderSetting(comic, source, 'preloadImageCount'),
          expected,
        );
      }

      count('one', 'source', 20);
      count('two', 'source', 20);
      count('one', 'other', 7);
      count('one', 'bad', 6);
      count('one', 'local', 6);
      settings.setReaderSetting('one', 'source', 'preloadImageCount', 12);
      count('one', 'source', 12);
      count('two', 'source', 20);
      settings.setEnabledComicSpecificSettings('one', 'source', false);
      count('one', 'source', 20);
      settings.setSourcePreloadCount('source', null);
      count('one', 'source', 6);
      settings.setEnabledDeviceSpecificSettings(false);
      count('one', 'source', 4);
      count('one', 'other', 7);
      expect(settings['sourcePreloadImageCounts']['bad'], 'invalid');
      expect(
        ReaderSettings.resolve(
          global: {},
          sourcePreloadCount: 20,
          tvLowMemory: true,
        ).preloadImageCount,
        1,
      );
    },
  );

  test('chapter boundary hints default on and persist each enabled scope', () {
    expect(ReaderSettings.resolve(global: {}).showChapterDividers, isTrue);
    expect(
      ReaderSettings.resolve(
        global: {'showChapterDividers': 'invalid'},
      ).showChapterDividers,
      isTrue,
    );
    final stored =
        jsonDecode(
              jsonEncode({
                'global': {'showChapterDividers': false},
                'device': {'enabled': true, 'showChapterDividers': true},
                'comic': {'enabled': true, 'showChapterDividers': false},
              }),
            )
            as Map;
    ReaderSettings resolve() => ReaderSettings.resolve(
      global: stored['global'],
      device: stored['device'],
      comic: stored['comic'],
    );
    expect(resolve().showChapterDividers, isFalse);
    stored['comic']['enabled'] = false;
    expect(resolve().showChapterDividers, isTrue);
    stored['device']['enabled'] = false;
    expect(resolve().showChapterDividers, isFalse);
  });
  test(
    'unavailable image policy defaults off and inherits validated scope settings',
    () {
      final defaults = ReaderSettings.resolve(global: {});
      expect(defaults.autoReadingSkipUnavailableImages, false);
      expect(defaults.autoReadingImageWaitSeconds, 10);
      final global = {
        'autoReadingSkipUnavailableImages': true,
        'autoReadingImageWaitSeconds': 20,
      };
      final device = {
        'enabled': true,
        'autoReadingSkipUnavailableImages': false,
        'autoReadingImageWaitSeconds': 30,
      };
      final comic = <String, Object?>{
        'enabled': true,
        'autoReadingSkipUnavailableImages': true,
        'autoReadingImageWaitSeconds': 70,
      };
      var settings = ReaderSettings.resolve(
        global: global,
        device: device,
        comic: comic,
      );
      expect(settings.autoReadingSkipUnavailableImages, true);
      expect(settings.autoReadingImageWaitSeconds, 60);
      comic['enabled'] = false;
      settings = ReaderSettings.resolve(
        global: global,
        device: device,
        comic: comic,
      );
      expect(settings.autoReadingSkipUnavailableImages, false);
      expect(settings.autoReadingImageWaitSeconds, 30);
      device['enabled'] = false;
      settings = ReaderSettings.resolve(
        global: global,
        device: device,
        comic: comic,
      );
      expect(settings.autoReadingSkipUnavailableImages, true);
      expect(settings.autoReadingImageWaitSeconds, 20);
      expect(
        ReaderSettings.resolve(
          global: {'autoReadingImageWaitSeconds': -1},
        ).autoReadingImageWaitSeconds,
        1,
      );
    },
  );
  test('scope precedence skips nulls and disabled overrides', () {
    final global = {'readerSideMargin': 5, 'limitImageWidth': true};
    final device = {'enabled': true, 'readerSideMargin': 10};
    final comic = <String, Object?>{'enabled': true, 'readerSideMargin': 20};
    expect(
      ReaderSettings.resolve(
        global: global,
        device: device,
        comic: comic,
      ).readerSideMargin,
      20,
    );
    comic['readerSideMargin'] = null;
    expect(
      ReaderSettings.resolve(
        global: global,
        device: device,
        comic: comic,
      ).readerSideMargin,
      10,
    );
    device['enabled'] = false;
    expect(
      ReaderSettings.resolve(
        global: global,
        device: device,
        comic: comic,
      ).readerSideMargin,
      5,
    );
  });

  test(
    'manual comic mode and automatic device mode keep independent scopes',
    () {
      final global = {
        'autoReaderMode': true,
        'pagedReaderMode': 'galleryRightToLeft',
      };
      final comic = <String, Object?>{
        'enabled': false,
        'readerModeOverride': 'galleryTopToBottom',
      };
      expect(
        ReaderSettings.resolve(
          global: global,
          comic: comic,
          layout: ComicLayout.paged,
        ).readerMode,
        'galleryTopToBottom',
      );
      comic['readerModeOverride'] = 'default';
      expect(
        ReaderSettings.resolve(
          global: global,
          comic: comic,
          layout: ComicLayout.paged,
        ).readerMode,
        'galleryRightToLeft',
      );
    },
  );

  test('legacy long press action inherits at each enabled scope', () {
    final global = {'enableLongPressToZoom': true};
    final device = {'enabled': true, 'enableLongPressToZoom': false};
    final comic = <String, Object?>{
      'enabled': true,
      'longPressAction': 'autoReading',
    };
    expect(
      ReaderSettings.resolve(
        global: global,
        device: device,
        comic: comic,
      ).longPressAction,
      'autoReading',
    );
    comic['longPressAction'] = null;
    expect(
      ReaderSettings.resolve(
        global: global,
        device: device,
        comic: comic,
      ).longPressAction,
      'none',
    );
  });

  test(
    'invalid numeric and enum values cannot escape into reading policies',
    () {
      final settings = ReaderSettings.resolve(
        global: {
          'readerSideMargin': 500,
          'autoScrollSpeed': double.nan,
          'eInkRefreshInterval': -5,
          'readerScreenPicNumberForPortrait': 'broken',
          'readerMode': 'unknown',
          'longPressZoomPosition': 3,
        },
      );
      expect(settings.readerSideMargin, 30);
      expect(settings.autoScrollSpeed, 80);
      expect(settings.eInkRefreshInterval, 1);
      expect(settings.readerScreenPicNumberForPortrait, 1);
      expect(settings.readerMode, 'waterfallTopToBottom');
      expect(settings.longPressZoomPosition, 'press');
    },
  );

  test('snapshot neither changes persistence nor follows later mutations', () {
    final global = <String, Object?>{
      'autoScrollSpeed': 120,
      'unknownField': 'keep',
    };
    final before = jsonEncode(global);
    final snapshot = ReaderSettings.resolve(global: global);
    expect(jsonEncode(global), before);
    global['autoScrollSpeed'] = 240;
    expect(snapshot.autoScrollSpeed, 120);
    expect(global['unknownField'], 'keep');
  });

  test(
    'stored settings adapter agrees with legacy precedence and stays live',
    () {
      final settings = appdata.settings;
      final previous =
          jsonDecode(jsonEncode(appdata.toJson()['settings'])) as Map;
      addTearDown(
        () => previous.forEach((key, value) => settings[key] = value),
      );
      settings['deviceId'] = 'snapshot-test';
      settings['comicSpecificSettings'] = <String, dynamic>{};
      settings['deviceSpecificSettings'] = <String, dynamic>{};
      settings['autoScrollSpeed'] = 100;
      for (final enabled in [false, true]) {
        settings.setEnabledDeviceSpecificSettings(enabled);
        settings.setDeviceReaderSetting('autoScrollSpeed', 200);
        settings.setEnabledComicSpecificSettings('comic', 'source', enabled);
        settings.setReaderSetting('comic', 'source', 'autoScrollSpeed', 300);
        expect(
          settings.readerSettings('comic', 'source').autoScrollSpeed,
          settings.getReaderSetting('comic', 'source', 'autoScrollSpeed'),
        );
      }
    },
  );
}

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:venera_next/foundation/app.dart';
import 'package:venera_next/foundation/appdata.dart';
import 'package:venera_next/foundation/reader_menu_lock.dart';

void main() {
  test(
    'missing, malformed and future placement data use reachable defaults',
    () {
      for (final data in <Map<String, dynamic>>[
        {},
        {ReaderMenuLockPreferences.storageKey: 'invalid'},
        {
          ReaderMenuLockPreferences.storageKey: {'version': 2},
        },
        {
          ReaderMenuLockPreferences.storageKey: {
            'version': 1,
            'portrait': {'edge': 'unknown', 'fraction': 0.1},
            'landscape': false,
            'hintShown': 'true',
          },
        },
      ]) {
        final preferences = ReaderMenuLockPreferences.fromStorage(data);
        expect(preferences.portrait, ReaderMenuLockPosition.defaultPosition);
        expect(preferences.landscape, ReaderMenuLockPosition.defaultPosition);
        expect(preferences.hintShown, isFalse);
      }
    },
  );

  test(
    'untrusted fractions cannot create non-finite or off-screen placement',
    () {
      for (final value in [double.nan, double.infinity, false, '0.8', null]) {
        final position = ReaderMenuLockPosition.fromJson({
          'edge': 'left',
          'fraction': value,
        });
        expect(position.normalizedFraction, 0.5);
        expect(() => jsonEncode(position.toJson()), returnsNormally);
      }
      expect(
        ReaderMenuLockPosition.fromJson({
          'edge': 'top',
          'fraction': -3,
        }).fraction,
        0,
      );
      expect(
        ReaderMenuLockPosition.fromJson({
          'edge': 'bottom',
          'fraction': 12,
        }).fraction,
        1,
      );
    },
  );

  test('portrait edits and resets preserve landscape and first-use state', () {
    final data = <String, dynamic>{
      'unrelated': {'value': 8},
    };
    const landscape = ReaderMenuLockPosition(
      ReaderMenuLockEdge.bottom,
      fraction: 0.2,
    );
    ReaderMenuLockPreferences.writePosition(
      data,
      isLandscape: true,
      position: landscape,
    );
    ReaderMenuLockPreferences.markHintShown(data);
    ReaderMenuLockPreferences.writePosition(
      data,
      isLandscape: false,
      position: const ReaderMenuLockPosition(
        ReaderMenuLockEdge.left,
        fraction: 0.8,
      ),
    );
    ReaderMenuLockPreferences.writePosition(
      data,
      isLandscape: false,
      position: ReaderMenuLockPosition.defaultPosition,
    );
    final restored = ReaderMenuLockPreferences.fromStorage(
      jsonDecode(jsonEncode(data)) as Map<String, dynamic>,
    );
    expect(restored.portrait, ReaderMenuLockPosition.defaultPosition);
    expect(restored.landscape, landscape);
    expect(restored.hintShown, isTrue);
    expect(data['unrelated'], {'value': 8});
  });

  test(
    'queued position and hint saves merge on disk without entering backups',
    () async {
      final root = Directory.systemTemp.createTempSync('reader-menu-lock-');
      final previousImplicit = appdata.implicitData;
      App.dataPath = root.path;
      appdata.implicitData = {'unrelated': 9};
      final entered = Completer<void>(), release = Completer<void>();
      final blocked = appdata.runPersistenceMaintenance((_) async {
        entered.complete();
        await release.future;
      });
      await entered.future;
      const portrait = ReaderMenuLockPosition(
        ReaderMenuLockEdge.left,
        fraction: 0.7,
      );
      const landscape = ReaderMenuLockPosition(
        ReaderMenuLockEdge.top,
        fraction: 0.3,
      );
      final saves = Future.wait([
        appdata.updateImplicit(
          (draft) => ReaderMenuLockPreferences.writePosition(
            draft,
            isLandscape: false,
            position: portrait,
          ),
        ),
        appdata.updateImplicit(
          (draft) => ReaderMenuLockPreferences.writePosition(
            draft,
            isLandscape: true,
            position: landscape,
          ),
        ),
        appdata.updateImplicit(ReaderMenuLockPreferences.markHintShown),
      ]);
      try {
        await pumpEventQueue();
        expect(appdata.implicitData, {'unrelated': 9});
        release.complete();
        await blocked;
        await saves;
        final persisted =
            jsonDecode(
                  File('${root.path}/implicitData.json').readAsStringSync(),
                )
                as Map<String, dynamic>;
        final preferences = ReaderMenuLockPreferences.fromStorage(persisted);
        expect(preferences.portrait, portrait);
        expect(preferences.landscape, landscape);
        expect(preferences.hintShown, isTrue);
        expect(persisted['unrelated'], 9);
        expect(
          (appdata.toJson()['settings'] as Map).containsKey(
            ReaderMenuLockPreferences.storageKey,
          ),
          isFalse,
        );
      } finally {
        if (!release.isCompleted) release.complete();
        await blocked;
        await saves;
        appdata.implicitData = previousImplicit;
        App.dataPath = Directory.systemTemp.path;
        root.deleteSync(recursive: true);
      }
    },
  );
}

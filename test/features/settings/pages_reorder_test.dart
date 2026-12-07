import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera_next/features/settings/settings.dart';
import 'package:venera_next/foundation/app.dart';
import 'package:venera_next/foundation/appdata.dart';

List<String> _pageOrder(String settingKey) =>
    (appdata.settings[settingKey] as List).whereType<String>().toList();

Finder _handle(String key) => find.descendant(
  of: find.byKey(ValueKey(key)),
  matching: find.byIcon(Icons.drag_handle),
);

void _expectVisibleOrder(WidgetTester tester, List<String> expected) {
  for (var i = 0; i < expected.length - 1; i++) {
    expect(
      tester.getTopLeft(find.byKey(ValueKey(expected[i]))).dy,
      lessThan(tester.getTopLeft(find.byKey(ValueKey(expected[i + 1]))).dy),
    );
  }
}

void _setUpPages(String settingKey, int count) {
  final directory = Directory.systemTemp.createTempSync('venera-page-order-');
  final previous = appdata.settings[settingKey];
  App.dataPath = directory.path;
  appdata.settings[settingKey] = [
    '',
    for (var i = 0; i < count; i++) 'page-$i',
  ];
  addTearDown(() {
    appdata.settings[settingKey] = previous;
    directory.deleteSync(recursive: true);
  });
}

Future<(TestGesture, Offset)> _holdPage(
  WidgetTester tester,
  String key,
  PointerDeviceKind kind,
) async {
  final handle = _handle(key);
  if (handle.evaluate().isEmpty) {
    await tester.scrollUntilVisible(
      handle,
      80,
      scrollable: find
          .descendant(
            of: find.byType(CustomScrollView),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.pumpAndSettle();
  }
  await tester.ensureVisible(find.byKey(ValueKey(key)));
  await tester.pumpAndSettle();
  final origin = tester.getCenter(handle);
  final gesture = await tester.startGesture(origin, kind: kind);
  await tester.pump(kLongPressTimeout + const Duration(milliseconds: 50));
  await gesture.moveBy(const Offset(0, kTouchSlop + 2));
  await tester.pump(const Duration(milliseconds: 16));
  return (gesture, origin);
}

Future<void> _dragPage(
  WidgetTester tester,
  String from,
  String to,
  PointerDeviceKind kind,
) async {
  final (gesture, origin) = await _holdPage(tester, from, kind);
  final target = tester.getRect(find.byKey(ValueKey(to)));
  await gesture.moveTo(Offset(origin.dx, target.center.dy - 4));
  await tester.pump(const Duration(milliseconds: 300));
  await gesture.up();
  await tester.pumpAndSettle();
  await _flushSettings(tester);
  await tester.pumpAndSettle();
}

Future<void> _reloadPages(
  WidgetTester tester,
  String settingKey,
  Widget Function() buildPages,
  List<String> expected,
) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump();
  await _flushSettings(tester);
  await tester.runAsync(() async {
    appdata.settings[settingKey] = <String>[];
    await appdata.loadDataForTesting(App.dataPath);
  });
  expect(appdata.settings[settingKey], expected);
  await tester.pumpWidget(MaterialApp(home: buildPages()));
  await tester.pumpAndSettle();
  _expectVisibleOrder(tester, expected.take(3).toList());
  expect(tester.takeException(), isNull);
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump();
  await _flushSettings(tester);
}

Future<void> _flushSettings(WidgetTester tester) async {
  var completed = false;
  // Join the UI's actual writes without persisting another snapshot that could
  // hide a missing save and add unrelated I/O before the reload assertions.
  final saved = appdata
      .runPersistenceMaintenance((_) async {})
      .whenComplete(() => completed = true);
  // File I/O uses real time; its widget callbacks still need the test clock.
  for (var i = 0; i < 500 && !completed; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump();
  }
  expect(
    completed,
    isTrue,
    reason: 'Settings writes must finish before reload',
  );
  await saved;
}

void main() {
  testWidgets(
    'page selectors persist drag order across input and layout changes',
    (tester) async {
      tester.view.physicalSize = const Size(800, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      // Appdata owns a shared write queue, so exercise selectors in one lifecycle.
      for (final (settingKey, buildPages) in [
        ('explore_pages', setExplorePagesWidget),
        ('categories', setCategoryPagesWidget),
        ('favorites', setFavoritesPagesWidget),
        ('searchSources', setSearchSourcesWidget),
      ]) {
        for (final kind in [PointerDeviceKind.mouse, PointerDeviceKind.touch]) {
          _setUpPages(settingKey, 4);

          await tester.pumpWidget(MaterialApp(home: buildPages()));
          await tester.pumpAndSettle();
          expect(find.byKey(const ValueKey('')), findsNothing);
          _expectVisibleOrder(tester, ['page-0', 'page-1', 'page-2', 'page-3']);
          expect(_pageOrder(settingKey), [
            '',
            'page-0',
            'page-1',
            'page-2',
            'page-3',
          ]);

          await _dragPage(tester, 'page-0', 'page-2', kind);
          const expected = ['page-1', 'page-2', 'page-0', 'page-3'];
          expect(
            _pageOrder(settingKey),
            expected,
            reason: '$settingKey ${kind.name}',
          );
          _expectVisibleOrder(tester, expected);
          await _reloadPages(tester, settingKey, buildPages, expected);
        }
      }

      _setUpPages('explore_pages', 30);
      tester.view.physicalSize = const Size(480, 600);

      await tester.pumpWidget(MaterialApp(home: setExplorePagesWidget()));
      await tester.pumpAndSettle();
      final controller = tester
          .widget<CustomScrollView>(find.byType(CustomScrollView))
          .controller!;
      final viewport = tester.getRect(find.byType(CustomScrollView));
      final (gesture, origin) = await _holdPage(
        tester,
        'page-3',
        PointerDeviceKind.mouse,
      );
      final beforeDragOffset = controller.offset;
      await gesture.moveTo(Offset(origin.dx, viewport.bottom - 10));
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(controller.offset, greaterThan(beforeDragOffset));
      await gesture.up();
      await tester.pumpAndSettle();
      await _flushSettings(tester);
      await tester.pumpAndSettle();
      final beforeResize = _pageOrder('explore_pages');
      expect(beforeResize, hasLength(30));
      expect(beforeResize.toSet(), {for (var i = 0; i < 30; i++) 'page-$i'});
      expect(beforeResize.indexOf('page-3'), greaterThan(3));

      tester.view.physicalSize = const Size(820, 500);
      await tester.pumpAndSettle();
      controller.jumpTo(0);
      await tester.pumpAndSettle();
      expect(_pageOrder('explore_pages'), beforeResize);
      _expectVisibleOrder(tester, beforeResize.take(3).toList());
      await _dragPage(
        tester,
        beforeResize[0],
        beforeResize[2],
        PointerDeviceKind.touch,
      );
      final expected = List<String>.from(beforeResize);
      expected.insert(2, expected.removeAt(0));
      expect(_pageOrder('explore_pages'), expected);
      await _reloadPages(
        tester,
        'explore_pages',
        setExplorePagesWidget,
        expected,
      );
    },
  );
}

import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera_next/components/settings_save_state.dart';
import 'package:venera_next/features/reader/menu_lock_control.dart';
import 'package:venera_next/features/reader/menu_lock_geometry.dart';
import 'package:venera_next/foundation/appdata.dart';
import 'package:venera_next/foundation/app_language.dart';
import 'package:venera_next/foundation/app_locale.dart';
import 'package:venera_next/foundation/image_work.dart';
import 'package:venera_next/foundation/reader_menu_lock.dart';
import 'package:venera_next/foundation/translations.dart';

import '../../support/ui_regression_capture.dart';

const _lock = ValueKey('reader-menu-unlock');

class _Fixture {
  final control = GlobalKey<ReaderMenuLockControlState>();
  final repaint = GlobalKey();
  final work = ImageWork();
  final changes = ValueNotifier(0);
  final scroll = ScrollController();
  final data = <String, dynamic>{};
  final saves = <(bool, ReaderMenuLockPosition)>[];
  Size size = const Size(375, 667);
  double textScale = 1;
  Brightness brightness = Brightness.light;
  bool visible = true, reduceMotion = true;
  String identity = 'book';
  int unlocks = 0, contentTaps = 0, hintSaves = 0;
  Object? saveError;
  Completer<void>? saveGate;

  ReaderMenuLockPreferences get preferences =>
      ReaderMenuLockPreferences.fromStorage(data);

  Future<void> mount(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(brightness: brightness, fontFamily: uiRegressionFont),
        locale: appLocale,
        supportedLocales: [
          for (final language in AppLanguage.values) language.locale,
        ],
        localizationsDelegates: const [
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        // Modal routes must inherit the same simulated accessibility settings.
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            padding: const EdgeInsets.fromLTRB(16, 24, 12, 20),
            viewPadding: const EdgeInsets.fromLTRB(0, 24, 0, 20),
            systemGestureInsets: const EdgeInsets.symmetric(horizontal: 20),
            textScaler: TextScaler.linear(textScale),
            disableAnimations: reduceMotion,
          ),
          child: RepaintBoundary(key: repaint, child: child!),
        ),
        home: ValueListenableBuilder(
          valueListenable: changes,
          builder: (context, _, _) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              padding: const EdgeInsets.fromLTRB(16, 24, 12, 20),
              viewPadding: const EdgeInsets.fromLTRB(0, 24, 0, 20),
              systemGestureInsets: const EdgeInsets.symmetric(horizontal: 20),
              textScaler: TextScaler.linear(textScale),
              disableAnimations: reduceMotion,
            ),
            child: RepaintBoundary(
              child: Scaffold(
                body: Stack(
                  children: [
                    Positioned.fill(
                      child: GestureDetector(
                        onTap: () => contentTaps++,
                        child: SingleChildScrollView(
                          controller: scroll,
                          child: const SizedBox(
                            height: 2000,
                            child: ColoredBox(color: Color(0xff758473)),
                          ),
                        ),
                      ),
                    ),
                    Positioned.fill(
                      child: SettingsSaveScope(
                        work: work,
                        child: ReaderMenuLockControl(
                          key: control,
                          visible: visible,
                          identity: identity,
                          readPreferences: () => preferences,
                          savePosition:
                              ({
                                required isLandscape,
                                required position,
                              }) async {
                                saves.add((isLandscape, position));
                                if (saveError case final error?) throw error;
                                await saveGate?.future;
                                ReaderMenuLockPreferences.writePosition(
                                  data,
                                  isLandscape: isLandscape,
                                  position: position,
                                );
                              },
                          markHintShown: () async {
                            hintSaves++;
                            ReaderMenuLockPreferences.markHintShown(data);
                          },
                          onUnlock: () {
                            unlocks++;
                            visible = false;
                            changes.value++;
                          },
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> resize(WidgetTester tester, Size next) async {
    size = next;
    tester.view.physicalSize = size;
    await tester.pumpAndSettle();
  }

  Future<TestGesture> hold(WidgetTester tester) async {
    final gesture = await tester.startGesture(
      tester.getCenter(find.byKey(_lock)),
    );
    await tester.pump(kLongPressTimeout + const Duration(milliseconds: 30));
    return gesture;
  }

  Future<void> drag(WidgetTester tester, Offset point) async {
    final gesture = await hold(tester);
    await gesture.moveTo(point);
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();
  }

  Future<void> dispose(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await work.dispose();
    scroll.dispose();
    changes.dispose();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  Object? previousLanguage;
  setUpAll(AppTranslation.init);
  setUpAll(loadUiRegressionFonts);
  setUp(() {
    previousLanguage = appdata.settings['language'];
    appdata.settings['language'] = 'en-US';
  });
  tearDown(() => appdata.settings['language'] = previousLanguage);

  test(
    'safe placement respects native insets, gesture areas and reader info',
    () {
      final geometry = ReaderMenuLockGeometry.resolve(
        size: const Size(400, 800),
        padding: const EdgeInsets.fromLTRB(10, 20, 12, 16),
        viewPadding: const EdgeInsets.fromLTRB(0, 34, 0, 24),
        systemGestureInsets: const EdgeInsets.fromLTRB(24, 0, 24, 32),
        bottomClearance: 40,
      );
      expect(geometry.bounds, const Rect.fromLTRB(32, 42, 320, 672));
      for (final edge in ReaderMenuLockEdge.values) {
        final target = geometry.offset(ReaderMenuLockPosition(edge));
        final rect = target & const Size.square(48);
        expect(rect.left, greaterThanOrEqualTo(32));
        expect(rect.top, greaterThanOrEqualTo(42));
        expect(rect.right, lessThanOrEqualTo(368));
        expect(rect.bottom, lessThanOrEqualTo(720));
      }
      expect(
        geometry
            .snap(
              const Offset(320, 42),
              preferredEdge: ReaderMenuLockEdge.right,
            )
            .edge,
        ReaderMenuLockEdge.right,
      );
      expect(
        geometry
            .snap(const Offset(320, 42), preferredEdge: ReaderMenuLockEdge.top)
            .edge,
        ReaderMenuLockEdge.top,
      );
    },
  );

  test('a narrow resized window still has finite reachable placement', () {
    final geometry = ReaderMenuLockGeometry.resolve(
      size: const Size(60, 80),
      padding: const EdgeInsets.all(60),
    );
    for (final edge in ReaderMenuLockEdge.values) {
      final point = geometry.offset(
        ReaderMenuLockPosition(edge, fraction: double.nan),
      );
      expect(point, const Offset(6, 16));
      expect(point.dx + 48, lessThanOrEqualTo(60));
      expect(point.dy + 48, lessThanOrEqualTo(80));
    }
  });

  for (final (edge, destination) in [
    (ReaderMenuLockEdge.left, const Offset(0, 480)),
    (ReaderMenuLockEdge.top, const Offset(150, 0)),
    (ReaderMenuLockEdge.right, const Offset(375, 450)),
    (ReaderMenuLockEdge.bottom, const Offset(140, 667)),
  ]) {
    testWidgets(
      'holding and dropping at ${edge.name} preserves lock and touch target',
      (tester) async {
        final f = _Fixture();
        await f.mount(tester);
        await f.drag(tester, destination);
        expect(f.saves.single.$1, isFalse);
        expect(f.preferences.portrait.edge, edge);
        expect(f.preferences.portrait.fraction, isNot(0.5));
        expect(f.unlocks, 0);
        expect(f.contentTaps, 0);
        final rect = tester.getRect(find.byKey(_lock));
        expect(rect.size, const Size.square(48));
        expect(rect.left, greaterThanOrEqualTo(28));
        expect(rect.top, greaterThanOrEqualTo(32));
        expect(rect.right, lessThanOrEqualTo(347));
        expect(rect.bottom, lessThanOrEqualTo(639));
        await tester.dragFrom(const Offset(180, 300), const Offset(0, -140));
        await tester.pumpAndSettle();
        expect(f.scroll.offset, greaterThan(0));
        await tester.tap(find.byKey(_lock));
        await tester.pumpAndSettle();
        expect(f.unlocks, 1);
        expect(f.contentTaps, 0);
        await f.dispose(tester);
      },
    );
  }

  testWidgets(
    'fast swipes and cancelled holds neither save placement nor unlock',
    (tester) async {
      final f = _Fixture();
      await f.mount(tester);
      final original = tester.getRect(find.byKey(_lock));
      await tester.drag(find.byKey(_lock), const Offset(-100, 0));
      await tester.pumpAndSettle();
      expect(tester.getRect(find.byKey(_lock)), original);
      final held = await f.hold(tester);
      await held.moveTo(const Offset(80, 120));
      await tester.pump();
      await held.cancel();
      await tester.pumpAndSettle();
      expect(tester.getRect(find.byKey(_lock)), original);
      expect(f.saves, isEmpty);
      expect(f.unlocks, 0);
      expect(f.contentTaps, 0);
      await f.dispose(tester);
    },
  );

  testWidgets('rotating during a hold discards its old viewport coordinates', (
    tester,
  ) async {
    final f = _Fixture();
    await f.mount(tester);
    final held = await f.hold(tester);
    await held.moveTo(const Offset(40, 400));
    await tester.pump();
    await f.resize(tester, const Size(667, 375));
    await held.up();
    await tester.pumpAndSettle();
    expect(f.saves, isEmpty);
    expect(f.preferences.landscape, ReaderMenuLockPosition.defaultPosition);
    expect(f.unlocks, 0);
    expect(tester.getRect(find.byKey(_lock)).right, 639);
    await f.dispose(tester);
  });

  testWidgets(
    'orientation placements and first-use hint survive another reader',
    (tester) async {
      final f = _Fixture();
      await f.mount(tester);
      await f.drag(tester, const Offset(0, 480));
      final portrait = f.preferences.portrait;
      final originalRect = tester.getRect(find.byKey(_lock));
      await f.resize(tester, const Size(667, 375));
      await f.drag(tester, const Offset(260, 375));
      final landscape = f.preferences.landscape;
      expect(landscape.edge, ReaderMenuLockEdge.bottom);
      expect(f.preferences.portrait, portrait);
      await f.resize(tester, const Size(375, 667));
      expect(tester.getRect(find.byKey(_lock)), originalRect);
      await tester.pumpWidget(const SizedBox());
      f.identity = 'another book';
      await f.mount(tester);
      expect(tester.getRect(find.byKey(_lock)), originalRect);
      expect(f.hintSaves, 1);
      expect(f.preferences.landscape, landscape);
      await f.dispose(tester);
    },
  );

  testWidgets('idle lock stays unobtrusive and pressing gives feedback', (
    tester,
  ) async {
    final f = _Fixture()..reduceMotion = false;
    await f.mount(tester);
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    final face = tester.widget<AnimatedContainer>(
      find.byKey(const ValueKey('reader-menu-lock-face')),
    );
    final idleAlpha = (face.decoration! as BoxDecoration).color!.a;
    expect(idleAlpha, lessThan(0.1));
    expect(tester.getSize(find.byKey(_lock)), const Size.square(48));
    expect(
      tester.getSize(find.byKey(const ValueKey('reader-menu-lock-face'))),
      const Size.square(36),
    );
    final press = await tester.startGesture(
      tester.getCenter(find.byKey(_lock)),
    );
    await tester.pump(const Duration(milliseconds: 200));
    final pressed = tester.widget<AnimatedContainer>(
      find.byKey(const ValueKey('reader-menu-lock-face')),
    );
    expect(
      (pressed.decoration! as BoxDecoration).color!.a,
      greaterThan(idleAlpha),
    );
    await press.up();
    await tester.pumpAndSettle();
    expect(f.unlocks, 1);
    expect(f.contentTaps, 0);
    await f.dispose(tester);
  });

  testWidgets('keyboard focus keeps lock visible and Enter unlocks', (
    tester,
  ) async {
    final f = _Fixture();
    await f.mount(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    final face = tester.widget<AnimatedContainer>(
      find.byKey(const ValueKey('reader-menu-lock-face')),
    );
    expect((face.decoration! as BoxDecoration).color!.a, greaterThan(0.5));
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(f.unlocks, 1);
    await f.dispose(tester);
  });

  for (final brightness in Brightness.values) {
    testWidgets('idle lock retains icon contrast in $brightness', (
      tester,
    ) async {
      final f = _Fixture()..brightness = brightness;
      await f.mount(tester);
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
      final icon = tester.widget<Icon>(
        find.descendant(
          of: find.byKey(const ValueKey('reader-menu-lock-face')),
          matching: find.byType(Icon),
        ),
      );
      final foreground = icon.color!.computeLuminance();
      expect(icon.shadows, isNotEmpty);
      for (final outline in icon.shadows!) {
        final background = outline.color.computeLuminance();
        final contrast = foreground > background
            ? (foreground + 0.05) / (background + 0.05)
            : (background + 0.05) / (foreground + 0.05);
        expect(contrast, greaterThanOrEqualTo(3));
      }
      await captureUiRegression(
        tester,
        f.repaint,
        'menu-lock-idle-${brightness.name}',
      );
      await f.dispose(tester);
    });
  }

  testWidgets('accepted placement save remains owned after reader removal', (
    tester,
  ) async {
    final f = _Fixture();
    await f.mount(tester);
    f.saveGate = Completer<void>();
    await f.drag(tester, const Offset(0, 480));
    var closed = false;
    final closing = f.work.dispose().then((_) => closed = true);
    await tester.pump();
    expect(closed, isFalse);
    await tester.pumpWidget(const SizedBox());
    f.saveGate!.complete();
    await closing;
    expect(f.preferences.portrait.edge, ReaderMenuLockEdge.left);
    expect(closed, isTrue);
    f.scroll.dispose();
    f.changes.dispose();
  });

  testWidgets(
    'failed placement can retry its captured orientation after rotation',
    (tester) async {
      final f = _Fixture();
      await f.mount(tester);
      f.saveError = StateError('placement write failed');
      await f.drag(tester, const Offset(0, 480));
      expect(f.control.currentState!.hasSettingsSaveError, isTrue);
      await f.resize(tester, const Size(667, 375));
      f.saveError = null;
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();
      expect(f.saves.map((save) => save.$1), [false, false]);
      expect(f.preferences.portrait.edge, ReaderMenuLockEdge.left);
      expect(f.preferences.landscape, ReaderMenuLockPosition.defaultPosition);
      expect(f.control.currentState!.hasSettingsSaveError, isFalse);
      await f.dispose(tester);
    },
  );

  for (final scenario in [
    (
      language: 'zh-CN',
      title: '菜单锁位置',
      size: const Size(375, 667),
      brightness: Brightness.light,
    ),
    (
      language: 'zh-TW',
      title: '選單鎖位置',
      size: const Size(375, 667),
      brightness: Brightness.dark,
    ),
    (
      language: 'en-US',
      title: 'Menu lock position',
      size: const Size(1024, 768),
      brightness: Brightness.light,
    ),
    (
      language: 'de-DE',
      title: 'Schloss bewegen',
      size: const Size(375, 667),
      brightness: Brightness.light,
    ),
    (
      language: 'ja-JP',
      title: 'メニューロックの位置',
      size: const Size(667, 375),
      brightness: Brightness.dark,
    ),
  ]) {
    testWidgets(
      'quick placement remains scrollable at large text in ${scenario.language}',
      (tester) async {
        appdata.settings['language'] = scenario.language;
        final f = _Fixture()
          ..visible = false
          ..size = scenario.size
          ..brightness = scenario.brightness
          ..textScale = 2;
        await f.mount(tester);
        final opening = f.control.currentState!.openPositionPanel();
        await tester.pumpAndSettle();
        expect(find.text(scenario.title), findsOneWidget);
        if (scenario.language != 'en-US') {
          expect(find.text('Menu lock position'), findsNothing);
        }
        expect(
          MediaQuery.textScalerOf(
            tester.element(find.byType(AlertDialog)),
          ).scale(14),
          28,
        );
        final close = tester.getRect(find.text('Close'.tl));
        expect(close.bottom, lessThanOrEqualTo(f.size.height));
        await captureUiRegression(
          tester,
          f.repaint,
          'menu-lock-position-${scenario.language}',
        );
        final bottom = find.byKey(
          const ValueKey('reader-menu-lock-place-bottom'),
        );
        await tester.ensureVisible(bottom);
        await tester.pumpAndSettle();
        await tester.tap(bottom);
        await tester.pumpAndSettle();
        await opening;
        expect(
          f.preferences
              .position(isLandscape: f.size.width > f.size.height)
              .edge,
          ReaderMenuLockEdge.bottom,
        );
        expect(f.unlocks, 0);
        expect(tester.takeException(), isNull);
        await f.dispose(tester);
      },
    );
  }

  testWidgets('quick reset changes only the orientation named in the dialog', (
    tester,
  ) async {
    final f = _Fixture()..visible = false;
    ReaderMenuLockPreferences.writePosition(
      f.data,
      isLandscape: false,
      position: const ReaderMenuLockPosition(
        ReaderMenuLockEdge.left,
        fraction: 0.8,
      ),
    );
    const landscape = ReaderMenuLockPosition(
      ReaderMenuLockEdge.bottom,
      fraction: 0.2,
    );
    ReaderMenuLockPreferences.writePosition(
      f.data,
      isLandscape: true,
      position: landscape,
    );
    await f.mount(tester);
    final opening = f.control.currentState!.openPositionPanel();
    await tester.pumpAndSettle();
    await f.resize(tester, const Size(667, 375));
    await tester.tap(find.byKey(const ValueKey('reader-menu-lock-reset')));
    await tester.pumpAndSettle();
    await opening;
    expect(f.preferences.portrait, ReaderMenuLockPosition.defaultPosition);
    expect(f.preferences.landscape, landscape);
    await f.dispose(tester);
  });
}

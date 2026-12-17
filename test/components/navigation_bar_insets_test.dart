import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera_next/app_shell/main_page.dart';
import 'package:venera_next/components/gesture.dart';
import 'package:venera_next/components/navigation_bar.dart';
import 'package:venera_next/components/system_bar_insets.dart';
import 'package:venera_next/components/tv_navigation.dart';
import 'package:venera_next/features/settings/home_layout.dart';
import 'package:venera_next/features/settings/settings_page.dart';
import 'package:venera_next/features/sync/data_sync_scope.dart';
import 'package:venera_next/foundation/app_language.dart';
import 'package:venera_next/foundation/app_locale.dart';
import 'package:venera_next/foundation/app_page_route.dart';
import 'package:venera_next/foundation/app_profile.dart';
import 'package:venera_next/foundation/appdata.dart';
import 'package:venera_next/foundation/harmonyos.dart';
import 'package:venera_next/foundation/translations.dart';
import 'package:venera_next/routing/app_navigation.dart';

import '../support/data_sync_fixture.dart';
import '../support/ui_regression_capture.dart';

class _PaneHarness {
  _PaneHarness(EdgeInsets padding, {this.pageBuilder})
    : insets = ValueNotifier(padding);

  final Widget Function(int)? pageBuilder;
  final navigation = GlobalKey<NavigatorState>();
  final observer = NaviObserver();
  final boundary = GlobalKey();
  final ValueNotifier<EdgeInsets> insets;
  int searches = 0;
  int settings = 0;
  int pageChanges = 0;
  MediaQueryData? contentMedia;

  Widget app({
    bool restoreTop = false,
    bool tv = false,
    bool dark = false,
    double scale = 1,
  }) => RepaintBoundary(
    key: boundary,
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      locale: appLocale,
      supportedLocales: AppLanguage.supportedLocales,
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: ThemeData(
        fontFamily: uiRegressionFont,
        colorScheme: ColorScheme.fromSeed(
          seedColor: Colors.green,
          brightness: dark ? Brightness.dark : Brightness.light,
        ),
      ),
      builder: (context, child) => ValueListenableBuilder<EdgeInsets>(
        valueListenable: insets,
        builder: (_, padding, _) {
          final media = MediaQuery.of(context).copyWith(
            padding: padding,
            viewPadding: padding,
            textScaler: TextScaler.linear(scale),
            disableAnimations: true,
          );
          return MediaQuery(
            data: restoreTop ? restoreAndroidStatusBarInsets(media) : media,
            child: TvNavigation(enabled: tv ? true : null, child: child!),
          );
        },
      ),
      home: NaviPane(
        initialPage: 1,
        observer: observer,
        navigatorKey: navigation,
        paneItems: [
          PaneItemEntry(
            label: 'Home'.tl,
            icon: Icons.home_outlined,
            activeIcon: Icons.home,
          ),
          PaneItemEntry(
            label: 'Favorites'.tl,
            icon: Icons.local_activity_outlined,
            activeIcon: Icons.local_activity,
          ),
          PaneItemEntry(
            label: 'Explore'.tl,
            icon: Icons.explore_outlined,
            activeIcon: Icons.explore,
          ),
          PaneItemEntry(
            label: 'Categories'.tl,
            icon: Icons.category_outlined,
            activeIcon: Icons.category,
          ),
        ],
        onPageChanged: (_) => pageChanges++,
        paneActions: [
          PaneActionEntry(
            label: 'Search'.tl,
            icon: Icons.search,
            onTap: () => searches++,
          ),
          PaneActionEntry(
            label: 'Settings'.tl,
            icon: Icons.settings,
            onTap: () {
              settings++;
              navigation.currentState!.push<void>(
                AppPageRoute(builder: (_) => const SettingsPage()),
              );
            },
          ),
        ],
        pageBuilder:
            pageBuilder ??
            (_) => Builder(
              builder: (context) {
                contentMedia = MediaQuery.of(context);
                return Scaffold(body: Center(child: Text('Favorites'.tl)));
              },
            ),
      ),
    ),
  );

  Future<void> mount(
    WidgetTester tester,
    Size size, {
    bool restoreTop = false,
    bool tv = false,
    bool dark = false,
    double scale = 1,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(insets.dispose);
    final previous = appNavigation.mainNavigatorKey;
    appNavigation.mainNavigatorKey = navigation;
    addTearDown(() => appNavigation.mainNavigatorKey = previous);
    await tester.pumpWidget(
      app(restoreTop: restoreTop, tv: tv, dark: dark, scale: scale),
    );
    await tester.pumpAndSettle();
  }
}

Finder _action(IconData icon, {bool visible = true}) => find
    .ancestor(
      of: visible ? find.byIcon(icon).hitTestable() : find.byIcon(icon),
      matching: find.byType(ClickInkWell),
    )
    .first;

double _bottomInset(EdgeInsets padding) =>
    math.max(padding.bottom, AppProfile.current.isTv ? 24.0 : 0.0);

void _checkSettingsClearance(WidgetTester tester, Size size, double bottom) {
  final button = tester.getRect(_action(Icons.settings));
  expect(button.width, greaterThanOrEqualTo(48));
  expect(button.height, greaterThanOrEqualTo(48));
  final gap = size.height - bottom - button.bottom;
  expect(gap, greaterThanOrEqualTo(16));
  expect(gap, lessThan(32), reason: 'Consume the bottom inset once');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(AppTranslation.init);
  setUpAll(loadUiRegressionFonts);
  Object? oldLanguage;
  bool? oldMobileOverride;
  setUp(() {
    oldLanguage = appdata.settings['language'];
    appdata.settings['language'] = 'en-US';
    oldMobileOverride = HarmonyOS.debugIsCurrent;
    // Use the existing mobile-layout seam on desktop test hosts.
    HarmonyOS.debugIsCurrent = true;
  });
  tearDown(() {
    appdata.settings['language'] = oldLanguage;
    HarmonyOS.debugIsCurrent = oldMobileOverride;
  });

  test('valid status-bar data is returned without changing any insets', () {
    const media = MediaQueryData(
      padding: EdgeInsets.fromLTRB(36, 24, 48, 56),
      viewPadding: EdgeInsets.fromLTRB(36, 24, 48, 56),
      systemGestureInsets: EdgeInsets.fromLTRB(20, 0, 20, 24),
    );
    expect(restoreAndroidStatusBarInsets(media), same(media));
  });

  for (final top in [0.0, 201.0, double.nan]) {
    test('status fallback preserves navigation and side insets; top=$top', () {
      final media = MediaQueryData(
        size: const Size(1152, 720),
        padding: EdgeInsets.fromLTRB(36, top, 48, 56),
        viewPadding: EdgeInsets.fromLTRB(36, top, 48, 56),
        systemGestureInsets: const EdgeInsets.fromLTRB(20, 0, 20, 24),
      );
      final restored = restoreAndroidStatusBarInsets(media);
      expect(restored.padding, const EdgeInsets.fromLTRB(36, 15, 48, 56));
      expect(restored.viewPadding, const EdgeInsets.fromLTRB(36, 15, 48, 56));
      expect(restored.systemGestureInsets, media.systemGestureInsets);
      expect(restored.viewInsets, media.viewInsets);
      expect(restored.size, media.size);
    });
  }

  test('status fallback preserves keyboard insets and consumed padding', () {
    const media = MediaQueryData(
      padding: EdgeInsets.fromLTRB(0, 0, 24, 0),
      viewPadding: EdgeInsets.fromLTRB(36, 0, 24, 48),
      viewInsets: EdgeInsets.fromLTRB(40, 5, 0, 280),
      systemGestureInsets: EdgeInsets.fromLTRB(20, 0, 20, 24),
    );
    final restored = restoreAndroidStatusBarInsets(media);
    expect(restored.padding, const EdgeInsets.fromLTRB(0, 10, 24, 0));
    expect(restored.viewPadding, const EdgeInsets.fromLTRB(36, 15, 24, 48));
    expect(restored.viewInsets, media.viewInsets);
    expect(restored.systemGestureInsets, media.systemGestureInsets);
  });

  for (final (name, size, insets, restoreTop) in [
    (
      'tablet-three-button',
      const Size(720, 1152),
      const EdgeInsets.only(top: 24, bottom: 48),
      false,
    ),
    (
      'tablet-gesture',
      const Size(720, 1152),
      const EdgeInsets.only(top: 24, bottom: 24),
      false,
    ),
    (
      'tablet-landscape',
      const Size(1152, 720),
      const EdgeInsets.fromLTRB(36, 24, 48, 48),
      false,
    ),
    (
      'tablet-status-fallback',
      const Size(1152, 720),
      const EdgeInsets.fromLTRB(36, 0, 48, 56),
      true,
    ),
    ('desktop', const Size(1366, 768), EdgeInsets.zero, false),
  ]) {
    testWidgets('settings clears system bars and remains tappable: $name', (
      tester,
    ) async {
      final harness = _PaneHarness(insets);
      await harness.mount(tester, size, restoreTop: restoreTop);
      _checkSettingsClearance(tester, size, _bottomInset(insets));
      expect(harness.contentMedia!.viewPadding.bottom, _bottomInset(insets));
      if (size.width > size.height) {
        final button = tester.getRect(_action(Icons.settings));
        expect(button.left, greaterThanOrEqualTo(insets.left));
        expect(button.right, lessThanOrEqualTo(size.width - insets.right));
      }
      await tester.tap(_action(Icons.search));
      await tester.pumpAndSettle();
      expect(harness.searches, 1);
      await tester.tap(_action(Icons.settings));
      await tester.pumpAndSettle();
      expect(find.byType(SettingsPage), findsOneWidget);
      expect(harness.settings, 1);
      expect(tester.takeException(), isNull);
      await captureUiRegression(tester, harness.boundary, name);
      harness.navigation.currentState!.pop();
      await tester.pumpAndSettle();
      _checkSettingsClearance(tester, size, _bottomInset(insets));
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('rotating and switching system navigation updates rail padding', (
    tester,
  ) async {
    final harness = _PaneHarness(const EdgeInsets.only(top: 24, bottom: 48));
    await harness.mount(tester, const Size(720, 1152));
    for (final (size, padding) in [
      (const Size(1152, 720), const EdgeInsets.only(right: 48)),
      (const Size(1152, 720), const EdgeInsets.only(top: 24, bottom: 24)),
      (const Size(720, 1152), const EdgeInsets.only(top: 24, bottom: 48)),
    ]) {
      tester.view.physicalSize = size;
      harness.insets.value = padding;
      await tester.pumpAndSettle();
      _checkSettingsClearance(tester, size, _bottomInset(padding));
      expect(harness.observer.routes, hasLength(1));
      expect(harness.pageChanges, 0);
    }
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final width in [812.0, 1366.0]) {
    testWidgets(
      'short windows scroll all rail actions inside safe bounds: $width',
      (tester) async {
        final size = Size(width, 300);
        final harness = _PaneHarness(
          const EdgeInsets.only(top: 24, bottom: 48),
        );
        await harness.mount(tester, size, scale: 2);
        final scroll = find.ancestor(
          of: _action(Icons.settings, visible: false),
          matching: find.byType(SingleChildScrollView),
        );
        final scrollable = tester.state<ScrollableState>(
          find.descendant(of: scroll, matching: find.byType(Scrollable)),
        );
        expect(scrollable.position.maxScrollExtent, greaterThan(0));
        await tester.ensureVisible(_action(Icons.settings, visible: false));
        await tester.pumpAndSettle();
        _checkSettingsClearance(tester, size, 48);
        await tester.tap(_action(Icons.settings));
        await tester.pumpAndSettle();
        expect(harness.settings, 1);
        expect(find.byType(SettingsPage), findsOneWidget);
        harness.navigation.currentState!.pop();
        await tester.pumpAndSettle();
        await tester.ensureVisible(
          _action(Icons.home_outlined, visible: false),
        );
        await tester.pumpAndSettle();
        await tester.tap(_action(Icons.home_outlined));
        await tester.pumpAndSettle();
        expect(harness.pageChanges, 1);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  testWidgets(
    'narrow navigation retains system safety for phone and TV builds',
    (tester) async {
      final harness = _PaneHarness(const EdgeInsets.only(top: 24, bottom: 48));
      const size = Size(375, 812);
      await harness.mount(tester, size);
      if (AppProfile.current.isTv) {
        await tester.ensureVisible(_action(Icons.settings, visible: false));
        await tester.pumpAndSettle();
        _checkSettingsClearance(tester, size, 48);
      } else {
        final icon = tester.getRect(
          find.byIcon(Icons.category_outlined).hitTestable(),
        );
        expect(icon.bottom, lessThanOrEqualTo(size.height - 48));
        expect(icon.top, greaterThan(size.height - 48 - 58));
        await tester.tap(find.byIcon(Icons.category_outlined).hitTestable());
        await tester.pumpAndSettle();
        expect(harness.pageChanges, 1);
      }
      await tester.tap(find.byIcon(Icons.settings).hitTestable());
      await tester.pumpAndSettle();
      expect(harness.settings, 1);
      expect(find.byType(SettingsPage), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  for (final size in [const Size(1280, 720), const Size(854, 480)]) {
    testWidgets('TV remote moves between home and the rail at $size', (
      tester,
    ) async {
      final sync = SyncTestFixture();
      addTearDown(sync.disposeController);
      final initialPage = appdata.settings['initialPage'];
      final hiddenModules = appdata.settings['hiddenHomeModules'];
      addTearDown(() {
        appdata.settings['initialPage'] = initialPage;
        appdata.settings['hiddenHomeModules'] = hiddenModules;
      });
      appdata.settings['initialPage'] = '0';
      appdata.settings['hiddenHomeModules'] = [
        for (final module in HomeModule.values) module.id,
      ];
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        DataSyncScope(
          controller: sync.controller,
          child: MaterialApp(
            builder: (_, child) => TvNavigation(enabled: true, child: child!),
            home: const Scaffold(body: MainPage()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      Future<void> press(LogicalKeyboardKey key) async {
        await tester.sendKeyEvent(key);
        await tester.pumpAndSettle();
      }

      FocusNode focusOf(IconData icon) =>
          Focus.of(tester.element(find.byIcon(icon)));
      final sponsor = focusOf(Icons.favorite_border);
      if (focusOf(Icons.home).hasPrimaryFocus) {
        await press(LogicalKeyboardKey.arrowRight);
      }
      for (var i = 0; i < 4 && !sponsor.hasPrimaryFocus; i++) {
        await press(LogicalKeyboardKey.arrowDown);
      }
      expect(sponsor.hasPrimaryFocus, isTrue);
      await press(LogicalKeyboardKey.arrowRight);
      expect(
        focusOf(Icons.dashboard_customize_outlined).hasPrimaryFocus,
        isTrue,
      );
      await press(LogicalKeyboardKey.arrowLeft);
      expect(sponsor.hasPrimaryFocus, isTrue);
      await press(LogicalKeyboardKey.arrowDown);
      expect(sponsor.hasPrimaryFocus, isTrue);
      await press(LogicalKeyboardKey.arrowLeft);
      expect(focusOf(Icons.home).hasPrimaryFocus, isTrue);
      await press(LogicalKeyboardKey.arrowDown);
      expect(focusOf(Icons.local_activity_outlined).hasPrimaryFocus, isTrue);
      await press(LogicalKeyboardKey.arrowRight);
      expect(sponsor.hasPrimaryFocus, isTrue);
      await press(LogicalKeyboardKey.arrowLeft);
      expect(focusOf(Icons.local_activity_outlined).hasPrimaryFocus, isTrue);
      for (var i = 0; i < 3; i++) {
        await press(LogicalKeyboardKey.arrowDown);
      }
      expect(focusOf(Icons.settings).hasPrimaryFocus, isTrue);
      await press(LogicalKeyboardKey.select);
      expect(find.byType(SettingsPage), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('TV remote enters the new page during a tab transition', (
    tester,
  ) async {
    final harness = _PaneHarness(
      EdgeInsets.zero,
      pageBuilder: (index) => Scaffold(
        key: ValueKey(index),
        body: TextButton(onPressed: () {}, child: Text('Page $index')),
      ),
    );
    await harness.mount(tester, const Size(1280, 720), tv: true);
    final original = Focus.of(tester.element(find.text('Page 1')));
    original.requestFocus();
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump();
    expect(harness.pageChanges, 1);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(
      Focus.of(tester.element(find.text('Page 0'))).hasPrimaryFocus,
      isTrue,
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('TV left edge stays inside pushed routes and dialogs', (
    tester,
  ) async {
    final harness = _PaneHarness(EdgeInsets.zero);
    await harness.mount(tester, const Size(1280, 720), tv: true);
    final navigator = harness.navigation.currentState!;
    Widget button(String label) =>
        TextButton(autofocus: true, onPressed: () {}, child: Text(label));
    Future<void> checkLeft(String label) async {
      await tester.pumpAndSettle();
      final focus = Focus.of(tester.element(find.text(label)));
      expect(focus.hasPrimaryFocus, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pumpAndSettle();
      expect(focus.hasPrimaryFocus, isTrue);
    }

    navigator.push<void>(
      AppPageRoute(builder: (_) => Scaffold(body: button('Details'))),
    );
    await checkLeft('Details');
    showDialog<void>(
      context: tester.element(find.text('Details')),
      useRootNavigator: false,
      builder: (_) => AlertDialog(actions: [button('Dismiss')]),
    );
    await checkLeft('Dismiss');
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('TV focus scrolls the settings action above its safe bottom', (
    tester,
  ) async {
    final harness = _PaneHarness(EdgeInsets.zero);
    const size = Size(812, 300);
    await harness.mount(tester, size, tv: true);
    final homeControl = find.descendant(
      of: _action(Icons.home_outlined, visible: false),
      matching: find.byType(AnimatedContainer),
    );
    Focus.of(tester.element(homeControl)).requestFocus();
    await tester.pumpAndSettle();
    for (var index = 0; index < 5; index++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
    }
    _checkSettingsClearance(tester, size, 24);
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(harness.settings, 1);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final language in AppLanguage.values) {
    for (final (size, scale) in [
      (const Size(720, 1152), 1.0),
      (const Size(1366, 768), 2.0),
    ]) {
      for (final dark in [false, true]) {
        testWidgets(
          'localized rail and settings clearance: ${language.preference} $size scale=$scale dark=$dark',
          (tester) async {
            appdata.settings['language'] = language.preference;
            final harness = _PaneHarness(
              const EdgeInsets.only(top: 24, bottom: 48),
            );
            await harness.mount(tester, size, dark: dark, scale: scale);
            await tester.ensureVisible(_action(Icons.settings, visible: false));
            await tester.pumpAndSettle();
            _checkSettingsClearance(tester, size, 48);
            await tester.tap(_action(Icons.settings));
            await tester.pumpAndSettle();
            expect(find.byType(SettingsPage), findsOneWidget);
            expect(tester.takeException(), isNull);
            await captureUiRegression(
              tester,
              harness.boundary,
              'navigation-${language.preference}-${size.width.toInt()}-${dark ? 'dark' : 'light'}',
            );
            await tester.pumpWidget(const SizedBox.shrink());
          },
        );
      }
    }
  }
}

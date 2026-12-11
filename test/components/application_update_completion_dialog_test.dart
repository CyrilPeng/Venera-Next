import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:venera_next/components/application_update_completion_dialog.dart';
import 'package:venera_next/foundation/app_language.dart';
import 'package:venera_next/foundation/app_locale.dart';
import 'package:venera_next/foundation/appdata.dart';
import 'package:venera_next/foundation/application_release.dart';
import 'package:venera_next/foundation/translations.dart';

import '../support/ui_regression_capture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final previousLanguage = appdata.settings['language'];
  setUpAll(AppTranslation.init);
  setUpAll(loadUiRegressionFonts);
  setUp(() => appdata.settings['language'] = 'en-US');
  tearDown(() => appdata.settings['language'] = previousLanguage);

  Future<({GlobalKey<NavigatorState> navigator, GlobalKey boundary})> show(
    WidgetTester tester, {
    Size size = const Size(375, 812),
    Brightness brightness = Brightness.light,
    double textScale = 1,
    Future<void> Function()? onDismiss,
    Future<bool> Function(String)? openLink,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final navigator = GlobalKey<NavigatorState>();
    final boundary = GlobalKey();
    void openPage(String title) => unawaited(
      navigator.currentState!.push<void>(
        MaterialPageRoute<void>(
          builder: (_) => Scaffold(
            appBar: AppBar(title: Text(title)),
            body: Center(child: Text('$title content')),
          ),
        ),
      ),
    );
    await tester.pumpWidget(
      RepaintBoundary(
        key: boundary,
        child: MaterialApp(
          navigatorKey: navigator,
          debugShowCheckedModeBanner: false,
          locale: appLocale,
          supportedLocales: AppLanguage.supportedLocales,
          localizationsDelegates: const [
            GlobalMaterialLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
          ],
          theme: ThemeData(
            colorScheme: ColorScheme.fromSeed(
              seedColor: Colors.blue,
              brightness: brightness,
            ),
            fontFamily: uiRegressionFont,
          ),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: TextScaler.linear(textScale),
              disableAnimations: true,
              padding: const EdgeInsets.only(top: 24, bottom: 24),
            ),
            child: child!,
          ),
          home: Scaffold(
            body: Builder(
              builder: (context) => Center(
                child: FilledButton(
                  onPressed: () => showDialog<bool>(
                    context: context,
                    barrierDismissible: false,
                    builder: (_) => ApplicationUpdateCompletionDialog(
                      version: '1.20.0',
                      onDismiss: onDismiss ?? () async {},
                      onViewChangelog: () => openPage('Changelog'),
                      onViewSponsors: () => openPage('Sponsors'),
                      openLink: openLink ?? (_) async => true,
                    ),
                  ),
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    return (navigator: navigator, boundary: boundary);
  }

  Finder action(String id) => find.byKey(ValueKey('update-completed-$id'));

  testWidgets(
    'internal pages and external browser returns retain the same dialog; only explicit close acknowledges',
    (tester) async {
      var dismissals = 0;
      final links = <String>[];
      final app = await show(
        tester,
        onDismiss: () async => dismissals++,
        openLink: (url) async {
          links.add(url);
          return true;
        },
      );
      final state = tester.state(
        find.byType(ApplicationUpdateCompletionDialog),
      );
      await tester.tapAt(const Offset(8, 8));
      await tester.pumpAndSettle();
      expect(dismissals, 0);
      await tester.tap(action('changelog'));
      await tester.pumpAndSettle();
      expect(find.text('Changelog content'), findsOneWidget);
      expect(
        find.byType(ApplicationUpdateCompletionDialog, skipOffstage: false),
        findsOneWidget,
      );
      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();
      expect(
        tester.state(find.byType(ApplicationUpdateCompletionDialog)),
        same(state),
      );
      await tester.tap(action('sponsors'));
      await tester.pumpAndSettle();
      expect(find.text('Sponsors content'), findsOneWidget);
      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();
      expect(
        tester.state(find.byType(ApplicationUpdateCompletionDialog)),
        same(state),
      );
      await tester.tap(action('github'));
      await tester.pumpAndSettle();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      await tester.tap(action('feedback'));
      await tester.pumpAndSettle();
      expect(links, [
        'https://github.com/$applicationReleaseRepository',
        'https://github.com/$applicationReleaseRepository/issues/new/choose',
      ]);
      expect(dismissals, 0);
      expect(app.navigator.currentState!.canPop(), isTrue);
      await tester.tap(find.byKey(const ValueKey('update-completed-close')));
      await tester.pumpAndSettle();
      expect(dismissals, 1);
      expect(find.byType(ApplicationUpdateCompletionDialog), findsNothing);
      expect(app.navigator.currentState!.canPop(), isFalse);
      expect(tester.takeException(), isNull);
    },
  );

  for (final keyboard in [false, true]) {
    testWidgets(
      'active ${keyboard ? 'Escape' : 'system back'} is an explicit dismissal',
      (tester) async {
        var dismissed = 0;
        await show(tester, onDismiss: () async => dismissed++);
        if (keyboard) {
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        } else {
          await tester.binding.handlePopRoute();
        }
        await tester.pumpAndSettle();
        expect(dismissed, 1);
        expect(find.byType(ApplicationUpdateCompletionDialog), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'failed external launch and failed dismissal keep the notice retryable',
    (tester) async {
      var dismissals = 0;
      var launches = 0;
      await show(
        tester,
        onDismiss: () async {
          if (++dismissals == 1) throw StateError('disk unavailable');
        },
        openLink: (_) async => ++launches > 1,
      );
      await tester.tap(action('github'));
      await tester.pumpAndSettle();
      expect(
        find.text('Unable to open the link. Please try again.'),
        findsOneWidget,
      );
      expect(find.byType(ApplicationUpdateCompletionDialog), findsOneWidget);
      await tester.tap(action('github'));
      await tester.pumpAndSettle();
      expect(launches, 2);
      await tester.tap(find.byKey(const ValueKey('update-completed-close')));
      await tester.pumpAndSettle();
      expect(
        find.text('Could not save dismissal. Please try again.'),
        findsOneWidget,
      );
      expect(find.byType(ApplicationUpdateCompletionDialog), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('update-completed-close')));
      await tester.pumpAndSettle();
      expect(dismissals, 2);
      expect(find.byType(ApplicationUpdateCompletionDialog), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'a delayed accepted dismissal removes only its own dialog below a newer page',
    (tester) async {
      final released = Completer<void>();
      final app = await show(tester, onDismiss: () => released.future);
      await tester.tap(find.byKey(const ValueKey('update-completed-close')));
      await tester.pump();
      unawaited(
        app.navigator.currentState!.push<void>(
          MaterialPageRoute<void>(
            builder: (_) => const Scaffold(body: Text('Newer page')),
          ),
        ),
      );
      await tester.pumpAndSettle();
      released.complete();
      await tester.pumpAndSettle();
      expect(find.text('Newer page'), findsOneWidget);
      expect(
        find.byType(ApplicationUpdateCompletionDialog, skipOffstage: false),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    },
  );

  for (final language in AppLanguage.values) {
    for (final scenario in [
      (
        name: 'phone',
        size: const Size(375, 812),
        scale: 1.0,
        brightness: Brightness.light,
      ),
      (
        name: 'landscape-large',
        size: const Size(850, 375),
        scale: 2.0,
        brightness: Brightness.dark,
      ),
      (
        name: 'desktop',
        size: const Size(1024, 768),
        scale: 1.0,
        brightness: Brightness.dark,
      ),
    ]) {
      testWidgets(
        'completed update fits ${language.translationKey} ${scenario.name}',
        (tester) async {
          appdata.settings['language'] = language.preference;
          final app = await show(
            tester,
            size: scenario.size,
            brightness: scenario.brightness,
            textScale: scenario.scale,
          );
          final semantics = tester.ensureSemantics();
          expect(find.text('VeneraNext updated'.tl), findsOneWidget);
          expect(find.text('v1.20.0'), findsOneWidget);
          final close = find.byKey(const ValueKey('update-completed-close'));
          expect(close.hitTestable(), findsOneWidget);
          expect(tester.getSize(close).width, greaterThanOrEqualTo(48));
          expect(tester.getSize(close).height, greaterThanOrEqualTo(48));
          expect(
            tester
                .getSize(find.byKey(const ValueKey('update-completed-card')))
                .width,
            lessThanOrEqualTo(480),
          );
          for (final id in ['changelog', 'github', 'sponsors', 'feedback']) {
            await tester.ensureVisible(action(id));
            await tester.pumpAndSettle();
            expect(action(id).hitTestable(), findsOneWidget);
            expect(tester.getSize(action(id)).height, greaterThanOrEqualTo(48));
            final text = find.descendant(
              of: action(id),
              matching: find.byType(Text),
            );
            final paragraph = tester.renderObject<RenderParagraph>(text);
            expect(
              paragraph.size.height,
              moreOrLessEquals(
                paragraph.getMinIntrinsicHeight(paragraph.size.width),
              ),
            );
            expect(tester.takeException(), isNull);
          }
          expect(close.hitTestable(), findsOneWidget);
          await tester.ensureVisible(action('changelog'));
          await tester.pumpAndSettle();
          await captureUiRegression(
            tester,
            app.boundary,
            'update-completed-${language.translationKey}-${scenario.name}',
          );
          await tester.tap(close);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          semantics.dispose();
        },
      );
    }
  }
}

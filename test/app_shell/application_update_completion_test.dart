import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera_next/app_shell/application_update_completion.dart';
import 'package:venera_next/components/application_update_completion_dialog.dart';
import 'package:venera_next/components/application_update_dialog.dart';
import 'package:venera_next/components/application_update_prompt.dart';
import 'package:venera_next/components/window_frame.dart';
import 'package:venera_next/features/settings/settings.dart'
    show ChangelogPage, SponsorsPage;
import 'package:venera_next/features/settings/sponsor_catalog.dart';
import 'package:venera_next/foundation/appdata.dart';
import 'package:venera_next/foundation/application_update_completion.dart';
import 'package:venera_next/foundation/application_update_reminder.dart';
import 'package:venera_next/foundation/application_update_service.dart';
import 'package:venera_next/routing/app_navigation.dart';
import 'package:venera_next/network/app_dio.dart';

import '../support/application_update_adapter.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Object? previousLanguage;
  late GlobalKey<NavigatorState>? previousMain;
  late Map<String, Object?> stored;
  late ApplicationUpdateCompletion completion;
  final activePrompts = <ApplicationUpdateCompletionPrompt>[];
  final pendingReleases = <VoidCallback>[];

  setUp(() {
    activePrompts.clear();
    pendingReleases.clear();
    previousLanguage = appdata.settings['language'];
    appdata.settings['language'] = 'en-US';
    previousMain = appNavigation.mainNavigatorKey;
    appNavigation.clearPendingNavigation();
    appNavigation.mainNavigatorKey = null;
    stored = {'version': '1.19.0', 'pending': null};
    completion = ApplicationUpdateCompletion(
      currentVersion: '1.20.0',
      hadExistingData: true,
      storedState: stored,
      writeState: (state) async => stored = Map.of(state),
    );
  });
  tearDown(() {
    appNavigation.clearPendingNavigation();
    appNavigation.mainNavigatorKey = previousMain;
    appdata.settings['language'] = previousLanguage;
  });

  Future<
    ({
      ApplicationUpdateCompletionPrompt prompt,
      GlobalKey<NavigatorState> mainKey,
    })
  >
  mount(
    WidgetTester tester, {
    bool window = false,
    bool authentication = false,
    VoidCallback? onExit,
  }) async {
    final mainKey = GlobalKey<NavigatorState>();
    final prompt = ApplicationUpdateCompletionPrompt(
      completion: completion,
      sponsorsBuilder: (_) => SponsorsPage(
        loader: () async => const SponsorCatalog(individual: []),
      ),
      openLink: (_) async => true,
    );
    activePrompts.add(prompt);
    if (window) {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('window_manager'),
        (_) async => false,
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          const MethodChannel('window_manager'),
          null,
        ),
      );
    }
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: appNavigation.rootNavigatorKey,
        navigatorObservers: [prompt.rootObserver],
        builder: (context, child) => DefaultAssetBundle(
          bundle: _ChangelogBundle(),
          child: window ? WindowFrame(child!, onExit: onExit ?? () {}) : child!,
        ),
        home: authentication
            ? const Scaffold(body: Text('Authentication'))
            : _MainShell(mainKey: mainKey, observer: prompt.mainObserver),
      ),
    );
    return (prompt: prompt, mainKey: mainKey);
  }

  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();
  }

  Future<void> waitFor(WidgetTester tester, bool Function() ready) async {
    for (var i = 0; i < 40 && !ready(); i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(ready(), isTrue);
  }

  Finder action(String id) => find.byKey(ValueKey('update-completed-$id'));

  void testNoticeWidgets(String name, WidgetTesterCallback body) {
    testWidgets(name, (tester) async {
      try {
        await body(tester);
      } finally {
        // Navigator cleanup and pumps belong inside the widget test's clock,
        // before its binding leaves the test body and runs ordinary teardown.
        for (final release in pendingReleases) {
          release();
        }
        for (final prompt in activePrompts.reversed) {
          final closed = prompt.closeAndWait();
          await tester.pumpAndSettle();
          await closed;
        }
        await completion.closeAndWait();
        await tester.pumpWidget(const SizedBox());
        await tester.pumpAndSettle();
      }
    });
  }

  testNoticeWidgets(
    'fresh install persists a baseline when the main page is ready without showing a notice',
    (tester) async {
      var writes = 0;
      completion = ApplicationUpdateCompletion(
        currentVersion: '1.20.0',
        hadExistingData: false,
        storedState: null,
        writeState: (state) async {
          stored = Map.of(state);
          writes++;
        },
      );
      final app = await mount(tester);
      app.prompt.start();
      await settle(tester);
      expect(stored, {'version': '1.20.0', 'pending': null});
      expect(writes, 1);
      expect(find.byType(ApplicationUpdateCompletionDialog), findsNothing);
      appNavigation.mainNavigatorKey = app.mainKey;
      await settle(tester);
      expect(writes, 1);
      expect(tester.takeException(), isNull);
    },
  );

  testNoticeWidgets(
    'opens the exact bundled version and the existing sponsor page; returns preserve the original notice',
    (tester) async {
      final app = await mount(tester);
      app.prompt.start();
      await settle(tester);
      expect(find.byType(ApplicationUpdateCompletionDialog), findsOneWidget);
      final original = tester.state(
        find.byType(ApplicationUpdateCompletionDialog),
      );
      await tester.tap(action('changelog'));
      await tester.pumpAndSettle();
      expect(find.byType(ChangelogPage), findsOneWidget);
      expect(find.text('Installed version feature'), findsOneWidget);
      expect(find.text('Future work'), findsNothing);
      expect(find.text('Other version fix'), findsNothing);
      appNavigation.rootNavigatorKey.currentState!.pop();
      await tester.pumpAndSettle();
      expect(
        tester.state(find.byType(ApplicationUpdateCompletionDialog)),
        same(original),
      );
      await tester.tap(action('sponsors'));
      await tester.pumpAndSettle();
      expect(find.byType(SponsorsPage), findsOneWidget);
      appNavigation.rootNavigatorKey.currentState!.pop();
      await tester.pumpAndSettle();
      expect(
        tester.state(find.byType(ApplicationUpdateCompletionDialog)),
        same(original),
      );
      expect(stored['pending'], '1.20.0');
      await tester.tap(find.byKey(const ValueKey('update-completed-close')));
      await settle(tester);
      expect(stored['pending'], isNull);
      expect(find.byType(ApplicationUpdateCompletionDialog), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  for (final root in [true, false]) {
    testNoticeWidgets(
      'waits for the ${root ? 'root reader' : 'main comic'} page to return before showing the notice',
      (tester) async {
        final app = await mount(tester);
        final navigator = root
            ? appNavigation.rootNavigatorKey.currentState!
            : app.mainKey.currentState!;
        unawaited(
          navigator.push<void>(
            MaterialPageRoute<void>(
              builder: (_) => const Scaffold(body: Text('Reading a comic')),
            ),
          ),
        );
        await tester.pumpAndSettle();
        app.prompt.start();
        await settle(tester);
        expect(find.text('Reading a comic'), findsOneWidget);
        expect(find.byType(ApplicationUpdateCompletionDialog), findsNothing);
        expect(stored['version'], '1.19.0');
        navigator.pop();
        await settle(tester);
        expect(find.byType(ApplicationUpdateCompletionDialog), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testNoticeWidgets(
    'authentication and a queued comic link take priority without losing either pending action',
    (tester) async {
      final releaseAuth = appNavigation.acquireAuthLock();
      addTearDown(releaseAuth);
      final app = await mount(tester);
      var opened = false;
      appNavigation.deferUntilReady(() {
        opened = true;
        unawaited(
          app.mainKey.currentState!.push<void>(
            MaterialPageRoute<void>(
              builder: (_) => const Scaffold(body: Text('Linked comic')),
            ),
          ),
        );
      });
      app.prompt.start();
      await settle(tester);
      expect(opened, isFalse);
      expect(find.byType(ApplicationUpdateCompletionDialog), findsNothing);
      releaseAuth();
      await settle(tester);
      expect(opened, isTrue);
      expect(find.text('Linked comic'), findsOneWidget);
      expect(find.byType(ApplicationUpdateCompletionDialog), findsNothing);
      app.mainKey.currentState!.pop();
      await settle(tester);
      expect(find.byType(ApplicationUpdateCompletionDialog), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testNoticeWidgets(
    'backgrounding and authentication after a browser return retain the unacknowledged notice',
    (tester) async {
      final app = await mount(tester);
      app.prompt.start();
      await settle(tester);
      final original = tester.state(
        find.byType(ApplicationUpdateCompletionDialog),
      );
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      final releaseAuth = appNavigation.acquireAuthLock();
      unawaited(
        appNavigation.rootNavigatorKey.currentState!.push<void>(
          MaterialPageRoute<void>(
            builder: (_) => const Scaffold(body: Text('Authentication')),
          ),
        ),
      );
      await tester.pumpAndSettle();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      appNavigation.rootNavigatorKey.currentState!.pop();
      releaseAuth();
      await settle(tester);
      expect(
        tester.state(find.byType(ApplicationUpdateCompletionDialog)),
        same(original),
      );
      expect(stored['pending'], '1.20.0');
      expect(tester.takeException(), isNull);
    },
  );

  testNoticeWidgets(
    'a retired notice returns after the incoming comic closes without being acknowledged',
    (tester) async {
      final app = await mount(tester);
      app.prompt.start();
      await settle(tester);
      final root = appNavigation.rootNavigatorKey.currentState!;
      Route<dynamic>? notice;
      root.popUntil((route) {
        notice = route;
        return true;
      });
      expect(notice!.settings.name, applicationUpdateCompletionRouteName);
      root.removeRoute(notice!, false);
      unawaited(
        app.mainKey.currentState!.push<void>(
          MaterialPageRoute<void>(
            builder: (_) => const Scaffold(body: Text('Incoming comic')),
          ),
        ),
      );
      await settle(tester);
      expect(find.text('Incoming comic'), findsOneWidget);
      expect(find.byType(ApplicationUpdateCompletionDialog), findsNothing);
      expect(stored['pending'], '1.20.0');
      app.mainKey.currentState!.pop();
      await settle(tester);
      expect(find.byType(ApplicationUpdateCompletionDialog), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testNoticeWidgets(
    'cancellation below an opened feature page removes only its own route and preserves pending acknowledgment',
    (tester) async {
      final app = await mount(tester);
      app.prompt.start();
      await settle(tester);
      await tester.tap(action('changelog'));
      await tester.pumpAndSettle();
      final closing = app.prompt.closeAndWait();
      await tester.pumpAndSettle();
      await closing;
      expect(find.byType(ChangelogPage), findsOneWidget);
      expect(
        find.byType(ApplicationUpdateCompletionDialog, skipOffstage: false),
        findsNothing,
      );
      expect(stored['pending'], '1.20.0');
      expect(tester.takeException(), isNull);
    },
  );

  testNoticeWidgets(
    'a cancelled mount waits for admitted initialization without presenting a late dialog',
    (tester) async {
      final released = Completer<void>();
      var entered = false;
      completion = ApplicationUpdateCompletion(
        currentVersion: '1.20.0',
        hadExistingData: true,
        storedState: stored,
        writeState: (state) async {
          entered = true;
          await released.future;
          stored = Map.of(state);
        },
      );
      final app = await mount(tester);
      app.prompt.start();
      await settle(tester);
      expect(entered, isTrue);
      pendingReleases.add(() {
        if (!released.isCompleted) released.complete();
      });
      expect(find.byType(ApplicationUpdateCompletionDialog), findsNothing);
      var closed = false;
      final closing = app.prompt.closeAndWait().then((_) => closed = true);
      await tester.pump();
      expect(closed, isFalse);
      released.complete();
      await tester.pumpAndSettle();
      await closing;
      expect(find.byType(ApplicationUpdateCompletionDialog), findsNothing);
      expect(stored['pending'], '1.20.0');
      expect(tester.takeException(), isNull);
    },
  );

  testNoticeWidgets(
    'window close retires the notice without acknowledging it',
    (tester) async {
      var exited = false;
      final app = await mount(
        tester,
        window: true,
        onExit: () => exited = true,
      );
      app.prompt.start();
      await settle(tester);
      expect(find.byType(ApplicationUpdateCompletionDialog), findsOneWidget);
      final window = tester
          .element(find.byType(ApplicationUpdateCompletionDialog))
          .getInheritedWidgetOfExactType<WindowFrameController>()!;
      unawaited(window.closeForUpdate(() async {}));
      await tester.pumpAndSettle();
      expect(exited, isTrue);
      expect(stored['pending'], '1.20.0');
      expect(find.byType(ApplicationUpdateCompletionDialog), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  for (final comicLink in [false, true]) {
    testNoticeWidgets(
      'startup update checks while authenticated entry waits; queued comic=$comicLink',
      (tester) async {
        completion = ApplicationUpdateCompletion(
          currentVersion: '1.20.0',
          hadExistingData: true,
          storedState: {'version': '1.20.0', 'pending': null},
          writeState: (_) async {},
        );
        final adapter = ApplicationUpdateAdapter();
        adapter.complete({'tag_name': 'v1.21.0', 'assets': []});
        adapter.released.complete();
        String? remindedOn;
        var reminders = 0;
        final service = ApplicationUpdateService(
          createClient: () => Dio()..httpClientAdapter = adapter,
          currentVersion: () => '1.20.0',
          reminder: ApplicationUpdateReminder(
            readDate: () => remindedOn,
            writeDate: (date) async {
              remindedOn = date;
              reminders++;
            },
          ),
        );
        addTearDown(service.closeAndWait);
        final releaseAuth = appNavigation.acquireAuthLock();
        pendingReleases.add(releaseAuth);
        final app = await mount(tester, authentication: true);
        app.prompt.start();
        ApplicationUpdatePrompt check() => ApplicationUpdatePrompt(
          context:
              appNavigation.rootNavigatorKey.currentState!.overlay!.context,
          service: service,
          waitUntilReady: app.prompt.waitUntilReady,
          canPresent: () => app.prompt.isReadyForPrompt,
        );
        final checking = check().check(silent: true);
        await settle(tester);
        expect(adapter.paths, hasLength(1));
        expect(find.text('Authentication'), findsOneWidget);
        expect(find.byType(ApplicationUpdateDialog), findsNothing);
        expect(reminders, 0);
        var linked = false;
        if (comicLink) {
          appNavigation.deferUntilReady(() {
            linked = true;
            unawaited(
              app.mainKey.currentState!.push<void>(
                MaterialPageRoute<void>(
                  builder: (_) => const Scaffold(body: Text('Linked comic')),
                ),
              ),
            );
          });
        }
        unawaited(
          appNavigation.rootNavigatorKey.currentState!
              .pushReplacement<void, void>(
                MaterialPageRoute<void>(
                  builder: (_) => _MainShell(
                    mainKey: app.mainKey,
                    observer: app.prompt.mainObserver,
                  ),
                ),
              ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(ApplicationUpdateDialog), findsNothing);
        releaseAuth();
        await settle(tester);
        if (comicLink) {
          expect(linked, isTrue);
          expect(find.text('Linked comic'), findsOneWidget);
          expect(find.byType(ApplicationUpdateDialog), findsNothing);
          expect(reminders, 0);
          app.mainKey.currentState!.pop();
          await settle(tester);
        }
        await waitFor(
          tester,
          () => find.byType(ApplicationUpdateDialog).evaluate().isNotEmpty,
        );
        expect(find.byType(ApplicationUpdateDialog), findsOneWidget);
        expect(reminders, 1);
        expect(find.text('Cancel').hitTestable(), findsOneWidget);
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
        await checking;
        var checkedAgain = false;
        final again = check()
            .check(silent: true)
            .then((_) => checkedAgain = true);
        await waitFor(tester, () => checkedAgain);
        await again;
        expect(adapter.paths, hasLength(2));
        expect(find.byType(ApplicationUpdateDialog), findsNothing);
        expect(reminders, 1);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testNoticeWidgets(
    'cancelled authentication wait leaves the daily update reminder available',
    (tester) async {
      completion = ApplicationUpdateCompletion(
        currentVersion: '1.20.0',
        hadExistingData: true,
        storedState: {'version': '1.20.0', 'pending': null},
        writeState: (_) async {},
      );
      final adapter = ApplicationUpdateAdapter();
      adapter.complete({'tag_name': 'v1.21.0', 'assets': []});
      adapter.released.complete();
      var reminders = 0;
      final service = ApplicationUpdateService(
        createClient: () => Dio()..httpClientAdapter = adapter,
        currentVersion: () => '1.20.0',
        reminder: ApplicationUpdateReminder(
          readDate: () => null,
          writeDate: (_) async => reminders++,
        ),
      );
      addTearDown(service.closeAndWait);
      final releaseAuth = appNavigation.acquireAuthLock();
      pendingReleases.add(releaseAuth);
      final app = await mount(tester, authentication: true);
      app.prompt.start();
      ApplicationUpdatePrompt check() => ApplicationUpdatePrompt(
        context: appNavigation.rootNavigatorKey.currentState!.overlay!.context,
        service: service,
        waitUntilReady: app.prompt.waitUntilReady,
        canPresent: () => app.prompt.isReadyForPrompt,
      );
      final cancelled = check();
      final checking = cancelled.check(silent: true);
      await settle(tester);
      expect(adapter.paths, hasLength(1));
      final closing = cancelled.closeAndWait();
      await tester.pumpAndSettle();
      await Future.wait([checking, closing]);
      expect(find.text('Authentication'), findsOneWidget);
      expect(find.byType(ApplicationUpdateDialog), findsNothing);
      expect(reminders, 0);
      unawaited(
        appNavigation.rootNavigatorKey.currentState!
            .pushReplacement<void, void>(
              MaterialPageRoute<void>(
                builder: (_) => _MainShell(
                  mainKey: app.mainKey,
                  observer: app.prompt.mainObserver,
                ),
              ),
            ),
      );
      releaseAuth();
      await settle(tester);
      final retry = check().check(silent: true);
      await waitFor(
        tester,
        () => find.byType(ApplicationUpdateDialog).evaluate().isNotEmpty,
      );
      expect(find.byType(ApplicationUpdateDialog), findsOneWidget);
      await waitFor(tester, () => reminders == 1);
      expect(reminders, 1);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      await retry;
      expect(tester.takeException(), isNull);
    },
  );

  testNoticeWidgets(
    'window close cancels a checked update waiting for authentication',
    (tester) async {
      final adapter = ApplicationUpdateAdapter();
      adapter.complete({'tag_name': 'v1.21.0', 'assets': []});
      adapter.released.complete();
      var reminders = 0;
      final service = ApplicationUpdateService(
        createClient: () => Dio()..httpClientAdapter = adapter,
        currentVersion: () => '1.20.0',
        reminder: ApplicationUpdateReminder(
          readDate: () => null,
          writeDate: (_) async => reminders++,
        ),
      );
      addTearDown(service.closeAndWait);
      final releaseAuth = appNavigation.acquireAuthLock();
      pendingReleases.add(releaseAuth);
      var exited = false;
      final app = await mount(
        tester,
        authentication: true,
        window: true,
        onExit: () => exited = true,
      );
      app.prompt.start();
      final context =
          appNavigation.rootNavigatorKey.currentState!.overlay!.context;
      final checking = ApplicationUpdatePrompt(
        context: context,
        service: service,
        waitUntilReady: app.prompt.waitUntilReady,
        canPresent: () => app.prompt.isReadyForPrompt,
      ).check(silent: true);
      await settle(tester);
      expect(adapter.paths, hasLength(1));
      final window = context
          .getInheritedWidgetOfExactType<WindowFrameController>()!;
      final closed = window.closeForUpdate(() async {});
      await tester.pumpAndSettle();
      await checking;
      expect(await closed, isTrue);
      expect(exited, isTrue);
      expect(reminders, 0);
      expect(find.byType(ApplicationUpdateDialog), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testNoticeWidgets(
    'upgrade notice suppresses only automatic presentation; each network check and manual dialog remain available',
    (tester) async {
      final adapter = ApplicationUpdateAdapter();
      adapter.complete({
        'tag_name': 'v1.21.0',
        'draft': false,
        'prerelease': false,
        'body': '### Added\n- Next feature',
        'assets': [],
      });
      adapter.released.complete();
      var reminders = 0;
      final service = ApplicationUpdateService(
        createClient: () => Dio()..httpClientAdapter = adapter,
        currentVersion: () => '1.20.0',
        reminder: ApplicationUpdateReminder(
          readDate: () => null,
          writeDate: (_) async => reminders++,
        ),
      );
      addTearDown(service.closeAndWait);
      final app = await mount(tester);
      app.prompt.start();
      await settle(tester);
      ApplicationUpdatePrompt check() => ApplicationUpdatePrompt(
        context: appNavigation.rootNavigatorKey.currentState!.overlay!.context,
        service: service,
        shouldShowAutomatically: () => !completion.suppressesAutomaticReminder,
      );
      final checked = check().check(silent: true);
      await tester.pumpAndSettle();
      await checked;
      expect(adapter.paths, hasLength(1));
      expect(reminders, 0);
      expect(find.byType(ApplicationUpdateCompletionDialog), findsOneWidget);
      expect(find.byType(ApplicationUpdateDialog), findsNothing);
      await tester.tap(find.byKey(const ValueKey('update-completed-close')));
      await tester.pumpAndSettle();
      final manual = check().check();
      await tester.pumpAndSettle();
      expect(adapter.paths, hasLength(2));
      expect(find.byType(ApplicationUpdateDialog), findsOneWidget);
      expect(reminders, 1);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      await manual;
      expect(tester.takeException(), isNull);
    },
  );
}

class _MainShell extends StatefulWidget {
  const _MainShell({required this.mainKey, required this.observer});
  final GlobalKey<NavigatorState> mainKey;
  final NavigatorObserver observer;

  @override
  State<_MainShell> createState() => _MainShellState();
}

class _MainShellState extends State<_MainShell> {
  @override
  void initState() {
    super.initState();
    appNavigation.mainNavigatorKey = widget.mainKey;
  }

  @override
  void dispose() {
    if (identical(appNavigation.mainNavigatorKey, widget.mainKey)) {
      appNavigation.mainNavigatorKey = null;
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Navigator(
    key: widget.mainKey,
    observers: [widget.observer],
    onGenerateRoute: (_) => MaterialPageRoute<void>(
      builder: (_) => const Scaffold(body: Center(child: Text('Main library'))),
    ),
  );
}

class _ChangelogBundle extends CachingAssetBundle {
  @override
  Future<String> loadString(String key, {bool cache = true}) =>
      key == 'CHANGELOG.md'
      ? Future.value(
          '## Unreleased\n- Future work\n## v1.21.0\n- Other version fix\n## v1.20.0\n### Added\n- Installed version feature',
        )
      : rootBundle.loadString(key, cache: cache);

  @override
  Future<ByteData> load(String key) => rootBundle.load(key);
}

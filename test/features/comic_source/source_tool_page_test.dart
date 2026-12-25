import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera_next/components/tv_navigation.dart';
import 'package:venera_next/features/comic_source/comic_source_manager.dart';
import 'package:venera_next/features/comic_source/comic_source_page.dart';
import 'package:venera_next/features/comic_source/source.dart';
import 'package:venera_next/features/comic_source/source_installation.dart';
import 'package:venera_next/features/comic_source/source_installations_scope.dart';
import 'package:venera_next/features/comic_source/source_repositories.dart';
import 'package:venera_next/features/comic_source/source_tool.dart';
import 'package:venera_next/foundation/appdata.dart';
import 'package:venera_next/foundation/context.dart';
import 'package:venera_next/foundation/js_engine.dart';
import 'package:venera_next/foundation/log.dart';

class _ToolsSource extends Fake implements ComicSource {
  _ToolsSource({this.requiresLogin = false});

  static const title = 'Test source tool';
  final bool requiresLogin;
  final rootScope = JsCallbackScope();
  late FutureOr<Object?> Function() load;
  late FutureOr<Object?> Function(String) act;
  JsCallbackScope? openedScope;

  @override
  final name = 'Test source';
  @override
  final key = 'tool_page_tests';
  @override
  SearchPageData? get searchPageData => null;
  @override
  final version = '1.0.0';
  @override
  final filePath = '';
  @override
  int accountRevision = 0;
  @override
  bool isLogged = false;
  @override
  AccountConfig? get account => null;
  @override
  Map<String, Map<String, String>>? get translations => null;
  @override
  void bindDataOwner() {}
  @override
  Future<void> closeDataWrites() async {}
  @override
  void disposeRuntimeCallbacks() => rootScope.dispose();
  @override
  JsCallbackScope createSettingsCallbackScope() => rootScope.fork();

  @override
  Map<String, Map<String, dynamic>> getSettingsDynamic({
    required JsCallbackScope callbacks,
  }) => {
    'tool': {'type': 'tool', 'title': title, 'requiresLogin': requiresLogin},
  };

  @override
  SourceTool readTool(String settingKey, JsCallbackScope callbacks) {
    openedScope = callbacks;
    return SourceTool(
      title,
      (args, {consume}) async {
        consume!(jsonEncode(await load()));
      },
      (args, {consume}) async {
        consume!(jsonEncode(await act(args.single as String)));
      },
    );
  }
}

Map<String, Object?> _checkInData({bool done = false}) => {
  'profile': {'name': 'Demo Reader'},
  'fields': [
    {'label': 'Points', 'value': done ? '128' : '118'},
  ],
  'calendar': {
    'today': '2026-04-16',
    'days': [
      {'date': '2026-04-01', 'status': 'missed'},
      if (done) {'date': '2026-04-16', 'status': 'checkedIn'},
    ],
  },
  'actions': [
    {'id': 'checkIn', 'label': 'Check in', 'enabled': !done},
  ],
};

Map<String, Object?> _speedData(List<String> routes) => {
  'list': {
    'title': 'Speed results',
    'items': [
      for (final route in routes) {'label': route, 'value': '8 MB/s'},
    ],
  },
  'actions': [
    {'id': 'measure', 'label': 'Run again'},
  ],
};

void main() {
  late ComicSourceManager manager;
  late SourceInstallations queue;
  final messages = <String>[];
  setUp(() {
    manager = ComicSourceManager();
    queue = SourceInstallations(
      manager: manager,
      repositories: SourceRepositories.instance,
      createClient: Dio.new,
    );
    messages.clear();
    registerShowMessageHandler((_, message) => messages.add(message));
    final muted = Log.isMuted;
    final language = appdata.settings['language'];
    Log.isMuted = true;
    appdata.settings['language'] = 'en-US';
    addTearDown(() async {
      manager.remove('tool_page_tests');
      await queue.closeAndWait();
      Log.isMuted = muted;
      appdata.settings['language'] = language;
      registerShowMessageHandler((_, _) {});
    });
  });

  final entry = find.text(_ToolsSource.title);

  Future<void> show(
    WidgetTester tester,
    _ToolsSource source, {
    bool tv = false,
    double scale = 1,
  }) async {
    manager.add(source);
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(scale)),
          child: SourceInstallationsScope(
            queue: queue,
            child: TvNavigation(enabled: tv, child: child!),
          ),
        ),
        home: const ComicSourcePage(),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Show source settings'));
    await tester.pumpAndSettle();
  }

  Future<void> open(WidgetTester tester) async {
    await tester.ensureVisible(entry);
    await tester.tap(entry);
    await tester.pumpAndSettle();
  }

  testWidgets(
    'confirmed check-in survives a failed refresh without resubmission',
    (tester) async {
      final semantics = tester.ensureSemantics();
      try {
        final submitted = Completer<Object?>();
        var reads = 0;
        final actions = <String>[];
        final source = _ToolsSource()
          ..load = () {
            reads++;
            if (reads == 2) throw StateError('Read failed');
            return _checkInData(done: reads >= 3);
          }
          ..act = (id) {
            actions.add(id);
            return submitted.future;
          };
        await show(tester, source);
        expect(reads, 0);
        await open(tester);
        expect(reads, 1);
        expect(actions, isEmpty);
        expect(
          find.bySemanticsLabel(RegExp('April 1, 2026.*Missed check-in')),
          findsOneWidget,
        );
        expect(
          find.bySemanticsLabel(RegExp('April 2, 2026.*No check-in data')),
          findsOneWidget,
        );
        final button = find.widgetWithText(FilledButton, 'Check in');
        await tester.tap(button);
        await tester.tap(button);
        await tester.pump();
        expect(actions, ['checkIn']);
        submitted.complete({'message': 'Check-in recorded'});
        await tester.pumpAndSettle();
        expect(find.text('Check-in recorded'), findsOneWidget);
        expect(find.text('Could not refresh the result'), findsOneWidget);
        expect(tester.widget<FilledButton>(button).onPressed, isNull);
        expect(find.text('118'), findsOneWidget);
        await tester.tap(find.widgetWithText(OutlinedButton, 'Retry'));
        await tester.pumpAndSettle();
        expect(reads, 3);
        expect(actions, ['checkIn']);
        expect(find.text('128'), findsOneWidget);
        expect(
          find.bySemanticsLabel(RegExp('April 16, 2026.*Today.*Checked in')),
          findsOneWidget,
        );
        expect(tester.widget<FilledButton>(button).onPressed, isNull);
      } finally {
        semantics.dispose();
      }
    },
  );

  testWidgets(
    'speed results replace the list in place and support remote navigation',
    (tester) async {
      final routes = [for (var i = 1; i <= 18; i++) 'Route $i'];
      var calls = 0;
      final source = _ToolsSource()
        ..load = () {
          calls++;
          return _speedData(routes);
        }
        ..act = (_) => {
          'message': 'Measurement finished',
          'data': _speedData(routes.reversed.toList()),
        };
      await show(tester, source, tv: true);
      await open(tester);
      final button = find.widgetWithText(FilledButton, 'Run again');
      Focus.of(
        tester.element(
          find.descendant(of: button, matching: find.text('Run again')),
        ),
      ).requestFocus();
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      expect(find.text('Measurement finished'), findsOneWidget);
      expect(calls, 1);
      expect(
        tester.getTopLeft(find.text('Route 18')).dy,
        lessThan(tester.getTopLeft(find.text('Route 17')).dy),
      );
      Focus.of(tester.element(find.text('Route 18'))).requestFocus();
      await tester.pumpAndSettle();
      for (var i = 0; i < 10; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
      }
      expect(tester.getCenter(find.text('Route 8')).dy, lessThan(600));
    },
  );

  testWidgets('closing a tool blocks reopening until its action settles', (
    tester,
  ) async {
    final pending = Completer<Object?>();
    var calls = 0;
    final source = _ToolsSource()
      ..load = (() => _speedData(['Route A']))
      ..act = (_) {
        calls++;
        return pending.future;
      };
    await show(tester, source);
    await open(tester);
    final scope = source.openedScope!;
    await tester.tap(find.widgetWithText(FilledButton, 'Run again'));
    await tester.pump();
    await tester.pageBack();
    await tester.pumpAndSettle();
    await open(tester);
    expect(messages, ['Still finishing the previous tool request']);
    expect(calls, 1);
    pending.complete({'message': 'Old result'});
    await tester.pumpAndSettle();
    expect(scope.checkActive, throwsA(isA<JsDisposedError>()));
    await open(tester);
    expect(find.text('Old result'), findsNothing);
    expect(find.text('Route A'), findsOneWidget);
  });

  testWidgets(
    'account change removes old data while a tool request is pending',
    (tester) async {
      final pending = Completer<Object?>();
      final source = _ToolsSource(requiresLogin: true)
        ..load = (() => _speedData(['Route A']))
        ..act = (_) => pending.future;
      await show(tester, source);
      expect(find.text('Log in to use this tool'), findsOneWidget);
      await open(tester);
      expect(source.openedScope, isNull);
      source.isLogged = true;
      manager.notifyStateChange();
      await tester.pumpAndSettle();
      await open(tester);
      expect(find.text('Route A'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Run again'));
      await tester.pump();
      source.accountRevision++;
      manager.notifyStateChange();
      await tester.pumpAndSettle();
      pending.complete({
        'data': _speedData(['Old account route']),
      });
      await tester.pumpAndSettle();
      expect(find.text('Route A'), findsNothing);
      expect(find.text('Old account route'), findsNothing);
      expect(
        find.text('The source or account changed. Reopen this tool.'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'narrow large text shows the calendar as a scrollable date list',
    (tester) async {
      final source = _ToolsSource()..load = () => _checkInData();
      await show(tester, source, scale: 2);
      await open(tester);
      await tester.binding.setSurfaceSize(const Size(320, 600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.textContaining('April 16, 2026'),
        200,
        scrollable: find.byType(Scrollable),
      );
      expect(find.textContaining('Today · No check-in data'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera_next/components/window_frame.dart';
import 'package:window_manager/window_manager.dart';

void main() {
  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('window_manager'),
          (_) async => false,
        );
  });
  tearDown(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('window_manager'), null),
  );

  testWidgets(
    'update installer waits for preparations, final persistence and late writes',
    (tester) async {
      final save = Completer<void>();
      final finalize = Completer<void>();
      final late = Completer<void>();
      addTearDown(() {
        if (!save.isCompleted) save.complete();
        if (!finalize.isCompleted) finalize.complete();
        if (!late.isCompleted) late.complete();
      });
      final events = <String>[];
      late WindowFrameController frame;
      await tester.pumpWidget(
        MaterialApp(
          builder: (_, child) => WindowFrame(
            child!,
            finalize: (drain) async {
              events.add('finalize');
              await finalize.future;
              await drain();
              events.add('saved');
            },
            onExit: () => events.add('exit'),
          ),
          home: Builder(
            builder: (context) {
              frame = WindowFrame.of(context);
              return const Scaffold();
            },
          ),
        ),
      );
      frame.addExitTask(() async {
        events.add('prepare');
        await save.future;
      });
      final closing = frame.closeForUpdate(() async => events.add('installer'));
      await tester.pump();
      expect(events, ['prepare']);
      save.complete();
      await tester.pump();
      expect(events, ['prepare', 'finalize']);
      frame.addExitTask(() async {
        await late.future;
        events.add('late write');
      });
      finalize.complete();
      await tester.pump();
      expect(events, isNot(contains('installer')));
      late.complete();
      await tester.pumpAndSettle();
      expect(await closing, isTrue);
      expect(events, [
        'prepare',
        'finalize',
        'late write',
        'saved',
        'installer',
        'exit',
      ]);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'a declined close guard drops the update action before a later normal exit',
    (tester) async {
      var allow = false;
      var launches = 0;
      var exited = false;
      late WindowFrameController frame;
      await tester.pumpWidget(
        MaterialApp(
          builder: (_, child) =>
              WindowFrame(child!, onExit: () => exited = true),
          home: Builder(
            builder: (context) {
              frame = WindowFrame.of(context);
              return const Scaffold();
            },
          ),
        ),
      );
      frame.addCloseListener(() => allow);
      expect(await frame.closeForUpdate(() async => launches++), isFalse);
      expect(launches, 0);
      allow = true;
      (tester.state(find.byType(WindowFrame)) as WindowListener)
          .onWindowClose();
      await tester.pumpAndSettle();
      expect(exited, isTrue);
      expect(launches, 0);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'failed final persistence prevents installation and retry launches exactly once',
    (tester) async {
      var attempts = 0;
      var launches = 0;
      var exited = false;
      late WindowFrameController frame;
      await tester.pumpWidget(
        MaterialApp(
          builder: (_, child) => WindowFrame(
            child!,
            finalize: (_) async {
              if (++attempts == 1) throw StateError('final save failed');
            },
            onExit: () => exited = true,
          ),
          home: Builder(
            builder: (context) {
              frame = WindowFrame.of(context);
              return const Scaffold();
            },
          ),
        ),
      );
      final closing = frame.closeForUpdate(() async => launches++);
      await tester.pumpAndSettle();
      expect(await closing, isFalse);
      expect(tester.takeException(), isA<StateError>());
      expect(launches, 0);
      expect(exited, isFalse);
      (tester.state(find.byType(WindowFrame)) as WindowListener)
          .onWindowClose();
      await tester.pumpAndSettle();
      expect(launches, 1);
      expect(exited, isTrue);
      await tester.pumpWidget(const SizedBox());
    },
  );
}

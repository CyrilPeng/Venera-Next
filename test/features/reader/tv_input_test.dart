import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera_next/components/tv_navigation.dart';
import 'package:venera_next/features/reader/exit_guard.dart';
import 'package:venera_next/features/reader/tv_input.dart';

class _Harness extends StatefulWidget {
  const _Harness({super.key});
  @override
  State<_Harness> createState() => _HarnessState();
}

class _HarnessState extends State<_Harness> {
  bool menuOpen = false;
  final keys = <KeyEvent>[];
  int cancelled = 0;
  int exits = 0;
  int actions = 0;

  void closeMenu() => setState(() => menuOpen = false);

  @override
  Widget build(BuildContext context) => TvReaderInput(
    menuOpen: menuOpen,
    onToggleMenu: () => setState(() => menuOpen = !menuOpen),
    onReadKey: keys.add,
    onCancelReadKeys: () => cancelled++,
    onExit: () async => exits++,
    child: Column(
      children: [
        const Expanded(child: Center(child: Text('reading'))),
        if (menuOpen)
          Row(
            children: [
              TextButton(
                onPressed: () => actions++,
                child: const Text('first action'),
              ),
              TextButton(
                onPressed: () => actions++,
                child: const Text('second action'),
              ),
            ],
          ),
      ],
    ),
  );
}

void main() {
  testWidgets(
    'Android TV key and system back dismiss one layer without exiting the reader',
    (tester) async {
      final navigator = GlobalKey<NavigatorState>();
      final reader = GlobalKey<_HarnessState>();
      var saves = 0;
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: navigator,
          builder: (_, child) => TvNavigation(
            enabled: true,
            onBack: () => unawaited(navigator.currentState!.maybePop()),
            child: child!,
          ),
          home: const Scaffold(body: Text('library')),
        ),
      );
      unawaited(
        navigator.currentState!.push<void>(
          MaterialPageRoute(
            builder: (_) => ReaderExitGuard(
              onBackRequested: () {
                if (!reader.currentState!.menuOpen) return false;
                reader.currentState!.closeMenu();
                return true;
              },
              prepare: () async {
                saves++;
                return () {};
              },
              holdForLeave: () => () {},
              onError: (_, _) {},
              child: Scaffold(body: _Harness(key: reader)),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      expect(reader.currentState!.menuOpen, isTrue);
      for (final title in ['subtitles', 'dialogue']) {
        unawaited(
          showDialog<void>(
            context: reader.currentContext!,
            builder: (_) => AlertDialog(
              content: Focus(autofocus: true, child: Text(title)),
            ),
          ),
        );
        await tester.pumpAndSettle();
      }
      expect(find.byType(AlertDialog), findsNWidgets(2));

      Future<void> back() async {
        // Android TV 16 can deliver both notifications for one remote press.
        await tester.sendKeyEvent(
          LogicalKeyboardKey.goBack,
          physicalKey: PhysicalKeyboardKey.escape,
        );
        await tester.pump();
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
      }

      await back();
      expect(find.text('dialogue'), findsNothing);
      expect(find.text('subtitles'), findsOneWidget);
      await back();
      expect(find.byType(AlertDialog), findsNothing);
      expect(reader.currentState!.menuOpen, isTrue);
      await back();
      expect(reader.currentState!.menuOpen, isFalse);
      expect(reader.currentState!.exits, 0);
      expect(saves, 0);
      await back();
      expect(saves, 1);
      expect(find.text('library'), findsOneWidget);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets(
    'reader handles page keys but menus only handle focus and actions',
    (tester) async {
      final key = GlobalKey<_HarnessState>();
      await tester.pumpWidget(
        MaterialApp(
          builder: (_, child) => TvNavigation(enabled: true, child: child!),
          home: Scaffold(body: _Harness(key: key)),
        ),
      );
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      expect(key.currentState!.keys, hasLength(2));
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      expect(key.currentState!.menuOpen, isTrue);
      expect(key.currentState!.cancelled, greaterThan(0));
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(key.currentState!.keys, hasLength(2));
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      expect(key.currentState!.actions, 1);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(key.currentState!.menuOpen, isFalse);
      expect(key.currentState!.exits, 0);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      expect(key.currentState!.keys, hasLength(4));
      await tester.sendKeyEvent(LogicalKeyboardKey.gameButtonB);
      expect(key.currentState!.exits, 1);
    },
  );

  testWidgets(
    'a goBack key without Android system navigation still exits the reader',
    (tester) async {
      final key = GlobalKey<_HarnessState>();
      await tester.pumpWidget(
        MaterialApp(
          builder: (_, child) => TvNavigation(enabled: true, child: child!),
          home: Scaffold(body: _Harness(key: key)),
        ),
      );
      await tester.pumpAndSettle();
      // Use the remote key map even though the host is not Android.
      await tester.sendKeyEvent(
        LogicalKeyboardKey.goBack,
        platform: 'android',
        physicalKey: PhysicalKeyboardKey.escape,
      );
      expect(key.currentState!.exits, 1);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.linux),
  );

  testWidgets('backgrounding cancels input and ignores remote repeats', (
    tester,
  ) async {
    final key = GlobalKey<_HarnessState>();
    await tester.pumpWidget(
      MaterialApp(
        builder: (_, child) => TvNavigation(enabled: true, child: child!),
        home: Scaffold(body: _Harness(key: key)),
      ),
    );
    await tester.pumpAndSettle();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowRight);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    final cancelled = key.currentState!.cancelled;
    expect(cancelled, greaterThan(0));
    final count = key.currentState!.keys.length;
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowRight);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowRight);
    expect(key.currentState!.keys, hasLength(count));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  });

  testWidgets('system back closes the menu before starting guarded save', (
    tester,
  ) async {
    var menu = true;
    var saves = 0;
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(navigatorKey: navigator, home: const SizedBox()),
    );
    navigator.currentState!.push(
      MaterialPageRoute<void>(
        builder: (_) => ReaderExitGuard(
          onBackRequested: () {
            if (!menu) return false;
            menu = false;
            return true;
          },
          prepare: () async {
            saves++;
            return () {};
          },
          holdForLeave: () => () {},
          onError: (_, _) {},
          child: const Text('reader'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await navigator.currentState!.maybePop();
    await tester.pumpAndSettle();
    expect(menu, isFalse);
    expect(saves, 0);
    expect(find.text('reader'), findsOneWidget);
    await navigator.currentState!.maybePop();
    await tester.pumpAndSettle();
    expect(saves, 1);
    expect(find.text('reader'), findsNothing);
  });
}

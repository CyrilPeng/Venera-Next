import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera_next/components/scroll.dart';
import 'package:venera_next/features/sync/comic_archive_page.dart';
import 'package:venera_next/features/sync/comic_backup.dart';
import 'package:venera_next/foundation/app_language.dart';
import 'package:venera_next/foundation/app_locale.dart';
import 'package:venera_next/foundation/appdata.dart';
import 'package:venera_next/foundation/context.dart';
import 'package:venera_next/foundation/translations.dart';

import '../../support/ui_regression_capture.dart';
import 'support/comic_archive_fixture.dart';

class _TrackedFile extends BackupFile {
  _TrackedFile(this.index, this.reads)
    : super(name: 'archive-$index.cbz', size: 100, modified: DateTime(2026));

  final int index;
  final Set<int> reads;

  @override
  String get name {
    reads.add(index);
    return super.name;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(AppTranslation.init);
  setUpAll(loadUiRegressionFonts);
  Object? oldLanguage;
  final repaint = GlobalKey();
  setUp(() {
    oldLanguage = appdata.settings['language'];
    appdata.settings['language'] = 'en-US';
  });
  tearDown(() => appdata.settings['language'] = oldLanguage);

  Future<void> mount(
    WidgetTester tester,
    ComicBackupManager manager, {
    Size size = const Size(375, 667),
    double textScale = 1,
    Brightness brightness = Brightness.light,
  }) async {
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
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(textScale),
            disableAnimations: true,
          ),
          child: child!,
        ),
        home: RepaintBoundary(
          key: repaint,
          child: ComicArchivePage(manager: manager),
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets(
    'filtering is local, keeps selection, and never acts on hidden files',
    (tester) async {
      final ops = ArchiveListingFakeOps()
        ..files = [
          archiveFixtureFile('Alpha.CBZ'),
          archiveFixtureFile('Beta.cbz'),
        ];
      final manager = ComicBackupManager(
        operations: ops,
        readConfig: archiveFixtureConfig,
      );
      await mount(tester, manager);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Beta.cbz'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Search'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), ' ALPHA ');
      await tester.pumpAndSettle();
      expect(find.text('Beta.cbz'), findsNothing);
      expect(find.text('Alpha.CBZ'), findsOneWidget);
      expect(find.text('Delete'), findsNothing);
      expect(find.text('Download and Import'), findsNothing);
      expect(
        find.text('Selected: 1 (1 hidden) · Clear filter'),
        findsOneWidget,
      );
      await tester.enterText(find.byType(TextField), 'missing');
      await tester.pumpAndSettle();
      expect(find.text('No matching files'), findsOneWidget);
      await tester.tap(find.byIcon(Icons.filter_alt_off_outlined));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<CheckboxListTile>(
              find.widgetWithText(CheckboxListTile, 'Beta.cbz'),
            )
            .value,
        isTrue,
      );
      expect(find.text('Selected files: 1'), findsOneWidget);
      expect(ops.listCalls, 1);
      expect(ops.deleteCalls, 0);
    },
  );

  testWidgets(
    'dragging the archive thumb navigates a long directory',
    (tester) async {
      final reads = <int>{};
      final ops = ArchiveListingFakeOps()
        ..files = List.generate(5000, (i) => _TrackedFile(i, reads));
      await mount(
        tester,
        ComicBackupManager(operations: ops, readConfig: archiveFixtureConfig),
      );
      await tester.pumpAndSettle();
      final controller = tester
          .widget<AppScrollBar>(find.byType(AppScrollBar))
          .controller;
      final thumb = find.descendant(
        of: find.byType(AppScrollBar),
        matching: find.byIcon(Icons.arrow_drop_down),
      );
      expect(thumb, findsOneWidget);
      reads.clear();
      await tester.drag(thumb, const Offset(0, 310));
      await tester.pumpAndSettle();
      expect(
        controller.offset,
        greaterThan(controller.position.maxScrollExtent * .3),
      );
      expect(ops.listCalls, 1);
      // Count transient rows too, not just widgets still mounted at rest.
      expect(reads.length, lessThan(60));
      expect(find.byType(CheckboxListTile).evaluate().length, lessThan(60));
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  for (final count in [1, 5000]) {
    testWidgets(
      'last archive keeps its full name above navigation: $count',
      (tester) async {
        const name = '봄날의 기차표_외전_2026-11-02_첫 번째 여행_제주도_고화질_최종본.cbz';
        final ops = ArchiveListingFakeOps()
          ..files = [
            for (var i = 1; i < count; i++) archiveFixtureFile('file-$i.cbz'),
            BackupFile(name: name, size: 100, modified: DateTime(2025)),
          ];
        appdata.settings['language'] = 'ko-KR';
        tester.view.padding = const FakeViewPadding(bottom: 48);
        tester.view.viewPadding = const FakeViewPadding(bottom: 48);
        addTearDown(tester.view.resetPadding);
        addTearDown(tester.view.resetViewPadding);
        await mount(
          tester,
          ComicBackupManager(operations: ops, readConfig: archiveFixtureConfig),
          size: const Size(360, 800),
          textScale: 2,
        );
        await tester.pumpAndSettle();
        final controller = tester
            .widget<AppScrollBar>(find.byType(AppScrollBar))
            .controller;
        controller.jumpTo(controller.position.maxScrollExtent);
        await tester.pumpAndSettle();
        final title = find.text(name);
        final row = find.widgetWithText(CheckboxListTile, name);
        expect(
          tester.renderObject<RenderParagraph>(title).didExceedMaxLines,
          isFalse,
        );
        expect(tester.getBottomLeft(row).dy, lessThanOrEqualTo(800 - 48));
        expect(row.hitTestable(), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.android),
    );
  }

  for (final mouse in [true, false]) {
    testWidgets(
      'scroll from the filename hint with ${mouse ? "wheel" : "touch"}',
      (tester) async {
        final ops = ArchiveListingFakeOps()
          ..files = List.generate(
            50,
            (i) => archiveFixtureFile('archive-$i.cbz'),
          );
        await mount(
          tester,
          ComicBackupManager(operations: ops, readConfig: archiveFixtureConfig),
        );
        await tester.pumpAndSettle();
        final controller = tester
            .widget<AppScrollBar>(find.byType(AppScrollBar))
            .controller;
        final row = find.byType(CheckboxListTile).at(2);
        final hint = find.textContaining('.cbz\n', findRichText: true);
        if (mouse) {
          final pointer = await tester.createGesture(
            kind: PointerDeviceKind.mouse,
          );
          await pointer.addPointer(location: tester.getCenter(row));
          addTearDown(pointer.removePointer);
          await tester.pump(const Duration(milliseconds: 600));
        } else {
          await tester.longPress(row);
        }
        await tester.pumpAndSettle();
        final point = tester.getCenter(hint);
        if (mouse) {
          await tester.sendEventToBinding(
            PointerScrollEvent(
              position: point,
              scrollDelta: const Offset(0, 65),
            ),
          );
        } else {
          await tester.dragFrom(point, const Offset(0, -110));
        }
        await tester.pump();
        expect(controller.offset, greaterThan(0));
        expect(hint, findsNothing);
        expect(find.textContaining('Selected files:'), findsNothing);
        await tester.pumpAndSettle();
      },
    );
  }

  testWidgets('a long press reveals the full filename without selecting', (
    tester,
  ) async {
    final name = 'A long filename ' * 4 + 'vol-42.cbz';
    final ops = ArchiveListingFakeOps()..files = [archiveFixtureFile(name)];
    await mount(
      tester,
      ComicBackupManager(operations: ops, readConfig: archiveFixtureConfig),
      textScale: 2,
    );
    await tester.pumpAndSettle();
    await tester.longPress(find.text(name));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('vol-42.cbz\n', findRichText: true),
      findsOneWidget,
    );
    expect(
      tester.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value,
      isFalse,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'landscape search keeps matches visible above the keyboard with a selection',
    (tester) async {
      final ops = ArchiveListingFakeOps()
        ..files = [
          archiveFixtureFile('One.cbz'),
          archiveFixtureFile('Two.cbz'),
        ];
      final manager = ComicBackupManager(
        operations: ops,
        readConfig: archiveFixtureConfig,
      );
      await mount(tester, manager, size: const Size(720, 360));
      await tester.pumpAndSettle();
      await tester.tap(find.text('One.cbz'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Search'));
      tester.view.viewInsets = const FakeViewPadding(bottom: 212);
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'one');
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('One.cbz').hitTestable(), findsOneWidget);
      expect(
        tester.getBottomLeft(find.text('One.cbz')).dy,
        lessThan(360 - 212),
      );
      tester.view.resetViewInsets();
      await tester.pumpAndSettle();
      expect(find.text('Selected files: 1'), findsOneWidget);
      expect(find.text('Download and Import').hitTestable(), findsOneWidget);
    },
  );

  testWidgets('a cached directory remains browsable during the fresh request', (
    tester,
  ) async {
    final file = archiveFixtureFile('old.cbz');
    final ops = ArchiveListingFakeOps()..files = [file];
    final manager = ComicBackupManager(
      operations: ops,
      readConfig: archiveFixtureConfig,
    );
    await manager.refreshListing();
    final fresh = Completer<List<BackupFile>>();
    ops.onList = (_) => fresh.future;
    await mount(tester, manager);
    expect(find.text('old.cbz'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    await tester.tap(find.byType(CheckboxListTile));
    await tester.pump();
    expect(
      tester.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value,
      isTrue,
    );
    fresh.complete([
      archiveFixtureFile('old.cbz'),
      archiveFixtureFile('new.cbz'),
    ]);
    await tester.pumpAndSettle();
    expect(find.text('new.cbz'), findsOneWidget);
    expect(
      tester
          .widgetList<CheckboxListTile>(find.byType(CheckboxListTile))
          .where((tile) => tile.value == true),
      hasLength(1),
    );
    expect(find.byType(LinearProgressIndicator), findsNothing);
  });

  testWidgets('changed file metadata removes the old selection', (
    tester,
  ) async {
    final ops = ArchiveListingFakeOps()
      ..files = [archiveFixtureFile('old.cbz')];
    final manager = ComicBackupManager(
      operations: ops,
      readConfig: archiveFixtureConfig,
    );
    await manager.refreshListing();
    final fresh = Completer<List<BackupFile>>();
    ops.onList = (_) => fresh.future;
    await mount(tester, manager);
    await tester.tap(find.byType(CheckboxListTile));
    await tester.pump();
    fresh.complete([archiveFixtureFile('old.cbz', size: 200)]);
    await tester.pumpAndSettle();
    expect(
      tester.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value,
      isFalse,
    );
    expect(find.text('Download and Import'.tl), findsNothing);
  });

  testWidgets(
    'refreshing while delete confirmation is open cannot delete a changed target',
    (tester) async {
      final messages = <String>[];
      registerShowMessageHandler((_, message) => messages.add(message));
      addTearDown(() => registerShowMessageHandler((_, _) {}));
      final ops = ArchiveListingFakeOps()
        ..files = [archiveFixtureFile('old.cbz')];
      final manager = ComicBackupManager(
        operations: ops,
        readConfig: archiveFixtureConfig,
      );
      await manager.refreshListing();
      final fresh = Completer<List<BackupFile>>();
      ops.onList = (_) => fresh.future;
      await mount(tester, manager);
      await tester.tap(find.byType(CheckboxListTile));
      await tester.pump();
      await tester.tap(find.text('Delete'.tl));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Delete selected archive files?'.tl), findsOneWidget);
      fresh.complete([archiveFixtureFile('old.cbz', size: 200)]);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Confirm'.tl));
      await tester.pumpAndSettle();
      expect(ops.deleteCalls, 0);
      expect(
        messages,
        contains(
          'Selected archive files changed. Please select them again.'.tl,
        ),
      );
    },
  );

  testWidgets('an empty successful cache stays distinguishable from loading', (
    tester,
  ) async {
    final ops = ArchiveListingFakeOps();
    final manager = ComicBackupManager(
      operations: ops,
      readConfig: archiveFixtureConfig,
    );
    await manager.refreshListing();
    final fresh = Completer<List<BackupFile>>();
    ops.onList = (_) => fresh.future;
    await mount(tester, manager);
    expect(find.text('No archive files'.tl), findsOneWidget);
    fresh.completeError(StateError('offline'));
    await tester.pumpAndSettle();
    expect(find.text('No archive files'.tl), findsOneWidget);
    expect(
      find.text('Refresh failed. Showing the last loaded archive list.'.tl),
      findsOneWidget,
    );
  });

  testWidgets(
    'a late completion after leaving the page does not update disposed UI',
    (tester) async {
      final gate = Completer<List<BackupFile>>();
      final ops = ArchiveListingFakeOps()..onList = (_) => gate.future;
      final manager = ComicBackupManager(
        operations: ops,
        readConfig: archiveFixtureConfig,
      );
      await mount(tester, manager);
      await tester.pumpWidget(const SizedBox());
      gate.complete([archiveFixtureFile('new.cbz')]);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(manager.cachedListing()!.files.single.name, 'new.cbz');
    },
  );

  for (final locale in AppLanguage.values) {
    final language = locale.preference;
    testWidgets(
      'refresh failure retains data and supports large text: $language',
      (tester) async {
        appdata.settings['language'] = language;
        final ops = ArchiveListingFakeOps()
          ..files = [archiveFixtureFile('old.cbz')];
        final manager = ComicBackupManager(
          operations: ops,
          readConfig: archiveFixtureConfig,
        );
        await manager.refreshListing();
        ops.onList = (_) async => throw StateError('offline');
        await mount(
          tester,
          manager,
          size: language == 'ja-JP'
              ? const Size(667, 375)
              : const Size(375, 667),
          textScale: 2,
          brightness: language == 'zh-TW' || language == 'ja-JP'
              ? Brightness.dark
              : Brightness.light,
        );
        await tester.pumpAndSettle();
        expect(
          find.text('Refresh failed. Showing the last loaded archive list.'.tl),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
        await captureUiRegression(
          tester,
          repaint,
          'archive-cached-error-$language',
        );
        ops.onList = null;
        ops.files = [archiveFixtureFile('new.cbz')];
        await tester.ensureVisible(find.text('Retry'.tl));
        await tester.tap(find.text('Retry'.tl));
        await tester.pumpAndSettle();
        expect(find.text('new.cbz'), findsOneWidget);
        expect(find.text('old.cbz'), findsNothing);
        expect(
          find.text('Refresh failed. Showing the last loaded archive list.'.tl),
          findsNothing,
        );
      },
    );
  }
}

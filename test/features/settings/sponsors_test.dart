import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera_next/features/settings/sponsor_catalog.dart';
import 'package:venera_next/features/settings/sponsors.dart';
import 'package:venera_next/foundation/appdata.dart';
import 'package:venera_next/foundation/translations.dart';

const _individualTab = ValueKey('acknowledgement-individual');
const _collectiveTab = ValueKey('acknowledgement-collective');

SponsorCatalog _catalog({int collectiveCount = 300}) => SponsorCatalog(
  current: const [
    Sponsor(
      name: 'Pinned name',
      emphasis: SponsorEmphasis.bold,
      placement: SponsorPlacement.pinned,
    ),
    Sponsor(name: 'Ordinary name'),
    Sponsor(name: 'Bold name', emphasis: SponsorEmphasis.bold),
  ],
  historical: const [
    Sponsor(name: 'Past bold name', emphasis: SponsorEmphasis.bold),
    Sponsor(name: 'One-time name'),
  ],
  collective: [
    for (var index = 0; index < collectiveCount; index++)
      Sponsor(name: 'Supporter ${index.toString().padLeft(4, '0')}'),
  ],
);

Widget _host(
  SponsorsPage page, {
  Brightness brightness = Brightness.light,
  double textScale = 1,
  GlobalKey? capture,
}) => RepaintBoundary(
  key: capture,
  child: MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: ThemeData(
      brightness: brightness,
      platform: TargetPlatform.android,
      fontFamily: Platform.environment['SPONSOR_QA_FONT'] == null
          ? null
          : 'SponsorQA',
    ),
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context).copyWith(
        textScaler: TextScaler.linear(textScale),
        disableAnimations: true,
      ),
      child: child!,
    ),
    home: Scaffold(body: page),
  ),
);

Future<void> _capture(WidgetTester tester, GlobalKey key, String name) async {
  final output = Platform.environment['SPONSOR_QA_DIRECTORY'];
  if (output == null) return;
  await tester.runAsync(() async {
    final boundary =
        key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: 1);
    try {
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      await Directory(output).create(recursive: true);
      await File('$output/$name.png').writeAsBytes(bytes!.buffer.asUint8List());
    } finally {
      image.dispose();
    }
  });
}

Future<void> _scrollTo(WidgetTester tester, Finder finder) async {
  await tester.scrollUntilVisible(
    finder,
    200,
    scrollable: find.byType(Scrollable).first,
    maxScrolls: 60,
  );
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  Object? previousLanguage;
  setUpAll(() async {
    await AppTranslation.init();
    await (FontLoader(
      'MaterialIcons',
    )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
    final font = Platform.environment['SPONSOR_QA_FONT'];
    if (font != null) {
      await (FontLoader(
        'SponsorQA',
      )..addFont(File(font).readAsBytes().then(ByteData.sublistView))).load();
    }
  });
  setUp(() {
    previousLanguage = appdata.settings['language'];
    appdata.settings['language'] = 'en-US';
  });
  tearDown(() => appdata.settings['language'] = previousLanguage);

  test('amount-free records preserve order and display attributes', () {
    final catalog = SponsorCatalog.fromJson({
      'schemaVersion': 3,
      'sections': {
        'current': [
          {'name': 'Pinned', 'emphasis': 'bold', 'placement': 'pinned'},
          {'name': 'Ordinary', 'emphasis': 'normal', 'placement': 'regular'},
          {'name': 'Bold', 'emphasis': 'bold', 'placement': 'regular'},
        ],
        'historical': [
          {'name': 'Past bold', 'emphasis': 'bold', 'placement': 'regular'},
        ],
        'collective': [
          {'name': 'Same name', 'emphasis': 'normal', 'placement': 'regular'},
          {'name': 'Same name', 'emphasis': 'normal', 'placement': 'regular'},
        ],
      },
    });
    expect(catalog.current.map((sponsor) => sponsor.name), [
      'Pinned',
      'Ordinary',
      'Bold',
    ]);
    expect(catalog.current.first.placement, SponsorPlacement.pinned);
    expect(catalog.historical.single.emphasis, SponsorEmphasis.bold);
    expect(catalog.historical.single.placement, SponsorPlacement.regular);
    expect(catalog.collective.length, 2);
    expect(
      () => catalog.current.add(const Sponsor(name: 'Extra')),
      throwsUnsupportedError,
    );
  });

  test('legacy sectioned and flat feeds remain readable', () {
    final sectioned = SponsorCatalog.fromJson({
      'schemaVersion': 2,
      'sections': {
        'featured': [
          {'name': 'Pinned', 'tier': 200, 'kind': 'monthly'},
        ],
        'current': [
          {'name': 'Current', 'tier': 80, 'kind': 'monthly'},
        ],
        'love': [
          {'name': 'Small once', 'tier': 10, 'kind': 'oneTime'},
        ],
        'historical': [
          {'name': 'Past top', 'tier': 200, 'kind': 'monthly'},
          {'name': 'One-time', 'tier': 30, 'kind': 'oneTime'},
        ],
      },
    });
    expect(sectioned.current.map((sponsor) => sponsor.name), [
      'Pinned',
      'Current',
    ]);
    expect(sectioned.current.first.placement, SponsorPlacement.pinned);
    expect(sectioned.historical.first.emphasis, SponsorEmphasis.bold);
    expect(sectioned.historical.first.placement, SponsorPlacement.regular);
    expect(sectioned.collective.single.emphasis, SponsorEmphasis.normal);
    final flat = SponsorCatalog.fromJson({
      'sponsors': [
        {'name': 'Current', 'tier': 30},
        {'name': 'Pinned', 'tier': 200},
      ],
    });
    expect(flat.current.map((sponsor) => sponsor.name), ['Pinned', 'Current']);
    expect(flat.collective, isEmpty);
    expect(SponsorCatalog.fromJson({'sections': {}}).isEmpty, isTrue);
    expect(
      SponsorCatalog.fromJson({
        'sections': {
          'love': [
            {'name': 'Only collective', 'tier': 10},
          ],
        },
      }).isEmpty,
      isFalse,
    );
  });

  test('invalid attributes or monetary fields cannot enter the new feed', () {
    const valid = {
      'name': 'Name',
      'emphasis': 'normal',
      'placement': 'regular',
    };
    for (final (section, raw) in <(String, Object?)>[
      ('current', {...valid, 'name': ''}),
      ('current', {...valid, 'tier': 80}),
      ('current', {...valid, 'placement': 'pinned'}),
      ('historical', {...valid, 'emphasis': 'bold', 'placement': 'pinned'}),
      ('collective', {...valid, 'emphasis': 'bold'}),
      ('collective', {...valid, 'name': 'Name\nSecond line'}),
    ]) {
      expect(
        () => SponsorCatalog.fromJson({
          'schemaVersion': 3,
          'sections': {
            'current': [],
            'historical': [],
            'collective': [],
            section: [raw],
          },
        }),
        throwsFormatException,
      );
    }
    expect(
      () => SponsorCatalog.fromJson({'schemaVersion': 3, 'sections': {}}),
      throwsFormatException,
    );
    expect(
      () => SponsorCatalog.fromJson({'schemaVersion': 4}),
      throwsFormatException,
    );
    expect(
      () => SponsorCatalog.fromJson({
        'sponsors': [
          {'name': 'Invalid flat', 'tier': 10},
        ],
      }),
      throwsFormatException,
    );
  });

  testWidgets('donation remains available while the list loads or fails', (
    tester,
  ) async {
    const channel = MethodChannel('plugins.flutter.io/url_launcher');
    final messenger = tester.binding.defaultBinaryMessenger;
    final launched = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method != 'launch') return null;
      launched.add(call.arguments['url'] as String);
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final firstLoad = Completer<SponsorCatalog>();
    var loads = 0;
    await tester.pumpWidget(
      _host(
        SponsorsPage(
          loader: () async {
            if (++loads == 1) return firstLoad.future;
            return const SponsorCatalog();
          },
        ),
      ),
    );
    final action = find.text('Sponsor on Afdian');
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(action.hitTestable(), findsOneWidget);
    expect(
      tester.getBottomLeft(action).dy,
      lessThan(tester.getTopLeft(find.text('Sponsor list')).dy),
    );
    await tester.tap(action);
    await tester.pump();
    firstLoad.completeError(StateError('Offline'));
    await tester.pumpAndSettle();
    expect(find.text('Failed to load sponsors'), findsOneWidget);
    await tester.tap(action);
    await tester.pump();
    expect(launched, [
      'https://ifdian.net/a/cyril/plan',
      'https://ifdian.net/a/cyril/plan',
    ]);
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(loads, 2);
    expect(find.text('No acknowledgements yet'), findsNWidgets(2));
    expect(tester.takeException(), isNull);
  });

  testWidgets('individual names use one list style with no amounts or crowns', (
    tester,
  ) async {
    await tester.pumpWidget(
      _host(SponsorsPage(loader: () async => _catalog())),
    );
    await tester.pumpAndSettle();
    expect(find.text('Current'), findsOneWidget);
    expect(find.text('Past'), findsOneWidget);
    expect(find.text('Pinned name'), findsOneWidget);
    expect(find.text('Ordinary name'), findsOneWidget);
    expect(find.text('Supporter 0000'), findsNothing);
    expect(find.byType(TextField), findsNothing);
    expect(
      tester.widget<Text>(find.text('Pinned name')).style!.fontWeight,
      FontWeight.w700,
    );
    expect(
      tester.widget<Text>(find.text('Ordinary name')).style!.fontWeight,
      FontWeight.w400,
    );
    expect(
      tester.widget<Text>(find.text('Past bold name')).style!.fontWeight,
      FontWeight.w700,
    );
    final strings = tester
        .widgetList<Text>(find.byType(Text))
        .map((text) => text.data ?? '')
        .join('\n');
    expect(strings, isNot(contains('¥')));
    expect(strings, isNot(contains('👑')));
    expect(strings, isNot(contains('Featured Sponsors')));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'collective names are lazy and nickname search covers the full list',
    (tester) async {
      tester.view.physicalSize = const Size(375, 812);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      var loads = 0;
      await tester.pumpWidget(
        _host(
          SponsorsPage(
            loader: () async {
              loads++;
              return _catalog();
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(_collectiveTab));
      await tester.pumpAndSettle();
      expect(find.text('Pinned name'), findsNothing);
      expect(find.text('Supporter 0000'), findsOneWidget);
      expect(find.text('Supporter 0299'), findsNothing);
      expect(find.byType(Text).evaluate().length, lessThan(80));
      await tester.enterText(find.byType(TextField), ' SUPPORTER 0299 ');
      await tester.pumpAndSettle();
      expect(find.text('Supporter 0299'), findsOneWidget);
      expect(find.text('Nicknames: 1'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'Missing person');
      await tester.pumpAndSettle();
      expect(find.text('No matching nicknames'), findsOneWidget);
      await tester.tap(find.byTooltip('Clear search'));
      await tester.pumpAndSettle();
      expect(find.text('Supporter 0000'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Supporter 0299'),
        500,
        scrollable: find.byType(Scrollable).first,
        maxScrolls: 40,
      );
      await tester.pumpAndSettle();
      expect(find.text('Supporter 0299').hitTestable(), findsOneWidget);
      expect(find.byKey(_individualTab).hitTestable(), findsOneWidget);
      await tester.tap(find.byKey(_individualTab));
      await tester.pumpAndSettle();
      expect(find.text('Pinned name').hitTestable(), findsOneWidget);
      expect(loads, 1);
      expect(tester.takeException(), isNull);
    },
  );

  for (final language in ['zh-CN', 'zh-TW', 'en-US', 'de-DE', 'ja-JP']) {
    for (final brightness in Brightness.values) {
      for (final size in [const Size(375, 812), const Size(812, 375)]) {
        testWidgets(
          'tabs and search fit $language $brightness $size at double text size',
          (tester) async {
            appdata.settings['language'] = language;
            tester.view.physicalSize = size;
            tester.view.devicePixelRatio = 1;
            addTearDown(tester.view.resetPhysicalSize);
            addTearDown(tester.view.resetDevicePixelRatio);
            await tester.pumpWidget(
              _host(
                SponsorsPage(loader: () async => _catalog(collectiveCount: 10)),
                brightness: brightness,
                textScale: 2,
              ),
            );
            await tester.pumpAndSettle();
            await _scrollTo(tester, find.byKey(_collectiveTab));
            expect(find.byKey(_collectiveTab).hitTestable(), findsOneWidget);
            await tester.tap(find.byKey(_collectiveTab));
            await tester.pumpAndSettle();
            await _scrollTo(tester, find.byType(TextField));
            await tester.enterText(find.byType(TextField), '0009');
            await tester.pumpAndSettle();
            await _scrollTo(tester, find.text('Supporter 0009'));
            expect(find.text('Supporter 0009').hitTestable(), findsOneWidget);
            expect(tester.takeException(), isNull);
          },
        );
      }
    }
  }

  testWidgets(
    'render the finished individual and collective acknowledgements',
    (tester) async {
      appdata.settings['language'] = 'zh-CN';
      tester.view.physicalSize = const Size(375, 812);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      const sample = SponsorCatalog(
        current: [
          Sponsor(
            name: '晴空',
            emphasis: SponsorEmphasis.bold,
            placement: SponsorPlacement.pinned,
          ),
          Sponsor(name: '墨川'),
          Sponsor(name: '青禾', emphasis: SponsorEmphasis.bold),
          Sponsor(name: '山海'),
        ],
        historical: [
          Sponsor(name: '流云', emphasis: SponsorEmphasis.bold),
          Sponsor(name: '白帆'),
        ],
        collective: [
          Sponsor(name: '风筝与青鸟'),
          Sponsor(name: '小纸船'),
          Sponsor(name: '鹿鸣'),
          Sponsor(name: '林间晚风'),
          Sponsor(name: '星河'),
          Sponsor(name: '橘子汽水'),
          Sponsor(name: '木叶'),
          Sponsor(name: '听雨'),
        ],
      );
      final capture = GlobalKey();
      await tester.pumpWidget(
        _host(SponsorsPage(loader: () async => sample), capture: capture),
      );
      await tester.pumpAndSettle();
      await _capture(tester, capture, 'app-individual');
      await tester.tap(find.byKey(_collectiveTab));
      await tester.pumpAndSettle();
      await _capture(tester, capture, 'app-collective');
      expect(find.text('风筝与青鸟'), findsOneWidget);
      expect(find.text('共 8 个昵称'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}

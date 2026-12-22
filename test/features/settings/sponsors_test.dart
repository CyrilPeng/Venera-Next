import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:dio/dio.dart';
import 'package:venera_next/features/settings/sponsor_catalog.dart';
import 'package:venera_next/features/settings/sponsors.dart';
import 'package:venera_next/features/settings/sponsors_loader.dart';
import 'package:venera_next/foundation/app_language.dart';
import 'package:venera_next/foundation/appdata.dart';
import 'package:venera_next/foundation/translations.dart';

const _collectiveEntry = ValueKey('collective-thanks-entry');
const _collectiveClose = ValueKey('collective-thanks-close');
const _collectiveScroll = ValueKey('collective-thanks-scroll');

SponsorCatalog _catalog({int collectiveCount = 300}) => SponsorCatalog(
  individual: const [
    Sponsor(
      name: 'Pinned name',
      emphasis: SponsorEmphasis.bold,
      placement: SponsorPlacement.pinned,
    ),
    Sponsor(name: 'Ordinary name'),
    Sponsor(name: 'Bold name', emphasis: SponsorEmphasis.bold),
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

Future<void> _scrollTo(
  WidgetTester tester,
  Finder finder, {
  Finder? scrollable,
}) async {
  await tester.scrollUntilVisible(
    finder,
    200,
    scrollable: scrollable ?? find.byType(Scrollable).first,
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
    expect(catalog.hasRecentContributionOrder, isFalse);
    expect(
      () => catalog.current.add(const Sponsor(name: 'Extra')),
      throwsUnsupportedError,
    );
  });

  test(
    'cached v4 survives failed refresh and late requests cannot replace it',
    () async {
      Object feed(String nickname) => {
        'schemaVersion': 4,
        'sections': {
          'individual': [
            {'name': nickname, 'emphasis': 'normal', 'placement': 'regular'},
          ],
          'collective': [],
        },
      };
      final requests = <String>[];
      final cold = Dio()
        ..interceptors.add(
          InterceptorsWrapper(
            onRequest: (options, handler) {
              requests.add(options.uri.path);
              handler.resolve(
                Response(
                  requestOptions: options,
                  statusCode: options.uri.path.endsWith('sponsors-v4.json')
                      ? 404
                      : 200,
                  data: {
                    'schemaVersion': 3,
                    'sections': {
                      'current': [],
                      'historical': [],
                      'collective': [],
                    },
                  },
                ),
              );
            },
          ),
        );
      addTearDown(cold.close);
      expect(
        (await fetchSponsors(client: cold)).hasRecentContributionOrder,
        isFalse,
      );
      expect(requests.map((path) => path.split('/').last), [
        'sponsors-v4.json',
        'sponsors-v3.json',
      ]);
      final current = Dio()
        ..interceptors.add(
          InterceptorsWrapper(
            onRequest: (options, handler) {
              handler.resolve(
                Response(
                  requestOptions: options,
                  statusCode: 200,
                  data: feed('Confirmed nickname'),
                ),
              );
            },
          ),
        );
      addTearDown(current.close);
      final confirmed = await fetchSponsors(client: current);
      requests.clear();
      final failed = Dio()
        ..interceptors.add(
          InterceptorsWrapper(
            onRequest: (options, handler) {
              requests.add(options.uri.path);
              handler.reject(
                DioException(
                  requestOptions: options,
                  type: DioExceptionType.connectionError,
                ),
              );
            },
          ),
        );
      addTearDown(failed.close);
      await expectLater(
        fetchSponsors(client: failed),
        throwsA(isA<DioException>()),
      );
      expect(requests.single, endsWith('sponsors-v4.json'));
      expect(lastLoadedSponsors, same(confirmed));
      final earlier = Completer<Object>();
      final later = Completer<Object>();
      Dio deferred(Completer<Object> reply) => Dio()
        ..interceptors.add(
          InterceptorsWrapper(
            onRequest: (options, handler) async {
              handler.resolve(
                Response(
                  requestOptions: options,
                  statusCode: 200,
                  data: await reply.future,
                ),
              );
            },
          ),
        );
      final olderClient = deferred(earlier), newerClient = deferred(later);
      addTearDown(olderClient.close);
      addTearDown(newerClient.close);
      final oldRequest = fetchSponsors(client: olderClient);
      final newRequest = fetchSponsors(client: newerClient);
      later.complete(feed('Latest nickname'));
      final latest = await newRequest;
      earlier.complete(feed('Outdated nickname'));
      await oldRequest;
      expect(lastLoadedSponsors, same(latest));
      expect(lastLoadedSponsors!.individual.single.name, 'Latest nickname');
    },
  );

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

  test('version four keeps lifetime pinning and a single individual list', () {
    final catalog = SponsorCatalog.fromJson({
      'schemaVersion': 4,
      'sourceUpdates': {'kofi': '2026-12-04T00:00:00Z'},
      'sections': {
        'individual': [
          {'name': 'Three renewals', 'emphasis': 'bold', 'placement': 'pinned'},
          {
            'name': 'Newer ordinary',
            'emphasis': 'normal',
            'placement': 'regular',
          },
          {
            'name': 'Former subscriber',
            'emphasis': 'bold',
            'placement': 'regular',
          },
        ],
        'collective': [
          {
            'name': 'Collective name',
            'emphasis': 'normal',
            'placement': 'regular',
          },
        ],
      },
    });
    expect(catalog.individual.map((sponsor) => sponsor.name), [
      'Three renewals',
      'Newer ordinary',
      'Former subscriber',
    ]);
    expect(catalog.current, isEmpty);
    expect(catalog.historical, isEmpty);
    expect(catalog.hasRecentContributionOrder, isTrue);
    expect(catalog.individual.first.placement, SponsorPlacement.pinned);
    expect(catalog.sourceUpdates['kofi'], DateTime.utc(2026, 12, 4));
    expect(
      () => catalog.individual.add(const Sponsor(name: 'Extra')),
      throwsUnsupportedError,
    );
  });

  test('version four rejects amounts and pinned collective records', () {
    for (final record in [
      {
        'name': 'Invalid',
        'emphasis': 'normal',
        'placement': 'regular',
        'amount': 200,
      },
      {'name': 'Invalid', 'emphasis': 'bold', 'placement': 'pinned'},
    ]) {
      expect(
        () => SponsorCatalog.fromJson({
          'schemaVersion': 4,
          'sections': {
            'individual': [],
            'collective': [record],
          },
        }),
        throwsFormatException,
      );
    }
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
      lessThan(tester.getTopLeft(find.text('Individual thanks')).dy),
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
    await tester.tap(find.text('Sponsor on Ko-fi'));
    await tester.pump();
    expect(launched.last, 'https://ko-fi.com/cyrilpeng');
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(loads, 2);
    expect(find.text('No acknowledgements yet'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('online acknowledgements follow the selected app language', (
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
    for (final (language, path) in [
      ('zh-CN', 'sponsors/?lang=zh-Hans'),
      ('zh-TW', 'zh-hant/sponsors/'),
      ('en-US', 'en/sponsors/'),
      ('de-DE', 'de/sponsors/'),
      ('ja-JP', 'ja/sponsors/'),
      ('ko-KR', 'ko/sponsors/'),
    ]) {
      appdata.settings['language'] = language;
      await tester.pumpWidget(
        _host(SponsorsPage(loader: () async => _catalog())),
      );
      await tester.pumpAndSettle();
      final action = find.text('View acknowledgements online'.tl);
      await _scrollTo(tester, action);
      await tester.tap(action);
      await tester.pump();
      expect(launched.single, 'https://cyrilpeng.github.io/Venera-Next/$path');
      launched.clear();
    }
  });

  testWidgets('individual names use one list style with no amounts or crowns', (
    tester,
  ) async {
    await tester.pumpWidget(
      _host(SponsorsPage(loader: () async => _catalog())),
    );
    await tester.pumpAndSettle();
    expect(find.text('Current'), findsNothing);
    expect(find.text('Past'), findsNothing);
    expect(find.text('Pinned name'), findsOneWidget);
    expect(find.text('Ordinary name'), findsOneWidget);
    expect(find.text('Supporter 0000'), findsNothing);
    expect(find.byType(TextField), findsNothing);
    expect(find.byKey(_collectiveEntry), findsOneWidget);
    expect(find.byKey(const ValueKey('sponsor-group-divider')), findsOneWidget);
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
    expect(strings, isNot(contains('Nicknames:')));
    expect(strings, isNot(contains('Sorted by the latest contribution')));
    expect(tester.takeException(), isNull);
  });

  testWidgets('legacy backup does not claim recent payment order', (
    tester,
  ) async {
    await tester.pumpWidget(
      _host(
        SponsorsPage(
          loader: () async =>
              const SponsorCatalog(current: [Sponsor(name: 'Backup nickname')]),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.text(
        'A backup list is shown and may not include the latest contributions',
      ),
      findsOneWidget,
    );
    expect(
      find.text('Sorted by the latest contribution in each group'),
      findsNothing,
    );
    expect(find.text('Backup nickname'), findsOneWidget);
  });

  testWidgets(
    'collective names open lazily in a secondary sheet and closing restores the page',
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
      await _scrollTo(tester, find.byKey(_collectiveEntry));
      await tester.tap(find.byKey(_collectiveEntry));
      await tester.pumpAndSettle();
      expect(find.text('Supporter 0000'), findsOneWidget);
      expect(find.text('Supporter 0299'), findsNothing);
      expect(find.byType(Text).evaluate().length, lessThan(80));
      expect(find.byType(TextField), findsNothing);
      final sheetScrollable = find
          .descendant(
            of: find.byKey(_collectiveScroll),
            matching: find.byType(Scrollable),
          )
          .first;
      await tester.scrollUntilVisible(
        find.text('Supporter 0299'),
        500,
        scrollable: sheetScrollable,
        maxScrolls: 40,
      );
      await tester.pumpAndSettle();
      expect(find.text('Supporter 0299').hitTestable(), findsOneWidget);
      expect(find.byKey(_collectiveClose).hitTestable(), findsOneWidget);
      await tester.tap(find.byKey(_collectiveClose));
      await tester.pumpAndSettle();
      expect(find.byKey(_collectiveScroll), findsNothing);
      expect(find.text('Supporter 0000'), findsNothing);
      expect(find.byKey(_collectiveEntry).hitTestable(), findsOneWidget);
      expect(loads, 1);
      expect(tester.takeException(), isNull);
    },
  );

  for (final locale in AppLanguage.values) {
    final language = locale.preference;
    for (final brightness in Brightness.values) {
      for (final size in [const Size(375, 812), const Size(812, 375)]) {
        testWidgets(
          'secondary acknowledgements fit $language $brightness $size at double text size',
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
            await _scrollTo(tester, find.byKey(_collectiveEntry));
            expect(find.byKey(_collectiveEntry).hitTestable(), findsOneWidget);
            await tester.tap(find.byKey(_collectiveEntry));
            await tester.pumpAndSettle();
            final sheetScrollable = find
                .descendant(
                  of: find.byKey(_collectiveScroll),
                  matching: find.byType(Scrollable),
                )
                .first;
            await _scrollTo(
              tester,
              find.text('Supporter 0009'),
              scrollable: sheetScrollable,
            );
            expect(find.text('Supporter 0009').hitTestable(), findsOneWidget);
            expect(find.byType(TextField), findsNothing);
            expect(find.byKey(_collectiveClose).hitTestable(), findsOneWidget);
            await tester.tap(find.byKey(_collectiveClose));
            await tester.pumpAndSettle();
            expect(find.byKey(_collectiveScroll), findsNothing);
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
        individual: [
          Sponsor(
            name: '晴空',
            emphasis: SponsorEmphasis.bold,
            placement: SponsorPlacement.pinned,
          ),
          Sponsor(
            name: '青禾',
            emphasis: SponsorEmphasis.bold,
            placement: SponsorPlacement.pinned,
          ),
          Sponsor(name: '墨川'),
          Sponsor(name: '山海', emphasis: SponsorEmphasis.bold),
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
      for (final brightness in Brightness.values) {
        final capture = GlobalKey();
        final theme = brightness == Brightness.light ? 'light' : 'dark';
        await tester.pumpWidget(
          _host(
            SponsorsPage(loader: () async => sample),
            capture: capture,
            brightness: brightness,
          ),
        );
        await tester.pumpAndSettle();
        await _capture(tester, capture, 'app-main-$theme');
        await _scrollTo(tester, find.byKey(_collectiveEntry));
        await tester.tap(find.byKey(_collectiveEntry));
        await tester.pumpAndSettle();
        await _capture(tester, capture, 'app-collective-$theme');
        expect(find.text('风筝与青鸟'), findsOneWidget);
        expect(find.text('共 8 个昵称'), findsNothing);
        expect(find.byType(TextField), findsNothing);
        expect(tester.takeException(), isNull);
        await tester.tap(find.byKey(_collectiveClose));
        await tester.pumpAndSettle();
      }
    },
  );
}

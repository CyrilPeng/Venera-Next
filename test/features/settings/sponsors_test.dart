import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera_next/features/settings/sponsor_catalog.dart';
import 'package:venera_next/features/settings/sponsors.dart';
import 'package:venera_next/foundation/translations.dart';

void main() {
  test('sectioned sponsor data is parsed without losing status', () {
    var catalog = SponsorCatalog.fromJson({
      'schemaVersion': 2,
      'sections': {
        'featured': [
          {'name': 'Featured', 'tier': 200, 'kind': 'monthly'},
        ],
        'current': [
          {'name': 'Current', 'tier': 80, 'kind': 'monthly'},
        ],
        'love': [
          {'name': 'Love', 'tier': 10, 'kind': 'monthly'},
        ],
        'historical': [
          {'name': 'Past', 'tier': 30, 'kind': 'oneTime'},
        ],
      },
    });

    expect(catalog.featured.single.name, 'Featured');
    expect(catalog.current.single.name, 'Current');
    expect(catalog.love.single.name, 'Love');
    expect(catalog.historical.single.kind, SponsorKind.oneTime);
  });

  test('love sponsors count even when all other sections are empty', () {
    final catalog = SponsorCatalog.fromJson({
      'sections': {
        'love': [
          {'name': 'Love', 'tier': 10},
        ],
      },
    });

    expect(catalog.isEmpty, isFalse);
    expect(SponsorCatalog.fromJson({'sections': {}}).love, isEmpty);
  });

  test('legacy flat sponsor data remains readable', () {
    var catalog = SponsorCatalog.fromJson({
      'sponsors': [
        {'name': 'Featured', 'tier': 200},
        {'name': 'Current', 'tier': 30},
      ],
    });

    expect(catalog.featured.single.name, 'Featured');
    expect(catalog.current.single.name, 'Current');
    expect(catalog.love, isEmpty);
    expect(catalog.historical, isEmpty);
  });

  test('invalid sponsor data is rejected', () {
    expect(
      () => SponsorCatalog.fromJson({
        'sections': {
          'featured': [
            {'name': '', 'tier': 200},
          ],
        },
      }),
      throwsFormatException,
    );
  });

  testWidgets('the donation link works while the sponsor list waits or fails', (
    tester,
  ) async {
    const channel = MethodChannel('plugins.flutter.io/url_launcher');
    final messenger = tester.binding.defaultBinaryMessenger;
    final launchedUrls = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method != 'launch') return null;
      launchedUrls.add(call.arguments['url'] as String);
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    final firstLoad = Completer<SponsorCatalog>();
    var loads = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: SponsorsPage(
          loader: () async {
            if (++loads == 1) return firstLoad.future;
            return const SponsorCatalog(
              featured: [],
              current: [],
              historical: [],
            );
          },
        ),
      ),
    );

    const plansUrl = 'https://ifdian.net/a/cyril/plan';
    final action = find.text('Afdian · ¥30/month recommended');
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(action.hitTestable(), findsOneWidget);
    expect(
      tester.getBottomLeft(action).dy,
      lessThan(tester.getTopLeft(find.text('Sponsor list')).dy),
    );
    await tester.tap(action);
    await tester.pump();
    expect(launchedUrls, [plansUrl]);

    firstLoad.completeError(StateError('Offline'));
    await tester.pumpAndSettle();
    expect(find.text('Failed to load sponsors'), findsOneWidget);
    await tester.tap(action);
    await tester.pump();
    expect(launchedUrls, [plansUrl, plansUrl]);

    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(loads, 2);
    expect(find.text('No sponsors yet'), findsOneWidget);
    expect(action.hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the love section opens a separate lazily built list', (
    tester,
  ) async {
    await AppTranslation.init();
    var catalog = SponsorCatalog.fromJson({
      'schemaVersion': 2,
      'sections': {
        'featured': [
          {'name': 'Featured Studio', 'tier': 200, 'kind': 'monthly'},
        ],
        'current': [
          {'name': 'Current Supporter', 'tier': 80, 'kind': 'monthly'},
        ],
        'love': [
          for (var index = 0; index < 200; index++)
            {'name': 'Love Sponsor $index', 'tier': 10, 'kind': 'monthly'},
        ],
        'historical': [
          {'name': 'Past Supporter', 'tier': 30, 'kind': 'oneTime'},
        ],
      },
    });

    var loads = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: SponsorsPage(
          loader: () async {
            loads++;
            return catalog;
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Featured Sponsors'), findsOneWidget);
    expect(find.text('Current Sponsors'), findsOneWidget);
    expect(find.text('Past Sponsors'), findsOneWidget);
    expect(find.text('Featured Studio'), findsOneWidget);
    expect(find.text('Current Supporter'), findsOneWidget);
    expect(find.text('Past Supporter'), findsOneWidget);
    expect(find.text('Tier ¥200'), findsOneWidget);
    expect(find.text('One-time'), findsOneWidget);

    final entry = find.text('¥10/month Supporters');
    final first = find.text('Love Sponsor 0');
    final last = find.text('Love Sponsor 199');
    expect(first, findsNothing);
    expect(
      tester.getTopLeft(entry).dy,
      greaterThan(tester.getBottomLeft(find.text('Current Supporter')).dy),
    );
    expect(
      tester.getBottomLeft(entry).dy,
      lessThan(tester.getTopLeft(find.text('Past Sponsors')).dy),
    );
    await tester.ensureVisible(entry);
    await tester.pumpAndSettle();
    expect(entry.hitTestable(), findsOneWidget);
    final entryPosition = tester.getTopLeft(entry);
    await tester.tap(entry);
    await tester.pumpAndSettle();
    expect(first.hitTestable(), findsOneWidget);
    expect(last, findsNothing);
    await tester.scrollUntilVisible(last, 550, maxScrolls: 30);
    await tester.pumpAndSettle();
    expect(last.hitTestable(), findsOneWidget);

    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    expect(entry.hitTestable(), findsOneWidget);
    expect(tester.getTopLeft(entry), entryPosition);
    expect(last, findsNothing);
    expect(loads, 1);
  });
}

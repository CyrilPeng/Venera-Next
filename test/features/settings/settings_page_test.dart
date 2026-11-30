import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera_next/features/settings/settings.dart';

void main() {
  testWidgets(
    'settings keeps reading statistics and ends with a sponsor banner',
    (tester) async {
      tester.view.physicalSize = const Size(400, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(const MaterialApp(home: SettingsPage()));

      expect(find.text('Reading statistics'), findsOneWidget);
      expect(find.byIcon(Icons.query_stats), findsOneWidget);
      final sponsor = find.widgetWithText(ListTile, 'Sponsor the project');
      expect(sponsor.hitTestable(), findsOneWidget);
      expect(
        tester.getTopLeft(sponsor).dy,
        greaterThan(tester.getBottomLeft(find.text('Debug')).dy),
      );
      expect(tester.takeException(), isNull);
    },
  );
}

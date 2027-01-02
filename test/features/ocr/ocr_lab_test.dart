import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera_next/features/ocr/ocr_lab.dart';
import 'package:venera_next/features/ocr/ocr_models.dart';
import 'package:venera_next/foundation/file_selection.dart';

class _ReadyModels extends OcrModels {
  _ReadyModels(super.directory);

  @override
  Future<bool> isReady() async => true;
}

const _page = {
  'width': 800,
  'height': 3500,
  'tiles': 3,
  'elapsedMs': 1270,
  'peakPssKb': 153600,
  'lines': [
    {
      'text': '切符、持ってる？',
      'score': 0.946,
      'left': 123,
      'top': 1700,
      'right': 154,
      'bottom': 2031,
    },
  ],
};

class _Lab {
  final reply = Completer<Map<String, Object>>();
  final events = <String>[];
  final releases = <Object?>[];
  Object? recognition;

  Future<void> start(WidgetTester tester, {bool dismissPicker = false}) async {
    const ocr = MethodChannel('venera/ocr');
    const files = MethodChannel('venera/select_file');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(ocr, (call) async {
      events.add(call.method);
      switch (call.method) {
        case 'modelDir':
          return '/models';
        case 'recognize':
          recognition = call.arguments;
          return reply.future;
        case 'cancel':
          return null;
        default:
          throw MissingPluginException();
      }
    });
    messenger.setMockMethodCallHandler(files, (call) async {
      events.add(call.method);
      if (call.method == 'releaseFile') {
        releases.add(call.arguments);
        return null;
      }
      return {'temporary': true, 'path': '/cache/page.png', 'token': 'owned'};
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(ocr, null);
      messenger.setMockMethodCallHandler(files, null);
    });
    await tester.pumpWidget(
      MaterialApp(
        home: OcrLab(
          createModels: _ReadyModels.new,
          pickImage: () async => dismissPicker
              ? null
              : FileSelection.androidDocument(
                  uri: 'content://page',
                  name: 'page.png',
                ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Select a comic page'));
    await tester.pump();
  }
}

void main() {
  testWidgets('dismissing the picker never submits a page', (tester) async {
    final lab = _Lab();
    await lab.start(tester, dismissPicker: true);
    await tester.pumpAndSettle();
    expect(lab.events, ['modelDir']);
    expect(find.text('Select a comic page'), findsOneWidget);
  });

  testWidgets('displays text, page coordinates and measured metrics', (
    tester,
  ) async {
    final lab = _Lab();
    await lab.start(tester);
    expect(lab.recognition, {'path': '/cache/page.png', 'modelDir': '/models'});
    expect(lab.releases, isEmpty);
    lab.reply.complete(_page);
    await tester.pumpAndSettle();
    expect(find.text('切符、持ってる？'), findsOneWidget);
    expect(find.textContaining('95%'), findsOneWidget);
    expect(find.textContaining('(123, 1700) – (154, 2031)'), findsOneWidget);
    expect(find.textContaining('1270 ms'), findsOneWidget);
    expect(find.textContaining('150.0 MiB'), findsOneWidget);
    expect(lab.releases, [
      {'path': '/cache/page.png', 'token': 'owned'},
    ]);
  });

  testWidgets(
    'cancellation drops a late success without deleting an in-use image',
    (tester) async {
      final lab = _Lab();
      await lab.start(tester);
      await tester.tap(find.text('Cancel'));
      await tester.pump();
      expect(lab.events.last, 'cancel');
      expect(lab.releases, isEmpty);
      lab.reply.complete(_page);
      await tester.pumpAndSettle();
      expect(find.text('切符、持ってる？'), findsNothing);
      expect(find.text('Select a comic page'), findsOneWidget);
      expect(lab.releases, hasLength(1));
    },
  );

  testWidgets(
    'leaving cancels recognition and releases the copy after native completion',
    (tester) async {
      final lab = _Lab();
      await lab.start(tester);
      await tester.pumpWidget(const SizedBox());
      expect(lab.events, ['modelDir', 'prepareFile', 'recognize', 'cancel']);
      expect(lab.releases, isEmpty);
      lab.reply.completeError(PlatformException(code: 'cancelled'));
      await tester.pumpAndSettle();
      expect(lab.releases, [
        {'path': '/cache/page.png', 'token': 'owned'},
      ]);
      expect(tester.takeException(), isNull);
    },
  );
}

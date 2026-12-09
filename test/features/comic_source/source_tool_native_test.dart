import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:venera_next/features/comic_source/comic_source_manager.dart';
import 'package:venera_next/features/comic_source/parser.dart';
import 'package:venera_next/features/comic_source/source_tool.dart';
import 'package:venera_next/foundation/app.dart';
import 'package:venera_next/foundation/appdata.dart';
import 'package:venera_next/foundation/js_engine.dart';

import '../../support/quickjs_test_environment.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('calendar rejects invalid, future and duplicate site dates', () {
    final valid = {'date': '2028-02-28', 'status': 'missed'};
    final calendar = SourceToolCalendar.fromJson({
      'today': '2028-02-29',
      'days': [valid],
    });
    expect(calendar.days[28], SourceToolDay.missed);
    expect(calendar.days[29], isNull);
    for (final days in [
      [valid, valid],
      [
        {'date': '2028-02-30', 'status': 'missed'},
      ],
      [
        {'date': '2028-03-01', 'status': 'missed'},
      ],
    ]) {
      expect(
        () =>
            SourceToolCalendar.fromJson({'today': '2028-02-29', 'days': days}),
        throwsFormatException,
      );
    }
  });

  test(
    'QuickJS sample preserves callbacks across settings rebuild and supports both refresh paths',
    () async {
      final temporary = Directory.systemTemp.createTempSync('source-tools-');
      App.dataPath = temporary.path;
      App.version = '1.19.0';
      App.isInitialized = false;
      final oldLanguage = appdata.settings['language'];
      appdata.settings['language'] = 'en-US';
      final engine = JsEngine();
      final manager = ComicSourceManager();
      String? key;
      addTearDown(() async {
        if (key != null) manager.remove(key);
        await manager.closeAndWait();
        await engine.closeAndWait();
        temporary.deleteSync(recursive: true);
        appdata.settings['language'] = oldLanguage;
      });
      JsEngine.cacheJsInit(await File('assets/init.js').readAsBytes());
      await engine.init();
      final script = await File('doc/examples/source_tools.js').readAsString();
      final source = await ComicSourceParser().parse(
        script,
        '${temporary.path}/source_tools.js',
      );
      manager.add(source);
      key = source.key;
      final pageScope = source.createSettingsCallbackScope();
      final toolScope = source.createSettingsCallbackScope();
      try {
        expect(source.getSettingsDynamic(callbacks: pageScope)!['checkIn'], {
          'type': 'tool',
          'title': 'Check-in and account',
          'requiresLogin': false,
        });
        final calendar = source.readTool('checkIn', toolScope)!;
        final speed = source.readTool('speed', toolScope)!;
        pageScope.dispose();

        final before = await calendar.load();
        expect(before.fields.last.value, '3');
        expect(before.calendar!.days[16], isNull);
        expect(before.actions.single.enabled, isTrue);
        final signed = await calendar.act('checkIn');
        expect(signed.message, 'Check-in recorded');
        expect(signed.data, isNull);
        final after = await calendar.load();
        expect(after.fields[1].value, '128');
        expect(after.calendar!.days[16], SourceToolDay.checkedIn);
        expect(after.actions.single.enabled, isFalse);

        expect((await speed.load()).list!.items.first.label, 'Route A');
        final result = await speed.act('measure');
        expect(result.data!.list!.items.first.label, 'Route B');
        expect(result.data!.list!.items.last.value, 'Connection failed');
      } finally {
        pageScope.dispose();
        toolScope.dispose();
      }
      expect(engine.debugOwnedReferenceCount, 0);
    },
    skip: !quickJsTestAvailable(),
  );
}

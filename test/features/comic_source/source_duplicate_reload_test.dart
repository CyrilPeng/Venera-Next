import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:venera_next/features/comic_source/comic_source_api.dart';
import 'package:venera_next/foundation/app.dart';
import 'package:venera_next/foundation/appdata.dart';
import 'package:venera_next/foundation/js_engine.dart';
import 'package:venera_next/foundation/log.dart';

import '../../support/quickjs_test_environment.dart';

String _script(String version, {String key = 'duplicate_source'}) =>
    '''
class DuplicateSource extends ComicSource {
  name = 'Duplicate test'; key = '$key'; version = '$version'; minAppVersion = '1.0.0';
  comic = {loadInfo: async () => ({title: '$version', cover: '', tags: {}})};
}
''';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  group(
    'duplicate script reload in actual QuickJS',
    () {
      late Directory root;
      late JsEngine engine;
      late ComicSourceManager manager;
      late Map previousSettings;
      late String previousVersion;
      late bool previousMuted;
      setUp(() async {
        previousVersion = App.version;
        previousMuted = Log.isMuted;
        previousSettings =
            jsonDecode(jsonEncode(appdata.toJson()['settings'])) as Map;
        root = Directory.systemTemp.createTempSync('duplicate-source-reload-');
        App.dataPath = root.path;
        App.cachePath = root.path;
        App.version = '9.0.0';
        Log.isMuted = true;
        Directory(p.join(root.path, 'comic_source')).createSync();
        JsEngine.cacheJsInit(await File('assets/init.js').readAsBytes());
        engine = JsEngine();
        await engine.init();
        await appdata.init();
        manager = ComicSourceManager();
      });
      tearDown(() async {
        await manager.closeAndWait();
        expect(engine.debugOwnedReferenceCount, 0);
        await engine.closeAndWait();
        await appdata.saveData(false);
        await root.delete(recursive: true);
        previousSettings.forEach(
          (key, value) => appdata.settings[key as String] = value,
        );
        App.version = previousVersion;
        Log.isMuted = previousMuted;
      });
      File write(String name, String contents) =>
          File(p.join(root.path, 'comic_source', name))
            ..writeAsStringSync(contents);

      for (final activeName in ['a-source.js', 'z-source.js']) {
        test(
          'previously active script remains selected with a duplicate; file=$activeName',
          () async {
            final otherName = activeName.startsWith('a')
                ? 'z-source.js'
                : 'a-source.js';
            final active = write(activeName, _script('1.0.0'));
            await manager.reload();
            final previous = manager.find('duplicate_source')!;
            active.writeAsStringSync(_script('2.0.0'));
            final duplicate = write(otherName, _script('3.0.0'));
            final bytes = duplicate.readAsBytesSync();
            write(
              'duplicate_source.data',
              jsonEncode({'testValue': 'retained'}),
            );
            await manager.reload();
            final current = manager.find('duplicate_source')!;
            expect(manager.all(), hasLength(1));
            expect(p.equals(current.filePath, active.absolute.path), isTrue);
            expect(current.version, '2.0.0');
            expect(current.data['testValue'], 'retained');
            expect((await current.loadComicInfo!('book')).data.title, '2.0.0');
            expect(previous.createSettingsCallbackScope, throwsStateError);
            expect(duplicate.readAsBytesSync(), bytes);
            await manager.reload();
            expect(
              p.equals(
                manager.find('duplicate_source')!.filePath,
                active.absolute.path,
              ),
              isTrue,
            );
            expect(manager.find('duplicate_source')!.version, '2.0.0');
          },
        );
      }

      for (final reverseCreation in [false, true]) {
        test(
          'first loading has a stable filename order; reverse creation=$reverseCreation',
          () async {
            final files = [('a-source.js', '1.0.0'), ('z-source.js', '2.0.0')];
            for (final (name, version)
                in reverseCreation ? files.reversed : files) {
              write(name, _script(version));
            }
            await manager.init();
            expect(manager.all(), hasLength(1));
            expect(
              p.basename(manager.find('duplicate_source')!.filePath),
              'a-source.js',
            );
            expect(manager.find('duplicate_source')!.version, '1.0.0');
          },
        );
      }

      for (final badInput in ['script', 'identity', 'data']) {
        test(
          'inactive duplicate cannot mask an active $badInput error',
          () async {
            final active = write('z-source.js', _script('1.0.0'));
            await manager.reload();
            final original = manager.find('duplicate_source')!;
            engine.runCode(
              'void (ComicSource.sources.duplicate_source.marker = 73)',
            );
            write('a-source.js', _script('3.0.0'));
            switch (badInput) {
              case 'script':
                active.writeAsStringSync('not a valid source');
              case 'identity':
                active.writeAsStringSync(
                  _script('2.0.0', key: 'different_source'),
                );
              case 'data':
                write('duplicate_source.data', 'not valid JSON');
            }
            await expectLater(
              manager.reload(),
              throwsA(
                badInput == 'data'
                    ? isA<FormatException>()
                    : isA<ComicSourceParseException>(),
              ),
            );
            expect(manager.all(), [same(original)]);
            expect(
              engine.runCode('ComicSource.sources.duplicate_source.marker'),
              73,
            );
            expect((await original.loadComicInfo!('book')).data.title, '1.0.0');
            original.createSettingsCallbackScope().dispose();
          },
        );
      }

      test(
        'explicitly importing another source with the same key still rejects it',
        () async {
          write('source.js', _script('1.0.0'));
          await manager.reload();
          final original = manager.find('duplicate_source')!;
          await expectLater(
            ComicSourceParser().parse(
              _script('2.0.0'),
              p.join(root.path, 'another.js'),
            ),
            throwsA(isA<SourceAlreadyInstalledException>()),
          );
          expect(manager.find('duplicate_source'), same(original));
          expect((await original.loadComicInfo!('book')).data.title, '1.0.0');
        },
      );
    },
    skip: quickJsTestAvailable() ? false : 'QuickJS native library unavailable',
  );
}

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:venera_next/features/local_comics/local_repository.dart';
import 'package:venera_next/features/local_comics/local_comic_model.dart';
import 'package:venera_next/foundation/comic_type.dart';
import 'package:venera_next/features/reader/subtitles/binding.dart';
import 'package:venera_next/features/reader/subtitles/document.dart';
import 'package:venera_next/features/reader/subtitles/store.dart';

Uint8List _bytes(String text) => Uint8List.fromList(utf8.encode(text));
final _acbf = File(
  'spec/comic-subtitles/fixtures/three-pages.acbf',
).readAsBytesSync();
final _pages =
    jsonDecode(
          File(
            'spec/comic-subtitles/fixtures/dialogues.json',
          ).readAsStringSync(),
        )['pages']
        as List;

Uint8List _manifest() => _bytes(
  jsonEncode({
    'profile': 'venera-subtitles-experiment-1',
    'acbfSha256': sha256.convert(_acbf).toString(),
    'pages': [
      for (final page in _pages)
        {
          for (final key in ['id', 'size', 'sha256', 'sourceLanguage'])
            key: page[key],
          'layers': {
            for (final language
                in (page['dialogues'] as List)
                    .expand((item) => (item['texts'] as Map).keys)
                    .toSet())
              language: [
                for (final item in page['dialogues'])
                  if ((item['texts'] as Map).containsKey(language)) item['id'],
              ],
          },
        },
    ],
  }),
);

void main() {
  test(
    'the candidate reader rejects every published conformance counterexample',
    () {
      final fixtures = Directory('spec/comic-subtitles/fixtures');
      final acbf = File('${fixtures.path}/editorial.acbf').readAsBytesSync();
      final manifest = File(
        '${fixtures.path}/editorial.pages.json',
      ).readAsStringSync();
      final cases =
          jsonDecode(
                File('${fixtures.path}/invalid-cases.json').readAsStringSync(),
              )
              as List;
      expect(
        SubtitleDocument.parse(acbf, manifest: _bytes(manifest)).pages,
        hasLength(1),
      );
      for (final vector in cases) {
        final altered = jsonDecode(manifest);
        dynamic node = altered;
        final fields = vector['path'] as List;
        for (final key in fields.take(fields.length - 1)) {
          node = node[key];
        }
        node[fields.last] = vector['value'];
        expect(
          () => SubtitleDocument.parse(
            acbf,
            manifest: _bytes(jsonEncode(altered)),
          ),
          throwsFormatException,
          reason: fields.toString(),
        );
      }
    },
  );

  test(
    'manually bound relative pages survive a rename, but equal digests still require review',
    () {
      final doc = SubtitleDocument.parse(
        _bytes(
          '<ACBF xmlns="$subtitleNamespace"><body><page><image href="1.png"/></page><page><image href="2.png"/></page></body></ACBF>',
        ),
      );
      final choices = {
        'page-1': (path: 'old1', digest: 'alpha'),
        'page-2': (path: 'old2', digest: 'beta'),
      };
      final files = [
        (path: 'renamed2', digest: 'beta', number: 1),
        (path: 'renamed1', digest: 'alpha', number: 2),
      ];
      expect(
        bindSubtitlePages(
          doc,
          files,
          choices,
        ).map((binding) => binding.selected?.number),
        [2, 1],
      );
      final duplicate = {...choices, 'page-2': (path: 'old2', digest: 'alpha')};
      expect(
        bindSubtitlePages(
          doc,
          files,
          duplicate,
        ).every((binding) => binding.selected == null),
        isTrue,
      );
    },
  );

  test(
    'reopening a verified chapter only hashes changed or newly named files',
    () async {
      final folder = await Directory.systemTemp.createTemp('subtitle-scan-');
      addTearDown(() => folder.delete(recursive: true));
      final first = await File('${folder.path}/1.png').writeAsString('first');
      final second = await File('${folder.path}/2.png').writeAsString('other');
      final images = ['file://${first.path}', 'file://${second.path}'];
      final initial = await scanSubtitleImages(images);
      final reads = <String>[];
      Future<String> count(File file, int length) async {
        reads.add(file.path);
        return (await sha256.bind(file.openRead()).first).toString();
      }

      final reopened = await scanSubtitleImages(
        images.reversed.toList(),
        previous: initial.fingerprints,
        hashImage: count,
      );
      expect(reads, isEmpty);
      expect(reopened.files.first.digest, initial.files.last.digest);
      await second.writeAsString('newer');
      await second.setLastModified(DateTime(2020));
      final changed = await scanSubtitleImages(
        images,
        previous: reopened.fingerprints,
        hashImage: count,
      );
      expect(reads, [second.path]);
      expect(changed.files.last.digest, isNot(initial.files.last.digest));
      final renamed = await first.rename('${folder.path}/3.png');
      final moved = await scanSubtitleImages(
        ['file://${renamed.path}'],
        previous: changed.fingerprints,
        hashImage: count,
      );
      expect(moved.fingerprints.keys, [renamed.path]);
      expect(reads.last, renamed.path);
    },
  );
  test(
    'ACBF regions retain order and page manifest restores bilingual identity',
    () {
      final document = SubtitleDocument.parse(_acbf, manifest: _manifest());
      expect(document.pages.map((page) => page.id), ['ridge', 'gate', 'dawn']);
      final first = document.pages.first;
      expect(first.areas.map((area) => area.text), ['山の下', '山脚下']);
      expect(first.areas.map((area) => area.dialogue).toSet(), {'ridge-foot'});
      expect(first.areas.first.bounds, (
        left: 52,
        top: 32,
        right: 139,
        bottom: 119,
      ));
      expect(document.pages.last.areas.last.dialogue, 'dawn-sunrise');
      expect(
        SubtitleDocument.parse(_acbf).pages[1].digest,
        _pages[1]['sha256'],
      );
      expect(
        () => SubtitleDocument.parse(
          _bytes('${utf8.decode(_acbf)}\n'),
          manifest: _manifest(),
        ),
        throwsFormatException,
      );
    },
  );

  test(
    'byte, page, region, text and pixel limits include their boundaries',
    () {
      expect(
        SubtitleDocument.parse(
          _acbf,
          limits: SubtitleLimits(
            bytes: _acbf.length,
            pages: 3,
            areas: 6,
            pixels: 192 * 768,
            textLength: 3,
          ),
        ).pages,
        hasLength(3),
      );
      for (final limit in [
        SubtitleLimits(bytes: _acbf.length - 1),
        const SubtitleLimits(pages: 2),
        const SubtitleLimits(areas: 5),
        const SubtitleLimits(pixels: 192 * 768 - 1),
        const SubtitleLimits(textLength: 2),
      ]) {
        expect(
          () => SubtitleDocument.parse(_acbf, limits: limit),
          throwsFormatException,
        );
      }
    },
  );

  test(
    'relative image requires review and a confirmed digest survives rename',
    () async {
      final document = SubtitleDocument.parse(
        _bytes(
          '<ACBF xmlns="$subtitleNamespace"><body><page><image href="a.png"/></page></body></ACBF>',
        ),
      );
      final dir = await Directory.systemTemp.createTemp('subtitle-pages-');
      addTearDown(() => dir.delete(recursive: true));
      final original = await File(
        '${dir.path}/a.png',
      ).writeAsString('original');
      final files = await fingerprintSubtitleImages([
        'file://${original.path}',
      ]);
      final first = bindSubtitlePages(document, files, {}).single;
      expect(first.selected, isNull);
      final saved = {
        first.page.id: (path: original.path, digest: files.single.digest),
      };
      final renamed = await original.rename('${dir.path}/b.png');
      final duplicate = await renamed.copy(original.path);
      final repeated = await fingerprintSubtitleImages([
        'file://${renamed.path}',
        'file://${duplicate.path}',
      ]);
      expect(
        bindSubtitlePages(document, repeated, saved).single.selected?.number,
        2,
      );
      await duplicate.delete();
      final reordered = await fingerprintSubtitleImages([
        'file://${renamed.path}',
      ]);
      expect(
        bindSubtitlePages(document, reordered, saved).single.selected?.path,
        renamed.path,
      );
      await renamed.writeAsString('replaced');
      expect(
        bindSubtitlePages(
          document,
          await fingerprintSubtitleImages(['file://${renamed.path}']),
          saved,
        ).single.candidates,
        isEmpty,
      );
    },
  );

  test(
    'identical files and overlapping source pages never silently bind twice',
    () {
      final page = SubtitleDocument.parse(_acbf).pages[1];
      final files = [
        (path: 'one', digest: page.digest!, number: 3),
        (path: 'two', digest: page.digest!, number: 1),
      ];
      final ambiguous = bindSubtitlePages(
        SubtitleDocument([page]),
        files,
        {},
      ).single;
      expect(ambiguous.selected, isNull);
      expect(ambiguous.candidates, hasLength(2));
      expect(
        bindSubtitlePages(SubtitleDocument([page, page]), [
          files.first,
        ], {}).every((item) => item.selected == null),
        isTrue,
      );
    },
  );

  test(
    'interrupted replacement, stale writer, restart and chapter detach',
    () async {
      final dir = await Directory.systemTemp.createTemp('subtitle-store-');
      addTearDown(() => dir.delete(recursive: true));
      final path = '${dir.path}/state.db', store = SubtitleStore(path);
      final db = sqlite3.open(path);
      LocalRepository(db).initialize();
      db.execute(
        "INSERT INTO subtitle_owners(book, owner) VALUES ('1', 'comic')",
      );
      final revision = SubtitleRevision(_acbf, _manifest(), {}, null);
      store.replace('comic', 'one', null, revision);
      store.replace('comic', 'two', null, revision);
      final old = store.read('comic', 'one')!;
      db.execute(
        "CREATE TRIGGER interrupt BEFORE INSERT ON subtitle_chapters BEGIN SELECT RAISE(ABORT, 'interrupted'); END",
      );
      db.dispose();
      expect(
        () => store.replace('comic', 'one', old.token, revision),
        throwsA(isA<SqliteException>()),
      );
      expect(
        SubtitleStore(path).read('comic', 'one')!.parse().pages.first.id,
        'ridge',
      );
      expect(() => store.replace('comic', 'one', null, null), throwsStateError);
      store.replace('comic', 'one', old.token, null);
      expect(store.chapters('comic'), ['two']);
      expect(store.read('comic', 'one'), isNull);
    },
  );

  test(
    'deleting a registration clears its mounts before its number can be reused',
    () async {
      final folder = await Directory.systemTemp.createTemp('subtitle-owners-');
      addTearDown(() => folder.delete(recursive: true));
      final path = '${folder.path}/local.db';
      final db = sqlite3.open(path);
      addTearDown(db.dispose);
      final library = LocalRepository(db)..initialize();
      final store = SubtitleStore(path);
      LocalComic register(String name) {
        final book = LocalComic(
          id: library.findValidId(ComicType.local),
          title: name,
          subtitle: '',
          tags: [],
          directory: name,
          chapters: null,
          cover: '',
          comicType: ComicType.local,
          downloadedChapters: [],
          createdAt: DateTime(2026),
        );
        library.add(book);
        return book;
      }

      final old = register('Mountain');
      final owner = library.subtitleOwner(old.id)!.key;
      final revision = SubtitleRevision(_acbf, null, {}, null);
      store.replace(owner, '0', null, revision);
      library.add(old);
      expect(library.subtitleOwner(old.id)!.key, owner);
      db.execute(
        "CREATE TRIGGER stop_delete BEFORE DELETE ON comics BEGIN SELECT RAISE(ABORT, 'interrupted'); END",
      );
      expect(
        () => library.remove(old.id, ComicType.local),
        throwsA(isA<SqliteException>()),
      );
      expect(store.read(owner, '0'), isNotNull);
      db.execute('DROP TRIGGER stop_delete');
      library.remove(old.id, ComicType.local);
      final next = register('Valley');
      expect(next.id, old.id);
      expect(library.subtitleOwner(next.id)!.key, isNot(owner));
      expect(store.read(owner, '0'), isNull);
      expect(store.chapters(library.subtitleOwner(next.id)!.key), isEmpty);
      expect(() => store.replace(owner, '0', null, revision), throwsStateError);
    },
  );
}

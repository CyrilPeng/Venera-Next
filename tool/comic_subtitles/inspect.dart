import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:venera_next/features/comic_storage/file_system_layout.dart';
import 'package:venera_next/features/reader/subtitles/archive.dart';
import 'package:venera_next/features/reader/subtitles/binding.dart';
import 'package:venera_next/features/reader/subtitles/document.dart';

Future<void> main(List<String> arguments) async {
  if (arguments.firstOrNull == '--chapter' &&
      (arguments.length == 2 || arguments.length == 3)) {
    await _inspectChapter(
      Directory(arguments[1]),
      arguments.length == 3 ? Directory(arguments[2]) : null,
    );
    return;
  }
  if (arguments.length < 2) {
    stderr.writeln(
      'Usage: inspect.dart book.acbf book.pages.json [new-directory image-name ...]',
    );
    exitCode = 64;
    return;
  }
  final acbf = File(arguments[0]).readAsBytesSync();
  final manifest = File(arguments[1]).readAsBytesSync();
  final document = SubtitleDocument.parse(acbf, manifest: manifest);
  if (arguments.length > 2) {
    final directory = Directory(arguments[2]);
    if (directory.existsSync()) throw StateError('Choose a new directory');
    final files = rewriteSubtitleReferences(
      acbf,
      manifest,
      arguments.sublist(3),
    );
    directory.createSync();
    File('${directory.path}/book.acbf').writeAsBytesSync(files.acbf);
    File('${directory.path}/book.pages.json').writeAsBytesSync(files.manifest);
  }
  stdout.writeln(
    jsonEncode([
      for (final page in document.pages)
        {
          'page': page.id,
          'dialogues': [
            for (final area in page.areas)
              {
                'id': area.dialogue,
                'language': area.language,
                'text': area.text,
              },
          ],
        },
    ]),
  );
}

Future<void> _inspectChapter(Directory directory, Directory? output) async {
  final layout = ComicFileSystemLayout.inspect(directory);
  final cover = layout.cover!;
  final revision = (await readArchivedSubtitles(directory))!;
  final document = revision.parse();
  final chapter = await fingerprintSubtitleImages([
    for (final file in layout.rootPages) 'file://${file.path}',
  ]);
  final bindings = bindSubtitlePages(document, chapter, {});
  if (output != null) {
    await writeSubtitleArchive(
      await output.create(),
      revision,
      bindings,
      chapter,
      libraryCoverPath: cover.path,
    );
  }
  stdout.writeln(
    jsonEncode({
      'pages': [for (final page in chapter) page.digest],
      'cover': document.covers.single,
      'coverSha256': (await sha256.bind(cover.openRead()).first).toString(),
      'bindings': [
        for (final binding in bindings)
          {
            'page': binding.page.id,
            'number': binding.selected?.number,
            'sha256': binding.selected?.digest,
          },
      ],
    }),
  );
}

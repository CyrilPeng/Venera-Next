import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as path;

import 'binding.dart';
import 'document.dart';
import 'store.dart';

Future<SubtitleRevision?> readArchivedSubtitles(Directory directory) async {
  final acbf = File(path.join(directory.path, 'book.acbf'));
  final manifest = File(path.join(directory.path, 'book.pages.json'));
  if (!await acbf.exists()) return null;
  final hasManifest = await manifest.exists();
  if (await acbf.length() + (hasManifest ? await manifest.length() : 0) >
      const SubtitleLimits().bytes) {
    throw const FormatException('Subtitle files exceed the size limit');
  }
  return SubtitleRevision(
    await acbf.readAsBytes(),
    hasManifest ? await manifest.readAsBytes() : null,
    {},
    null,
  );
}

Future<File> writeSubtitleArchive(
  Directory workspace,
  SubtitleRevision revision,
  List<SubtitleBinding> bindings,
  List<SubtitleFile> chapter, {
  String? libraryCoverPath,
}) async {
  if (revision.manifest == null ||
      bindings.any((binding) => binding.selected == null)) {
    throw const FormatException(
      'Export requires a manifest and all original pages',
    );
  }
  final names = <String, String>{};
  final resources = <String, String>{};
  final target = File(path.join(workspace.path, 'chapter.cbz'));
  final encoder = ZipFileEncoder()..create(target.path);
  try {
    for (final (index, page) in chapter.indexed) {
      final original = File(page.path);
      final ext = path.extension(original.path).toLowerCase();
      if (!RegExp(r'^\.[a-z0-9]{1,8}$').hasMatch(ext)) {
        throw const FormatException('Invalid page extension');
      }
      final name = '${(index + 1).toString().padLeft(4, '0')}$ext';
      final staged = File(path.join(workspace.path, name));
      final input = await original.open();
      try {
        final output = await staged.open(mode: FileMode.write);
        try {
          while (true) {
            final chunk = await input.read(256 << 10);
            if (chunk.isEmpty) break;
            await output.writeFrom(chunk);
          }
        } finally {
          await output.close();
        }
      } finally {
        await input.close();
      }
      if ((await sha256.bind(staged.openRead()).first).toString() !=
          page.digest) {
        throw const FormatException('Original page bytes changed');
      }
      await encoder.addFile(staged, name, ZipFileEncoder.store);
      await staged.delete();
      names[page.path] = name;
      resources[path.basename(page.path)] = name;
    }
    final document = revision.parse();
    final pageNames = {for (final page in document.pages) page.image};
    for (final cover in document.covers.toSet()) {
      if (cover.startsWith('#') ||
          resources.containsKey(cover) ||
          pageNames.contains(cover)) {
        continue;
      }
      if (libraryCoverPath == null ||
          path.basename(libraryCoverPath) != cover) {
        throw FormatException('Missing original cover: $cover');
      }
      final file = File(libraryCoverPath);
      if (!await file.exists()) {
        throw FormatException('Missing original cover: $cover');
      }
      final name = 'cover${path.extension(cover).toLowerCase()}';
      await encoder.addFile(file, name, ZipFileEncoder.store);
      resources[cover] = name;
    }
    final files = rewriteSubtitleReferences(revision.acbf, revision.manifest!, [
      for (final binding in bindings) names[binding.selected!.path]!,
    ], resources: resources);
    encoder.addArchiveFile(ArchiveFile.bytes('book.acbf', files.acbf));
    encoder.addArchiveFile(
      ArchiveFile.bytes('book.pages.json', files.manifest),
    );
  } finally {
    await encoder.close();
  }
  return target;
}

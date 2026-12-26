import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as path;

import 'document.dart';

typedef SubtitleFile = ({String path, String digest, int number});
typedef SubtitleChoice = ({String path, String digest});
typedef SubtitleFingerprint = ({
  String digest,
  int size,
  int modified,
  int changed,
});
typedef SubtitleScan = ({
  List<SubtitleFile> files,
  Map<String, SubtitleFingerprint> fingerprints,
});

Future<List<SubtitleFile>> fingerprintSubtitleImages(
  List<String> images,
) async => (await scanSubtitleImages(images)).files;

Future<SubtitleScan> scanSubtitleImages(
  List<String> images, {
  Map<String, SubtitleFingerprint> previous = const {},
  Future<String> Function(File, int) hashImage = _hashImage,
}) async {
  final files = <SubtitleFile>[];
  final fingerprints = <String, SubtitleFingerprint>{};
  for (final (index, image) in images.indexed) {
    if (!image.startsWith('file://')) continue;
    final name = image.substring(7);
    final file = File(name);
    final stat = await file.stat();
    if (stat.type != FileSystemEntityType.file) continue;
    final modified = stat.modified.microsecondsSinceEpoch,
        changed = stat.changed.microsecondsSinceEpoch;
    final cacheable =
        !name.startsWith('android://') &&
        stat.size > 0 &&
        modified > 0 &&
        changed > 0;
    final saved = previous[name];
    final String digest;
    if (cacheable &&
        saved != null &&
        saved.size == stat.size &&
        saved.modified == modified &&
        saved.changed == changed) {
      digest = saved.digest;
    } else {
      digest = await hashImage(file, stat.size);
      if (cacheable) {
        final after = await file.stat();
        if (after.size != stat.size ||
            after.modified != stat.modified ||
            after.changed != stat.changed) {
          throw FileSystemException(
            'Original image changed during verification',
            name,
          );
        }
      }
    }
    files.add((path: name, digest: digest, number: index + 1));
    if (cacheable) {
      fingerprints[name] = (
        digest: digest,
        size: stat.size,
        modified: modified,
        changed: changed,
      );
    }
  }
  return (files: files, fingerprints: fingerprints);
}

Future<String> _hashImage(File file, int length) async {
  final handle = await file.open();
  try {
    var read = 0;
    Stream<List<int>> chunks() async* {
      while (true) {
        final bytes = await handle.read(256 << 10);
        if (bytes.isEmpty) break;
        read += bytes.length;
        yield bytes;
      }
    }

    final digest = await sha256.bind(chunks()).first;
    if (read == 0 || (length > 0 && read != length)) {
      throw FileSystemException('Incomplete page read', file.path);
    }
    return digest.toString();
  } finally {
    await handle.close();
  }
}

class SubtitleBinding {
  const SubtitleBinding(this.page, this.candidates, this.selected);
  final SubtitlePage page;
  final List<SubtitleFile> candidates;
  final SubtitleFile? selected;
}

List<SubtitleBinding> bindSubtitlePages(
  SubtitleDocument document,
  List<SubtitleFile> files,
  Map<String, SubtitleChoice> choices,
) {
  final byDigest = <String, List<SubtitleFile>>{};
  for (final file in files) {
    (byDigest[file.digest] ??= []).add(file);
  }
  final multiplicity = <String, int>{};
  for (final page in document.pages) {
    final digest = page.digest ?? choices[page.id]?.digest;
    if (digest != null) {
      multiplicity.update(digest, (count) => count + 1, ifAbsent: () => 1);
    }
  }
  final bindings = <SubtitleBinding>[];
  final used = <String, int>{};
  for (final page in document.pages) {
    final saved = choices[page.id];
    final digest = page.digest ?? saved?.digest;
    final candidates = digest == null
        ? files
        : byDigest[digest] ?? const <SubtitleFile>[];
    final selected =
        candidates
            .where(
              (file) =>
                  file.path == saved?.path && file.digest == saved?.digest,
            )
            .firstOrNull ??
        (digest != null && candidates.length == 1 && multiplicity[digest] == 1
            ? candidates.single
            : null);
    if (selected != null) {
      used.update(selected.path, (count) => count + 1, ifAbsent: () => 1);
    }
    bindings.add(SubtitleBinding(page, candidates, selected));
  }
  return [
    for (final binding in bindings)
      if (binding.selected != null && used[binding.selected!.path]! > 1)
        SubtitleBinding(binding.page, binding.candidates, null)
      else
        binding,
  ];
}

String subtitleFileLabel(SubtitleFile file) =>
    '${file.number} · ${path.basename(file.path)}';

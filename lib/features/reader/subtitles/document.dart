import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:xml/xml.dart';
import 'package:xml/xml_events.dart';

const subtitleNamespace = 'http://www.acbf.info/xml/acbf/1.1';
const subtitleProfile = 'comic-subtitles/0.1';

class SubtitleLimits {
  const SubtitleLimits({
    this.bytes = 16 << 20,
    this.pages = 2048,
    this.areas = 50000,
    this.pixels = 64000000,
    this.textLength = 65536,
  });
  final int bytes, pages, areas, pixels, textLength;
}

void _require(bool condition, String message) {
  if (!condition) throw FormatException(message);
}

typedef SubtitleBounds = ({int left, int top, int right, int bottom});

class SubtitleArea {
  const SubtitleArea(this.dialogue, this.language, this.text, this.bounds);
  final String dialogue, language, text;
  final SubtitleBounds bounds;
}

class SubtitlePage {
  const SubtitlePage(
    this.id,
    this.image,
    this.digest,
    this.sourceLanguage,
    this.areas,
    this.width,
    this.height,
  );
  final String id, image;
  final String? digest, sourceLanguage;
  final int? width, height;
  final List<SubtitleArea> areas;
}

typedef _ImageIdentity = ({String digest, int width, int height});

class SubtitleDocument {
  const SubtitleDocument(this.pages, [this.covers = const []]);
  final List<SubtitlePage> pages;
  final List<String> covers;

  static SubtitleDocument parse(
    Uint8List bytes, {
    Uint8List? manifest,
    SubtitleLimits limits = const SubtitleLimits(),
  }) {
    _require(
      bytes.length + (manifest?.length ?? 0) <= limits.bytes,
      'Subtitle files exceed the size limit',
    );
    final source = utf8.decode(bytes);
    _require(!source.contains('<!DOCTYPE'), 'Unsupported XML declaration');
    var depth = 0;
    var elements = 0;
    for (final event in parseEvents(
      source,
      validateDocument: true,
      validateNesting: true,
    )) {
      if (event is XmlStartElementEvent) {
        _require(
          ++elements <= 300000 && depth < 48,
          'XML structure exceeds the limit',
        );
        if (!event.isSelfClosing) depth++;
      } else if (event is XmlEndElementEvent) {
        depth--;
      } else if (event is XmlDoctypeEvent || event is XmlProcessingEvent) {
        throw const FormatException('Unsupported XML declaration');
      }
    }
    final root = XmlDocument.parse(source).rootElement;
    _require(
      root.name.local == 'ACBF' && root.namespaceUri == subtitleNamespace,
      'Expected ACBF 1.1',
    );
    final embedded = <String, _ImageIdentity>{};
    for (final data in _children(root, 'data')) {
      for (final binary in _children(data, 'binary')) {
        final id = _identifier(binary.getAttribute('id'));
        _require(!embedded.containsKey(id), 'Duplicate resource ID');
        final content = base64.decode(
          binary.innerText.replaceAll(RegExp(r'\s'), ''),
        );
        _require(
          content.length >= 24 &&
              content[0] == 137 &&
              ascii.decode(content.sublist(1, 4), allowInvalid: true) ==
                  'PNG' &&
              ByteData.sublistView(content).getUint32(4) == 0x0d0a1a0a &&
              ByteData.sublistView(content).getUint32(8) == 13 &&
              ascii.decode(content.sublist(12, 16), allowInvalid: true) ==
                  'IHDR',
          'Embedded subtitle resources must be PNG images',
        );
        final header = ByteData.sublistView(content);
        final width = header.getUint32(16), height = header.getUint32(20);
        _checkSize(width, height, limits);
        embedded[id] = (
          digest: sha256.convert(content).toString(),
          width: width,
          height: height,
        );
      }
    }
    final bodies = _children(root, 'body');
    _require(bodies.length == 1, 'Expected one ACBF body');
    final nodes = _children(bodies.single, 'page').toList();
    _require(
      nodes.isNotEmpty && nodes.length <= limits.pages,
      'Invalid subtitle page count',
    );
    final metadata = manifest == null
        ? null
        : _manifest(manifest, bytes, nodes.length);
    final bindings = (metadata?['pages'] as List?)
        ?.cast<Map<String, dynamic>>();
    final pages = <SubtitlePage>[];
    final pageIds = <String>{}, dialogueIds = <String>{};
    var count = 0;
    for (final (index, node) in nodes.indexed) {
      final images = _children(node, 'image');
      _require(images.length == 1, 'Expected one page image');
      final href = _identifier(images.single.getAttribute('href'));
      final isEmbedded = href.startsWith('#');
      _require(
        isEmbedded || _relative(href),
        'Expected a local relative image name',
      );
      final image = isEmbedded ? embedded[href.substring(1)] : null;
      _require(!isEmbedded || image != null, 'Missing embedded image');
      final binding = bindings?[index];
      final id = binding == null
          ? 'page-${index + 1}'
          : _identifier(binding['id']);
      _require(pageIds.add(id), 'Duplicate subtitle page ID');
      final digest = binding == null
          ? image?.digest
          : _identifier(binding['sha256']);
      if (digest != null) {
        _require(
          RegExp(r'^[a-f0-9]{64}$').hasMatch(digest) &&
              (image == null || image.digest == digest),
          'Page digest mismatch',
        );
      }
      int? width = image?.width, height = image?.height;
      if (binding != null) {
        final size = binding['size'];
        _require(
          size is List && size.length == 2 && size.every((part) => part is int),
          'Invalid page size',
        );
        width = (size as List)[0] as int;
        height = size[1] as int;
        _checkSize(width, height, limits);
        _require(
          image == null || (width == image.width && height == image.height),
          'Page size mismatch',
        );
      }
      final ids = binding?['layers'];
      _require(binding == null || ids is Map, 'Missing language bindings');
      final languages = <String>{}, localIds = <String>{};
      final areas = <SubtitleArea>[];
      final geometry = <String, List<int>>{};
      for (final layer in _children(node, 'text-layer')) {
        final language = _identifier(layer.getAttribute('lang'));
        _require(languages.add(language), 'Duplicate language layer');
        final regions = _children(layer, 'text-area').toList();
        count += regions.length;
        _require(count <= limits.areas, 'Too many subtitle regions');
        final keys = (ids as Map?)?[language];
        _require(
          binding == null || (keys is List && keys.length == regions.length),
          'Language regions do not match the manifest',
        );
        for (final (position, region) in regions.indexed) {
          final points = region.getAttribute('points');
          final bounds = _bounds(points, width, height);
          final text = _children(
            region,
            'p',
          ).map((para) => para.innerText).join('\n');
          _require(
            text.length <= limits.textLength,
            'Subtitle text exceeds the limit',
          );
          final key = keys == null
              ? '$id-$language-${position + 1}'
              : _identifier(keys[position]);
          localIds.add(key);
          if (keys == null) {
            (geometry[points!.trim().split(RegExp(r'\s+')).join(' ')] ??= [])
                .add(areas.length);
          }
          areas.add(SubtitleArea(key, language, text, bounds));
        }
      }
      for (final group in geometry.values) {
        if (group.length < 2 ||
            group.map((index) => areas[index].language).toSet().length !=
                group.length) {
          continue;
        }
        final key = areas[group.first].dialogue;
        for (final index in group.skip(1)) {
          final area = areas[index];
          areas[index] = SubtitleArea(
            key,
            area.language,
            area.text,
            area.bounds,
          );
        }
      }
      _require(
        ids == null || (ids as Map).length == languages.length,
        'Unexpected language bindings',
      );
      _require(
        localIds.every(dialogueIds.add),
        'Dialogue ID occurs on different pages',
      );
      final original = binding == null
          ? languages.firstOrNull
          : _identifier(binding['sourceLanguage']);
      _require(
        languages.isEmpty || languages.contains(original),
        'Missing source language',
      );
      if (metadata?['profile'] == subtitleProfile) {
        _validateEditorial(binding!, areas, original!);
      }
      pages.add(
        SubtitlePage(
          id,
          href,
          digest,
          original,
          List.unmodifiable(areas),
          width,
          height,
        ),
      );
    }
    final covers = <String>[];
    for (final cover in root.findAllElements(
      'coverpage',
      namespace: subtitleNamespace,
    )) {
      for (final image in _children(cover, 'image')) {
        final href = _identifier(image.getAttribute('href'));
        _require(
          _relative(href) ||
              (href.startsWith('#') && embedded.containsKey(href.substring(1))),
          'Invalid cover image reference',
        );
        covers.add(href);
      }
    }
    return SubtitleDocument(
      List.unmodifiable(pages),
      List.unmodifiable(covers),
    );
  }
}

Iterable<XmlElement> _children(XmlElement element, String name) =>
    element.findElements(name, namespace: subtitleNamespace);

String _identifier(Object? value) {
  _require(
    value is String && value.trim().isNotEmpty && value.length <= 512,
    'Invalid subtitle identifier',
  );
  return value as String;
}

bool _relative(String href) =>
    !href.contains(RegExp(r'[:\\%?#\x00-\x1f]')) &&
    href
        .split('/')
        .every((part) => part.isNotEmpty && part != '.' && part != '..');

void _checkSize(int width, int height, SubtitleLimits limits) => _require(
  width > 0 && height > 0 && width <= limits.pixels ~/ height,
  'Page exceeds the pixel limit',
);

Map<String, dynamic> _manifest(Uint8List manifest, Uint8List bytes, int count) {
  final value = jsonDecode(utf8.decode(manifest));
  _require(
    value is Map<String, dynamic> &&
        value['acbfSha256'] == sha256.convert(bytes).toString(),
    'Manifest does not match this ACBF revision',
  );
  _require(
    value['profile'] == 'venera-subtitles-experiment-1' ||
        value['profile'] == subtitleProfile,
    'Unsupported subtitle profile',
  );
  final capabilities = value['requires'] ?? [];
  _require(
    capabilities is List && capabilities.every((item) => item == 'editorial-1'),
    'Unsupported required subtitle capability',
  );
  if (value['profile'] == subtitleProfile) {
    _identifier(value['workId']);
    _require(capabilities.length == 1, 'Expected one editorial capability');
  }
  final pages = value['pages'];
  _require(
    pages is List &&
        pages.length == count &&
        pages.every((page) => page is Map<String, dynamic>),
    'Manifest page list does not match',
  );
  return value as Map<String, dynamic>;
}

void _validateEditorial(
  Map<String, dynamic> binding,
  List<SubtitleArea> areas,
  String language,
) {
  final editor = binding['editorial'];
  _require(
    editor is Map &&
        editor['dialogues'] is List &&
        editor['observations'] is List &&
        editor['lineage'] is List,
    'Invalid editorial data',
  );
  final dialogues = editor['dialogues'] as List;
  final source = areas.where((area) => area.language == language).toList();
  _require(
    dialogues.length == source.length,
    'Editorial dialogue count differs',
  );
  final fragments = <(String, String), StringBuffer>{};
  for (final area in areas.where((area) => area.language != language)) {
    (fragments[(area.dialogue, area.language)] ??= StringBuffer()).write(
      area.text,
    );
  }
  final raw = <String>{};
  final size = binding['size'] as List;
  for (final observation in editor['observations']) {
    _require(
      observation is Map &&
          raw.add(_identifier(observation['id'])) &&
          observation['text'] is String &&
          _directions.contains(observation['direction']) &&
          observation['confidence'] is num &&
          observation['confidence'] >= 0 &&
          observation['confidence'] <= 1 &&
          observation['quad'] is List &&
          observation['quad'].length == 4 &&
          (observation['quad'] as List).every(
            (point) =>
                point is List &&
                point.length == 2 &&
                _coordinate(point[0], size[0]) &&
                _coordinate(point[1], size[1]),
          ),
      'Invalid observation',
    );
  }
  final identities = <String>{};
  for (final (index, area) in source.indexed) {
    final item = dialogues[index];
    final box = area.bounds;
    final translations = _editorialRecord(item, raw, size);
    _require(
      item['id'] == area.dialogue &&
          identities.add(area.dialogue) &&
          item['text'] == area.text &&
          item['area'][0] == box.left &&
          item['area'][1] == box.top &&
          item['area'][2] == box.right &&
          item['area'][3] == box.bottom,
      'Editorial source differs from ACBF',
    );
    for (final entry in translations.entries) {
      _require(
        fragments.remove((area.dialogue, entry.key))?.toString() == entry.value,
        'Editorial translation differs from ACBF',
      );
    }
  }
  _require(fragments.isEmpty, 'Unconfirmed translation layer');
  for (final event in (editor['lineage'] as List).reversed) {
    _require(
      event is Map && event['old'] is List && event['new'] is List,
      'Invalid lineage',
    );
    final old = <String>{};
    for (final item in event['old']) {
      _editorialRecord(item, raw, size);
      _require(old.add(item['id']), 'Duplicate lineage ID');
    }
    final targets = (event['new'] as List).map(_identifier).toSet();
    _require(
      targets.length == event['new'].length &&
          ((event['operation'] == 'split' &&
                  old.length == 1 &&
                  targets.length >= 2) ||
              (event['operation'] == 'merge' &&
                  old.length >= 2 &&
                  targets.length == 1)) &&
          old.intersection(identities).isEmpty &&
          identities.containsAll(targets),
      'Invalid lineage references',
    );
    identities
      ..removeAll(targets)
      ..addAll(old);
  }
}

const _directions = {'horizontal-tb', 'vertical-rl', 'vertical-lr'};
bool _coordinate(Object? value, int maximum) =>
    value is int && value >= 0 && value <= maximum;

Map<String, String> _editorialRecord(
  dynamic item,
  Set<String> observations,
  List size,
) {
  _require(
    item is Map &&
        item['text'] is String &&
        item['revision'] is int &&
        item['revision'] > 0 &&
        item['reviewed'] is bool &&
        _directions.contains(item['direction']) &&
        item['observations'] is List &&
        (item['observations'] as List).every(observations.contains),
    'Invalid editorial dialogue',
  );
  _identifier(item['id']);
  final bounds = item['area'];
  _require(
    bounds is List &&
        bounds.length == 4 &&
        _coordinate(bounds[0], size[0]) &&
        _coordinate(bounds[1], size[1]) &&
        _coordinate(bounds[2], size[0]) &&
        _coordinate(bounds[3], size[1]) &&
        bounds[0] < bounds[2] &&
        bounds[1] < bounds[3],
    'Invalid editorial bounds',
  );
  final history = item['sourceHistory'] ?? [];
  _require(
    history is List &&
        history.every(
          (record) =>
              record is Map &&
              record['revision'] is int &&
              record['revision'] > 0 &&
              record['revision'] < item['revision'] &&
              record['text'] is String &&
              record['reviewed'] is bool,
        ),
    'Invalid source history',
  );
  final translations = item['translations'] ?? {};
  _require(translations is Map, 'Invalid translations');
  final active = <String, String>{};
  for (final entry in (translations as Map).entries) {
    final language = _identifier(entry.key);
    _require(entry.value is List, 'Invalid translation history');
    for (final record in entry.value) {
      _require(
        record is Map &&
            record['approved'] == true &&
            record['text'] is String &&
            record['sourceRevision'] is int &&
            record['sourceRevision'] > 0 &&
            record['sourceRevision'] <= item['revision'],
        'Invalid translation revision',
      );
      _identifier(record['batch']);
      if (record['sourceRevision'] == item['revision']) {
        active[language] = record['text'];
      }
    }
  }
  return active;
}

({Uint8List acbf, Uint8List manifest}) rewriteSubtitleReferences(
  Uint8List acbf,
  Uint8List manifest,
  List<String> images, {
  Map<String, String> resources = const {},
}) {
  final book = SubtitleDocument.parse(acbf, manifest: manifest);
  _require(
    images.length == book.pages.length &&
        images.every(_relative) &&
        images.toSet().length == images.length,
    'Invalid replacement image names',
  );
  final result = _rewriteImages(acbf, book, images, resources);
  final meta = jsonDecode(utf8.decode(manifest)) as Map;
  meta['acbfSha256'] = sha256.convert(result).toString();
  for (final (index, page) in book.pages.indexed) {
    meta['pages'][index]['layers'] = <String, List<String>>{
      for (final entry in (meta['pages'][index]['layers'] as Map).keys)
        entry as String: [],
    };
    for (final area in page.areas) {
      (meta['pages'][index]['layers'][area.language] as List).add(
        area.dialogue,
      );
    }
  }
  final resultManifest = utf8.encode(jsonEncode(meta));
  SubtitleDocument.parse(result, manifest: resultManifest);
  return (acbf: result, manifest: resultManifest);
}

Uint8List _rewriteImages(
  Uint8List acbf,
  SubtitleDocument book,
  List<String> images,
  Map<String, String> resources,
) {
  final root = XmlDocument.parse(utf8.decode(acbf));
  final body = _children(root.rootElement, 'body').single;
  final nodes = _children(body, 'page').toList();
  final names = {...resources};
  for (final (index, node) in nodes.indexed) {
    _children(node, 'image').single.setAttribute('href', images[index]);
    names[book.pages[index].image] = images[index];
  }
  for (final cover in root.findAllElements(
    'coverpage',
    namespace: subtitleNamespace,
  )) {
    for (final image in _children(cover, 'image')) {
      final href = image.getAttribute('href')!;
      final replacement = names[href];
      if (replacement == null && href.startsWith('#')) continue;
      _require(
        replacement != null && _relative(replacement),
        'Missing cover image: $href',
      );
      image.setAttribute('href', replacement!);
    }
  }
  return utf8.encode(root.toXmlString());
}

({Uint8List acbf, Uint8List? manifest})? rebaseArchivedCover(
  SubtitleDocument book,
  Uint8List acbf,
  Uint8List? manifest,
  Map<String, String> names,
) {
  final pageNames = {for (final page in book.pages) page.image};
  if (!book.covers.any(
    (href) =>
        !href.startsWith('#') &&
        !pageNames.contains(href) &&
        names.containsKey(href),
  )) {
    return null;
  }
  final images = [
    for (final page in book.pages) names[page.image] ?? page.image,
  ];
  final rewritten = _rewriteImages(acbf, book, images, names);
  if (manifest == null) return (acbf: rewritten, manifest: null);
  final meta = jsonDecode(utf8.decode(manifest)) as Map;
  meta['acbfSha256'] = sha256.convert(rewritten).toString();
  return (acbf: rewritten, manifest: utf8.encode(jsonEncode(meta)));
}

SubtitleBounds _bounds(String? points, int? width, int? height) {
  final vertices = (points ?? '').trim().split(RegExp(r'\s+'));
  _require(
    vertices.length >= 3 && vertices.length <= 256,
    'Invalid subtitle polygon',
  );
  var left = 0x7fffffff, right = 0, top = 0x7fffffff, bottom = 0;
  for (final vertex in vertices) {
    final pair = vertex.split(',');
    _require(pair.length == 2, 'Invalid subtitle point');
    final horizontal = int.parse(pair.first), vertical = int.parse(pair.last);
    _require(
      horizontal >= 0 &&
          horizontal <= (width ?? 0x7fffffff) &&
          vertical >= 0 &&
          vertical <= (height ?? 0x7fffffff),
      'Subtitle point outside page',
    );
    left = math.min(left, horizontal);
    right = math.max(right, horizontal);
    top = math.min(top, vertical);
    bottom = math.max(bottom, vertical);
  }
  _require(right > left && bottom > top, 'Empty subtitle region');
  return (left: left, top: top, right: right, bottom: bottom);
}

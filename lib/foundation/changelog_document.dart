import 'dart:convert';

class ChangelogSection {
  ChangelogSection(
    this.title,
    Iterable<String> lines, {
    this.greeting = const [],
  }) : lines = List.unmodifiable(lines);

  final String title;
  final List<String> lines;
  final List<String> greeting;

  bool get isUnreleased => const {
    'unreleased',
    '\u672a\u53d1\u5e03',
    '\u672a\u767c\u5e03',
  }.contains(title.toLowerCase());
}

const _greetingMarker = '<!-- VeneraNext: release greeting -->';
final _greetingLine = RegExp(r'^# ([^#*<>\[\]`]{1,160})$', unicode: true);

// On GitHub the version heading sits inside a comment so the greeting is
// first on the web and older clients can still find the version section.
final _webGreeting = RegExp(
  r'^<!-- VeneraNext: release greeting\r?\n## (v\d+\.\d+\.\d+(?:-rc\.\d+)?) -->\r?\n',
);

/// Locate an exact installed/release version, excluding Unreleased and prefix
/// matches such as 1.19.0 versus 1.19.0-rc.1 or 1.19.01.
int? findChangelogVersion(List<ChangelogSection> sections, String version) {
  final normalized = version
      .trim()
      .replaceFirst(RegExp(r'^[vV]'), '')
      .split('+')
      .first;
  final target = RegExp('^\\[?[vV]?${RegExp.escape(normalized)}(?:\\]|\\s|\$)');
  for (var index = 0; index < sections.length; index++) {
    if (!sections[index].isUnreleased &&
        target.hasMatch(sections[index].title)) {
      return index;
    }
  }
  return null;
}

/// Index the document once. Widgets only consume the selected section's lines.
List<ChangelogSection> parseChangelog(String document) {
  final sections = <ChangelogSection>[];
  final heading = RegExp(r'^##[ \t]+(.+?)(?:[ \t]+#+)?[ \t]*$');
  final fence = RegExp(r'^ {0,3}(`{3,}|~{3,})');
  String? title;
  var lines = <String>[];
  String? fenceMarker;

  void finish() {
    var start = 0;
    var end = lines.length;
    while (start < end && lines[start].trim().isEmpty) {
      start++;
    }
    while (end > start && lines[end - 1].trim().isEmpty) {
      end--;
    }
    if (title != null && start < end) {
      final greeting = <String>[];
      if (lines[start] == _greetingMarker) {
        start++;
        var next = start;
        while (next < end && next - start < 2) {
          final match = _greetingLine.firstMatch(lines[next]);
          if (match == null || match[1]!.trim().isEmpty) break;
          next++;
        }
        if (next > start && next < end && lines[next].trim().isEmpty) {
          for (final line in lines.getRange(start, next)) {
            greeting.add(line.substring(2).trim());
          }
          start = next;
          while (start < end && lines[start].trim().isEmpty) {
            start++;
          }
        }
      }
      if (start < end) {
        sections.add(
          ChangelogSection(
            title,
            lines.getRange(start, end),
            greeting: List.unmodifiable(greeting),
          ),
        );
      }
    }
  }

  final normalized = document
      .replaceFirst(RegExp(r'^\uFEFF'), '')
      .replaceFirstMapped(
        _webGreeting,
        (match) => '## ${match[1]}\n$_greetingMarker\n',
      );
  for (final line in const LineSplitter().convert(normalized)) {
    final marker = fence.firstMatch(line)?.group(1);
    if (marker != null) {
      if (fenceMarker == null) {
        fenceMarker = marker;
      } else if (marker[0] == fenceMarker[0] &&
          marker.length >= fenceMarker.length) {
        fenceMarker = null;
      }
      lines.add(line);
      continue;
    }
    final match = fenceMarker == null ? heading.firstMatch(line) : null;
    if (match == null) {
      lines.add(line);
      continue;
    }
    finish();
    title = match.group(1)!.trim();
    lines = [];
  }
  finish();
  if (title == null && lines.any((line) => line.trim().isNotEmpty)) {
    sections.add(ChangelogSection('Changelog', lines));
  }
  return List.unmodifiable(sections);
}

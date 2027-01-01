import 'dart:convert';
import 'dart:io';

import 'package:venera_next/foundation/application_release.dart';
import 'package:venera_next/foundation/changelog_document.dart';

/// Exercise both production readers, without running Flutter or building an app.
Future<void> main() async {
  final json = jsonDecode(await stdin.transform(utf8.decoder).join()) as Map;
  final release = ApplicationRelease.fromJson(json);
  final sections = parseChangelog(await File('CHANGELOG.md').readAsString());
  final index = findChangelogVersion(sections, release.version);
  if (index == null) {
    throw StateError('Missing bundled changelog for ${release.tag}');
  }
  final installed = sections[index];
  stdout.add(
    utf8.encode(
      jsonEncode({
        'update': {'greeting': release.greeting, 'notes': release.notes},
        'installed': {
          'greeting': installed.greeting,
          'notes': installed.lines.join('\n'),
        },
      }),
    ),
  );
}

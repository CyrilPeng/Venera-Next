import 'package:flutter/services.dart' show appFlavor;

/// Build identity is separate from the base version used by source scripts.
class AppProfile {
  const AppProfile({
    this.flavor = '',
    this.build = 'local',
    this.revision = 'uncommitted',
    this.subtitleTest = false,
  });

  static const _subtitleTest = bool.fromEnvironment('VENERA_SUBTITLE_TEST');
  static const current = AppProfile(
    flavor: appFlavor ?? '',
    build: String.fromEnvironment('TV_BUILD', defaultValue: 'local'),
    revision: _subtitleTest
        ? String.fromEnvironment('TEST_REVISION', defaultValue: 'uncommitted')
        : String.fromEnvironment('TV_REVISION', defaultValue: 'uncommitted'),
    subtitleTest: _subtitleTest,
  );

  final String flavor;
  final String build;
  final String revision;
  final bool subtitleTest;

  bool get isTv => flavor == 'tv';
  String get applicationTitle => [
    'VeneraNext',
    if (subtitleTest) 'Subtitle Test',
    if (isTv) 'TV',
  ].join(' ');

  String displayVersion(String baseVersion) {
    if (subtitleTest) return '$baseVersion / Subtitle Test / $revision';
    return isTv ? '$baseVersion / TV $build / $revision' : baseVersion;
  }
}

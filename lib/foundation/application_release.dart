import 'changelog_document.dart';

const applicationReleaseRepository = 'CyrilPeng/Venera-Next';

const applicationReleaseIndexUrl =
    'https://cyrilpeng.github.io/Venera-Next/update-releases.json';

const applicationUpdateMirrors = [
  'https://v4.gh-proxy.org/',
  'https://v6.gh-proxy.org/',
  'https://gh-proxy.org/',
];

/// Keep official URLs in metadata. Mirrors are only transport alternatives.
List<String> applicationUpdateUrls(String officialUrl) => [
  officialUrl,
  for (final prefix in applicationUpdateMirrors) '$prefix$officialUrl',
];

class ApplicationRelease {
  ApplicationRelease({
    required this.version,
    required this.tag,
    required this.notes,
    this.greeting = const [],
    required Iterable<ApplicationReleaseAsset> assets,
  }) : assets = List.unmodifiable(assets);

  final String version;
  final String tag;
  final String notes;
  final List<String> greeting;
  final List<ApplicationReleaseAsset> assets;

  String get pageUrl =>
      'https://github.com/$applicationReleaseRepository/releases/tag/${Uri.encodeComponent(tag)}';

  factory ApplicationRelease.fromJson(Map release) {
    final tag = release['tag_name'] as String;
    final version = tag.replaceFirst(RegExp(r'^[vV]'), '');
    final body = release['body'];
    final content = _releaseContent(body is String ? body : '', version);
    return ApplicationRelease(
      version: version,
      tag: tag,
      notes: content.notes,
      greeting: content.greeting,
      assets: release['assets'] is List
          ? (release['assets'] as List)
                .whereType<Map>()
                .map((json) => ApplicationReleaseAsset.fromJson(json, tag))
                .whereType<ApplicationReleaseAsset>()
          : const [],
    );
  }
}

String applicationReleaseNotes(String body, String version) =>
    _releaseContent(body, version).notes;

({String notes, List<String> greeting}) _releaseContent(
  String body,
  String version,
) {
  final sections = parseChangelog(body);
  final index = findChangelogVersion(sections, version);
  if (index != null) {
    final section = sections[index];
    return (notes: section.lines.join('\n'), greeting: section.greeting);
  }
  if (sections.any(
    (section) =>
        section.isUnreleased ||
        RegExp(r'^\[?[vV]?\d+\.\d+\.\d+').hasMatch(section.title),
  )) {
    return (notes: '', greeting: const <String>[]);
  }
  return (notes: body.trim(), greeting: const <String>[]);
}

class ApplicationReleaseAsset {
  const ApplicationReleaseAsset({
    required this.name,
    required this.size,
    required this.downloadUrl,
    required this.version,
    this.sha256,
  });

  final String name;
  final int size;
  final String downloadUrl;
  final String version;
  final String? sha256;

  bool get canVerify =>
      sha256 != null && RegExp(r'^[a-f0-9]{64}$').hasMatch(sha256!);

  static ApplicationReleaseAsset? fromJson(Map json, String tag) {
    final name = json['name'];
    final size = json['size'];
    final url = json['browser_download_url'];
    if (json['state'] != 'uploaded' ||
        name is! String ||
        !RegExp(r'^[A-Za-z0-9][A-Za-z0-9._+\-]{0,200}$').hasMatch(name) ||
        size is! int ||
        size <= 0 ||
        url is! String) {
      return null;
    }
    final uri = Uri.tryParse(url);
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host.toLowerCase() != 'github.com' ||
        uri.userInfo.isNotEmpty ||
        uri.port != 443 ||
        uri.hasQuery ||
        uri.hasFragment ||
        uri.pathSegments.length != 6 ||
        uri.pathSegments.take(2).join('/').toLowerCase() !=
            applicationReleaseRepository.toLowerCase() ||
        uri.pathSegments[2] != 'releases' ||
        uri.pathSegments[3] != 'download' ||
        uri.pathSegments[4] != tag ||
        uri.pathSegments[5] != name) {
      return null;
    }
    final digest = json['digest'];
    final hash = digest is String && digest.startsWith('sha256:')
        ? digest.substring(7).toLowerCase()
        : null;
    return ApplicationReleaseAsset(
      name: name,
      size: size,
      downloadUrl: url,
      version: tag.replaceFirst(RegExp(r'^[vV]'), ''),
      sha256: hash != null && RegExp(r'^[a-f0-9]{64}$').hasMatch(hash)
          ? hash
          : null,
    );
  }
}

enum ApplicationUpdatePlatform {
  android,
  windows,
  linux,
  macos,
  ios,
  harmonyos,
}

class ApplicationUpdateTarget {
  const ApplicationUpdateTarget({
    required this.platform,
    this.architecture = 'x64',
    this.androidAbis = const [],
    this.androidTv = false,
    this.windowsInstaller = false,
    this.linuxFormat = 'AppImage',
  });

  final ApplicationUpdatePlatform platform;
  final String architecture;
  final List<String> androidAbis;
  final bool androidTv;
  final bool windowsInstaller;
  final String linuxFormat;
}

enum ApplicationUpdatePackageKind {
  apk,
  windowsInstaller,
  windowsZip,
  dmg,
  ipa,
  hap,
  appImage,
  deb,
  rpm,
  arch,
}

class ApplicationUpdatePackage {
  const ApplicationUpdatePackage(this.asset, this.kind);
  final ApplicationReleaseAsset asset;
  final ApplicationUpdatePackageKind kind;

  bool get requiresExit =>
      kind == ApplicationUpdatePackageKind.windowsInstaller;
  bool get canInstall => const {
    ApplicationUpdatePackageKind.apk,
    ApplicationUpdatePackageKind.windowsInstaller,
    ApplicationUpdatePackageKind.dmg,
    ApplicationUpdatePackageKind.deb,
    ApplicationUpdatePackageKind.rpm,
  }.contains(kind);
}

/// Select actual published assets, never construct a guessed download URL.
List<ApplicationUpdatePackage> selectApplicationUpdatePackages(
  ApplicationRelease release,
  ApplicationUpdateTarget target,
) {
  final assets = release.assets;
  if (const {
        ApplicationUpdatePlatform.windows,
        ApplicationUpdatePlatform.linux,
      }.contains(target.platform) &&
      !const {'x64', 'arm64'}.contains(target.architecture)) {
    return const [];
  }
  final version = RegExp.escape(release.version);
  final result = <ApplicationUpdatePackage>[];
  void match(String expression, ApplicationUpdatePackageKind kind) {
    final pattern = RegExp('^$expression\$');
    for (final asset in assets) {
      if (pattern.hasMatch(asset.name)) {
        result.add(ApplicationUpdatePackage(asset, kind));
      }
    }
  }

  switch (target.platform) {
    case ApplicationUpdatePlatform.android:
      final prefix =
          'VeneraNext-${release.version}-android'
          '${target.androidTv ? '-tv' : ''}';
      for (final abi in target.androidAbis) {
        for (final asset in assets) {
          if (asset.name == '$prefix-$abi.apk') {
            return [
              ApplicationUpdatePackage(asset, ApplicationUpdatePackageKind.apk),
            ];
          }
        }
      }
      match(RegExp.escape('$prefix.apk'), ApplicationUpdatePackageKind.apk);
    case ApplicationUpdatePlatform.windows:
      final arch = target.architecture == 'arm64' ? '-arm64' : '';
      if (target.windowsInstaller) {
        match(
          'VeneraNext-$version-windows$arch-installer\\.exe',
          ApplicationUpdatePackageKind.windowsInstaller,
        );
        match(
          'VeneraNext-$version-windows$arch\\.zip',
          ApplicationUpdatePackageKind.windowsZip,
        );
      } else {
        match(
          'VeneraNext-$version-windows$arch\\.zip',
          ApplicationUpdatePackageKind.windowsZip,
        );
        match(
          'VeneraNext-$version-windows$arch-installer\\.exe',
          ApplicationUpdatePackageKind.windowsInstaller,
        );
      }
    case ApplicationUpdatePlatform.macos:
      match(
        'VeneraNext-$version(?:\\+\\d+)?\\.dmg',
        ApplicationUpdatePackageKind.dmg,
      );
    case ApplicationUpdatePlatform.ios:
      match(
        'VeneraNext-ios-$version(?:\\+\\d+)?\\.ipa',
        ApplicationUpdatePackageKind.ipa,
      );
    case ApplicationUpdatePlatform.harmonyos:
      match(
        'VeneraNext-$version-harmonyos-arm64-unsigned\\.hap',
        ApplicationUpdatePackageKind.hap,
      );
    case ApplicationUpdatePlatform.linux:
      final distributionVersion = RegExp.escape(
        release.version.replaceFirst('-', '.'),
      );
      final archVersion = RegExp.escape(release.version.replaceAll('-', '_'));
      final arch = target.architecture == 'arm64' ? 'aarch64' : 'x86_64';
      final debArch = target.architecture == 'arm64' ? 'arm64' : 'amd64';
      match(
        'VeneraNext-$version(?:\\+\\d+)?-$arch\\.AppImage',
        ApplicationUpdatePackageKind.appImage,
      );
      match(
        'venera-next_${distributionVersion}_$debArch\\.deb',
        ApplicationUpdatePackageKind.deb,
      );
      match(
        'venera-next-$distributionVersion-\\d+\\.$arch\\.rpm',
        ApplicationUpdatePackageKind.rpm,
      );
      match(
        'venera-next-$archVersion-\\d+-$arch\\.pkg\\.tar\\.zst',
        ApplicationUpdatePackageKind.arch,
      );
      result.sort((a, b) {
        final preferred = switch (target.linuxFormat) {
          'deb' => ApplicationUpdatePackageKind.deb,
          'rpm' => ApplicationUpdatePackageKind.rpm,
          'arch' => ApplicationUpdatePackageKind.arch,
          _ => ApplicationUpdatePackageKind.appImage,
        };
        return (a.kind == preferred ? 0 : 1).compareTo(
          b.kind == preferred ? 0 : 1,
        );
      });
  }
  return result;
}

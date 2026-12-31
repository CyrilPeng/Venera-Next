import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:venera_next/foundation/application_release.dart';
import 'package:venera_next/foundation/application_update_service.dart';
import 'package:venera_next/network/app_dio.dart';

import '../support/application_update_fixture.dart';

void main() {
  test(
    'unsupported desktop architectures are not offered a guessed x64 package',
    () {
      final release = ApplicationRelease(
        version: '2.0.0',
        tag: 'v2.0.0',
        notes: '',
        assets: [updateTestAsset('VeneraNext-2.0.0-windows-installer.exe')],
      );
      expect(
        selectApplicationUpdatePackages(
          release,
          const ApplicationUpdateTarget(
            platform: ApplicationUpdatePlatform.windows,
            architecture: 'x86',
          ),
        ),
        isEmpty,
      );
    },
  );
  test(
    'Linux prereleases use the publisher normalizations for DEB, RPM and Arch',
    () {
      const version = '2.0.0-rc.2';
      final names = [
        'venera-next_2.0.0.rc.2_amd64.deb',
        'venera-next-2.0.0.rc.2-99.x86_64.rpm',
        'venera-next-2.0.0_rc.2-99-x86_64.pkg.tar.zst',
      ];
      final release = ApplicationRelease(
        version: version,
        tag: 'v$version',
        notes: '',
        assets: names.map(
          (name) => ApplicationReleaseAsset.fromJson({
            'name': name,
            'state': 'uploaded',
            'size': 10,
            'digest': 'sha256:${'0' * 64}',
            'browser_download_url':
                'https://github.com/CyrilPeng/Venera-Next/releases/download/v$version/$name',
          }, 'v$version')!,
        ),
      );
      expect(
        selectApplicationUpdatePackages(
          release,
          const ApplicationUpdateTarget(
            platform: ApplicationUpdatePlatform.linux,
            linuxFormat: 'deb',
          ),
        ).map((package) => package.asset.name),
        names,
      );
    },
  );
  test(
    'release notes select the target version and exclude unreleased or older entries',
    () {
      const body =
          '# Changelog\n## Unreleased\n- Future work\n## v2.0.0\n### Fixed\n- Target fix\n## v1.0.0\n- Old work';
      expect(applicationReleaseNotes(body, '2.0.0'), '### Fixed\n- Target fix');
      expect(applicationReleaseNotes(body, '3.0.0'), isEmpty);
      expect(
        applicationReleaseNotes('### Added\n- Direct release note', '2.0.0'),
        '### Added\n- Direct release note',
      );
    },
  );

  test('only a short greeting for the requested version is promoted', () {
    ApplicationRelease read(
      String heading, {
      String tag = 'v2.0.0-rc.1',
    }) => ApplicationRelease.fromJson({
      'tag_name': tag,
      'body':
          '\uFEFF<!-- VeneraNext: release greeting\r\n## v2.0.0-rc.1 -->\r\n'
          '$heading\r\n\r\n- Changes\r\n\r\n## Windows\r\nFooter',
    });
    expect(read('# 祝好').greeting, ['祝好']);
    expect(read('# 祝好').notes, '- Changes');
    final different = read('# 祝好', tag: 'v2.0.0');
    expect(different.greeting, isEmpty);
    expect(different.notes, isEmpty);
    for (final heading in [
      '# *Untrusted formatting*',
      '# ${'a' * 161}',
      '# One\n# Two\n# Three',
    ]) {
      final malformed = read(heading);
      expect(malformed.greeting, isEmpty);
      expect(malformed.notes, '$heading\n\n- Changes');
    }
  });

  test(
    'asset metadata rejects foreign repositories, rewritten URLs and invalid size',
    () {
      final asset = updateTestAsset('VeneraNext-2.0.0-windows.zip');
      Map<String, Object> json(String url) => {
        'name': asset.name,
        'state': 'uploaded',
        'size': asset.size,
        'digest': 'sha256:${asset.sha256}',
        'browser_download_url': url,
      };
      for (final url in [
        asset.downloadUrl.replaceFirst('CyrilPeng', 'OtherAccount'),
        'https://v4.gh-proxy.org/${asset.downloadUrl}',
        asset.downloadUrl.replaceFirst('v2.0.0/', 'v1.0.0/'),
        '${asset.downloadUrl}?token=example',
        asset.downloadUrl.replaceFirst('https:', 'http:'),
      ]) {
        expect(ApplicationReleaseAsset.fromJson(json(url), 'v2.0.0'), isNull);
      }
      expect(
        ApplicationReleaseAsset.fromJson({
          ...json(asset.downloadUrl),
          'size': 0,
        }, 'v2.0.0'),
        isNull,
      );
      expect(
        ApplicationReleaseAsset.fromJson({
          ...json(asset.downloadUrl),
          'digest': 'sha256:wrong',
        }, 'v2.0.0')!.canVerify,
        isFalse,
      );
    },
  );

  final names = [
    'VeneraNext-2.0.0-android-arm64-v8a.apk',
    'VeneraNext-2.0.0-android.apk',
    'VeneraNext-2.0.0-android-tv-arm64-v8a.apk',
    'VeneraNext-2.0.0-android-tv.apk',
    'VeneraNext-2.0.0-windows-installer.exe',
    'VeneraNext-2.0.0-windows.zip',
    'VeneraNext-2.0.0-windows-arm64-installer.exe',
    'VeneraNext-2.0.0-windows-arm64.zip',
    'VeneraNext-2.0.0+99.dmg',
    'VeneraNext-ios-2.0.0+99.ipa',
    'VeneraNext-2.0.0-harmonyos-arm64-unsigned.hap',
    'VeneraNext-2.0.0+99-x86_64.AppImage',
    'VeneraNext-2.0.0+99-aarch64.AppImage',
    'venera-next_2.0.0_amd64.deb',
    'venera-next_2.0.0_arm64.deb',
    'venera-next-2.0.0-99.x86_64.rpm',
    'venera-next-2.0.0-99.aarch64.rpm',
    'venera-next-2.0.0-99-x86_64.pkg.tar.zst',
  ];
  final release = ApplicationRelease(
    version: '2.0.0',
    tag: 'v2.0.0',
    notes: '',
    assets: names.map(updateTestAsset),
  );

  for (final tv in [false, true]) {
    test(
      'Android uses a compatible ABI and keeps mobile/TV separate; tv=$tv',
      () {
        final selected = selectApplicationUpdatePackages(
          release,
          ApplicationUpdateTarget(
            platform: ApplicationUpdatePlatform.android,
            androidAbis: ['arm64-v8a', 'armeabi-v7a'],
            androidTv: tv,
          ),
        );
        expect(
          selected.single.asset.name,
          'VeneraNext-2.0.0-android${tv ? '-tv' : ''}-arm64-v8a.apk',
        );
        final fallback = selectApplicationUpdatePackages(
          release,
          ApplicationUpdateTarget(
            platform: ApplicationUpdatePlatform.android,
            androidTv: tv,
          ),
        );
        expect(
          fallback.single.asset.name,
          'VeneraNext-2.0.0-android${tv ? '-tv' : ''}.apk',
        );
      },
    );
  }

  test('Windows keeps installer/portable preference and architecture', () {
    for (final installer in [false, true]) {
      final selected = selectApplicationUpdatePackages(
        release,
        ApplicationUpdateTarget(
          platform: ApplicationUpdatePlatform.windows,
          architecture: 'arm64',
          windowsInstaller: installer,
        ),
      );
      expect(selected, hasLength(2));
      expect(
        selected.every(
          (package) => package.asset.name.contains('windows-arm64'),
        ),
        isTrue,
      );
      expect(
        selected.first.kind,
        installer
            ? ApplicationUpdatePackageKind.windowsInstaller
            : ApplicationUpdatePackageKind.windowsZip,
      );
    }
  });

  test(
    'Linux filters architectures and prefers the current package format',
    () {
      final selected = selectApplicationUpdatePackages(
        release,
        const ApplicationUpdateTarget(
          platform: ApplicationUpdatePlatform.linux,
          architecture: 'arm64',
          linuxFormat: 'deb',
        ),
      );
      expect(selected.map((p) => p.asset.name), [
        'venera-next_2.0.0_arm64.deb',
        'VeneraNext-2.0.0+99-aarch64.AppImage',
        'venera-next-2.0.0-99.aarch64.rpm',
      ]);
    },
  );

  for (final (platform, expected) in [
    (ApplicationUpdatePlatform.macos, 'VeneraNext-2.0.0+99.dmg'),
    (ApplicationUpdatePlatform.ios, 'VeneraNext-ios-2.0.0+99.ipa'),
    (
      ApplicationUpdatePlatform.harmonyos,
      'VeneraNext-2.0.0-harmonyos-arm64-unsigned.hap',
    ),
  ]) {
    test(
      '$platform selects a matching package including its actual build number',
      () {
        expect(
          selectApplicationUpdatePackages(
            release,
            ApplicationUpdateTarget(platform: platform),
          ).single.asset.name,
          expected,
        );
      },
    );
  }

  for (final preview in [false, true]) {
    test(
      'official Pages provides the fallback metadata for preview=$preview',
      () async {
        final paths = <String>[];
        final asset = updateTestAsset('VeneraNext-2.0.0-windows.zip');
        var closes = 0;
        final service = ApplicationUpdateService(
          currentVersion: () => preview ? '1.18.6-rc.1' : '1.18.6',
          createClient: () =>
              Dio()
                ..httpClientAdapter = UpdateTestAdapter((options) {
                  paths.add(options.uri.toString());
                  expect(options.followRedirects, isFalse);
                  if (paths.length == 1) {
                    throw DioException(
                      requestOptions: options,
                      type: DioExceptionType.connectionError,
                    );
                  }
                  final stable = {
                    'tag_name': 'v2.0.0',
                    'body': '### Added\n- Target feature',
                    'assets': [
                      {
                        'name': asset.name,
                        'state': 'uploaded',
                        'size': asset.size,
                        'digest': 'sha256:${asset.sha256}',
                        'browser_download_url': asset.downloadUrl,
                      },
                    ],
                  };
                  return ResponseBody.fromString(
                    jsonEncode({
                      'schemaVersion': 1,
                      'latest': stable,
                      'releases': [
                        stable,
                        {
                          'tag_name': 'v2.1.0-rc.2',
                          'prerelease': true,
                          'body': '### Added\n- Preview feature',
                        },
                      ],
                    }),
                    200,
                    headers: {
                      Headers.contentTypeHeader: ['application/json'],
                    },
                  );
                }, onClose: () => closes++),
        );
        final checked = await service.checkRelease();
        expect(paths, [
          'https://api.github.com/repos/CyrilPeng/Venera-Next/releases'
              '${preview ? '?per_page=20' : '/latest'}',
          applicationReleaseIndexUrl,
        ]);
        expect(checked!.version, preview ? '2.1.0-rc.2' : '2.0.0');
        expect(
          checked.notes,
          '### Added\n- ${preview ? 'Preview' : 'Target'} feature',
        );
        if (!preview) expect(checked.assets.single.sha256, asset.sha256);
        expect(closes, 1);
        await service.closeAndWait();
      },
    );
  }

  test(
    'update verification cannot use a response redirected off an official origin',
    () async {
      final paths = <String>[];
      final service = ApplicationUpdateService(
        currentVersion: () => '1.18.6',
        createClient: () => Dio()
          ..httpClientAdapter = UpdateTestAdapter((options) {
            paths.add(options.uri.host);
            expect(options.followRedirects, isFalse);
            return ResponseBody.fromString(
              '',
              302,
              headers: {
                'location': ['https://example.invalid/update-releases.json'],
              },
            );
          }),
      );
      await expectLater(
        service.checkRelease(),
        throwsA(isA<ApplicationUpdateFailure>()),
      );
      expect(paths, ['api.github.com', 'cyrilpeng.github.io']);
      await service.closeAndWait();
    },
  );
}

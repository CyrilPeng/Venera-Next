import 'dart:io';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:yaml/yaml.dart';

import 'harmonyos.dart';

class _App {
  String version = "0.0.0";
  String buildVersion = "0.0.0";

  bool get isAndroid => Platform.isAndroid;

  bool get isIOS => Platform.isIOS;

  bool get isWindows => Platform.isWindows;

  bool get isLinux => Platform.isLinux;

  bool get isMacOS => Platform.isMacOS;

  bool get isHarmonyOS => HarmonyOS.isCurrent;

  bool get isDesktop =>
      Platform.isWindows || Platform.isLinux || Platform.isMacOS;

  bool get isMobile => Platform.isAndroid || Platform.isIOS || isHarmonyOS;

  // Whether the app has been initialized.
  // If current Isolate is main Isolate, this value is always true.
  bool isInitialized = false;

  late String dataPath;
  late String cachePath;
  String? externalStoragePath;

  static const _windowsCompanyDirectory = 'com.github.cyrilpeng';
  static const _windowsProductDirectory = 'VeneraNext';
  static const _legacyWindowsDirectories = [
    ('CyrilPeng_venera-next', 'VeneraNext'),
    ('CyrilPeng_venera-next', 'venera'),
    ('com.github.wgh136', 'venera'),
  ];

  Future<void> init() async {
    await _initVersion();
    if (isHarmonyOS) {
      final directories = await HarmonyOS.directories();
      cachePath = directories.cache;
      dataPath = directories.data;
    } else {
      cachePath = (await getApplicationCacheDirectory()).path;
      dataPath = (await getApplicationSupportDirectory()).path;
    }
    if (isWindows) {
      final paths = await _prepareWindowsStoragePaths(
        dataPath: dataPath,
        cachePath: cachePath,
      );
      dataPath = paths.dataPath;
      cachePath = paths.cachePath;
    }
    if (isAndroid) {
      externalStoragePath = (await getExternalStorageDirectory())!.path;
    }
    isInitialized = true;
  }

  @visibleForTesting
  Future<void> migrateLegacyWindowsPathForTesting(String currentPath) {
    return _migrateLegacyWindowsPath(currentPath);
  }

  @visibleForTesting
  Future<({String dataPath, String cachePath})>
  prepareWindowsStoragePathsForTesting({
    required String dataPath,
    required String cachePath,
  }) => _prepareWindowsStoragePaths(dataPath: dataPath, cachePath: cachePath);

  Future<({String dataPath, String cachePath})> _prepareWindowsStoragePaths({
    required String dataPath,
    required String cachePath,
  }) async {
    // PathProviderWindows appends the EXE's CompanyName and ProductName to
    // RoamingAppData/LocalAppData. Display metadata must not move stored data.
    String stablePath(String providerPath) => p.join(
      p.dirname(p.dirname(p.normalize(providerPath))),
      _windowsCompanyDirectory,
      _windowsProductDirectory,
    );
    final data = stablePath(dataPath);
    final cache = stablePath(cachePath);
    await _migrateLegacyWindowsPath(data);
    await _migrateLegacyWindowsPath(cache);
    return (dataPath: data, cachePath: cache);
  }

  Future<void> _migrateLegacyWindowsPath(String currentPath) async {
    final normalizedCurrentPath = p.normalize(currentPath);
    final appDirectoryName = p.basename(normalizedCurrentPath);
    final companyDirectory = p.basename(p.dirname(normalizedCurrentPath));
    if (companyDirectory != _windowsCompanyDirectory ||
        appDirectoryName != _windowsProductDirectory) {
      return;
    }

    final baseDirectory = p.dirname(p.dirname(normalizedCurrentPath));
    final currentDirectory = Directory(normalizedCurrentPath);
    if (!await currentDirectory.exists()) {
      await currentDirectory.create(recursive: true);
    }

    for (final (company, product) in _legacyWindowsDirectories) {
      final legacyDirectory = Directory(
        p.join(baseDirectory, company, product),
      );
      if (!await legacyDirectory.exists()) {
        continue;
      }
      await _copyMissingDirectoryContents(legacyDirectory, currentDirectory);
    }
  }

  Future<void> _copyMissingDirectoryContents(
    Directory source,
    Directory destination,
  ) async {
    if (!await destination.exists()) {
      await destination.create(recursive: true);
    }

    await for (final entity in source.list(followLinks: false)) {
      final targetPath = p.join(destination.path, p.basename(entity.path));
      if (entity is Directory) {
        await _copyMissingDirectoryContents(entity, Directory(targetPath));
      } else if (entity is File) {
        final target = File(targetPath);
        if (!await target.exists()) {
          await target.parent.create(recursive: true);
          await entity.copy(targetPath);
        }
      }
    }
  }

  Future<void> _initVersion() async {
    final pubspec = await rootBundle.loadString("pubspec.yaml");
    final data = loadYaml(pubspec);
    buildVersion = data["version"].toString();
    version = buildVersion.split('+').first;
  }
}

// ignore: non_constant_identifier_names
final App = _App();

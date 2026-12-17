import 'dart:ffi';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:url_launcher/url_launcher.dart';
import 'package:venera_next/features/history/history_manager.dart';
import 'package:venera_next/foundation/app.dart';
import 'package:venera_next/foundation/app_data_operations.dart';
import 'package:venera_next/foundation/app_profile.dart';
import 'package:venera_next/foundation/application_release.dart';
import 'package:venera_next/foundation/application_update_installation.dart';
import 'package:venera_next/foundation/file_interaction.dart' show saveFile;
import 'package:venera_next/foundation/selection_operation.dart';
import 'package:venera_next/network/request_scope.dart';

class PlatformApplicationUpdateInstallation
    implements ApplicationUpdateInstallation {
  static const _android = MethodChannel('venera/application_updates');
  static const _windows = MethodChannel('venera/method_channel');
  static const _androidInstallation = AndroidApplicationUpdateInstallBridge();

  @override
  Directory get cacheDirectory =>
      Directory(p.join(App.cachePath, 'application_updates'));

  @override
  Future<ApplicationUpdateTarget> target() async {
    if (App.isHarmonyOS) {
      return const ApplicationUpdateTarget(
        platform: ApplicationUpdatePlatform.harmonyos,
        architecture: 'arm64',
      );
    }
    if (App.isAndroid) {
      final info = await _android.invokeMapMethod<String, dynamic>(
        'deviceInfo',
      );
      return ApplicationUpdateTarget(
        platform: ApplicationUpdatePlatform.android,
        androidAbis:
            (info?['abis'] as List?)?.whereType<String>().toList() ?? const [],
        androidTv: AppProfile.current.isTv,
      );
    }
    final abi = Abi.current().toString();
    final architecture = abi.contains('arm64')
        ? 'arm64'
        : abi.contains('x64')
        ? 'x64'
        : 'unsupported';
    if (App.isWindows) {
      return ApplicationUpdateTarget(
        platform: ApplicationUpdatePlatform.windows,
        architecture: architecture,
        windowsInstaller: await File(
          p.join(p.dirname(Platform.resolvedExecutable), 'unins000.exe'),
        ).exists(),
      );
    }
    if (App.isMacOS) {
      return ApplicationUpdateTarget(
        platform: ApplicationUpdatePlatform.macos,
        architecture: architecture,
      );
    }
    if (App.isIOS) {
      return ApplicationUpdateTarget(
        platform: ApplicationUpdatePlatform.ios,
        architecture: architecture,
      );
    }
    var format = 'AppImage';
    if ((Platform.environment['APPIMAGE'] ?? '').isEmpty) {
      if (await File('/var/lib/dpkg/info/venera-next.list').exists()) {
        format = 'deb';
      } else {
        final osRelease = File('/etc/os-release');
        final os = await osRelease.exists()
            ? await osRelease.readAsString()
            : '';
        final ids = RegExp(r'^ID(?:_LIKE)?=(.*)$', multiLine: true)
            .allMatches(os)
            .map((match) => match.group(1)!)
            .join(' ')
            .toLowerCase();
        if (RegExp(r'fedora|rhel|centos|suse').hasMatch(ids)) format = 'rpm';
        if (RegExp(r'arch|manjaro').hasMatch(ids)) format = 'arch';
      }
    }
    return ApplicationUpdateTarget(
      platform: ApplicationUpdatePlatform.linux,
      architecture: architecture,
      linuxFormat: format,
    );
  }

  @override
  Future<void> install(
    ApplicationUpdatePackage package,
    File file, {
    required RequestScope scope,
  }) async {
    scope.check();
    switch (package.kind) {
      case ApplicationUpdatePackageKind.apk:
        // The OS may replace this process. Join already admitted history and
        // data writes before presenting Android's installation confirmation.
        await HistoryManager().waitForAsyncWrites();
        await AppDataOperations.instance.run(() async {});
        scope.check();
        await _androidInstallation.install(file, package.asset.version, scope);
      case ApplicationUpdatePackageKind.windowsInstaller:
        // The caller invokes this only after WindowFrame's final data drain.
        await _windows.invokeMethod<void>('openUpdateInstaller', {
          'path': file.path,
        });
      case ApplicationUpdatePackageKind.dmg:
      case ApplicationUpdatePackageKind.deb:
      case ApplicationUpdatePackageKind.rpm:
        if (!await launchUrl(file.uri, mode: LaunchMode.externalApplication)) {
          throw PlatformException(
            code: 'installer_unavailable',
            message: 'No package installer is available',
          );
        }
      default:
        throw UnsupportedError(
          'This package requires export and manual installation',
        );
    }
  }

  @override
  Future<bool> export(File file, {required void Function() checkActive}) {
    final operation = SelectionOperation(checkActive: checkActive);
    return operation.run(
      (operation) => saveFile(
        operation: operation,
        filename: p.basename(file.path),
        file: file,
        checkStop: checkActive,
      ),
    );
  }
}

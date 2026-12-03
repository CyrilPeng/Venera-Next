import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:venera_next/foundation/application_release.dart';
import 'package:venera_next/foundation/application_update_installation.dart';
import 'package:venera_next/network/app_dio.dart';
import 'package:venera_next/network/request_scope.dart';

final updateTestBytes = List<int>.generate(4096, (index) => index % 251);

ApplicationReleaseAsset updateTestAsset(String name, {List<int>? bytes}) {
  final data = bytes ?? updateTestBytes;
  return ApplicationReleaseAsset.fromJson({
    'name': name,
    'state': 'uploaded',
    'size': data.length,
    'digest': 'sha256:${sha256.convert(data)}',
    'browser_download_url':
        'https://github.com/CyrilPeng/Venera-Next/releases/download/v2.0.0/${Uri.encodeComponent(name)}',
  }, 'v2.0.0')!;
}

class UpdateTestAdapter implements HttpClientAdapter {
  UpdateTestAdapter(this.respond, {this.onClose});
  final FutureOr<ResponseBody> Function(RequestOptions) respond;
  final void Function()? onClose;
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async => respond(options);
  @override
  void close({bool force = false}) => onClose?.call();
}

class UpdateTestInstallation implements ApplicationUpdateInstallation {
  UpdateTestInstallation(
    this.cacheDirectory, {
    this.device = const ApplicationUpdateTarget(
      platform: ApplicationUpdatePlatform.android,
      androidAbis: ['arm64-v8a'],
    ),
    this.onInstall,
  });
  @override
  final Directory cacheDirectory;
  final ApplicationUpdateTarget device;
  final Future<void> Function(ApplicationUpdatePackage, File)? onInstall;
  final installed = <ApplicationUpdatePackage>[];
  final exported = <File>[];
  @override
  Future<ApplicationUpdateTarget> target() async => device;
  @override
  Future<void> install(
    ApplicationUpdatePackage package,
    File file, {
    required RequestScope scope,
  }) async {
    scope.check();
    installed.add(package);
    await onInstall?.call(package, file);
  }

  @override
  Future<bool> export(File file, {required void Function() checkActive}) async {
    checkActive();
    exported.add(file);
    return true;
  }
}

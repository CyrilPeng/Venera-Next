import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:uuid/uuid.dart';
import 'package:venera_next/network/request_scope.dart';

import 'application_release.dart';

/// Platform UI is supplied by app_runtime, keeping shared update logic portable.
abstract class ApplicationUpdateInstallation {
  Directory get cacheDirectory;
  Future<ApplicationUpdateTarget> target();
  Future<void> install(
    ApplicationUpdatePackage package,
    File file, {
    required RequestScope scope,
  });
  Future<bool> export(File file, {required void Function() checkActive});
}

/// A permission activity can outlive its Flutter dialog. Identify each request
/// so a late return cannot install a cancelled package or cancel a newer owner.
class AndroidApplicationUpdateInstallBridge {
  const AndroidApplicationUpdateInstallBridge({
    this.channel = const MethodChannel('venera/application_updates'),
  });
  final MethodChannel channel;

  Future<void> install(File file, String version, RequestScope scope) async {
    scope.check();
    final owner = const Uuid().v4();
    var waiting = true;
    Future<void>? cancellation;
    unawaited(
      scope.whenCancelled.then((_) {
        if (!waiting) return;
        cancellation = channel.invokeMethod<void>('cancelInstallation', {
          'owner': owner,
        });
        // The original future is joined below; prevent an early unhandled error.
        unawaited(cancellation!.catchError((Object _, StackTrace _) {}));
      }),
    );
    try {
      scope.check();
      await channel.invokeMethod<void>('installPackage', {
        'owner': owner,
        'path': file.path,
        'version': version,
      });
    } on PlatformException catch (error) {
      if (scope.isCancelled && error.code == 'installation_cancelled') {
        throw const RequestCancelled();
      }
      rethrow;
    } finally {
      waiting = false;
      await cancellation;
    }
    scope.check();
  }
}

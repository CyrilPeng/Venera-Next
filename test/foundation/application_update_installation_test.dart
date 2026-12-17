import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera_next/foundation/application_update_installation.dart';
import 'package:venera_next/network/request_scope.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('venera/application_updates');
  const bridge = AndroidApplicationUpdateInstallBridge();
  tearDown(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null),
  );

  test(
    'cancelling a permission/verifier request joins its original native completion',
    () async {
      final entered = Completer<void>();
      final cancelEntered = Completer<void>();
      final native = Completer<void>();
      String? owner;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            if (call.method == 'installPackage') {
              owner = (call.arguments as Map)['owner'] as String;
              entered.complete();
              await native.future;
              return null;
            }
            expect(call.method, 'cancelInstallation');
            expect((call.arguments as Map)['owner'], owner);
            cancelEntered.complete();
            return null;
          });
      final scope = RequestScope();
      var finished = false;
      final checked = expectLater(
        bridge
            .install(File('unused.apk'), '2.0.0', scope)
            .whenComplete(() => finished = true),
        throwsA(isA<RequestCancelled>()),
      );
      await entered.future;
      scope.cancel();
      await cancelEntered.future;
      expect(finished, isFalse);
      native.completeError(PlatformException(code: 'installation_cancelled'));
      await checked;
      expect(finished, isTrue);
      scope.dispose();
    },
  );

  test('a completed owner cannot cancel the next installation', () async {
    final owners = <String>[];
    final cancellations = <String>[];
    final entered = Completer<void>();
    final secondNative = Completer<void>();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          final owner = (call.arguments as Map)['owner'] as String;
          if (call.method == 'installPackage') {
            owners.add(owner);
            if (owners.length == 2) {
              entered.complete();
              await secondNative.future;
              return null;
            }
            return null;
          }
          cancellations.add(owner);
          secondNative.completeError(
            PlatformException(code: 'installation_cancelled'),
          );
          return null;
        });
    final first = RequestScope();
    await bridge.install(File('first.apk'), '2.0.0', first);
    final second = RequestScope();
    final checked = expectLater(
      bridge.install(File('second.apk'), '2.0.0', second),
      throwsA(isA<RequestCancelled>()),
    );
    await entered.future;
    first.cancel();
    await pumpEventQueue();
    expect(cancellations, isEmpty);
    second.cancel();
    await checked;
    expect(owners[0], isNot(owners[1]));
    expect(cancellations, [owners[1]]);
    first.dispose();
    second.dispose();
  });
}

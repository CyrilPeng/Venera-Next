import 'dart:async';

import 'package:flutter/material.dart';
import 'package:venera_next/foundation/application_update_service.dart';
import 'package:venera_next/foundation/application_release.dart';
import 'package:venera_next/foundation/application_update_reminder.dart';

import 'application_update_dialog.dart';
import 'package:venera_next/foundation/context.dart';
import 'package:venera_next/foundation/log.dart';
import 'package:venera_next/foundation/navigation_admission.dart';
import 'package:venera_next/foundation/translations.dart';
import 'package:venera_next/network/request_scope.dart';

import 'window_frame.dart';

class ApplicationUpdateScope extends InheritedWidget {
  const ApplicationUpdateScope({
    required this.service,
    required super.child,
    super.key,
  });

  final ApplicationUpdateService service;

  static ApplicationUpdateService of(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<ApplicationUpdateScope>()!
      .service;

  @override
  bool updateShouldNotify(ApplicationUpdateScope oldWidget) =>
      !identical(service, oldWidget.service);
}

/// One check and its optional dialog belong to the original page and window.
/// Closing joins HTTP cleanup, cancels delay, and removes only its own dialog.
class ApplicationUpdatePrompt {
  ApplicationUpdatePrompt({
    required BuildContext context,
    required this.service,
    RequestScope? parent,
    bool Function()? isActive,
    this.shouldShowAutomatically,
    this.waitUntilReady,
    this.canPresent,
  }) : _context = context,
       _navigator = Navigator.of(context, rootNavigator: true),
       _route = ModalRoute.of(context),
       _window = context.getInheritedWidgetOfExactType<WindowFrameController>(),
       _scope = RequestScope(parent: parent),
       _isActive = isActive;

  final ApplicationUpdateService service;
  final BuildContext _context;
  final NavigatorState _navigator;
  final ModalRoute<dynamic>? _route;
  final WindowFrameController? _window;
  final RequestScope _scope;
  final bool Function()? _isActive;
  final bool Function()? shouldShowAutomatically;
  final Future<void> Function(RequestScope)? waitUntilReady;
  final bool Function()? canPresent;
  DialogRoute<ApplicationUpdateInstallRequest>? _dialog;
  Future<void> Function()? _dialogCloseTask;
  ApplicationUpdateReminderLease? _reminderLease;
  Future<void>? _shownWrite;
  ApplicationUpdateInstallRequest? _installRequest;
  Future<void>? _dialogRemoval;
  Future<void>? _checking;

  bool get _active =>
      !_scope.isCancelled &&
      _context.mounted &&
      _navigator.mounted &&
      _window?.isClosing != true &&
      (_route == null || _route.isCurrent) &&
      (_isActive?.call() ?? true) &&
      NavigationAdmission.allows(_context);

  Future<void> check({
    bool silent = false,
    Duration delay = Duration.zero,
    VoidCallback? onChecked,
  }) {
    final checking = _checking;
    if (checking != null) return checking;
    final done = Completer<void>();
    _checking = done.future;
    _window?.addCloseStartListener(cancel);
    _window?.addExitTask(closeAndWait);
    _window?.trackExitTask(done.future);
    if (_window?.isClosing == true) cancel();
    _check(silent: silent, delay: delay, onChecked: onChecked).then((_) {
      done.complete();
      final request = _installRequest;
      if (request != null) {
        // Retire the check first: shutdown itself waits for this check and its
        // accepted dialog/download/date writes, so it cannot be part of them.
        scheduleMicrotask(() => unawaited(_openWindowsInstaller(request)));
      }
    }, onError: done.completeError);
    return done.future;
  }

  Future<void> _check({
    required bool silent,
    required Duration delay,
    VoidCallback? onChecked,
  }) async {
    final context = _context;
    try {
      if (!context.mounted || !_active) return;
      final release = await service
          .checkRelease(scope: _scope)
          .whenComplete(() => onChecked?.call());
      if (!context.mounted || !_active) return;
      if (release == null) {
        if (!silent) {
          context.showMessage(message: 'No new version available'.tl);
        }
        return;
      }
      // A completed upgrade gets this startup's attention. The network check
      // still runs, and manual checks retain their normal presentation policy.
      if (silent && shouldShowAutomatically?.call() == false) return;
      if (delay > Duration.zero) await _scope.wait(delay);
      if (!context.mounted || !_active) return;
      if (silent && shouldShowAutomatically?.call() == false) return;
      var packages = <ApplicationUpdatePackage>[];
      final platform = service.installation;
      if (platform != null) {
        try {
          packages = selectApplicationUpdatePackages(
            release,
            await platform.target(),
          );
        } catch (error, stack) {
          Log.error('Select application update package', error, stack);
        }
      }
      if (!context.mounted || !_active) return;
      if (waitUntilReady != null) {
        do {
          await waitUntilReady!(_scope);
          if (!context.mounted || !_active) return;
        } while (canPresent?.call() == false);
      }
      if (silent && shouldShowAutomatically?.call() == false) return;
      if (silent && service.reminder != null) {
        _reminderLease = service.reminder!.reserve();
        if (_reminderLease == null) return;
      }
      final dialog = DialogRoute<ApplicationUpdateInstallRequest>(
        context: context,
        builder: (context) => ApplicationUpdateDialog(
          release: release,
          service: service,
          packages: packages,
          scope: _scope,
          onShown: _markShown,
          onCloseTask: (task) => _dialogCloseTask = task,
        ),
      );
      _dialog = dialog;
      final request = await Future.any<ApplicationUpdateInstallRequest?>([
        _navigator.push(dialog),
        _scope.whenCancelled.then((_) => null),
      ]);
      if (!_scope.isCancelled) _installRequest = request;
    } on RequestCancelled {
      // Cancellation never presents a successful "no update" message.
    } catch (error, stack) {
      Log.error('Check application updates', error, stack);
      if (!silent && context.mounted && _active) {
        final hint = error is ApplicationUpdateFailure
            ? switch (error.reason) {
                ApplicationUpdateFailureReason.timeout =>
                  'Update request timed out. Please try again.'.tl,
                ApplicationUpdateFailureReason.connection =>
                  'Update connection failed. Check the application proxy and network settings.'
                      .tl,
                ApplicationUpdateFailureReason.rateLimit =>
                  'GitHub request limit reached. Please try again later.'.tl,
                ApplicationUpdateFailureReason.http =>
                  'GitHub returned HTTP @status. Please try again later.'
                      .tlParams({'status': '${error.statusCode}'}),
                ApplicationUpdateFailureReason.metadata =>
                  'The update response could not be read. Please try again later.'
                      .tl,
                ApplicationUpdateFailureReason.unknown => null,
              }
            : null;
        final message = 'Failed to check for updates'.tl;
        context.showMessage(
          message: hint == null ? message : '$message\n$hint',
        );
      }
    } finally {
      try {
        await _removeDialog();
        await _dialogCloseTask?.call();
        await _shownWrite;
      } finally {
        _reminderLease?.release();
        _window?.removeCloseStartListener(cancel);
        _window?.removeExitTask(closeAndWait);
        _scope.dispose();
      }
    }
  }

  void _markShown() {
    if (_scope.isCancelled ||
        _dialog?.isCurrent != true ||
        _window?.isClosing == true) {
      return;
    }
    final write = _reminderLease?.markShown ?? service.reminder?.markShown;
    if (write == null) return;
    _shownWrite = Future<void>.sync(write).catchError((
      Object error,
      StackTrace stack,
    ) {
      Log.error('Save application update reminder date', error, stack);
    });
  }

  Future<void> _openWindowsInstaller(
    ApplicationUpdateInstallRequest request,
  ) async {
    if (!_active) return;
    final platform = service.installation;
    final window = _window;
    if (platform == null || window == null) return;
    try {
      final closed = await window.closeForUpdate(() async {
        final installationScope = RequestScope();
        try {
          await platform.install(
            request.package,
            request.file,
            scope: installationScope,
          );
        } finally {
          installationScope.dispose();
        }
      });
      if (!closed && _context.mounted && !window.isClosing) {
        _context.showMessage(message: 'Unable to close. Please try again.'.tl);
      }
    } catch (error, stack) {
      Log.error('Open application update installer', error, stack);
      if (_context.mounted && _active) {
        _context.showMessage(message: applicationUpdateOperationMessage(error));
      }
    }
  }

  Future<void> _removeDialog() {
    final removing = _dialogRemoval;
    if (removing != null) return removing;
    final dialog = _dialog;
    if (dialog == null) return Future.value();
    final done = Completer<void>();
    _dialogRemoval = done.future;
    // Page disposal can occur while Navigator is locked. Defer only until the
    // current synchronous navigation/build completes, retaining route identity.
    scheduleMicrotask(() {
      try {
        if (_navigator.mounted &&
            dialog.isActive &&
            identical(dialog.navigator, _navigator)) {
          _navigator.removeRoute(dialog);
        }
        done.complete();
      } catch (error, stack) {
        done.completeError(error, stack);
      }
    });
    return done.future;
  }

  void cancel() => _scope.cancel();

  Future<void> closeAndWait() {
    cancel();
    return _checking ?? Future.value();
  }
}

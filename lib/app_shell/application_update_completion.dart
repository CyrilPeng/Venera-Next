import 'dart:async';

import 'package:flutter/material.dart';
import 'package:venera_next/components/application_update_completion_dialog.dart';
import 'package:venera_next/components/window_frame.dart';
import 'package:venera_next/features/settings/settings.dart'
    show ChangelogPage, SponsorsPage;
import 'package:venera_next/foundation/app_page_route.dart';
import 'package:venera_next/foundation/application_update_completion.dart';
import 'package:venera_next/foundation/log.dart';
import 'package:venera_next/foundation/navigation_admission.dart';
import 'package:venera_next/network/request_scope.dart';
import 'package:venera_next/routing/app_navigation.dart';

/// One mounted application's notice. Observes both navigators independently
/// of deferred comic links, and retires only its own route during shutdown.
class ApplicationUpdateCompletionPrompt with WidgetsBindingObserver {
  ApplicationUpdateCompletionPrompt({
    required this.completion,
    bool Function()? isActive,
    this.changelogBuilder,
    this.sponsorsBuilder,
    this.openLink,
    this.displayDelay = const Duration(milliseconds: 500),
  }) : _isActive = isActive ?? (() => true);

  final ApplicationUpdateCompletion completion;
  final bool Function() _isActive;
  final WidgetBuilder? changelogBuilder;
  final WidgetBuilder? sponsorsBuilder;
  final Future<bool> Function(String url)? openLink;
  final Duration displayDelay;
  late final _rootObserver = _CompletionNavigationObserver(_schedule);
  late final _mainObserver = _CompletionNavigationObserver(_schedule);

  NavigatorObserver get rootObserver => _rootObserver;
  NavigatorObserver get mainObserver => _mainObserver;

  Timer? _timer;
  Timer? _readinessTimer;
  final _readinessWaiters = <Completer<void>>{};
  bool _readinessFrameQueued = false;
  bool _started = false;
  bool _closed = false;
  bool _prepared = false;
  bool _frameQueued = false;
  final _cancelled = Completer<void>();
  RawDialogRoute<bool>? _dialog;
  Future<void>? _work;
  Future<void>? _removing;
  Future<void>? _closing;
  WindowFrameController? _window;

  void start() {
    if (_started || _closed) return;
    _started = true;
    appNavigation.addListener(_schedule);
    WidgetsBinding.instance.addObserver(this);
    _schedule();
  }

  bool get _canPresent {
    final root = _rootObserver.navigator;
    final main = _mainObserver.navigator;
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    return !_closed &&
        _isActive() &&
        (lifecycle == null || lifecycle == AppLifecycleState.resumed) &&
        appNavigation.isReadyForNavigation &&
        !appNavigation.hasPendingNavigation &&
        root != null &&
        root.mounted &&
        main != null &&
        main.mounted &&
        !root.userGestureInProgress &&
        !main.userGestureInProgress &&
        _rootObserver.top?.isFirst == true &&
        _rootObserver.top?.isCurrent == true &&
        _mainObserver.top?.isFirst == true &&
        _window?.isClosing != true &&
        NavigationAdmission.allows(root.context);
  }

  /// Startup checks may fetch while locked. Presentation shares the notice's
  /// main-page, foreground and navigation policy without taking the comic-link
  /// queue's single pending slot.
  bool get isReadyForPrompt => _canPresent;

  Future<void> waitUntilReady(RequestScope scope) async {
    do {
      scope.check();
      if (_closed) throw const RequestCancelled();
      final ready = Completer<void>();
      _readinessWaiters.add(ready);
      _scheduleReadiness();
      try {
        await scope.run(() => ready.future);
      } finally {
        _readinessWaiters.remove(ready);
        if (_readinessWaiters.isEmpty) {
          _readinessTimer?.cancel();
          _readinessTimer = null;
        }
      }
      scope.check();
      if (_closed) throw const RequestCancelled();
    } while (!_canPresent);
  }

  void _scheduleReadiness() {
    _readinessTimer?.cancel();
    _readinessTimer = null;
    if (_closed || _readinessWaiters.isEmpty || _readinessFrameQueued) return;
    _readinessFrameQueued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _readinessFrameQueued = false;
      if (_closed || _readinessWaiters.isEmpty) return;
      _bindWindow();
      if (!_canPresent) return;
      _readinessTimer = Timer(displayDelay, () {
        _readinessTimer = null;
        if (!_canPresent) return;
        for (final waiter in _readinessWaiters.toList()) {
          if (!waiter.isCompleted) waiter.complete();
        }
      });
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _bindWindow() {
    final context = _rootObserver.navigator?.overlay?.context;
    if (context == null || !context.mounted) return;
    final window = context
        .getInheritedWidgetOfExactType<WindowFrameController>();
    if (identical(window, _window)) return;
    _window?.removeCloseStartListener(cancel);
    _window?.removeExitTask(closeAndWait);
    _window = window;
    window?.addCloseStartListener(cancel);
    window?.addExitTask(closeAndWait);
  }

  void _schedule() {
    _scheduleReadiness();
    _timer?.cancel();
    _timer = null;
    if (!_started ||
        _closed ||
        _work != null ||
        _frameQueued ||
        (_prepared && !completion.hasPendingAcknowledgment)) {
      return;
    }
    _frameQueued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _frameQueued = false;
      if (_closed || !_started || _work != null) return;
      _bindWindow();
      if (!_canPresent) return;
      _timer = Timer(displayDelay, _begin);
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _begin() {
    _timer = null;
    if (_work != null || !_canPresent) return;
    final done = Completer<void>();
    _work = done.future;
    _window?.trackExitTask(done.future);
    void finish() {
      _work = null;
      if (!_closed && _dialog == null && _prepared) _schedule();
    }

    _present().then<void>(
      (_) {
        finish();
        done.complete();
      },
      onError: (Object error, StackTrace stack) {
        finish();
        done.completeError(error, stack);
      },
    );
  }

  Future<void> _present() async {
    try {
      await completion.initialize();
      _prepared = true;
      if (!completion.hasPendingAcknowledgment || !_canPresent) return;
      final navigator = _rootObserver.navigator!;
      final context = navigator.overlay!.context;
      if (!context.mounted) return;
      final media = MediaQuery.of(context);
      final route = RawDialogRoute<bool>(
        settings: const RouteSettings(
          name: applicationUpdateCompletionRouteName,
        ),
        barrierDismissible: false,
        barrierColor: Theme.of(
          context,
        ).colorScheme.scrim.withValues(alpha: .32),
        barrierLabel: MaterialLocalizations.of(
          context,
        ).modalBarrierDismissLabel,
        requestFocus: true,
        traversalEdgeBehavior: TraversalEdgeBehavior.closedLoop,
        transitionDuration: media.disableAnimations
            ? Duration.zero
            : const Duration(milliseconds: 200),
        transitionBuilder: (context, animation, secondary, child) {
          if (MediaQuery.of(context).disableAnimations) return child;
          final curved = animation.drive(
            CurveTween(curve: Curves.easeOutCubic),
          );
          return FadeTransition(
            opacity: curved,
            child: SlideTransition(
              position: Tween(
                begin: const Offset(0, .02),
                end: Offset.zero,
              ).animate(curved),
              child: child,
            ),
          );
        },
        pageBuilder: (context, animation, secondary) => SafeArea(
          child: ApplicationUpdateCompletionDialog(
            version: completion.version!,
            onDismiss: completion.acknowledge,
            onViewChangelog: () => _openPage(
              changelogBuilder ??
                  (_) => ChangelogPage(initialVersion: completion.version),
            ),
            onViewSponsors: () =>
                _openPage(sponsorsBuilder ?? (_) => const SponsorsPage()),
            openLink: openLink,
          ),
        ),
      );
      _dialog = route;
      await Future.any<bool?>([
        navigator.push(route),
        _cancelled.future.then((_) => false),
      ]);
    } catch (error, stack) {
      Log.error('Show upgrade notice', error, stack);
    } finally {
      await _removeDialog();
      _dialog = null;
      _removing = null;
    }
  }

  void _openPage(WidgetBuilder builder) {
    final navigator = _rootObserver.navigator;
    if (_closed ||
        !_isActive() ||
        _window?.isClosing == true ||
        navigator == null ||
        !navigator.mounted ||
        _dialog?.isCurrent != true ||
        !NavigationAdmission.allows(navigator.context)) {
      return;
    }
    unawaited(navigator.push<void>(AppPageRoute<void>(builder: builder)));
  }

  Future<void> _removeDialog() {
    final pending = _removing;
    if (pending != null) return pending;
    final dialog = _dialog;
    final navigator = dialog?.navigator;
    if (dialog == null || navigator == null) return Future.value();
    final done = Completer<void>();
    _removing = done.future;
    scheduleMicrotask(() {
      try {
        if (navigator.mounted &&
            dialog.isActive &&
            identical(dialog.navigator, navigator)) {
          navigator.removeRoute(dialog, false);
        }
        done.complete();
      } catch (error, stack) {
        done.completeError(error, stack);
      }
    });
    return done.future;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) => _schedule();

  void cancel() {
    if (_closed) return;
    _closed = true;
    _timer?.cancel();
    _timer = null;
    _readinessTimer?.cancel();
    _readinessTimer = null;
    for (final waiter in _readinessWaiters.toList()) {
      if (!waiter.isCompleted) waiter.complete();
    }
    if (_started) {
      appNavigation.removeListener(_schedule);
      WidgetsBinding.instance.removeObserver(this);
    }
    if (!_cancelled.isCompleted) _cancelled.complete();
  }

  Future<void> closeAndWait() {
    cancel();
    return _closing ??= Future.wait<void>([?_work, _removeDialog()])
        .whenComplete(() {
          _window?.removeCloseStartListener(cancel);
          _window?.removeExitTask(closeAndWait);
        })
        .then((_) {});
  }
}

class _CompletionNavigationObserver extends NavigatorObserver {
  _CompletionNavigationObserver(this.changed);

  final VoidCallback changed;
  final _routes = <Route<dynamic>>[];
  NavigatorState? _owner;

  Route<dynamic>? get top => _routes.isEmpty ? null : _routes.last;

  void _bind() {
    if (identical(_owner, navigator)) return;
    _owner = navigator;
    _routes.clear();
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _bind();
    _routes.add(route);
    changed();
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _bind();
    _routes.remove(route);
    changed();
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      didPop(route, previousRoute);

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    _bind();
    final index = oldRoute == null ? -1 : _routes.indexOf(oldRoute);
    if (index >= 0) {
      if (newRoute == null) {
        _routes.removeAt(index);
      } else {
        _routes[index] = newRoute;
      }
    } else if (newRoute != null) {
      _routes.add(newRoute);
    }
    changed();
  }

  @override
  void didStartUserGesture(
    Route<dynamic> route,
    Route<dynamic>? previousRoute,
  ) => changed();

  @override
  void didStopUserGesture() => changed();
}

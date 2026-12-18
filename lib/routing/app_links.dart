import 'package:flutter/widgets.dart';
import 'package:venera_next/foundation/event_subscription.dart';
import 'package:venera_next/foundation/log.dart';
import 'package:venera_next/foundation/navigation_admission.dart';
import 'package:venera_next/foundation/application_update_completion.dart';
import 'package:app_links/app_links.dart';
import 'package:venera_next/routing/app_navigation.dart';
import 'package:venera_next/foundation/context.dart';
import 'package:venera_next/features/comic_source/comic_source.dart';
import 'package:venera_next/features/comic_details/comic_details.dart';
import 'package:venera_next/features/reader/exit_guard.dart';

EventSubscription<Uri> createAppLinkSubscription() => EventSubscription(
  events: AppLinks().uriLinkStream,
  handle: (uri, isActive) async {
    await handleAppLink(uri, isActive: isActive);
  },
  onError: (error, stack) => Log.error('App links', error, stack),
);

Route<dynamic>? _currentTopRoute(NavigatorState navigator) {
  Route<dynamic>? top;
  navigator.popUntil((route) {
    top = route;
    return true;
  });
  return top;
}

/// Reveals the main navigator once the root routes have allowed dismissal.
Future<bool> _dismissRootOverlays({bool Function()? isActive}) async {
  final rootNavigator = appNavigation.rootNavigatorKey.currentState;
  if (rootNavigator == null) return false;

  bool canNavigate() =>
      rootNavigator.mounted &&
      isActive?.call() != false &&
      appNavigation.isReadyForNavigation &&
      NavigationAdmission.allows(rootNavigator.context);

  while (canNavigate() && rootNavigator.canPop()) {
    final route = _currentTopRoute(rootNavigator);
    if (route == null || route.isFirst) return false;
    if (route.settings.name == applicationUpdateCompletionRouteName) {
      // An incoming comic link temporarily retires the notice; it is not an
      // explicit acknowledgment. The notice can return on the main page.
      rootNavigator.removeRoute(route, false);
      continue;
    }
    final readerExit = ReaderExitGuard.requestRouteExit(route);
    if (readerExit != null) {
      await readerExit;
    } else if (!await rootNavigator.maybePop()) {
      return false;
    }
    if (route.isActive) return false;
  }
  return canNavigate();
}

Future<bool> _openLinkedComic({
  required String id,
  required String sourceKey,
  bool Function()? isActive,
  Widget Function(String id, String sourceKey)? comicPageBuilder,
}) async {
  if (!await _dismissRootOverlays(isActive: isActive) ||
      isActive?.call() == false ||
      !appNavigation.isReadyForNavigation) {
    return false;
  }
  final mainContext = appNavigation.mainNavigatorKey?.currentContext;
  if (mainContext == null ||
      !mainContext.mounted ||
      !NavigationAdmission.allows(mainContext)) {
    return false;
  }
  final builder = comicPageBuilder;
  mainContext.to(() {
    return builder != null
        ? builder(id, sourceKey)
        : ComicPage(id: id, sourceKey: sourceKey);
  });
  return true;
}

Future<bool> handleAppLink(
  Uri uri, {
  bool Function()? isActive,
  Widget Function(String id, String sourceKey)? comicPageBuilder,
}) async {
  if (isActive?.call() == false) return false;
  for (var source in ComicSource.all()) {
    if (source.linkHandler != null) {
      if (source.linkHandler!.domains.contains(uri.host)) {
        var id = source.linkHandler!.linkToId(uri.toString());
        if (id != null) {
          if (!appNavigation.isReadyForNavigation) {
            appNavigation.deferUntilReady(
              () => _openLinkedComic(
                id: id,
                sourceKey: source.key,
                isActive: isActive,
                comicPageBuilder: comicPageBuilder,
              ),
              isActive: isActive,
              onError: (error, stack) => Log.error('App links', error, stack),
            );
            return true;
          }
          appNavigation.clearPendingNavigation();
          return _openLinkedComic(
            id: id,
            sourceKey: source.key,
            isActive: isActive,
            comicPageBuilder: comicPageBuilder,
          );
        }
        return false;
      }
    }
  }
  return false;
}

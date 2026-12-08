import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher_string.dart';
import 'package:venera_next/foundation/comment_body.dart';
import 'package:venera_next/foundation/extensions.dart';
import 'package:venera_next/foundation/log.dart';
import 'package:venera_next/routing/app_links.dart';

/// Opens a comment link while retaining ownership of the originating route.
Future<void> openCommentLink(
  BuildContext context,
  String link, {
  Future<bool> Function(Uri, bool Function())? openAppLink,
  Future<bool> Function(String)? openExternal,
  bool Function()? isActive,
}) async {
  bool active() => context.mounted && (isActive?.call() ?? true);
  if (!active() || !(isCommentHttpUrl(link) || link.isURL)) return;
  final navigator = Navigator.of(context, rootNavigator: true);
  final route = ModalRoute.of(context);
  try {
    final handled = await (openAppLink == null
        ? handleAppLink(Uri.parse(link), isActive: active)
        : openAppLink(Uri.parse(link), active));
    if (!active()) return;
    if (handled) {
      // Remove the originating overlay, not a newly opened linked route.
      if (navigator.mounted &&
          route != null &&
          route.navigator == navigator &&
          route.isActive &&
          !route.isFirst) {
        navigator.removeRoute(route);
      }
    } else {
      await (openExternal?.call(link) ?? launchUrlString(link));
    }
  } catch (error, stack) {
    Log.error('Comment link', error.toString(), stack);
  }
}

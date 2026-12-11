import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher_string.dart';
import 'package:venera_next/foundation/application_release.dart';
import 'package:venera_next/foundation/log.dart';
import 'package:venera_next/foundation/navigation_admission.dart';
import 'package:venera_next/foundation/translations.dart';

import 'github_mark.dart';

class ApplicationUpdateCompletionDialog extends StatefulWidget {
  const ApplicationUpdateCompletionDialog({
    required this.version,
    required this.onDismiss,
    required this.onViewChangelog,
    required this.onViewSponsors,
    this.openLink,
    super.key,
  });

  final String version;
  final Future<void> Function() onDismiss;
  final VoidCallback onViewChangelog;
  final VoidCallback onViewSponsors;
  final Future<bool> Function(String url)? openLink;

  @override
  State<ApplicationUpdateCompletionDialog> createState() =>
      _ApplicationUpdateCompletionDialogState();
}

class _ApplicationUpdateCompletionDialogState
    extends State<ApplicationUpdateCompletionDialog> {
  final _scroll = ScrollController();
  bool _dismissing = false;
  String? _opening;
  String? _error;

  bool get _active =>
      mounted &&
      ModalRoute.of(context)?.isCurrent == true &&
      NavigationAdmission.allows(context);

  Future<void> _dismiss() async {
    if (!_active || _dismissing) return;
    final navigator = Navigator.of(context);
    final origin = ModalRoute.of(context);
    setState(() {
      _dismissing = true;
      _error = null;
    });
    try {
      await widget.onDismiss();
      if (!mounted) return;
      if (navigator.mounted &&
          origin?.isActive == true &&
          identical(origin!.navigator, navigator) &&
          NavigationAdmission.allows(context)) {
        if (origin.isCurrent) {
          navigator.pop(true);
        } else {
          // Authentication or another page may have covered this accepted
          // close while persistence finished. Never pop that newer page.
          navigator.removeRoute(origin, true);
        }
      }
    } catch (error, stack) {
      Log.error('Dismiss upgrade notice', error, stack);
      if (mounted) {
        setState(() {
          _dismissing = false;
          _error = 'Could not save dismissal. Please try again.'.tl;
        });
      }
    }
  }

  void _openPage(VoidCallback action) {
    if (_active && !_dismissing && _opening == null) action();
  }

  Future<void> _openExternal(String url, String action) async {
    if (!_active || _dismissing || _opening != null) return;
    setState(() {
      _opening = action;
      _error = null;
    });
    try {
      final opened =
          await (widget.openLink?.call(url) ??
              launchUrlString(url, mode: LaunchMode.externalApplication));
      if (!opened) throw StateError('The external link could not be opened');
    } catch (error, stack) {
      Log.error('Open upgrade notice link', error, stack);
      if (_active) {
        setState(
          () => _error = 'Unable to open the link. Please try again.'.tl,
        );
      }
    } finally {
      if (mounted) setState(() => _opening = null);
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final compactHeader =
        MediaQuery.sizeOf(context).height < 500 &&
        MediaQuery.textScalerOf(context).scale(18) > 27;
    return Shortcuts(
      shortcuts: const {
        SingleActivator(LogicalKeyboardKey.escape): DismissIntent(),
      },
      child: Actions(
        actions: {
          DismissIntent: CallbackAction<DismissIntent>(
            onInvoke: (_) {
              unawaited(_dismiss());
              return null;
            },
          ),
        },
        child: PopScope<bool>(
          canPop: false,
          onPopInvokedWithResult: (didPop, result) {
            if (!didPop) unawaited(_dismiss());
          },
          child: LayoutBuilder(
            builder: (context, constraints) => Dialog(
              insetPadding: const EdgeInsets.all(24),
              clipBehavior: Clip.antiAlias,
              backgroundColor: colors.surfaceContainerHigh,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(24),
              ),
              child: ConstrainedBox(
                key: const ValueKey('update-completed-card'),
                constraints: BoxConstraints(
                  maxWidth: 480,
                  maxHeight: math.max(
                    0,
                    math.min(
                      constraints.maxHeight -
                          MediaQuery.viewInsetsOf(context).vertical -
                          48,
                      MediaQuery.sizeOf(context).height * .8,
                    ),
                  ),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 20, 12, 12),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (!compactHeader)
                            Padding(
                              padding: const EdgeInsets.only(top: 4, right: 12),
                              child: ExcludeSemantics(
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(10),
                                  child: Image.asset(
                                    'assets/app_icon.png',
                                    width: 36,
                                    height: 36,
                                  ),
                                ),
                              ),
                            ),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Semantics(
                                  namesRoute: true,
                                  header: true,
                                  child: Text(
                                    compactHeader
                                        ? 'VeneraNext'
                                        : 'VeneraNext updated'.tl,
                                    style: theme.textTheme.titleMedium
                                        ?.copyWith(
                                          fontSize: 18,
                                          fontWeight: FontWeight.w600,
                                          height: 1.2,
                                        ),
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  'v${widget.version}',
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: colors.onSurfaceVariant,
                                    height: 1.2,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          IconButton(
                            key: const ValueKey('update-completed-close'),
                            autofocus: true,
                            tooltip: 'Close'.tl,
                            constraints: const BoxConstraints(
                              minWidth: 48,
                              minHeight: 48,
                            ),
                            onPressed: _dismissing
                                ? null
                                : () => unawaited(_dismiss()),
                            icon: _dismissing
                                ? const SizedBox.square(
                                    dimension: 20,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : const Icon(Icons.close, size: 22),
                          ),
                        ],
                      ),
                    ),
                    Flexible(
                      child: Scrollbar(
                        controller: _scroll,
                        child: SingleChildScrollView(
                          key: const ValueKey('update-completed-content'),
                          controller: _scroll,
                          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              if (compactHeader)
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 12),
                                  child: Semantics(
                                    header: true,
                                    child: Text(
                                      'VeneraNext updated'.tl,
                                      style: theme.textTheme.titleMedium,
                                    ),
                                  ),
                                ),
                              _action(
                                'changelog',
                                'View this update'.tl,
                                const Icon(Icons.auto_awesome_outlined),
                                () => _openPage(widget.onViewChangelog),
                                primary: true,
                              ),
                              const SizedBox(height: 8),
                              _action(
                                'github',
                                'Star on GitHub'.tl,
                                const GitHubMark(),
                                () => unawaited(
                                  _openExternal(
                                    'https://github.com/$applicationReleaseRepository',
                                    'github',
                                  ),
                                ),
                                external: true,
                              ),
                              const SizedBox(height: 8),
                              _action(
                                'sponsors',
                                'Sponsor the project'.tl,
                                const Icon(Icons.favorite_outline),
                                () => _openPage(widget.onViewSponsors),
                              ),
                              const SizedBox(height: 8),
                              _action(
                                'feedback',
                                'Report an issue'.tl,
                                const Icon(Icons.chat_bubble_outline),
                                () => unawaited(
                                  _openExternal(
                                    'https://github.com/$applicationReleaseRepository/issues/new/choose',
                                    'feedback',
                                  ),
                                ),
                                external: true,
                              ),
                              if (_error != null) ...[
                                const SizedBox(height: 12),
                                Semantics(
                                  liveRegion: true,
                                  child: Text(
                                    _error!,
                                    style: TextStyle(color: colors.error),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _action(
    String id,
    String label,
    Widget icon,
    VoidCallback onTap, {
    bool primary = false,
    bool external = false,
  }) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final foreground = primary ? colors.onPrimaryContainer : colors.onSurface;
    final material = Material(
      color: primary ? colors.primaryContainer : colors.surfaceContainerLow,
      borderRadius: BorderRadius.circular(12),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: ValueKey('update-completed-$id'),
        onTap: _dismissing || _opening != null ? null : onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 60),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
            child: Row(
              children: [
                IconTheme(
                  data: IconThemeData(color: foreground, size: 24),
                  child: icon,
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Text(
                    label,
                    style: theme.textTheme.bodyLarge?.copyWith(
                      color: foreground,
                      fontWeight: primary ? FontWeight.w600 : FontWeight.w500,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                if (_opening == id)
                  const SizedBox.square(
                    dimension: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                else
                  Icon(
                    external ? Icons.open_in_new : Icons.chevron_right,
                    color: foreground,
                    size: 18,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    return Semantics(
      button: true,
      enabled: !_dismissing && _opening == null,
      child: material,
    );
  }
}

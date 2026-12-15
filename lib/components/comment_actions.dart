import 'dart:async';

import 'package:flutter/material.dart';
import 'package:venera_next/foundation/comment_interaction.dart';
import 'package:venera_next/foundation/log.dart';
import 'package:venera_next/foundation/navigation_admission.dart';
import 'package:venera_next/foundation/selection_operation.dart';
import 'package:venera_next/foundation/translations.dart';

import 'message.dart';
import 'window_selection_task.dart';

/// An anchored, per-comment menu. Every selection captures its original row;
/// the confirmation route is owned and removed when that row retires.
class CommentActionsButton extends StatefulWidget {
  const CommentActionsButton({
    super.key,
    required this.identity,
    required this.actions,
    required this.canInvoke,
    required this.invoke,
  });
  final Object identity;
  final List<CommentAction> actions;
  final bool Function() canInvoke;
  final Future<void> Function(CommentAction) invoke;
  @override
  State<CommentActionsButton> createState() => _CommentActionsButtonState();
}

class _CommentActionsButtonState extends State<CommentActionsButton> {
  final _menu = MenuController();
  WindowSelectionTask? _confirmation;
  bool _busy = false;
  @override
  void didUpdateWidget(CommentActionsButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.identity != oldWidget.identity || !widget.canInvoke()) {
      _confirmation?.cancel();
      scheduleMicrotask(() {
        if (mounted && _menu.isOpen) _menu.close();
      });
    }
    if (widget.identity != oldWidget.identity) _busy = false;
  }

  @override
  void dispose() {
    _confirmation?.cancel();
    super.dispose();
  }

  Future<bool> _confirm(CommentAction action, bool Function() current) async {
    final owner = WindowSelectionTask(context);
    if (!owner.canPresent || !current()) return false;
    _confirmation = owner;
    bool approved = false;
    final navigator = Navigator.of(context, rootNavigator: true);
    final disposed = Completer<bool?>();
    try {
      await owner.run<void>((operation) async {
        operation.checkActive();
        if (!current()) return;
        late final ResourceDialogRoute<bool> route;
        route = ResourceDialogRoute<bool>(
          context: context,
          onDispose: () {
            if (!disposed.isCompleted) disposed.complete();
          },
          themes: InheritedTheme.capture(from: context, to: navigator.context),
          builder: (_) => AlertDialog(
            scrollable: true,
            title: Text(action.label),
            content: Text(action.confirmation!),
            actions: [
              TextButton(
                onPressed: () {
                  if (route.isCurrent) navigator.pop(false);
                },
                child: Text('Cancel'.tl),
              ),
              FilledButton(
                onPressed: () {
                  if (route.isCurrent) {
                    navigator.pop(current() && owner.canPresent);
                  }
                },
                child: Text('Confirm'.tl),
              ),
            ],
          ),
        );
        final release = owner.retainPresentation(() {
          if (navigator.mounted && route.isActive) navigator.removeRoute(route);
        }, isCurrent: () => route.isCurrent);
        approved =
            await Future.any([navigator.push(route), disposed.future]) == true;
        release();
      });
      return approved && current();
    } finally {
      if (identical(_confirmation, owner)) _confirmation = null;
    }
  }

  Future<void> _select(
    CommentAction action,
    Object identity,
    bool Function() canInvoke,
    Future<void> Function(CommentAction) invoke,
  ) async {
    bool current() =>
        mounted &&
        widget.identity == identity &&
        widget.actions.contains(action) &&
        canInvoke() &&
        NavigationAdmission.allows(context);
    if (_busy || !current() || ModalRoute.of(context)?.isCurrent == false) {
      return;
    }
    setState(() => _busy = true);
    try {
      if (action.confirmation != null && !await _confirm(action, current)) {
        return;
      }
      if (mounted && current() && ModalRoute.of(context)?.isCurrent != false) {
        await invoke(action);
      }
    } on SelectionCancelled {
      // Retired rows never dispatch a confirmation to another comment.
    } catch (error, stack) {
      Log.error('Comment action presentation', error, stack);
    } finally {
      if (mounted && widget.identity == identity) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final identity = widget.identity,
        canInvoke = widget.canInvoke,
        invoke = widget.invoke;
    final enabled = !_busy && widget.actions.isNotEmpty && canInvoke();
    return MenuAnchor(
      controller: _menu,
      menuChildren: [
        for (final action in widget.actions)
          MenuItemButton(
            onPressed: enabled
                ? () => unawaited(_select(action, identity, canInvoke, invoke))
                : null,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 280),
              child: Text(action.label),
            ),
          ),
      ],
      builder: (_, controller, _) => IconButton(
        tooltip: 'Comment actions'.tl,
        style: IconButton.styleFrom(
          minimumSize: const Size.square(48),
          visualDensity: VisualDensity.standard,
        ),
        onPressed: enabled
            ? () {
                if (!canInvoke() ||
                    !NavigationAdmission.allows(context) ||
                    ModalRoute.of(context)?.isCurrent == false) {
                  return;
                }
                controller.isOpen ? controller.close() : controller.open();
              }
            : null,
        icon: _busy && _confirmation == null
            ? SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(
                  value: MediaQuery.disableAnimationsOf(context) ? .5 : null,
                ),
              )
            : const Icon(Icons.more_horiz),
      ),
    );
  }
}

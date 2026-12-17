import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:venera_next/components/gesture.dart';
import 'package:venera_next/components/window_selection_task.dart';
import 'package:venera_next/foundation/context.dart';
import 'package:venera_next/foundation/log.dart';
import 'package:venera_next/foundation/selection_operation.dart';
import 'package:venera_next/foundation/translations.dart';

import 'discovery_options.dart';

class DiscoveryPickerButton extends StatefulWidget {
  const DiscoveryPickerButton({
    super.key,
    required this.items,
    required this.current,
    required this.onSelected,
    required this.title,
    this.emptyLabel,
    this.compact = false,
  });

  final List<DiscoveryItem> items;
  final String? current;
  final ValueChanged<String> onSelected;
  final String title;
  final String? emptyLabel;
  final bool compact;

  @override
  State<DiscoveryPickerButton> createState() => _DiscoveryPickerButtonState();
}

class _DiscoveryPickerButtonState extends State<DiscoveryPickerButton> {
  WindowSelectionTask? _task;

  @override
  void didUpdateWidget(covariant DiscoveryPickerButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    final unchanged =
        oldWidget.items.length == widget.items.length &&
        Iterable<int>.generate(widget.items.length).every((index) {
          final before = oldWidget.items[index], after = widget.items[index];
          return before.id == after.id &&
              before.title == after.title &&
              before.subtitle == after.subtitle &&
              identical(before.owner, after.owner);
        });
    if (!unchanged) _task?.cancel();
  }

  Future<void> _open() async {
    if (_task != null || widget.items.isEmpty) return;
    final task = WindowSelectionTask(context);
    if (!task.canPresent) return;
    setState(() => _task = task);
    final navigator = Navigator.of(context, rootNavigator: true);
    final box = context.findRenderObject()! as RenderBox;
    final anchor = box.localToGlobal(Offset.zero) & box.size;
    final disposed = Completer<String?>();
    try {
      final selected = await task.run<String?>((operation) async {
        operation.checkActive();
        final route = _DiscoveryPickerRoute(
          anchor: anchor,
          title: widget.title,
          items: List.of(widget.items),
          current: widget.current,
          themes: InheritedTheme.capture(from: context, to: navigator.context),
          onDispose: () {
            if (!disposed.isCompleted) disposed.complete();
          },
        );
        final release = task.retainPresentation(() {
          if (navigator.mounted && route.isActive) navigator.removeRoute(route);
        }, isCurrent: () => route.isCurrent);
        final result = await Future.any([
          navigator.push(route),
          disposed.future,
        ]);
        release();
        return result;
      });
      if (mounted &&
          task.canPresent &&
          selected != null &&
          widget.items.any((item) => item.id == selected)) {
        widget.onSelected(selected);
      }
    } on SelectionCancelled {
      // A selection belongs to the original page and window.
    } catch (error, stack) {
      Log.error('Discovery picker', error, stack);
    } finally {
      if (mounted && identical(_task, task)) setState(() => _task = null);
    }
  }

  @override
  void dispose() {
    _task?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final selected = widget.items
        .where((item) => item.id == widget.current)
        .firstOrNull;
    final label = selected?.title ?? widget.emptyLabel ?? widget.title;
    if (widget.compact) {
      return Semantics(
        expanded: _task != null,
        child: IconButton(
          tooltip: widget.title,
          constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
          onPressed: widget.items.isEmpty ? null : _open,
          icon: const Icon(Icons.expand_more),
        ),
      );
    }
    return Semantics(
      button: true,
      expanded: _task != null,
      enabled: widget.items.isNotEmpty,
      label: '${widget.title}: $label',
      onTap: widget.items.isEmpty ? null : _open,
      excludeSemantics: true,
      child: Tooltip(
        message: widget.title,
        child: ClickInkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: widget.items.isEmpty ? null : _open,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  if (widget.items.isNotEmpty) ...[
                    const SizedBox(width: 4),
                    const Icon(Icons.expand_more, size: 20),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _DiscoveryPickerRoute extends PopupRoute<String> {
  _DiscoveryPickerRoute({
    required this.anchor,
    required this.title,
    required this.items,
    required this.current,
    required this.themes,
    required this.onDispose,
  });

  final Rect anchor;
  final String title;
  final List<DiscoveryItem> items;
  final String? current;
  final CapturedThemes themes;
  final VoidCallback onDispose;

  @override
  Color get barrierColor => Colors.black38;
  @override
  bool get barrierDismissible => true;
  @override
  String get barrierLabel => 'Close'.tl;
  @override
  Duration get transitionDuration => const Duration(milliseconds: 180);

  @override
  void dispose() {
    onDispose();
    super.dispose();
  }

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    final media = MediaQuery.of(context);
    final narrow = media.size.width < 600;
    final available = math.max(
      0.0,
      media.size.height -
          media.padding.top -
          media.padding.bottom -
          media.viewInsets.bottom,
    );
    final height = math.min(560.0, available * (narrow ? 0.78 : 0.85));
    final width = narrow
        ? media.size.width
        : math.min(400.0, media.size.width - 32);
    final content = themes.wrap(
      Material(
        color: Theme.of(context).colorScheme.surface,
        elevation: 8,
        borderRadius: BorderRadius.circular(narrow ? 20 : 12),
        clipBehavior: Clip.antiAlias,
        child: SizedBox(
          width: width,
          height: height,
          child: DiscoveryPickerList(
            title: title,
            items: items,
            current: current,
          ),
        ),
      ),
    );
    if (narrow) {
      return Padding(
        padding: EdgeInsets.only(bottom: media.viewInsets.bottom),
        child: SafeArea(
          top: false,
          child: Align(alignment: Alignment.bottomCenter, child: content),
        ),
      );
    }
    final left = anchor.left.clamp(
      16.0,
      math.max(16.0, media.size.width - width - 16),
    );
    final preferredTop = anchor.bottom + 8;
    final top = preferredTop.clamp(
      media.padding.top + 8,
      math.max(
        media.padding.top + 8,
        media.size.height -
            media.padding.bottom -
            media.viewInsets.bottom -
            height -
            8,
      ),
    );
    return Stack(
      children: [
        Positioned(left: left.toDouble(), top: top.toDouble(), child: content),
      ],
    );
  }

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (MediaQuery.disableAnimationsOf(context)) return child;
    final curved = animation.drive(CurveTween(curve: Curves.easeOutCubic));
    return FadeTransition(
      opacity: curved,
      child: SlideTransition(
        position: curved.drive(
          Tween(begin: const Offset(0, 0.04), end: Offset.zero),
        ),
        child: child,
      ),
    );
  }
}

class DiscoveryPickerList extends StatefulWidget {
  const DiscoveryPickerList({
    super.key,
    required this.title,
    required this.items,
    required this.current,
  });

  final String title;
  final List<DiscoveryItem> items;
  final String? current;

  @override
  State<DiscoveryPickerList> createState() => _DiscoveryPickerListState();
}

class _DiscoveryPickerListState extends State<DiscoveryPickerList> {
  final _filter = TextEditingController();
  ScrollController? _scroll;
  String _query = '';

  @override
  void dispose() {
    _filter.dispose();
    _scroll?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final items = widget.items.where((item) => item.matches(_query)).toList();
    final hasSubtitle = widget.items.any((item) => item.subtitle != null);
    final scaler = MediaQuery.textScalerOf(context);
    final extent = math.max(
      48.0,
      scaler.scale(16) * 1.5 +
          (hasSubtitle ? scaler.scale(13) * 1.5 + 4 : 0) +
          24,
    );
    _scroll ??= ScrollController(
      initialScrollOffset:
          math.max(
            0,
            widget.items.indexWhere((item) => item.id == widget.current) - 2,
          ) *
          extent,
    );
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            Navigator.of(context).maybePop(),
      },
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.only(
              left: 20,
              right: 8,
              top: 8,
              bottom: 4,
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    widget.title,
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Close'.tl,
                  onPressed: () => Navigator.of(context).maybePop(),
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
          ),
          if (widget.items.length > 8)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
              child: TextField(
                controller: _filter,
                decoration: InputDecoration(
                  hintText: 'Filter pages or sources'.tl,
                  prefixIcon: const Icon(Icons.search),
                  suffixIcon: _query.isEmpty
                      ? null
                      : IconButton(
                          tooltip: 'Clear'.tl,
                          onPressed: () {
                            _filter.clear();
                            if (_scroll!.hasClients) _scroll!.jumpTo(0);
                            setState(() => _query = '');
                          },
                          icon: const Icon(Icons.close),
                        ),
                  filled: true,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: BorderSide.none,
                  ),
                ),
                onChanged: (value) {
                  if (_scroll!.hasClients) _scroll!.jumpTo(0);
                  setState(() => _query = value);
                },
                onSubmitted: (_) {
                  if (items.length == 1) {
                    Navigator.of(context).pop(items.single.id);
                  }
                },
              ),
            ),
          const Divider(height: 1),
          Expanded(
            child: items.isEmpty
                ? Center(child: Text('No matching pages or sources'.tl))
                : ListView.builder(
                    controller: _scroll,
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    itemExtent: extent,
                    itemCount: items.length,
                    itemBuilder: (context, index) {
                      final item = items[index];
                      final selected = item.id == widget.current;
                      return Semantics(
                        selected: selected,
                        child: Material(
                          color: selected
                              ? context.colorScheme.secondaryContainer
                              : Colors.transparent,
                          child: ClickInkWell(
                            autofocus: selected,
                            onTap: () => Navigator.of(context).pop(item.id),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 20,
                                vertical: 8,
                              ),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      children: [
                                        Text(
                                          item.title,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 16,
                                            fontWeight: selected
                                                ? FontWeight.w600
                                                : FontWeight.w400,
                                          ),
                                        ),
                                        if (item.subtitle
                                            case final subtitle?) ...[
                                          const SizedBox(height: 4),
                                          Text(
                                            subtitle,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontSize: 13,
                                              color: context
                                                  .colorScheme
                                                  .onSurfaceVariant,
                                            ),
                                          ),
                                        ],
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  SizedBox(
                                    width: 24,
                                    child: selected
                                        ? const Icon(Icons.check, size: 20)
                                        : null,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

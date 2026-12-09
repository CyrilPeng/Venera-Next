import 'dart:async';

import 'package:flutter/material.dart';
import 'package:venera_next/components/tv_navigation.dart';
import 'package:venera_next/components/window_selection_task.dart';
import 'package:venera_next/foundation/context.dart';
import 'package:venera_next/foundation/js_engine.dart';
import 'package:venera_next/foundation/log.dart';
import 'package:venera_next/foundation/selection_operation.dart';
import 'package:venera_next/foundation/translations.dart';
import 'package:venera_next/network/request_scope.dart';

import 'comic_source_manager.dart';
import 'source.dart';
import 'source_tool.dart';
import 'source_tool_calendar.dart';
import 'source_translation.dart';

final _openTools = Expando<Set<String>>();

Future<void> openSourceTool(
  BuildContext context,
  ComicSourceManager manager,
  ComicSource source,
  String key,
) async {
  final owner = WindowSelectionTask(context);
  if (!owner.canPresent ||
      manager.isClosing ||
      !identical(manager.find(source.key), source)) {
    return;
  }

  // Keep the entry occupied until accepted work settles, even after Back.
  final entries = _openTools[source] ??= {};
  if (!entries.add(key)) {
    context.showMessage(
      message: 'Still finishing the previous tool request'.tl,
    );
    return;
  }
  try {
    final callbacks = source.createSettingsCallbackScope();
    try {
      final tool = source.readTool(key, callbacks);
      if (tool == null) throw const FormatException('Unavailable source tool');
      final session = _ToolSession(manager, source);
      try {
        await context.to<void>(
          () => _SourceToolPage(tool: tool, session: session),
        );
      } finally {
        await session.close();
      }
    } finally {
      callbacks.dispose();
    }
  } catch (error, stack) {
    _reportToolFailure(error, stack);
    owner.presentationContext?.showMessage(
      message: 'Could not open this source tool'.tl,
    );
  } finally {
    entries.remove(key);
  }
}

class _ToolSession {
  _ToolSession(this.manager, this.source)
    : _accountRevision = source.accountRevision;

  final ComicSourceManager manager;
  final ComicSource source;
  final int _accountRevision;
  RequestScope? _request;
  Future<void>? _settled;
  bool _closed = false;

  bool get isCurrent =>
      !_closed &&
      !manager.isClosing &&
      identical(manager.find(source.key), source) &&
      source.accountRevision == _accountRevision;

  void cancel() => _request?.cancel();

  Future<void> close() async {
    _closed = true;
    cancel();
    await _settled;
  }

  Future<T> run<T>(BuildContext context, Future<T> Function() invoke) {
    final task = WindowSelectionTask(context);
    final request = _request = RequestScope(
      timeout: const Duration(seconds: 45),
      bypassCache: true,
    );
    final work = task
        .run((operation) async {
          if (!isCurrent) throw const SelectionCancelled();
          final result = await request.runToCompletion(invoke);
          operation.checkActive();
          if (!isCurrent) throw const SelectionCancelled();
          return result;
        })
        .whenComplete(() {
          request.dispose();
          _request = null;
        });
    _settled = work.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return work;
  }
}

void _reportToolFailure(Object error, StackTrace stack) {
  // JS exceptions can include request URLs or login data.
  final detail = error is FormatException ? error.message : error.runtimeType;
  Log.error('Source tool', detail, stack);
}

class _SourceToolPage extends StatefulWidget {
  const _SourceToolPage({required this.tool, required this.session});

  final SourceTool tool;
  final _ToolSession session;

  @override
  State<_SourceToolPage> createState() => _SourceToolPageState();
}

class _SourceToolPageState extends State<_SourceToolPage> {
  SourceToolData? _data;
  bool _busy = false;
  String? _message;
  String? _error;

  bool get _canUpdate => mounted && widget.session.isCurrent;

  @override
  void initState() {
    super.initState();
    widget.session.manager.addListener(_sourceChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_run(_load));
    });
  }

  @override
  void dispose() {
    widget.session.manager.removeListener(_sourceChanged);
    widget.session.cancel();
    super.dispose();
  }

  void _sourceChanged() {
    if (widget.session.isCurrent) return;
    widget.session.cancel();
    if (mounted) setState(() {});
  }

  Future<void> _run(Future<void> Function() work) async {
    if (!_canUpdate || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await work();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _fail(Object error, StackTrace stack, String message) {
    if (error is! SelectionCancelled &&
        error is! RequestCancelled &&
        error is! JsDisposedError) {
      _reportToolFailure(error, stack);
    }
    if (_canUpdate) setState(() => _error = message);
  }

  Future<void> _load() async {
    try {
      final data = await widget.session.run(context, widget.tool.load);
      if (_canUpdate) setState(() => _data = data);
    } catch (error, stack) {
      _fail(
        error,
        stack,
        _message == null
            ? 'Could not load tool data'
            : 'Could not refresh the result',
      );
    }
  }

  Future<void> _act(SourceToolAction action) async {
    if (_error != null ||
        !action.enabled ||
        _data?.actions.contains(action) != true) {
      return;
    }
    await _run(() async {
      setState(() => _message = null);
      try {
        final result = await widget.session.run(
          context,
          () => widget.tool.act(action.id),
        );
        if (!_canUpdate) return;
        setState(() {
          _message = result.message ?? 'Action completed'.tl;
          if (result.data != null) _data = result.data;
        });
        if (result.data == null) await _load();
      } catch (error, stack) {
        _fail(
          error,
          stack,
          'Could not confirm the action. Refresh before trying again.',
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final session = widget.session;
    final current = session.isCurrent;
    final theme = Theme.of(context);
    final data = current ? _data : null;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.tool.title.ts(session.source.key),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          TvFocusOutline(
            child: IconButton(
              tooltip: 'Refresh'.tl,
              icon: const Icon(Icons.refresh),
              onPressed: current && !_busy
                  ? () => unawaited(_run(_load))
                  : null,
            ),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
              children: [
                Text(session.source.name, style: theme.textTheme.titleSmall),
                if (!current)
                  _status(
                    'The source or account changed. Reopen this tool.'.tl,
                  ),
                if (current) ...[
                  if (_message != null) _status(_message!),
                  if (_error != null)
                    _status(_error!.tl, color: theme.colorScheme.error),
                  if (_busy)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: LinearProgressIndicator(
                        semanticsLabel: 'Loading'.tl,
                      ),
                    ),
                  if (_error != null)
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: TvFocusOutline(
                        child: OutlinedButton(
                          onPressed: _busy
                              ? null
                              : () => unawaited(_run(_load)),
                          child: Text('Retry'.tl),
                        ),
                      ),
                    ),
                ],
                if (data != null) ..._content(data),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _status(String text, {Color? color}) => Padding(
    padding: const EdgeInsets.only(top: 8, bottom: 4),
    child: Semantics(
      liveRegion: true,
      child: Text(text, style: TextStyle(color: color)),
    ),
  );

  Iterable<Widget> _content(SourceToolData data) sync* {
    if (data.actions.isNotEmpty) {
      yield Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final (index, action) in data.actions.indexed)
              _actionButton(action, primary: index == 0),
          ],
        ),
      );
    }
    if (data.profile != null || data.fields.isNotEmpty) {
      yield _section([
        if (data.profile case final SourceToolProfile profile)
          _ToolProfile(profile),
        for (final field in data.fields) _ToolRow(field),
      ]);
    }
    if (data.calendar case final SourceToolCalendar calendar) {
      yield _section([SourceToolMonth(calendar)]);
    }
    if (data.list case final SourceToolList list) {
      yield _section([
        Semantics(
          header: true,
          child: Text(
            list.title,
            style: Theme.of(context).textTheme.titleMedium,
          ),
        ),
        if (list.items.isEmpty) Text('No data'.tl),
        for (final row in list.items) _ToolRow(row),
      ]);
    }
  }

  Widget _actionButton(SourceToolAction action, {required bool primary}) {
    final onPressed = _busy || _error != null || !action.enabled
        ? null
        : () => unawaited(_act(action));
    final label = Text(action.label, textAlign: TextAlign.center);
    return TvFocusOutline(
      key: ValueKey(action.id),
      child: primary
          ? FilledButton(onPressed: onPressed, child: label)
          : OutlinedButton(onPressed: onPressed, child: label),
    );
  }

  Widget _section(List<Widget> children) => Padding(
    padding: const EdgeInsets.only(top: 16),
    child: DecoratedBox(
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: children,
        ),
      ),
    ),
  );
}

class _ToolProfile extends StatelessWidget {
  const _ToolProfile(this.profile);
  final SourceToolProfile profile;

  @override
  Widget build(BuildContext context) {
    final fallback = Icon(
      Icons.account_circle_outlined,
      size: 40,
      color: Theme.of(context).colorScheme.onSurfaceVariant,
    );
    final avatar = profile.avatar;
    return Row(
      children: [
        ExcludeSemantics(
          child: avatar == null
              ? fallback
              : ClipOval(
                  child: Image.network(
                    avatar.toString(),
                    width: 40,
                    height: 40,
                    cacheWidth: 128,
                    fit: BoxFit.cover,
                    errorBuilder: (_, _, _) => fallback,
                    frameBuilder: (_, child, frame, sync) =>
                        frame != null || sync ? child : fallback,
                  ),
                ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Semantics(
            header: true,
            child: Text(
              profile.name,
              style: Theme.of(context).textTheme.titleLarge,
            ),
          ),
        ),
      ],
    );
  }
}

class _ToolRow extends StatelessWidget {
  const _ToolRow(this.row);
  final SourceToolRow row;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final text = MergeSemantics(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(row.label, style: theme.textTheme.labelLarge),
          Text(row.value, style: theme.textTheme.bodyLarge),
          if (row.detail case final String detail)
            Text(
              detail,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
        ],
      ),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: TvNavigation.enabledOf(context)
          ? TvFocusOutline(child: Focus(child: text))
          : text,
    );
  }
}

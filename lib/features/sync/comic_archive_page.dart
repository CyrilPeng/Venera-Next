import 'dart:async';

import 'package:flutter/material.dart';
import 'package:venera_next/components/appbar.dart';
import 'package:venera_next/components/loading.dart';
import 'package:venera_next/components/message.dart';
import 'package:venera_next/components/scroll.dart';
import 'package:venera_next/features/sync/comic_backup.dart';
import 'package:venera_next/features/sync/comic_archive_transfer_dialog.dart';
import 'package:venera_next/foundation/context.dart';
import 'package:venera_next/foundation/file_system.dart';
import 'package:venera_next/foundation/translations.dart';
import 'package:venera_next/foundation/widget_utils.dart';

class ComicArchivePage extends StatefulWidget {
  const ComicArchivePage({super.key, this.manager});

  final ComicBackupManager? manager;

  @override
  State<ComicArchivePage> createState() => _ComicArchivePageState();
}

class _ComicArchivePageState extends State<ComicArchivePage> {
  List<BackupFile> files = [];
  final selected = <BackupFile>{};
  final _scroll = ScrollController();
  final _hint = OverlayPortalController();
  Timer? _hintTimer;
  String _hintText = '';
  Offset _hintTarget = Offset.zero;
  final _search = TextEditingController();
  bool _searching = false;
  String _query = '';
  List<BackupFile> _visible = const [];
  bool isLoading = true;
  bool isWorking = false;
  String? error;
  ComicArchiveListing? _listing;
  int _refreshGeneration = 0;

  bool _matches(BackupFile file) => file.name.toLowerCase().contains(_query);

  void _filter() {
    _hideHint();
    _visible = _query.isEmpty ? files : files.where(_matches).toList();
  }

  void _setQuery(String value, {bool close = false}) {
    if (value.isEmpty && _search.text.isNotEmpty) _search.clear();
    final query = value.trim().toLowerCase();
    if (query != _query && _scroll.hasClients) _scroll.jumpTo(0);
    setState(() {
      _searching = !close;
      _query = query;
      _filter();
    });
  }

  @override
  void dispose() {
    _hintTimer?.cancel();
    _search.dispose();
    _scroll.dispose();
    super.dispose();
  }

  ComicBackupManager get _manager =>
      widget.manager ?? ComicBackupManager.instance;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_hideHint);
    _listing = _manager.cachedListing();
    files = _listing?.files ?? [];
    _filter();
    refresh();
  }

  Future<void> refresh() async {
    final generation = ++_refreshGeneration;
    setState(() {
      isLoading = true;
      error = null;
      if (_listing != null && !_manager.isListingCurrent(_listing!)) {
        _listing = null;
        files = [];
        _filter();
        selected.clear();
      }
    });
    final result = await _manager.refreshListing();
    if (!mounted || generation != _refreshGeneration) return;
    setState(() {
      isLoading = false;
      if (_listing != null && !_manager.isListingCurrent(_listing!)) {
        _listing = null;
        files = [];
        selected.clear();
      }
      if (result.error) {
        error = result.errorMessage?.tl;
      } else {
        _listing = result.data;
        files = _listing!.files;
        final available = files.toSet();
        selected.removeWhere((file) => !available.contains(file));
      }
      _filter();
    });
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_searching,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _searching) _setQuery('', close: true);
      },
      child: Scaffold(
        appBar: Appbar(
          title: _searching
              ? TextField(
                  controller: _search,
                  autofocus: true,
                  textInputAction: TextInputAction.search,
                  onChanged: _setQuery,
                  decoration: InputDecoration(
                    hintText: 'Search filenames'.tl,
                    border: InputBorder.none,
                    isDense: true,
                  ),
                )
              : Text("Comic Archive".tl),
          actions: [
            IconButton(
              tooltip: _searching ? 'Clear search'.tl : 'Search'.tl,
              icon: Icon(_searching ? Icons.close : Icons.search),
              onPressed: isWorking
                  ? null
                  : () => _setQuery(
                      '',
                      close: _searching && _search.text.isEmpty,
                    ),
            ),
            IconButton(
              tooltip: isLoading ? 'Updating archive list'.tl : 'Refresh'.tl,
              onPressed: isLoading || isWorking ? null : refresh,
              icon: isLoading && _listing != null
                  ? const SizedBox.square(
                      dimension: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.refresh),
            ),
          ],
        ),
        body: Column(
          children: [
            SizedBox(
              height: 2,
              child: isLoading && _listing != null
                  ? const LinearProgressIndicator(minHeight: 2)
                  : null,
            ),
            Expanded(child: SafeArea(top: false, child: buildBody())),
          ],
        ),
        // The keyboard can cover the actions instead of squeezing out the list.
        bottomNavigationBar: selected.isNotEmpty ? buildActions() : null,
      ),
    );
  }

  Widget buildBody() {
    if (isLoading && _listing == null) {
      return const ListLoadingIndicator().toCenter();
    }
    if (error != null && _listing == null) {
      return Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(error!, textAlign: TextAlign.center),
              const SizedBox(height: 12),
              FilledButton(onPressed: refresh, child: Text("Retry".tl)),
            ],
          ),
        ),
      );
    }
    final hasRefreshError = error != null && _listing != null;
    final empty = files.isEmpty
        ? 'No archive files'.tl
        : 'No matching files'.tl;
    if (_visible.isEmpty && !hasRefreshError) {
      return Center(child: Text(empty));
    }
    return OverlayPortal(
      controller: _hint,
      overlayChildBuilder: _buildHint,
      child: AppScrollBar(
        controller: _scroll,
        child: ScrollConfiguration(
          behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
          child: CustomScrollView(
            controller: _scroll,
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            slivers: [
              if (hasRefreshError) SliverToBoxAdapter(child: _refreshError()),
              if (_visible.isEmpty)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(empty, textAlign: TextAlign.center),
                  ),
                )
              else ...[
                // Keep thumb jumps independent of the number of skipped rows.
                if (_visible.length > 1)
                  SliverPadding(
                    padding: const EdgeInsets.only(right: 16),
                    sliver: SliverPrototypeExtentList(
                      prototypeItem: const ListTile(
                        isThreeLine: true,
                        title: Text('M\nM'),
                        subtitle: Text('M'),
                      ),
                      delegate: SliverChildBuilderDelegate(
                        (context, index) => _fileRow(_visible[index]),
                        childCount: _visible.length - 1,
                      ),
                    ),
                  ),
                // The last row can wrap freely without shifting any later rows.
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.only(right: 16, bottom: 8),
                    child: _fileRow(_visible.last, titleLines: null),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  void _hideHint() {
    _hintTimer?.cancel();
    if (_hint.isShowing) _hint.hide();
  }

  void _showHint(Offset position, String message, {bool hover = false}) {
    _hideHint();
    void show() {
      if (!_scroll.hasClients || _scroll.position.isScrollingNotifier.value) {
        return;
      }
      final overlay =
          Overlay.of(context).context.findRenderObject() as RenderBox;
      _hintTarget = overlay.globalToLocal(position);
      _hintText = message;
      _hint.show();
      if (!hover) _hintTimer = Timer(const Duration(seconds: 2), _hideHint);
    }

    if (hover) {
      _hintTimer = Timer(const Duration(milliseconds: 450), show);
    } else {
      show();
    }
  }

  // Ignore the entire overlay, including the background and positioning box.
  // Tooltip's own hover region sits outside its ignorePointer boundary.
  Widget _buildHint(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Positioned.fill(
      bottom: MediaQuery.viewInsetsOf(context).bottom,
      child: IgnorePointer(
        child: ExcludeSemantics(
          child: CustomSingleChildLayout(
            delegate: _ArchiveHintLayout(_hintTarget),
            child: Material(
              color: colors.inverseSurface,
              borderRadius: BorderRadius.circular(6),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
                child: Text(
                  _hintText,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: colors.onInverseSurface,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _fileRow(BackupFile file, {int? titleLines = 2}) {
    final details =
        '${bytesToReadableString(file.size)} · ${_formatTime(file.modified)}';
    final message = '${file.name}\n$details';
    return MouseRegion(
      onEnter: (event) => _showHint(event.position, message, hover: true),
      onHover: (event) {
        if (!_hint.isShowing && _hintTimer?.isActive != true) {
          _showHint(event.position, message, hover: true);
        }
      },
      onExit: (_) => _hideHint(),
      child: GestureDetector(
        excludeFromSemantics: true,
        onLongPressStart: (event) => _showHint(event.globalPosition, message),
        child: CheckboxListTile(
          value: selected.contains(file),
          onChanged: isWorking
              ? null
              : (value) {
                  _hideHint();
                  if (_searching) FocusScope.of(context).unfocus();
                  setState(() {
                    if (value == true) {
                      selected.add(file);
                    } else {
                      selected.remove(file);
                    }
                  });
                },
          title: Text(
            file.name,
            maxLines: titleLines,
            overflow: titleLines == null
                ? TextOverflow.visible
                : TextOverflow.ellipsis,
          ),
          subtitle: Text(details, maxLines: 1, overflow: TextOverflow.ellipsis),
        ),
      ),
    );
  }

  Widget _refreshError() {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      liveRegion: true,
      child: MaterialBanner(
        backgroundColor: scheme.errorContainer,
        leading: Icon(Icons.sync_problem, color: scheme.onErrorContainer),
        contentTextStyle: Theme.of(
          context,
        ).textTheme.bodyMedium?.copyWith(color: scheme.onErrorContainer),
        forceActionsBelow: true,
        content: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Refresh failed. Showing the last loaded archive list.'.tl),
            const SizedBox(height: 8),
            Text(error!),
          ],
        ),
        actions: [
          TextButton(
            onPressed: isLoading || isWorking ? null : refresh,
            child: Text('Retry'.tl),
          ),
        ],
      ),
    );
  }

  Widget buildActions() {
    final hidden = _query.isEmpty
        ? 0
        : selected.length - selected.where(_matches).length;
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (hidden > 0)
              TextButton.icon(
                onPressed: isWorking ? null : () => _setQuery('', close: true),
                icon: const Icon(Icons.filter_alt_off_outlined),
                label: Text(
                  'Selected: @count (@hidden hidden) · Clear filter'.tlParams({
                    'count': selected.length,
                    'hidden': hidden,
                  }),
                ),
              )
            else ...[
              Text(
                'Selected files: @count'.tlParams({'count': selected.length}),
              ),
              const SizedBox(height: 4),
              Row(
                children: [
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: isWorking ? null : restoreSelected,
                      icon: const Icon(Icons.download),
                      label: Text("Download and Import".tl),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: isWorking ? null : deleteSelected,
                      icon: const Icon(Icons.delete_outline),
                      label: Text("Delete".tl),
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Future<void> restoreSelected() async {
    final targets = selected.toList();
    final listing = _listing;
    if (targets.isEmpty || isWorking || listing == null) return;
    setState(() => isWorking = true);
    try {
      await showComicArchiveTransferDialog(
        context,
        title: 'Download and Import'.tl,
        batch: _manager.createRestoreBatch(targets, listing: listing),
      );
      if (mounted) setState(selected.clear);
    } finally {
      if (mounted) setState(() => isWorking = false);
    }
  }

  Future<void> deleteSelected() async {
    final targets = selected.toList();
    final listing = _listing;
    if (targets.isEmpty || isWorking || listing == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => ContentDialog(
        title: "Delete".tl,
        content: Text(
          "Delete selected archive files?".tl,
        ).paddingHorizontal(16),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text("Cancel".tl),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text("Confirm".tl),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    if (!_manager.isListingCurrent(listing)) {
      context.showMessage(
        message: 'WebDAV archive configuration changed. Please refresh.'.tl,
      );
      await refresh();
      return;
    }
    final available = files.toSet();
    if (targets.any((file) => !available.contains(file))) {
      context.showMessage(
        message: 'Selected archive files changed. Please select them again.'.tl,
      );
      return;
    }
    final result = await showArchiveProgressDialog(
      title: "Delete".tl,
      total: targets.length,
      task: (onProgress, isCancelled) async {
        var success = 0;
        var failed = 0;
        final errors = <String>[];
        for (var i = 0; i < targets.length; i++) {
          if (isCancelled()) break;
          final file = targets[i];
          onProgress(i + 1, targets.length, file.name);
          final result = await _manager.deleteBackup(file, listing: listing);
          if (result.error) {
            failed++;
            errors.add('${file.name}: ${result.errorMessage}');
          } else {
            success++;
          }
        }
        return BackupResult(
          success: success,
          skipped: 0,
          failed: failed,
          errors: errors,
        );
      },
    );
    if (!mounted || result == null) return;
    context.showMessage(
      message: 'Deleted: @a, Failed: @b'.tlParams({
        'a': result.success,
        'b': result.failed,
      }),
    );
    await refresh();
  }

  Future<BackupResult?> showArchiveProgressDialog({
    required String title,
    required int total,
    required Future<BackupResult> Function(
      void Function(int current, int total, String currentTitle) onProgress,
      bool Function() isCancelled,
    )
    task,
  }) async {
    var current = 0;
    var currentTitle = "";
    var cancelled = false;
    var started = false;
    BackupResult? result;
    setState(() {
      isWorking = true;
    });
    await showDialog(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (context, setState) {
            if (!started) {
              started = true;
              Future.microtask(() async {
                final taskResult = await task((progress, totalCount, title) {
                  if (!context.mounted) return;
                  setState(() {
                    current = progress;
                    currentTitle = title;
                  });
                }, () => cancelled);
                if (!context.mounted) return;
                result = taskResult;
                Navigator.of(dialogContext).pop();
              });
            }
            return ContentDialog(
              title: title,
              content: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  LinearProgressIndicator(
                    value: total > 0 ? current / total : null,
                  ),
                  const SizedBox(height: 16),
                  Text("$current / $total"),
                  if (currentTitle.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Text(currentTitle, overflow: TextOverflow.ellipsis),
                  ],
                ],
              ).paddingHorizontal(16),
              actions: [
                TextButton(
                  onPressed: () {
                    setState(() {
                      cancelled = true;
                    });
                  },
                  child: Text("Cancel".tl),
                ),
              ],
            );
          },
        );
      },
    );
    if (mounted) {
      setState(() {
        isWorking = false;
      });
    }
    return result;
  }

  static String _formatTime(DateTime time) {
    String twoDigits(int value) => value.toString().padLeft(2, '0');
    return '${time.year}-${twoDigits(time.month)}-${twoDigits(time.day)} '
        '${twoDigits(time.hour)}:${twoDigits(time.minute)}';
  }
}

class _ArchiveHintLayout extends SingleChildLayoutDelegate {
  const _ArchiveHintLayout(this.target);

  final Offset target;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      constraints
          .loosen()
          .deflate(const EdgeInsets.all(12))
          .enforce(const BoxConstraints(maxWidth: 480));

  @override
  Offset getPositionForChild(Size size, Size childSize) => positionDependentBox(
    size: size,
    childSize: childSize,
    target: target,
    verticalOffset: 24,
    preferBelow: true,
  );

  @override
  bool shouldRelayout(_ArchiveHintLayout oldDelegate) =>
      oldDelegate.target != target;
}

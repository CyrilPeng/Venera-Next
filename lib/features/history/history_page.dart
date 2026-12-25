import 'package:venera_next/features/favorites/favorites_scope.dart';
import 'package:venera_next/features/history/history_scope.dart';
import 'dart:async';
import 'package:venera_next/foundation/log.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:venera_next/components/appbar.dart';
import 'package:venera_next/components/button.dart';
import 'package:venera_next/components/flyout.dart';
import 'package:venera_next/components/menu.dart';
import 'package:venera_next/components/message.dart';
import 'package:venera_next/components/scroll.dart';
import 'package:venera_next/components/window_selection_task.dart';
import 'package:venera_next/features/comic_widgets/comic_widgets.dart';
import 'package:venera_next/features/comic_source/comic_source.dart';
import 'package:venera_next/foundation/appdata.dart';
import 'package:venera_next/foundation/application_preferences.dart';
import 'package:venera_next/foundation/global_preference_store.dart';
import 'package:venera_next/foundation/context.dart';
import 'package:venera_next/features/history/history.dart';
import 'package:venera_next/foundation/translations.dart';

class HistoryPage extends StatelessWidget {
  const HistoryPage({super.key, this.manager});

  final HistoryManager? manager;

  @override
  Widget build(BuildContext context) {
    final owner =
        manager ??
        context.dependOnInheritedWidgetOfExactType<HistoryScope>()?.manager ??
        HistoryManager();
    return _HistoryView(key: ObjectKey(owner), manager: owner);
  }
}

class _HistoryView extends StatefulWidget {
  const _HistoryView({super.key, required this.manager});

  final HistoryManager manager;

  @override
  State<_HistoryView> createState() => _HistoryPageState();
}

class _HistoryPageState extends State<_HistoryView> {
  HistoryManager get _manager => widget.manager;
  late int _generation;

  int? _readGalleryColumns() {
    final store = GlobalPreferenceStore(appdata.settings);
    return store.read(HistoryPreferences.displayMode) == 'gallery'
        ? store.read(HistoryPreferences.galleryColumns)
        : null;
  }

  late int? _galleryColumns = _readGalleryColumns();

  @override
  void initState() {
    super.initState();
    _generation = _manager.connectionGeneration;
    _manager.addListener(onUpdate);
    appdata.settings.addListener(_onSettingsChanged);
  }

  @override
  void dispose() {
    _manager.removeListener(onUpdate);
    appdata.settings.removeListener(_onSettingsChanged);
    _cancelRefresh?.call();
    super.dispose();
  }

  void onUpdate() {
    setState(() {
      if (_generation != _manager.connectionGeneration) {
        _generation = _manager.connectionGeneration;
        _clearSelection();
      }
      comics = _manager.getAll();
      _updateVisibility(
        comicsVisibleByKeyword(comics, ComicKeywordScope.personal),
      );
    });
  }

  void _onSettingsChanged() {
    final next = comicsVisibleByKeyword(comics, ComicKeywordScope.personal);
    final columns = _readGalleryColumns();
    final changed = !listEquals(next, _visibleComics);
    if (!changed && columns == _galleryColumns) return;
    setState(() {
      _galleryColumns = columns;
      if (changed) _updateVisibility(next);
    });
  }

  void _updateVisibility(List<History> next) {
    _visibleComics = next;
    if (selectedComics.isEmpty) return;
    selectedComics = {
      for (final comic in next)
        if (selectedComics.containsKey(comic)) comic: true,
    };
    if (selectedComics.isEmpty) multiSelectMode = false;
  }

  late var comics = _manager.getAll();
  late var _visibleComics = comicsVisibleByKeyword(
    comics,
    ComicKeywordScope.personal,
  );
  final controller = FlyoutController();

  bool multiSelectMode = false;
  bool _addingFavorites = false;
  Map<History, bool> selectedComics = {};

  void _clearSelection() {
    multiSelectMode = false;
    selectedComics = {};
  }

  void selectAll() {
    setState(() {
      selectedComics = {for (final comic in _visibleComics) comic: true};
    });
  }

  void deSelect() {
    setState(() {
      selectedComics = {};
    });
  }

  void invertSelection() {
    setState(() {
      selectedComics = {
        for (final comic in _visibleComics)
          if (!selectedComics.containsKey(comic)) comic: true,
      };
    });
  }

  void _toggleSelection(History comic) {
    if (!multiSelectMode || !_visibleComics.contains(comic)) return;
    setState(() {
      selectedComics = Map.of(selectedComics);
      if (selectedComics.remove(comic) == null) selectedComics[comic] = true;
      if (selectedComics.isEmpty) multiSelectMode = false;
    });
  }

  Future<void> _favoriteSelection(Map<History, bool> selection) async {
    if (!mounted || selection.isEmpty || _addingFavorites) return;
    final owner = WindowSelectionTask(context);
    bool isCurrent() =>
        mounted &&
        multiSelectMode &&
        identical(selectedComics, selection) &&
        _manager.connectionGeneration == _generation;
    if (!owner.canPresent || !isCurrent()) return;
    setState(() => _addingFavorites = true);
    try {
      await addComicsToFavorites(
        context,
        selection.keys.toList(),
        isCurrent: isCurrent,
        onAdded: () {
          if (isCurrent() && owner.canPresent) setState(_clearSelection);
        },
      );
    } catch (error, stack) {
      Log.error('Add history favorites', error, stack);
      if (mounted && isCurrent() && owner.canPresent) {
        context.showMessage(message: 'Error'.tl);
      }
    } finally {
      if (mounted) setState(() => _addingFavorites = false);
    }
  }

  void _removeHistory(History comic) => _manager.remove(comic.id, comic.type);

  void _deleteSelection(Map<History, bool> selection) {
    if (!mounted || !identical(selection, selectedComics)) return;
    setState(_clearSelection);
    for (final comic in selection.keys) {
      _removeHistory(comic);
    }
  }

  final _refreshing = <(String, int)>{};
  bool _refreshingAll = false;
  VoidCallback? _cancelRefresh;

  void _refreshHistory(History comic) async {
    final identity = (comic.id, comic.type.value);
    if (_refreshingAll || !_refreshing.add(identity)) return;
    try {
      final result = await _manager.refreshHistoryInfo(comic);
      if (mounted) {
        context.showMessage(
          message: result ? 'Refresh Success'.tl : 'Refresh Failed'.tl,
        );
      }
    } catch (error, stack) {
      Log.error('Refresh history', error, stack);
      if (mounted) context.showMessage(message: error.toString());
    } finally {
      _refreshing.remove(identity);
    }
  }

  void _refreshAllHistories() async {
    if (_refreshingAll || _refreshing.isNotEmpty) return;
    _refreshingAll = true;
    var cancelled = false;
    StreamIterator<RefreshProgress>? iterator;
    void cancel() {
      cancelled = true;
      unawaited(iterator?.cancel() ?? Future<void>.value());
    }

    _cancelRefresh = cancel;
    final loading = showLoadingDialog(
      context,
      withProgress: true,
      cancelButtonText: 'Cancel'.tl,
      onCancel: cancel,
      message: 'Refreshing Histories'.tl,
    );
    try {
      iterator = StreamIterator(_manager.refreshAllHistoriesStream());
      var success = 0;
      var failed = 0;
      var skipped = 0;
      while (await iterator.moveNext()) {
        if (cancelled || !mounted) return;
        final progress = iterator.current;
        if (progress.total > 0) {
          loading.setProgress(progress.current / progress.total);
        }
        success = progress.success;
        failed = progress.failed;
        skipped = progress.skipped;
      }
      if (mounted && !cancelled) {
        context.showMessage(
          message:
              'Refresh Completed: Success @success, Failed @failed, Skipped @skipped'
                  .tlParams({
                    'success': success,
                    'failed': failed,
                    'skipped': skipped,
                  }),
        );
      }
    } catch (error, stack) {
      Log.error('Refresh histories', error, stack);
      if (mounted && !cancelled) context.showMessage(message: error.toString());
    } finally {
      try {
        await iterator?.cancel();
      } finally {
        loading.close();
        _cancelRefresh = null;
        _refreshingAll = false;
      }
    }
  }

  List<Widget> _selectionActions(bool compact) {
    final selection = selectedComics;
    return [
      IconButton(
        icon: const Icon(Icons.select_all),
        tooltip: 'Select All'.tl,
        onPressed: _visibleComics.isEmpty ? null : selectAll,
      ),
      if (!compact) ...[
        IconButton(
          icon: const Icon(Icons.deselect),
          tooltip: 'Deselect'.tl,
          onPressed: deSelect,
        ),
        IconButton(
          icon: const Icon(Icons.flip),
          tooltip: 'Invert Selection'.tl,
          onPressed: invertSelection,
        ),
      ],
      IconButton(
        icon: const Icon(Icons.favorite_border),
        tooltip: 'Add to favorites'.tl,
        onPressed: selection.isEmpty || _addingFavorites
            ? null
            : () => _favoriteSelection(selection),
      ),
      if (compact)
        MenuButton(
          menuIdentity: selection,
          entries: [
            MenuEntry(
              icon: Icons.deselect,
              text: 'Deselect'.tl,
              onClick: deSelect,
            ),
            MenuEntry(
              icon: Icons.flip,
              text: 'Invert Selection'.tl,
              onClick: invertSelection,
            ),
            if (selection.isNotEmpty)
              MenuEntry(
                icon: Icons.delete,
                color: context.colorScheme.error,
                text: 'Delete'.tl,
                onClick: () => _deleteSelection(selection),
              ),
          ],
        )
      else
        IconButton(
          icon: const Icon(Icons.delete),
          tooltip: 'Delete'.tl,
          onPressed: selection.isEmpty
              ? null
              : () => _deleteSelection(selection),
        ),
    ];
  }

  List<Widget> _normalActions(bool compact) {
    void stats() => context.to(() => ReadingStatsPage(manager: _manager));
    return [
      if (!compact) ...[
        IconButton(
          icon: const Icon(Icons.query_stats),
          tooltip: 'Reading statistics'.tl,
          onPressed: stats,
        ),
        IconButton(
          icon: const Icon(Icons.refresh),
          tooltip: 'Refresh All Histories'.tl,
          onPressed: _refreshAllHistories,
        ),
      ],
      const ComicDisplayButton.history(),
      IconButton(
        icon: const Icon(Icons.checklist),
        tooltip: 'Multi-Select'.tl,
        onPressed: () => setState(() => multiSelectMode = true),
      ),
      Flyout(
        controller: controller,
        flyoutBuilder: (context) {
          return FlyoutContent(
            title: 'Clear History'.tl,
            content: Text('Are you sure you want to clear your history?'.tl),
            actions: [
              Button.outlined(
                onPressed: () {
                  _manager.clearUnfavoritedHistory(
                    manager: FavoritesScope.read(context),
                  );
                  context.pop();
                },
                child: Text('Clear Unfavorited'.tl),
              ),
              const SizedBox(width: 4),
              Button.filled(
                color: context.colorScheme.error,
                onPressed: () {
                  _manager.clearHistory();
                  context.pop();
                },
                child: Text('Clear'.tl),
              ),
            ],
          );
        },
        child: compact
            ? MenuButton(
                menuIdentity: (_manager, _generation),
                entries: [
                  MenuEntry(
                    icon: Icons.query_stats,
                    text: 'Reading statistics'.tl,
                    onClick: stats,
                  ),
                  MenuEntry(
                    icon: Icons.refresh,
                    text: 'Refresh All Histories'.tl,
                    onClick: _refreshAllHistories,
                  ),
                  MenuEntry(
                    icon: Icons.clear_all,
                    text: 'Clear History'.tl,
                    onClick: controller.show,
                  ),
                ],
              )
            : IconButton(
                icon: const Icon(Icons.clear_all),
                tooltip: 'Clear History'.tl,
                onPressed: controller.show,
              ),
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !multiSelectMode,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop && multiSelectMode) setState(_clearSelection);
      },
      child: Scaffold(
        body: SmoothCustomScrollView(
          slivers: [
            SliverLayoutBuilder(
              builder: (context, constraints) {
                final compact = constraints.crossAxisExtent < 420;
                return SliverAppbar(
                  leading: IconButton(
                    tooltip: multiSelectMode ? 'Cancel'.tl : 'Back'.tl,
                    onPressed: () {
                      if (multiSelectMode) {
                        setState(_clearSelection);
                      } else {
                        context.pop();
                      }
                    },
                    icon: Icon(
                      multiSelectMode ? Icons.close : Icons.arrow_back,
                    ),
                  ),
                  title: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: AlignmentDirectional.centerStart,
                    child: Text(
                      multiSelectMode
                          ? selectedComics.length.toString()
                          : 'History'.tl,
                    ),
                  ),
                  actions: multiSelectMode
                      ? _selectionActions(compact)
                      : _normalActions(compact),
                );
              },
            ),
            SliverGridComics(
              comics: comics,
              visibleComics: _visibleComics,
              keywordScope: ComicKeywordScope.personal,
              galleryColumns: _galleryColumns,
              galleryProgressBuilder: _galleryColumns == null
                  ? null
                  : (comic) =>
                        (comic as History).progressDescription(compact: true),
              selections: selectedComics,
              showSelectionIndicator: multiSelectMode,
              // The detailed layout already leaves a 24dp gutter after the title.
              selectionIndicatorEndInset: _galleryColumns == null ? 0 : 8,
              onTap: multiSelectMode
                  ? (comic, _) => _toggleSelection(comic as History)
                  : null,
              badgeBuilder: (c) {
                return ComicSource.find(c.sourceKey)?.name;
              },
              menuBuilder: (c) {
                return [
                  MenuEntry(
                    icon: Icons.refresh,
                    text: 'Refresh Info'.tl,
                    onClick: () {
                      _refreshHistory(c as History);
                    },
                  ),
                  MenuEntry(
                    icon: Icons.remove,
                    text: 'Remove'.tl,
                    color: context.colorScheme.error,
                    onClick: () {
                      _removeHistory(c as History);
                    },
                  ),
                ];
              },
            ),
          ],
        ),
      ),
    );
  }
}

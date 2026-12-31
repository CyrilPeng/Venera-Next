import 'dart:async';
import 'dart:collection';
import 'package:venera_next/foundation/application_preferences.dart';
import 'package:venera_next/foundation/global_preference_store.dart';
import 'package:venera_next/foundation/keyword_filter.dart';

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/services.dart';
import 'package:venera_next/components/appbar.dart';
import 'package:venera_next/components/button.dart';
import 'package:venera_next/components/gesture.dart';
import 'package:venera_next/components/layout.dart';
import 'package:venera_next/components/loading.dart';
import 'package:venera_next/components/menu.dart';
import 'package:venera_next/components/message.dart';
import 'package:venera_next/components/scroll.dart';
import 'package:venera_next/features/comic_source/comic_source_api.dart';
import 'package:venera_next/routing/app_navigation.dart';
import 'package:venera_next/foundation/appdata.dart';
import 'package:venera_next/foundation/context.dart';
import 'package:venera_next/foundation/log.dart';
import 'package:venera_next/foundation/res.dart';
import 'package:venera_next/foundation/translations.dart';
import 'package:venera_next/foundation/widget_utils.dart';

import 'comic_tile.dart';
import 'cover_hero_ids.dart';
import 'keyword_hidden_notice.dart';

export 'package:venera_next/foundation/keyword_filter.dart'
    show ComicKeywordScope;

class SliverGridComics extends StatefulWidget {
  const SliverGridComics({
    super.key,
    required this.comics,
    this.visibleComics,
    this.onLastItemBuild,
    this.badgeBuilder,
    this.menuBuilder,
    this.onTap,
    this.onLongPressed,
    this.selections,
    this.showSelectionIndicator = false,
    this.selectionIndicatorEndInset,
    this.useFavoriteDisplaySettings = false,
    this.galleryColumns,
    this.galleryProgressBuilder,
    this.showHiddenCount = true,
    this.keywordScope = ComicKeywordScope.discovery,
  });

  final List<Comic> comics;

  /// A caller-owned filtering result. Its owner refreshes it when metadata or
  /// rules change. Keep [comics] for the hidden count and reason dialog.
  final List<Comic>? visibleComics;

  final Map<Comic, bool>? selections;
  final bool showSelectionIndicator;

  /// Places the check at the trailing edge instead of over the status badges.
  final double? selectionIndicatorEndInset;

  final void Function()? onLastItemBuild;

  final String? Function(Comic)? badgeBuilder;

  final List<MenuEntry> Function(Comic)? menuBuilder;

  final void Function(Comic, int heroID)? onTap;

  final void Function(Comic, int heroID)? onLongPressed;

  final bool useFavoriteDisplaySettings;

  /// A page-specific gallery. Zero chooses automatic columns, null follows
  /// the usual comic display mode.
  final int? galleryColumns;
  final String Function(Comic)? galleryProgressBuilder;
  final bool showHiddenCount;
  final ComicKeywordScope keywordScope;

  @override
  State<SliverGridComics> createState() => _SliverGridComicsState();
}

class _SliverGridComicsState extends State<SliverGridComics> {
  List<Comic> comics = [];
  List<int> heroIDs = [];
  List<Comic> _inputSnapshot = [];
  late var _filter = KeywordFilter.fromSettings(appdata.settings);
  late bool _keywordFilteringEnabled;
  late var _presentation = _readPresentation();
  bool _tickerEnabled = true;
  final _parentRoutes = <ModalRoute<dynamic>>[];

  Object _readPresentation() {
    final preferences = GlobalPreferenceStore(appdata.settings);
    final favorite = comicFavoriteDisplayState();
    return (
      preferences.read(DiscoveryPreferences.comicDisplayMode),
      preferences.read(DiscoveryPreferences.comicTileScale),
      preferences.read(DiscoveryPreferences.showFavoriteStatusOnTile),
      preferences.read(DiscoveryPreferences.showHistoryStatusOnTile),
      preferences.read(DiscoveryPreferences.showDetailedReadingProgress),
      preferences.read(DiscoveryPreferences.showUpdateStatusOnTile),
      preferences.read(FavoritePreferences.onClickFavorite),
      appdata.settings['language'],
      favorite.isGallery,
      favorite.galleryColumns,
    );
  }

  void _refreshComics() {
    _keywordFilteringEnabled = comicKeywordFilteringEnabled(
      appdata.settings,
      widget.keywordScope,
    );
    _inputSnapshot = List.of(widget.visibleComics ?? widget.comics);
    final previousIDs = <(String, String), Queue<int>>{};
    for (var i = 0; i < comics.length; i++) {
      (previousIDs[(comics[i].sourceKey, comics[i].id)] ??= Queue<int>()).add(
        heroIDs[i],
      );
    }
    comics = widget.visibleComics != null
        ? _inputSnapshot
        : comicsVisibleByKeyword(
            _inputSnapshot,
            widget.keywordScope,
            filter: _filter,
          );
    heroIDs = [
      for (final comic in comics)
        switch (previousIDs[(comic.sourceKey, comic.id)]) {
          final ids? when ids.isNotEmpty => ids.removeFirst(),
          _ => ComicCoverHeroIds.allocate(),
        },
    ];
  }

  @override
  void didUpdateWidget(covariant SliverGridComics oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Equality on Comic only compares identity, so replacement metadata must
    // refresh too. Keep a snapshot to detect callers mutating the input list.
    final input = widget.visibleComics ?? widget.comics;
    if (oldWidget.keywordScope != widget.keywordScope ||
        (oldWidget.visibleComics == null) != (widget.visibleComics == null) ||
        input.length != _inputSnapshot.length ||
        Iterable<int>.generate(
          input.length,
        ).any((index) => !identical(input[index], _inputSnapshot[index]))) {
      if (widget.visibleComics == null) {
        _filter = KeywordFilter.fromSettings(appdata.settings);
      }
      _refreshComics();
    }
  }

  @override
  void initState() {
    _refreshComics();
    _presentation = _readPresentation();
    addComicWidgetStateListener(_onComicStatusChanged);
    appdata.settings.addListener(_onSettingsChanged);
    super.initState();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Becoming visible rebuilds the cards with the latest badge state.
    _tickerEnabled = TickerMode.valuesOf(context).enabled;
    _parentRoutes.clear();
    var route = ModalRoute.of(context);
    while (route != null && !_parentRoutes.contains(route)) {
      _parentRoutes.add(route);
      final navigatorContext = route.navigator?.context;
      route = navigatorContext == null ? null : ModalRoute.of(navigatorContext);
    }
  }

  @override
  void dispose() {
    removeComicWidgetStateListener(_onComicStatusChanged);
    appdata.settings.removeListener(_onSettingsChanged);
    super.dispose();
  }

  void _onSettingsChanged() {
    if (!mounted) return;
    final filter = widget.visibleComics == null
        ? KeywordFilter.fromSettings(appdata.settings)
        : _filter;
    final presentation = _readPresentation();
    final rulesChanged = !listEquals(filter.rules, _filter.rules);
    final filteringChanged =
        widget.visibleComics == null &&
        _keywordFilteringEnabled !=
            comicKeywordFilteringEnabled(appdata.settings, widget.keywordScope);
    if (!rulesChanged && !filteringChanged && presentation == _presentation) {
      return;
    }
    setState(() {
      _presentation = presentation;
      if (rulesChanged || filteringChanged) {
        _filter = filter;
        _refreshComics();
      }
    });
  }

  void _onComicStatusChanged() {
    // Favorite/history badges change independently of list membership. The
    // caller supplies replacement metadata through didUpdateWidget.
    if (mounted &&
        _tickerEnabled &&
        _parentRoutes.every((route) => route.isCurrent)) {
      setState(() {});
    }
  }

  void update() {
    if (mounted) setState(_refreshComics);
  }

  @override
  Widget build(BuildContext context) {
    var galleryColumns = widget.galleryColumns;
    var displayMode = galleryColumns == null
        ? null
        : ComicTileDisplayMode.gallery;
    if (widget.useFavoriteDisplaySettings) {
      final favorite = comicFavoriteDisplayState();
      displayMode = favorite.isGallery
          ? ComicTileDisplayMode.gallery
          : ComicTileDisplayMode.detailed;
      galleryColumns = favorite.isGallery ? favorite.galleryColumns : null;
    }
    final grid = _SliverGridComics(
      comics: comics,
      heroIDs: heroIDs,
      selection: widget.selections,
      showSelectionIndicator: widget.showSelectionIndicator,
      selectionIndicatorEndInset: widget.selectionIndicatorEndInset,
      onLastItemBuild: widget.onLastItemBuild,
      badgeBuilder: widget.badgeBuilder,
      menuBuilder: widget.menuBuilder,
      onTap: widget.onTap,
      onLongPressed: widget.onLongPressed,
      onBlocked: update,
      displayMode: displayMode,
      galleryColumns: galleryColumns,
      galleryProgressBuilder: widget.galleryProgressBuilder,
    );
    final hidden = widget.comics.length - comics.length;
    if (!widget.showHiddenCount || hidden == 0) return grid;
    return SliverMainAxisGroup(
      slivers: [
        SliverToBoxAdapter(
          child: KeywordHiddenNotice(
            count: hidden,
            comics: () => mounted ? widget.comics : const [],
          ),
        ),
        grid,
      ],
    );
  }
}

class _SliverGridComics extends StatelessWidget {
  const _SliverGridComics({
    required this.comics,
    required this.heroIDs,
    this.onLastItemBuild,
    this.badgeBuilder,
    this.menuBuilder,
    this.onTap,
    this.onLongPressed,
    this.onBlocked,
    this.selection,
    required this.showSelectionIndicator,
    required this.selectionIndicatorEndInset,
    this.displayMode,
    this.galleryColumns,
    this.galleryProgressBuilder,
  });

  final List<Comic> comics;

  final List<int> heroIDs;

  final Map<Comic, bool>? selection;
  final bool showSelectionIndicator;
  final double? selectionIndicatorEndInset;

  final void Function()? onLastItemBuild;

  final String? Function(Comic)? badgeBuilder;

  final List<MenuEntry> Function(Comic)? menuBuilder;

  final void Function(Comic, int heroID)? onTap;

  final void Function(Comic, int heroID)? onLongPressed;

  final VoidCallback? onBlocked;

  final ComicTileDisplayMode? displayMode;

  final int? galleryColumns;
  final String Function(Comic)? galleryProgressBuilder;

  @override
  Widget build(BuildContext context) {
    return SliverGrid(
      delegate: SliverChildBuilderDelegate((context, index) {
        if (index == comics.length - 1) {
          onLastItemBuild?.call();
        }
        var badge = badgeBuilder?.call(comics[index]);
        var isSelected = selection == null
            ? false
            : selection![comics[index]] ?? false;
        var comic = ComicTile(
          comic: comics[index],
          enableLongPressed: !showSelectionIndicator || onLongPressed != null,
          enableContextMenu: !showSelectionIndicator,
          badge: badge,
          menuOptions: menuBuilder?.call(comics[index]),
          onTap: onTap != null
              ? () => onTap!(comics[index], heroIDs[index])
              : null,
          onLongPressed: onLongPressed != null
              ? () => onLongPressed!(comics[index], heroIDs[index])
              : null,
          onBlocked: onBlocked,
          heroID: heroIDs[index],
          displayMode: displayMode,
          galleryProgress: galleryProgressBuilder?.call(comics[index]),
        );
        if (selection == null) {
          return comic;
        }
        return AnimatedContainer(
          key: ValueKey(heroIDs[index]),
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 150),
          decoration: BoxDecoration(
            color: isSelected
                ? Theme.of(
                    context,
                  ).colorScheme.secondaryContainer.toOpacity(0.72)
                : null,
            borderRadius: BorderRadius.circular(12),
          ),
          margin: const EdgeInsets.all(4),
          child: showSelectionIndicator
              ? Semantics(
                  selected: isSelected,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      comic,
                      PositionedDirectional(
                        start: selectionIndicatorEndInset == null ? 8 : null,
                        end: selectionIndicatorEndInset,
                        top: 8,
                        child: IgnorePointer(
                          child: ExcludeSemantics(
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: context.colorScheme.surface,
                              ),
                              child: Icon(
                                isSelected
                                    ? Icons.check_circle
                                    : Icons.radio_button_unchecked,
                                color: isSelected
                                    ? context.colorScheme.primary
                                    : context.colorScheme.onSurface,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                )
              : comic,
        );
      }, childCount: comics.length),
      gridDelegate: SliverGridDelegateWithComics(
        galleryColumns: galleryColumns,
        // Leave room for the progress text and for two status icons beside
        // the selection circle. The stored column preference stays intact.
        galleryMinWidth: galleryProgressBuilder == null
            ? 0
            : (MediaQuery.textScalerOf(context).scale(12) * 8).clamp(
                96.0,
                120.0,
              ),
        galleryExtraHeight: galleryProgressBuilder == null
            ? 0
            : ComicTile.galleryProgressHeight(context),
        forceDetailed: displayMode == ComicTileDisplayMode.detailed,
      ),
    );
  }
}

/// return the first blocked keyword, or null if not blocked
List<T> comicsVisibleByKeyword<T extends Comic>(
  List<T> comics,
  ComicKeywordScope scope, {
  KeywordFilter? filter,
}) {
  if (!comicKeywordFilteringEnabled(appdata.settings, scope)) return comics;
  final rules = filter ?? KeywordFilter.fromSettings(appdata.settings);
  if (rules.rules.isEmpty) return comics;
  return comics
      .where((comic) => isBlocked(comic, filter: rules) == null)
      .toList();
}

String? isBlocked(Comic item, {KeywordFilter? filter}) {
  final current = filter ?? KeywordFilter.fromSettings(appdata.settings);
  if (current.rules.isEmpty) return null;
  return current.firstComicMatch(
    title: item.title,
    subtitle: item.subtitle,
    description: item.description,
    tags: item.tags ?? const [],
  );
}

class ComicList extends StatefulWidget {
  const ComicList({
    super.key,
    this.loadPage,
    this.loadNext,
    this.leadingSliver,
    this.buildFavoriteSelectionLeading,
    this.networkFavoriteSelection,
    this.trailingSliver,
    this.errorLeading,
    this.menuBuilder,
    this.controller,
    this.refreshHandlerCallback,
    this.reloadHandlerCallback,
    this.enablePageStorage = false,
    this.useFavoriteDisplaySettings = false,
    this.keywordScope = ComicKeywordScope.discovery,
  });

  final Future<Res<List<Comic>>> Function(int page)? loadPage;

  final Future<Res<List<Comic>>> Function(String? next)? loadNext;

  final Widget? leadingSliver;
  final Widget Function(VoidCallback? selectComics)?
  buildFavoriteSelectionLeading;

  /// Called for selected comics when the current source supports network
  /// favorites. This is separate from local-favorite selection.
  final ({
    String sourceKey,
    Future<Set<Comic>> Function(
      BuildContext context,
      List<Comic> comics,
      bool Function() isCurrent,
      ValueChanged<int> onProgress,
    )
    add,
  })?
  networkFavoriteSelection;

  final Widget? trailingSliver;

  final Widget? errorLeading;

  final List<MenuEntry> Function(Comic)? menuBuilder;

  final ScrollController? controller;

  final void Function(VoidCallback c)? refreshHandlerCallback;

  final void Function(VoidCallback c)? reloadHandlerCallback;

  final bool enablePageStorage;

  final bool useFavoriteDisplaySettings;
  final ComicKeywordScope keywordScope;

  @override
  State<ComicList> createState() => ComicListState();
}

enum _SelectionAction { all, none, invert, clear, range }

class _SearchSelection {
  // Comic equality is (sourceKey, id). A repeated result counts only once,
  // on the page where it was first selected.
  final items = <Comic, int>{};
  Comic? anchor;
  bool pickingEnd = false;

  void resetRange() {
    anchor = null;
    pickingEnd = false;
  }

  void apply(_SelectionAction action, List<Comic> visible, int page) {
    switch (action) {
      case _SelectionAction.all:
        for (final comic in visible) {
          items.putIfAbsent(comic, () => page);
        }
      case _SelectionAction.none:
        visible.forEach(items.remove);
      case _SelectionAction.invert:
        for (final comic in visible.toSet()) {
          if (items.remove(comic) == null) items[comic] = page;
        }
      case _SelectionAction.clear:
        items.clear();
      case _SelectionAction.range:
        pickingEnd = anchor != null && !pickingEnd;
        return;
    }
    resetRange();
  }

  void select(
    Comic comic,
    List<Comic> visible,
    int page, {
    required bool extend,
  }) {
    final from = anchor;
    final start = from != null && (extend || pickingEnd)
        ? visible.indexOf(from)
        : -1;
    if (start >= 0) {
      final end = visible.indexOf(comic);
      if (end < 0) return;
      final first = start < end ? start : end;
      final last = start > end ? start : end;
      for (var i = first; i <= last; i++) {
        items.putIfAbsent(visible[i], () => page);
      }
    } else if (items.remove(comic) == null) {
      items[comic] = page;
    }
    if (items.containsKey(comic)) {
      anchor = comic;
    } else if (anchor == comic) {
      anchor = null;
    }
    pickingEnd = false;
  }
}

class ComicListState extends State<ComicList> {
  int? _maxPage;

  final Map<int, List<Comic>> _data = {};

  int _page = 1;

  String? _error;

  final Map<int, bool> _loading = {};

  bool _isReloading = false;
  int _generation = 0;

  String? _nextUrl;
  _SearchSelection? _favoriteSelection;
  bool _addingFavorites = false;
  int? _networkCompleted;

  bool get _canLeaveSelection => !_addingFavorites || _networkCompleted != null;

  late bool enablePageStorage = widget.enablePageStorage;

  @override
  void initState() {
    super.initState();
    appdata.settings.addListener(_onSearchSettingsChanged);
  }

  void _onSearchSettingsChanged() {
    if (widget.buildFavoriteSelectionLeading == null) return;
    final selection = _favoriteSelection;
    setState(() {
      if (selection == null) return;
      final visible = _visibleComics(selection.items.keys.toList());
      if (visible.length != selection.items.length) {
        final kept = visible.toSet();
        selection.items.removeWhere((comic, _) => !kept.contains(comic));
        selection.resetRange();
      }
    });
  }

  void _restoreState(Object? state) {
    if (state is! _ComicListSnapshot || !enablePageStorage) {
      return;
    }
    _maxPage = state.maxPage;
    _data.clear();
    for (final entry in state.data.entries) {
      _data[entry.key] = List.of(entry.value);
    }
    _page = state.page;
    _error = state.error;
    _nextUrl = state.nextUrl;
  }

  void storeState() {
    if (mounted && enablePageStorage) {
      PageStorage.of(context).writeState(
        context,
        _ComicListSnapshot(
          maxPage: _maxPage,
          data: _data,
          page: _page,
          error: _error,
          nextUrl: _nextUrl,
        ),
      );
    }
  }

  void refresh() {
    if (!mounted) return;
    _generation++;
    _isReloading = false;
    _favoriteSelection = null;
    _data.clear();
    _page = 1;
    _maxPage = null;
    _error = null;
    _nextUrl = null;
    _loading.clear();
    storeState();
    setState(() {});
  }

  Future<void> reload() async {
    if (!mounted || _isReloading) return;
    final loadPage = widget.loadPage;
    if (loadPage == null || _data.isEmpty) {
      refresh();
      return;
    }
    _isReloading = true;
    final generation = _generation;
    final pages = _data.keys.toList()..sort();
    try {
      final results = await Future.wait([
        for (final page in pages) loadPage(page),
      ]);
      if (!_isCurrent(generation)) return;
      setState(() {
        _favoriteSelection = null;
        for (var index = 0; index < pages.length; index++) {
          final result = results[index];
          if (!result.success) continue;
          _data[pages[index]] = List<Comic>.from(result.data);
          if (result.subData is int) {
            _maxPage = result.subData as int;
          }
        }
        final maxPage = _maxPage;
        if (maxPage != null) {
          _data.removeWhere((page, _) => page > maxPage);
        }
      });
      storeState();
    } finally {
      if (_isCurrent(generation)) _isReloading = false;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _restoreState(PageStorage.of(context).readState(context));
    widget.refreshHandlerCallback?.call(refresh);
    widget.reloadHandlerCallback?.call(() {
      unawaited(reload());
    });
  }

  bool _isCurrent(int generation) => mounted && generation == _generation;

  @override
  void dispose() {
    appdata.settings.removeListener(_onSearchSettingsChanged);
    _generation++;
    super.dispose();
  }

  void remove(Comic c) {
    _favoriteSelection?.items.remove(c);
    if (_favoriteSelection?.anchor == c) _favoriteSelection?.resetRange();
    if (_data[_page] == null || !_data[_page]!.remove(c)) {
      for (var page in _data.values) {
        if (page.remove(c)) {
          break;
        }
      }
    }
    setState(() {});
  }

  bool get _isPaging =>
      GlobalPreferenceStore(
        appdata.settings,
      ).read(DiscoveryPreferences.comicListDisplayMode) ==
      'paging';

  List<Comic> _visibleComics(List<Comic> comics) =>
      comicsVisibleByKeyword(comics, widget.keywordScope);

  void _stopFavoriteSelection() {
    setState(() {
      if (_favoriteSelection?.pickingEnd == true) {
        _favoriteSelection!.pickingEnd = false;
      } else {
        _favoriteSelection = null;
      }
    });
  }

  void _showPage(int page) {
    setState(() {
      if (_page != page) _favoriteSelection?.resetRange();
      _error = null;
      _page = page;
    });
  }

  Future<void> _addFavoriteSelection(
    List<Comic> comics, {
    bool network = false,
  }) async {
    final selection = _favoriteSelection;
    if (selection == null || _addingFavorites || comics.isEmpty) return;
    final generation = _generation;
    bool isCurrent() {
      if (!_isCurrent(generation) ||
          !identical(_favoriteSelection, selection)) {
        return false;
      }
      return listEquals(_visibleComics(selection.items.keys.toList()), comics);
    }

    if (!isCurrent()) return;
    setState(() {
      _addingFavorites = true;
      if (network) _networkCompleted = 0;
    });
    try {
      if (network) {
        final target = widget.networkFavoriteSelection;
        if (target == null ||
            comics.any((comic) => comic.sourceKey != target.sourceKey)) {
          return;
        }
        // Selection edits are locked during submission. Filters and deletion
        // can only remove items; avoid refiltering the entire batch per item.
        bool active() =>
            _isCurrent(generation) &&
            identical(_favoriteSelection, selection) &&
            selection.items.length == comics.length;
        final done = await target.add(context, comics, active, (count) {
          if (active()) setState(() => _networkCompleted = count);
        });
        if (isCurrent() && done.isNotEmpty) {
          selection.items.removeWhere((comic, _) => done.contains(comic));
          selection.resetRange();
          if (selection.items.isEmpty) _favoriteSelection = null;
        }
        return;
      }
      await addComicsToFavorites(
        context,
        comics,
        isCurrent: isCurrent,
        onAdded: () {
          if (mounted && identical(_favoriteSelection, selection)) {
            _stopFavoriteSelection();
          }
        },
      );
    } catch (error, stack) {
      Log.error('Add search favorites', error, stack);
      if (mounted) context.showMessage(message: 'Error'.tl);
    } finally {
      if (mounted) {
        setState(() {
          _addingFavorites = false;
          _networkCompleted = null;
        });
      }
    }
  }

  Widget? _buildResultsLeading(List<Comic>? visible) {
    final buildSelectionLeading = widget.buildFavoriteSelectionLeading;
    if (buildSelectionLeading == null || visible == null) {
      return widget.leadingSliver;
    }
    final selection = _favoriteSelection;
    if (selection == null) {
      return buildSelectionLeading(
        visible.isEmpty || _addingFavorites
            ? null
            : () => setState(() => _favoriteSelection = _SearchSelection()),
      );
    }
    final page = _page;
    final selected = selection.items;
    final pages = selected.values.toSet().length;
    final paging = _isPaging;
    final hasSelection = visible.any(selected.containsKey);
    final allSelected = hasSelection && visible.every(selected.containsKey);
    final selectAll = paging ? 'Select this page'.tl : 'Select all'.tl;
    final deselect = paging ? 'Deselect this page'.tl : 'Deselect all'.tl;
    final rangeLabel = selection.pickingEnd ? 'Cancel'.tl : 'Select range'.tl;
    final networkTarget = widget.networkFavoriteSelection;
    final showNetwork =
        networkTarget != null &&
        selected.keys.every(
          (comic) => comic.sourceKey == networkTarget.sourceKey,
        );
    final inlineRange =
        MediaQuery.sizeOf(context).width >= (showNetwork ? 428 : 380);
    void apply(_SelectionAction action) {
      if (!mounted ||
          _favoriteSelection != selection ||
          _addingFavorites ||
          page != _page) {
        return;
      }
      setState(() => selection.apply(action, _visibleComics(visible), page));
    }

    final title = _networkCompleted != null
        ? '$_networkCompleted / ${selected.length}'
        : selection.pickingEnd
        ? 'Select the end of the range'.tl
        : paging && pages > 1
        ? 'Selected: @c · Pages: @p'.tlParams({
            'c': selected.length,
            'p': pages,
          })
        : 'Selected @c comics'.tlParams({'c': selected.length});
    return SliverAppbar(
      leading: IconButton(
        autofocus: true,
        tooltip: 'Cancel'.tl,
        icon: const Icon(Icons.close),
        onPressed: _canLeaveSelection ? _stopFavoriteSelection : null,
      ),
      title: FittedBox(
        fit: BoxFit.scaleDown,
        alignment: AlignmentDirectional.centerStart,
        child: Semantics(liveRegion: true, child: Text(title)),
      ),
      actions: [
        IconButton(
          tooltip: allSelected ? deselect : selectAll,
          icon: Icon(allSelected ? Icons.deselect : Icons.select_all),
          onPressed: _addingFavorites || visible.isEmpty
              ? null
              : () => apply(
                  allSelected ? _SelectionAction.none : _SelectionAction.all,
                ),
        ),
        if (selection.anchor != null && inlineRange)
          IconButton(
            tooltip: rangeLabel,
            isSelected: selection.pickingEnd,
            icon: const Icon(Icons.linear_scale),
            onPressed: _addingFavorites
                ? null
                : () => apply(_SelectionAction.range),
          ),
        IconButton(
          tooltip: 'Add to favorites'.tl,
          icon: const Icon(Icons.favorite_border),
          onPressed:
              _addingFavorites || selected.isEmpty || selection.pickingEnd
              ? null
              : () => _addFavoriteSelection(selected.keys.toList()),
        ),
        if (showNetwork)
          IconButton(
            tooltip: 'Add to network favorites'.tl,
            icon: const Icon(Icons.cloud_upload_outlined),
            onPressed:
                _addingFavorites || selected.isEmpty || selection.pickingEnd
                ? null
                : () => _addFavoriteSelection(
                    selected.keys.toList(),
                    network: true,
                  ),
          ),
        PopupMenuButton<_SelectionAction>(
          enabled: !_addingFavorites,
          onSelected: apply,
          itemBuilder: (_) => [
            if (selection.anchor != null && !inlineRange)
              PopupMenuItem(
                value: _SelectionAction.range,
                child: Text(rangeLabel),
              ),
            if (hasSelection && !allSelected)
              PopupMenuItem(
                value: _SelectionAction.none,
                child: Text(deselect),
              ),
            PopupMenuItem(
              value: _SelectionAction.invert,
              enabled: visible.isNotEmpty,
              child: Text(
                paging ? 'Invert this page'.tl : 'Invert Selection'.tl,
              ),
            ),
            if (paging)
              PopupMenuItem(
                value: _SelectionAction.clear,
                enabled: selected.isNotEmpty,
                child: Text('Clear all pages'.tl),
              ),
          ],
        ),
      ],
    );
  }

  Widget _buildResultsGrid(
    List<Comic> comics,
    List<Comic>? visible, {
    VoidCallback? onLastItemBuild,
  }) {
    final selection = _favoriteSelection;
    final page = _page;
    void select(Comic comic, {required bool extend}) {
      if (selection == null ||
          _favoriteSelection != selection ||
          _addingFavorites ||
          page != _page) {
        return;
      }
      setState(() => selection.select(comic, visible!, page, extend: extend));
    }

    return SliverGridComics(
      comics: comics,
      visibleComics: visible,
      keywordScope: widget.keywordScope,
      menuBuilder: widget.menuBuilder,
      useFavoriteDisplaySettings: widget.useFavoriteDisplaySettings,
      onLastItemBuild: onLastItemBuild,
      selections: selection == null
          ? null
          : {for (final c in visible!) c: selection.items.containsKey(c)},
      showSelectionIndicator: selection != null,
      onTap: selection == null
          ? null
          : (comic, _) =>
                select(comic, extend: HardwareKeyboard.instance.isShiftPressed),
      onLongPressed: selection == null
          ? null
          : (comic, _) => select(comic, extend: true),
    );
  }

  Widget _buildPageSelector() {
    return Row(
      children: [
        FilledButton(
          onPressed: _page > 1 ? () => _showPage(_page - 1) : null,
          child: Text("Back".tl),
        ).fixWidth(84),
        Expanded(
          child: Center(
            child: Material(
              color: Theme.of(context).colorScheme.surfaceContainer,
              borderRadius: BorderRadius.circular(8),
              child: ClickInkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: () {
                  String value = '';
                  showDialog(
                    context: appNavigation.rootContext,
                    builder: (context) {
                      return ContentDialog(
                        title: "Jump to page".tl,
                        content: TextField(
                          keyboardType: TextInputType.number,
                          decoration: InputDecoration(labelText: "Page".tl),
                          inputFormatters: <TextInputFormatter>[
                            FilteringTextInputFormatter.digitsOnly,
                          ],
                          onChanged: (v) {
                            value = v;
                          },
                        ).paddingHorizontal(16),
                        actions: [
                          Button.filled(
                            onPressed: () {
                              Navigator.of(context).pop();
                              var page = int.tryParse(value);
                              if (page == null) {
                                context.showMessage(message: "Invalid page".tl);
                              } else {
                                if (page > 0 &&
                                    (_maxPage == null || page <= _maxPage!)) {
                                  _showPage(page);
                                } else {
                                  context.showMessage(
                                    message: "Invalid page".tl,
                                  );
                                }
                              }
                            },
                            child: Text("Jump".tl),
                          ),
                        ],
                      );
                    },
                  );
                },
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 6,
                  ),
                  child: Text(
                    "Page @page".tlParams({
                      "page": "$_page / ${_maxPage ?? '?'}",
                    }),
                  ),
                ),
              ),
            ),
          ),
        ),
        FilledButton(
          onPressed: _page < (_maxPage ?? (_page + 1))
              ? () => _showPage(_page + 1)
              : null,
          child: Text("Next".tl),
        ).fixWidth(84),
      ],
    ).paddingVertical(8).paddingHorizontal(16);
  }

  Widget _buildSliverPageSelector() {
    return SliverToBoxAdapter(child: _buildPageSelector());
  }

  Future<void> _loadPage(int page) async {
    final generation = _generation;
    final loadPage = widget.loadPage;
    final loadNext = widget.loadNext;
    if (loadPage == null && loadNext == null) {
      _error = "loadPage and loadNext can't be null at the same time";
      Future.microtask(() {
        if (_isCurrent(generation)) setState(() {});
      });
      return;
    }
    if (_data[page] != null || _loading[page] == true) {
      return;
    }
    _loading[page] = true;
    try {
      if (loadPage != null) {
        var res = await loadPage(page);
        if (!_isCurrent(generation)) return;
        if (res.success) {
          if (res.data.isEmpty) {
            setState(() {
              _data[page] = <Comic>[];
              _maxPage ??= page;
            });
          } else {
            setState(() {
              _data[page] = List<Comic>.from(res.data);
              if (res.subData != null && res.subData is int) {
                _maxPage = res.subData;
              }
            });
          }
        } else {
          setState(() {
            _error = res.errorMessage ?? "Unknown error".tl;
          });
        }
      } else {
        while (_isCurrent(generation) && _data[page] == null) {
          await _fetchNext(loadNext!, generation);
        }
        if (_isCurrent(generation)) {
          setState(() {});
        }
      }
    } catch (error) {
      if (_isCurrent(generation)) {
        setState(() => _error = error.toString());
      }
    } finally {
      if (_isCurrent(generation)) {
        _loading[page] = false;
        storeState();
      }
    }
  }

  Future<void> _fetchNext(
    Future<Res<List<Comic>>> Function(String?) loadNext,
    int generation,
  ) async {
    var res = await loadNext(_nextUrl);
    if (!_isCurrent(generation)) return;
    res.throwIfError();
    _data[_data.length + 1] = List<Comic>.from(res.data);
    if (res.subData == null) {
      _maxPage = _data.length;
    } else {
      _nextUrl = res.subData as String;
    }
  }

  @override
  Widget build(BuildContext context) {
    Widget results() => _isPaging ? buildPagingMode() : buildContinuousMode();
    if (widget.buildFavoriteSelectionLeading == null) return results();
    return PopScope(
      canPop: _favoriteSelection == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _favoriteSelection != null && _canLeaveSelection) {
          _stopFavoriteSelection();
        }
      },
      child: CallbackShortcuts(
        bindings: {
          if (_favoriteSelection != null && _canLeaveSelection)
            const SingleActivator(LogicalKeyboardKey.escape):
                _stopFavoriteSelection,
        },
        child: results(),
      ),
    );
  }

  Widget _pagingStatus(Widget body, {bool showPages = false}) {
    // Previous pages remain actionable while the next page is unavailable.
    if (_favoriteSelection != null) {
      return SmoothCustomScrollView(
        slivers: [
          ?_buildResultsLeading(const []),
          if (showPages) _buildSliverPageSelector(),
          SliverFillRemaining(hasScrollBody: false, child: body),
        ],
      );
    }
    return Column(
      children: [
        ?widget.errorLeading,
        if (showPages) _buildPageSelector(),
        Expanded(child: body),
      ],
    );
  }

  Widget buildPagingMode() {
    if (_error != null) {
      return _pagingStatus(
        NetworkError(
          withAppbar: false,
          message: _error!,
          retry: () => setState(() => _error = null),
        ),
        showPages: true,
      );
    }
    if (_data[_page] == null) {
      _loadPage(_page);
      return _pagingStatus(const Center(child: CircularProgressIndicator()));
    }
    final comics = _data[_page]!;
    final visible = widget.buildFavoriteSelectionLeading == null
        ? null
        : _visibleComics(comics);
    final leading = _buildResultsLeading(visible);
    return SmoothCustomScrollView(
      key: enablePageStorage ? PageStorageKey('scroll$_page') : null,
      controller: widget.controller,
      slivers: [
        ?leading,
        if (_maxPage != 1) _buildSliverPageSelector(),
        _buildResultsGrid(comics, visible),
        if (_data[_page]!.length > 6 && _maxPage != 1)
          _buildSliverPageSelector(),
        if (widget.trailingSliver != null) widget.trailingSliver!,
      ],
    );
  }

  Widget buildContinuousMode() {
    if (_error != null && _data.isEmpty) {
      return Column(
        children: [
          if (widget.errorLeading != null) widget.errorLeading!,
          _buildPageSelector(),
          Expanded(
            child: NetworkError(
              withAppbar: false,
              message: _error!,
              retry: () {
                setState(() {
                  _error = null;
                });
              },
            ),
          ),
        ],
      );
    }
    if (_data[1] == null) {
      _loadPage(1);
      return Column(
        children: [
          if (widget.errorLeading != null) widget.errorLeading!,
          const Expanded(child: Center(child: CircularProgressIndicator())),
        ],
      );
    }
    final comics = _data.values.expand((page) => page).toList();
    final visible = widget.buildFavoriteSelectionLeading == null
        ? null
        : _visibleComics(comics);
    final leading = _buildResultsLeading(visible);
    return SmoothCustomScrollView(
      key: enablePageStorage ? PageStorageKey('scroll$_page') : null,
      controller: widget.controller,
      slivers: [
        ?leading,
        _buildResultsGrid(
          comics,
          visible,
          onLastItemBuild: () {
            if (_error == null &&
                (_maxPage == null || _data.length < _maxPage!)) {
              _loadPage(_data.length + 1);
            }
          },
        ),
        if (_error != null)
          SliverToBoxAdapter(
            child: Column(
              children: [
                Row(
                  children: [
                    const Icon(Icons.error_outline),
                    const SizedBox(width: 8),
                    Expanded(child: Text(_error!, maxLines: 3)),
                  ],
                ),
                const SizedBox(height: 8),
                Center(
                  child: OutlinedButton(
                    onPressed: () {
                      setState(() {
                        _error = null;
                      });
                    },
                    child: Text("Retry".tl),
                  ),
                ),
              ],
            ).paddingHorizontal(16).paddingVertical(8),
          )
        else if (_maxPage == null || _data.length < _maxPage!)
          const SliverListLoadingIndicator(),
        if (widget.trailingSliver != null) widget.trailingSliver!,
      ],
    );
  }
}

/// PageStorage is an in-memory UI snapshot, not a persisted data format. Active
/// requests belong to their original State and are never restored as loading.
class _ComicListSnapshot {
  _ComicListSnapshot({
    required this.maxPage,
    required Map<int, List<Comic>> data,
    required this.page,
    required this.error,
    required this.nextUrl,
  }) : data = Map.unmodifiable({
         for (final entry in data.entries)
           entry.key: List<Comic>.unmodifiable(entry.value),
       });

  final int? maxPage;
  final Map<int, List<Comic>> data;
  final int page;
  final String? error;
  final String? nextUrl;
}

import 'package:venera_next/features/favorites/favorite_folder_browser.dart';
import 'package:venera_next/features/favorites/favorites_scope.dart';
import 'package:venera_next/foundation/global_preference_store.dart';
import 'package:venera_next/foundation/application_preferences.dart';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:venera_next/foundation/app_data_operations.dart';
import 'package:venera_next/foundation/log.dart';
import 'package:shimmer_animation/shimmer_animation.dart';
import 'package:venera_next/components/appbar.dart';
import 'package:venera_next/features/comic_source/comic_source_api.dart';
import 'package:venera_next/features/favorites/favorites.dart';
import 'package:venera_next/foundation/res.dart';
import 'package:venera_next/foundation/appdata.dart';
import 'package:venera_next/foundation/comic_type.dart';
import 'package:venera_next/foundation/context.dart';
import 'package:venera_next/foundation/translations.dart';
import 'package:venera_next/foundation/widget_utils.dart';
import 'package:venera_next/network/cache.dart';

class ComicFavoritePanel extends StatefulWidget {
  const ComicFavoritePanel({
    super.key,
    required this.cid,
    required this.type,
    required this.isFavorite,
    required this.onFavorite,
    required this.favoriteItem,
    this.updateTime,
  });

  final String cid;

  final ComicType type;

  /// whether the comic is in the network favorite list
  ///
  /// if null, the comic source does not support favorite or support multiple favorite lists
  final bool? isFavorite;

  final void Function(bool?, bool?) onFavorite;

  final FavoriteItem favoriteItem;

  final String? updateTime;

  @override
  State<ComicFavoritePanel> createState() => _FavoritePanelState();
}

class _FavoritePanelState extends State<ComicFavoritePanel>
    with SingleTickerProviderStateMixin {
  late ComicSource comicSource;

  late bool hasNetwork;

  late List<String> localFolders;

  late List<String> added;

  @override
  void initState() {
    comicSource = widget.type.comicSource!;
    localFolders = FavoritesScope.read(context).folderNames;
    added = FavoritesScope.read(context).find(widget.cid, widget.type);
    hasNetwork = comicSource.favoriteData != null && comicSource.isLogged;
    super.initState();
  }

  @override
  Widget build(BuildContext context) {
    return _FavoriteList(
      cid: widget.cid,
      type: widget.type,
      isFavorite: widget.isFavorite,
      onFavorite: widget.onFavorite,
      favoriteItem: widget.favoriteItem,
      updateTime: widget.updateTime,
      comicSource: comicSource,
      hasNetwork: hasNetwork,
      localFolders: localFolders,
      added: added,
    );
  }
}

class _FavoriteList extends StatefulWidget {
  const _FavoriteList({
    required this.cid,
    required this.type,
    required this.isFavorite,
    required this.onFavorite,
    required this.favoriteItem,
    this.updateTime,
    required this.comicSource,
    required this.hasNetwork,
    required this.localFolders,
    required this.added,
  });

  final String cid;
  final ComicType type;
  final bool? isFavorite;
  final void Function(bool?, bool?) onFavorite;
  final FavoriteItem favoriteItem;
  final String? updateTime;
  final ComicSource comicSource;
  final bool hasNetwork;
  final List<String> localFolders;
  final List<String> added;

  @override
  State<_FavoriteList> createState() => _FavoriteListState();
}

class _FavoriteListState extends State<_FavoriteList> {
  @override
  Widget build(BuildContext context) {
    final localFavoritesFirst = GlobalPreferenceStore(
      appdata.settings,
    ).read(FavoritePreferences.localFavoritesFirst);

    final networkSection = widget.hasNetwork
        ? NetworkFavoriteSection(
            cid: widget.cid,
            favoriteData: widget.comicSource.favoriteData!,
            isFavorite: widget.isFavorite,
            onFavorite: (network) {
              widget.onFavorite(null, network);
            },
          )
        : null;

    final divider = widget.hasNetwork
        ? Container(
            height: 1,
            margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            color: context.colorScheme.outlineVariant.withValues(alpha: 0.3),
          )
        : null;

    return _LocalSection(
      cid: widget.cid,
      type: widget.type,
      favoriteItem: widget.favoriteItem,
      updateTime: widget.updateTime,
      localFolders: widget.localFolders,
      added: widget.added,
      headers: !localFavoritesFirst && widget.hasNetwork
          ? [networkSection!, divider!]
          : const [],
      footers: localFavoritesFirst && widget.hasNetwork
          ? [divider!, networkSection!]
          : const [],
      onFavorite: (local) => widget.onFavorite(local, null),
    );
  }
}

class NetworkFavoriteSection extends StatefulWidget {
  const NetworkFavoriteSection({
    super.key,
    required this.cid,
    required this.favoriteData,
    required this.isFavorite,
    required this.onFavorite,
  });

  final String cid;
  final FavoriteData favoriteData;
  final bool? isFavorite;
  final void Function(bool) onFavorite;

  @override
  State<NetworkFavoriteSection> createState() => _NetworkSectionState();
}

class _NetworkSectionState extends State<NetworkFavoriteSection> {
  bool isLoading = false;
  Map<String, String>? folders;
  var addedFolders = <String>{};
  var isLoadingFolders = true;
  bool? localIsFavorite;
  final Map<String, bool> _itemLoading = {};
  late List<double> _skeletonWidths;

  @override
  void initState() {
    super.initState();
    localIsFavorite = widget.isFavorite;
    _skeletonWidths = List.generate(
      3,
      (_) => 0.3 + math.Random().nextDouble() * 0.5,
    );
    if (widget.favoriteData.loadFolders != null) {
      loadFolders();
    } else {
      isLoadingFolders = false;
    }
  }

  Future<void> loadFolders() async {
    Res<Map<String, String>> res;
    try {
      res = await widget.favoriteData.loadFolders!(widget.cid);
    } catch (error, stack) {
      res = Res.fromException(error, stack);
    }
    if (!mounted) return;
    if (res.error) {
      context.showMessage(message: res.errorMessage!);
    } else {
      folders = res.data;
      addedFolders = res.subData is List
          ? Set<String>.from(res.subData)
          : <String>{};
      localIsFavorite = addedFolders.isNotEmpty;
    }
    setState(() => isLoadingFolders = false);
  }

  Future<void> _toggle(
    String folder,
    bool wasAdded, {
    required bool multi,
  }) async {
    if (!_canToggle(folder, multi: multi)) return;
    setState(() {
      if (multi) {
        _itemLoading[folder] = true;
      } else {
        isLoading = true;
      }
    });
    Res<bool> result;
    try {
      result = await widget.favoriteData.addOrDelFavorite!(
        widget.cid,
        folder,
        !wasAdded,
        null,
      );
    } catch (error, stack) {
      result = Res.fromException(error, stack);
    }
    // The accepted remote mutation outlives the panel; invalidate stale lists
    // even when the caller has already closed it.
    if (result.success) NetworkCacheManager().clear();
    if (!mounted) return;
    setState(() {
      _itemLoading.remove(folder);
      isLoading = false;
      if (result.success) {
        if (multi) {
          if (wasAdded) {
            addedFolders.remove(folder);
          } else {
            addedFolders.add(folder);
          }
          localIsFavorite = addedFolders.isNotEmpty;
        } else {
          localIsFavorite = !wasAdded;
        }
      }
    });
    if (result.error) {
      context.showMessage(message: result.errorMessage!);
      return;
    }
    widget.onFavorite(localIsFavorite!);
    if (!mounted) return;
    context.showMessage(
      message: multi ? "Success".tl : (wasAdded ? "Removed".tl : "Added".tl),
    );
    if (GlobalPreferenceStore(
      appdata.settings,
    ).read(FavoritePreferences.autoCloseFavoritePanel)) {
      context.pop();
    }
  }

  Widget _buildLoadingSkeleton() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
          child: Text(
            "Network Favorites".tl,
            style: ts.s14.copyWith(
              fontWeight: FontWeight.w600,
              color: context.colorScheme.primary,
            ),
          ),
        ),
        Shimmer(
          child: Column(
            children: List.generate(3, (index) {
              return ListTile(
                title: Container(
                  height: 20,
                  width: double.infinity,
                  margin: const EdgeInsets.only(right: 16),
                  child: FractionallySizedBox(
                    widthFactor: _skeletonWidths[index],
                    alignment: Alignment.centerLeft,
                    child: Container(
                      decoration: BoxDecoration(
                        color: context.colorScheme.surfaceContainerLow,
                        borderRadius: BorderRadius.circular(4),
                      ),
                    ),
                  ),
                ),
                trailing: Container(
                  height: 28,
                  width: 60 + (index * 2),
                  decoration: BoxDecoration(
                    color: context.colorScheme.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              );
            }),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.favoriteData.multiFolder &&
        widget.favoriteData.loadFolders == null) {
      return const SizedBox.shrink();
    }
    if (isLoadingFolders) {
      return _buildLoadingSkeleton();
    }

    if (widget.favoriteData.loadFolders != null && folders == null) {
      return TextButton(
        onPressed: () {
          setState(() => isLoadingFolders = true);
          loadFolders();
        },
        child: Text("Retry".tl),
      );
    }
    bool isMultiFolder = widget.favoriteData.loadFolders != null;

    if (isMultiFolder) {
      return _buildMultiFolder();
    } else {
      return _buildSingleFolder();
    }
  }

  bool _canToggle(String folder, {required bool multi}) {
    if (widget.favoriteData.addOrDelFavorite == null) return false;
    if (!multi) return !isLoading;
    if (_itemLoading[folder] == true) return false;
    if (!widget.favoriteData.singleFolderForSingleComic) return true;
    return _itemLoading.isEmpty &&
        (addedFolders.isEmpty || addedFolders.contains(folder));
  }

  Widget _buildSingleFolder() {
    var isFavorite = localIsFavorite ?? false;
    final enabled = _canToggle('', multi: false);
    void toggle() => _toggle('', isFavorite, multi: false);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
          child: Text(
            "Network Favorites".tl,
            style: ts.s14.copyWith(
              fontWeight: FontWeight.w600,
              color: context.colorScheme.primary,
            ),
          ),
        ),
        ListTile(
          enabled: enabled,
          onTap: enabled ? toggle : null,
          title: Row(
            children: [
              Flexible(child: Text("Network Favorites".tl)),
              const SizedBox(width: 8),
              if (isFavorite)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: context.colorScheme.primaryContainer,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text("Added".tl, style: ts.s12),
                ),
            ],
          ),
          trailing: isLoading
              ? const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : _HoverButton(
                  isFavorite: isFavorite,
                  enabled: enabled,
                  onTap: toggle,
                ),
        ),
      ],
    );
  }

  Widget _buildMultiFolder() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
          child: Text(
            "Network Favorites".tl,
            style: ts.s14.copyWith(
              fontWeight: FontWeight.w600,
              color: context.colorScheme.primary,
            ),
          ),
        ),
        ...folders!.entries.map((entry) {
          var name = entry.value;
          var id = entry.key;
          var isAdded = addedFolders.contains(id);
          final enabled = _canToggle(id, multi: true);
          void toggle() => _toggle(id, isAdded, multi: true);

          return ListTile(
            enabled: enabled,
            onTap: enabled ? toggle : null,
            title: Row(
              children: [
                Flexible(child: Text(name)),
                const SizedBox(width: 8),
                if (isAdded)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: context.colorScheme.primaryContainer,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text("Added".tl, style: ts.s12),
                  ),
              ],
            ),
            trailing: (_itemLoading[id] ?? false)
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : _HoverButton(
                    isFavorite: isAdded,
                    enabled: enabled,
                    onTap: toggle,
                  ),
          );
        }),
      ],
    );
  }
}

class _LocalSection extends StatefulWidget {
  const _LocalSection({
    required this.cid,
    required this.type,
    required this.favoriteItem,
    this.updateTime,
    required this.localFolders,
    required this.added,
    required this.onFavorite,
    this.headers = const [],
    this.footers = const [],
  });

  final String cid;
  final ComicType type;
  final FavoriteItem favoriteItem;
  final String? updateTime;
  final List<String> localFolders;
  final List<String> added;
  final void Function(bool) onFavorite;
  final List<Widget> headers, footers;

  @override
  State<_LocalSection> createState() => _LocalSectionState();
}

class _LocalSectionState extends State<_LocalSection> {
  late Set<String> localAdded;
  late final FavoriteStoreBinding _store;
  late final LocalFavoritesManager _manager;
  late final int _generation;
  late FavoriteFolderTree _tree;
  bool saving = false;

  bool get _current =>
      _store.isCurrent && _manager.connectionGeneration == _generation;

  void _refreshFolders() {
    if (!mounted || !_current) return;
    setState(() {
      _tree = _manager.folderTree;
      localAdded = _manager.find(widget.cid, widget.type).toSet();
    });
  }

  Future<void> changeFavorite(String folder, bool remove) async {
    if (saving || !_current) return;
    final target = widget;
    bool sameTarget() => widget.cid == target.cid && widget.type == target.type;
    final owner = context;
    final route = ModalRoute.of(owner);
    final manager = _manager;
    final generation = _generation;
    setState(() => saving = true);
    try {
      await AppDataOperations.instance.access(() async {
        if (!mounted || !sameTarget()) return;
        if (!_store.isCurrent || manager.connectionGeneration != generation) {
          throw StateError('Favorites database changed. Try again.');
        }
        if (remove) {
          await manager.deleteComicWithId(folder, target.cid, target.type);
        } else {
          await manager.addComic(
            folder,
            target.favoriteItem,
            null,
            target.updateTime,
          );
        }
      });
      if (!mounted || !sameTarget()) return;
      setState(() {
        localAdded = manager.find(target.cid, target.type).toSet();
      });
      target.onFavorite(localAdded.isNotEmpty);
      if (owner.mounted &&
          route?.isCurrent != false &&
          (GlobalPreferenceStore(
            appdata.settings,
          ).read(FavoritePreferences.autoCloseFavoritePanel))) {
        owner.pop();
      }
    } catch (error, stack) {
      Log.error('Local favorite', error, stack);
      if (owner.mounted && sameTarget()) {
        owner.showMessage(message: error.toString());
      }
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  void initState() {
    super.initState();
    _store = FavoritesScope.capture(context);
    _manager = _store.manager;
    _generation = _manager.connectionGeneration;
    _tree = _manager.folderTree;
    localAdded = widget.added.toSet();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: Appbar(
        title: Text('Favorite'.tl),
        actions: [
          IconButton(
            key: const ValueKey('comic-favorite-new-folder'),
            tooltip: 'New Folder'.tl,
            icon: const Icon(Icons.create_new_folder_outlined),
            onPressed: saving || !_current
                ? null
                : () {
                    final target = widget;
                    newFolder(
                      context,
                      onChanged: (folders) {
                        if (!mounted ||
                            widget.cid != target.cid ||
                            widget.type != target.type) {
                          return;
                        }
                        _refreshFolders();
                      },
                    );
                  },
          ),
        ],
      ),
      body: FavoriteFolderBrowser(
        tree: _tree,
        selected: Set.of(localAdded),
        enabled: !saving && _current,
        onSelected: (folder) =>
            changeFavorite(folder, localAdded.contains(folder)),
        trailingBuilder: (folder) => _HoverButton(
          isFavorite: localAdded.contains(folder),
          enabled: !saving && _current,
          onTap: () => changeFavorite(folder, localAdded.contains(folder)),
        ),
        headers: [
          ...widget.headers,
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: Text(
              'Local Favorites'.tl,
              style: ts.s14.copyWith(
                fontWeight: FontWeight.w600,
                color: context.colorScheme.primary,
              ),
            ),
          ),
        ],
        footers: widget.footers,
      ),
    );
  }
}

class _HoverButton extends StatefulWidget {
  const _HoverButton({
    required this.isFavorite,
    required this.onTap,
    this.enabled = true,
  });

  final bool isFavorite;
  final VoidCallback onTap;
  final bool enabled;

  @override
  State<_HoverButton> createState() => _HoverButtonState();
}

class _HoverButtonState extends State<_HoverButton> {
  bool isHovered = false;

  @override
  Widget build(BuildContext context) {
    final removeColor = context.colorScheme.error;
    final removeHoverColor = Color.lerp(removeColor, Colors.black, 0.2)!;
    final addColor = context.colorScheme.primary;
    final addHoverColor = Color.lerp(addColor, Colors.black, 0.2)!;

    return MouseRegion(
      onEnter: widget.enabled ? (_) => setState(() => isHovered = true) : null,
      onExit: widget.enabled ? (_) => setState(() => isHovered = false) : null,
      child: GestureDetector(
        onTap: widget.enabled ? widget.onTap : null,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(
            color: widget.enabled
                ? (widget.isFavorite
                      ? (isHovered ? removeHoverColor : removeColor)
                      : (isHovered ? addHoverColor : addColor))
                : context.colorScheme.surfaceContainerLow,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Text(
            widget.isFavorite ? "Remove".tl : "Add".tl,
            style: ts.s12.copyWith(
              color: widget.enabled
                  ? context.colorScheme.onPrimary
                  : context.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      ),
    );
  }
}

import 'package:flutter/widgets.dart';

import 'favorite_models.dart';
import 'favorites_manager.dart';

/// Supplies the library owned by this application view. Captured work retains
/// its original store while a replacement invalidates admission to that store.
class FavoritesScope extends StatefulWidget {
  const FavoritesScope({super.key, required this.manager, required this.child});

  final LocalFavoritesManager manager;
  final Widget child;

  static FavoriteStoreBinding capture(BuildContext context) {
    final scope = context.getInheritedWidgetOfExactType<_FavoritesInherited>();
    if (scope != null) return scope.owner.capture();
    final manager = LocalFavoritesManager();
    return FavoriteStoreBinding._(manager, () => LocalFavoritesManager.cache);
  }

  static LocalFavoritesManager read(BuildContext context) =>
      capture(context).manager;

  @override
  State<FavoritesScope> createState() => _FavoritesScopeState();
}

class FavoriteStoreBinding {
  FavoriteStoreBinding._(this.manager, this._current, [this._view]);

  final LocalFavoritesManager manager;
  final LocalFavoritesManager? Function() _current;
  final _FavoritesScopeState? _view;

  bool get isCurrent => identical(_current(), manager);

  List<FavoriteItem>? cachedFolder(String folder, String path) {
    final last = _view?._lastFolder;
    return isCurrent &&
            last?.key == (folder, path, manager.connectionGeneration)
        ? last?.items
        : null;
  }

  void rememberFolder(String folder, String path, List<FavoriteItem> items) {
    final view = _view;
    if (view == null || !view.mounted || !isCurrent) return;
    if (view._lastFolder == null) manager.addListener(view._forgetFolder);
    view._lastFolder = (
      key: (folder, path, manager.connectionGeneration),
      items: items,
    );
  }
}

class _FavoritesScopeState extends State<FavoritesScope> {
  late LocalFavoritesManager _manager;

  // Retain just the last large query across tab changes, never a page or a
  // filtered selection. Invalidate on writes even while no grid is mounted.
  ({(String, String, int) key, List<FavoriteItem> items})? _lastFolder;

  void _forgetFolder() {
    if (_lastFolder == null) return;
    _lastFolder = null;
    _manager.removeListener(_forgetFolder);
  }

  FavoriteStoreBinding capture() =>
      FavoriteStoreBinding._(_manager, () => _manager, this);

  @override
  void initState() {
    super.initState();
    _manager = widget.manager;
  }

  @override
  void didUpdateWidget(FavoritesScope oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(widget.manager, _manager)) _forgetFolder();
    _manager = widget.manager;
  }

  @override
  void dispose() {
    _forgetFolder();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      _FavoritesInherited(owner: this, child: widget.child);
}

class _FavoritesInherited extends InheritedWidget {
  const _FavoritesInherited({required this.owner, required super.child});

  final _FavoritesScopeState owner;

  @override
  bool updateShouldNotify(_FavoritesInherited oldWidget) => false;
}

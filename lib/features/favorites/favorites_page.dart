import 'package:venera_next/features/favorites/favorites_scope.dart';
import 'package:venera_next/components/discovery_options.dart';
import 'package:venera_next/routing/discovery_toolbar.dart';
import 'dart:math';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:venera_next/components/appbar.dart';
import 'package:venera_next/components/settings_save_state.dart';
import 'package:venera_next/foundation/appdata.dart';
import 'package:venera_next/foundation/context.dart';
import 'package:venera_next/features/comic_source/comic_source.dart';
import 'package:venera_next/foundation/translations.dart';
import 'package:venera_next/foundation/widget_utils.dart';
import 'package:venera_next/features/favorites/favorites_constants.dart';
import 'package:venera_next/features/favorites/local_favorites_page.dart';
import 'package:venera_next/features/favorites/network_favorites_page.dart';
import 'package:venera_next/features/favorites/side_bar.dart';

const _kLeftBarWidth = 256.0;

class FavoritesPage extends StatefulWidget {
  const FavoritesPage({super.key});

  @override
  State<FavoritesPage> createState() => _FavoritesPageState();
}

class _FavoritesPageState extends SettingsSaveState<FavoritesPage> {
  Route<void>? _folderSelector;
  String? folder;

  bool isNetwork = false;

  FolderList? folderList;

  void setFolder(bool isNetwork, String? folder) {
    if (!acceptsSettingsChanges) return;
    setState(() {
      this.isNetwork = isNetwork;
      this.folder = folder;
    });
    folderList?.update();
    saveSetting(
      'favoriteFolder',
      () => appdata.updateImplicit((draft) {
        draft['favoriteFolder'] = {'name': folder, 'isNetwork': isNetwork};
      }),
    );
  }

  @override
  Future<void> leaveSettings([ModalRoute<dynamic>? destination]) async {
    final route = ModalRoute.of(context);
    if (destination != null &&
        identical(destination, route) &&
        route?.isCurrent == true &&
        !isNetwork &&
        folder != null &&
        folder != localAllFolderLabel) {
      try {
        if (FavoritesScope.read(context).folderTree.named(folder!)?.parentId !=
            null) {
          // LocalFavoritesPage consumes this page-internal back. Replaying it
          // after saving would consume a second mode/level; entering the base
          // leaving phase would reject its new parent-folder assignment.
          await waitForSettingsSave();
          return;
        }
      } catch (error) {
        if (mounted) context.showMessage(message: error.toString());
        return;
      }
    }
    await super.leaveSettings(destination);
  }

  @override
  void initState() {
    var data = appdata.implicitData['favoriteFolder'];
    if (data != null) {
      folder = data['name'];
      isNetwork = data['isNetwork'] ?? false;
    }
    if (folder != null &&
        !isNetwork &&
        folder != localAllFolderLabel &&
        !FavoritesScope.read(context).existsFolder(folder!)) {
      folder = null;
    }
    super.initState();
  }

  @override
  Widget build(BuildContext context) {
    final showSidebar = context.width > favoritesTwoPanelChangeWidth;
    return protectSettings(
      Column(
        children: [
          const DiscoveryToolbar(section: DiscoverySection.favorites),
          // Folder selection is an implicit preference. A transient save row
          // shifts both panes; only failures need an inline retry affordance.
          if (hasSettingsSaveError) settingsSaveStatus,
          Expanded(
            child: MediaQuery.removePadding(
              context: context,
              removeTop: true,
              child: IconTheme(
                data: IconThemeData(
                  color: Theme.of(context).colorScheme.secondary,
                ),
                child: Stack(
                  children: [
                    AnimatedPositioned(
                      left: showSidebar ? 0 : -_kLeftBarWidth,
                      top: 0,
                      bottom: 0,
                      duration: const Duration(milliseconds: 200),
                      child: ExcludeFocus(
                        excluding: !showSidebar,
                        child: FavoritesFolderSidebar(
                          selectedFolder: folder,
                          isNetworkSelected: isNetwork,
                          onFolderSelected: setFolder,
                          onFolderListReady: (list) {
                            folderList = list;
                          },
                        ).fixWidth(_kLeftBarWidth),
                      ),
                    ),
                    Positioned(
                      top: 0,
                      left: showSidebar ? _kLeftBarWidth : 0,
                      right: 0,
                      bottom: 0,
                      child: buildBody(),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  void showFolderSelector() {
    if (!acceptsSettingsChanges || _folderSelector != null) return;
    final origin = ModalRoute.of(context);
    final navigator = Navigator.of(context, rootNavigator: true);
    final route = PageRouteBuilder<void>(
      barrierDismissible: true,
      fullscreenDialog: true,
      opaque: false,
      barrierColor: Colors.black.toOpacity(0.36),
      pageBuilder: (context, animation, secondary) {
        return Align(
          alignment: Alignment.centerLeft,
          child: Material(
            child: SizedBox(
              width: min(300, context.width - 16),
              child: FavoritesFolderSidebar(
                withAppbar: true,
                selectedFolder: folder,
                isNetworkSelected: isNetwork,
                onFolderSelected: (network, name) {
                  if (mounted &&
                      identical(ModalRoute.of(this.context), origin)) {
                    setFolder(network, name);
                  }
                },
                onFolderListReady: (list) {
                  folderList = list;
                },
                onSelected: () {
                  if (context.mounted &&
                      ModalRoute.of(context)?.isCurrent == true) {
                    Navigator.of(context).maybePop();
                  }
                },
              ),
            ),
          ),
        );
      },
      transitionsBuilder: (context, animation, secondary, child) {
        var offset = Tween<Offset>(
          begin: const Offset(-1, 0),
          end: const Offset(0, 0),
        );
        return SlideTransition(
          position: offset.animate(
            CurvedAnimation(parent: animation, curve: Curves.fastOutSlowIn),
          ),
          child: child,
        );
      },
    );
    _folderSelector = route;
    navigator.push(route).whenComplete(() {
      if (identical(_folderSelector, route)) _folderSelector = null;
    });
  }

  @override
  void dispose() {
    final route = _folderSelector;
    _folderSelector = null;
    scheduleMicrotask(() {
      final navigator = route?.navigator;
      if (navigator?.mounted == true && route!.isActive) {
        navigator!.removeRoute(route);
      }
    });
    super.dispose();
  }

  Widget buildBody() {
    if (folder == null) {
      return CustomScrollView(
        slivers: [
          SliverAppbar(
            leading: Tooltip(
              message: "Folders".tl,
              child: context.width <= favoritesTwoPanelChangeWidth
                  ? IconButton(
                      icon: const Icon(Icons.menu),
                      color: context.colorScheme.primary,
                      onPressed: showFolderSelector,
                    )
                  : null,
            ),
            title: GestureDetector(
              onTap: context.width < favoritesTwoPanelChangeWidth
                  ? showFolderSelector
                  : null,
              child: Text("Unselected".tl),
            ),
          ),
        ],
      );
    }
    if (!isNetwork) {
      return LocalFavoritesPage(
        folder: folder!,
        key: PageStorageKey("local_$folder"),
        showFolders: showFolderSelector,
        onFolderSelected: setFolder,
        updateFolderList: () {
          folderList?.updateFolders();
        },
      );
    } else {
      var favoriteData = getFavoriteDataOrNull(folder!);
      if (favoriteData == null) {
        folder = null;
        return buildBody();
      } else {
        return NetworkFavoritePage(
          favoriteData,
          key: PageStorageKey("network_$folder"),
          showFolders: showFolderSelector,
        );
      }
    }
  }
}

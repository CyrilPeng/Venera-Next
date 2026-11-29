import 'dart:async';

import 'package:flutter/material.dart';
import 'package:venera_next/components/settings_save_state.dart';
import 'package:venera_next/components/tv_navigation.dart';
import 'package:venera_next/foundation/app.dart';
import 'package:venera_next/foundation/appdata.dart';
import 'package:venera_next/foundation/application_preferences.dart';
import 'package:venera_next/foundation/global_preference_store.dart';
import 'package:venera_next/foundation/translations.dart';

enum HomeModule {
  history('history'),
  readLater('read-later'),
  localComics('local-comics'),
  followUpdates('follow-updates'),
  comicSources('comic-sources'),
  imageFavorites('image-favorites');

  const HomeModule(this.id);
  final String id;

  String get _label => switch (this) {
    history => 'History'.tl,
    readLater => 'Read later'.tl,
    localComics => 'Local'.tl,
    followUpdates => 'Follow Updates'.tl,
    comicSources => 'Comic Source'.tl,
    imageFavorites => 'Image Favorites'.tl,
  };
}

class HomeLayout {
  const HomeLayout._(this.order, this.hidden, {this.showLayoutShortcut = true});

  factory HomeLayout.read() {
    final store = GlobalPreferenceStore(appdata.settings);
    final hidden = store.read(HomePreferences.hiddenModules).toSet();
    final byId = {for (final module in HomeModule.values) module.id: module};
    // Existing users keep the old order. New modules appear at the end.
    final order = <HomeModule>{
      for (final id in store.read(HomePreferences.moduleOrder)) ?byId[id],
      ...HomeModule.values,
    };
    return HomeLayout._(
      order.toList(),
      {
        for (final module in HomeModule.values)
          if (hidden.contains(module.id)) module,
      },
      showLayoutShortcut: store.read(HomePreferences.showLayoutShortcut),
    );
  }

  static const _defaults = HomeLayout._(HomeModule.values, {});
  final List<HomeModule> order;
  final Set<HomeModule> hidden;
  final bool showLayoutShortcut;

  HomeLayout _copyWith({
    List<HomeModule>? order,
    Set<HomeModule>? hidden,
    bool? showLayoutShortcut,
  }) => HomeLayout._(
    order ?? this.order,
    hidden ?? this.hidden,
    showLayoutShortcut: showLayoutShortcut ?? this.showLayoutShortcut,
  );

  Future<void> _persist() => appdata.updateSettings<void>((settings) {
    final store = GlobalPreferenceStore(settings);
    store.write(HomePreferences.moduleOrder, [
      for (final item in order) item.id,
    ]);
    store.write(HomePreferences.hiddenModules, [
      for (final item in order)
        if (hidden.contains(item)) item.id,
    ]);
    store.write(HomePreferences.showLayoutShortcut, showLayoutShortcut);
  });
}

class HomeLayoutPage extends StatefulWidget {
  const HomeLayoutPage({super.key});

  @override
  State<HomeLayoutPage> createState() => _HomeLayoutPageState();
}

class _HomeLayoutPageState extends SettingsSaveState<HomeLayoutPage> {
  late HomeLayout _draft = HomeLayout.read();

  bool get _canEdit => acceptsSettingsChanges && !savingSettings;

  void _move(int from, int to) {
    if (!_canEdit || from == to) return;
    final order = List.of(_draft.order);
    order.insert(to, order.removeAt(from));
    setState(() => _draft = _draft._copyWith(order: order));
  }

  void _setShown(HomeModule module, bool shown) {
    if (!_canEdit) return;
    final hidden = {..._draft.hidden};
    if (shown) {
      hidden.remove(module);
    } else {
      hidden.add(module);
    }
    setState(() => _draft = _draft._copyWith(hidden: hidden));
  }

  void _save() {
    if (!_canEdit) return;
    final dataPath = App.dataPath;
    unawaited(
      saveSetting(
        HomePreferences.moduleOrder.key,
        _draft._persist,
        isCurrent: () => App.dataPath == dataPath,
        onSaved: () => unawaited(leaveSettings()),
      ),
    );
  }

  Widget _buildHeader({required bool isTv}) {
    Widget heading(String title) => Padding(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
      child: Semantics(
        header: true,
        child: Text(title, style: Theme.of(context).textTheme.titleSmall),
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SwitchListTile(
          autofocus: isTv,
          title: Text('Show home layout shortcut'.tl),
          value: _draft.showLayoutShortcut,
          onChanged: _canEdit
              ? (shown) => setState(
                  () => _draft = _draft._copyWith(showLayoutShortcut: shown),
                )
              : null,
        ),
        const Divider(indent: 12, endIndent: 12),
        heading('Home modules'.tl),
      ],
    );
  }

  Widget _buildRow(int index, {required bool isTv}) {
    final module = _draft.order[index];
    final canMoveUp = _canEdit && index > 0;
    final canMoveDown = _canEdit && index + 1 < _draft.order.length;
    return Row(
      key: ValueKey(module.id),
      children: [
        if (!isTv)
          ReorderableDragStartListener(
            index: index,
            enabled: _canEdit,
            child: MouseRegion(
              cursor: SystemMouseCursors.grab,
              child: Tooltip(
                message: 'Drag to reorder'.tl,
                child: const SizedBox.square(
                  dimension: 44,
                  child: Icon(Icons.drag_handle),
                ),
              ),
            ),
          ),
        Expanded(
          child: SwitchListTile(
            contentPadding: const EdgeInsetsDirectional.only(start: 4, end: 6),
            title: Text(module._label),
            value: !_draft.hidden.contains(module),
            onChanged: _canEdit ? (shown) => _setShown(module, shown) : null,
          ),
        ),
        ExcludeFocus(
          excluding: !canMoveUp,
          child: IconButton(
            tooltip: 'Move up'.tl,
            onPressed: canMoveUp ? () => _move(index, index - 1) : null,
            icon: const Icon(Icons.arrow_upward),
          ),
        ),
        ExcludeFocus(
          excluding: !canMoveDown,
          child: IconButton(
            tooltip: 'Move down'.tl,
            onPressed: canMoveDown ? () => _move(index, index + 1) : null,
            icon: const Icon(Icons.arrow_downward),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final isTv = TvNavigation.enabledOf(context);
    final header = _buildHeader(isTv: isTv);
    const listPadding = EdgeInsets.symmetric(horizontal: 8);
    return Scaffold(
      appBar: AppBar(title: Text('Customize home'.tl)),
      body: SafeArea(
        top: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: protectSettings(
                    // Keyed rows keep their focus when reordered by a remote.
                    isTv
                        ? ListView(
                            padding: listPadding,
                            children: [
                              header,
                              for (var i = 0; i < _draft.order.length; i++)
                                _buildRow(i, isTv: true),
                            ],
                          )
                        : ReorderableListView.builder(
                            buildDefaultDragHandles: false,
                            padding: listPadding,
                            header: header,
                            itemCount: _draft.order.length,
                            onReorder: (from, to) =>
                                _move(from, to > from ? to - 1 : to),
                            itemBuilder: (_, index) =>
                                _buildRow(index, isTv: false),
                          ),
                  ),
                ),
                if (showSettingsSaveProgress || hasSettingsSaveError)
                  Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: settingsSaveStatus,
                  ),
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: Wrap(
                    alignment: WrapAlignment.end,
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      OutlinedButton(
                        onPressed: _canEdit
                            ? () =>
                                  setState(() => _draft = HomeLayout._defaults)
                            : null,
                        child: Text('Restore defaults'.tl),
                      ),
                      FilledButton(
                        onPressed: _canEdit ? _save : null,
                        child: Text('Save'.tl),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

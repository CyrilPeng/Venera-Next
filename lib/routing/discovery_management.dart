import 'package:flutter/material.dart';
import 'package:venera_next/components/pop_up_widget.dart';
import 'package:venera_next/components/settings_save_state.dart';
import 'package:venera_next/features/comic_source/comic_source.dart';
import 'package:venera_next/features/settings/setting_field.dart';
import 'package:venera_next/foundation/appdata.dart';
import 'package:venera_next/foundation/context.dart';
import 'package:venera_next/foundation/discovery_switching.dart';
import 'package:venera_next/foundation/navigation_admission.dart';
import 'package:venera_next/foundation/translations.dart';

import 'package:venera_next/components/discovery_options.dart';
import 'discovery_catalog.dart';

Future<void> showDiscoveryManagement(
  BuildContext context,
  DiscoverySection section,
) async {
  if (!NavigationAdmission.allows(context)) return;
  await showPopUpWidget<void>(
    context,
    DiscoveryManagementPanel(initialSection: section),
  );
}

class DiscoveryManageButton extends StatelessWidget {
  const DiscoveryManageButton({super.key, required this.section});
  final DiscoverySection section;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: 'Manage and sort'.tl,
    icon: const Icon(Icons.tune),
    onPressed: () => showDiscoveryManagement(context, section),
  );
}

class DiscoveryManagementPanel extends StatefulWidget {
  const DiscoveryManagementPanel({super.key, required this.initialSection});
  final DiscoverySection initialSection;

  @override
  State<DiscoveryManagementPanel> createState() =>
      _DiscoveryManagementPanelState();
}

class _DiscoveryManagementPanelState
    extends SettingsSaveState<DiscoveryManagementPanel> {
  final _fields = SettingFieldStore(
    readSettings: () => appdata.settings,
    updateSettings: (change) => appdata.updateSettings(change),
  );
  final _drafts = <DiscoverySection, List<String>>{};
  final _inFlight = <DiscoverySection, int>{};
  final _revisions = <DiscoverySection, int>{};
  final _modePreviews = <DiscoverySwitchPage, DiscoverySwitchMode>{};
  final _modeRevisions = <DiscoverySwitchPage, int>{};
  final _filter = TextEditingController();
  final _scroll = ScrollController();
  ComicSourceManager? _sources;
  late DiscoverySection _section;
  String _query = '';

  SettingField<List<String>?> _field(DiscoverySection section) =>
      SettingField(key: section.preference.key, preference: section.preference);

  List<String> _readOrder(DiscoverySection section) =>
      (_fields.read<List<String>?>(_field(section)) ?? const <String>[])
          .where((id) => id.isNotEmpty)
          .toSet()
          .toList();

  @override
  void initState() {
    super.initState();
    _section = widget.initialSection;
    for (final section in DiscoverySection.values) {
      _drafts[section] = _readOrder(section);
    }
    appdata.settings.addListener(_settingsChanged);
    _sources = ComicSourceManager.current;
    _sources?.addListener(_settingsChanged);
    discoverySwitchModeChanges.addListener(_modeChanged);
  }

  void _modeChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _assignMode(
    DiscoverySwitchPage page,
    DiscoverySwitchMode mode,
  ) async {
    if (!acceptsSettingsChanges) return;
    final revision = (_modeRevisions[page] ?? 0) + 1;
    _modeRevisions[page] = revision;
    setState(() => _modePreviews[page] = mode);
    await saveSetting(
      (DiscoverySwitchPreferences.storageKey, page),
      () => saveDiscoverySwitchMode(page, mode),
      onSaved: () {
        if (_modeRevisions[page] == revision) {
          setState(() => _modePreviews.remove(page));
        }
      },
    );
  }

  void _settingsChanged() {
    if (!mounted) return;
    setState(() {
      for (final section in DiscoverySection.values) {
        if ((_inFlight[section] ?? 0) != 0) continue;
        _drafts[section] = _readOrder(section);
      }
    });
  }

  Future<void> _assign(DiscoverySection section, List<String> value) async {
    if (!acceptsSettingsChanges) return;
    final snapshot = List<String>.unmodifiable(value.toSet());
    final revision = (_revisions[section] ?? 0) + 1;
    _revisions[section] = revision;
    _inFlight[section] = (_inFlight[section] ?? 0) + 1;
    setState(() => _drafts[section] = snapshot);
    final target = _field(section);
    final saved = await saveSetting(
      target.key,
      () => _fields.save<List<String>?>(target, snapshot),
    );
    _inFlight[section] = _inFlight[section]! - 1;
    if (mounted && saved && revision == _revisions[section]) {
      setState(() => _drafts[section] = _readOrder(section));
    }
  }

  void _move(String id, int delta) {
    final value = List<String>.of(_drafts[_section]!);
    final index = value.indexOf(id);
    final target = index + delta;
    if (index < 0 || target < 0 || target >= value.length) return;
    value.removeAt(index);
    value.insert(target, id);
    _assign(_section, value);
  }

  void _changeSection(DiscoverySection section) {
    if (!acceptsSettingsChanges || section == _section) return;
    _filter.clear();
    if (_scroll.hasClients) _scroll.jumpTo(0);
    setState(() {
      _section = section;
      _query = '';
    });
  }

  @override
  void dispose() {
    discoverySwitchModeChanges.removeListener(_modeChanged);
    appdata.settings.removeListener(_settingsChanged);
    _sources?.removeListener(_settingsChanged);
    _filter.dispose();
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final catalog = discoveryCatalog(_section);
    final byId = {for (final item in catalog) item.id: item};
    final enabled = _drafts[_section]!.toSet().toList();
    final shown = [
      for (final id in enabled)
        byId[id] ??
            DiscoveryItem(
              id: id,
              title: 'Unavailable page: @name'.tlParams({'name': id}),
            ),
    ].where((item) => item.matches(_query)).toList();
    final hidden = catalog
        .where((item) => !enabled.contains(item.id) && item.matches(_query))
        .toList();
    return protectSettings(
      PopUpWidgetScaffold(
        title: 'Manage and sort'.tl,
        onBack: leaveSettings,
        tailing: [settingsSaveStatus],
        body: Column(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final largeText =
                      MediaQuery.textScalerOf(context).scale(13) > 18;
                  final fourColumnWidth = (constraints.maxWidth - 12) / 4;
                  final hasLongLabel = DiscoverySection.values.any((section) {
                    final painter = TextPainter(
                      text: TextSpan(
                        text: section.managementLabel,
                        style: DefaultTextStyle.of(
                          context,
                        ).style.copyWith(fontSize: 13),
                      ),
                      textDirection: Directionality.of(context),
                      textScaler: MediaQuery.textScalerOf(context),
                    )..layout();
                    final long = painter.width + 12 > fourColumnWidth;
                    painter.dispose();
                    return long;
                  });
                  final columns = largeText || hasLongLabel ? 2 : 4;
                  final width =
                      (constraints.maxWidth - 4 * (columns - 1)) / columns;
                  return Wrap(
                    spacing: 4,
                    runSpacing: 4,
                    children: [
                      for (final section in DiscoverySection.values)
                        SizedBox(
                          width: width,
                          child: _SectionButton(
                            section: section,
                            selected: _section == section,
                            onPressed: () => _changeSection(section),
                            horizontal: columns == 2,
                          ),
                        ),
                    ],
                  );
                },
              ),
            ),
            Expanded(
              child: CustomScrollView(
                controller: _scroll,
                key: ValueKey(_section),
                slivers: [
                  ..._controls(),
                  if (catalog.isEmpty && shown.isEmpty)
                    SliverFillRemaining(
                      hasScrollBody: false,
                      child: Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text('Please add some sources'.tl),
                            TextButton.icon(
                              onPressed: () => Navigator.of(context).push(
                                MaterialPageRoute<void>(
                                  builder: (_) => ComicSourcePage(),
                                ),
                              ),
                              icon: const Icon(Icons.add),
                              label: Text('Manage sources'.tl),
                            ),
                          ],
                        ),
                      ),
                    )
                  else if (shown.isEmpty && hidden.isEmpty)
                    SliverFillRemaining(
                      hasScrollBody: false,
                      child: Center(
                        child: Text('No matching pages or sources'.tl),
                      ),
                    )
                  else ...[
                    _groupTitle('Shown'.tl),
                    if (shown.isEmpty)
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
                          child: Text(
                            'Show a page from the list below'.tl,
                            style: TextStyle(
                              color: context.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ),
                    if (_query.isEmpty)
                      SliverReorderableList(
                        itemCount: shown.length,
                        proxyDecorator: (child, index, animation) => Material(
                          color: context.colorScheme.surfaceContainer,
                          elevation: 4,
                          child: child,
                        ),
                        itemBuilder: (context, index) => _shownRow(
                          shown[index],
                          index,
                          enabled,
                          draggable: true,
                        ),
                        onReorder: (from, to) {
                          final value = List<String>.of(enabled);
                          if (to > from) to--;
                          final item = value.removeAt(from);
                          value.insert(to, item);
                          _assign(_section, value);
                        },
                      )
                    else
                      SliverList.builder(
                        itemCount: shown.length,
                        itemBuilder: (context, index) => _shownRow(
                          shown[index],
                          index,
                          enabled,
                          draggable: false,
                        ),
                      ),
                    if (hidden.isNotEmpty) ...[
                      _groupTitle('Hidden'.tl),
                      SliverList.builder(
                        itemCount: hidden.length,
                        itemBuilder: (context, index) {
                          final item = hidden[index];
                          return ListTile(
                            title: Text(
                              item.title,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                            subtitle: item.subtitle == null
                                ? null
                                : Text(
                                    item.subtitle!,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                            trailing: IconButton(
                              tooltip: 'Show'.tl,
                              onPressed: () =>
                                  _assign(_section, [...enabled, item.id]),
                              icon: const Icon(Icons.add),
                            ),
                          );
                        },
                      ),
                    ],
                    SliverToBoxAdapter(
                      child: SizedBox(
                        height: 16 + MediaQuery.paddingOf(context).bottom,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Iterable<Widget> _controls() sync* {
    if (_section.switchingPage case final page?) {
      yield SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
          child: _SwitchModeControl(
            mode: _modePreviews[page] ?? readDiscoverySwitchMode(_section),
            onChanged: (mode) => _assignMode(page, mode),
          ),
        ),
      );
    }
    yield SliverToBoxAdapter(
      child: Padding(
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
                      if (_scroll.hasClients) _scroll.jumpTo(0);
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
            if (_scroll.hasClients) _scroll.jumpTo(0);
            setState(() => _query = value);
          },
        ),
      ),
    );
    yield const SliverToBoxAdapter(child: Divider(height: 1));
  }

  Widget _groupTitle(String title) => SliverToBoxAdapter(
    child: Padding(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
      child: Text(
        title,
        style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
      ),
    ),
  );

  Widget _shownRow(
    DiscoveryItem item,
    int index,
    List<String> enabled, {
    required bool draggable,
  }) {
    final position = enabled.indexOf(item.id);
    Widget handle = PopupMenuButton<int>(
      tooltip: 'Reorder'.tl,
      icon: const Icon(Icons.drag_handle),
      onSelected: (delta) => _move(item.id, delta),
      itemBuilder: (_) => [
        PopupMenuItem(
          value: -1,
          enabled: position > 0,
          child: Text('Move up'.tl),
        ),
        PopupMenuItem(
          value: 1,
          enabled: position < enabled.length - 1,
          child: Text('Move down'.tl),
        ),
      ],
    );
    if (draggable) {
      handle = ReorderableDelayedDragStartListener(
        index: index,
        // Let dragging own the long press while keeping hover tooltips.
        child: TooltipTheme(
          data: TooltipTheme.of(
            context,
          ).copyWith(triggerMode: TooltipTriggerMode.manual),
          child: handle,
        ),
      );
    }
    return ListTile(
      key: ValueKey(item.id),
      title: Text(item.title, maxLines: 2, overflow: TextOverflow.ellipsis),
      subtitle: item.subtitle == null
          ? null
          : Text(item.subtitle!, maxLines: 1, overflow: TextOverflow.ellipsis),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            tooltip: 'Hide'.tl,
            onPressed: () => _assign(
              _section,
              enabled.where((id) => id != item.id).toList(),
            ),
            icon: const Icon(Icons.visibility_off_outlined),
          ),
          handle,
        ],
      ),
    );
  }
}

class _SwitchModeControl extends StatelessWidget {
  const _SwitchModeControl({required this.mode, required this.onChanged});
  final DiscoverySwitchMode mode;
  final ValueChanged<DiscoverySwitchMode> onChanged;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    mainAxisSize: MainAxisSize.min,
    children: [
      Text(
        'Page switching'.tl,
        style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500),
      ),
      const SizedBox(height: 8),
      LayoutBuilder(
        builder: (context, constraints) {
          final labels = ['Dropdown list'.tl, 'Horizontal tabs'.tl];
          final horizontal = labels.every((label) {
            final painter = TextPainter(
              text: TextSpan(
                text: label,
                style: Theme.of(context).textTheme.labelLarge,
              ),
              textDirection: Directionality.of(context),
              textScaler: MediaQuery.textScalerOf(context),
            )..layout();
            final fits = painter.width + 64 < constraints.maxWidth / 2;
            painter.dispose();
            return fits;
          });
          Widget label(String text) => horizontal
              ? Text(text)
              : SizedBox(
                  width: constraints.maxWidth - 32,
                  child: Text(text, textAlign: TextAlign.center),
                );
          return SegmentedButton<DiscoverySwitchMode>(
            key: ValueKey(horizontal),
            direction: horizontal ? Axis.horizontal : Axis.vertical,
            expandedInsets: horizontal ? EdgeInsets.zero : null,
            showSelectedIcon: horizontal,
            style: horizontal
                ? null
                : const ButtonStyle(
                    padding: WidgetStatePropertyAll(
                      EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                    ),
                    shape: WidgetStatePropertyAll(
                      RoundedRectangleBorder(
                        borderRadius: BorderRadius.all(Radius.circular(12)),
                      ),
                    ),
                  ),
            segments: [
              ButtonSegment(
                value: DiscoverySwitchMode.dropdown,
                icon: horizontal ? const Icon(Icons.expand_more) : null,
                label: label(labels[0]),
              ),
              ButtonSegment(
                value: DiscoverySwitchMode.tabs,
                icon: horizontal
                    ? const Icon(Icons.view_carousel_outlined)
                    : null,
                label: label(labels[1]),
              ),
            ],
            selected: {mode},
            onSelectionChanged: (selected) => onChanged(selected.single),
          );
        },
      ),
    ],
  );
}

class _SectionButton extends StatelessWidget {
  const _SectionButton({
    required this.section,
    required this.selected,
    required this.onPressed,
    required this.horizontal,
  });
  final DiscoverySection section;
  final bool selected;
  final VoidCallback onPressed;
  final bool horizontal;

  @override
  Widget build(BuildContext context) {
    final icon = switch (section) {
      DiscoverySection.explore => Icons.explore_outlined,
      DiscoverySection.categories => Icons.category_outlined,
      DiscoverySection.favorites => Icons.cloud_outlined,
      DiscoverySection.search => Icons.search,
    };
    return Semantics(
      selected: selected,
      child: Tooltip(
        message: section.managementLabel,
        child: TextButton(
          style: TextButton.styleFrom(
            backgroundColor: selected
                ? context.colorScheme.secondaryContainer
                : null,
            foregroundColor: selected
                ? context.colorScheme.onSecondaryContainer
                : context.colorScheme.onSurfaceVariant,
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 12),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
            ),
          ),
          onPressed: onPressed,
          child: horizontal
              ? Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(icon, size: 22),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        section.managementLabel,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 13),
                      ),
                    ),
                  ],
                )
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(icon, size: 22),
                    const SizedBox(height: 6),
                    Text(
                      section.managementLabel,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 13),
                    ),
                  ],
                ),
        ),
      ),
    );
  }
}

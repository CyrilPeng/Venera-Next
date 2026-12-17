import 'package:flutter/material.dart';
import 'package:venera_next/foundation/appdata.dart';

import 'discovery_options.dart';

/// Own a page selection by its stable ID, independently of the display order.
abstract class DiscoveryPageState<W extends StatefulWidget> extends State<W>
    with TickerProviderStateMixin {
  DiscoverySection get section;
  List<DiscoveryItem> readItems();
  Listenable? get catalogListenable;

  late List<DiscoveryItem> items;
  late TabController controller;
  final _retired = <TabController>{};
  Listenable? _sources;
  bool _restored = false;
  String? _selectedId;

  List<String> get pageIds => items.map((item) => item.id).toList();
  DiscoveryItem? get selectedItem =>
      items.isEmpty ? null : items[controller.index.clamp(0, items.length - 1)];

  String get _storageId => 'discovery-selection-${section.name}';

  @override
  void initState() {
    super.initState();
    items = readItems();
    controller = TabController(length: items.length, vsync: this);
    _selectedId = selectedItem?.id;
    controller.addListener(_selectionChanged);
    appdata.settings.addListener(_catalogChanged);
    _sources = catalogListenable;
    _sources?.addListener(_catalogChanged);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_restored) return;
    _restored = true;
    final saved = PageStorage.maybeOf(
      context,
    )?.readState(context, identifier: _storageId);
    if (saved is String) selectPage(saved, animate: false);
  }

  void selectPage(String id, {bool animate = true}) {
    final index = items.indexWhere((item) => item.id == id);
    if (index < 0 || controller.index == index) return;
    if (animate && !MediaQuery.disableAnimationsOf(context)) {
      controller.animateTo(index);
    } else {
      controller.index = index;
    }
  }

  void _selectionChanged() {
    final id = selectedItem?.id;
    if (_selectedId == id || !mounted) return;
    _selectedId = id;
    _rememberSelection();
    setState(() {});
  }

  void _rememberSelection() {
    if (!_restored) return;
    PageStorage.maybeOf(
      context,
    )?.writeState(context, _selectedId, identifier: _storageId);
  }

  void _catalogChanged() {
    if (!mounted) return;
    final next = readItems();
    final unchanged =
        next.length == items.length &&
        Iterable<int>.generate(next.length).every((index) {
          final before = items[index], after = next[index];
          return before.id == after.id &&
              before.title == after.title &&
              before.subtitle == after.subtitle &&
              identical(before.owner, after.owner);
        });
    if (unchanged) return;
    final orderChanged =
        next.length != items.length ||
        Iterable<int>.generate(
          next.length,
        ).any((index) => next[index].id != items[index].id);
    if (orderChanged) {
      final old = controller;
      var index = next.indexWhere((item) => item.id == _selectedId);
      if (index < 0) {
        index = next.isEmpty ? 0 : old.index.clamp(0, next.length - 1);
      }
      old.removeListener(_selectionChanged);
      controller = TabController(
        length: next.length,
        initialIndex: index,
        vsync: this,
      )..addListener(_selectionChanged);
      // TabBarView detaches its animation listeners during the next build.
      _retired.add(old);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_retired.remove(old)) old.dispose();
      });
    }
    setState(() {
      items = next;
      _selectedId = selectedItem?.id;
    });
    _rememberSelection();
  }

  @override
  void dispose() {
    appdata.settings.removeListener(_catalogChanged);
    _sources?.removeListener(_catalogChanged);
    controller.dispose();
    for (final old in _retired) {
      old.dispose();
    }
    _retired.clear();
    super.dispose();
  }
}

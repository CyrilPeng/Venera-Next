import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:venera_next/components/appbar.dart';
import 'package:venera_next/features/search/search.dart';
import 'package:venera_next/features/settings/settings.dart';
import 'package:venera_next/foundation/context.dart';
import 'package:venera_next/foundation/discovery_switching.dart';
import 'package:venera_next/foundation/translations.dart';

import 'package:venera_next/components/discovery_options.dart';
import 'discovery_catalog.dart';
import 'discovery_management.dart';
import 'package:venera_next/components/discovery_picker.dart';

class DiscoveryToolbar extends StatelessWidget {
  const DiscoveryToolbar({
    super.key,
    required this.section,
    this.items,
    this.current,
    this.onSelected,
    this.controller,
  });

  final DiscoverySection section;
  final List<DiscoveryItem>? items;
  final String? current;
  final ValueChanged<String>? onSelected;
  final TabController? controller;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: discoverySwitchModeChanges,
    builder: (context, _) {
      final tabs =
          items?.isNotEmpty == true &&
          controller != null &&
          readDiscoverySwitchMode(section) == DiscoverySwitchMode.tabs;
      final tabHeight = math.max(
        48.0,
        MediaQuery.textScalerOf(context).scale(14) * 1.5 + 16,
      );
      return Material(
        color: context.colorScheme.surface,
        child: Padding(
          padding: EdgeInsets.only(top: MediaQuery.paddingOf(context).top),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                height: 56,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: items == null || tabs
                            ? Padding(
                                padding: const EdgeInsets.only(left: 8),
                                child: Text(
                                  section.label,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 18,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              )
                            : DiscoveryPickerButton(
                                items: items!,
                                current: current,
                                emptyLabel: section.label,
                                onSelected: onSelected!,
                                title: 'Switch page'.tl,
                              ),
                      ),
                      DiscoveryManageButton(section: section),
                      IconButton(
                        tooltip: 'Search'.tl,
                        icon: const Icon(Icons.search),
                        onPressed: () => context.to(() => const SearchPage()),
                      ),
                      IconButton(
                        tooltip: 'Settings'.tl,
                        icon: const Icon(Icons.settings),
                        onPressed: () => context.to(() => const SettingsPage()),
                      ),
                    ],
                  ),
                ),
              ),
              if (tabs)
                Row(
                  children: [
                    Expanded(
                      child: AppTabBar(
                        controller: controller,
                        rememberSelection: false,
                        height: tabHeight,
                        tabs: [
                          for (final item in items!)
                            Tab(
                              key: ValueKey(item.id),
                              height: tabHeight - 12,
                              child: Text(
                                item.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 14),
                              ),
                            ),
                        ],
                      ),
                    ),
                    DiscoveryPickerButton(
                      compact: true,
                      items: items!,
                      current: current,
                      onSelected: onSelected!,
                      title: 'All pages'.tl,
                    ),
                  ],
                ),
            ],
          ),
        ),
      );
    },
  );
}

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher_string.dart';
import 'package:venera_next/components/appbar.dart';
import 'package:venera_next/components/scroll.dart';
import 'package:venera_next/foundation/app_language.dart';
import 'package:venera_next/foundation/app_locale.dart';
import 'package:venera_next/foundation/context.dart';
import 'package:venera_next/foundation/translations.dart';
import 'package:venera_next/foundation/widget_utils.dart';

import 'sponsor_catalog.dart';
import 'sponsors_loader.dart';

const _afdianUrl = 'https://ifdian.net/a/cyril/plan';
const _kofiUrl = 'https://ko-fi.com/cyrilpeng';

String get _websiteUrl {
  final language = appLanguage;
  final path = switch (language) {
    // The unqualified site root can redirect to a previous browser choice.
    AppLanguage.simplifiedChinese => 'sponsors/?lang=zh-Hans',
    AppLanguage.traditionalChinese => 'zh-hant/sponsors/',
    _ => '${language.locale.languageCode}/sponsors/',
  };
  return 'https://cyrilpeng.github.io/Venera-Next/$path';
}

class SponsorsPage extends StatefulWidget {
  const SponsorsPage({super.key, this.loader});

  final SponsorsLoader? loader;

  @override
  State<SponsorsPage> createState() => _SponsorsPageState();
}

class _SponsorsPageState extends State<SponsorsPage> {
  late Future<SponsorCatalog> _sponsors;
  final _scroll = ScrollController();
  SponsorCatalog? _lastCatalog;

  @override
  void initState() {
    super.initState();
    _lastCatalog = widget.loader == null ? lastLoadedSponsors : null;
    _sponsors = _loadSponsors();
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<SponsorCatalog> _loadSponsors() =>
      widget.loader?.call() ?? fetchSponsors();

  void _retry() {
    setState(() {
      _sponsors = _loadSponsors();
    });
  }

  void _openCollective(List<Sponsor> sponsors) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      constraints: const BoxConstraints(maxWidth: 600),
      builder: (context) => SafeArea(
        top: false,
        child: SizedBox(
          height:
              MediaQuery.sizeOf(context).height *
              (MediaQuery.sizeOf(context).height < 500 ? .85 : .55),
          child: _CollectiveThanksSheet(sponsors: sponsors),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return SmoothCustomScrollView(
      controller: _scroll,
      slivers: [
        SliverAppbar(title: Text('Sponsor the project'.tl)),
        SliverToBoxAdapter(child: _buildSponsorCard()),
        SliverToBoxAdapter(
          child: Text(
            'Individual thanks'.tl,
            style: Theme.of(context).textTheme.titleMedium,
          ).paddingHorizontal(16).paddingBottom(12),
        ),
        FutureBuilder<SponsorCatalog>(
          future: _sponsors,
          initialData: _lastCatalog,
          builder: (context, snapshot) {
            final catalog = snapshot.data ?? _lastCatalog;
            if (snapshot.data != null) _lastCatalog = snapshot.data;
            if (snapshot.connectionState != ConnectionState.done &&
                catalog == null) {
              return const SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.all(24),
                  child: Center(child: CircularProgressIndicator()),
                ),
              );
            }
            if (snapshot.hasError && catalog == null) {
              return SliverToBoxAdapter(
                child: Column(
                  children: [
                    Text(
                      'Failed to load sponsors'.tl,
                      textAlign: TextAlign.center,
                    ),
                    TextButton(onPressed: _retry, child: Text('Retry'.tl)),
                  ],
                ).paddingAll(16),
              );
            }
            final loaded = catalog!;
            return SliverMainAxisGroup(
              slivers: [
                if (snapshot.connectionState != ConnectionState.done)
                  const SliverToBoxAdapter(child: LinearProgressIndicator()),
                if (snapshot.hasError)
                  SliverToBoxAdapter(
                    child: Row(
                      children: [
                        Expanded(
                          child: Text('Could not refresh the sponsor list'.tl),
                        ),
                        TextButton(onPressed: _retry, child: Text('Retry'.tl)),
                      ],
                    ).paddingHorizontal(16),
                  ),
                if (!loaded.hasRecentContributionOrder)
                  SliverToBoxAdapter(
                    child: Text(
                      'A backup list is shown and may not include the latest contributions'
                          .tl,
                      style: TextStyle(
                        color: context.colorScheme.onSurfaceVariant,
                      ),
                    ).paddingHorizontal(16).paddingBottom(12),
                  ),
                ..._buildNames(loaded.individual),
                SliverToBoxAdapter(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Divider(height: 24),
                      ListTile(
                        key: const ValueKey('collective-thanks-entry'),
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 8,
                        ),
                        leading: const Icon(Icons.people_outline),
                        title: Text('Collective thanks'.tl),
                        trailing: const Icon(Icons.chevron_right),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                        ),
                        onTap: () => _openCollective(loaded.collective),
                      ),
                      Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: TextButton.icon(
                          style: TextButton.styleFrom(
                            minimumSize: const Size(48, 48),
                          ),
                          onPressed: () => launchUrlString(_websiteUrl),
                          icon: const Icon(Icons.open_in_new, size: 18),
                          label: Text('View acknowledgements online'.tl),
                        ),
                      ),
                    ],
                  ).paddingHorizontal(16).paddingTop(8),
                ),
                ..._buildSourceUpdates(loaded),
                const SliverToBoxAdapter(child: SizedBox(height: 24)),
              ],
            );
          },
        ),
      ],
    );
  }

  Widget _buildSponsorCard() {
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 640),
        child: Card.filled(
          color: context.colorScheme.surfaceContainerLow,
          margin: const EdgeInsets.fromLTRB(16, 8, 16, 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'VeneraNext is open source, ad-free, and always free to use. Every donation helps the developer maintain the project for longer.'
                    .tl,
              ),
              const SizedBox(height: 12),
              LayoutBuilder(
                builder: (context, constraints) {
                  final buttons = [
                    _platformButton(
                      'Sponsor on Afdian'.tl,
                      _afdianUrl,
                      Icons.favorite_outline,
                    ),
                    _platformButton(
                      'Sponsor on Ko-fi'.tl,
                      _kofiUrl,
                      Icons.coffee_outlined,
                    ),
                  ];
                  if (constraints.maxWidth >= 420 &&
                      MediaQuery.textScalerOf(context).scale(14) <= 21) {
                    return Row(
                      children: [
                        Expanded(child: buttons[0]),
                        const SizedBox(width: 12),
                        Expanded(child: buttons[1]),
                      ],
                    );
                  }
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      buttons[0],
                      const SizedBox(height: 8),
                      buttons[1],
                    ],
                  );
                },
              ),
            ],
          ).paddingAll(16),
        ),
      ),
    );
  }

  Widget _platformButton(String label, String url, IconData icon) =>
      FilledButton.tonalIcon(
        style: FilledButton.styleFrom(minimumSize: const Size(48, 48)),
        onPressed: () => launchUrlString(url),
        icon: Icon(icon),
        label: Text(label, textAlign: TextAlign.center),
      );

  List<Widget> _buildNames(List<Sponsor> sponsors) {
    final pinned = sponsors
        .where((sponsor) => sponsor.placement == SponsorPlacement.pinned)
        .toList(growable: false);
    final regular = sponsors
        .where((sponsor) => sponsor.placement != SponsorPlacement.pinned)
        .toList(growable: false);
    return [
      if (sponsors.isEmpty)
        SliverToBoxAdapter(
          child: Text(
            'No acknowledgements yet'.tl,
            style: TextStyle(color: context.colorScheme.onSurfaceVariant),
          ).paddingHorizontal(16).paddingBottom(12),
        ),
      if (pinned.isNotEmpty) _SponsorNames(sponsors: pinned),
      if (pinned.isNotEmpty && regular.isNotEmpty)
        SliverToBoxAdapter(
          key: const ValueKey('sponsor-group-divider'),
          child: const Divider(height: 32).paddingHorizontal(16),
        ),
      if (regular.isNotEmpty) _SponsorNames(sponsors: regular),
    ];
  }

  List<Widget> _buildSourceUpdates(SponsorCatalog catalog) => [
    for (final entry in catalog.sourceUpdates.entries)
      SliverToBoxAdapter(
        child: Text(
          '@source updated: @time'.tlParams({
            'source': entry.key == 'afdian' ? 'Afdian'.tl : 'Ko-fi',
            'time': _displayTime(entry.value),
          }),
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
            color: context.colorScheme.onSurfaceVariant,
          ),
        ).paddingHorizontal(16).paddingTop(12),
      ),
  ];

  String _displayTime(DateTime timestamp) {
    final value = timestamp.toLocal();
    String two(int part) => part.toString().padLeft(2, '0');
    return '${value.year}-${two(value.month)}-${two(value.day)} ${two(value.hour)}:${two(value.minute)}';
  }
}

class _CollectiveThanksSheet extends StatelessWidget {
  const _CollectiveThanksSheet({required this.sponsors});

  final List<Sponsor> sponsors;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(24, 0, 8, 8),
        child: Row(
          children: [
            Expanded(
              child: Text(
                'Collective thanks'.tl,
                style: Theme.of(context).textTheme.titleLarge,
              ),
            ),
            IconButton(
              key: const ValueKey('collective-thanks-close'),
              tooltip: 'Close'.tl,
              onPressed: () => Navigator.of(context).pop(),
              icon: const Icon(Icons.close),
            ),
          ],
        ),
      ),
      Expanded(
        child: SmoothCustomScrollView(
          key: const ValueKey('collective-thanks-scroll'),
          slivers: [
            if (sponsors.isEmpty)
              SliverToBoxAdapter(
                child: Text('No acknowledgements yet'.tl).paddingAll(24),
              )
            else
              _SponsorNames(sponsors: sponsors, plain: true),
            SliverToBoxAdapter(
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton.icon(
                  style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                  onPressed: () => launchUrlString(_websiteUrl),
                  icon: const Icon(Icons.open_in_new, size: 18),
                  label: Text('Find a nickname on the website'.tl),
                ),
              ).paddingHorizontal(16).paddingVertical(16),
            ),
          ],
        ),
      ),
    ],
  );
}

class _SponsorNames extends StatelessWidget {
  const _SponsorNames({required this.sponsors, this.plain = false});

  final List<Sponsor> sponsors;
  final bool plain;

  @override
  Widget build(BuildContext context) {
    return SliverPadding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      sliver: SliverLayoutBuilder(
        builder: (context, constraints) {
          final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
          final columns = (constraints.crossAxisExtent / (160 * scale))
              .floor()
              .clamp(1, 4);
          return SliverList.builder(
            itemCount: (sponsors.length / columns).ceil(),
            itemBuilder: (context, row) => Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (var column = 0; column < columns; column++) ...[
                    if (column > 0) const SizedBox(width: 8),
                    Expanded(
                      child: row * columns + column < sponsors.length
                          ? _buildName(
                              context,
                              sponsors[row * columns + column],
                            )
                          : const SizedBox.shrink(),
                    ),
                  ],
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildName(BuildContext context, Sponsor sponsor) {
    if (plain) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
        child: Text(sponsor.name, style: const TextStyle(fontSize: 14)),
      );
    }
    return Container(
      constraints: const BoxConstraints(minHeight: 48),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      decoration: BoxDecoration(
        color: context.colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        sponsor.name,
        style: TextStyle(
          fontSize: 14,
          fontWeight: sponsor.emphasis == SponsorEmphasis.bold
              ? FontWeight.w700
              : FontWeight.w400,
        ),
      ),
    );
  }
}

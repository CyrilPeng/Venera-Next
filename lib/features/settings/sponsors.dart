import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher_string.dart';
import 'package:venera_next/components/appbar.dart';
import 'package:venera_next/components/scroll.dart';
import 'package:venera_next/foundation/context.dart';
import 'package:venera_next/foundation/translations.dart';
import 'package:venera_next/foundation/widget_utils.dart';

import 'sponsor_catalog.dart';
import 'sponsors_loader.dart';

const _afdianUrl = 'https://ifdian.net/a/cyril/plan';

enum _Acknowledgement { individual, collective }

class SponsorsPage extends StatefulWidget {
  const SponsorsPage({super.key, this.loader});

  final SponsorsLoader? loader;

  @override
  State<SponsorsPage> createState() => _SponsorsPageState();
}

class _SponsorsPageState extends State<SponsorsPage> {
  late Future<SponsorCatalog> _sponsors;
  final _search = TextEditingController();
  final _scroll = ScrollController();
  var _acknowledgement = _Acknowledgement.individual;
  var _query = '';

  @override
  void initState() {
    super.initState();
    _sponsors = _loadSponsors();
  }

  @override
  void dispose() {
    _search.dispose();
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

  void _select(_Acknowledgement value) {
    if (_acknowledgement == value) return;
    FocusManager.instance.primaryFocus?.unfocus();
    if (_scroll.hasClients) _scroll.jumpTo(0);
    setState(() => _acknowledgement = value);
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
            'Sponsor list'.tl,
            style: Theme.of(context).textTheme.titleMedium,
          ).paddingHorizontal(16),
        ),
        PinnedHeaderSliver(
          child: Material(
            color: context.colorScheme.surface,
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _buildTab(_Acknowledgement.individual, 'Individual thanks'.tl),
                _buildTab(_Acknowledgement.collective, 'Collective thanks'.tl),
              ],
            ).paddingHorizontal(16).paddingTop(12).paddingBottom(8),
          ),
        ),
        FutureBuilder<SponsorCatalog>(
          future: _sponsors,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              return const SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.all(24),
                  child: Center(child: CircularProgressIndicator()),
                ),
              );
            }
            if (snapshot.hasError) {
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
            final catalog = snapshot.requireData;
            return SliverMainAxisGroup(
              slivers: _acknowledgement == _Acknowledgement.individual
                  ? [
                      ..._buildSection('Current'.tl, catalog.current),
                      ..._buildSection('Past'.tl, catalog.historical),
                      const SliverToBoxAdapter(child: SizedBox(height: 24)),
                    ]
                  : _buildCollective(catalog.collective),
            );
          },
        ),
      ],
    );
  }

  Widget _buildTab(_Acknowledgement value, String label) {
    final selected = _acknowledgement == value;
    return Semantics(
      selected: selected,
      child: FilledButton.tonal(
        key: ValueKey('acknowledgement-${value.name}'),
        style: FilledButton.styleFrom(
          minimumSize: const Size(48, 48),
          backgroundColor: selected
              ? context.colorScheme.secondaryContainer
              : context.colorScheme.surfaceContainerLow,
          foregroundColor: selected
              ? context.colorScheme.onSecondaryContainer
              : context.colorScheme.onSurface,
        ),
        onPressed: () => _select(value),
        child: Text(label, textAlign: TextAlign.center),
      ),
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
              FilledButton.icon(
                onPressed: () => launchUrlString(_afdianUrl),
                icon: const Icon(Icons.open_in_new),
                iconAlignment: IconAlignment.end,
                label: Text(
                  'Sponsor on Afdian'.tl,
                  textAlign: TextAlign.center,
                ),
              ),
            ],
          ).paddingAll(16),
        ),
      ),
    );
  }

  List<Widget> _buildSection(String title, List<Sponsor> sponsors) => [
    SliverToBoxAdapter(
      child: Text(
        title,
        style: Theme.of(context).textTheme.titleSmall,
      ).paddingHorizontal(16).paddingTop(20).paddingBottom(8),
    ),
    if (sponsors.isEmpty)
      SliverToBoxAdapter(
        child: Text(
          'No acknowledgements yet'.tl,
          style: TextStyle(color: context.colorScheme.onSurfaceVariant),
        ).paddingHorizontal(16).paddingBottom(8),
      )
    else
      _SponsorNames(sponsors: sponsors),
  ];

  List<Widget> _buildCollective(List<Sponsor> sponsors) {
    final query = _query.trim().toLowerCase();
    final matches = query.isEmpty
        ? sponsors
        : sponsors
              .where((sponsor) => sponsor.name.toLowerCase().contains(query))
              .toList(growable: false);
    return [
      SliverToBoxAdapter(
        child: TextField(
          controller: _search,
          maxLength: 80,
          decoration: InputDecoration(
            labelText: 'Search nickname'.tl,
            counterText: '',
            prefixIcon: const Icon(Icons.search),
            suffixIcon: _query.isEmpty
                ? null
                : IconButton(
                    tooltip: 'Clear search'.tl,
                    onPressed: () {
                      _search.clear();
                      setState(() => _query = '');
                    },
                    icon: const Icon(Icons.close),
                  ),
            border: const OutlineInputBorder(),
          ),
          onChanged: (value) => setState(() => _query = value),
        ).paddingHorizontal(16).paddingTop(16),
      ),
      SliverToBoxAdapter(
        child: Semantics(
          liveRegion: true,
          child: Text(
            matches.isEmpty
                ? query.isEmpty
                      ? 'No acknowledgements yet'.tl
                      : 'No matching nicknames'.tl
                : 'Nicknames: @count'.tlParams({'count': '${matches.length}'}),
            style: TextStyle(color: context.colorScheme.onSurfaceVariant),
          ),
        ).paddingHorizontal(16).paddingTop(12).paddingBottom(12),
      ),
      if (matches.isNotEmpty) _SponsorNames(sponsors: matches),
      const SliverToBoxAdapter(child: SizedBox(height: 24)),
    ];
  }
}

class _SponsorNames extends StatelessWidget {
  const _SponsorNames({required this.sponsors});

  final List<Sponsor> sponsors;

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

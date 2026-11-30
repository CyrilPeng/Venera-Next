import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher_string.dart';
import 'package:venera_next/components/appbar.dart';
import 'package:venera_next/components/scroll.dart';
import 'package:venera_next/foundation/context.dart';
import 'package:venera_next/foundation/translations.dart';
import 'package:venera_next/foundation/widget_utils.dart';

import 'sponsor_catalog.dart';
import 'sponsors_loader.dart';

const _afdianUrl = "https://ifdian.net/a/cyril/plan";

String get _loveSponsorsTitle => '¥10/month Supporters'.tl;

class _TierStyle {
  const _TierStyle({required this.bold, required this.crown});

  final bool bold;

  final bool crown;
}

const _tierStyles = <int, _TierStyle>{
  200: _TierStyle(bold: true, crown: true),
  80: _TierStyle(bold: true, crown: false),
  30: _TierStyle(bold: false, crown: false),
};

class SponsorsPage extends StatefulWidget {
  const SponsorsPage({super.key, this.loader});

  final SponsorsLoader? loader;

  @override
  State<SponsorsPage> createState() => _SponsorsPageState();
}

class _SponsorsPageState extends State<SponsorsPage> {
  late Future<SponsorCatalog> _sponsors;

  @override
  void initState() {
    super.initState();
    _sponsors = _loadSponsors();
  }

  Future<SponsorCatalog> _loadSponsors() {
    return widget.loader?.call() ?? fetchSponsors();
  }

  void _retry() {
    setState(() {
      _sponsors = _loadSponsors();
    });
  }

  @override
  Widget build(BuildContext context) {
    return SmoothCustomScrollView(
      slivers: [
        SliverAppbar(title: Text('Sponsor the project'.tl)),
        SliverToBoxAdapter(child: _buildSponsorCard()),
        SliverToBoxAdapter(
          child: Text(
            'Sponsor list'.tl,
            style: Theme.of(context).textTheme.titleMedium,
          ).paddingHorizontal(16),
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
            return SliverToBoxAdapter(
              child: _buildContent(snapshot.requireData),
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

  Widget _buildContent(SponsorCatalog catalog) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ..._buildSection('Featured Sponsors'.tl, catalog.featured),
        ..._buildSection('Current Sponsors'.tl, catalog.current),
        _buildLoveSponsorEntry(catalog.love),
        ..._buildSection('Past Sponsors'.tl, catalog.historical),
        if (catalog.isEmpty)
          Center(child: Text('No sponsors yet'.tl).paddingAll(32)),
      ],
    ).paddingBottom(16);
  }

  Widget _buildLoveSponsorEntry(List<Sponsor> sponsors) {
    return Material(
      color: context.colorScheme.surfaceContainerLow,
      borderRadius: BorderRadius.circular(12),
      clipBehavior: Clip.antiAlias,
      child: ListTile(
        leading: const Icon(Icons.favorite_border),
        title: Text(_loveSponsorsTitle),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => context.to(() => _LoveSponsorsPage(sponsors: sponsors)),
      ),
    ).paddingHorizontal(16).paddingTop(16);
  }

  List<Widget> _buildSection(String title, List<Sponsor> sponsors) {
    if (sponsors.isEmpty) return const [];
    return [
      Text(
        title,
        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
      ).paddingHorizontal(16).paddingTop(20).paddingBottom(8),
      _buildSponsorChips(sponsors),
    ];
  }

  Widget _buildSponsorChips(List<Sponsor> sponsors) {
    return LayoutBuilder(
      builder: (context, constraints) {
        return Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (var sponsor in sponsors)
              _buildChip(sponsor, constraints.maxWidth),
          ],
        );
      },
    ).paddingHorizontal(16);
  }

  Widget _buildChip(Sponsor sponsor, double maxWidth) {
    var colorScheme = context.colorScheme;
    var style =
        _tierStyles[sponsor.tier] ??
        const _TierStyle(bold: false, crown: false);
    var detail = sponsor.kind == SponsorKind.oneTime
        ? "One-time".tl
        : "Tier ¥@amount".tlParams({"amount": sponsor.tier.toString()});
    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: maxWidth),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: style.crown
              ? colorScheme.primaryContainer
              : colorScheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Wrap(
          spacing: 8,
          runSpacing: 2,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (style.crown) const Text("👑"),
            Text(
              sponsor.name,
              style: TextStyle(
                fontWeight: style.bold ? FontWeight.w700 : FontWeight.normal,
                color: style.crown ? colorScheme.onPrimaryContainer : null,
              ),
            ),
            Text(
              detail,
              style: TextStyle(
                fontSize: 12,
                color: style.crown
                    ? colorScheme.onPrimaryContainer.withValues(alpha: 0.72)
                    : colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _LoveSponsorsPage extends StatelessWidget {
  const _LoveSponsorsPage({required this.sponsors});

  final List<Sponsor> sponsors;

  @override
  Widget build(BuildContext context) {
    return Material(
      child: SmoothCustomScrollView(
        slivers: [
          SliverAppbar(title: Text(_loveSponsorsTitle)),
          if (sponsors.isEmpty)
            SliverToBoxAdapter(
              child: Center(child: Text('No sponsors yet'.tl).paddingAll(32)),
            )
          else
            SliverList.builder(
              itemCount: sponsors.length,
              itemBuilder: (context, index) =>
                  ListTile(title: Text(sponsors[index].name)),
            ),
        ],
      ),
    );
  }
}

enum SponsorEmphasis { normal, bold }

enum SponsorPlacement { regular, pinned }

class Sponsor {
  const Sponsor({
    required this.name,
    this.emphasis = SponsorEmphasis.normal,
    this.placement = SponsorPlacement.regular,
  });

  factory Sponsor.fromJson(Object? value, {required String section}) {
    if (value is! Map ||
        value.length != 3 ||
        !value.keys.toSet().containsAll({'name', 'emphasis', 'placement'})) {
      throw const FormatException('Sponsor display fields are invalid');
    }
    final name = _parseName(value['name']);
    final emphasis = value['emphasis'];
    final placement = value['placement'];
    if (emphasis != 'normal' && emphasis != 'bold') {
      throw const FormatException('Sponsor emphasis is invalid');
    }
    if (placement != 'regular' && placement != 'pinned') {
      throw const FormatException('Sponsor placement is invalid');
    }
    if (placement == 'pinned' &&
        ((section != 'current' && section != 'individual') ||
            emphasis != 'bold')) {
      throw const FormatException('Only individual bold names can be pinned');
    }
    if (section == 'collective' && emphasis != 'normal') {
      throw const FormatException('Collective names use normal emphasis');
    }
    return Sponsor(
      name: name,
      emphasis: emphasis == 'bold'
          ? SponsorEmphasis.bold
          : SponsorEmphasis.normal,
      placement: placement == 'pinned'
          ? SponsorPlacement.pinned
          : SponsorPlacement.regular,
    );
  }

  // This adapter is only for old published feeds. Payment classification for
  // the current feed belongs to synchronization, not the application UI.
  factory Sponsor.fromLegacyJson(Object? value, {required String section}) {
    if (value is! Map) {
      throw const FormatException('Sponsor must be an object');
    }
    final name = _parseName(value['name']);
    final tier = value['tier'];
    final kind = value['kind'] ?? 'monthly';
    final validTiers = section == 'love' ? const {10} : const {30, 80, 200};
    if (tier is! int || !validTiers.contains(tier)) {
      throw const FormatException('Legacy sponsor tier is invalid');
    }
    if (kind != 'monthly' && kind != 'oneTime') {
      throw const FormatException('Legacy sponsor kind is invalid');
    }
    return Sponsor(
      name: name,
      emphasis: kind == 'monthly' && tier >= 80
          ? SponsorEmphasis.bold
          : SponsorEmphasis.normal,
      placement: section == 'featured' && tier == 200 && kind == 'monthly'
          ? SponsorPlacement.pinned
          : SponsorPlacement.regular,
    );
  }

  final String name;
  final SponsorEmphasis emphasis;
  final SponsorPlacement placement;

  static String _parseName(Object? value) {
    if (value is! String ||
        value.trim().isEmpty ||
        value.runes.length > 40 ||
        value.runes.any((character) => character < 32)) {
      throw const FormatException('Sponsor name must be a valid nickname');
    }
    return value.trim();
  }
}

class SponsorCatalog {
  const SponsorCatalog({
    this.current = const [],
    this.historical = const [],
    this.collective = const [],
    List<Sponsor>? individual,
    this.sourceUpdates = const {},
  }) : _individual = individual;

  factory SponsorCatalog.fromJson(Object? value) {
    if (value is! Map) {
      throw const FormatException('Sponsor catalog must be an object');
    }
    final schemaVersion = value['schemaVersion'];
    final sections = value['sections'];
    if (schemaVersion == 4) {
      if (sections is! Map ||
          sections.length != 2 ||
          !sections.keys.toSet().containsAll({'individual', 'collective'})) {
        throw const FormatException(
          'Sponsor acknowledgement sections are invalid',
        );
      }
      final updates = value['sourceUpdates'];
      final sourceUpdates = <String, DateTime>{};
      if (updates != null) {
        if (updates is! Map ||
            updates.keys.any((key) => key != 'afdian' && key != 'kofi')) {
          throw const FormatException('Sponsor source updates are invalid');
        }
        for (final entry in updates.entries) {
          final raw = entry.value;
          final timestamp = raw is String ? DateTime.tryParse(raw) : null;
          if (timestamp == null) {
            throw const FormatException(
              'Sponsor source update time is invalid',
            );
          }
          sourceUpdates[entry.key as String] = timestamp;
        }
      }
      return SponsorCatalog(
        individual: _parseList(sections['individual'], 'individual'),
        collective: _parseList(sections['collective'], 'collective'),
        sourceUpdates: Map.unmodifiable(sourceUpdates),
      );
    }
    if (schemaVersion == 3) {
      if (sections is! Map ||
          sections.length != 3 ||
          !sections.keys.toSet().containsAll({
            'current',
            'historical',
            'collective',
          })) {
        throw const FormatException('Sponsor display sections are invalid');
      }
      return SponsorCatalog(
        current: _parseList(sections['current'], 'current'),
        historical: _parseList(sections['historical'], 'historical'),
        collective: _parseList(sections['collective'], 'collective'),
      );
    }
    if (schemaVersion != null && schemaVersion != 1 && schemaVersion != 2) {
      throw const FormatException('Sponsor catalog version is unsupported');
    }
    if (sections != null) {
      if (sections is! Map) {
        throw const FormatException('Sponsor sections must be an object');
      }
      return SponsorCatalog(
        current: List.unmodifiable([
          ..._parseLegacyList(sections['featured'], 'featured'),
          ..._parseLegacyList(sections['current'], 'current'),
        ]),
        collective: _parseLegacyList(sections['love'], 'love'),
        historical: _parseLegacyList(sections['historical'], 'historical'),
      );
    }

    final flat = value['sponsors'];
    if (flat == null) return const SponsorCatalog();
    if (flat is! List) {
      throw const FormatException('Legacy sponsors must be a list');
    }
    final pinned = <Sponsor>[];
    final regular = <Sponsor>[];
    for (final raw in flat) {
      final sponsor = Sponsor.fromLegacyJson(
        raw,
        section: raw is Map && raw['tier'] == 200 ? 'featured' : 'current',
      );
      (sponsor.placement == SponsorPlacement.pinned ? pinned : regular).add(
        sponsor,
      );
    }
    return SponsorCatalog(current: List.unmodifiable([...pinned, ...regular]));
  }

  final List<Sponsor> current;
  final List<Sponsor> historical;
  final List<Sponsor> collective;
  final List<Sponsor>? _individual;
  final Map<String, DateTime> sourceUpdates;

  bool get hasRecentContributionOrder => _individual != null;

  List<Sponsor> get individual {
    if (_individual != null) return _individual;
    final all = [...current, ...historical];
    return List.unmodifiable([
      ...all.where((sponsor) => sponsor.placement == SponsorPlacement.pinned),
      ...all.where((sponsor) => sponsor.placement != SponsorPlacement.pinned),
    ]);
  }

  bool get isEmpty => individual.isEmpty && collective.isEmpty;

  static List<Sponsor> _parseList(Object? value, String field) {
    if (value is! List) {
      throw FormatException('Sponsor section $field must be a list');
    }
    return List.unmodifiable(
      value.map((sponsor) => Sponsor.fromJson(sponsor, section: field)),
    );
  }

  static List<Sponsor> _parseLegacyList(Object? value, String field) {
    if (value == null) return const [];
    if (value is! List) {
      throw FormatException('Legacy sponsor section $field must be a list');
    }
    return List.unmodifiable(
      value.map((sponsor) => Sponsor.fromLegacyJson(sponsor, section: field)),
    );
  }
}

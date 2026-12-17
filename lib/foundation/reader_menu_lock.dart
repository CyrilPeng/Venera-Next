enum ReaderMenuLockEdge { left, top, right, bottom }

/// Device-local placement, independent of the comic and menu's locked state.
class ReaderMenuLockPosition {
  const ReaderMenuLockPosition(this.edge, {this.fraction = 0.5});

  static const defaultPosition = ReaderMenuLockPosition(
    ReaderMenuLockEdge.right,
  );

  final ReaderMenuLockEdge edge;
  final double fraction;

  double get normalizedFraction =>
      fraction.isFinite ? fraction.clamp(0.0, 1.0) : 0.5;

  factory ReaderMenuLockPosition.fromJson(Object? value) {
    if (value is! Map) return defaultPosition;
    final edge = ReaderMenuLockEdge.values
        .where((edge) => edge.name == value['edge'])
        .firstOrNull;
    if (edge == null) return defaultPosition;
    final fraction = value['fraction'];
    return ReaderMenuLockPosition(
      edge,
      fraction: fraction is num && fraction.isFinite
          ? fraction.toDouble().clamp(0.0, 1.0)
          : 0.5,
    );
  }

  Map<String, Object> toJson() => {
    'edge': edge.name,
    'fraction': normalizedFraction,
  };

  @override
  bool operator ==(Object other) =>
      other is ReaderMenuLockPosition &&
      other.edge == edge &&
      other.normalizedFraction == normalizedFraction;

  @override
  int get hashCode => Object.hash(edge, normalizedFraction);
}

class ReaderMenuLockPreferences {
  const ReaderMenuLockPreferences({
    this.portrait = ReaderMenuLockPosition.defaultPosition,
    this.landscape = ReaderMenuLockPosition.defaultPosition,
    this.hintShown = false,
  });

  static const storageKey = 'readerMenuLock';

  final ReaderMenuLockPosition portrait;
  final ReaderMenuLockPosition landscape;
  final bool hintShown;

  factory ReaderMenuLockPreferences.fromStorage(Map<String, dynamic> data) {
    final value = data[storageKey];
    if (value is! Map || value['version'] != 1) {
      return const ReaderMenuLockPreferences();
    }
    return ReaderMenuLockPreferences(
      portrait: ReaderMenuLockPosition.fromJson(value['portrait']),
      landscape: ReaderMenuLockPosition.fromJson(value['landscape']),
      hintShown: value['hintShown'] == true,
    );
  }

  ReaderMenuLockPosition position({required bool isLandscape}) =>
      isLandscape ? landscape : portrait;

  ReaderMenuLockPreferences withPosition({
    required bool isLandscape,
    required ReaderMenuLockPosition position,
  }) => ReaderMenuLockPreferences(
    portrait: isLandscape ? portrait : position,
    landscape: isLandscape ? position : landscape,
    hintShown: hintShown,
  );

  ReaderMenuLockPreferences withHintShown() => ReaderMenuLockPreferences(
    portrait: portrait,
    landscape: landscape,
    hintShown: true,
  );

  Map<String, Object> toJson() => {
    'version': 1,
    'portrait': portrait.toJson(),
    'landscape': landscape.toJson(),
    'hintShown': hintShown,
  };

  /// Merge only the accepted field at the persistence queue's head.
  static void writePosition(
    Map<String, dynamic> draft, {
    required bool isLandscape,
    required ReaderMenuLockPosition position,
  }) {
    draft[storageKey] = ReaderMenuLockPreferences.fromStorage(
      draft,
    ).withPosition(isLandscape: isLandscape, position: position).toJson();
  }

  static void markHintShown(Map<String, dynamic> draft) {
    draft[storageKey] = ReaderMenuLockPreferences.fromStorage(
      draft,
    ).withHintShown().toJson();
  }
}

typedef ReaderMenuLockPositionWriter =
    Future<void> Function({
      required bool isLandscape,
      required ReaderMenuLockPosition position,
    });

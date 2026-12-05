import 'package:flutter/material.dart';
import 'package:venera_next/foundation/reader_menu_lock.dart';
import 'package:venera_next/foundation/translations.dart';

String readerMenuLockEdgeLabel(ReaderMenuLockEdge edge) => switch (edge) {
  ReaderMenuLockEdge.left => 'Move lock to left edge'.tl,
  ReaderMenuLockEdge.top => 'Move lock to top edge'.tl,
  ReaderMenuLockEdge.right => 'Move lock to right edge'.tl,
  ReaderMenuLockEdge.bottom => 'Move lock to bottom edge'.tl,
};

IconData _edgeIcon(ReaderMenuLockEdge edge) => switch (edge) {
  ReaderMenuLockEdge.left => Icons.west,
  ReaderMenuLockEdge.top => Icons.north,
  ReaderMenuLockEdge.right => Icons.east,
  ReaderMenuLockEdge.bottom => Icons.south,
};

String _shortEdgeLabel(ReaderMenuLockEdge edge) => switch (edge) {
  ReaderMenuLockEdge.left => 'Left edge'.tl,
  ReaderMenuLockEdge.top => 'Top edge'.tl,
  ReaderMenuLockEdge.right => 'Right edge'.tl,
  ReaderMenuLockEdge.bottom => 'Bottom edge'.tl,
};

Future<ReaderMenuLockPosition?> showReaderMenuLockPositionDialog(
  BuildContext context, {
  required ReaderMenuLockPosition position,
  required bool isLandscape,
}) => showDialog<ReaderMenuLockPosition>(
  context: context,
  builder: (context) => LayoutBuilder(
    builder: (context, constraints) {
      // Dialog margins and content padding occupy 112 dp horizontally.
      final width = (constraints.maxWidth - 112).clamp(0.0, 512.0);
      return AlertDialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 32, vertical: 24),
        title: Text('Menu lock position'.tl),
        scrollable: true,
        content: SizedBox(
          width: width,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                isLandscape
                    ? 'Position for landscape on this device'.tl
                    : 'Position for portrait on this device'.tl,
              ),
              const SizedBox(height: 12),
              _PositionChoices(position: position, width: width),
            ],
          ),
        ),
        actions: [
          TextButton(
            key: const ValueKey('reader-menu-lock-reset'),
            onPressed: () => Navigator.of(
              context,
            ).pop(ReaderMenuLockPosition.defaultPosition),
            child: Text('Reset lock position'.tl),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text('Close'.tl),
          ),
        ],
      );
    },
  ),
);

/// Uses a resolved width so the dialog can measure its content intrinsically.
class _PositionChoices extends StatelessWidget {
  const _PositionChoices({required this.position, required this.width});
  final ReaderMenuLockPosition position;
  final double width;

  @override
  Widget build(BuildContext context) {
    final wide = width >= 420;
    Widget choice(ReaderMenuLockEdge edge) {
      final selected = edge == position.edge;
      final label = Text(
        _shortEdgeLabel(edge),
        semanticsLabel: readerMenuLockEdgeLabel(edge),
      );
      void select() => Navigator.of(context).pop(ReaderMenuLockPosition(edge));
      if (!wide) {
        return ListTile(
          key: ValueKey('reader-menu-lock-place-${edge.name}'),
          contentPadding: EdgeInsets.zero,
          minTileHeight: 48,
          leading: Icon(_edgeIcon(edge)),
          title: label,
          selected: selected,
          trailing: selected ? const Icon(Icons.check) : null,
          onTap: select,
        );
      }
      final colors = Theme.of(context).colorScheme;
      return SizedBox(
        width: (width - 8) / 2,
        child: Semantics(
          selected: selected,
          child: OutlinedButton.icon(
            key: ValueKey('reader-menu-lock-place-${edge.name}'),
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(0, 48),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
              backgroundColor: selected ? colors.secondaryContainer : null,
              foregroundColor: selected ? colors.onSecondaryContainer : null,
            ),
            onPressed: select,
            icon: Icon(selected ? Icons.check : _edgeIcon(edge)),
            label: label,
          ),
        ),
      );
    }

    final choices = [
      for (final edge in [
        ReaderMenuLockEdge.left,
        ReaderMenuLockEdge.right,
        ReaderMenuLockEdge.top,
        ReaderMenuLockEdge.bottom,
      ])
        choice(edge),
    ];
    return wide
        ? Wrap(spacing: 8, runSpacing: 8, children: choices)
        : Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: choices,
          );
  }
}

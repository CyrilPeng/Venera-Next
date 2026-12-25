import 'package:venera_next/features/comic_source/comic_source_api.dart';
import 'package:venera_next/features/history/history_api.dart';
import 'package:venera_next/foundation/translations.dart';

/// The details badge uses the source's group, independent of display order.
String comicLastReadingText(History history, ComicChapters? chapters) {
  final label = 'Last Reading'.tl;
  final page = 'P${history.page > 0 ? history.page : 1}';
  if (chapters == null || history.ep < 1) {
    return '$label: $page';
  }

  // Continue reading restores numeric coordinates, even after a group rename
  // or reorder. Legacy records without a group already use a flattened index.
  final group = chapters.isGrouped ? history.group : null;
  if (group != null && (group < 1 || group > chapters.groupCount)) {
    return '$label: $page';
  }
  final index = chapters.chapterIndex(history.ep, group: group);
  if (index < 1 || index > chapters.length) return '$label: $page';
  final position = chapters.positionAt(index);
  // A shortened or empty group can spill into the next group when flattened.
  if (group != null && position.group != group) return '$label: $page';
  final groupName = position.group == null
      ? null
      : chapters.groups.elementAt(position.group! - 1);
  final entries = groupName == null
      ? chapters.allChapters
      : chapters.getGroup(groupName);
  final title = entries[position.id];
  final progress = 'Chapter @ep'.tlParams({
    'ep': '${position.chapter}/${position.groupLength}',
  });
  final parts = [
    if (groupName != null && groupName.trim().isNotEmpty) groupName,
    progress,
    if (title != null && title.trim().isNotEmpty) title,
    page,
  ];
  return '$label: ${parts.join(' - ')}';
}

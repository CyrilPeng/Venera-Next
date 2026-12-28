import 'package:venera_next/features/comic_source/comic_source_api.dart';
import 'package:venera_next/foundation/appdata.dart';
import 'package:venera_next/foundation/log.dart';

const searchLanguageFilterSourceKeys = {'nhentai', 'ehentai'};

const _tagFilters = 'searchTagFilters';

List<String> sourceSearchDefaults(
  String sourceKey,
  List<SearchOptions> options,
) {
  final filters = appdata.implicitData[_tagFilters];
  final stored = filters is Map ? filters[sourceKey] : null;
  return [
    for (final option in options)
      if (option.isTagInput && stored is Map && stored[option.field] is String)
        stored[option.field] as String
      else
        option.defaultValue,
  ];
}

Future<void> rememberSearchTags(String sourceKey, List<String> values) async {
  final options = ComicSource.find(sourceKey)?.searchPageData?.searchOptions;
  if (options == null || values.length != options.length) return;
  final tags = {
    for (var i = 0; i < options.length; i++)
      if (options[i].isTagInput) options[i].field!: values[i],
  };
  if (tags.isEmpty) return;
  try {
    await appdata.updateImplicit<void>((draft) {
      final filters = draft[_tagFilters];
      draft[_tagFilters] = {if (filters is Map) ...filters, sourceKey: tags};
    });
  } catch (error, stack) {
    Log.error('Save search tags', error, stack);
  }
}

String applySearchLanguageFilter(
  String text, {
  required String sourceKey,
  required String setting,
}) {
  if (setting == 'none') {
    return text;
  }
  if (!searchLanguageFilterSourceKeys.contains(sourceKey)) {
    return text;
  }
  if (text.contains('language:')) {
    return text;
  }
  return '$text language:$setting';
}

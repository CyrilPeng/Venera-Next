import 'dart:collection';
import 'dart:convert';

import 'package:venera_next/foundation/log.dart';
import 'package:venera_next/foundation/res.dart';

import 'source.dart';
import 'models.dart';
import 'types.dart';

import 'source_parser_context.dart';

class SourceSearchParser {
  const SourceSearchParser(this.context);
  final SourceParserContext context;

  static List<SearchOptions> parseOptions(Object? raw) {
    if (raw is! List) return [];
    final options = <SearchOptions>[];
    final fields = <String>{};
    for (final element in raw) {
      if (element is! Map) {
        options.add(SearchOptions(LinkedHashMap(), '', 'invalid', ''));
        continue;
      }
      final type = element['type'] ?? 'select';
      if (type == 'tag-input') {
        final rawField = element['field'];
        final field = rawField is String ? rawField.trim() : '';
        final label = element['label'];
        final valid =
            field.isNotEmpty &&
            label is String &&
            label.trim().isNotEmpty &&
            fields.add(field);
        // Even a hidden declaration occupies its original argument slot.
        options.add(
          SearchOptions(
            LinkedHashMap(),
            valid ? label : '',
            type,
            element['default'] is String ? element['default'] : null,
            valid ? field : null,
          ),
        );
        continue;
      }
      LinkedHashMap<String, String> map = LinkedHashMap<String, String>();
      for (var option in element["options"] ?? const []) {
        if (option is! String || option.isEmpty || !option.contains("-")) {
          continue;
        }
        var split = option.split("-");
        var key = split.removeAt(0);
        var value = split.join("-");
        map[key] = value;
      }
      final rawDefault = element['default'];
      options.add(
        SearchOptions(
          map,
          element["label"],
          type,
          rawDefault == null ? null : jsonEncode(rawDefault),
        ),
      );
    }

    return options;
  }

  SearchPageData? loadSearchData() {
    if (!context.checkExists("search")) return null;
    final options = parseOptions(context.getValue("search.optionList"));
    SearchFunction? loadPage;

    SearchNextFunction? loadNext;

    if (context.checkExists('search.load')) {
      loadPage = (keyword, page, searchOption) async {
        try {
          return await context.runReadCodeToCompletion<Res<List<Comic>>>("""
          ${context.sourceExpression}.search.load(
            ${jsonEncode(keyword)}, ${jsonEncode(searchOption)}, ${jsonEncode(page)})
        """, consume: (res) => context.parseComicListResult(res, 'maxPage'));
        } catch (e, s) {
          Log.error("Network", "$e\n$s");
          return context.failureResult(e, s);
        }
      };
    } else {
      loadNext = (keyword, next, searchOption) async {
        try {
          return await context.runReadCodeToCompletion<Res<List<Comic>>>("""
          ${context.sourceExpression}.search.loadNext(
            ${jsonEncode(keyword)}, ${jsonEncode(searchOption)}, ${jsonEncode(next)})
        """, consume: (res) => context.parseComicListResult(res, 'next'));
        } catch (e, s) {
          Log.error("Network", "$e\n$s");
          return context.failureResult(e, s);
        }
      };
    }

    return SearchPageData(options, loadPage, loadNext);
  }

  TagSuggestionSelectFunc? parseTagSuggestionSelectFunc() {
    if (!context.checkExists("search.onTagSuggestionSelected")) {
      return null;
    }
    return (namespace, tag) {
      return context.consumeSynchronous(
        () => context.runOwnedCode("""
          ${context.sourceExpression}.search.onTagSuggestionSelected(
            ${jsonEncode(namespace)}, ${jsonEncode(tag)})
        """),
        (res) => res is String ? res : "$namespace:$tag",
      );
    };
  }
}

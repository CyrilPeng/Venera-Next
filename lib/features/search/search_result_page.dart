import 'package:venera_next/foundation/application_preferences.dart';
import 'package:venera_next/foundation/global_preference_store.dart';
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:venera_next/components/appbar.dart';
import 'package:venera_next/components/message.dart';
import 'package:venera_next/components/select.dart';
import 'package:venera_next/features/comic_widgets/comic_widgets.dart';
import 'package:venera_next/foundation/app_locale.dart';
import 'package:venera_next/foundation/appdata.dart';
import 'package:venera_next/foundation/context.dart';
import 'package:venera_next/features/comic_source/comic_source.dart';
import 'package:venera_next/foundation/global_state.dart';
import 'package:venera_next/foundation/log.dart';
import 'package:venera_next/foundation/extensions.dart';
import 'package:venera_next/foundation/translations.dart';
import 'package:venera_next/foundation/widget_utils.dart';
import 'package:venera_next/routing/discovery_catalog.dart';

import 'network_favorite_batch.dart';
import 'search_filter.dart';
import 'search_page.dart';

class SearchResultPage extends StatefulWidget {
  const SearchResultPage({
    super.key,
    required this.text,
    required this.sourceKey,
    this.options,
    this.recordHistory = true,
  });

  final String text;

  final String sourceKey;

  final List<String>? options;

  /// Source changes keep the same query and should not add a duplicate entry
  /// to the search history.
  final bool recordHistory;

  @override
  State<SearchResultPage> createState() => _SearchResultPageState();
}

class _SearchResultPageState extends State<SearchResultPage> {
  late SearchBarController controller;

  late String sourceKey;

  late List<String> options;

  late String text;

  // Keep the submitted query separate from source-specific additions. Never
  // strip a language qualifier the user actually entered.
  late String _enteredQuery;

  OverlayEntry? get suggestionOverlay => suggestionsController.entry;

  late _SuggestionsController suggestionsController;

  String _queryFromField(String value) => value == text ? _enteredQuery : value;

  void search([String? text]) {
    if (text != null) {
      if (suggestionsController.entry != null) {
        suggestionsController.remove();
      }
      _enteredQuery = _queryFromField(text);
      text = _applyConfiguredLanguageFilter(_enteredQuery);
      setState(() {
        this.text = text!;
      });
      unawaited(_recordSearchHistory(text));
      controller.currentText = text;
    }
  }

  Future<void> _recordSearchHistory(String text) async {
    try {
      await appdata.addSearchHistory(text);
    } catch (error, stack) {
      Log.error('Search history', error, stack);
      if (mounted) context.showMessage(message: error.toString());
    }
  }

  void onChanged(String s) {
    if (ComicSource.find(sourceKey)?.enableTagsSuggestions != true) {
      return;
    }
    suggestionsController.findSuggestions();
    if (suggestionOverlay != null) {
      if (suggestionsController.suggestions.isEmpty) {
        suggestionsController.remove();
      } else {
        suggestionsController.updateWidget();
      }
    } else if (suggestionsController.suggestions.isNotEmpty) {
      suggestionsController.entry = OverlayEntry(
        builder: (context) {
          return Positioned(
            top: context.padding.top + 56,
            left: 0,
            right: 0,
            bottom: 0,
            child: Material(
              child: _Suggestions(controller: suggestionsController),
            ),
          );
        },
      );
      Overlay.of(context).insert(suggestionOverlay!);
    }
  }

  @override
  void dispose() {
    Future.microtask(() {
      suggestionsController.remove();
    });
    super.dispose();
  }

  String _applyConfiguredLanguageFilter(String text) {
    return applySearchLanguageFilter(
      text,
      sourceKey: sourceKey,
      setting: GlobalPreferenceStore(
        appdata.settings,
      ).read(DiscoveryPreferences.autoAddLanguageFilter),
    );
  }

  @override
  void initState() {
    sourceKey = widget.sourceKey;
    _enteredQuery = widget.text;
    text = _applyConfiguredLanguageFilter(_enteredQuery);
    controller = SearchBarController(currentText: text, onSearch: search);
    options = widget.options ?? const [];
    validateOptions();
    if (widget.recordHistory) {
      unawaited(_recordSearchHistory(text));
    }
    suggestionsController = _SuggestionsController(controller, sourceKey);
    super.initState();
  }

  void validateOptions() {
    var source = ComicSource.find(sourceKey);
    if (source == null) {
      return;
    }
    var searchOptions = source.searchPageData?.searchOptions;
    if (searchOptions == null) {
      return;
    }
    if (options.length != searchOptions.length) {
      options = sourceSearchDefaults(sourceKey, searchOptions);
    }
  }

  @override
  Widget build(BuildContext context) {
    final source = ComicSource.find(sourceKey);
    final data = source?.searchPageData;
    if (data == null) {
      return Column(
        children: [
          AppSearchBar(controller: controller, action: buildAction()),
          Expanded(child: Center(child: Text('No sources found'.tl))),
        ],
      );
    }
    return ComicList(
      key: ValueKey((sourceKey, text, jsonEncode(options))),
      networkFavoriteSelection:
          source != null &&
              source.isLogged &&
              supportsNetworkFavoriteBatch(source.favoriteData)
          ? (
              sourceKey: source.key,
              add: (context, comics, current, progress) =>
                  showNetworkFavoriteBatchDialog(
                    context,
                    source: source,
                    comics: comics,
                    isCurrent: current,
                    onProgress: progress,
                  ),
            )
          : null,
      errorLeading: AppSearchBar(controller: controller, action: buildAction()),
      buildFavoriteSelectionLeading: (selectComics) => SliverSearchBar(
        controller: controller,
        onChanged: onChanged,
        action: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            buildAction(),
            IconButton(
              tooltip: 'Select comics'.tl,
              icon: const Icon(Icons.checklist),
              onPressed: selectComics == null
                  ? null
                  : () {
                      controller.currentText = controller.text;
                      suggestionsController.remove();
                      FocusManager.instance.primaryFocus?.unfocus();
                      selectComics();
                    },
            ),
          ],
        ),
      ),
      loadPage: data.loadPage == null
          ? null
          : (i) {
              return data.loadPage!(text, i, options);
            },
      loadNext: data.loadNext == null
          ? null
          : (i) {
              return data.loadNext!(text, i, options);
            },
    );
  }

  Widget buildAction() {
    return Tooltip(
      message: "Settings".tl,
      child: IconButton(
        icon: const Icon(Icons.tune),
        onPressed: () async {
          if (suggestionOverlay != null) {
            suggestionsController.remove();
          }

          // The field can contain a new query even before Enter is pressed.
          final query = _queryFromField(controller.text);
          final result = await showDialog<_SearchSelection>(
            context: context,
            useRootNavigator: true,
            builder: (_) => _SearchSettingsDialog(
              initial: (sourceKey: sourceKey, options: options),
            ),
          );
          if (!mounted || result == null) return;
          final sourceChanged = result.sourceKey != sourceKey;
          if (!sourceChanged && options.isEqualTo(result.options)) return;
          if (sourceChanged &&
              !enabledSearchSources().any((s) => s.key == result.sourceKey)) {
            return;
          }
          unawaited(
            rememberSearchTags(
              result.sourceKey,
              result.options,
              previous: sourceChanged ? null : options,
            ),
          );
          if (sourceChanged) {
            // Keep the previous source result on the navigation stack.  A
            // source switch is a new search context, so the system back
            // button should return to the result that was visible before the
            // switch instead of jumping all the way back to the search form.
            unawaited(
              context.to(
                () => SearchResultPage(
                  text: query,
                  sourceKey: result.sourceKey,
                  options: result.options,
                  recordHistory: false,
                ),
              ),
            );
            return;
          }
          setState(() {
            options = result.options;
            _enteredQuery = query;
            text = _applyConfiguredLanguageFilter(_enteredQuery);
            controller.currentText = text;
          });
        },
      ),
    );
  }
}

class _SuggestionsController {
  _SuggestionsState? _state;

  final SearchBarController controller;

  final String sourceKey;

  OverlayEntry? entry;

  void updateWidget() {
    _state?.update();
  }

  void remove() {
    entry?.remove();
    entry = null;
  }

  var suggestions = <Pair<String, TranslationType>>[];

  void findSuggestions() {
    var text = controller.text.split(" ").last;
    var suggestions = this.suggestions;

    suggestions.clear();

    bool check(String text, String key, String value) {
      if (text.removeAllBlank == "") {
        return false;
      }
      if (key.length >= text.length && key.substring(0, text.length) == text ||
          (key.contains(" ") &&
              key.split(" ").last.length >= text.length &&
              key.split(" ").last.substring(0, text.length) == text)) {
        return true;
      } else if (value.length >= text.length && value.contains(text)) {
        return true;
      }
      return false;
    }

    void find(Map<String, String> map, TranslationType type) {
      for (var element in map.entries) {
        if (suggestions.length > 200) {
          break;
        }
        if (check(text, element.key, element.value)) {
          suggestions.add(Pair(element.key, type));
        }
      }
    }

    find(TagsTranslation.femaleTags, TranslationType.female);
    find(TagsTranslation.maleTags, TranslationType.male);
    find(TagsTranslation.parodyTags, TranslationType.parody);
    find(TagsTranslation.characterTranslations, TranslationType.character);
    find(TagsTranslation.otherTags, TranslationType.other);
    find(TagsTranslation.mixedTags, TranslationType.mixed);
    find(TagsTranslation.languageTranslations, TranslationType.language);
    find(TagsTranslation.artistTags, TranslationType.artist);
    find(TagsTranslation.groupTags, TranslationType.group);
    find(TagsTranslation.cosplayerTags, TranslationType.cosplayer);
  }

  _SuggestionsController(this.controller, this.sourceKey);
}

class _Suggestions extends StatefulWidget {
  const _Suggestions({required this.controller});

  final _SuggestionsController controller;

  @override
  State<_Suggestions> createState() => _SuggestionsState();
}

class _SuggestionsState extends State<_Suggestions> {
  void update() {
    setState(() {});
  }

  @override
  void initState() {
    widget.controller._state = this;
    super.initState();
  }

  @override
  void didUpdateWidget(covariant _Suggestions oldWidget) {
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller._state = null;
      widget.controller._state = this;
    }
    super.didUpdateWidget(oldWidget);
  }

  @override
  Widget build(BuildContext context) {
    return buildSuggestions(context);
  }

  Widget buildSuggestions(BuildContext context) {
    bool showMethod = MediaQuery.of(context).size.width < 600;
    bool showTranslation = appLocale.languageCode == "zh";

    Widget buildItem(Pair<String, TranslationType> value) {
      var subTitle = TagsTranslation.translationTagWithNamespace(
        value.left,
        value.right.name,
      );
      return ListTile(
        title: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Expanded(child: Text(value.left, maxLines: 2)),
            if (!showMethod) const SizedBox(width: 12),
            if (!showMethod && showTranslation)
              Text(
                subTitle,
                style: TextStyle(
                  fontSize: 14,
                  color: Theme.of(context).colorScheme.outline,
                ),
              ),
          ],
        ),
        subtitle: (showMethod && showTranslation) ? Text(subTitle) : null,
        trailing: Text(value.right.name, style: const TextStyle(fontSize: 13)),
        onTap: () => onSelected(value.left, value.right),
      );
    }

    return Column(
      children: [
        ListTile(
          leading: const Icon(Icons.hub_outlined),
          title: Text("Suggestions".tl),
          trailing: Tooltip(
            message: "Clear".tl,
            child: IconButton(
              icon: const Icon(Icons.clear_all),
              onPressed: () {
                widget.controller.suggestions.clear();
                widget.controller.remove();
              },
            ),
          ),
        ),
        Expanded(
          child: ListView.builder(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            itemCount: widget.controller.suggestions.length,
            itemBuilder: (context, index) =>
                buildItem(widget.controller.suggestions[index]),
          ),
        ),
      ],
    );
  }

  bool check(String text, String key, String value) {
    if (text.removeAllBlank == "") {
      return false;
    }
    if (key.length >= text.length && key.substring(0, text.length) == text ||
        (key.contains(" ") &&
            key.split(" ").last.length >= text.length &&
            key.split(" ").last.substring(0, text.length) == text)) {
      return true;
    } else if (value.length >= text.length && value.contains(text)) {
      return true;
    }
    return false;
  }

  void onSelected(String text, TranslationType? type) {
    var controller = widget.controller.controller;
    var words = controller.text.split(" ");
    if (words.length >= 2 &&
        check(
          "${words[words.length - 2]} ${words[words.length - 1]}",
          text,
          text.translateTagsToCN,
        )) {
      controller.text = controller.text.replaceLast(
        "${words[words.length - 2]} ${words[words.length - 1]}",
        "",
      );
    } else {
      controller.text = controller.text.replaceLast(
        words[words.length - 1],
        "",
      );
    }
    final source = ComicSource.find(widget.controller.sourceKey);
    String insert;
    if (source?.onTagSuggestionSelected != null) {
      insert = source!.onTagSuggestionSelected!(type?.name ?? '', text);
    } else {
      var t = text;
      if (t.contains(' ')) t = "'$t'";
      insert = type != null ? "${type.name}:$t" : t;
    }
    controller.text += "$insert ";
    widget.controller.suggestions.clear();
    widget.controller.remove();
  }
}

typedef _SearchSelection = ({String sourceKey, List<String> options});

class _SearchSettingsDialog extends StatefulWidget {
  const _SearchSettingsDialog({required this.initial});

  final _SearchSelection initial;

  @override
  State<_SearchSettingsDialog> createState() => _SearchSettingsDialogState();
}

class _SearchSettingsDialogState extends State<_SearchSettingsDialog> {
  late String searchTarget;

  late List<String> options;

  @override
  void initState() {
    super.initState();
    searchTarget = widget.initial.sourceKey;
    options = List.of(widget.initial.options);
  }

  @override
  Widget build(BuildContext context) {
    final sources = enabledSearchSources();
    return ContentDialog(
      title: "Settings".tl,
      content: Column(
        children: [
          ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 16),
            title: Text("Search in".tl),
          ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: sources.map((e) {
              return OptionChip(
                text: e.name,
                isSelected: searchTarget == e.key,
                onTap: () {
                  if (searchTarget == e.key ||
                      !enabledSearchSources().contains(e)) {
                    return;
                  }
                  setState(() {
                    searchTarget = e.key;
                    final searchOptions =
                        e.searchPageData!.searchOptions ??
                        const <SearchOptions>[];
                    options = searchTarget == widget.initial.sourceKey
                        ? List.of(widget.initial.options)
                        : sourceSearchDefaults(searchTarget, searchOptions);
                  });
                },
              );
            }).toList(),
          ).fixWidth(double.infinity).paddingHorizontal(16),
          buildSearchOptions(),
          const SizedBox(height: 24),
          FilledButton(
            child: Text("Confirm".tl),
            onPressed: () {
              context.pop<_SearchSelection>((
                sourceKey: searchTarget,
                options: List.unmodifiable(options),
              ));
            },
          ),
        ],
      ).fixWidth(double.infinity),
    );
  }

  Widget buildSearchOptions() {
    var children = <Widget>[];

    final searchOptions =
        ComicSource.find(searchTarget)?.searchPageData?.searchOptions ??
        <SearchOptions>[];
    if (searchOptions.length != options.length) {
      options = sourceSearchDefaults(searchTarget, searchOptions);
    }
    if (searchOptions.isEmpty) {
      return const SizedBox();
    }
    for (int i = 0; i < searchOptions.length; i++) {
      final option = searchOptions[i];
      children.add(
        SearchOptionWidget(
          key: ValueKey((searchTarget, option.field, i)),
          option: option,
          value: options[i],
          onChanged: (value) {
            setState(() {
              options[i] = value;
            });
          },
          sourceKey: searchTarget,
        ),
      );
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: children,
      ),
    );
  }
}

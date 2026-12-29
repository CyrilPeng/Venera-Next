import 'package:venera_next/routing/discovery_catalog.dart';
import "package:flutter/material.dart";
import 'package:shimmer_animation/shimmer_animation.dart';
import "package:venera_next/components/appbar.dart";
import "package:venera_next/components/gesture.dart";
import "package:venera_next/components/scroll.dart";
import "package:venera_next/features/comic_widgets/comic_widgets.dart";
import "package:venera_next/foundation/appdata.dart";
import "package:venera_next/foundation/context.dart";
import 'package:venera_next/foundation/log.dart';
import "package:venera_next/features/comic_source/comic_source.dart";
import "package:venera_next/foundation/translations.dart";
import "package:venera_next/foundation/widget_utils.dart";

import "search_result_page.dart";

class CrossSourceSearchButton extends StatelessWidget {
  const CrossSourceSearchButton({
    super.key,
    required this.title,
    required this.sourceKey,
  });

  final String title;
  final String sourceKey;

  @override
  Widget build(BuildContext context) {
    final keyword = title.trim();
    if (keyword.isEmpty) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: Listenable.merge([
        appdata.settings,
        ComicSourceManager.current,
      ]),
      builder: (context, _) {
        if (!enabledSearchSources().any((source) => source.key != sourceKey)) {
          return const SizedBox.shrink();
        }
        return TextButton.icon(
          icon: const Icon(Icons.travel_explore, size: 18),
          label: Text('Search across sources'.tl),
          onPressed: () =>
              context.to(() => AggregatedSearchPage(keyword: keyword)),
        );
      },
    );
  }
}

class AggregatedSearchPage extends StatefulWidget {
  const AggregatedSearchPage({super.key, required this.keyword});

  final String keyword;

  @override
  State<AggregatedSearchPage> createState() => _AggregatedSearchPageState();
}

class _AggregatedSearchPageState extends State<AggregatedSearchPage> {
  final _changes = Listenable.merge([
    appdata.settings,
    ComicSourceManager.current,
  ]);

  late final SearchBarController controller;

  var _keyword = "";

  @override
  void initState() {
    super.initState();
    _keyword = widget.keyword.trim();
    controller = SearchBarController(
      currentText: _keyword,
      onSearch: (text) {
        final query = text.trim();
        if (query.isEmpty || query == _keyword) return;
        setState(() {
          _keyword = query;
          controller.currentText = query;
        });
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return SmoothCustomScrollView(
      slivers: [
        SliverSearchBar(controller: controller),
        ListenableBuilder(
          listenable: _changes,
          builder: (context, _) {
            final sources = enabledSearchSources();
            if (sources.isEmpty || _keyword.isEmpty) {
              return SliverFillRemaining(
                hasScrollBody: false,
                child: Center(
                  child: Text(
                    sources.isEmpty ? 'No Search Sources'.tl : 'Search'.tl,
                  ),
                ),
              );
            }
            return SliverList.builder(
              key: ValueKey(_keyword),
              itemCount: sources.length,
              findChildIndexCallback: (key) {
                if (key is! ObjectKey) return null;
                final index = sources.indexWhere(
                  (source) => identical(source, key.value),
                );
                return index < 0 ? null : index;
              },
              itemBuilder: (context, index) => _SliverSearchResult(
                key: ObjectKey(sources[index]),
                source: sources[index],
                keyword: _keyword,
              ),
            );
          },
        ),
      ],
    );
  }
}

class _SliverSearchResult extends StatefulWidget {
  const _SliverSearchResult({
    required this.source,
    required this.keyword,
    super.key,
  });

  final ComicSource source;

  final String keyword;

  @override
  State<_SliverSearchResult> createState() => _SliverSearchResultState();
}

class _SliverSearchResultState extends State<_SliverSearchResult>
    with AutomaticKeepAliveClientMixin {
  bool isLoading = true;

  static const _kComicHeight = 162.0;

  double get _comicWidth => _kComicHeight * 0.7;

  static const _kLeftPadding = 16.0;

  List<Comic>? comics;

  String? error;

  Future<void> load() async {
    final data = widget.source.searchPageData!;
    final options = (data.searchOptions ?? const <SearchOptions>[])
        .map((e) => e.defaultValue)
        .toList();
    try {
      final reply =
          await (data.loadPage?.call(widget.keyword, 1, options) ??
              data.loadNext?.call(widget.keyword, null, options));
      if (!mounted) return;
      setState(() {
        comics = reply?.dataOrNull;
        error = reply == null ? 'Unknown error'.tl : reply.errorMessage;
        isLoading = false;
      });
    } catch (exception, stack) {
      if (!mounted) return;
      Log.error('Aggregated search', exception, stack);
      setState(() {
        error = 'Unknown error'.tl;
        isLoading = false;
      });
    }
  }

  @override
  void initState() {
    super.initState();
    load();
  }

  Widget buildPlaceHolder() {
    return Container(
      height: _kComicHeight,
      width: _comicWidth,
      margin: const EdgeInsets.only(left: _kLeftPadding),
      decoration: BoxDecoration(
        color: context.colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(8),
      ),
    );
  }

  Widget buildComic(Comic c) {
    return SimpleComicTile(
      comic: c,
      withTitle: true,
    ).paddingLeft(_kLeftPadding).paddingBottom(2);
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final message = error?.startsWith('CloudflareException') == true
        ? 'Cloudflare verification required'.tl
        : error;
    return ClickInkWell(
      onTap: () {
        if (!enabledSearchSources().contains(widget.source)) return;
        context.to(
          () => SearchResultPage(
            text: widget.keyword,
            sourceKey: widget.source.key,
            // Expanding an aggregate result must show the same unfiltered query.
            options: [
              for (final option
                  in widget.source.searchPageData?.searchOptions ??
                      const <SearchOptions>[])
                option.defaultValue,
            ],
          ),
        );
      },
      child: Column(
        children: [
          ListTile(
            mouseCursor: SystemMouseCursors.click,
            title: Text(widget.source.name),
          ),
          if (isLoading)
            SizedBox(
              height: _kComicHeight,
              width: double.infinity,
              child: Shimmer(
                child: LayoutBuilder(
                  builder: (context, constrains) {
                    var itemWidth = _comicWidth + _kLeftPadding;
                    var items = (constrains.maxWidth / itemWidth).ceil();
                    return Stack(
                      children: [
                        Positioned(
                          left: 0,
                          top: 0,
                          bottom: 0,
                          child: Row(
                            children: List.generate(
                              items,
                              (index) => buildPlaceHolder(),
                            ),
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
            )
          else if (error != null || comics == null || comics!.isEmpty)
            SizedBox(
              height: _kComicHeight,
              child: Column(
                children: [
                  Row(
                    children: [
                      const Icon(Icons.error_outline),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          message ?? "No search results found".tl,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                  const Spacer(),
                ],
              ).paddingHorizontal(16),
            )
          else
            SizedBox(
              height: _kComicHeight,
              child: ListView(
                scrollDirection: Axis.horizontal,
                children: [for (var c in comics!) buildComic(c)],
              ),
            ),
        ],
      ).paddingBottom(16),
    );
  }

  @override
  bool get wantKeepAlive => true;
}

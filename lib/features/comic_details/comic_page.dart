import 'package:venera_next/features/history/history_scope.dart';
import 'package:venera_next/features/favorites/favorites_scope.dart';
import 'package:venera_next/components/file_save_task.dart';
import 'package:venera_next/network/request_scope.dart';
import 'dart:async';
import 'package:venera_next/foundation/app.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shimmer_animation/shimmer_animation.dart';
import 'package:venera_next/routing/local_reading.dart';
import 'package:venera_next/routing/page_replacement.dart';
import 'package:venera_next/components/appbar.dart';
import 'package:venera_next/components/gesture.dart';
import 'package:venera_next/components/image_save_binding.dart';
import 'package:venera_next/components/image.dart';
import 'package:venera_next/components/comic_cover.dart';
import 'package:venera_next/components/layout.dart';
import 'package:venera_next/components/loading.dart';
import 'package:venera_next/components/menu.dart';
import 'package:venera_next/components/scroll.dart';
import 'package:venera_next/features/comic_widgets/comic_widgets.dart';
import 'package:venera_next/features/comic_details/action_button.dart';
import 'package:venera_next/features/comic_details/actions.dart';
import 'package:venera_next/features/comic_details/chapters.dart';
import 'package:venera_next/features/comic_details/comments_preview.dart';
import 'package:venera_next/features/comic_details/cover_viewer.dart';
import 'package:venera_next/features/comic_details/thumbnails.dart';
import 'package:venera_next/foundation/app_locale.dart';
import 'package:venera_next/features/comic_source/comic_source.dart';
import 'package:venera_next/foundation/comic_type.dart';
import 'package:venera_next/foundation/comic_cover.dart';
import 'package:venera_next/foundation/consts.dart';
import 'package:venera_next/foundation/context.dart';
import 'package:venera_next/features/history/history.dart';
import 'package:venera_next/foundation/image_provider/cached_image.dart';
import 'package:venera_next/features/local_comics/local_comics.dart';
import 'package:venera_next/foundation/res.dart';
import 'package:venera_next/features/reader/reader.dart';
import 'package:venera_next/foundation/image_provider/read_image.dart';
import 'package:venera_next/foundation/image_save_work.dart';
import 'package:venera_next/foundation/log.dart';
import 'package:venera_next/foundation/translations.dart';
import 'package:venera_next/foundation/widget_utils.dart';

bool isReadOnlyComicInfoNamespace(String namespace) {
  final key = namespace.trim().toLowerCase();
  const readOnlyNamespaces = {
    'views',
    'view',
    'view count',
    'view_count',
    'viewcount',
    '浏览量',
    '浏览次数',
    '观看数',
    '觀看數',
    '阅读量',
    '閱讀量',
    '更新',
    '最後更新',
    '最后更新',
    'update',
    'last update',
  };
  return readOnlyNamespaces.contains(key);
}

class ComicPage extends StatefulWidget {
  const ComicPage({
    super.key,
    required this.id,
    required this.sourceKey,
    this.cover,
    this.useListCover = false,
    this.title,
    this.heroID,
  });

  final String id;

  final String sourceKey;

  final String? cover;

  final bool useListCover;

  final String? title;

  final int? heroID;

  @override
  State<ComicPage> createState() => _ComicPageState();
}

class _ComicPageState extends LoadingState<ComicPage, ComicDetails>
    with ComicPageActions, ContextMenuOwner {
  @override
  Object? get contextMenuIdentity => data;
  late final _saves = ImageSaveWork(
    deliver: (bytes, filename, checkStop) => saveFileForWindow(
      context,
      data: bytes,
      filename: filename,
      checkStop: checkStop,
    ),
    onError: (error, stack) {
      Log.error('Image save', error, stack);
      if (mounted) context.showMessage(message: 'Error'.tl);
    },
  );

  @override
  Widget build(BuildContext context) {
    contextMenus.revalidate();
    return ImageSaveBinding(work: _saves, child: super.build(context));
  }

  @override
  History? history;

  bool showAppbarTitle = false;

  var scrollController = ScrollController();

  bool showFAB = false;
  RequestScope? _coverRefreshScope;

  Future<void> _refreshCover() async {
    final manager = ComicCoverManager.instance;
    final actionContext = context;
    if (manager == null ||
        _coverRefreshScope != null ||
        !isComicActive(comic)) {
      return;
    }
    final target = comic;
    final identity = _coverIdentity;
    final scope = _coverRefreshScope = RequestScope();
    setState(() {});
    try {
      await manager.refresh(
        identity,
        identity.listUrl ?? target.cover,
        parent: scope,
      );
      if (actionContext.mounted && isComicActive(target)) {
        actionContext.showMessage(message: 'Refresh Success'.tl);
      }
    } catch (error, stack) {
      if (error is! RequestCancelled && !scope.isCancelled) {
        Log.error('Cover refresh', error, stack);
        if (actionContext.mounted && isComicActive(target)) {
          actionContext.showMessage(message: 'Refresh Failed'.tl);
        }
      }
    } finally {
      scope.dispose();
      if (identical(_coverRefreshScope, scope)) _coverRefreshScope = null;
      if (mounted) setState(() {});
    }
  }

  @override
  void onReadEnd() {
    if (!mounted) return;
    history = HistoryScope.read(
      context,
    ).find(widget.id, ComicType(widget.sourceKey.hashCode));
    update();
  }

  @override
  Widget buildLoading() {
    return _ComicPageLoadingPlaceHolder(
      cover: widget.cover,
      title: widget.title,
      sourceKey: widget.sourceKey,
      cid: widget.id,
      heroID: widget.heroID,
    );
  }

  @override
  Widget buildError() {
    final isDownloaded =
        LocalManager().find(widget.id, ComicType.fromKey(widget.sourceKey)) !=
        null;
    Widget? action;
    if (isDownloaded) {
      action = FilledButton.tonal(
        child: Text("Read".tl),
        onPressed: () {
          final localComic = LocalManager().find(
            widget.id,
            ComicType.fromKey(widget.sourceKey),
          );
          if (localComic == null) {
            context.showMessage(message: "Local comic not found".tl);
            return;
          }
          openLocalComic(localComic);
        },
      );
    }
    return NetworkError(message: error!, retry: retry, action: action);
  }

  @override
  void initState() {
    scrollController.addListener(onScroll);
    super.initState();
  }

  @override
  void didUpdateWidget(ComicPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.id != widget.id || oldWidget.sourceKey != widget.sourceKey) {
      isFirst = true;
      retry();
    }
  }

  @override
  void dispose() {
    _coverRefreshScope?.cancel();
    scrollController.removeListener(onScroll);
    scrollController.dispose();
    super.dispose();
  }

  @override
  bool isComicActive(ComicDetails value) => mounted && identical(data, value);

  @override
  void update() {
    if (mounted) setState(() {});
  }

  @override
  ComicDetails get comic => data!;

  void onScroll() {
    var offset =
        scrollController.position.pixels -
        scrollController.position.minScrollExtent;
    var showFAB = offset > 0;
    if (showFAB != this.showFAB) {
      setState(() {
        this.showFAB = showFAB;
      });
    }
    if (offset > 100) {
      if (!showAppbarTitle) {
        setState(() {
          showAppbarTitle = true;
        });
      }
    } else {
      if (showAppbarTitle) {
        setState(() {
          showAppbarTitle = false;
        });
      }
    }
  }

  var isFirst = true;

  @override
  Widget buildContent(BuildContext context, ComicDetails data) {
    return Scaffold(
      floatingActionButton: showFAB
          ? FloatingActionButton(
              onPressed: () {
                scrollController.animateTo(
                  0,
                  duration: const Duration(milliseconds: 200),
                  curve: Curves.ease,
                );
              },
              child: const Icon(Icons.arrow_upward),
            )
          : null,
      body: SmoothCustomScrollView(
        controller: scrollController,
        slivers: [
          ...buildTitle(),
          buildActions(),
          buildDescription(),
          buildInfo(),
          buildChapters(),
          buildComments(),
          buildThumbnails(),
          buildRecommend(),
          SliverPadding(
            padding: EdgeInsets.only(
              bottom: context.padding.bottom + 80,
            ), // Add additional padding for FAB
          ),
        ],
      ),
    );
  }

  @override
  Future<Res<ComicDetails>> loadData(RequestScope scope) async {
    if (widget.sourceKey == 'local') {
      var localComic = LocalManager().find(widget.id, ComicType.local);
      if (localComic == null) {
        return const Res.error('Local comic not found');
      }
      var history = HistoryScope.read(context).find(widget.id, ComicType.local);
      if (isFirst) {
        final pageContext = context;
        Future.microtask(() {
          if (!pageContext.mounted || scope.isCancelled) return;
          final onClosed = ReaderSessionScope.onClosedOf(pageContext);
          replaceWithRootPage(pageContext, (_) {
            return Reader(
              onClosed: onClosed,
              type: ComicType.local,
              cid: localComic.id,
              name: localComic.title,
              chapters: localComic.chapters,
              initialPage: history?.page,
              initialChapter: history?.ep,
              initialChapterGroup: history?.group,
              history:
                  history ??
                  History.fromModel(model: localComic, ep: 0, page: 0),
              author: localComic.subTitle ?? '',
              tags: localComic.tags,
            );
          });
        });
        isFirst = false;
      }
      await scope.wait(const Duration(milliseconds: 200));
      return const Res.error('Local comic');
    }
    var comicSource = ComicSource.find(widget.sourceKey);
    if (comicSource == null) {
      return const Res.error('Comic source not found');
    }
    isAddToLocalFav = FavoritesScope.read(
      context,
    ).isExist(widget.id, ComicType(widget.sourceKey.hashCode));
    history = HistoryScope.read(
      context,
    ).find(widget.id, ComicType(widget.sourceKey.hashCode));
    return comicSource.loadComicInfo!(widget.id);
  }

  @override
  Future<void> onDataLoaded(RequestScope scope) async {
    isLiked = comic.isLiked ?? false;
    isFavorite = comic.isFavorite ?? false;
    // For sources with multi-folder favorites, prefer querying folders to get accurate favorite status
    // Some sources may not set isFavorite reliably when multi-folder is enabled
    if (comicSource.favoriteData?.loadFolders != null && comicSource.isLogged) {
      var res = await comicSource.favoriteData!.loadFolders!(comic.id);
      scope.check();
      if (!res.error) {
        if (res.subData is List) {
          var list = List<String>.from(res.subData);
          isFavorite = list.isNotEmpty;
          update();
        }
      }
    }
  }

  Iterable<Widget> buildTitle() sync* {
    yield SliverAppbar(
      title: AnimatedOpacity(
        opacity: showAppbarTitle ? 1.0 : 0.0,
        duration: const Duration(milliseconds: 200),
        child: Text(comic.title),
      ),
      actions: [
        IconButton(
          onPressed: _coverRefreshScope != null
              ? null
              : () => showMoreActions(
                  refreshCover:
                      widget.sourceKey == 'local' ||
                          ComicCoverManager.instance == null
                      ? null
                      : _refreshCover,
                ),
          icon: _coverRefreshScope == null
              ? const Icon(Icons.more_horiz)
              : const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
        ),
      ],
    );

    yield const SliverPadding(padding: EdgeInsets.only(top: 8));

    yield SliverLazyToBoxAdapter(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(width: 16),
          GestureDetector(
            onTap: () => _viewCover(context),
            onLongPress: () => _saveCover(context),
            child: Hero(
              tag: "cover${widget.heroID}",
              child: Container(
                decoration: BoxDecoration(
                  color: context.colorScheme.primaryContainer,
                  borderRadius: BorderRadius.circular(8),
                  boxShadow: [
                    BoxShadow(
                      color: context.colorScheme.outlineVariant,
                      blurRadius: 1,
                      offset: const Offset(0, 1),
                    ),
                  ],
                ),
                height: 144,
                width: 144 * 0.72,
                clipBehavior: Clip.antiAlias,
                child: _cover == null
                    ? const SizedBox()
                    : ComicCoverImage(
                        sourceKey: widget.sourceKey,
                        id: widget.id,
                        url: _cover!,
                        image: _coverProvider!,
                        useListCover: _coverIdentity.listUrl != null,
                        builder: (image) => AnimatedImage(
                          image: image,
                          width: double.infinity,
                          height: double.infinity,
                          gaplessPlayback: true,
                        ),
                      ),
              ),
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SelectableText(comic.title, style: ts.s18),
                if (comic.subTitle != null)
                  SelectableText(
                    comic.subTitle!,
                    style: ts.s14,
                  ).paddingVertical(4),
                Text(
                  (ComicSource.find(comic.sourceKey)?.name) ?? '',
                  style: ts.s12,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget buildActions() {
    bool hasHistory = history != null && (history!.ep > 1 || history!.page > 1);
    bool hasUpdate = FavoritesScope.read(
      context,
    ).hasNewUpdate(comic.id, comic.comicType);

    Widget buildMainButtonChild(IconData icon, String text) {
      return Row(
        mainAxisAlignment: MainAxisAlignment.center,
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 20),
          const SizedBox(width: 8),
          Flexible(
            child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
        ],
      );
    }

    return SliverLazyToBoxAdapter(
      child: Column(
        children: [
          ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            children: [
              if (data!.isLiked != null)
                ComicDetailActionButton(
                  icon: const Icon(Icons.favorite_border),
                  activeIcon: const Icon(Icons.favorite),
                  isActive: isLiked,
                  text:
                      ((data!.likesCount != null)
                              ? (data!.likesCount! + (isLiked ? 1 : 0))
                              : (isLiked ? 'Liked'.tl : 'Like'.tl))
                          .toString(),
                  isLoading: isLiking,
                  onPressed: likeOrUnlike,
                  iconColor: context.useTextColor(Colors.red),
                ),
              ComicDetailActionButton(
                icon: const Icon(Icons.bookmark_outline_outlined),
                activeIcon: const Icon(Icons.bookmark),
                isActive: isFavorite || isAddToLocalFav,
                text: 'Favorite'.tl,
                onPressed: openFavPanel,
                onLongPressed: quickFavorite,
                iconColor: context.useTextColor(Colors.purple),
              ),
              buildReadLaterAction(),
              if (comicSource.commentsLoader != null)
                ComicDetailActionButton(
                  icon: const Icon(Icons.comment),
                  text: (comic.commentCount ?? 'Comments'.tl).toString(),
                  onPressed: showComments,
                  iconColor: context.useTextColor(Colors.green),
                ),
              ComicDetailActionButton(
                icon: Icon(App.isHarmonyOS ? Icons.copy : Icons.share),
                text: App.isHarmonyOS ? 'Copy'.tl : 'Share'.tl,
                onPressed: share,
                iconColor: context.useTextColor(Colors.blue),
              ),
            ],
          ).fixHeight(48),
          Align(
            alignment: Alignment.centerLeft,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: Row(
                children: [
                  Expanded(
                    child: FilledButton.tonal(
                      onPressed: download,
                      child: buildMainButtonChild(
                        Icons.download,
                        "Download".tl,
                      ),
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: hasHistory
                        ? FilledButton(
                            onPressed: continueRead,
                            child: buildMainButtonChild(
                              Icons.menu_book,
                              "Continue".tl,
                            ),
                          )
                        : FilledButton(
                            onPressed: read,
                            child: buildMainButtonChild(
                              Icons.play_circle_outline,
                              "Read".tl,
                            ),
                          ),
                  ),
                ],
              ),
            ),
          ).paddingHorizontal(16).paddingVertical(8),
          if (hasUpdate)
            _StatusPill(
              icon: Icons.update,
              iconColor: context.useTextColor(Colors.deepOrange),
              text: "Updated since last reading".tl,
            ).toAlign(Alignment.centerLeft),
          if (history != null)
            _StatusPill(
              icon: Icons.history,
              iconColor: context.useTextColor(Colors.teal),
              text: _buildLastReadingText(),
            ).toAlign(Alignment.centerLeft),
          const Divider(),
        ],
      ).paddingTop(16),
    );
  }

  String _buildLastReadingText() {
    final currentHistory = history!;
    final page = currentHistory.page <= 0 ? 1 : currentHistory.page;
    final chapters = comic.chapters;
    if (chapters == null || chapters.length == 0) {
      return "${"Last Reading".tl}: P$page";
    }

    String chapterTitle = "E${currentHistory.ep}";
    String chapterProgress;
    String? groupName;

    try {
      if (chapters.isGrouped) {
        final groupIndex = (currentHistory.group ?? 1)
            .clamp(1, chapters.groupCount)
            .toInt();
        final group = chapters.getGroupByIndex(groupIndex - 1);
        final groupChapterIndex = currentHistory.ep
            .clamp(1, group.length)
            .toInt();
        var globalChapterIndex = groupChapterIndex;
        for (int i = 0; i < groupIndex - 1; i++) {
          globalChapterIndex += chapters.getGroupByIndex(i).length;
        }
        chapterTitle = group.values.elementAt(groupChapterIndex - 1);
        chapterProgress = "Chapter @ep".tlParams({
          "ep": "$globalChapterIndex/${chapters.length}",
        });
        groupName = chapters.groups.elementAt(groupIndex - 1);
      } else {
        final chapterIndex = currentHistory.ep
            .clamp(1, chapters.length)
            .toInt();
        chapterTitle = chapters.titles.elementAt(chapterIndex - 1);
        chapterProgress = "Chapter @ep".tlParams({
          "ep": "$chapterIndex/${chapters.length}",
        });
      }
    } catch (_) {
      chapterProgress = "Chapter @ep".tlParams({"ep": currentHistory.ep});
    }

    final parts = [chapterProgress, ?groupName, chapterTitle, "P$page"];
    return "${"Last Reading".tl}: ${parts.join(" - ")}";
  }

  Widget buildDescription() {
    if (comic.description == null || comic.description!.trim().isEmpty) {
      return const SliverPadding(padding: EdgeInsets.zero);
    }
    return SliverLazyToBoxAdapter(
      child: Column(
        children: [
          ListTile(title: Text("Description".tl)),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: SelectableText(comic.description!).fixWidth(double.infinity),
          ),
          const SizedBox(height: 16),
          const Divider(),
        ],
      ),
    );
  }

  Widget buildInfo() {
    if (comic.tags.isEmpty &&
        comic.uploader == null &&
        comic.uploadTime == null &&
        comic.uploadTime == null &&
        comic.maxPage == null) {
      return const SliverPadding(padding: EdgeInsets.zero);
    }

    int i = 0;

    Widget buildTag({
      required String text,
      VoidCallback? onTap,
      void Function(BuildContext context)? onLongPress,
      bool isTitle = false,
    }) {
      Color color;
      if (isTitle) {
        const colors = [
          Colors.blue,
          Colors.cyan,
          Colors.red,
          Colors.pink,
          Colors.purple,
          Colors.indigo,
          Colors.teal,
          Colors.green,
          Colors.lime,
          Colors.yellow,
        ];
        color = context.useBackgroundColor(colors[(i++) % (colors.length)]);
      } else {
        color = context.colorScheme.surfaceContainerLow;
      }

      final borderRadius = BorderRadius.circular(12);

      const padding = EdgeInsets.symmetric(horizontal: 16, vertical: 6);

      if (onTap != null) {
        return Builder(
          builder: (tagContext) {
            return Material(
              color: color,
              borderRadius: borderRadius,
              child: ClickInkWell(
                borderRadius: borderRadius,
                onTap: onTap,
                onLongPress: () {
                  if (onLongPress != null) {
                    onLongPress(tagContext);
                  } else {
                    Clipboard.setData(ClipboardData(text: text));
                    context.showMessage(message: "Copied".tl);
                  }
                },
                onSecondaryTapDown: (details) {
                  contextMenus.show(tagContext, details.globalPosition, [
                    MenuEntry(
                      icon: Icons.remove_red_eye,
                      text: "View".tl,
                      onClick: onTap,
                    ),
                    MenuEntry(
                      icon: Icons.copy,
                      text: "Copy".tl,
                      onClick: () {
                        Clipboard.setData(ClipboardData(text: text));
                        context.showMessage(message: "Copied".tl);
                      },
                    ),
                  ]);
                },
                child: Text(text).padding(padding),
              ),
            );
          },
        );
      } else {
        return Container(
          decoration: BoxDecoration(color: color, borderRadius: borderRadius),
          child: Text(text).padding(padding),
        );
      }
    }

    String formatTime(String time) {
      if (int.tryParse(time) != null) {
        var t = int.tryParse(time);
        if (t! > 1000000000000) {
          return DateTime.fromMillisecondsSinceEpoch(
            t,
          ).toString().substring(0, 19);
        } else {
          return DateTime.fromMillisecondsSinceEpoch(
            t * 1000,
          ).toString().substring(0, 19);
        }
      }
      if (time.contains('T') || time.contains('Z')) {
        var t = DateTime.parse(time);
        return t.toString().substring(0, 19);
      }
      return time;
    }

    Widget buildWrap({required List<Widget> children}) {
      return Wrap(
        runSpacing: 8,
        spacing: 8,
        children: children,
      ).paddingHorizontal(16).paddingBottom(8);
    }

    bool enableTranslation =
        appLocale.languageCode == 'zh' && comicSource.enableTagsTranslate;

    return SliverLazyToBoxAdapter(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ListTile(title: Text("Information".tl)),
          if (comic.stars != null)
            Row(
              children: [
                StarRating(value: comic.stars!, size: 24, onTap: starRating),
                const SizedBox(width: 8),
                Text(comic.stars!.toStringAsFixed(2)),
              ],
            ).paddingLeft(16).paddingVertical(8),
          for (var e in comic.tags.entries)
            buildWrap(
              children: [
                if (e.value.isNotEmpty)
                  buildTag(text: e.key.ts(comicSource.key), isTitle: true),
                for (var tag in e.value)
                  buildTag(
                    text: enableTranslation
                        ? TagsTranslation.translationTagWithNamespace(
                            tag,
                            e.key.toLowerCase(),
                          )
                        : tag,
                    onTap: isReadOnlyComicInfoNamespace(e.key)
                        ? null
                        : () => onTapTag(tag, e.key),
                    onLongPress: isReadOnlyComicInfoNamespace(e.key)
                        ? null
                        : (tagContext) =>
                              onLongPressTag(tag, e.key, tagContext),
                  ),
              ],
            ),
          if (comic.uploader != null)
            buildWrap(
              children: [
                buildTag(text: 'Uploader'.tl, isTitle: true),
                buildTag(text: comic.uploader!),
              ],
            ),
          if (comic.uploadTime != null)
            buildWrap(
              children: [
                buildTag(text: 'Upload Time'.tl, isTitle: true),
                buildTag(text: formatTime(comic.uploadTime!)),
              ],
            ),
          if (comic.updateTime != null)
            buildWrap(
              children: [
                buildTag(text: 'Update Time'.tl, isTitle: true),
                buildTag(text: formatTime(comic.updateTime!)),
              ],
            ),
          if (comic.maxPage != null)
            buildWrap(
              children: [
                buildTag(text: 'Pages'.tl, isTitle: true),
                buildTag(text: comic.maxPage.toString()),
              ],
            ),
          const SizedBox(height: 12),
          const Divider(),
        ],
      ),
    );
  }

  Widget buildChapters() {
    if (comic.chapters == null) {
      return const SliverPadding(padding: EdgeInsets.zero);
    }
    return ComicChaptersView(
      chapters: comic.chapters!,
      history: history,
      readChapter: (chapter) => read(chapter),
    );
  }

  Widget buildThumbnails() {
    if (comic.thumbnails == null && comicSource.loadComicThumbnail == null) {
      return const SliverPadding(padding: EdgeInsets.zero);
    }
    return ComicThumbnails(
      comicId: comic.id,
      sourceKey: widget.sourceKey,
      initialThumbnails: comic.thumbnails ?? const [],
      loadComicThumbnail: comicSource.loadComicThumbnail,
      readPage: (page) => read(null, page),
    );
  }

  Widget buildRecommend() {
    if (comic.recommend == null || comic.recommend!.isEmpty) {
      return const SliverPadding(padding: EdgeInsets.zero);
    }
    return SliverMainAxisGroup(
      slivers: [
        SliverToBoxAdapter(child: ListTile(title: Text("Related".tl))),
        SliverGridComics(comics: comic.recommend!),
      ],
    );
  }

  Widget buildComments() {
    if (comic.comments == null || comic.comments!.isEmpty) {
      return const SliverPadding(padding: EdgeInsets.zero);
    }
    return ComicCommentsPreview(
      comments: comic.comments!,
      showMore: showComments,
      spoiler: ComicSource.find(widget.sourceKey)?.commentCapabilities?.spoiler,
    );
  }

  void _viewCover(BuildContext context) {
    final cover = _cover;
    if (cover == null) {
      return;
    }
    final imageProvider = _coverProvider!;

    context.to(
      () => ComicCoverViewer(
        imageProvider: imageProvider,
        title: comic.title,
        heroTag: "cover${widget.heroID}",
        sourceKey: widget.sourceKey,
        id: widget.id,
        cover: cover,
        useListCover: _coverIdentity.listUrl != null,
      ),
    );
  }

  void _saveCover(BuildContext context) {
    final cover = _cover;
    if (cover == null) return;
    final manager = ComicCoverManager.instance;
    final identity = _coverIdentity;
    final provider =
        validatedComicCoverProvider(
          manager,
          identity,
          manager?.snapshotFor(identity),
        ) ??
        _coverProvider!;
    unawaited(
      _saves.save(
        read: (scope) => readImageProvider(provider, scope: scope),
        name: 'cover',
      ),
    );
  }

  ComicCoverIdentity get _coverIdentity {
    final url = widget.cover;
    final useListCover =
        widget.useListCover &&
        url != null &&
        url.trim().isNotEmpty &&
        !url.startsWith('file://');
    return ComicCoverIdentity(
      widget.sourceKey,
      widget.id,
      listUrl: useListCover ? url : null,
    );
  }

  String? get _cover {
    // Keep a supplied cover while its image is being validated.
    final previous = widget.cover;
    if (previous != null && previous.trim().isNotEmpty) return previous;
    final historyCover = history?.cover;
    if (historyCover != null && historyCover.contains('/')) return historyCover;
    return comic.cover.trim().isEmpty ? null : comic.cover;
  }

  CachedImageProvider? get _coverProvider {
    final cover = _cover;
    if (cover == null) return null;
    return CachedImageProvider(
      cover,
      sourceKey: widget.sourceKey,
      cid: widget.id,
    );
  }
}

class _StatusPill extends StatelessWidget {
  const _StatusPill({
    required this.icon,
    required this.iconColor,
    required this.text,
  });

  final IconData icon;

  final Color iconColor;

  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: context.colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(24),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, color: iconColor),
          const SizedBox(width: 8),
          Flexible(
            child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
          const SizedBox(width: 4),
        ],
      ),
    );
  }
}

class _ComicPageLoadingPlaceHolder extends StatelessWidget {
  const _ComicPageLoadingPlaceHolder({
    this.cover,
    this.title,
    required this.sourceKey,
    required this.cid,
    this.heroID,
  });

  final String? cover;

  final String? title;

  final String sourceKey;

  final String cid;

  final int? heroID;

  @override
  Widget build(BuildContext context) {
    Widget buildContainer(
      double? width,
      double? height, {
      Color? color,
      double? radius,
    }) {
      return Container(
        height: height,
        width: width,
        decoration: BoxDecoration(
          color: color ?? context.colorScheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(radius ?? 4),
        ),
      );
    }

    return Shimmer(
      color: context.isDarkMode ? Colors.grey.shade700 : Colors.white,
      child: Column(
        children: [
          Appbar(title: Text(""), backgroundColor: context.colorScheme.surface),
          const SizedBox(height: 8),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SizedBox(width: 16),
              buildImage(context),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (title != null)
                      Text(title ?? "", style: ts.s18)
                    else
                      buildContainer(200, 25),
                    const SizedBox(height: 8),
                    buildContainer(80, 20),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (context.width < changePoint)
            Row(
              children: [
                Expanded(child: buildContainer(null, 36, radius: 18)),
                const SizedBox(width: 16),
                Expanded(child: buildContainer(null, 36, radius: 18)),
              ],
            ).paddingHorizontal(16),
          const Divider(),
          const SizedBox(height: 8),
          Center(
            child: CircularProgressIndicator(
              strokeWidth: 2.4,
            ).fixHeight(24).fixWidth(24),
          ),
        ],
      ),
    );
  }

  Widget buildImage(BuildContext context) {
    Widget child;
    if (cover?.trim().isNotEmpty == true) {
      child = AnimatedImage(
        image: CachedImageProvider(cover!, sourceKey: sourceKey, cid: cid),
        width: double.infinity,
        height: double.infinity,
        fit: BoxFit.cover,
      );
    } else {
      child = const SizedBox();
    }

    return Hero(
      tag: "cover$heroID",
      child: Container(
        decoration: BoxDecoration(
          color: context.colorScheme.primaryContainer,
          borderRadius: BorderRadius.circular(8),
          boxShadow: [
            BoxShadow(
              color: context.colorScheme.outlineVariant,
              blurRadius: 1,
              offset: const Offset(0, 1),
            ),
          ],
        ),
        height: 144,
        width: 144 * 0.72,
        clipBehavior: Clip.antiAlias,
        child: child,
      ),
    );
  }
}

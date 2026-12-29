import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:photo_view/photo_view.dart';
import 'package:scrollable_positioned_list/scrollable_positioned_list.dart';
import 'package:venera_next/components/gesture.dart';
import 'package:venera_next/features/reader/image_downloads.dart';
import 'package:venera_next/foundation/image_work.dart';
import 'package:venera_next/features/reader/image_position.dart';
import 'package:venera_next/features/reader/comic_image.dart';
import 'package:venera_next/features/reader/auto_reading.dart';
import 'package:venera_next/features/reader/waterfall_flow.dart';
import 'package:venera_next/foundation/context.dart';
import 'package:venera_next/foundation/image_provider/reader_image.dart';
import 'package:venera_next/foundation/reader_border_crop.dart';
import 'package:venera_next/foundation/translations.dart';
import 'package:venera_next/foundation/widget_utils.dart';
import 'package:venera_next/features/reader/waterfall_controller.dart';

import 'continuous_data.dart';
import 'continuous_scroll.dart';
import 'current_image.dart';
import 'image_read.dart';
import 'display_image_provider.dart';
import 'reader_controller.dart';
import 'reader_viewport.dart';
import 'package:venera_next/network/request_scope.dart';
import 'chapter_swipe_indicator.dart';

const Set<PointerDeviceKind> _kTouchLikeDeviceTypes = <PointerDeviceKind>{
  PointerDeviceKind.touch,
  PointerDeviceKind.mouse,
  PointerDeviceKind.stylus,
  PointerDeviceKind.invertedStylus,
  PointerDeviceKind.unknown,
};

class ReaderContinuousView extends StatefulWidget {
  const ReaderContinuousView({
    super.key,
    required this.data,
    required this.imageWork,
    required this.navigation,
    required this.loadChapter,
    required this.chapterId,
    required this.chapterTitle,
    required this.onViewportChanged,
    required this.onUpdate,
    required this.onFloatingButton,
    required this.onCollectImage,
    required this.onActiveChapterChanged,
    required this.onContentLoading,
    required this.onPreviousError,
    required this.onNavigationError,
    required this.readerSize,
    required this.readImage,
  });

  final ReaderContinuousData data;
  final ImageWork imageWork;
  final ReaderController navigation;
  final Future<List<String>> Function(int, RequestScope) loadChapter;
  final String Function(int) chapterId;
  final String Function(int) chapterTitle;
  final void Function(ReaderImageViewController, bool) onViewportChanged;
  final VoidCallback onUpdate;
  final void Function(int) onFloatingButton;
  final VoidCallback onCollectImage;
  final VoidCallback onActiveChapterChanged;
  final void Function(bool) onContentLoading;
  final void Function(Object, StackTrace) onPreviousError;
  final void Function(int, Object, StackTrace) onNavigationError;
  final Size Function() readerSize;
  final Future<Uint8List?> Function(ReaderImageAddress) readImage;

  @override
  State<ReaderContinuousView> createState() => ContinuousModeState();
}

class ContinuousModeState extends State<ReaderContinuousView>
    implements
        ReaderImageViewController,
        ReaderCenteredViewport,
        ReaderScrollNavigationViewport,
        AutoReadingViewport,
        AutoReadingImageViewport {
  late var _imageDownloads = ReaderImageDownloads(work: widget.imageWork);

  ReaderActionImage? _center;
  ReaderContentState? _centerContent;

  @override
  ReaderActionImage? get centeredImage =>
      !_disposed &&
          data.vertical &&
          identical(navigation.content, _centerContent)
      ? _center
      : null;

  @override
  (int, int)? get currentImageRange {
    final index = centeredImage?.index ?? currentPage - 1;
    return (index, index + 1);
  }

  ReaderContinuousData get data => widget.data;
  ReaderController get navigation => widget.navigation;
  int get currentPage => navigation.state.page;
  int get currentChapter => navigation.state.chapter;
  List<String> get images => navigation.content.images ?? const [];
  int get maxPage => images.length;

  var itemScrollController = ItemScrollController();
  var itemPositionsListener = ItemPositionsListener.create();
  var photoViewController = PhotoViewController();
  StreamSubscription<PhotoViewControllerValue>? _photoPositionSubscription;
  bool _positionUpdateScheduled = false;
  ContinuousScrollController? _scrollController;
  bool _disposed = false;
  late bool _reserveResumeSpace;
  Timer? _initialCacheTimer;
  Timer? _scrollActivityTimer;
  ScrollPosition? _smoothPosition;
  int _smoothGeneration = 0;

  ScrollController get scrollController => _scrollController!;

  var isCTRLPressed = false;
  static var _isMouseScrolling = false;
  var fingers = 0;
  bool disableScroll = false;

  Object? _lastPreload;

  late var _waterfall = _createWaterfall();

  WaterfallController _createWaterfall() => WaterfallController(
    imageWork: widget.imageWork,
    maxChapter: data.maxChapter,
    load: widget.loadChapter,
    chapterId: widget.chapterId,
    onChanged: () {
      if (mounted) setState(() {});
    },
    onPreviousError: widget.onPreviousError,
  );
  WaterfallFlowView get _waterfallFlow => _waterfall.flow;

  bool _isRestoringPrependedSegmentPosition = false;

  bool _isNavigatingWaterfallLocation = false;

  void Function({bool notify})? _releaseWaterfallLoading;

  VoidCallback _holdWaterfallLoading(bool needsLoading) {
    _releaseWaterfallLoading?.call();
    if (!needsLoading) return () {};
    final onLoading = widget.onContentLoading;
    var active = true;
    void release({bool notify = true}) {
      if (!active) return;
      active = false;
      if (identical(_releaseWaterfallLoading, release)) {
        _releaseWaterfallLoading = null;
      }
      if (notify) onLoading(false);
    }

    _releaseWaterfallLoading = release;
    onLoading(true);
    return () => release();
  }

  int get preCacheCount => data.preloadCount;

  /// Whether the user was scrolling the page.
  /// The gesture detector has a delay to detect tap event.
  /// To handle the tap event, we need to know if the user was scrolling before the delay.
  bool delayedIsScrolling = false;

  var imageStates = <State<ComicImage>>{};

  void delayedSetIsScrolling(bool value) {
    _scrollActivityTimer?.cancel();
    _scrollActivityTimer = Timer(const Duration(milliseconds: 300), () {
      if (mounted && !_disposed) delayedIsScrolling = value;
    });
  }

  bool prepareToPrevChapter = false;
  bool prepareToNextChapter = false;
  bool jumpToNextChapter = false;
  bool jumpToPrevChapter = false;

  bool isZoomedIn = false;
  bool isLongPressing = false;

  bool get crossChapter => data.crossChapter;

  bool get _splitWideImages => data.vertical && data.splitWideImages;

  bool get _splitWideImagesInvert => data.invertSplit;

  int get _flowImageCount => crossChapter ? _waterfallFlow.imageCount : maxPage;

  int get _flowItemCount => _flowImageCount + 2;

  void _initSegments() {
    if (!crossChapter ||
        !_waterfallFlow.isEmpty ||
        navigation.content.images == null) {
      return;
    }
    _waterfall.initialize(
      WaterfallChapterSegment(
        chapter: currentChapter,
        eid: widget.chapterId(currentChapter),
        images: images,
      ),
    );
  }

  WaterfallChapterSegment? _segmentOfChapter(int chapter) {
    return _waterfallFlow.segmentOfChapter(chapter);
  }

  WaterfallImageRef? _imageRefAt(int index) {
    if (!crossChapter) {
      if (index <= 0 || index > images.length) return null;
      return WaterfallImageRef(
        position: ReaderImagePosition(
          chapter: currentChapter,
          imageNumber: index,
          chapterId: widget.chapterId(currentChapter),
        ),
        imageKey: images[index - 1],
        isFirstInSegment: index == 1,
      );
    }
    return _waterfallFlow.imageRefAt(index);
  }

  Future<void> _ensureWaterfallImagesAfter(int current) async {
    if (!crossChapter || !mounted) return;
    await _waterfall.ensureAfter(
      current: current,
      threshold: math.max(preCacheCount, 1),
    );
  }

  Future<void> _ensureWaterfallImagesBefore(int current) async {
    if (!crossChapter || !mounted) return;
    final waterfall = _waterfall;
    final revision = waterfall.revision;
    bool isCurrent() =>
        mounted &&
        identical(_waterfall, waterfall) &&
        revision == waterfall.revision;
    final insertedCount = await waterfall.ensureBefore(
      current: current,
      threshold: math.max(preCacheCount, 1),
      beforeInsert: _waitForScrollIdle,
    );
    if (!isCurrent() || insertedCount == 0) {
      return;
    }
    // The fetch may finish after the user has moved to a different page.
    // Item positions still describe the old list until its next layout.
    ItemPosition? anchor;
    for (final item in itemPositionsListener.itemPositions.value) {
      if (item.index > 0 &&
          item.itemTrailingEdge > 0 &&
          item.itemLeadingEdge < 1 &&
          (anchor == null || item.index < anchor.index)) {
        anchor = item;
      }
    }
    final anchorIndex = anchor?.index ?? current;
    final anchorAlignment = anchor?.itemLeadingEdge ?? 0;
    _scrollController?.resetLayoutAnchor();
    _isRestoringPrependedSegmentPosition = true;
    setState(() {});
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (!isCurrent()) return;
      itemScrollController.jumpTo(
        index: anchorIndex + insertedCount,
        alignment: anchorAlignment,
      );
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (isCurrent()) {
          _isRestoringPrependedSegmentPosition = false;
        }
      });
    });
  }

  Future<void> _waitForScrollIdle(RequestScope scope) async {
    while (mounted && _scrollController?.hasClients == true) {
      scope.check();
      final scrolling = _scrollController!.position.isScrollingNotifier;
      if (!scrolling.value) return;
      final idle = Completer<void>();
      void changed() {
        if (!scrolling.value && !idle.isCompleted) idle.complete();
      }

      scrolling.addListener(changed);
      try {
        await scope.run(() => idle.future);
      } finally {
        scrolling.removeListener(changed);
      }
      // Drag-to-ballistic transitions can publish a transient idle state.
    }
    scope.check();
  }

  bool _canAnchorFlowImage(int index) {
    if (_isRestoringPrependedSegmentPosition ||
        _isNavigatingWaterfallLocation) {
      return false;
    }
    final ref = _imageRefAt(index);
    if (ref == null) return false;
    final pending = navigation.state.pendingPage;
    if (pending != null &&
        (ref.position.chapter != currentChapter ||
            ref.position.imageNumber != pending)) {
      return false;
    }
    final isTarget =
        ref.position.chapter == currentChapter &&
        ref.position.imageNumber == (pending ?? currentPage);
    return imageStates.whereType<ComicImageState>().any((state) {
      final image = (state.widget.image as ReaderDisplayImageProvider).image;
      return (state.readyForAutoReading || isTarget) &&
          image.eid == ref.position.chapterId &&
          image.page == ref.position.imageNumber &&
          image.imageKey == ref.imageKey;
    });
  }

  void _setReaderLocation(WaterfallImageRef imageRef) {
    var segment = _segmentOfChapter(imageRef.position.chapter);
    var chapterChanged = currentChapter != imageRef.position.chapter;
    if (segment != null && chapterChanged) {
      navigation.restoreChapter(imageRef.position.chapter);
      navigation.replaceChapterImages(segment.images);
      // Wait until the scroll/layout callback has finished before updating UI.
      final waterfall = _waterfall;
      Future.microtask(() {
        if (mounted && identical(_waterfall, waterfall)) {
          widget.onActiveChapterChanged();
        }
      });
    }
    if (chapterChanged || currentPage != imageRef.position.imageNumber) {
      navigation.reportPage(imageRef.position.imageNumber);
    }
  }

  int? _waterfallIndexOfChapterPage(int chapter, int page) {
    if (!crossChapter) return page;
    final segment = _segmentOfChapter(chapter);
    if (segment == null) return null;
    return _waterfallFlow.imageIndexOf(
      ReaderImagePosition(
        chapter: chapter,
        chapterId: segment.eid,
        imageNumber: page,
      ),
    );
  }

  Future<bool> _loadWaterfallNavigationChapter(
    WaterfallController waterfall,
    int chapter,
  ) async {
    try {
      return await waterfall.navigate(chapter);
    } catch (e, stack) {
      if (!mounted || !identical(_waterfall, waterfall)) return false;
      widget.onNavigationError(chapter, e, stack);
      return false;
    }
  }

  Future<void> _navigateToWaterfallChapter(
    int chapter, {
    required bool toLastPage,
  }) async {
    final waterfall = _waterfall;
    final needsLoading = _segmentOfChapter(chapter) == null;
    final releaseLoading = _holdWaterfallLoading(needsLoading);
    _isRestoringPrependedSegmentPosition = false;
    _isNavigatingWaterfallLocation = false;
    final loading = _loadWaterfallNavigationChapter(waterfall, chapter);
    final revision = waterfall.revision;
    bool isCurrent() =>
        mounted &&
        identical(_waterfall, waterfall) &&
        revision == waterfall.revision;
    try {
      if (!await loading || !isCurrent()) {
        return;
      }
    } finally {
      if (isCurrent()) {
        releaseLoading();
      }
    }
    var segment = _segmentOfChapter(chapter);
    if (segment == null || segment.images.isEmpty) return;
    var page = toLastPage ? segment.images.length : 1;
    var index = _waterfallIndexOfChapterPage(chapter, page);
    if (index == null) return;
    var imageRef = _imageRefAt(index);
    if (imageRef == null) return;
    _scrollController?.resetLayoutAnchor();
    _isNavigatingWaterfallLocation = true;
    _center = null;
    setState(() {
      _setReaderLocation(imageRef);
      navigation.setJumpToLastPage(false);
    });
    widget.onUpdate();
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (!isCurrent()) return;
      itemScrollController.jumpTo(index: index);
      _futurePosition = null;
      cacheImages(index);
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (isCurrent()) {
          _isNavigatingWaterfallLocation = false;
        }
      });
    });
  }

  @override
  void initState() {
    _reserveResumeSpace = currentPage > 1;
    _scrollController = ContinuousScrollController(
      itemPositionsListener.itemPositions,
      canAnchor: _canAnchorFlowImage,
      onPositionChanged: () {
        _smoothPosition = null;
        _smoothGeneration++;
        _futurePosition = null;
      },
    )..addListener(onScroll);
    widget.onViewportChanged(this, true);
    _initSegments();
    itemPositionsListener.itemPositions.addListener(onPositionChanged);
    _photoPositionSubscription = photoViewController.outputStateStream.listen(
      (_) => _schedulePositionUpdate(),
    );
    _initialCacheTimer = Timer(
      const Duration(milliseconds: 100),
      () => cacheImages(currentPage),
    );
    super.initState();
  }

  @override
  void didUpdateWidget(covariant ReaderContinuousView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.imageWork, widget.imageWork) ||
        !identical(oldWidget.navigation, widget.navigation) ||
        oldWidget.data.comicId != data.comicId ||
        oldWidget.data.sourceKey != data.sourceKey ||
        oldWidget.data.maxChapter != data.maxChapter ||
        oldWidget.data.crossChapter != data.crossChapter) {
      unawaited(_imageDownloads.dispose());
      _imageDownloads = ReaderImageDownloads(work: widget.imageWork);
      _lastPreload = null;
      _center = null;
      unawaited(_waterfall.dispose());
      _waterfall = _createWaterfall();
      _scrollController?.resetLayoutAnchor();
      _reserveResumeSpace = currentPage > 1;
      _isRestoringPrependedSegmentPosition = false;
      _isNavigatingWaterfallLocation = false;
      _releaseWaterfallLoading?.call();
      _initSegments();
    }
    if (oldWidget.onViewportChanged != widget.onViewportChanged) {
      oldWidget.onViewportChanged(this, false);
      widget.onViewportChanged(this, true);
    }
    if (oldWidget.data.preloadCount != preCacheCount) _schedulePositionUpdate();
  }

  @override
  void dispose() {
    _disposed = true;
    _smoothGeneration++;
    _smoothPosition = null;
    _initialCacheTimer?.cancel();
    _scrollActivityTimer?.cancel();
    _scrollController?.removeListener(onScroll);
    _scrollController?.dispose();
    _scrollController = null;
    widget.onViewportChanged(this, false);
    // A parent content reload may already have marked its replacement loading.
    // Retire this view's notification without publishing readiness on disposal.
    _releaseWaterfallLoading?.call(notify: false);
    unawaited(_waterfall.dispose());
    unawaited(_imageDownloads.dispose());
    itemPositionsListener.itemPositions.removeListener(onPositionChanged);
    unawaited(_photoPositionSubscription?.cancel());
    photoViewController.dispose();
    super.dispose();
  }

  void _schedulePositionUpdate() {
    if (_disposed || !mounted || _positionUpdateScheduled) return;
    _positionUpdateScheduled = true;
    final owner = widget.imageWork;
    final controller = navigation;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _positionUpdateScheduled = false;
      if (mounted &&
          identical(widget.imageWork, owner) &&
          identical(navigation, controller)) {
        onPositionChanged();
      }
    }, debugLabel: 'reader current image position');
    SchedulerBinding.instance.ensureVisualUpdate();
  }

  Iterable<
    ({
      int index,
      ReaderImageProvider image,
      Rect bounds,
      bool loading,
      bool fullyVisible,
    })
  >
  _visibleImageBounds(RenderBox viewport) sync* {
    // A distant scroll can mount a second, hidden list for its crossfade.
    // Match the active scroll owner, not cached indices that can predate a resize.
    final controller = _scrollController;
    if (controller == null || !controller.hasClients) return;
    final segments = crossChapter
        ? _waterfallFlow.segments
        : const <WaterfallChapterSegment>[];
    for (final state in imageStates) {
      if (!state.mounted) continue;
      final scrollable = state.context
          .findAncestorStateOfType<ScrollableState>();
      if (scrollable == null ||
          !controller.positions.contains(scrollable.position)) {
        continue;
      }
      final box = state.context.findRenderObject();
      if (box is! RenderBox || !box.attached || !box.hasSize) continue;
      final RenderObject? listViewport = RenderAbstractViewport.maybeOf(box);
      if (listViewport is! RenderBox || !listViewport.hasSize) continue;
      final image = (state.widget.image as ReaderDisplayImageProvider).image;
      if (image.cid != data.comicId || image.sourceKey != data.sourceKey) {
        continue;
      }
      final chapter = crossChapter
          ? segments
                .where((segment) => segment.eid == image.eid)
                .firstOrNull
                ?.chapter
          : image.eid == widget.chapterId(currentChapter)
          ? currentChapter
          : null;
      if (chapter == null) continue;
      final index = _waterfallIndexOfChapterPage(chapter, image.page);
      if (index == null || _imageRefAt(index)?.imageKey != image.imageKey) {
        continue;
      }
      final imageBounds = MatrixUtils.transformRect(
        box.getTransformTo(listViewport),
        Offset.zero & box.size,
      );
      final clipped = imageBounds.intersect(Offset.zero & listViewport.size);
      if (clipped.isEmpty) continue;
      final transform = listViewport.getTransformTo(viewport);
      final fullBounds = MatrixUtils.transformRect(transform, imageBounds);
      final bounds = MatrixUtils.transformRect(transform, clipped);
      final visible = bounds.intersect(Offset.zero & viewport.size);
      yield (
        index: index,
        image: image,
        bounds: bounds,
        loading:
            state is ComicImageState &&
            state.autoReadingImageState == AutoReadingImageState.loading,
        fullyVisible:
            fullBounds.isFinite &&
            !fullBounds.isEmpty &&
            visible.width >= fullBounds.width - 0.001 &&
            visible.height >= fullBounds.height - 0.001,
      );
    }
  }

  void onPositionChanged() {
    if (_disposed || !mounted) return;
    _scrollController?.syncPosition();
    final viewport = context.findRenderObject();
    if (viewport is! RenderBox || !viewport.attached || !viewport.hasSize) {
      return;
    }
    final viewportBounds = Offset.zero & viewport.size;
    final visible = _visibleImageBounds(viewport)
        .where(
          (image) =>
              image.bounds.isFinite &&
              !image.bounds.intersect(viewportBounds).isEmpty,
        )
        .toList();
    final currentIndex = _waterfallIndexOfChapterPage(
      currentChapter,
      navigation.state.pendingPage ?? currentPage,
    );
    final current = visible
        .where((image) => image.index == currentIndex)
        .firstOrNull;
    // Loading placeholders have arbitrary dimensions. Do not let one replace
    // a fully visible decoded page before its real image geometry is known.
    final keepDecodedPage =
        current != null && current.fullyVisible && !current.loading;
    final scrolling =
        _scrollController?.hasClients == true &&
        _scrollController!.position.isScrollingNotifier.value;
    if (_reserveResumeSpace &&
        (scrolling ||
            (current != null && visible.every((image) => !image.loading)))) {
      setState(() => _reserveResumeSpace = false);
    }
    // An idle placeholder must not rewrite the requested page from temporary
    // dimensions. Gestures and explicit navigation can still change location.
    final keepLoadingPage =
        current?.loading == true && fingers == 0 && !scrolling;
    final page = keepLoadingPage
        ? currentIndex
        : resolveCurrentReaderImage(
            images: visible
                .where((image) => !keepDecodedPage || !image.loading)
                .map((image) => (index: image.index, bounds: image.bounds)),
            viewport: viewportBounds,
            currentIndex: currentIndex,
          );
    if (page == null) return;
    var imageRef = _imageRefAt(page);
    if (imageRef == null) return;
    if (crossChapter &&
        (_isRestoringPrependedSegmentPosition ||
            _isNavigatingWaterfallLocation)) {
      return;
    }
    final progressChanged =
        imageRef.position.chapter != currentChapter ||
        imageRef.position.imageNumber != currentPage;
    final previousCenter = centeredImage;
    if (progressChanged) {
      if (crossChapter) {
        _setReaderLocation(imageRef);
      } else {
        navigation.reportPage(page);
      }
    }
    // Menu actions use the center, independently of the progress anchor.
    // Keep the owning segment when an adjacent chapter straddles the center.
    if (data.vertical) {
      final index = resolveCenteredReaderImage(
        images: visible.map(
          (image) => (index: image.index, bounds: image.bounds),
        ),
        viewport: viewportBounds,
        currentIndex: page,
      );
      final position = _imageRefAt(index ?? page)?.position;
      final owner = position == null
          ? null
          : position.chapter == currentChapter
          ? images
          : _segmentOfChapter(position.chapter)?.images;
      _center = position == null || owner == null
          ? null
          : (
              chapter: position.chapter,
              chapterId: position.chapterId,
              images: owner,
              index: position.imageNumber - 1,
            );
      _centerContent = navigation.content;
    }
    if (progressChanged || previousCenter != centeredImage) widget.onUpdate();
    // Equal-sized short pages can keep the current page away from either edge.
    // Prefetch from the visible range instead of relying on page selection.
    var firstVisible = page;
    var lastVisible = page;
    for (final image in visible) {
      firstVisible = math.min(firstVisible, image.index);
      lastVisible = math.max(lastVisible, image.index);
    }
    cacheImages(lastVisible, firstVisible: firstVisible);
    if (crossChapter) {
      _ensureWaterfallImagesBefore(firstVisible);
      _ensureWaterfallImagesAfter(lastVisible);
    }
  }

  @override
  bool get autoReadingReady =>
      autoReadingImages.state == AutoReadingImageState.ready;

  @override
  AutoReadingImageReadiness get autoReadingImages {
    final controller = _scrollController;
    if (_disposed ||
        !mounted ||
        controller == null ||
        !controller.hasClients ||
        isLongPressing ||
        fingers > 0 ||
        _isRestoringPrependedSegmentPosition ||
        _isNavigatingWaterfallLocation ||
        controller.position.isScrollingNotifier.value) {
      return AutoReadingImageReadiness(
        AutoReadingImageState.blocked,
        navigation.content,
      );
    }
    final visible = imageStates
        .whereType<ComicImageState>()
        .where((image) => image.visibleInReader)
        .toList();
    final state = combineAutoReadingImageStates(
      visible.map((image) => image.autoReadingImageState),
    );
    return AutoReadingImageReadiness(state, <Object>{
      for (final image in visible) image.widget.image,
    });
  }

  @override
  AutoReadingStep autoScroll(
    double distance, {
    required bool acrossChapters,
    bool skipUnavailableImages = false,
  }) {
    final images = autoReadingImages;
    if (images.state == AutoReadingImageState.blocked ||
        (!skipUnavailableImages &&
            images.state != AutoReadingImageState.ready)) {
      return AutoReadingStep.waiting;
    }
    final position = scrollController.position;
    final scale = (photoViewController.scale ?? 1.0).clamp(1.0, 2.5);
    final pan = photoViewController.position;
    final direction = data.reverse ? -1.0 : 1.0;
    final panAlongAxis = data.vertical ? pan.dy : pan.dx;
    final zoomOverflow = position.viewportDimension * (scale - 1) / 2;
    final lastIndex = crossChapter && !acrossChapters
        ? _waterfallIndexOfChapterPage(currentChapter, maxPage)!
        : _flowImageCount;
    final last = itemPositionsListener.itemPositions.value
        .where((item) => item.index == lastIndex)
        .firstOrNull;
    var available = position.maxScrollExtent - position.pixels;
    double? remaining;
    if (last != null) {
      // Item positions are unscaled. Include the clipped zoomed tail and pan
      // before deciding that the chapter has reached the physical viewport end.
      remaining =
          (last.itemTrailingEdge - 1) * position.viewportDimension * scale +
          zoomOverflow +
          direction * panAlongAxis;
      available = math.min(available, math.max(0.0, remaining / scale));
      if (remaining <= 0.5) {
        if (crossChapter &&
            acrossChapters &&
            _waterfallFlow.lastChapter! < data.maxChapter) {
          if (_waterfall.afterError != null) return AutoReadingStep.finished;
          _ensureWaterfallImagesAfter(_flowImageCount);
          return AutoReadingStep.waiting;
        }
        if (!crossChapter &&
            acrossChapters &&
            currentChapter < data.maxChapter) {
          navigation.toChapter(currentChapter + 1);
          return AutoReadingStep.waiting;
        }
        if (crossChapter && acrossChapters && skipUnavailableImages) {
          final finalImage = _imageRefAt(lastIndex);
          if (finalImage != null &&
              finalImage.position.chapter != currentChapter) {
            // Short error placeholders can expose the final chapter before
            // scrolling moves the active location into that chapter.
            _scrollController?.resetLayoutAnchor();
            itemScrollController.jumpTo(index: lastIndex);
            _setReaderLocation(finalImage);
            return AutoReadingStep.advanced;
          }
        }
        return AutoReadingStep.finished;
      }
    }
    if (available <= 0) {
      final tail = math.min(
        remaining ?? 0.0,
        zoomOverflow + direction * panAlongAxis,
      );
      if (tail <= 0.5) return AutoReadingStep.waiting;
      final shift = math.min(distance, tail) * direction;
      photoViewController.updateMultiple(
        position: data.vertical
            ? pan.translate(0, -shift)
            : pan.translate(-shift, 0),
      );
      return AutoReadingStep.advanced;
    }
    _futurePosition = null;
    scrollController.jumpTo(
      position.pixels + math.min(distance / scale, available),
    );
    return AutoReadingStep.advanced;
  }

  double? _futurePosition;

  void smoothTo(double offset) {
    final original = _scrollController;
    if (_disposed ||
        !mounted ||
        original == null ||
        original.positions.length != 1 ||
        HardwareKeyboard.instance.isShiftPressed) {
      return;
    }
    final position = original.position;
    if (!position.hasPixels || !position.hasContentDimensions) return;
    if (!identical(_smoothPosition, position)) {
      _smoothPosition = position;
      _futurePosition = null;
    }
    var currentLocation = position.pixels;
    var old = _futurePosition;
    _futurePosition ??= currentLocation;
    double k = (_futurePosition! - currentLocation).abs() / 1600 + 1;
    final customSpeed = data.scrollSpeed;
    k *= customSpeed;
    _futurePosition = _futurePosition! + offset * k;
    var beforeOffset = (_futurePosition! - currentLocation).abs();
    _futurePosition = _futurePosition!.clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    var afterOffset = (_futurePosition! - currentLocation).abs();
    if (_futurePosition == old) return;
    var target = _futurePosition!;
    var duration = const Duration(milliseconds: 160);
    if (afterOffset < beforeOffset) {
      duration = duration * (afterOffset / beforeOffset);
      if (duration < Duration(milliseconds: 10)) {
        duration = Duration(milliseconds: 10);
      }
    }
    final generation = ++_smoothGeneration;
    original
        .animateTo(_futurePosition!, duration: duration, curve: Curves.linear)
        .then((_) {
          if (_disposed ||
              !mounted ||
              generation != _smoothGeneration ||
              !identical(_scrollController, original) ||
              original.positions.length != 1 ||
              !identical(original.position, position)) {
            return;
          }
          var current = position.pixels;
          if (current == target && current == _futurePosition) {
            _futurePosition = null;
          }
        });
  }

  void onPointerSignal(PointerSignalEvent event) {
    if (_disposed || !mounted) return;
    if (event is PointerScrollEvent) {
      if (!_isMouseScrolling) {
        setState(() {
          _isMouseScrolling = true;
        });
      }
      if (isCTRLPressed) {
        return;
      }
      smoothTo(event.scrollDelta.dy);
    }
  }

  void cacheImages(int current, {int? firstVisible}) {
    if (_disposed || !mounted) return;
    _initialCacheTimer?.cancel();
    final window = (
      firstVisible,
      current,
      preCacheCount,
      currentChapter,
      navigation.content,
      _waterfall.revision,
      _flowImageCount,
    );
    if (window == _lastPreload) return;
    _lastPreload = window;
    ReaderDownloadKey address(WaterfallImageRef image) => (
      image.imageKey,
      data.sourceKey,
      data.comicId,
      image.position.chapterId,
    );
    _imageDownloads.replace(
      [
        for (var i = current + 1; i <= current + preCacheCount; i++)
          if (_imageRefAt(i) case final image?) address(image),
      ],
      retain: {
        for (var i = firstVisible ?? current; i <= current; i++)
          if (_imageRefAt(i) case final image?) address(image),
      },
    );
  }

  Widget _buildFlowEnd(BuildContext context) {
    if (!crossChapter) return const SizedBox();
    if (_waterfall.loadingAfter) {
      return SizedBox(
        height: 96,
        child: Center(
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
              const SizedBox(width: 12),
              Text('Loading next chapter'.tl),
            ],
          ),
        ),
      );
    }
    if (_waterfall.afterError != null) {
      return ClickInkWell(
        onTap: () {
          _waterfall.retryAfter();
          _ensureWaterfallImagesAfter(_flowImageCount);
        },
        child: SizedBox(
          height: 120,
          child: Center(
            child: Text(
              '${'Failed to load next chapter'.tl}\n${'Tap to retry'.tl}',
              textAlign: TextAlign.center,
            ),
          ),
        ),
      );
    }
    var lastChapter = !_waterfallFlow.isEmpty
        ? _waterfallFlow.lastChapter!
        : currentChapter;
    if (lastChapter >= data.maxChapter) {
      return SizedBox(
        height: 96,
        child: Center(child: Text('No more chapters'.tl)),
      );
    }
    return const SizedBox(height: 48);
  }

  String _chapterTitle(int chapter) {
    return widget.chapterTitle(chapter);
  }

  Widget _buildChapterDivider(
    BuildContext context,
    WaterfallImageRef imageRef,
  ) {
    if (!crossChapter || !imageRef.isFirstInSegment) {
      return const SizedBox();
    }
    if (!data.showChapterDividers) return const SizedBox(height: 8);
    // The first loaded segment is not stable: prefetch can prepend an earlier
    // chapter. Always reserve its title before any image finishes decoding.
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 16),
      child: Center(
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: context.colorScheme.surfaceContainerHighest.toOpacity(0.72),
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: context.colorScheme.outlineVariant.toOpacity(0.7),
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
            child: Text(
              'Continue to @chapter'.tlParams({
                'chapter': _chapterTitle(imageRef.position.chapter),
              }),
              style: TextStyle(
                color: context.colorScheme.onSurfaceVariant,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ),
      ),
    );
  }

  void onScroll() {
    if (_disposed || !mounted || _scrollController?.hasClients != true) return;
    if (prepareToPrevChapter) {
      jumpToNextChapter = false;
      jumpToPrevChapter =
          scrollController.offset <
          scrollController.position.minScrollExtent - chapterSwipeThreshold;
    } else if (prepareToNextChapter) {
      jumpToNextChapter =
          scrollController.offset >
          scrollController.position.maxScrollExtent + chapterSwipeThreshold;
      jumpToPrevChapter = false;
    }
  }

  bool onScaleUpdate([double? scale]) {
    if (_disposed || !mounted) return true;
    if (prepareToNextChapter || prepareToPrevChapter) {
      setState(() {
        prepareToPrevChapter = false;
        prepareToNextChapter = false;
      });
      widget.onFloatingButton(0);
    }
    var isZoomedIn = (scale ?? photoViewController.scale) != 1.0;
    if (isZoomedIn != this.isZoomedIn) {
      setState(() {
        this.isZoomedIn = isZoomedIn;
      });
    }
    return false;
  }

  Widget _buildFlowList(BuildContext context, BoxConstraints viewport) {
    // Keep the saved page's leading edge reachable while the short placeholders
    // at the end of a chapter are being replaced by images of known size.
    final padding = !_reserveResumeSpace
        ? null
        : switch ((data.vertical, data.reverse)) {
            (true, false) => EdgeInsets.only(bottom: viewport.maxHeight),
            (true, true) => EdgeInsets.only(top: viewport.maxHeight),
            (false, false) => EdgeInsets.only(right: viewport.maxWidth),
            (false, true) => EdgeInsets.only(left: viewport.maxWidth),
          };
    return ScrollablePositionedList.builder(
      padding: padding,
      initialScrollIndex: currentPage,
      itemScrollController: itemScrollController,
      itemPositionsListener: itemPositionsListener,
      itemCount: _flowItemCount,
      addSemanticIndexes: false,
      scrollDirection: data.vertical ? Axis.vertical : Axis.horizontal,
      reverse: data.reverse,
      physics: ContinuousLayoutPhysics(
        controller: _scrollController!,
        parent: isCTRLPressed || _isMouseScrolling || disableScroll
            ? const NeverScrollableScrollPhysics()
            : isZoomedIn
            ? const ClampingScrollPhysics()
            : const BouncingScrollPhysics(),
      ),
      itemBuilder: (context, index) {
        return ContinuousScrollAnchor(
          controller: _scrollController!,
          index: index,
          child: _buildFlowItem(context, index),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final list = ScrollConfiguration(
      behavior: const MaterialScrollBehavior().copyWith(
        scrollbars: false,
        dragDevices: _kTouchLikeDeviceTypes,
      ),
      child: LayoutBuilder(builder: _buildFlowList),
    );

    return _buildReaderGestures(context, list);
  }

  Widget _buildFlowItem(BuildContext context, int index) {
    if (index == 0) {
      return const SizedBox();
    }
    if (index == _flowImageCount + 1) {
      return _buildFlowEnd(context);
    }
    var imageRef = _imageRefAt(index);
    if (imageRef == null) {
      return const SizedBox();
    }
    double? width, height;
    if (!data.vertical) {
      height = double.infinity;
    } else {
      width = double.infinity;
    }

    final image = ReaderImageProvider(
      imageRef.imageKey,
      data.sourceKey,
      data.comicId,
      imageRef.position.chapterId,
      imageRef.position.imageNumber,
      enableResize: true,
      retryLoadErrors: false,
      automaticImageRetry: widget.imageWork.automaticImageRetry,
      diagnostics: widget.imageWork.diagnostics,
      decodePixelBudget: data.decodePixelBudget,
    );

    var comicImage = SizeChangedLayoutNotifier(
      child: ComicImage(
        subtitleImage: (
          chapter: imageRef.position.chapterId,
          imageKey: imageRef.imageKey,
        ),
        filterQuality: FilterQuality.medium,
        image: ReaderDisplayImageProvider(image, widget.imageWork),
        width: width,
        height: height,
        fit: BoxFit.contain,
        splitWideImage: _splitWideImages,
        splitWideImageInvert: _splitWideImagesInvert,
        showImageDimensions: data.showImageDimensions,
        manualBorderCrop:
            data.vertical && data.borderCrop.mode == ReaderBorderCropMode.manual
            ? data.borderCrop.insetsForPage(imageRef.position.imageNumber)
            : null,
        onInit: (state) => imageStates.add(state),
        onDispose: (state) => imageStates.remove(state),
        // A cached or failed image can keep the placeholder's exact size.
        onLoadSettled: _reserveResumeSpace ? _schedulePositionUpdate : null,
      ),
    );

    return ColoredBox(
      color: context.colorScheme.surface,
      child: data.vertical
          ? Column(
              mainAxisSize: MainAxisSize.min,
              children: [_buildChapterDivider(context, imageRef), comicImage],
            )
          : comicImage,
    );
  }

  Widget _buildReaderGestures(BuildContext context, Widget widget) {
    widget = NotificationListener<SizeChangedLayoutNotification>(
      onNotification: (_) {
        _schedulePositionUpdate();
        return false;
      },
      child: widget,
    );

    widget = Stack(
      children: [
        Positioned.fill(child: buildBackground(context)),
        Positioned.fill(child: widget),
      ],
    );

    widget = Listener(
      onPointerDown: (event) {
        fingers++;
        if (fingers > 1 && !disableScroll) {
          setState(() {
            disableScroll = true;
          });
        }
        _futurePosition = null;
        if (_isMouseScrolling) {
          setState(() {
            _isMouseScrolling = false;
          });
        }
      },
      onPointerUp: (event) {
        fingers--;
        if (fingers <= 1 && disableScroll) {
          setState(() {
            disableScroll = false;
          });
        }
        if (fingers == 0) {
          if (jumpToPrevChapter) {
            this.widget.onFloatingButton(0);
            navigation.toChapter(currentChapter - 1, toLastPage: true);
          } else if (jumpToNextChapter) {
            this.widget.onFloatingButton(0);
            navigation.toChapter(currentChapter + 1);
          }
        }
      },
      onPointerCancel: (event) {
        fingers--;
        if (fingers <= 1 && disableScroll) {
          setState(() {
            disableScroll = false;
          });
        }
      },
      onPointerMove: (event) {
        Offset value = event.delta;
        if (photoViewController.scale == 1 || fingers != 1) {
          return;
        }
        Offset offset;
        var sp = scrollController.position;
        if (sp.pixels <= sp.minScrollExtent ||
            sp.pixels >= sp.maxScrollExtent) {
          offset = Offset(value.dx, value.dy);
        } else {
          if (data.vertical) {
            offset = Offset(value.dx, 0);
          } else {
            offset = Offset(0, value.dy);
          }
        }
        if (isLongPressing) {
          offset += value;
        }
        photoViewController.updateMultiple(
          position: photoViewController.position + offset,
        );
      },
      child: widget,
    );

    widget = NotificationListener<ScrollNotification>(
      onNotification: (notification) {
        if (notification is ScrollStartNotification) {
          delayedSetIsScrolling(true);
        } else if (notification is ScrollEndNotification) {
          delayedSetIsScrolling(false);
        }

        var scale = photoViewController.scale ?? 1.0;

        if (notification is ScrollUpdateNotification &&
            (scale - 1).abs() < 0.05) {
          if (!scrollController.hasClients) return false;
          if (scrollController.position.pixels <=
                  scrollController.position.minScrollExtent &&
              !data.firstChapter &&
              !crossChapter) {
            if (!prepareToPrevChapter) {
              jumpToPrevChapter = false;
              jumpToNextChapter = false;
              this.widget.onFloatingButton(-1);
              setState(() {
                prepareToPrevChapter = true;
              });
            }
          } else if (scrollController.position.pixels >=
                  scrollController.position.maxScrollExtent &&
              !data.lastChapter &&
              !crossChapter) {
            if (!prepareToNextChapter) {
              jumpToPrevChapter = false;
              jumpToNextChapter = false;
              this.widget.onFloatingButton(1);
              setState(() {
                prepareToNextChapter = true;
              });
            }
          } else {
            this.widget.onFloatingButton(0);
            if (prepareToPrevChapter || prepareToNextChapter) {
              jumpToPrevChapter = false;
              jumpToNextChapter = false;
              setState(() {
                prepareToPrevChapter = false;
                prepareToNextChapter = false;
              });
            }
          }
        }

        return true;
      },
      child: widget,
    );
    var width = this.widget.readerSize().width;
    var height = this.widget.readerSize().height;
    if (data.limitImageWidth && width / height > 0.7 && data.vertical) {
      width = height * 0.7;
    }
    if (data.vertical) {
      final margin = data.sideMargin;
      final percent = margin;
      // Resize the flow itself so images retain their aspect ratio and scroll
      // extents match the visible content, including waterfall and auto-reading.
      width *= 1 - percent * 2 / 100;
    }

    // Keep wheel and trackpad scrolling active across the full viewport,
    // including the blank margins around the narrowed image flow.
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerSignal: onPointerSignal,
      onPointerPanZoomUpdate: (event) {
        if (event.scale == 1.0) {
          smoothTo(0 - event.panDelta.dy);
        }
      },
      child: PhotoView.customChild(
        backgroundDecoration: BoxDecoration(color: context.colorScheme.surface),
        childSize: Size(width, height),
        minScale: 1.0,
        maxScale: 2.5,
        strictScale: true,
        controller: photoViewController,
        onScaleUpdate: onScaleUpdate,
        child: SizedBox(width: width, height: height, child: widget),
      ),
    );
  }

  Widget buildBackground(BuildContext context) {
    return Column(
      children: [
        SizedBox(height: context.padding.top + 16),
        if (prepareToPrevChapter)
          ChapterSwipeIndicator(controller: scrollController, isPrev: true),
        const Spacer(),
        if (prepareToNextChapter)
          ChapterSwipeIndicator(controller: scrollController, isPrev: false),
        SizedBox(height: 36),
      ],
    );
  }

  @override
  Future<void> animateToPage(int page) async {
    if (_disposed || !mounted) return;
    _scrollController?.resetLayoutAnchor();
    final controller = navigation;
    var index = _waterfallIndexOfChapterPage(currentChapter, page) ?? page;
    await itemScrollController.scrollTo(
      index: index,
      duration: const Duration(milliseconds: 200),
      curve: Curves.ease,
    );
    if (_disposed || !mounted || !identical(navigation, controller)) return;
    // Keep the requested page pending until the final geometry is reported.
    await SchedulerBinding.instance.endOfFrame;
    if (identical(navigation, controller)) onPositionChanged();
  }

  @override
  void handleDoubleTap(Offset location) {
    if (_disposed || !mounted) return;
    if (data.doubleTapCollect) {
      widget.onCollectImage();
      return;
    }
    final initial = photoViewController.getInitialScale?.call();
    if (initial == null) return;
    double target;
    if (photoViewController.scale != initial) {
      target = initial;
    } else {
      target = initial * 1.75;
    }
    var size = MediaQuery.of(context).size;
    photoViewController.animateScale?.call(
      target,
      Offset(size.width / 2 - location.dx, size.height / 2 - location.dy),
    );
    onScaleUpdate(target);
  }

  @override
  void handleLongPressDown(Offset location) {
    if (_disposed || !mounted) return;
    if (delayedIsScrolling) {
      return;
    }
    final initial = photoViewController.getInitialScale?.call();
    if (initial == null) return;
    final target = initial * 1.75;
    var size = widget.readerSize();
    Offset zoomPosition;
    if (!data.centerLongPressZoom) {
      zoomPosition = Offset(
        size.width / 2 - location.dx,
        size.height / 2 - location.dy,
      );
    } else {
      zoomPosition = Offset(0, 0);
    }
    photoViewController.animateScale?.call(target, zoomPosition);
    onScaleUpdate(target);
    isLongPressing = true;
  }

  @override
  void handleLongPressUp(Offset location) {
    if (_disposed || !mounted) return;
    if (!isLongPressing) {
      return;
    }
    final target = photoViewController.getInitialScale?.call();
    isLongPressing = false;
    if (target == null) return;
    photoViewController.animateScale?.call(target);
    onScaleUpdate(target);
  }

  @override
  void toPage(int page) {
    if (_disposed || !mounted) return;
    _scrollController?.resetLayoutAnchor();
    var index = _waterfallIndexOfChapterPage(currentChapter, page) ?? page;
    itemScrollController.jumpTo(index: index);
    _futurePosition = null;
  }

  @override
  bool get scrollsByPage => data.vertical;

  @override
  bool scrollPage(bool forward, {required bool animated}) {
    if (_disposed || !mounted || navigation.isDisposed || !scrollsByPage) {
      return false;
    }
    final scroll = _scrollController;
    // A temporarily unavailable viewport is not the end of a chapter. Consume
    // the turn so volume input cannot fall through to chapter navigation.
    if (scroll == null ||
        scroll.positions.length != 1 ||
        navigation.content.isLoading ||
        _isRestoringPrependedSegmentPosition ||
        _isNavigatingWaterfallLocation ||
        isLongPressing ||
        fingers > 1) {
      return true;
    }
    final position = scroll.position;
    if (!position.hasPixels ||
        !position.hasContentDimensions ||
        position.viewportDimension <= 0) {
      return true;
    }
    final scale = (photoViewController.scale ?? 1.0).clamp(1.0, 2.5);
    final distance = position.viewportDimension * 0.85;
    final target = (position.pixels + (forward ? distance : -distance) / scale)
        .clamp(position.minScrollExtent, position.maxScrollExtent);
    scroll.resetLayoutAnchor();
    _smoothGeneration++;
    _futurePosition = null;
    if ((target - position.pixels).abs() <= 0.5) {
      if (imageStates.whereType<ComicImageState>().any(
        (image) =>
            image.visibleInReader &&
            image.autoReadingImageState == AutoReadingImageState.loading,
      )) {
        return true;
      }
      // Zoom clips the list's top/bottom even at a scroll boundary. Reveal that
      // remaining part before acknowledging the end to volume navigation.
      final pan = photoViewController.position;
      final overflow = position.viewportDimension * (scale - 1) / 2;
      final remaining = overflow + (forward ? pan.dy : -pan.dy);
      if (remaining > 0.5) {
        final shift = math.min(distance, remaining);
        photoViewController.updateMultiple(
          position: pan.translate(0, forward ? -shift : shift),
        );
        return true;
      }
      if (forward &&
          crossChapter &&
          _waterfallFlow.lastChapter! < data.maxChapter &&
          _waterfall.afterError == null) {
        unawaited(_ensureWaterfallImagesAfter(_flowImageCount));
        return true;
      }
      return false;
    }
    if (!animated || MediaQuery.disableAnimationsOf(context)) {
      scroll.jumpTo(target);
    } else {
      final chapter = currentChapter;
      unawaited(
        position
            .animateTo(
              target,
              duration: const Duration(milliseconds: 200),
              curve: Curves.easeOut,
            )
            .then<void>(
              (_) {},
              onError: (Object error, StackTrace stack) {
                if (!_disposed &&
                    mounted &&
                    identical(scroll, _scrollController) &&
                    scroll.positions.contains(position)) {
                  widget.onNavigationError(chapter, error, stack);
                }
              },
            ),
      );
    }
    return true;
  }

  @override
  bool toChapter(int chapter, {bool toLastPage = false}) {
    if (_disposed || !mounted) return false;
    if (!crossChapter) return false;
    _navigateToWaterfallChapter(chapter, toLastPage: toLastPage);
    return true;
  }

  @override
  void cancelKeyboardInput() {
    if (!_disposed && mounted && isCTRLPressed) {
      setState(() => isCTRLPressed = false);
    }
  }

  @override
  void handleKeyEvent(KeyEvent event) {
    if (_disposed || !mounted) return;
    if (event.logicalKey == LogicalKeyboardKey.controlLeft ||
        event.logicalKey == LogicalKeyboardKey.controlRight) {
      setState(() {
        if (event is KeyDownEvent) {
          isCTRLPressed = true;
        } else if (event is KeyUpEvent) {
          isCTRLPressed = false;
        }
      });
    }
    if (event is KeyUpEvent) {
      return;
    }
    bool? forward;
    if ((!data.vertical && !data.reverse) &&
        event.logicalKey == LogicalKeyboardKey.arrowRight) {
      forward = true;
    } else if (data.reverse &&
        event.logicalKey == LogicalKeyboardKey.arrowLeft) {
      forward = true;
    } else if (data.vertical &&
        event.logicalKey == LogicalKeyboardKey.arrowDown) {
      forward = true;
    } else if (data.vertical &&
        event.logicalKey == LogicalKeyboardKey.arrowUp) {
      forward = false;
    } else if ((!data.vertical && !data.reverse) &&
        event.logicalKey == LogicalKeyboardKey.arrowLeft) {
      forward = false;
    } else if (data.reverse &&
        event.logicalKey == LogicalKeyboardKey.arrowRight) {
      forward = false;
    }
    if (forward == true) {
      scrollController.animateTo(
        scrollController.offset + context.height * 0.25,
        duration: const Duration(milliseconds: 200),
        curve: Curves.ease,
      );
    } else if (forward == false) {
      scrollController.animateTo(
        scrollController.offset - context.height * 0.25,
        duration: const Duration(milliseconds: 200),
        curve: Curves.ease,
      );
    }
  }

  @override
  bool handleOnTap(Offset location) {
    if (delayedIsScrolling) {
      return true;
    }
    return false;
  }

  @override
  Future<Uint8List?> getImageByOffset(Offset offset) async {
    return getImageReadByOffset(offset)?.read();
  }

  @override
  ReaderImageRead? getImageReadByOffset(Offset offset) {
    final image = _imageAt(offset);
    if (image == null) return null;
    return ReaderImageRead(
      address: ReaderImageAddress(
        imageKey: image.imageKey,
        sourceKey: image.sourceKey,
        comicId: image.cid,
        chapterId: image.eid,
      ),
      imageNumber: image.page,
      readBytes: widget.readImage,
    );
  }

  @override
  int? getImageIndexByOffset(Offset offset) {
    final image = _imageAt(offset);
    if (image == null || image.eid != widget.chapterId(currentChapter)) {
      return null;
    }
    final index = image.page - 1;
    return index >= 0 &&
            index < images.length &&
            images[index] == image.imageKey
        ? index
        : null;
  }

  ReaderImageProvider? _imageAt(Offset offset) {
    if (_disposed || !mounted) return null;
    final viewport = context.findRenderObject();
    if (viewport is! RenderBox || !viewport.attached || !viewport.hasSize) {
      return null;
    }
    final point = viewport.globalToLocal(offset);
    final viewportBounds = Offset.zero & viewport.size;
    if (!viewportBounds.contains(point)) return null;

    ReaderImageProvider? marginImage;
    for (final candidate in _visibleImageBounds(viewport)) {
      final bounds = candidate.bounds.intersect(viewportBounds);
      if (!bounds.isFinite || bounds.isEmpty) continue;
      if (bounds.contains(point)) return candidate.image;
      // A narrowed flow still owns the blank sides of its visible image row.
      // Do not select across chapter dividers or outside the active viewport.
      final alongImage = data.vertical
          ? point.dy >= bounds.top && point.dy < bounds.bottom
          : point.dx >= bounds.left && point.dx < bounds.right;
      if (alongImage) {
        if (marginImage != null) return null;
        marginImage = candidate.image;
      }
    }
    return marginImage;
  }
}

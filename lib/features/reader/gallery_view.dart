import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:photo_view/photo_view.dart';
import 'package:venera_next/components/loading.dart';
import 'package:venera_next/features/reader/image_downloads.dart';
import 'package:venera_next/features/reader/image_precache.dart';
import 'package:venera_next/foundation/image_work.dart';
import 'package:venera_next/foundation/reader_diagnostics.dart';
import 'package:venera_next/features/reader/comic_image.dart';
import 'package:venera_next/features/reader/auto_reading.dart';
import 'package:venera_next/foundation/context.dart';
import 'package:venera_next/foundation/image_provider/reader_image.dart';

import 'gallery_data.dart';
import 'display_image_provider.dart';
import 'image_dimensions.dart';
import 'image_position.dart';
import 'image_retry.dart';
import 'image_read.dart';
import 'reader_controller.dart';
import 'reader_tap_scope.dart';
import 'reader_viewport.dart';
import 'subtitles/overlay.dart';

class ReaderGalleryView extends StatefulWidget {
  const ReaderGalleryView({
    super.key,
    required this.data,
    required this.imageWork,
    required this.navigation,
    required this.onViewportChanged,
    required this.onReady,
    required this.onPageReported,
    required this.onChapterChanged,
    required this.onCollectImage,
    required this.readerSize,
    required this.readImage,
    this.commentsBuilder,
  });

  final ReaderGalleryData data;
  final ImageWork imageWork;
  final ReaderController navigation;
  final void Function(ReaderImageViewController viewport, bool attached)
  onViewportChanged;
  final VoidCallback onReady;
  final void Function(bool comments, bool refreshEInk) onPageReported;
  final VoidCallback onChapterChanged;
  final VoidCallback onCollectImage;
  final Size Function() readerSize;
  final Future<Uint8List?> Function(ReaderImageAddress image) readImage;
  final WidgetBuilder? commentsBuilder;

  @override
  State<ReaderGalleryView> createState() => GalleryModeState();
}

class GalleryModeState extends State<ReaderGalleryView>
    implements
        ReaderImageViewController,
        AutoReadingViewport,
        AutoReadingImageViewport {
  // Reserve two slots for nearby decoded pages and one for distant downloads.
  late var _imageDownloads = ReaderImageDownloads(
    work: widget.imageWork,
    maximumConcurrent: 1,
  );
  late var _imagePrecache = ReaderImagePrecache(
    work: widget.imageWork,
    maximumConcurrent: 2,
  );
  VoidCallback? _removePrecacheResumeListener;
  Object? _lastPrecache;
  ImageConfiguration? _precacheConfiguration;
  bool _precacheScheduled = false;
  int? _scheduledPrecachePage;
  int? _requestedPrecachePage;
  int _precacheDirection = 1;
  double? _lastScrollPage;
  int? _diagnosticGeneration, _diagnosticPositionBucket;

  void _bindPrecacheResume() {
    _removePrecacheResumeListener?.call();
    _removePrecacheResumeListener = widget.imageWork.addResumeListener(() {
      _lastPrecache = null;
      if (mounted && !_disposed) _schedulePrecache(page);
    });
  }

  late PageController controller;
  late final ValueNotifier<int> _activePage;

  ReaderGalleryData get data => widget.data;
  ReaderController get navigation => widget.navigation;
  int get page => navigation.state.page;
  int get preCacheCount => data.preloadCount;
  final photoViewControllers = <int, PhotoViewController>{};
  int get totalPages => data.totalPages;
  bool isChapterCommentsPage(int pageIndex) => data.isCommentsPage(pageIndex);

  // Preserve the legacy gallery contract: image processing receives the current
  // display page, including for prefetch, rather than the source image index.
  ReaderImageProvider _imageProvider(String key) => ReaderImageProvider(
    key,
    data.sourceKey,
    data.comicId,
    data.chapterId,
    page,
    retryLoadErrors: false,
    automaticImageRetry: widget.imageWork.automaticImageRetry,
    diagnostics: widget.imageWork.diagnostics,
    decodePixelBudget: data.decodePixelBudget,
  );

  ReaderDisplayImageProvider _displayImage(String key) =>
      ReaderDisplayImageProvider(_imageProvider(key), widget.imageWork);

  final imageStates = <State<ComicImage>, int>{};
  final _singleImageStates = <int, AutoReadingImageState>{};

  bool isLongPressing = false;
  bool _disposed = false;
  PhotoViewController? _longPressController;

  int fingers = 0;

  @override
  void initState() {
    _activePage = ValueNotifier(page);
    controller = PageController(
      initialPage: page,
      onAttach: (position) =>
          position.isScrollingNotifier.addListener(_onDiagnosticScrollState),
      onDetach: (position) =>
          position.isScrollingNotifier.removeListener(_onDiagnosticScrollState),
    );
    _lastScrollPage = page.toDouble();
    controller.addListener(_onScroll);
    _bindPrecacheResume();
    widget.onViewportChanged(this, true);
    Future.microtask(() {
      if (mounted) widget.onReady();
    });
    super.initState();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _precacheConfiguration = createLocalImageConfiguration(context);
    _schedulePrecache(page);
  }

  @override
  void didUpdateWidget(covariant ReaderGalleryView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.data.content, data.content) ||
        !identical(oldWidget.imageWork, widget.imageWork)) {
      _singleImageStates.clear();
    }
    if (!identical(oldWidget.imageWork, widget.imageWork)) {
      _diagnosticGeneration = _diagnosticPositionBucket = null;
      _bindPrecacheResume();
      unawaited(_imageDownloads.dispose());
      unawaited(_imagePrecache.dispose());
      _imageDownloads = ReaderImageDownloads(
        work: widget.imageWork,
        maximumConcurrent: 1,
      );
      _imagePrecache = ReaderImagePrecache(
        work: widget.imageWork,
        maximumConcurrent: 2,
      );
      _lastPrecache = null;
    }
    if (oldWidget.onViewportChanged != widget.onViewportChanged) {
      oldWidget.onViewportChanged(this, false);
      widget.onViewportChanged(this, true);
    }
    _schedulePrecache(page);
  }

  @override
  void dispose() {
    _disposed = true;
    _removePrecacheResumeListener?.call();
    _longPressController = null;
    widget.onViewportChanged(this, false);
    keyRepeatTimer?.cancel();
    controller.removeListener(_onScroll);
    controller.dispose();
    _activePage.dispose();
    unawaited(_imagePrecache.dispose());
    unawaited(_imageDownloads.dispose());
    super.dispose();
  }

  @override
  bool get autoReadingReady =>
      autoReadingImages.state == AutoReadingImageState.ready;

  @override
  AutoReadingImageReadiness get autoReadingImages {
    final identity = (data.content, widget.imageWork, page);
    AutoReadingImageReadiness result(AutoReadingImageState state) =>
        AutoReadingImageReadiness(state, identity);
    if (_disposed ||
        !mounted ||
        !controller.hasClients ||
        fingers > 0 ||
        isLongPressing ||
        controller.position.isScrollingNotifier.value) {
      return result(AutoReadingImageState.blocked);
    }
    if (data.isCommentsPage(page)) return result(AutoReadingImageState.ready);
    final photo = photoViewControllers[page];
    final initialScale = photo?.getInitialScale?.call();
    if (initialScale != null &&
        ((photo?.scale ?? initialScale) - initialScale).abs() > 0.01) {
      return result(AutoReadingImageState.blocked);
    }
    final (start, end) = getPageImagesRange(page);
    if (end - start == 1 && !imageStates.containsValue(start)) {
      final observed = data.showImageDimensions || data.observeImageReadiness;
      return result(
        observed
            ? _singleImageStates[page] ?? AutoReadingImageState.loading
            : initialScale == null
            ? AutoReadingImageState.loading
            : AutoReadingImageState.ready,
      );
    }
    final visible = imageStates.entries
        .where((entry) => entry.value >= start && entry.value < end)
        .map((entry) => entry.key)
        .whereType<ComicImageState>()
        .where((image) => image.visibleInReader)
        .toList();
    return result(
      combineAutoReadingImageStates(
        visible.map((image) => image.autoReadingImageState),
      ),
    );
  }

  @override
  AutoReadingStep autoScroll(
    double distance, {
    required bool acrossChapters,
    bool skipUnavailableImages = false,
  }) => AutoReadingStep.finished;

  /// Get the range of images for the given page. [page] is 1-based.
  (int start, int end) getPageImagesRange(int page) =>
      data.layout.imageRange(page, data.images.length);

  /// Get the image indices for current page. Returns null if no images.
  /// Returns a single index if only one image, or a range if multiple images.
  @override
  (int, int)? get currentImageRange {
    if (data.images.isEmpty) {
      return null;
    }
    var (startIndex, endIndex) = getPageImagesRange(page);
    return (startIndex, endIndex);
  }

  void _schedulePrecache(int target) {
    if (_disposed || !mounted) return;
    _scheduledPrecachePage = target;
    if (_precacheScheduled) return;
    _precacheScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _precacheScheduled = false;
      final requested = _scheduledPrecachePage;
      _scheduledPrecachePage = null;
      if (_disposed || !mounted || requested == null) return;
      // Intermediate viewport positions must not supersede an accepted command.
      cache(navigation.state.pendingPage ?? requested);
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _onScroll() {
    if (_disposed || !mounted || !controller.hasClients) return;
    if (!controller.position.hasContentDimensions) return;
    final value = controller.page;
    if (value == null) return;
    _recordDiagnosticViewport(value);
    final delta = value - (_lastScrollPage ?? page.toDouble());
    _lastScrollPage = value;
    if (delta.abs() < .0001) return;
    _notePageRequest(
      navigation.state.pendingPage ??
          (delta > 0 ? value.ceil() : value.floor()),
      delta.sign.toInt(),
    );
  }

  double? get _diagnosticViewportPage =>
      !_disposed &&
          controller.hasClients &&
          controller.position.hasContentDimensions
      ? controller.page
      : null;

  void _onDiagnosticScrollState() {
    if (widget.imageWork.diagnostics?.isRecording != true) return;
    final value = _diagnosticViewportPage;
    if (value != null) _recordDiagnosticViewport(value, force: true);
  }

  void _recordDiagnosticViewport(double value, {bool force = false}) {
    final diagnostics = widget.imageWork.diagnostics;
    final generation = diagnostics?.captureGeneration;
    if (generation == null) return;
    if (_diagnosticGeneration != generation) {
      _diagnosticGeneration = generation;
      _diagnosticPositionBucket = null;
    }
    // Record quarter-page crossings and scroll boundaries, not every tick.
    final bucket = (value * 4).round();
    if (!force && _diagnosticPositionBucket == bucket) return;
    _diagnosticPositionBucket = bucket;
    diagnostics!.recordNavigation(
      ReaderDiagnosticNavigation.viewport,
      page: page,
      chapter: navigation.state.chapter,
      viewportPage: value,
      scrolling: controller.position.isScrollingNotifier.value,
    );
  }

  void _notePageRequest(int target, int direction) {
    if (target < 1 || target > totalPages) return;
    if (target == _requestedPrecachePage && direction == _precacheDirection) {
      return;
    }
    _requestedPrecachePage = target;
    _precacheDirection = direction;
    _schedulePrecache(target);
  }

  void cache(int startPage) {
    final configuration = _precacheConfiguration;
    if (_disposed || !mounted || configuration == null) return;
    final inputs = (
      data.content,
      widget.imageWork,
      navigation,
      data.sourceKey,
      data.comicId,
      data.chapterId,
      page,
      preCacheCount,
      totalPages,
      data.layout.imagesPerPage,
      data.layout.singleImageOnFirstPage,
      data.vertical,
      data.reverse,
      data.decodePixelBudget,
      widget.readerSize(),
      configuration,
      startPage,
      _precacheDirection,
    );
    if (_lastPrecache == inputs) return;
    _lastPrecache = inputs;
    final decoded = <ReaderImageProvider>[];
    final retained = <ReaderImageProvider>[];
    void addPage(int target, List<ReaderImageProvider> providers) {
      if (target < 1 || target > totalPages || isChapterCommentsPage(target)) {
        return;
      }
      final (start, end) = getPageImagesRange(target);
      for (var i = start; i < end; i++) {
        providers.add(_imageProvider(data.images[i]));
      }
    }

    addPage(page, retained);
    addPage(startPage, retained);
    if (preCacheCount > 0 && startPage != page) addPage(startPage, decoded);
    for (final adjacent in [
      startPage + _precacheDirection,
      startPage - _precacheDirection,
    ]) {
      if (preCacheCount <= 0 && adjacent > startPage) continue;
      addPage(adjacent, decoded);
    }
    _imagePrecache.replace(decoded, configuration, retain: retained);
    final ahead = <ReaderImageProvider>[];
    for (var distance = 2; distance <= preCacheCount; distance++) {
      addPage(startPage + _precacheDirection * distance, ahead);
    }
    ReaderDownloadKey address(ReaderImageProvider image) =>
        (image.imageKey, image.sourceKey, image.cid, image.eid);
    _imageDownloads.replace(
      ahead.map(address),
      retain: {...retained.map(address), ...decoded.map(address)},
    );
  }

  @override
  Widget build(BuildContext context) {
    final originalContent = data.content;
    final originalNavigation = navigation;
    return Listener(
      onPointerDown: (event) {
        fingers++;
      },
      onPointerUp: (event) {
        fingers--;
      },
      onPointerCancel: (event) {
        fingers--;
      },
      onPointerMove: (event) {
        if (isLongPressing) {
          final controller = _longPressController;
          if (controller == null ||
              !identical(photoViewControllers[page], controller)) {
            return;
          }
          Offset value = event.delta;
          if (isLongPressing) {
            controller.updateMultiple(position: controller.position + value);
          }
        }
      },
      child: PhotoViewGestureDetectorScope(
        axis: data.vertical ? Axis.vertical : Axis.horizontal,
        child: PageView.builder(
          reverse: data.reverse,
          scrollDirection: data.vertical ? Axis.vertical : Axis.horizontal,
          itemCount: totalPages + 2,
          controller: controller,
          itemBuilder: (context, index) => _buildPhotoPage(context, index),
          onPageChanged: (i) {
            if (_disposed ||
                !mounted ||
                !identical(data.content, originalContent) ||
                !identical(navigation, originalNavigation)) {
              return;
            }
            widget.imageWork.diagnostics?.recordNavigation(
              ReaderDiagnosticNavigation.pageSelected,
              page: page,
              targetPage: i,
              chapter: navigation.state.chapter,
              viewportPage: _diagnosticViewportPage,
            );
            var shouldRefreshEInk = false;
            if (i == 0) {
              if (data.firstChapter ||
                  !navigation.toChapter(
                    navigation.state.chapter - 1,
                    toLastPage: true,
                  )) {
                controller.jumpToPage(1);
              } else {
                shouldRefreshEInk = true;
              }
            } else if (i == totalPages + 1) {
              if (data.lastChapter ||
                  !navigation.toChapter(navigation.state.chapter + 1)) {
                controller.jumpToPage(totalPages);
              } else {
                shouldRefreshEInk = true;
              }
            } else {
              final previousPage = _activePage.value;
              if (page != i) navigation.reportPage(i);
              // A jump commits the logical page before the viewport reports
              // it. EInk refresh follows the actual selection, while ignored
              // intermediate pages of an animation must not change it.
              if (_disposed || !mounted || page != i) return;
              _activePage.value = i;
              _schedulePrecache(i);
              shouldRefreshEInk =
                  i != previousPage && !isChapterCommentsPage(i);
              widget.onPageReported(
                isChapterCommentsPage(i),
                shouldRefreshEInk,
              );
            }
            if (shouldRefreshEInk && (i == 0 || i == totalPages + 1)) {
              widget.onChapterChanged();
            }
            // Neighbours reset their zoom in place without discarding images.
            _longPressController = null;
            isLongPressing = false;
          },
        ),
      ),
    );
  }

  Widget _buildPhotoPage(BuildContext context, int index) {
    final decoration = BoxDecoration(color: context.colorScheme.surface);
    if (index == 0 || index == totalPages + 1) {
      return ClipRect(
        child: PhotoView.customChild(
          backgroundDecoration: decoration,
          child: const SizedBox(),
        ),
      );
    }
    if (isChapterCommentsPage(index)) {
      return ClipRect(
        child: PhotoView.customChild(
          backgroundDecoration: decoration,
          child: widget.commentsBuilder?.call(context) ?? const SizedBox(),
        ),
      );
    }
    final originalContent = data.content;
    final originalWork = widget.imageWork;
    final (start, end) = getPageImagesRange(index);
    final images = List.generate(end - start, (i) => start + i);
    return _GalleryPhotoPage(
      key: ValueKey((
        data.content,
        widget.imageWork,
        data.sourceKey,
        data.comicId,
        data.chapterId,
        data.layout.imagesPerPage,
        data.layout.singleImageOnFirstPage,
        data.vertical,
        data.reverse,
        index,
      )),
      activePage: _activePage,
      index: index,
      onController: (controller, attached) {
        if (attached) {
          photoViewControllers[index] = controller;
        } else if (identical(photoViewControllers[index], controller)) {
          photoViewControllers.remove(index);
        }
      },
      builder: (context, photoPage) {
        final controller = photoPage.controller;
        final subtitleDisplay = SubtitleScope.of(context);
        if (subtitleDisplay != null) {
          unawaited(subtitleDisplay.ensure(data.chapterId));
        }
        final hasSubtitles =
            subtitleDisplay?.hasDialogues(
              data.chapterId,
              data.images[images.first],
            ) ==
            true;
        if (!hasSubtitles &&
            (data.layout.imagesPerPage == 1 || images.length == 1)) {
          final image = _displayImage(data.images[images[0]]);
          final photo = PhotoView(
            backgroundDecoration: decoration,
            filterQuality: FilterQuality.medium,
            controller: controller,
            imageProvider: image,
            fit: BoxFit.contain,
            loadingBuilder: (context, event) => _buildLoading(
              context,
              event,
              message: photoPage.retryProgressMessage,
            ),
            errorBuilder: (_, error, stack, retry) {
              photoPage.imageFailed(error);
              if (identical(originalContent, data.content) &&
                  identical(originalWork, widget.imageWork)) {
                _singleImageStates[index] = photoPage.retryPending
                    ? AutoReadingImageState.loading
                    : AutoReadingImageState.failed;
              }
              return Center(
                child: SingleChildScrollView(
                  child: Listener(
                    onPointerDown: (_) =>
                        ReaderTapScope.maybeOf(context)?.ignoreNextTap(),
                    child: NetworkError(
                      withAppbar: false,
                      message: photoPage.retryMessage(error),
                      retry: photoPage.retryQueued
                          ? null
                          : photoPage.requestImageRetry,
                    ),
                  ),
                ),
              );
            },
          );
          // On explicit retry rebind only the failed photo and its size probe.
          // Both share one display stream, including the first frame/error.
          return data.showImageDimensions ||
                  data.observeImageReadiness ||
                  photoPage.attempt > 0
              ? ReaderImageDimensions(
                  key: ValueKey(photoPage.attempt),
                  image: image,
                  showDimensions: data.showImageDimensions,
                  onLoadState: (state) {
                    if (state == AutoReadingImageState.ready) {
                      photoPage.imageResolved();
                    }
                    if (mounted &&
                        !_disposed &&
                        identical(originalContent, data.content) &&
                        identical(originalWork, widget.imageWork)) {
                      _singleImageStates[index] =
                          state == AutoReadingImageState.failed &&
                              (photoPage.awaitingRetry || photoPage.retryQueued)
                          ? AutoReadingImageState.loading
                          : state;
                    }
                  },
                  child: photo,
                )
              : photo;
        }
        return PhotoView.customChild(
          backgroundDecoration: decoration,
          childSize: MediaQuery.sizeOf(context),
          controller: controller,
          minScale: PhotoViewComputedScale.contained * 1.0,
          maxScale: PhotoViewComputedScale.covered * 10.0,
          child: buildPageImages(images),
        );
      },
    );
  }

  Widget _buildLoading(
    BuildContext context,
    ImageChunkEvent? event, {
    String? message,
  }) {
    final indicator = SizedBox(
      width: 20.0,
      height: 20.0,
      child: CircularProgressIndicator(
        backgroundColor: context.colorScheme.surfaceContainerHigh,
        value: event == null || event.expectedTotalBytes == null
            ? null
            : event.cumulativeBytesLoaded / event.expectedTotalBytes!,
      ),
    );
    return PhotoView.customChild(
      childSize: MediaQuery.of(context).size,
      initialScale: PhotoViewComputedScale.contained,
      minScale: PhotoViewComputedScale.contained * 1.0,
      maxScale: PhotoViewComputedScale.covered * 10.0,
      backgroundDecoration: BoxDecoration(color: context.colorScheme.surface),
      child: Center(
        child: message == null
            ? indicator
            : Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  indicator,
                  const SizedBox(height: 12),
                  Text(message, maxLines: 1, overflow: TextOverflow.ellipsis),
                ],
              ),
      ),
    );
  }

  Widget buildPageImages(List<int> images) {
    Axis axis = (data.vertical) ? Axis.vertical : Axis.horizontal;

    bool reverse = data.reverse;
    if (reverse) {
      images = images.reversed.toList();
    }

    List<Widget> imageWidgets;

    if (images.length == 2) {
      imageWidgets = [
        Expanded(
          child: ComicImage(
            subtitleImage: (
              chapter: data.chapterId,
              imageKey: data.images[images[0]],
            ),
            width: double.infinity,
            height: double.infinity,
            image: _displayImage(data.images[images[0]]),
            showImageDimensions: data.showImageDimensions,
            fit: BoxFit.contain,
            alignment: axis == Axis.vertical
                ? Alignment.bottomCenter
                : Alignment.centerRight,
            onInit: (state) => imageStates[state] = images[0],
            onDispose: (state) => imageStates.remove(state),
          ),
        ),
        Expanded(
          child: ComicImage(
            subtitleImage: (
              chapter: data.chapterId,
              imageKey: data.images[images[1]],
            ),
            width: double.infinity,
            height: double.infinity,
            image: _displayImage(data.images[images[1]]),
            showImageDimensions: data.showImageDimensions,
            fit: BoxFit.contain,
            alignment: axis == Axis.vertical
                ? Alignment.topCenter
                : Alignment.centerLeft,
            onInit: (state) => imageStates[state] = images[1],
            onDispose: (state) => imageStates.remove(state),
          ),
        ),
      ];
    } else {
      imageWidgets = images.map((imageIndex) {
        ImageProvider imageProvider = _displayImage(data.images[imageIndex]);
        return Expanded(
          child: ComicImage(
            subtitleImage: (
              chapter: data.chapterId,
              imageKey: data.images[imageIndex],
            ),
            image: imageProvider,
            showImageDimensions: data.showImageDimensions,
            fit: BoxFit.contain,
            onInit: (state) => imageStates[state] = imageIndex,
            onDispose: (state) => imageStates.remove(state),
          ),
        );
      }).toList();
    }

    return axis == Axis.vertical
        ? Column(children: imageWidgets)
        : Row(children: imageWidgets);
  }

  @override
  Future<void> animateToPage(int page) {
    if (_disposed || !mounted || !controller.hasClients) return Future.value();
    final turn = widget.imageWork.diagnostics?.beginPageTurn(
      page: this.page,
      targetPage: page,
      chapter: navigation.state.chapter,
      viewportPage: _diagnosticViewportPage,
    );
    _notePageRequest(page, page >= controller.page! ? 1 : -1);
    if ((page - controller.page!.round()).abs() > 1) {
      controller.jumpToPage(page > controller.page! ? page - 1 : page + 1);
    }
    final animation = controller.animateToPage(
      page,
      duration: const Duration(milliseconds: 200),
      curve: Curves.ease,
    );
    if (turn == null) return animation;
    return animation.whenComplete(
      () => turn.finish(
        page: this.page,
        viewportPage: _diagnosticViewportPage,
        scrolling: !_disposed && controller.hasClients
            ? controller.position.isScrollingNotifier.value
            : null,
      ),
    );
  }

  @override
  void toPage(int page) {
    if (_disposed || !mounted || !controller.hasClients) return;
    widget.imageWork.diagnostics?.recordNavigation(
      ReaderDiagnosticNavigation.jumpToPage,
      page: this.page,
      targetPage: page,
      chapter: navigation.state.chapter,
      viewportPage: _diagnosticViewportPage,
    );
    _notePageRequest(page, page >= controller.page! ? 1 : -1);
    controller.jumpToPage(page);
  }

  @override
  bool toChapter(int chapter, {bool toLastPage = false}) {
    return false;
  }

  @override
  void handleDoubleTap(Offset location) {
    if (_disposed || !mounted) return;
    if (data.doubleTapCollect) {
      widget.onCollectImage();
      return;
    }
    photoViewControllers[page]?.onDoubleClick?.call();
  }

  @override
  void handleLongPressDown(Offset location) {
    if (_disposed || !mounted || fingers != 1) {
      return;
    }
    final photoViewController = photoViewControllers[page];
    final initial = photoViewController?.getInitialScale?.call();
    if (photoViewController == null || initial == null) return;
    _longPressController = photoViewController;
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
    isLongPressing = true;
  }

  @override
  void handleLongPressUp(Offset location) {
    if (_disposed || !mounted || !isLongPressing) {
      return;
    }
    final original = _longPressController;
    _longPressController = null;
    isLongPressing = false;
    if (original == null || !identical(photoViewControllers[page], original)) {
      return;
    }
    final target = original.getInitialScale?.call();
    if (target != null) original.animateScale?.call(target);
  }

  Timer? keyRepeatTimer;

  @override
  void cancelKeyboardInput() {
    keyRepeatTimer?.cancel();
    keyRepeatTimer = null;
  }

  @override
  void handleKeyEvent(KeyEvent event) {
    if (_disposed || !mounted) return;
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
    if (event is KeyDownEvent) {
      if (keyRepeatTimer != null) {
        keyRepeatTimer!.cancel();
        keyRepeatTimer = null;
      }
      if (forward == true) {
        navigation.toPage(page + 1);
      } else if (forward == false) {
        navigation.toPage(page - 1);
      }
    }
    if (event is KeyRepeatEvent && forward != null && keyRepeatTimer == null) {
      keyRepeatTimer = Timer.periodic(
        data.pageAnimation
            ? const Duration(milliseconds: 200)
            : const Duration(milliseconds: 50),
        (timer) {
          if (!mounted) {
            timer.cancel();
            return;
          } else if (forward == true) {
            navigation.toPage(page + 1);
          } else if (forward == false) {
            navigation.toPage(page - 1);
          }
        },
      );
    }
    if (event is KeyUpEvent && keyRepeatTimer != null) {
      keyRepeatTimer!.cancel();
      keyRepeatTimer = null;
    }
  }

  @override
  bool handleOnTap(Offset location) {
    return false;
  }

  @override
  Future<Uint8List?> getImageByOffset(Offset offset) async {
    return getImageReadByOffset(offset)?.read();
  }

  @override
  ReaderImageRead? getImageReadByOffset(Offset offset) {
    final index = getImageIndexByOffset(offset);
    if (index == null) return null;
    return ReaderImageRead(
      address: ReaderImageAddress(
        imageKey: data.images[index],
        sourceKey: data.sourceKey,
        comicId: data.comicId,
        chapterId: data.chapterId,
      ),
      imageNumber: index + 1,
      readBytes: widget.readImage,
    );
  }

  @override
  int? getImageIndexByOffset(Offset offset) {
    if (_disposed || !mounted) return null;
    var range = currentImageRange;
    if (range == null) return null;

    var (startIndex, endIndex) = range;
    int actualImageCount = endIndex - startIndex;

    if (actualImageCount == 1) {
      return startIndex;
    }

    for (final entry in imageStates.entries) {
      if ((entry.key as ComicImageState).containsPoint(offset)) {
        final index = entry.value;
        if (index >= startIndex && index < endIndex) {
          return index;
        }
      }
    }

    return startIndex < endIndex ? startIndex : null;
  }
}

/// Keep a loaded neighbour's image mounted when it becomes active. Its zoom
/// resets in place, and its controller is released only on actual unmount.
class _GalleryPhotoPage extends StatefulWidget {
  const _GalleryPhotoPage({
    super.key,
    required this.activePage,
    required this.index,
    required this.onController,
    required this.builder,
  });
  final ValueNotifier<int> activePage;
  final int index;
  final void Function(PhotoViewController, bool) onController;
  final Widget Function(BuildContext, _GalleryPhotoPageState) builder;
  @override
  State<_GalleryPhotoPage> createState() => _GalleryPhotoPageState();
}

class _GalleryPhotoPageState extends State<_GalleryPhotoPage>
    with ReaderImageRetry<_GalleryPhotoPage> {
  final controller = PhotoViewController();
  int attempt = 0;

  @override
  void retryImage() => setState(() => attempt++);

  @override
  void initState() {
    super.initState();
    widget.onController(controller, true);
    widget.activePage.addListener(_onActivePageChanged);
  }

  void _onActivePageChanged() {
    if (widget.activePage.value == widget.index) controller.reset();
  }

  @override
  void didUpdateWidget(covariant _GalleryPhotoPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.activePage != widget.activePage) {
      oldWidget.activePage.removeListener(_onActivePageChanged);
      widget.activePage.addListener(_onActivePageChanged);
    }
  }

  @override
  Widget build(BuildContext context) =>
      ClipRect(child: widget.builder(context, this));
  @override
  void dispose() {
    widget.activePage.removeListener(_onActivePageChanged);
    widget.onController(controller, false);
    controller.dispose();
    super.dispose();
  }
}

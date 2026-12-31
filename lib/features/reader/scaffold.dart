import 'dart:async';
import 'package:venera_next/components/settings_save_state.dart';
import 'package:venera_next/components/tv_navigation.dart';
import 'tv_input.dart';

import 'package:venera_next/features/reader/status_info.dart';
import 'package:flutter/material.dart';
import 'package:venera_next/features/reader/progress_bar.dart';
import 'package:venera_next/features/reader/bottom_actions.dart';
import 'package:venera_next/features/reader/top_bar.dart';
import 'package:venera_next/components/message.dart';
import 'package:venera_next/features/reader/sidebar_binding.dart';
import 'package:venera_next/features/history/history_api.dart'
    show ImageFavoriteResult;
import 'package:venera_next/features/reader/image_favorite_controller.dart';
import 'package:venera_next/features/reader/image_retry.dart';
import 'package:venera_next/features/reader/brightness.dart';
import 'package:venera_next/features/reader/auto_reading.dart';
import 'package:venera_next/features/reader/chapter_comments.dart';
import 'package:venera_next/features/reader/comments_controller.dart';
import 'package:venera_next/features/reader/chapter_navigation.dart';
import 'package:venera_next/features/reader/chapter_navigation_button.dart';
import 'package:venera_next/features/reader/chapters.dart';
import 'package:venera_next/features/reader/chapter_menu.dart';
import 'package:venera_next/features/reader/eink_refresh.dart';
import 'package:venera_next/features/reader/eink_refresh_controller.dart';
import 'package:venera_next/features/reader/gesture_port.dart';
import 'package:venera_next/features/reader/menu_lock_control.dart';
import 'package:venera_next/features/reader/image_favorite_swipe.dart';
import 'package:venera_next/features/reader/platform_effects_controller.dart';
import 'shell_data.dart';
import 'progress_navigation.dart';
import 'package:venera_next/foundation/context.dart';
import 'package:venera_next/features/reader/image_export.dart';
import 'package:venera_next/features/reader/image_export_binding.dart';
import 'package:venera_next/foundation/image_work.dart';
import 'package:venera_next/foundation/reader_diagnostics.dart';
import 'package:venera_next/features/reader/settings_effects.dart';
import 'package:venera_next/features/reader/settings_panel.dart';
import 'package:venera_next/features/reader/image_selection.dart';
import 'package:venera_next/features/reader/image_picker.dart';
import 'package:venera_next/foundation/log.dart';
import 'package:venera_next/foundation/reader_settings.dart' as preferences;
import 'package:venera_next/foundation/reader_menu_lock.dart';
import 'package:venera_next/foundation/translations.dart';
import 'package:venera_next/foundation/app_locale.dart';
import 'package:venera_next/routing/settings.dart';

class ReaderScaffold extends StatefulWidget {
  const ReaderScaffold({
    super.key,
    required this.data,
    required this.progress,
    required this.onExit,
    required this.onFullscreen,
    required this.onToggleAutomaticReading,
    required this.acquireSidebarPause,
    required this.readImagePickContext,
    required this.imageWork,
    required this.orientation,
    required this.onRotate,
    required this.onSystemUiChanged,
    required this.createChapterMenu,
    required this.favoriteChanges,
    required this.createFavoriteQuery,
    required this.createImageFavorite,
    required this.createImageExport,
    required this.createSettings,
    required this.createChapterComments,
    required this.chapterNavigation,
    required this.child,
    this.readBrightnessSettings,
    this.brightnessChanges,
    this.onDiagnostics,
    this.subtitleControls,
    this.onRemoteKey,
    this.onCancelRemoteKeys,
    this.readMenuLockPreferences,
    this.saveMenuLockPosition,
    this.markMenuLockHintShown,
  });

  final ReaderShellData data;
  final preferences.ReaderSettings Function()? readBrightnessSettings;
  final Listenable? brightnessChanges;
  final ReaderProgressRequest progress;
  final Future<void> Function() onExit;
  final VoidCallback? onFullscreen;
  final bool Function() onToggleAutomaticReading;
  final VoidCallback Function() acquireSidebarPause;
  final ReaderImagePickContext? Function() readImagePickContext;
  final ImageWork imageWork;
  final ReaderOrientation orientation;
  final VoidCallback? onRotate;
  final void Function(bool menuOpen) onSystemUiChanged;
  final ReaderChapterMenuRequest? Function() createChapterMenu;
  final Listenable favoriteChanges;
  final ReaderImageFavoriteQuery? Function() createFavoriteQuery;
  final ReaderImageFavoriteRequest? Function() createImageFavorite;
  final ReaderImageExportRequest? Function() createImageExport;
  final ReaderSettingsRequest? Function() createSettings;
  final ReaderChapterCommentsRequest? Function() createChapterComments;
  final ReaderChapterNavigationAction? chapterNavigation;
  final Widget child;
  final VoidCallback? onDiagnostics;
  final Widget? subtitleControls;
  final ValueChanged<KeyEvent>? onRemoteKey;
  final VoidCallback? onCancelRemoteKeys;
  final ReaderMenuLockPreferences Function()? readMenuLockPreferences;
  final ReaderMenuLockPositionWriter? saveMenuLockPosition;
  final Future<void> Function()? markMenuLockHintShown;

  @override
  State<ReaderScaffold> createState() => ReaderScaffoldState();
}

class ReaderScaffoldState extends State<ReaderScaffold> {
  var _brightnessPreview = ReaderBrightnessPreview();
  Listenable? _brightnessSignals;
  Object? _topBarInputs, _bottomActionInputs, _brightnessOverlayInputs;
  Widget? _topBar, _brightnessPanel, _brightnessOverlay;
  List<Widget>? _bottomActions;

  Listenable get _brightnessChanges => _brightnessSignals ??= Listenable.merge([
    _brightnessPreview,
    widget.brightnessChanges,
  ]);

  preferences.ReaderSettings get _brightnessSettings =>
      widget.readBrightnessSettings?.call() ?? widget.data.preferences;

  bool _isOpen = false;

  bool _isMenuLocked = false;

  final _menuLockKey = GlobalKey<ReaderMenuLockControlState>();
  late var _imageRetries = ReaderImageRetries(
    automatic: widget.imageWork.automaticImageRetry,
  );

  bool _brightnessPanelOpen = false;

  final EInkRefreshController _eInkRefreshController = EInkRefreshController();

  static const kTopBarHeight = 56.0;

  bool get isOpen => _isOpen;

  bool get isMenuLocked => _isMenuLocked;

  ReaderGesturePort? _gesturePort;
  ReaderGesturePort? get gestureDetectorState => _gesturePort;
  void onGesturePortChanged(ReaderGesturePort port, bool attached) {
    if (!attached && !identical(_gesturePort, port)) return;
    _gesturePort = attached ? port : null;
    _imageFavoriteSwipe.attach(_gesturePort);
    if (attached && mounted) addDragListener();
  }

  late final _imageFavoriteSwipe = ImageFavoriteSwipeBinding(
    isVertical: () => widget.data.vertical,
    collect: addImageFavorite,
  );

  void addDragListener() {
    if (!mounted) return;
    _imageFavoriteSwipe.setEnabled(widget.data.swipeToCollect);
  }

  @override
  void initState() {
    super.initState();
    widget.favoriteChanges.addListener(_imageFavoritesChanged);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Text scale, theme and platform accessibility can change while closed.
    _topBarInputs = _bottomActionInputs = null;
  }

  @override
  void dispose() {
    _brightnessPreview.dispose();
    widget.favoriteChanges.removeListener(_imageFavoritesChanged);
    unawaited(_favorites.dispose());
    _sidebarBinding.dispose();
    _imageFavoriteSwipe.dispose();
    _gesturePort = null;
    unawaited(_exporter?.dispose());
    _imagePicker.dispose();
    _selectionOverlay.dispose();
    _eInkRefreshController.dispose();
    _imageRetries.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(ReaderScaffold oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.brightnessChanges, widget.brightnessChanges)) {
      _brightnessSignals = null;
      _brightnessOverlayInputs = null;
    }
    if (!identical(oldWidget.favoriteChanges, widget.favoriteChanges)) {
      oldWidget.favoriteChanges.removeListener(_imageFavoritesChanged);
      widget.favoriteChanges.addListener(_imageFavoritesChanged);
      _favorites.invalidate();
    }
    if (oldWidget.data.comicId != widget.data.comicId ||
        oldWidget.data.sourceKey != widget.data.sourceKey ||
        !identical(oldWidget.imageWork, widget.imageWork)) {
      _replaceBrightnessPreview();
      _isMenuLocked = false;
      _gesturePort?.cancelMenuRequests();
    }
    if (oldWidget.data.swipeToCollect != widget.data.swipeToCollect) {
      addDragListener();
    }
    if (!identical(oldWidget.imageWork, widget.imageWork)) {
      _imageRetries.dispose();
      _imageRetries = ReaderImageRetries(
        automatic: widget.imageWork.automaticImageRetry,
      );
      unawaited(_favorites.dispose());
      _favorites = _createFavorites();
      unawaited(_exporter?.dispose());
      _exporter = null;
    }
  }

  void _replaceBrightnessPreview() {
    _sidebarBinding.close();
    _brightnessPreview.dispose();
    _brightnessPreview = ReaderBrightnessPreview();
    _brightnessSignals = null;
    _brightnessPanel = _brightnessOverlay = null;
    _topBarInputs = _bottomActionInputs = _brightnessOverlayInputs = null;
  }

  void _applySystemUiMode() {
    widget.onSystemUiChanged(_isOpen);
  }

  void openOrClose() {
    if (!mounted || _isMenuLocked) return;
    setState(() {
      _isOpen = !_isOpen;
      if (!_isOpen) {
        _brightnessPanelOpen = false;
      }
    });
    _applySystemUiMode();
  }

  void lockMenu() {
    if (!mounted || _isMenuLocked) return;
    setState(() {
      _isMenuLocked = true;
      _isOpen = false;
      _brightnessPanelOpen = false;
    });
    _gesturePort?.cancelMenuRequests();
    _sidebarBinding.close();
    _applySystemUiMode();
  }

  void unlockMenu() {
    if (!mounted || !_isMenuLocked) return;
    // A tap accepted while locked must not open a menu after unlocking.
    _gesturePort?.cancelMenuRequests();
    setState(() => _isMenuLocked = false);
  }

  void _toggleMenuFromRemote() {
    if (_isMenuLocked) {
      unlockMenu();
    } else {
      openOrClose();
    }
  }

  void update() {
    if (mounted) setState(() {});
  }

  void requestEInkRefresh() {
    if (!mounted || !widget.data.gallery) {
      return;
    }

    final settings = widget.data.preferences;
    if (!settings.eInkRefreshEnabled) {
      _eInkRefreshController.reset();
      return;
    }
    _eInkRefreshController.onPageChanged(
      interval: settings.eInkRefreshInterval,
      durationMilliseconds: settings.eInkRefreshDuration,
      style: EInkRefreshStyle.fromKey(settings.eInkRefreshStyle),
    );
  }

  void resetEInkRefreshCounter() {
    _eInkRefreshController.reset();
  }

  @override
  Widget build(BuildContext context) {
    final isOnChapterCommentsPage = widget.data.onCommentsPage;
    final brightnessPanelVisible = _isOpen && _brightnessPanelOpen;
    final menuDuration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 180);
    final scaler = MediaQuery.textScalerOf(context);
    final titleScale = [12.0, 16.0, 18.0]
        .map((size) => scaler.scale(size) / size)
        .fold(1.0, (largest, scale) => scale > largest ? scale : largest);
    final topBarHeight = kTopBarHeight * titleScale;
    final showPageInformation =
        !isOnChapterCommentsPage &&
        widget.data.preferences.showPageNumberInReader &&
        widget.progress.maxPage > 0;
    final showStatusInformation =
        !isOnChapterCommentsPage &&
        widget.data.preferences.enableClockAndBatteryInfoInReader;
    // Chapter title/page can wrap into two rows, with status on a third row.
    final informationRows = showPageInformation
        ? (showStatusInformation ? 3 : 2)
        : (showStatusInformation ? 1 : 0);
    var menuLockBottomClearance = informationRows > 0
        ? 25 +
              scaler.scale(14).clamp(14.0, double.infinity) *
                  1.75 *
                  informationRows
        : 0.0;
    if (widget.chapterNavigation?.isCurrent == true &&
        menuLockBottomClearance < 94) {
      menuLockBottomClearance = 94;
    }
    return TvReaderInput(
      menuOpen: _isOpen,
      contentInteractive: isOnChapterCommentsPage,
      onToggleMenu: _toggleMenuFromRemote,
      onReadKey: widget.onRemoteKey ?? (_) {},
      onCancelReadKeys: widget.onCancelRemoteKeys ?? () {},
      onExit: widget.onExit,
      child: Stack(
        children: [
          Positioned.fill(
            child: AbsorbPointer(
              absorbing: widget.data.animating,
              child: ExcludeFocus(
                excluding: _isOpen && TvNavigation.enabledOf(context),
                child: ReaderImageRetryScope(
                  retries: _imageRetries,
                  child: widget.child,
                ),
              ),
            ),
          ),
          if (!isOnChapterCommentsPage)
            Positioned.fill(child: _buildBrightnessOverlay()),
          if (!isOnChapterCommentsPage) _buildInformation(),
          ReaderChapterNavigationButton(action: widget.chapterNavigation),
          AnimatedPositioned(
            duration: menuDuration,
            top: _isOpen ? 0 : -(topBarHeight + context.padding.top),
            left: 0,
            right: 0,
            // Insets change immediately when the native/custom frame changes.
            // Keep content height in sync; animate only its entrance position.
            child: SizedBox(
              height: topBarHeight + context.padding.top,
              child: _menuRegion(visible: _isOpen, child: buildTop()),
            ),
          ),
          AnimatedPositioned(
            duration: menuDuration,
            bottom: _isOpen
                ? 0
                : -(ReaderBottomBar.height +
                      MediaQuery.of(context).padding.bottom),
            left: 0,
            right: 0,
            child: _menuRegion(
              visible: _isOpen,
              child: ListenableBuilder(
                listenable: _brightnessChanges,
                builder: (context, _) => buildBottom(),
              ),
            ),
          ),
          AnimatedPositioned(
            duration: menuDuration,
            curve: Curves.easeOut,
            right: 16 + context.padding.right,
            bottom: brightnessPanelVisible
                ? ReaderBottomBar.height + context.padding.bottom + 12
                : -context.height,
            child: _menuRegion(
              visible: brightnessPanelVisible,
              child: buildBrightnessPanel(),
            ),
          ),
          Positioned.fill(
            child: SettingsSaveScope(
              work: widget.imageWork,
              child: ReaderMenuLockControl(
                key: _menuLockKey,
                visible: _isMenuLocked,
                identity: (
                  widget.data.comicId,
                  widget.data.sourceKey,
                  widget.imageWork,
                ),
                onUnlock: unlockMenu,
                readPreferences: widget.readMenuLockPreferences,
                savePosition: widget.saveMenuLockPosition,
                markHintShown: widget.markMenuLockHintShown,
                bottomClearance: menuLockBottomClearance,
              ),
            ),
          ),
          Positioned.fill(
            child: EInkRefreshOverlay(controller: _eInkRefreshController),
          ),
        ],
      ),
    );
  }

  Widget _menuRegion({required bool visible, required Widget child}) =>
      ExcludeFocus(
        excluding: !visible,
        child: ExcludeSemantics(
          excluding: !visible,
          child: IgnorePointer(
            ignoring: !visible,
            child: TickerMode(enabled: visible, child: child),
          ),
        ),
      );

  Widget _buildBrightnessOverlay() {
    final inputs = (
      _brightnessChanges,
      widget.readBrightnessSettings,
      widget.data.preferences.readerBrightnessEnabled,
      widget.data.preferences.readerBrightness,
    );
    if (_brightnessOverlay != null && _brightnessOverlayInputs == inputs) {
      return _brightnessOverlay!;
    }
    _brightnessOverlayInputs = inputs;
    return _brightnessOverlay = ListenableBuilder(
      listenable: _brightnessChanges,
      builder: (context, _) {
        // The live settings listener remains active between page reports.
        final settings = _brightnessSettings;
        return ReaderBrightnessOverlay(
          enabled:
              _brightnessPreview.enabled ?? settings.readerBrightnessEnabled,
          brightness:
              _brightnessPreview.brightness ?? settings.readerBrightness,
        );
      },
    );
  }

  Widget buildTop() {
    final showComments = shouldShowChapterComments();
    final inputs = (
      widget.data.title,
      widget.data.chapterTitle,
      showComments,
      widget.imageWork,
      widget.onDiagnostics != null,
      widget.subtitleControls?.key,
      appLocale,
    );
    if (_topBar != null && _topBarInputs == inputs) return _topBar!;
    _topBarInputs = inputs;
    return _topBar = ReaderTopBar(
      title: widget.data.title,
      chapterTitle: widget.data.chapterTitle,
      onBack: () => unawaited(widget.onExit()),
      actions: [
        ReaderRetryImagesButton(retries: _imageRetries),
        ?widget.subtitleControls,
        if (widget.onDiagnostics != null &&
            widget.imageWork.diagnostics != null)
          ListenableBuilder(
            listenable: widget.imageWork.diagnostics!,
            builder: (context, _) => Tooltip(
              message: widget.imageWork.diagnostics!.isRecording
                  ? 'Stop and review'.tl
                  : 'Reading diagnostics'.tl,
              child: IconButton(
                icon: Icon(
                  widget.imageWork.diagnostics!.isRecording
                      ? Icons.stop_circle_outlined
                      : Icons.speed,
                ),
                onPressed: () {
                  if (_isOpen) openOrClose();
                  widget.onDiagnostics!();
                },
              ),
            ),
          ),
        if (showComments)
          Tooltip(
            message: "Chapter Comments".tl,
            child: IconButton(
              icon: const Icon(Icons.comment),
              onPressed: openChapterComments,
            ),
          ),
        Tooltip(
          message: 'Lock reader menu'.tl,
          child: IconButton(
            key: const ValueKey('reader-menu-lock'),
            icon: const Icon(Icons.lock_outline),
            onPressed: lockMenu,
          ),
        ),
        Tooltip(
          message: "Settings".tl,
          child: IconButton(
            icon: const Icon(Icons.settings),
            onPressed: openSetting,
          ),
        ),
      ],
    );
  }

  late var _favorites = _createFavorites();

  ReaderImageFavoriteController
  _createFavorites() => ReaderImageFavoriteController(
    work: widget.imageWork,
    onChanged: () {
      // Keep background status reads available to quick collection. Only
      // visible controls need repainting; invalidation still rebinds a query.
      if (mounted &&
          (isOpen ||
              _favorites.status == ReaderImageFavoriteStatus.unavailable)) {
        update();
      }
    },
    cancelSelection: _selectionOverlay.cancel,
    onUnsupported: () => showToast(
      message: 'Local comic collection is not supported at present'.tl,
      context: context,
    ),
    onResult: (result) => showToast(
      message: switch (result) {
        ImageFavoriteResult.protectedCover =>
          'The cover cannot be uncollected here'.tl,
        ImageFavoriteResult.chapterOrderChanged =>
          'The chapter order of the comic may have changed, temporarily not supported for collection'
              .tl,
        ImageFavoriteResult.collected => 'Successfully collected'.tl,
        ImageFavoriteResult.uncollected => 'Uncollected the image'.tl,
      },
      context: context,
      seconds: 1,
    ),
    onError: (error, stack) {
      Log.error('Image Favorite', error, stack);
      showToast(message: error.toString(), context: context, seconds: 1);
    },
  );

  void _imageFavoritesChanged() => _favorites.invalidate();

  void addImageFavorite() =>
      unawaited(_favorites.collect(widget.createImageFavorite(), _pickImage));

  Future<int?> _pickImage() async {
    final selection = await _imagePicker.pick();
    return selection != null &&
            selection.isCurrent(widget.readImagePickContext())
        ? selection.index
        : null;
  }

  Future<void> _showKeyboardShortcuts() async {
    final data = widget.data;
    final release = widget.acquireSidebarPause();
    try {
      await showDialog<void>(
        context: context,
        builder: (_) => ReaderShortcutsDialog(
          vertical: data.vertical,
          gallery: data.gallery,
        ),
      );
    } finally {
      release();
    }
  }

  Widget buildBottom() {
    _favorites.bind(widget.createFavoriteQuery());
    return _buildBottom();
  }

  Widget _buildBottom() {
    final progress = widget.progress;
    final work = widget.imageWork;
    final displayPage = progress.maxPage > 0
        ? progress.page.clamp(1, progress.maxPage)
        : null;
    final text = displayPage == null
        ? null
        : widget.data.hasChapters
        ? "E${progress.chapter} : P$displayPage"
        : "P$displayPage";
    String edgeLabel(int direction) {
      final target = progress.chapter + direction;
      if (target >= 1 && target <= progress.maxChapter) {
        return direction < 0 ? 'Previous chapter'.tl : 'Next chapter'.tl;
      }
      return 'Page @page'.tlParams({
        'page': direction < 0 ? '1' : '${progress.maxPage}',
      });
    }

    final brightnessEnabled =
        _brightnessPreview.enabled ??
        _brightnessSettings.readerBrightnessEnabled;
    final showShortcuts =
        widget.onFullscreen != null && !TvNavigation.enabledOf(context);
    final actionInputs = (
      work,
      Theme.of(context),
      appLocale,
      MediaQuery.disableAnimationsOf(context),
      _favorites.status,
      _favorites.loadingPlaceholder,
      _favorites.collecting,
      _favorites.canCollect,
      widget.onFullscreen != null,
      showShortcuts,
      widget.onRotate != null,
      widget.orientation,
      brightnessEnabled,
      widget.data.automaticReading,
      widget.data.hasChapters,
    );
    if (_bottomActions == null || _bottomActionInputs != actionInputs) {
      _bottomActionInputs = actionInputs;
      _bottomActions = buildReaderBottomActions(
        context,
        imageFavoriteStatus: _favorites.status,
        loadingPlaceholder: _favorites.loadingPlaceholder,
        imageCollecting: _favorites.collecting,
        onCollect: _favorites.canCollect ? addImageFavorite : null,
        onRetryImageStatus: _favorites.retry,
        onKeyboardShortcuts: showShortcuts ? _showKeyboardShortcuts : null,
        onFullscreen: widget.onFullscreen == null
            ? null
            : () {
                if (!mounted || !identical(widget.imageWork, work)) return;
                widget.onFullscreen?.call();
              },
        orientation: widget.orientation,
        onRotate: widget.onRotate == null
            ? null
            : () {
                if (!mounted || !identical(widget.imageWork, work)) return;
                widget.onRotate?.call();
              },
        brightnessEnabled: brightnessEnabled,
        onBrightness: () =>
            setState(() => _brightnessPanelOpen = !_brightnessPanelOpen),
        automaticReading: ReaderAutomaticReadingAction(
          tooltip: switch (widget.data.automaticReading) {
            AutoReadingStatus.waiting =>
              'Automatic reading is waiting for content'.tl,
            AutoReadingStatus.paused => 'Automatic reading is paused'.tl,
            _ => 'Start or stop automatic reading'.tl,
          },
          active: widget.data.automaticReadingActive,
          playing: widget.data.automaticReadingActive,
          onPressed: () {
            if (!mounted || !identical(widget.imageWork, work)) return;
            final active = widget.onToggleAutomaticReading();
            if (mounted && active && isOpen) openOrClose();
            update();
          },
        ),
        onChapters: widget.data.hasChapters ? openChapterDrawer : null,
        onSave: saveCurrentImage,
        onSaveAs: saveCurrentImageAs,
        onShare: share,
      );
    }

    return ReaderBottomBar(
      label: text,
      labelSample: widget.data.hasChapters
          ? 'E${progress.maxChapter} : P${progress.maxPage}'
          : 'P${progress.maxPage}',
      actions: _bottomActions!,
      page: progress.page,
      maxPage: progress.maxPage,
      reversed: progress.reversed,
      isOpen: isOpen,
      progressIdentity: progress.identity,
      onPageChanged: progress.selectPage,
      onPrevious: progress.previous,
      onNext: progress.next,
      previousTooltip: edgeLabel(progress.reversed ? 1 : -1),
      nextTooltip: edgeLabel(progress.reversed ? -1 : 1),
    );
  }

  Widget buildBrightnessPanel() => _brightnessPanel ??= SettingsSaveScope(
    work: widget.imageWork,
    child: ReaderBrightnessSetting(
      comicId: widget.data.comicId,
      sourceKey: widget.data.sourceKey,
      preview: _brightnessPreview,
      panel: true,
      onChanged: _onSettingChanged,
    ),
  );

  Widget _buildInformation() {
    final preferences = widget.data.preferences;
    final progress = widget.progress;
    final showPage = preferences.showPageNumberInReader && progress.maxPage > 0;
    final showStatus = preferences.enableClockAndBatteryInfoInReader;
    if (!showPage && !showStatus) return const SizedBox.shrink();
    final padding = context.padding;
    return Positioned(
      bottom: 13 + padding.bottom,
      left: 25 + padding.left,
      right: 25 + padding.right,
      child: IgnorePointer(
        child: OverflowBar(
          alignment: showPage
              ? MainAxisAlignment.spaceBetween
              : MainAxisAlignment.end,
          spacing: 12,
          overflowSpacing: 4,
          overflowAlignment: OverflowBarAlignment.end,
          children: [
            if (showPage)
              ReaderPageInfo(
                page: progress.page,
                maxPage: progress.maxPage,
                chapterTitle: widget.data.hasChapters
                    ? widget.data.chapterTitle ?? 'E${progress.chapter}'
                    : null,
              ),
            if (showStatus)
              const ReaderStatusInfo(
                key: ValueKey('reader-status-information'),
              ),
          ],
        ),
      ),
    );
  }

  void openChapterDrawer() {
    if (!mounted || _isMenuLocked) return;
    final request = widget.createChapterMenu();
    if (request == null) return;
    ReaderSidebarHandle? handle;
    handle = _sidebarBinding.show(
      context,
      ReaderChaptersView(
        data: request.data,
        onSelect: (chapter) {
          if (handle?.isCurrent != true) return;
          request.select(chapter);
          handle?.close();
        },
        onClose: () => handle?.close(),
      ),
    );
  }

  ReaderImageExportBinding? _exporter;
  ReaderImageExportBinding get _imageExporter =>
      _exporter ??= ReaderImageExportBinding(
        context: context,
        work: widget.imageWork,
        cancelSelection: _selectionOverlay.cancel,
        createRequest: () => widget.createImageExport(),
        pick: _pickImage,
      );

  void saveCurrentImage() => unawaited(_imageExporter.export(sharing: false));
  void saveCurrentImageAs() =>
      unawaited(_imageExporter.export(sharing: false, chooseLocation: true));
  void share() => unawaited(_imageExporter.export(sharing: true));

  void openSetting() {
    if (!mounted || _isMenuLocked) return;
    widget.imageWork.diagnostics?.stop(ReaderDiagnosticStop.interrupted);
    final request = widget.createSettings();
    if (request == null || !request.isCurrent()) return;
    final work = widget.imageWork;
    bool isCurrent() =>
        mounted && identical(widget.imageWork, work) && request.isCurrent();
    setState(() {
      _brightnessPanelOpen = false;
    });
    _openSideBar(
      ReaderSettingsPanel(
        request: request,
        work: work,
        isCurrent: isCurrent,
        onChanged: (key) {
          if (isCurrent()) {
            request.apply(key, applyShellEffect: _applyShellEffect);
          }
        },
        brightnessPreview: _brightnessPreview,
        configureMenuLock: () {
          if (isCurrent()) _menuLockKey.currentState?.openPositionPanel();
        },
      ),
      width: 400,
    );
  }

  void _onSettingChanged(String key) {
    if (!mounted) return;
    widget.createSettings()?.apply(key, applyShellEffect: _applyShellEffect);
  }

  void _applyShellEffect(ReaderSettingEffect effect) {
    if (!mounted) return;
    switch (effect) {
      case ReaderSettingEffect.rebindImageGesture:
        addDragListener();
      case ReaderSettingEffect.resetEInk:
        resetEInkRefreshCounter();
      case ReaderSettingEffect.updateSystemUi:
        _applySystemUiMode();
      case ReaderSettingEffect.rebuildShell:
        update();
      default:
        throw ArgumentError.value(effect, 'effect', 'Not a shell effect');
    }
  }

  late final _sidebarBinding = ReaderSidebarBinding(
    canOpen: () => mounted && !_isMenuLocked,
    acquireInteraction: () {
      final releasePause = widget.acquireSidebarPause();
      final gesture = gestureDetectorState;
      gesture?.ignoreNextTap();
      return () {
        try {
          releasePause();
        } finally {
          gesture?.clearIgnoreNextTap();
        }
      };
    },
    onError: (error, stack) {
      Log.error('Reader', 'Failed to open sidebar: $error', stack);
      if (mounted) context.showMessage(message: error.toString());
    },
  );

  void _openSideBar(Widget widget, {double width = 400}) =>
      _sidebarBinding.show(context, widget, width: width);

  bool shouldShowChapterComments() {
    return widget.createChapterComments() != null;
  }

  void openChapterComments() {
    if (!mounted || _isMenuLocked) return;
    final request = widget.createChapterComments();
    if (request == null || !request.isCurrent()) return;
    ReaderSidebarHandle? handle;
    handle = _sidebarBinding.show(
      context,
      ChapterCommentsPage(
        request: request,
        work: widget.imageWork,
        onRetired: () => handle?.close(),
      ),
      width: 500,
      isRequestCurrent: request.isCurrent,
    );
  }

  late final _imagePicker = ReaderImagePicker(
    current: () => mounted ? widget.readImagePickContext() : null,
    selectPosition: _showSelectImageOverlay,
  );

  final _selectionOverlay = ReaderImageSelectionOverlay();

  Future<Offset?> _showSelectImageOverlay() {
    if (_isOpen) openOrClose();
    return _selectionOverlay.show(context);
  }
}

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:venera_next/features/local_comics/local.dart';
import 'package:venera_next/foundation/app.dart';
import 'package:venera_next/foundation/app_profile.dart';
import 'package:venera_next/foundation/appdata.dart';
import 'package:venera_next/foundation/comic_type.dart';
import 'package:venera_next/foundation/log.dart';
import 'package:venera_next/foundation/reader_menu_lock.dart';
import 'package:venera_next/foundation/reader_preferences.dart';
import 'reader_page.dart';
import 'scaffold.dart';
import 'shell_data.dart';
import 'subtitles/controls.dart';
import 'subtitles/overlay.dart';
import 'subtitles/store.dart';

typedef _SubtitleBook = ({LocalManager library, String path, String id});

/// Widget composition is the only shell layer that knows the reader State.
/// Page reports rebuild the shell while retaining the content subtree.
class ReaderShellHost extends StatefulWidget {
  const ReaderShellHost({super.key, required this.reader, required this.child});
  final ReaderState reader;
  final Widget child;

  @override
  State<ReaderShellHost> createState() => _ReaderShellHostState();
}

class _ReaderShellHostState extends State<ReaderShellHost> {
  ReaderState get reader => widget.reader;
  SubtitleDisplay? _subtitles;
  _SubtitleBook? _subtitleBook;
  int _subtitleRequest = 0;
  ({String key, bool legacy})? _owner;

  Future<void> _bindSubtitles(_SubtitleBook book) async {
    final request = _subtitleRequest;
    try {
      final owner = await book.library.subtitleOwnerAsync(book.id);
      if (!mounted ||
          request != _subtitleRequest ||
          owner == null ||
          book.library != LocalManager.current ||
          book.path != App.dataPath) {
        return;
      }
      final store = SubtitleStore('${book.path}/local.db');
      setState(() {
        _owner = owner;
        _subtitles = SubtitleDisplay(
          (chapter) => loadReadingSubtitles(store, book.id, chapter, owner.key),
        );
      });
    } catch (error, stack) {
      if (!mounted || request != _subtitleRequest) return;
      // Let the next menu change retry without interrupting reading.
      _subtitleBook = null;
      Log.error(
        'Reader',
        'Failed to load subtitle registration: $error',
        stack,
      );
    }
  }

  @override
  void dispose() {
    _subtitles?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: reader.shellChanges,
    child: widget.child,
    builder: (context, child) {
      final enabled =
          reader.type == ComicType.local &&
          reader.preferences.read(ReaderPreferences.externalSubtitles);
      final library = LocalManager.current;
      final book = enabled && library != null
          ? (library: library, path: App.dataPath, id: reader.cid)
          : null;
      if (book != _subtitleBook) {
        _subtitleRequest++;
        _subtitles?.dispose();
        _subtitles = null;
        _owner = null;
        _subtitleBook = book;
        if (book != null) unawaited(_bindSubtitles(book));
      }
      return SubtitleScope(
        notifier: _subtitles,
        child: ReaderScaffold(
          key: reader.scaffoldKey,
          onRemoteKey: reader.onTvKeyEvent,
          onCancelRemoteKeys: () =>
              reader.imageViewController?.cancelKeyboardInput(),
          readBrightnessSettings: reader.readBrightnessSettings,
          brightnessChanges: appdata.settings,
          readMenuLockPreferences: () =>
              ReaderMenuLockPreferences.fromStorage(appdata.implicitData),
          saveMenuLockPosition: ({required isLandscape, required position}) =>
              appdata.updateImplicit(
                (draft) => ReaderMenuLockPreferences.writePosition(
                  draft,
                  isLandscape: isLandscape,
                  position: position,
                ),
              ),
          markMenuLockHintShown: () =>
              appdata.updateImplicit(ReaderMenuLockPreferences.markHintShown),
          data: ReaderShellData(
            comicId: reader.cid,
            sourceKey: reader.type.sourceKey,
            title: reader.widget.name,
            chapterTitle: reader.widget.chapters?.titles.elementAtOrNull(
              reader.chapter - 1,
            ),
            hasChapters: reader.widget.chapters != null,
            vertical: reader.mode.isTopToBottom,
            gallery: reader.mode.isGallery,
            animating: reader.isPageAnimating,
            onCommentsPage: reader.isOnChapterCommentsPage,
            swipeToCollect:
                ReaderPreferences.quickCollectImage.normalize(
                  appdata.settings['quickCollectImage'],
                ) ==
                'Swipe',
            preferences: reader.preferences,
            automaticReading: reader.autoReading.status,
          ),
          progress: reader.createProgressRequest(),
          onExit: reader.requestExit,
          onDiagnostics: () => reader.openDiagnostics(),
          subtitleControls: _subtitles != null && reader.images != null
              ? ReaderSubtitleControls(
                  key: ObjectKey(_subtitles),
                  reader: reader,
                  display: _subtitles!,
                  store: SubtitleStore('${App.dataPath}/local.db'),
                  owner: _owner!,
                )
              : null,
          onFullscreen: App.isDesktop ? reader.fullscreen : null,
          onToggleAutomaticReading: reader.toggleAutomaticReading,
          acquireSidebarPause: reader.acquireAutomaticReadingPause,
          readImagePickContext: reader.readImagePickContext,
          chapterNavigation: reader.chapterNavigation.action,
          imageWork: reader.imageWork,
          orientation: reader.readerOrientation,
          onRotate: App.isAndroid && !AppProfile.current.isTv
              ? reader.cycleReaderOrientation
              : null,
          onSystemUiChanged: reader.updateSystemUi,
          createChapterMenu: reader.createChapterMenu,
          favoriteChanges: reader.imageFavorites,
          createFavoriteQuery: reader.createImageFavoriteQuery,
          createImageFavorite: reader.createImageFavoriteRequest,
          createImageExport: reader.createImageExportRequest,
          createSettings: reader.createSettingsRequest,
          createChapterComments: reader.createChapterCommentsRequest,
          child: child!,
        ),
      );
    },
  );
}

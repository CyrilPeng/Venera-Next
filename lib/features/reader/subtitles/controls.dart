import 'dart:async';
import 'dart:isolate';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart' show mapEquals;
import 'package:sqlite3/sqlite3.dart' show SqliteException;
import 'package:venera_next/components/tv_navigation.dart';
import 'package:venera_next/features/local_comics/local.dart';
import 'package:venera_next/foundation/app.dart';
import 'package:venera_next/foundation/comic_type.dart';
import 'package:venera_next/foundation/translations.dart';

import '../reader_page.dart';
import 'binding.dart';
import 'mount_dialog.dart';
import 'overlay.dart';
import 'panel_dialog.dart';
import 'reading.dart';
import 'store.dart';

Future<ChapterSubtitleIndex> loadReadingSubtitles(
  SubtitleStore store,
  String book,
  String chapter,
  String owner,
) async {
  final library = LocalManager.current;
  bool current() =>
      library != null &&
      identical(LocalManager.current, library) &&
      store.path == '${App.dataPath}/local.db';
  final revision = await store.readAsync(owner, chapter);
  if (revision == null || !current()) return ChapterSubtitleIndex(chapter, []);
  final comic = await library!.subtitleBook(book, owner);
  if (comic == null || !current()) return ChapterSubtitleIndex(chapter, []);
  final files = await library.imagesForComic(comic, chapter);
  final scan = await scanSubtitleChapter(
    files,
    previous: revision.fingerprints,
  );
  if (!current()) return ChapterSubtitleIndex(chapter, []);
  library.requireStorageAccess();
  final index = await _indexChapter(
    store,
    book,
    chapter,
    owner,
    revision,
    scan,
  );
  return current() ? index : ChapterSubtitleIndex(chapter, []);
}

Future<ChapterSubtitleIndex> _indexChapter(
  SubtitleStore store,
  String book,
  String chapter,
  String owner,
  SubtitleRevision revision,
  SubtitleScan scan,
) => Isolate.run(() {
  final document = revision.parse();
  if (!store.ownsBook(book, owner)) return ChapterSubtitleIndex(chapter, []);
  if (!mapEquals(revision.fingerprints, scan.fingerprints)) {
    store.cacheScan(owner, chapter, revision.token!, scan.fingerprints);
  }
  return ChapterSubtitleIndex(
    chapter,
    bindSubtitlePages(document, scan.files, revision.choices),
  );
});

class ReaderSubtitleControls extends StatelessWidget {
  const ReaderSubtitleControls({
    super.key,
    required this.reader,
    required this.display,
    required this.store,
    required this.owner,
  });
  final ReaderState reader;
  final SubtitleDisplay display;
  final SubtitleStore store;
  final ({String key, bool legacy}) owner;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: 'Chapter subtitles'.tl,
    icon: const Icon(Icons.subtitles_outlined),
    onPressed: () => _open(context),
  );

  Future<void> _open(BuildContext context) async {
    final library = LocalManager.current;
    if (library == null) return;
    final book = reader.cid, chapter = reader.eid, path = App.dataPath;
    final chapters = reader.widget.chapters, name = reader.widget.name;
    final messenger = ScaffoldMessenger.maybeOf(context);
    final images = List<String>.of(reader.images ?? const []);
    final (start, end) =
        reader.imageViewController?.currentImageRange ?? (0, 0);
    final pageFiles = [
      if (TvNavigation.enabledOf(context) && start >= 0 && end <= images.length)
        for (var index = start; index < end; index++)
          if (images[index].startsWith('file://')) images[index].substring(7),
    ];
    var navigation = display.startNavigation();
    bool current() =>
        display.acceptsNavigation(navigation) &&
        reader.mounted &&
        reader.type == ComicType.local &&
        reader.cid == book &&
        identical(LocalManager.current, library) &&
        !library.requiresStorageRecovery &&
        App.dataPath == path;
    final release = reader.acquireAutomaticReadingPause();
    try {
      final hit = await showDialog<SubtitleHit>(
        context: context,
        builder: (_) => _SubtitlePanel(
          display: display,
          currentChapter: chapter,
          pageFiles: pageFiles,
          searchChapters: () => (chapters?.length ?? 1) <= 1
              ? Future.value([chapter])
              : store.chaptersAsync(owner.key),
          title: (id) => chapters?[id] ?? name,
          mount: (panelContext) async {
            bool sameChapter() => current() && reader.eid == chapter;
            if (!sameChapter()) return false;
            final saved = await showDialog<bool>(
              context: panelContext,
              builder: (_) => SubtitleMountDialog(
                store: store,
                book: owner.key,
                legacyBook: owner.legacy ? book : null,
                libraryCoverPath: () async {
                  final comic = await library.subtitleBook(book, owner.key);
                  if (!sameChapter() || comic == null) {
                    throw StateError(
                      'The original book is no longer in the library.',
                    );
                  }
                  return comic.coverFile.path;
                },
                chapter: chapter,
                images: images,
                isCurrent: sameChapter,
              ),
            );
            if (saved != true || !current()) return false;
            display.refresh();
            navigation = display.startNavigation();
            return true;
          },
        ),
      );
      if (hit == null || !current()) return;
      Future<bool> stillRegistered() async {
        final registered = await store.ownsBookAsync(book, owner.key);
        return registered && current();
      }

      if (!await stillRegistered() || reader.eid != chapter) return;
      final number =
          (reader.widget.chapters?.ids.toList() ?? ['0']).indexOf(hit.chapter) +
          1;
      if (number == 0) return;
      final shell = reader.scaffoldKey.currentState;
      if (shell?.isOpen == true) shell!.openOrClose();
      if (reader.eid != hit.chapter && !reader.toChapter(number)) return;
      bool targetReady() =>
          reader.eid == hit.chapter &&
          !reader.controller.content.isLoading &&
          reader.imageViewController != null &&
          reader.images?.elementAtOrNull(hit.file.number - 1) ==
              'file://${hit.file.path}';
      var reached = reader.eid == hit.chapter;
      final deadline = Stopwatch()..start();
      while (current() && deadline.elapsed < const Duration(seconds: 10)) {
        if (reader.eid != hit.chapter && (reached || reader.eid != chapter)) {
          return;
        }
        reached |= reader.eid == hit.chapter;
        if (targetReady()) {
          if (!await stillRegistered() || !targetReady()) return;
          reader.toPage(
            reader.pageLayout.pageForImage(hit.file.number),
            animated: false,
          );
          display.highlight(hit);
          return;
        }
        await Future<void>.delayed(const Duration(milliseconds: 32));
      }
      if (current() && messenger?.mounted == true) {
        messenger!.showSnackBar(SnackBar(content: Text('Page not found'.tl)));
      }
    } on SqliteException catch (error) {
      if (current() && messenger?.mounted == true) {
        messenger!.showSnackBar(
          SnackBar(content: Text(subtitleErrorText(error))),
        );
      }
    } finally {
      release();
    }
  }
}

class _SubtitlePanel extends StatefulWidget {
  const _SubtitlePanel({
    required this.display,
    required this.searchChapters,
    required this.currentChapter,
    required this.pageFiles,
    required this.mount,
    required this.title,
  });
  final SubtitleDisplay display;
  final Future<List<String>> Function() searchChapters;
  final String currentChapter;
  final List<String> pageFiles;
  final String Function(String) title;
  final Future<bool> Function(BuildContext) mount;
  @override
  State<_SubtitlePanel> createState() => _SubtitlePanelState();
}

class _SubtitlePanelState extends State<_SubtitlePanel> {
  final _firstResult = FocusNode(debugLabel: 'First subtitle result');
  String _query = '';
  List<String> _chapters = const [];
  bool _chapterListFailed = false;
  bool _loading = true;
  int _request = 0;
  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _firstResult.dispose();
    super.dispose();
  }

  List<String> get _scope =>
      _query.trim().isEmpty ? [widget.currentChapter] : _chapters;

  Future<void> _load() async {
    final request = ++_request;
    // Opening the panel needs only the current chapter. The reader may still
    // be writing its scan cache, so avoid a synchronous query in the builder.
    _chapters = const [];
    _chapterListFailed = false;
    if (_query.trim().isNotEmpty) {
      try {
        final chapters = await widget.searchChapters();
        if (!mounted || request != _request) return;
        setState(() => _chapters = chapters);
      } catch (_) {
        if (!mounted || request != _request) return;
        setState(() {
          _chapterListFailed = true;
          _loading = false;
        });
        return;
      }
    }
    for (final chapter in _scope) {
      if (!mounted || request != _request) return;
      await widget.display.ensure(chapter, retryFailed: true);
    }
    if (mounted && request == _request) setState(() => _loading = false);
  }

  void _search(String text) {
    final changedScope = text.trim().isEmpty != _query.trim().isEmpty;
    setState(() {
      _query = text;
      if (changedScope) _loading = true;
    });
    if (changedScope) unawaited(_load());
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.display,
    builder: (context, _) {
      final display = widget.display;
      final languages = {
        for (final index in display.indexes.values) ...index.languages,
      };
      final current = display.indexes[widget.currentChapter];
      final dialogues = [
        if (current != null)
          for (final file in widget.pageFiles)
            for (final hit in current.dialoguesFor(file, display.language))
              if (hit.area.text.trim().isNotEmpty) hit.area.text,
      ];
      final hits = [
        for (final chapter in _chapters)
          ...?display.indexes[chapter]?.search(_query, display.language),
      ];
      final focusResults = TvNavigation.enabledOf(context) && hits.isNotEmpty;
      return SubtitlePanelDialog(
        controls: [
          if (dialogues.isNotEmpty)
            TextButton(
              autofocus: true,
              onPressed: () =>
                  showSubtitleDialogue(context, dialogues.join('\n\n')),
              child: Text('Page dialogue'.tl),
            ),
          Row(
            children: [
              Expanded(
                child: SwitchListTile(
                  title: Text('Show subtitles'.tl),
                  value: display.visible,
                  onChanged: (value) =>
                      display.configure(value, display.language),
                ),
              ),
              IconButton(
                tooltip: 'Show subtitle markers only'.tl,
                isSelected: display.markersOnly,
                onPressed: display.visible ? display.toggleMarkers : null,
                icon: const Icon(Icons.chat_bubble_outline),
                selectedIcon: const Icon(Icons.chat_bubble),
              ),
            ],
          ),
          if (languages.isNotEmpty)
            DropdownButton<String>(
              isExpanded: true,
              value: languages.contains(display.language)
                  ? display.language
                  : '',
              items: [
                DropdownMenuItem(value: '', child: Text('Automatic'.tl)),
                for (final language in languages)
                  DropdownMenuItem(value: language, child: Text(language)),
              ],
              onChanged: (value) =>
                  display.configure(true, value == '' ? null : value),
            ),
          CallbackShortcuts(
            key: const ValueKey('subtitle-search'),
            bindings: {
              if (focusResults)
                const SingleActivator(LogicalKeyboardKey.arrowDown):
                    _firstResult.requestFocus,
            },
            child: TextField(
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(
                labelText: 'Search'.tl,
                prefixIcon: const Icon(Icons.search),
              ),
              onChanged: _search,
              onSubmitted: focusResults
                  ? (_) => _firstResult.requestFocus()
                  : null,
            ),
          ),
          if (_loading) const LinearProgressIndicator(),
          if (!_loading && (_chapterListFailed || _scope.any(display.failed)))
            TextButton.icon(
              onPressed: () {
                setState(() => _loading = true);
                unawaited(_load());
              },
              icon: const Icon(Icons.refresh),
              label: Text('Retry loading subtitles'.tl),
            ),
        ],
        itemCount: hits.length,
        itemBuilder: (context, index) {
          final hit = hits[index];
          return ListTile(
            focusNode: index == 0 ? _firstResult : null,
            title: Text(hit.area.text),
            subtitle: Text(
              '${widget.title(hit.chapter)} · ${'Page'.tl} ${hit.file.number}',
            ),
            onTap: () => Navigator.pop(context, hit),
          );
        },
        actions: [
          TextButton(
            onPressed: () async {
              final saved = await widget.mount(context);
              if (saved && mounted) {
                setState(() => _loading = true);
                await _load();
              }
            },
            child: Text('Manage subtitles'.tl),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text('Close'.tl),
          ),
        ],
      );
    },
  );
}

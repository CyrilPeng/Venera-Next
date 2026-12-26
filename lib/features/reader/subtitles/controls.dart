import 'dart:async';
import 'dart:isolate';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart' show mapEquals;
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
  final revision = await Isolate.run(() => store.read(owner, chapter));
  if (revision == null) return ChapterSubtitleIndex(chapter, []);
  final files = await LocalManager().getImages(book, ComicType.local, chapter);
  final scan = await scanSubtitleChapter(
    files,
    previous: revision.fingerprints,
  );
  if (LocalManager().subtitleOwner(book)?.key != owner) {
    return ChapterSubtitleIndex(chapter, []);
  }
  return Isolate.run(() {
    if (!mapEquals(revision.fingerprints, scan.fingerprints)) {
      store.cacheScan(owner, chapter, revision.token!, scan.fingerprints);
    }
    return ChapterSubtitleIndex(
      chapter,
      bindSubtitlePages(revision.parse(), scan.files, revision.choices),
    );
  });
}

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
    final book = reader.cid, chapter = reader.eid, path = App.dataPath;
    final messenger = ScaffoldMessenger.maybeOf(context);
    final images = List<String>.of(reader.images ?? const []);
    final (start, end) =
        reader.imageViewController?.currentImageRange ?? (0, 0);
    final pageFiles = [
      if (TvNavigation.enabledOf(context) && start >= 0 && end <= images.length)
        for (var index = start; index < end; index++)
          if (images[index].startsWith('file://')) images[index].substring(7),
    ];
    bool current() =>
        reader.mounted &&
        reader.type == ComicType.local &&
        reader.cid == book &&
        LocalManager().subtitleOwner(book)?.key == owner.key &&
        App.dataPath == path;
    display.startNavigation();
    final release = reader.acquireAutomaticReadingPause();
    try {
      final hit = await showDialog<SubtitleHit>(
        context: context,
        builder: (_) => _SubtitlePanel(
          display: display,
          currentChapter: chapter,
          pageFiles: pageFiles,
          chapters: store.chapters(owner.key),
          title: (id) => reader.widget.chapters?[id] ?? reader.widget.name,
          mount: (panelContext) async {
            final saved = await showDialog<bool>(
              context: panelContext,
              builder: (_) => SubtitleMountDialog(
                store: store,
                book: owner.key,
                legacyBook: owner.legacy ? book : null,
                libraryCoverPath: LocalManager()
                    .find(book, ComicType.local)
                    ?.coverFile
                    .path,
                chapter: chapter,
                images: images,
                isCurrent: () => current() && reader.eid == chapter,
              ),
            );
            if (saved == true && current()) display.refresh();
            return store.chapters(owner.key);
          },
        ),
      );
      if (hit == null || !current()) return;
      final navigation = display.startNavigation();
      final number =
          (reader.widget.chapters?.ids.toList() ?? ['0']).indexOf(hit.chapter) +
          1;
      if (number == 0) return;
      final shell = reader.scaffoldKey.currentState;
      if (shell?.isOpen == true) shell!.openOrClose();
      if (reader.eid != hit.chapter && !reader.toChapter(number)) return;
      var reached = reader.eid == hit.chapter;
      final deadline = Stopwatch()..start();
      while (current() &&
          display.acceptsNavigation(navigation) &&
          deadline.elapsed < const Duration(seconds: 10)) {
        if (reader.eid != hit.chapter && (reached || reader.eid != chapter)) {
          return;
        }
        reached |= reader.eid == hit.chapter;
        if (reader.eid == hit.chapter &&
            !reader.controller.content.isLoading &&
            reader.imageViewController != null &&
            reader.images?.elementAtOrNull(hit.file.number - 1) ==
                'file://${hit.file.path}') {
          reader.toPage(
            reader.pageLayout.pageForImage(hit.file.number),
            animated: false,
          );
          display.highlight(hit);
          return;
        }
        await Future<void>.delayed(const Duration(milliseconds: 32));
      }
      if (current() &&
          display.acceptsNavigation(navigation) &&
          messenger?.mounted == true) {
        messenger!.showSnackBar(SnackBar(content: Text('Page not found'.tl)));
      }
    } finally {
      release();
    }
  }
}

class _SubtitlePanel extends StatefulWidget {
  const _SubtitlePanel({
    required this.display,
    required this.chapters,
    required this.currentChapter,
    required this.pageFiles,
    required this.mount,
    required this.title,
  });
  final SubtitleDisplay display;
  final List<String> chapters;
  final String currentChapter;
  final List<String> pageFiles;
  final String Function(String) title;
  final Future<List<String>> Function(BuildContext) mount;
  @override
  State<_SubtitlePanel> createState() => _SubtitlePanelState();
}

class _SubtitlePanelState extends State<_SubtitlePanel> {
  final _firstResult = FocusNode(debugLabel: 'First subtitle result');
  String _query = '';
  late List<String> _chapters = widget.chapters;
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
          if (!_loading && _scope.any(display.failed))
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
              final chapters = await widget.mount(context);
              if (mounted) {
                setState(() {
                  _chapters = chapters;
                  _loading = true;
                });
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

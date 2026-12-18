import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_staggered_grid_view/flutter_staggered_grid_view.dart';
import 'package:venera_next/components/comment_composer.dart';
import 'package:venera_next/components/loading.dart';
import 'package:venera_next/components/scroll.dart';
import 'package:venera_next/components/side_bar.dart';
import 'package:venera_next/features/comic_source/comic_source_api.dart'
    show Comment;
import 'package:venera_next/foundation/appdata.dart';
import 'package:venera_next/foundation/keyword_filter.dart';
import 'package:venera_next/foundation/context.dart';
import 'package:venera_next/foundation/image_work.dart';
import 'package:venera_next/foundation/log.dart';
import 'package:venera_next/foundation/translations.dart';
import 'package:venera_next/foundation/widget_utils.dart';
import 'comment_tile.dart';
import 'comments_controller.dart';
import 'sidebar_binding.dart';

class ChapterCommentsPage extends StatelessWidget {
  const ChapterCommentsPage({
    super.key,
    required this.request,
    required this.work,
    this.onRetired,
  });
  final ReaderChapterCommentsRequest request;
  final ImageWork work;
  final VoidCallback? onRetired;
  @override
  Widget build(BuildContext context) => _ChapterCommentsView(
    request: request,
    work: work,
    embedded: false,
    onRetired: onRetired,
  );
}

class EmbeddedChapterCommentsPage extends StatelessWidget {
  const EmbeddedChapterCommentsPage({
    super.key,
    required this.request,
    required this.work,
    required this.onExit,
  });
  final ReaderChapterCommentsRequest request;
  final ImageWork work;
  final Future<void> Function() onExit;
  @override
  Widget build(BuildContext context) => _ChapterCommentsView(
    request: request,
    work: work,
    embedded: true,
    onExit: onExit,
  );
}

class _ChapterCommentsView extends StatefulWidget {
  const _ChapterCommentsView({
    required this.request,
    required this.work,
    required this.embedded,
    this.onExit,
    this.onRetired,
  });
  final ReaderChapterCommentsRequest request;
  final ImageWork work;
  final bool embedded;
  final Future<void> Function()? onExit;
  final VoidCallback? onRetired;
  @override
  State<_ChapterCommentsView> createState() => _ChapterCommentsViewState();
}

class _ChapterCommentsViewState extends State<_ChapterCommentsView> {
  late ReaderChapterCommentsController _comments;
  final _scroll = ScrollController();
  VoidCallback? _removeValidity;
  late final _replies = ReaderSidebarBinding(
    canOpen: () => mounted && _comments.isCurrent,
    acquireInteraction: () => () {},
    onError: (error, stack) => Log.error('Chapter replies', error, stack),
  );

  void _observeValidity() {
    _removeValidity?.call();
    final owner = _comments;
    var retired = false;
    void changed() {
      if (retired ||
          !mounted ||
          !identical(_comments, owner) ||
          owner.isCurrent) {
        return;
      }
      retired = true;
      _replies.close();
      widget.onRetired?.call();
    }

    _removeValidity = owner.request.observeValidity?.call(changed);
    changed();
  }

  void _openReplies(ReaderChapterCommentsController owner, Comment comment) {
    if (!mounted || !identical(_comments, owner) || !owner.canAct(comment)) {
      return;
    }
    final request = owner.request.replies(comment);
    ReaderSidebarHandle? handle;
    handle = _replies.show(
      context,
      ChapterCommentsPage(
        request: request,
        work: owner.work,
        onRetired: () => handle?.close(),
      ),
      width: 500,
      showBarrier: false,
      isRequestCurrent: () => request.isCurrent() && owner.contains(comment),
    );
  }

  ReaderChapterCommentsController _create() => ReaderChapterCommentsController(
    request: widget.request,
    work: widget.work,
    includeComment: (comment) => !KeywordFilter.fromSettings(
      appdata.settings,
      comments: true,
    ).blocksComment(comment.content),
    onChanged: () {
      if (mounted) setState(() {});
    },
    onError: (error, stack) {
      Log.error('Chapter comments', error, stack);
      if (mounted) context.showMessage(message: error.toString());
    },
    onMessage: (message) {
      if (mounted) context.showMessage(message: message);
    },
  );
  @override
  void initState() {
    super.initState();
    _comments = _create();
    _observeValidity();
    unawaited(_comments.refresh(notify: false));
  }

  @override
  void didUpdateWidget(_ChapterCommentsView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(widget.work, oldWidget.work) ||
        widget.request.key != _comments.request.key ||
        !_comments.request.isCurrent()) {
      _replies.close();
      _removeValidity?.call();
      _removeValidity = null;
      unawaited(_comments.dispose());
      _comments = _create();
      _observeValidity();
      unawaited(_comments.refresh(notify: false));
      if (_scroll.hasClients) _scroll.jumpTo(0);
    }
  }

  @override
  void dispose() {
    _removeValidity?.call();
    _replies.dispose();
    unawaited(_comments.dispose());
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final content = Column(
      children: [
        _header(),
        Expanded(child: _body()),
        _composer(),
      ],
    );
    if (!widget.embedded) {
      final sidebar = ModalRoute.of(context) is SideBarRoute;
      return Scaffold(
        resizeToAvoidBottomInset: false,
        body: SafeArea(
          bottom: !sidebar,
          child: Padding(
            padding: EdgeInsets.only(
              bottom: sidebar ? 0 : MediaQuery.viewInsetsOf(context).bottom,
            ),
            child: content,
          ),
        ),
      );
    }
    return ColoredBox(
      color: context.colorScheme.surface,
      child: SafeArea(
        child: Padding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.viewInsetsOf(context).bottom,
          ),
          child: content,
        ),
      ),
    );
  }

  Widget _header() => Padding(
    padding: const EdgeInsets.all(8),
    child: Row(
      children: [
        IconButton(
          style: IconButton.styleFrom(
            minimumSize: const Size.square(48),
            visualDensity: VisualDensity.standard,
          ),
          icon: const Icon(Icons.arrow_back),
          tooltip: (widget.embedded ? 'Exit' : 'Back').tl,
          onPressed: () {
            if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
            if (widget.embedded) {
              unawaited(widget.onExit!());
            } else {
              Navigator.maybePop(context);
            }
          },
        ),
        const SizedBox(width: 4),
        const ExcludeSemantics(child: Icon(Icons.comment)),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (MediaQuery.viewInsetsOf(context).bottom == 0 &&
                  (MediaQuery.sizeOf(context).height >= 500 ||
                      MediaQuery.textScalerOf(context).scale(18) <= 27))
                Text(
                  'Chapter Comments'.tl,
                  style: ts.s18,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              Tooltip(
                message: widget.request.chapterTitle,
                child: Text(
                  widget.request.chapterTitle,
                  style: ts.s12,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
      ],
    ),
  );

  Widget _body() {
    if (_comments.loading) return Center(child: _progress());
    if (_comments.error case final error?) {
      return NetworkError(
        message: error.toString(),
        retry: () => unawaited(_comments.refresh()),
        withAppbar: false,
      );
    }
    final items = _comments.comments;
    final owner = _comments;
    final parent = widget.request.replyComment;
    if (items.isEmpty && parent == null && !_comments.hasMore) {
      return Center(child: Text('No comments yet'.tl, style: ts.s14));
    }
    final avatars =
        parent?.avatar != null || items.any((item) => item.avatar != null);
    Widget row(int index) {
      if (index == items.length) return _more();
      final comment = items[index];
      return SourceCommentTile(
        key: ObjectKey(comment),
        comment: comment,
        owner: _comments,
        onReplies: (comment) => _openReplies(owner, comment),
        showAvatar: avatars,
      );
    }

    if (widget.embedded) {
      return Scrollbar(
        controller: _scroll,
        thumbVisibility: true,
        thickness: 8,
        child: MasonryGridView.count(
          controller: _scroll,
          crossAxisCount:
              MediaQuery.orientationOf(context) == Orientation.landscape &&
                  MediaQuery.textScalerOf(context).scale(14) <= 21
              ? 2
              : 1,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          itemCount: items.length + 1,
          itemBuilder: (_, index) => row(index),
        ),
      );
    }
    return SmoothScrollProvider(
      controller: _scroll,
      builder: (context, controller, physics) => ListView.builder(
        controller: controller,
        physics: physics,
        primary: false,
        padding: EdgeInsets.zero,
        itemCount: items.length + 2,
        itemBuilder: (_, index) {
          if (index != 0) return row(index - 1);
          if (parent == null) return const SizedBox();
          return Column(
            children: [
              SourceCommentTile(
                key: ObjectKey(parent),
                comment: parent,
                owner: _comments,
                onReplies: (comment) => _openReplies(owner, comment),
                showAvatar: avatars,
                showActions: false,
              ),
              Padding(
                padding: const EdgeInsets.all(16),
                child: Text('Replies'.tl, style: ts.s18),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _more() {
    if (!_comments.hasMore) return const SizedBox();
    if (_comments.moreError case final error?) {
      return TextButton(
        onPressed: () => unawaited(_comments.loadMore(notify: true)),
        child: Text(error.toString()),
      );
    }
    unawaited(_comments.loadMore());
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Center(child: _progress()),
    );
  }

  Widget _progress() => CircularProgressIndicator(
    value: MediaQuery.disableAnimationsOf(context) ? 0.5 : null,
  );
  Widget _composer() {
    final owner = _comments;
    if (owner.request.send == null) return const SizedBox();
    return CommentComposer(
      identity: owner,
      canSend: () => owner.isCurrent,
      spoiler: owner.request.sendWithOptions == null
          ? null
          : owner.request.spoiler,
      send: (text, options) => owner.send(text, options: options),
    );
  }
}

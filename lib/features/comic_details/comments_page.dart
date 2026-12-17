import 'dart:async';

import 'package:flutter/material.dart';
import 'package:venera_next/components/appbar.dart';
import 'package:venera_next/components/comment_composer.dart';
import 'package:venera_next/components/loading.dart';
import 'package:venera_next/components/scroll.dart';
import 'package:venera_next/components/side_bar.dart';
import 'package:venera_next/components/window_frame.dart';
import 'package:venera_next/components/window_selection_task.dart';
import 'package:venera_next/features/comic_source/comic_source_api.dart';
import 'package:venera_next/features/reader/comment_tile.dart';
import 'package:venera_next/features/reader/comments_controller.dart';
import 'package:venera_next/features/reader/sidebar_binding.dart';
import 'package:venera_next/foundation/appdata.dart';
import 'package:venera_next/foundation/context.dart';
import 'package:venera_next/foundation/image_work.dart';
import 'package:venera_next/foundation/keyword_filter.dart';
import 'package:venera_next/foundation/log.dart';
import 'package:venera_next/foundation/navigation_admission.dart';
import 'package:venera_next/foundation/translations.dart';
import 'package:venera_next/foundation/widget_utils.dart';

bool shouldBlockComment(Comment comment) => KeywordFilter.fromSettings(
  appdata.settings,
  comments: true,
).blocksComment(comment.content);

class CommentsPage extends StatefulWidget {
  const CommentsPage({
    super.key,
    required this.data,
    required this.source,
    this.replyComment,
    this.onRetired,
  });

  final ComicDetails data;
  final ComicSource source;
  final Comment? replyComment;
  final VoidCallback? onRetired;

  @override
  State<CommentsPage> createState() => _CommentsPageState();
}

class _CommentsPageState extends State<CommentsPage> {
  final _work = ImageWork();
  final _scroll = ScrollController();
  late ReaderChapterCommentsController _comments;
  VoidCallback? _unbindTasks, _removeValidity;
  late final _replies = ReaderSidebarBinding(
    canOpen: () => mounted && _comments.isCurrent,
    acquireInteraction: () => () {},
    onError: (error, stack) => Log.error('Comment replies', error, stack),
  );

  ReaderChapterCommentsRequest _request() {
    final source = widget.source, data = widget.data;
    final comic = data.comicId, subId = data.subId;
    final parent = widget.replyComment;
    final account = source.accountRevision;
    final sources = ComicSourceManager.current;
    // Isolated callers may supply an unregistered source. Once a runtime is
    // present, comments must belong to its original registered instance.
    final isolated = sources == null && ComicSource.find(source.key) == null;
    final load = source.commentsLoader!, send = source.sendCommentFunc;
    final like = source.likeCommentFunc, vote = source.voteCommentFunc;
    final capabilities = source.commentCapabilities;
    bool current() =>
        mounted &&
        identical(widget.source, source) &&
        widget.data.comicId == comic &&
        widget.data.subId == subId &&
        identical(widget.replyComment, parent) &&
        source.accountRevision == account &&
        NavigationAdmission.allows(context) &&
        context
                .getInheritedWidgetOfExactType<SelectionTasksScope>()
                ?.registry
                .isClosing !=
            true &&
        context
                .getInheritedWidgetOfExactType<WindowFrameController>()
                ?.isClosing !=
            true &&
        identical(ComicSourceManager.current, sources) &&
        (isolated
            ? ComicSource.find(source.key) == null
            : identical(ComicSource.find(source.key), source));
    return ReaderChapterCommentsRequest(
      identity: (source, comic, subId, account),
      sourceKey: source.key,
      comicTitle: data.title,
      chapterTitle: '',
      replyComment: parent,
      isCurrent: current,
      observeValidity: (listener) {
        sources?.addListener(listener);
        return () => sources?.removeListener(listener);
      },
      load: (page, reply) => load(comic, subId, page, reply),
      send: send == null
          ? null
          : (text, reply) => send(comic, subId, text, reply),
      spoiler: capabilities?.spoiler,
      sendWithOptions: capabilities?.send == null
          ? null
          : (text, reply, options) =>
                capabilities!.send!(comic, subId, text, reply, options),
      act: capabilities?.act == null
          ? null
          : (id, action) => capabilities!.act!(comic, subId, id, action),
      like: like == null ? null : (id, liked) => like(comic, subId, id, liked),
      vote: vote == null
          ? null
          : (id, up, cancel) => vote(comic, subId, id, up, cancel),
    );
  }

  ReaderChapterCommentsController _create() => ReaderChapterCommentsController(
    request: _request(),
    work: _work,
    includeComment: (comment) => !shouldBlockComment(comment),
    onChanged: () {
      if (mounted) setState(() {});
    },
    onError: (error, stack) {
      Log.error('Comments', error, stack);
      if (mounted) context.showMessage(message: error.toString());
    },
    onMessage: (message) {
      if (mounted) context.showMessage(message: message);
    },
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
      setState(() {});
    }

    _removeValidity = owner.request.observeValidity?.call(changed);
    changed();
  }

  @override
  void initState() {
    super.initState();
    // Every accepted task stays with the original host after this page retires.
    // A late write failure keeps independent evidence in that host's exit task.
    _unbindTasks = _work.retainTasks((task) {
      final registry = context
          .getInheritedWidgetOfExactType<SelectionTasksScope>()
          ?.registry;
      final window = context
          .getInheritedWidgetOfExactType<WindowFrameController>();
      final release = registry?.retain(
        cancel: task.cancel,
        close: task.closeAndWait,
      );
      window?.addCloseStartListener(task.cancel);
      window?.addExitTask(task.closeAndWait);
      if (window?.isClosing == true) {
        task.cancel();
        window!.trackExitTask(task.closeAndWait());
      }
      return () {
        window?.removeCloseStartListener(task.cancel);
        window?.removeExitTask(task.closeAndWait);
        release?.call();
      };
    });
    _comments = _create();
    _observeValidity();
    unawaited(_comments.refresh(notify: false));
  }

  @override
  void didUpdateWidget(CommentsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.source != oldWidget.source ||
        widget.data.comicId != oldWidget.data.comicId ||
        widget.data.subId != oldWidget.data.subId ||
        !identical(widget.replyComment, oldWidget.replyComment) ||
        !_comments.isCurrent) {
      _replies.close();
      _removeValidity?.call();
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
    _unbindTasks?.call();
    unawaited(_comments.dispose());
    unawaited(
      _work.dispose().catchError((Object error, StackTrace stack) {
        Log.error('Comments completion', error, stack);
      }),
    );
    _scroll.dispose();
    super.dispose();
  }

  void _openReplies(ReaderChapterCommentsController owner, Comment comment) {
    if (!mounted || !identical(_comments, owner) || !owner.canAct(comment)) {
      return;
    }
    ReaderSidebarHandle? handle;
    handle = _replies.show(
      context,
      CommentsPage(
        data: widget.data,
        source: widget.source,
        replyComment: comment,
        onRetired: () => handle?.close(),
      ),
      showBarrier: false,
      isRequestCurrent: () => owner.contains(comment),
    );
  }

  @override
  Widget build(BuildContext context) {
    final owner = _comments;
    final sidebar = ModalRoute.of(context) is SideBarRoute;
    return Scaffold(
      resizeToAvoidBottomInset: false,
      appBar: Appbar(title: Text('Comments'.tl), style: AppbarStyle.shadow),
      body: SafeArea(
        top: false,
        bottom: !sidebar,
        child: Padding(
          padding: EdgeInsets.only(
            bottom: sidebar ? 0 : MediaQuery.viewInsetsOf(context).bottom,
          ),
          child: Column(
            children: [
              Expanded(child: _body()),
              if (owner.request.send != null && owner.isCurrent)
                CommentComposer(
                  identity: owner,
                  canSend: () => owner.isCurrent,
                  spoiler: owner.request.sendWithOptions == null
                      ? null
                      : owner.request.spoiler,
                  send: (text, options) => owner.send(text, options: options),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _body() {
    final owner = _comments;
    if (!owner.isCurrent) {
      return Center(
        child: Text('The source or account changed. Reopen comments.'.tl),
      );
    }
    if (owner.loading) return const Center(child: CircularProgressIndicator());
    if (owner.error case final error?) {
      return NetworkError(
        message: error.toString(),
        withAppbar: false,
        retry: () => unawaited(owner.refresh()),
      );
    }
    final items = owner.comments, parent = owner.request.replyComment;
    if (items.isEmpty && parent == null && !owner.hasMore) {
      return Center(child: Text('No comments yet'.tl));
    }
    final avatars =
        parent?.avatar != null ||
        items.any((comment) => comment.avatar != null);
    return SmoothScrollProvider(
      controller: _scroll,
      builder: (_, controller, physics) => ListView.builder(
        controller: controller,
        physics: physics,
        primary: false,
        padding: EdgeInsets.zero,
        itemCount: items.length + 2,
        itemBuilder: (_, index) {
          if (index == 0) {
            return parent == null
                ? const SizedBox()
                : Column(
                    children: [
                      SourceCommentTile(
                        key: ObjectKey(parent),
                        comment: parent,
                        owner: owner,
                        showAvatar: avatars,
                        showActions: false,
                        onReplies: (_) {},
                      ),
                      const Divider(),
                      Padding(
                        padding: const EdgeInsets.all(16),
                        child: Text('Replies'.tl, style: ts.s18),
                      ),
                    ],
                  );
          }
          if (index == items.length + 1) {
            if (!owner.hasMore) return const SizedBox();
            if (owner.moreError case final error?) {
              return TextButton(
                onPressed: () => unawaited(owner.loadMore(notify: true)),
                child: Text(error.toString()),
              );
            }
            unawaited(owner.loadMore());
            return const ListLoadingIndicator();
          }
          final comment = items[index - 1];
          return SourceCommentTile(
            key: ObjectKey(comment),
            comment: comment,
            owner: owner,
            showAvatar: avatars,
            onReplies: (comment) => _openReplies(owner, comment),
          );
        },
      ),
    );
  }
}

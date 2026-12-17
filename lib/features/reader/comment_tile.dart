import 'dart:async';

import 'package:flutter/material.dart';
import 'package:venera_next/components/comment_actions.dart';
import 'package:venera_next/components/image.dart';
import 'package:venera_next/components/rich_comment_content.dart';
import 'package:venera_next/features/comic_source/comic_source_api.dart'
    show Comment;
import 'package:venera_next/foundation/context.dart';
import 'package:venera_next/foundation/image_provider/cached_image.dart';
import 'package:venera_next/foundation/translations.dart';
import 'package:venera_next/foundation/widget_utils.dart';

import 'comments_controller.dart';

class SourceCommentTile extends StatefulWidget {
  const SourceCommentTile({
    super.key,
    required this.comment,
    required this.owner,
    required this.showAvatar,
    required this.onReplies,
    this.showActions = true,
  });
  final Comment comment;
  final ReaderChapterCommentsController owner;
  final void Function(Comment) onReplies;
  final bool showAvatar, showActions;
  @override
  State<SourceCommentTile> createState() => SourceCommentTileState();
}

class SourceCommentTileState extends State<SourceCommentTile> {
  bool _liking = false, _votingUp = false, _votingDown = false;
  late bool _liked;
  late int _likes;
  int? _vote;
  void _reset() {
    _liked = widget.comment.isLiked ?? false;
    _likes = widget.comment.score ?? 0;
    _vote = widget.comment.voteStatus;
    _liking = _votingUp = _votingDown = false;
  }

  @override
  void initState() {
    super.initState();
    _reset();
  }

  @override
  void didUpdateWidget(SourceCommentTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(widget.comment, oldWidget.comment) ||
        !identical(widget.owner, oldWidget.owner)) {
      _reset();
    }
  }

  Future<void> _like() async {
    if (!mounted ||
        !widget.owner.canAct(widget.comment) ||
        _liking ||
        widget.owner.request.like == null) {
      return;
    }
    final owner = widget.owner, comment = widget.comment;
    final liked = !_liked;
    bool current() =>
        mounted &&
        identical(widget.owner, owner) &&
        identical(widget.comment, comment) &&
        owner.canAct(comment);
    setState(() => _liking = true);
    try {
      final result = await owner.mutate(
        () => owner.request.like!(comment.id!, liked),
        canPresent: current,
      );
      if (result != null && current()) {
        _liked = liked;
        _likes += liked ? 1 : -1;
      }
    } finally {
      if (current()) setState(() => _liking = false);
    }
  }

  Future<void> _voteFor(bool up) async {
    if (!mounted ||
        !widget.owner.canAct(widget.comment) ||
        _votingUp ||
        _votingDown ||
        widget.owner.request.vote == null) {
      return;
    }
    final owner = widget.owner, comment = widget.comment;
    final cancel = _vote == (up ? 1 : -1);
    bool current() =>
        mounted &&
        identical(widget.owner, owner) &&
        identical(widget.comment, comment) &&
        owner.canAct(comment);
    setState(() {
      _votingUp = up;
      _votingDown = !up;
    });
    try {
      final result = await owner.mutate(
        () => owner.request.vote!(comment.id!, up, cancel),
        canPresent: current,
      );
      if (result != null && current()) {
        _vote = cancel ? 0 : (up ? 1 : -1);
        comment.voteStatus = _vote;
        comment.score = result.dataOrNull ?? comment.score;
      }
    } finally {
      if (current()) {
        setState(() {
          _votingUp = _votingDown = false;
        });
      }
    }
  }

  Widget _action({
    required String label,
    required IconData icon,
    required VoidCallback? onPressed,
    bool busy = false,
    bool selected = false,
  }) => IconButton(
    style: IconButton.styleFrom(
      minimumSize: const Size.square(48),
      visualDensity: VisualDensity.standard,
    ),
    tooltip: label,
    isSelected: selected,
    onPressed: busy || !widget.owner.canAct(widget.comment) ? null : onPressed,
    icon: busy
        ? SizedBox(
            width: 18,
            height: 18,
            child: CircularProgressIndicator(
              value: MediaQuery.disableAnimationsOf(context) ? 0.5 : null,
            ),
          )
        : Icon(icon),
  );

  @override
  Widget build(BuildContext context) {
    final comment = widget.comment, request = widget.owner.request;
    final owner = widget.owner, onReplies = widget.onReplies;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (widget.showAvatar)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: ClipOval(
                child: SizedBox(
                  width: 36,
                  height: 36,
                  child: comment.avatar == null
                      ? ColoredBox(
                          color: context.colorScheme.secondaryContainer,
                        )
                      : AnimatedImage(
                          image: CachedImageProvider(
                            comment.avatar!,
                            sourceKey: request.sourceKey,
                          ),
                        ),
                ),
              ),
            ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(comment.userName, style: ts.bold),
                if (comment.time != null) Text(comment.time!, style: ts.s12),
                const SizedBox(height: 4),
                CommentContent.source(
                  body: comment.body,
                  spoilerLabel: request.spoiler?.collapsedLabel,
                  expandedSpoilerLabel: request.spoiler?.expandedLabel,
                ),
                if (widget.showActions)
                  Align(
                    alignment: Alignment.centerRight,
                    child: Wrap(
                      spacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        if (comment.actions.isNotEmpty &&
                            comment.id?.isNotEmpty == true &&
                            request.act != null)
                          CommentActionsButton(
                            identity: (owner, comment),
                            actions: comment.actions,
                            canInvoke: () =>
                                mounted &&
                                identical(widget.owner, owner) &&
                                identical(widget.comment, comment) &&
                                owner.canAct(comment) &&
                                !_liking &&
                                !_votingUp &&
                                !_votingDown,
                            invoke: (action) => owner.act(comment, action),
                          ),
                        if (comment.id?.isNotEmpty == true &&
                            comment.score != null &&
                            request.vote != null)
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              _action(
                                label: 'Upvote'.tl,
                                icon: Icons.arrow_upward,
                                busy: _votingUp,
                                selected: _vote == 1,
                                onPressed: _votingDown
                                    ? null
                                    : () => unawaited(_voteFor(true)),
                              ),
                              Text(comment.score.toString()),
                              _action(
                                label: 'Downvote'.tl,
                                icon: Icons.arrow_downward,
                                busy: _votingDown,
                                selected: _vote == -1,
                                onPressed: _votingUp
                                    ? null
                                    : () => unawaited(_voteFor(false)),
                              ),
                            ],
                          ),
                        if (comment.id?.isNotEmpty == true &&
                            comment.score != null &&
                            request.like != null)
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              _action(
                                label: (_liked ? 'Unlike' : 'Like').tl,
                                icon: _liked
                                    ? Icons.favorite
                                    : Icons.favorite_border,
                                busy: _liking,
                                selected: _liked,
                                onPressed: () => unawaited(_like()),
                              ),
                              Text(_likes.toString()),
                            ],
                          ),
                        if (comment.replyCount != null &&
                            comment.id?.isNotEmpty == true)
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              _action(
                                label: 'Replies'.tl,
                                icon: Icons.insert_comment_outlined,
                                onPressed: () {
                                  if (!mounted ||
                                      !identical(widget.owner, owner) ||
                                      !identical(widget.comment, comment) ||
                                      !owner.canAct(comment)) {
                                    return;
                                  }
                                  onReplies(comment);
                                },
                              ),
                              Text(comment.replyCount.toString()),
                            ],
                          ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

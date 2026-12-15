import 'package:venera_next/foundation/comment_interaction.dart';
import 'package:venera_next/foundation/res.dart';
import 'models.dart';

export 'package:venera_next/foundation/comment_interaction.dart';

typedef SendCommentWithOptions =
    Future<Res<bool>> Function(
      String comicId,
      String? subId,
      String content,
      String? replyTo,
      CommentSubmissionOptions options,
    );
typedef PerformCommentAction =
    Future<Res<CommentActionResult>> Function(
      String comicId,
      String? subId,
      String commentId,
      String actionId,
    );

class SourceCommentCapabilities {
  const SourceCommentCapabilities({
    this.spoiler,
    this.send,
    this.sendChapter,
    this.act,
    this.actChapter,
  });
  final CommentSpoilerOption? spoiler;
  final SendCommentWithOptions? send, sendChapter;
  final PerformCommentAction? act, actChapter;
}

class CommentActionResult {
  const CommentActionResult({this.message, this.remove = false, this.comment});
  final String? message;
  final bool remove;
  final Comment? comment;

  factory CommentActionResult.fromSource(Object? value, String commentId) {
    if (value == null) return const CommentActionResult();
    if (value is! Map ||
        (value['remove'] != null && value['remove'] is! bool)) {
      throw const FormatException('Invalid comment action result');
    }
    final raw = value['comment'];
    if (raw != null && raw is! Map) {
      throw const FormatException('Invalid updated comment');
    }
    final comment = raw == null
        ? null
        : Comment.fromJson(Map<String, dynamic>.from(raw as Map));
    if (comment != null && comment.id != commentId) {
      throw const FormatException(
        'Updated comment must retain its original ID',
      );
    }
    if (comment != null && value['remove'] == true) {
      throw const FormatException(
        'An action cannot update and remove the same comment',
      );
    }
    return CommentActionResult(
      message: commentOptionalLabel(value['message'], limit: 512),
      remove: value['remove'] == true,
      comment: comment,
    );
  }
}

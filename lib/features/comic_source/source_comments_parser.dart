import 'package:venera_next/foundation/operation_failure.dart';
import 'dart:async';
import 'dart:convert';

import 'package:venera_next/foundation/log.dart';
import 'package:venera_next/foundation/res.dart';

import 'normalization.dart';
import 'models.dart';
import 'source.dart';
import 'types.dart';

import 'source_parser_context.dart';
import 'source_comment_capabilities.dart';

class SourceCommentsParser {
  const SourceCommentsParser(this.context);
  final SourceParserContext context;

  SourceCommentCapabilities? parseCapabilities() {
    final spoiler = context.consumeSynchronous<CommentSpoilerOption?>(
      () => context.runOwnedCode(
        '${context.sourceExpression}.comic?.commentOptions',
      ),
      (raw) {
        if (raw == null) return null;
        if (raw is! Map) throw const FormatException('Invalid comment options');
        final value = raw['spoiler'];
        return value == null || value == false
            ? null
            : CommentSpoilerOption.fromSource(value);
      },
    );
    final act = _parseAction('performCommentAction');
    final actChapter = _parseAction('performChapterCommentAction');
    if (spoiler == null && act == null && actChapter == null) return null;
    return SourceCommentCapabilities(
      spoiler: spoiler,
      send: spoiler == null ? null : _parseSendWithOptions('sendComment'),
      sendChapter: spoiler == null
          ? null
          : _parseSendWithOptions('sendChapterComment'),
      act: act,
      actChapter: actChapter,
    );
  }

  SendCommentWithOptions? _parseSendWithOptions(String method) {
    if (!context.checkExists('comic.$method')) return null;
    // Optional submissions are never replayed automatically. A rejected write
    // can already have reached the server; the user can refresh and retry.
    return (id, subId, content, replyTo, options) async {
      try {
        await context.runCodeToCompletion<void>('''
          ${context.sourceExpression}.comic.$method(
            ${jsonEncode(id)}, ${jsonEncode(subId)}, ${jsonEncode(content)},
            ${jsonEncode(replyTo)}, ${jsonEncode(options.toJson())})
        ''', consume: (_) {});
        return const Res(true);
      } catch (error, stack) {
        Log.error('Comment submission', error, stack);
        return context.failureResult(error, stack);
      }
    };
  }

  PerformCommentAction? _parseAction(String method) {
    if (!context.checkExists('comic.$method')) return null;
    return (id, subId, commentId, actionId) async {
      try {
        return Res(
          await context.runCodeToCompletion<CommentActionResult>('''
          ${context.sourceExpression}.comic.$method(
            ${jsonEncode(id)}, ${jsonEncode(subId)}, ${jsonEncode(commentId)}, ${jsonEncode(actionId)})
        ''', consume: (raw) => CommentActionResult.fromSource(raw, commentId)),
        );
      } catch (error, stack) {
        Log.error('Comment action', error, stack);
        return context.failureResult(error, stack);
      }
    };
  }

  Future<Res<bool>> _retryAfterLogin(
    Future<Res<bool>> Function() action,
  ) async {
    try {
      context.checkCurrent();
      final source = ComicSource.requireRuntime(context.key, context.identity);
      final result = await action();
      context.checkCurrent();
      if (result.error && result.errorMessage!.contains('Login expired')) {
        final loggedIn = await source.reLogin();
        context.checkCurrent();
        if (!loggedIn) {
          return const Res.error('Login expired and re-login failed');
        }
        return action();
      }
      return result;
    } catch (error, stack) {
      return context.failureResult(error, stack);
    }
  }

  CommentsLoader? parseCommentsLoader() {
    if (!context.checkExists("comic.loadComments")) return null;
    return (id, subId, page, replyTo) => _readComments(
      () =>
          """
          ${context.sourceExpression}.comic.loadComments(
            ${jsonEncode(id)}, ${jsonEncode(subId)}, ${jsonEncode(page)}, ${jsonEncode(replyTo)})
        """,
    );
  }

  Future<Res<List<Comment>>> _readComments(String Function() code) async {
    try {
      return await context.runReadCodeToCompletion<Res<List<Comment>>>(
        code(),
        consume: (raw) {
          final result = normalizeComicSourceCommentsResult(raw);
          if (result == null) throw OperationFailure.message('Invalid data');
          return Res(result.comments, subData: result.data['maxPage'] as int?);
        },
      );
    } catch (error, stack) {
      Log.error('Network', error, stack);
      return context.failureResult(error, stack);
    }
  }

  SendCommentFunc? parseSendCommentFunc() {
    if (!context.checkExists("comic.sendComment")) return null;
    return (id, subId, content, replyTo) async {
      Future<Res<bool>> func() async {
        try {
          await context.runCodeToCompletion<void>("""
            ${context.sourceExpression}.comic.sendComment(
              ${jsonEncode(id)}, ${jsonEncode(subId)}, ${jsonEncode(content)}, ${jsonEncode(replyTo)})
          """, consume: (_) {});
          return const Res(true);
        } catch (e, s) {
          Log.error("Network", "$e\n$s");
          return context.failureResult(e, s);
        }
      }

      return _retryAfterLogin(func);
    };
  }

  ChapterCommentsLoader? parseChapterCommentsLoader() {
    if (!context.checkExists("comic.loadChapterComments")) return null;
    return (comicId, epId, page, replyTo) => _readComments(
      () =>
          """
          ${context.sourceExpression}.comic.loadChapterComments(
            ${jsonEncode(comicId)}, ${jsonEncode(epId)}, ${jsonEncode(page)}, ${jsonEncode(replyTo)})
        """,
    );
  }

  SendChapterCommentFunc? parseSendChapterCommentFunc() {
    if (!context.checkExists("comic.sendChapterComment")) return null;
    return (comicId, epId, content, replyTo) async {
      Future<Res<bool>> func() async {
        try {
          await context.runCodeToCompletion<void>("""
            ${context.sourceExpression}.comic.sendChapterComment(
              ${jsonEncode(comicId)}, ${jsonEncode(epId)}, ${jsonEncode(content)}, ${jsonEncode(replyTo)})
          """, consume: (_) {});
          return const Res(true);
        } catch (e, s) {
          Log.error("Network", "$e\n$s");
          return context.failureResult(e, s);
        }
      }

      return _retryAfterLogin(func);
    };
  }

  VoteCommentFunc? parseVoteCommentFunc() {
    if (!context.checkExists("comic.voteComment")) {
      return null;
    }
    return (id, subId, commentId, isUp, isCancel) async {
      try {
        final count = await context.runCodeToCompletion<int>("""
          ${context.sourceExpression}.comic.voteComment(${jsonEncode(id)}, ${jsonEncode(subId)}, ${jsonEncode(commentId)}, ${jsonEncode(isUp)}, ${jsonEncode(isCancel)})
        """, consume: (raw) => raw is num ? raw.toInt() : 0);
        return Res(count);
      } catch (e, s) {
        Log.error("Network", "$e\n$s");
        return context.failureResult(e, s);
      }
    };
  }

  LikeCommentFunc? parseLikeCommentFunc() {
    if (!context.checkExists("comic.likeComment")) {
      return null;
    }
    return (id, subId, commentId, isLiking) async {
      try {
        final count = await context.runCodeToCompletion<int>("""
          ${context.sourceExpression}.comic.likeComment(${jsonEncode(id)}, ${jsonEncode(subId)}, ${jsonEncode(commentId)}, ${jsonEncode(isLiking)})
        """, consume: (raw) => raw is num ? raw.toInt() : 0);
        return Res(count);
      } catch (e, s) {
        Log.error("Network", "$e\n$s");
        return context.failureResult(e, s);
      }
    };
  }
}

import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:venera_next/foundation/comment_interaction.dart';
import 'package:venera_next/foundation/translations.dart';

/// A successful submission clears only the captured draft, including options.
/// Editing away and back is a new draft, even when its final text is identical.
class CommentComposer extends StatefulWidget {
  const CommentComposer({
    super.key,
    required this.identity,
    required this.canSend,
    required this.send,
    this.spoiler,
  });
  final Object identity;
  final bool Function() canSend;
  final Future<bool> Function(String, CommentSubmissionOptions) send;
  final CommentSpoilerOption? spoiler;
  @override
  State<CommentComposer> createState() => _CommentComposerState();
}

class _CommentComposerState extends State<CommentComposer> {
  final _text = TextEditingController();
  String _lastText = '';
  int _revision = 0;
  bool _spoiler = false, _sending = false;
  @override
  void initState() {
    super.initState();
    _text.addListener(() {
      if (_text.text != _lastText) {
        _lastText = _text.text;
        _revision++;
      }
    });
  }

  @override
  void didUpdateWidget(CommentComposer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.identity != oldWidget.identity) {
      _revision++;
      _text.clear();
      _spoiler = _sending = false;
    }
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    if (_sending ||
        _text.text.isEmpty ||
        !widget.canSend() ||
        ModalRoute.of(context)?.isCurrent == false) {
      return;
    }
    final identity = widget.identity, revision = _revision;
    final sender = widget.send;
    setState(() => _sending = true);
    try {
      final success = await sender(
        _text.text,
        CommentSubmissionOptions(spoiler: widget.spoiler != null && _spoiler),
      );
      if (mounted &&
          widget.identity == identity &&
          success &&
          revision == _revision) {
        _text.clear();
        _spoiler = false;
      }
    } finally {
      if (mounted && widget.identity == identity) {
        setState(() => _sending = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) => FocusTraversalGroup(
    child: ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: math.max(
          48,
          (MediaQuery.sizeOf(context).height -
                  MediaQuery.viewInsetsOf(context).bottom -
                  MediaQuery.paddingOf(context).vertical) *
              .45,
        ),
      ),
      child: SingleChildScrollView(
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (widget.spoiler case final option?)
                CheckboxListTile(
                  key: const ValueKey('comment-spoiler-option'),
                  dense: true,
                  controlAffinity: ListTileControlAffinity.leading,
                  title: Text(option.label ?? 'Post as spoiler'.tl),
                  value: _spoiler,
                  onChanged: widget.canSend()
                      ? (value) => setState(() {
                          _spoiler = value == true;
                          _revision++;
                        })
                      : null,
                ),
              Material(
                color: Theme.of(context).colorScheme.surfaceContainer,
                borderRadius: BorderRadius.circular(24),
                child: Padding(
                  padding: const EdgeInsets.only(left: 16, right: 4),
                  child: Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _text,
                          decoration: InputDecoration(
                            border: InputBorder.none,
                            isCollapsed: true,
                            hintText: 'Comment'.tl,
                          ),
                          minLines: 1,
                          maxLines:
                              MediaQuery.viewInsetsOf(context).bottom > 0 &&
                                  MediaQuery.orientationOf(context) ==
                                      Orientation.landscape
                              ? 1
                              : 5,
                        ),
                      ),
                      if (_sending)
                        Padding(
                          padding: const EdgeInsets.all(12),
                          child: SizedBox(
                            width: 24,
                            height: 24,
                            child: CircularProgressIndicator(
                              value: MediaQuery.disableAnimationsOf(context)
                                  ? 0.5
                                  : null,
                            ),
                          ),
                        ),
                      if (!_sending)
                        IconButton(
                          style: IconButton.styleFrom(
                            minimumSize: const Size.square(48),
                            visualDensity: VisualDensity.standard,
                          ),
                          tooltip: 'Send'.tl,
                          onPressed: widget.canSend()
                              ? () => unawaited(_send())
                              : null,
                          icon: Icon(
                            Icons.send,
                            color: Theme.of(context).colorScheme.secondary,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

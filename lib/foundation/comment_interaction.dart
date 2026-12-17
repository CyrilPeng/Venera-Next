/// Optional remote state chosen by the user. Sources map it to their protocol.
class CommentSubmissionOptions {
  const CommentSubmissionOptions({this.spoiler = false});
  final bool spoiler;
  Map<String, Object> toJson() => {'spoiler': spoiler};
}

class CommentSpoilerOption {
  const CommentSpoilerOption({
    this.label,
    this.collapsedLabel,
    this.expandedLabel,
  });
  final String? label, collapsedLabel, expandedLabel;

  factory CommentSpoilerOption.fromSource(Object value) {
    if (value == true) return const CommentSpoilerOption();
    if (value is! Map) throw const FormatException('Invalid spoiler option');
    return CommentSpoilerOption(
      label: commentOptionalLabel(value['label']),
      collapsedLabel: commentOptionalLabel(value['collapsedLabel']),
      expandedLabel: commentOptionalLabel(value['expandedLabel']),
    );
  }
}

/// A source supplies the action and any confirmation, per comment. The App
/// never infers permissions or a destructive operation from its label.
class CommentAction {
  const CommentAction({
    required this.id,
    required this.label,
    this.confirmation,
  });
  final String id, label;
  final String? confirmation;

  factory CommentAction.fromSource(Map value) {
    final id = value['id'];
    if (id is! String ||
        !RegExp(r'^[a-zA-Z][a-zA-Z0-9_-]{0,39}$').hasMatch(id)) {
      throw const FormatException('Invalid comment action ID');
    }
    return CommentAction(
      id: id,
      label:
          commentOptionalLabel(value['label']) ??
          (throw const FormatException('Missing comment action label')),
      confirmation: commentOptionalLabel(value['confirmation'], limit: 512),
    );
  }

  static List<CommentAction> listFromSource(Object? value) {
    if (value == null) return const [];
    if (value is! List || value.length > 8) {
      throw const FormatException('Invalid comment actions');
    }
    final seen = <String>{};
    return List.unmodifiable(
      value.map((entry) {
        if (entry is! Map) {
          throw const FormatException('Invalid comment action');
        }
        final action = CommentAction.fromSource(entry);
        if (!seen.add(action.id)) {
          throw const FormatException('Duplicate comment action');
        }
        return action;
      }),
    );
  }
}

String? commentOptionalLabel(Object? value, {int limit = 120}) {
  if (value == null) return null;
  if (value is! String || value.trim().isEmpty || value.length > limit) {
    throw const FormatException('Invalid comment label');
  }
  return value;
}

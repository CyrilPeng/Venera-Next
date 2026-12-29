import 'package:venera_next/foundation/comic_type.dart';
import 'package:venera_next/foundation/comment_body.dart';
import 'package:venera_next/foundation/comment_interaction.dart';
import 'package:venera_next/foundation/extensions.dart';
import 'package:venera_next/foundation/history_contract.dart';

class Comment {
  final String userName;
  final String? avatar;
  final CommentBody body;
  final List<CommentAction> actions;

  /// Legacy markup or the structured content's text projection for filtering.
  String get content => body.text;
  final String? time;
  final int? replyCount;
  final String? id;
  int? score;
  final bool? isLiked;
  int? voteStatus; // 1: upvote, -1: downvote, 0: none

  static String? parseTime(dynamic value) {
    if (value == null) return null;
    if (value is int) {
      if (value < 10000000000) {
        return DateTime.fromMillisecondsSinceEpoch(
          value * 1000,
        ).toString().substring(0, 19);
      } else {
        return DateTime.fromMillisecondsSinceEpoch(
          value,
        ).toString().substring(0, 19);
      }
    }
    return value.toString();
  }

  Comment.fromJson(Map<String, dynamic> json)
    : userName = json["userName"],
      avatar = json["avatar"],
      body = CommentBody.fromSource(json["content"]),
      actions = CommentAction.listFromSource(json['actions']),
      time = parseTime(json["time"]),
      replyCount = json["replyCount"],
      id = json["id"]?.toString(),
      score = json["score"],
      isLiked = json["isLiked"],
      voteStatus = json["voteStatus"];
}

class Comic {
  final String title;

  final String cover;

  final String id;

  final String? subtitle;

  final List<String>? tags;

  final String description;

  final String sourceKey;

  final int? maxPage;

  final String? language;

  final String? favoriteId;

  /// 0-5
  final double? stars;

  const Comic(
    this.title,
    this.cover,
    this.id,
    this.subtitle,
    this.tags,
    this.description,
    this.sourceKey,
    this.maxPage,
    this.language,
  ) : favoriteId = null,
      stars = null;

  Map<String, dynamic> toJson() {
    return {
      "title": title,
      "cover": cover,
      "id": id,
      "subTitle": subtitle,
      "tags": tags,
      "description": description,
      "sourceKey": sourceKey,
      "maxPage": maxPage,
      "language": language,
      "favoriteId": favoriteId,
    };
  }

  Comic.fromJson(Map<String, dynamic> json, this.sourceKey)
    : title = json["title"],
      subtitle = json["subtitle"] ?? json["subTitle"] ?? "",
      cover = json["cover"],
      id = json["id"],
      tags = List<String>.from(json["tags"] ?? []),
      description = json["description"] ?? "",
      maxPage = json["maxPage"],
      language = json["language"],
      favoriteId = json["favoriteId"],
      stars = (json["stars"] as num?)?.toDouble();

  @override
  bool operator ==(Object other) {
    if (other is! Comic) return false;
    return other.id == id && other.sourceKey == sourceKey;
  }

  @override
  int get hashCode => id.hashCode ^ sourceKey.hashCode;

  @override
  toString() => "$sourceKey@$id";
}

class ComicID {
  final ComicType type;

  final String id;

  const ComicID(this.type, this.id);

  @override
  bool operator ==(Object other) {
    if (other is! ComicID) return false;
    return other.type == type && other.id == id;
  }

  @override
  int get hashCode => type.hashCode ^ id.hashCode;

  @override
  String toString() => "$type@$id";
}

class ComicDetails with HistoryMixin {
  @override
  final String title;

  @override
  final String? subTitle;

  @override
  final String cover;

  final String? description;

  final Map<String, List<String>> tags;

  /// id-name
  final ComicChapters? chapters;

  final List<String>? thumbnails;

  final List<Comic>? recommend;

  final String sourceKey;

  final String comicId;

  final bool? isFavorite;

  final String? subId;

  final bool? isLiked;

  final int? likesCount;

  final int? commentCount;

  final String? uploader;

  final String? uploadTime;

  final String? updateTime;

  final String? url;

  final double? stars;

  @override
  final int? maxPage;

  final List<Comment>? comments;

  static Map<String, List<String>> _generateMap(Map<dynamic, dynamic> map) {
    var res = <String, List<String>>{};
    map.forEach((key, value) {
      if (value is List) {
        res[key] = List<String>.from(value);
      }
    });
    return res;
  }

  ComicDetails.fromJson(Map<String, dynamic> json)
    : title = json["title"],
      subTitle = json["subtitle"] ?? json["subTitle"],
      cover = json["cover"],
      description = json["description"],
      tags = _generateMap(json["tags"]),
      chapters = ComicChapters.fromJsonOrNull(json["chapters"]),
      sourceKey = json["sourceKey"],
      comicId = json["comicId"],
      thumbnails = ListOrNull.from(json["thumbnails"]),
      recommend = (json["recommend"] as List?)
          ?.map((e) => Comic.fromJson(e, json["sourceKey"]))
          .toList(),
      isFavorite = json["isFavorite"],
      subId = json["subId"],
      likesCount = json["likesCount"],
      isLiked = json["isLiked"],
      commentCount = json["commentCount"],
      uploader = json["uploader"],
      uploadTime = json["uploadTime"],
      updateTime = json["updateTime"],
      url = json["url"],
      stars = (json["stars"] as num?)?.toDouble(),
      maxPage = json["maxPage"],
      comments = (json["comments"] as List?)
          ?.map((e) => Comment.fromJson(e))
          .toList();

  Map<String, dynamic> toJson() {
    return {
      "title": title,
      "subTitle": subTitle,
      "cover": cover,
      "description": description,
      "tags": tags,
      "chapters": chapters,
      "thumbnails": thumbnails,
      "recommend": null,
      "sourceKey": sourceKey,
      "comicId": comicId,
      "isFavorite": isFavorite,
      "subId": subId,
      "isLiked": isLiked,
      "likesCount": likesCount,
      "commentsCount": commentCount,
      "uploader": uploader,
      "uploadTime": uploadTime,
      "updateTime": updateTime,
      "url": url,
    };
  }

  @override
  HistoryType get historyType => HistoryType(sourceKey.hashCode);

  @override
  String get id => comicId;

  ComicType get comicType => ComicType(sourceKey.hashCode);

  /// Convert tags map to plain list
  List<String> get plainTags {
    var res = <String>[];
    tags.forEach((key, value) {
      res.addAll(value.map((e) => "$key:$e"));
    });
    return res;
  }

  /// Find the first author tag
  String? findAuthor() {
    for (var entry in tags.entries) {
      if (isAuthorNamespace(entry.key) && entry.value.isNotEmpty) {
        return entry.value.first;
      }
    }
    return null;
  }

  String? _validateUpdateTime(String time) {
    time = time.split(" ").first;
    var segments = time.split("-");
    if (segments.length != 3) return null;
    var year = int.tryParse(segments[0]);
    var month = int.tryParse(segments[1]);
    var day = int.tryParse(segments[2]);
    if (year == null || month == null || day == null) return null;
    if (year < 2000 || year > 3000) return null;
    if (month < 1 || month > 12) return null;
    if (day < 1 || day > 31) return null;
    return "$year-$month-$day";
  }

  String? findUpdateTime() {
    if (updateTime != null) {
      return _validateUpdateTime(updateTime!);
    }
    const acceptedNamespaces = ["更新", "最後更新", "最后更新", "update", "last update"];
    for (var entry in tags.entries) {
      if (acceptedNamespaces.contains(entry.key.toLowerCase()) &&
          entry.value.isNotEmpty) {
        var value = entry.value.first;
        return _validateUpdateTime(value);
      }
    }
    return null;
  }
}

bool isAuthorNamespace(String namespace) {
  const authorNamespaces = {
    'author',
    'authors',
    'artist',
    'artists',
    '作者',
    '画师',
  };
  return authorNamespaces.contains(namespace.trim().toLowerCase());
}

class ArchiveInfo {
  final String title;
  final String description;
  final String id;

  ArchiveInfo.fromJson(Map<String, dynamic> json)
    : title = json["title"],
      description = json["description"],
      id = json["id"];
}

/// One chapter expressed in source, flattened-reader and persisted coordinates.
class ComicChapterPosition {
  const ComicChapterPosition({
    required this.id,
    required this.index,
    required this.chapter,
    required this.group,
    required this.groupLength,
  });

  final String id;

  /// One-based chapter number across all groups.
  final int index;

  /// One-based chapter number within [group], or [index] when ungrouped.
  final int chapter;

  /// One-based group number; null for an ungrouped source.
  final int? group;
  final int groupLength;

  bool get isFirstInGroup => chapter == 1;
  bool get isLastInGroup => chapter == groupLength;
  String get historyKey => group == null ? '$chapter' : '$group-$chapter';
}

class ComicChapters {
  final Map<String, String>? _chapters;

  final Map<String, Map<String, String>>? _groupedChapters;

  final bool _usesOrderedArray;

  /// Create a ComicChapters object with a flat map
  const ComicChapters(Map<String, String> this._chapters)
    : _groupedChapters = null,
      _usesOrderedArray = false;

  /// Create a ComicChapters object with a grouped map
  const ComicChapters.grouped(
    Map<String, Map<String, String>> this._groupedChapters,
  ) : _chapters = null,
      _usesOrderedArray = false;

  ComicChapters._ordered(Map<String, String> chapters)
    : _chapters = Map.unmodifiable(chapters),
      _groupedChapters = null,
      _usesOrderedArray = true;

  ComicChapters._orderedGroups(Map<String, Map<String, String>> groups)
    : _chapters = null,
      _groupedChapters = Map.unmodifiable(groups),
      _usesOrderedArray = true;

  factory ComicChapters.fromJson(dynamic json) {
    if (json is List) return _fromOrderedArray(json);
    if (json is! Map) throw ArgumentError("Invalid json type");
    var chapters = <String, String>{};
    var groupedChapters = <String, Map<String, String>>{};
    for (var entry in json.entries) {
      var key = entry.key;
      var value = entry.value;
      if (key is! String) throw ArgumentError("Invalid key type");
      if (value is Map) {
        groupedChapters[key] = Map.from(value);
      } else {
        chapters[key] = value.toString();
      }
    }
    if (chapters.isNotEmpty) {
      return ComicChapters(chapters);
    } else if (groupedChapters.isNotEmpty) {
      return ComicChapters.grouped(groupedChapters);
    } else {
      // return a empty list.
      return ComicChapters(chapters);
    }
  }

  static ComicChapters _fromOrderedArray(List value) {
    var count = 0;
    Map<String, String> readChapters(List chapters) {
      final result = <String, String>{};
      for (final chapter in chapters) {
        if (++count > 100000) {
          throw const FormatException(
            'Ordered chapter count exceeds the limit',
          );
        }
        if (chapter is! Map || chapter.containsKey('chapters')) {
          throw const FormatException(
            'Ordered chapters must contain id and title',
          );
        }
        final id = chapter['id'];
        final title = chapter['title'];
        if (id is! String ||
            id.isEmpty ||
            id.length > 8192 ||
            title is! String ||
            title.length > 65536) {
          throw const FormatException('Invalid ordered chapter id or title');
        }
        if (result.containsKey(id)) {
          throw const FormatException(
            'Ordered chapter IDs must be unique within a group',
          );
        }
        result[id] = title;
      }
      return Map.unmodifiable(result);
    }

    final grouped =
        value.isNotEmpty &&
        value.first is Map &&
        (value.first as Map).containsKey('chapters');
    if (!grouped) return ComicChapters._ordered(readChapters(value));
    if (value.length > 10000) {
      throw const FormatException(
        'Ordered chapter group count exceeds the limit',
      );
    }
    final groups = <String, Map<String, String>>{};
    for (final group in value) {
      if (group is! Map) {
        throw const FormatException(
          'Ordered chapter groups must contain title and chapters',
        );
      }
      final title = group['title'];
      final children = group['chapters'];
      if (title is! String ||
          title.isEmpty ||
          title.length > 65536 ||
          children is! List) {
        throw const FormatException('Invalid ordered chapter group');
      }
      if (groups.containsKey(title)) {
        throw const FormatException(
          'Ordered chapter group titles must be unique',
        );
      }
      groups[title] = readChapters(children);
    }
    return ComicChapters._orderedGroups(groups);
  }

  static ComicChapters? fromJsonOrNull(Object? json) {
    if (json == null) return null;
    return ComicChapters.fromJson(json);
  }

  Object toJson() {
    if (_usesOrderedArray) {
      List<Map<String, String>> ordered(Map<String, String> chapters) => [
        for (final entry in chapters.entries)
          {'id': entry.key, 'title': entry.value},
      ];
      return isGrouped
          ? [
              for (final entry in _groupedChapters!.entries)
                {'title': entry.key, 'chapters': ordered(entry.value)},
            ]
          : ordered(_chapters!);
    }
    if (_chapters != null) {
      return _chapters;
    } else {
      return _groupedChapters!;
    }
  }

  /// Whether the chapters are grouped
  bool get isGrouped => _groupedChapters != null;

  /// All group names
  Iterable<String> get groups => _groupedChapters?.keys ?? [];

  /// All chapters.
  /// If the chapters are grouped, all groups will be merged.
  Map<String, String> get allChapters {
    if (_chapters != null) return _chapters;
    var res = <String, String>{};
    for (var entry in _groupedChapters!.values) {
      res.addAll(entry);
    }
    return res;
  }

  /// Get a group of chapters by name
  Map<String, String> getGroup(String group) {
    return _groupedChapters![group] ?? {};
  }

  /// Get a group of chapters by index(0-based)
  Map<String, String> getGroupByIndex(int index) {
    return _groupedChapters!.values.elementAt(index);
  }

  /// Resolve a one-based flattened reader chapter without relying on ID order
  /// in a merged map (different groups may contain the same source ID).
  ComicChapterPosition positionAt(int index) {
    if (index < 1) throw RangeError.range(index, 1, null, 'index');
    if (!isGrouped) {
      return ComicChapterPosition(
        id: _chapters!.keys.elementAt(index - 1),
        index: index,
        chapter: index,
        group: null,
        groupLength: _chapters.length,
      );
    }
    var remaining = index;
    var group = 1;
    for (final chapters in _groupedChapters!.values) {
      if (remaining <= chapters.length) {
        return ComicChapterPosition(
          id: chapters.keys.elementAt(remaining - 1),
          index: index,
          chapter: remaining,
          group: group,
          groupLength: chapters.length,
        );
      }
      remaining -= chapters.length;
      group++;
    }
    throw RangeError('Chapter index out of range: $index');
  }

  /// Convert persisted group-relative coordinates to the reader's chapter.
  /// A missing group already denotes a flattened chapter number.
  int chapterIndex(int chapter, {int? group}) {
    if (group == null) return chapter;
    var index = chapter;
    for (var i = 0; i < group - 1; i++) {
      index += getGroupByIndex(i).length;
    }
    return index;
  }

  /// Get total number of chapters
  int get length {
    return isGrouped
        ? _groupedChapters!.values.fold(
            0,
            (total, group) => total + group.length,
          )
        : _chapters!.length;
  }

  /// Get the number of groups
  int get groupCount => _groupedChapters?.length ?? 0;

  /// Iterate all chapter ids
  Iterable<String> get ids sync* {
    if (isGrouped) {
      for (var entry in _groupedChapters!.values) {
        yield* entry.keys;
      }
    } else {
      yield* _chapters!.keys;
    }
  }

  /// Iterate all chapter titles
  Iterable<String> get titles sync* {
    if (isGrouped) {
      for (var entry in _groupedChapters!.values) {
        yield* entry.values;
      }
    } else {
      yield* _chapters!.values;
    }
  }

  String? operator [](String key) {
    if (isGrouped) {
      for (var entry in _groupedChapters!.values) {
        if (entry.containsKey(key)) return entry[key];
      }
      return null;
    } else {
      return _chapters![key];
    }
  }
}

class PageJumpTarget {
  final String sourceKey;

  final String page;

  final Map<String, dynamic>? attributes;

  const PageJumpTarget(this.sourceKey, this.page, this.attributes);

  static PageJumpTarget parse(String sourceKey, dynamic value) {
    if (value is Map) {
      if (value['page'] != null) {
        return PageJumpTarget(
          sourceKey,
          value["page"] ?? "search",
          value["attributes"],
        );
      } else if (value["action"] != null) {
        // old version `onClickTag`
        var page = value["action"];
        if (page == "search") {
          return PageJumpTarget(sourceKey, "search", {
            "text": value["keyword"],
          });
        } else if (page == "category") {
          return PageJumpTarget(sourceKey, "category", {
            "category": value["keyword"],
            "param": value["param"],
          });
        } else {
          return PageJumpTarget(sourceKey, page, null);
        }
      }
    } else if (value is String) {
      // old version string encoding. search: `search:keyword`, category: `category:keyword` or `category:keyword@param`
      var segments = value.split(":");
      var page = segments[0];
      if (page == "search") {
        return PageJumpTarget(sourceKey, "search", {"text": segments[1]});
      } else if (page == "category") {
        var c = segments[1];
        if (c.contains('@')) {
          var parts = c.split('@');
          return PageJumpTarget(sourceKey, "category", {
            "category": parts[0],
            "param": parts[1],
          });
        } else {
          return PageJumpTarget(sourceKey, "category", {"category": c});
        }
      } else {
        return PageJumpTarget(sourceKey, page, null);
      }
    }
    return PageJumpTarget(sourceKey, "Invalid Data", null);
  }
}

import 'package:venera_unified/foundation/comic_type.dart';
import 'package:venera_unified/foundation/comment_body.dart';
import 'package:venera_unified/foundation/comment_interaction.dart';
import 'package:venera_unified/foundation/history_contract.dart';

import 'package:venera_unified/foundation/comic_descriptor.dart';
import 'package:venera_unified/foundation/json_coercion.dart';

export 'package:venera_unified/foundation/comic_descriptor.dart';

bool _isScalar(dynamic value) =>
    value is String || value is num || value is bool;

List<dynamic>? _asList(dynamic value) {
  if (value == null) return null;
  if (value is List) return value;
  // 数据库/脚本里偶尔把列表写成标量或对象，这种降级成空；回调函数之类则属于无效结果。
  if (_isScalar(value) || value is Map) return null;
  throw ArgumentError.value(value, 'value', '书源返回了无法转换的值');
}

Map<String, dynamic> _asMap(dynamic value) {
  if (value == null) return const {};
  if (value is Map) {
    return value.map((key, item) => MapEntry(coerceString(key), item));
  }
  if (_isScalar(value) || value is List) return const {};
  throw ArgumentError.value(value, 'value', '书源返回了无法转换的值');
}

List<String>? _asStringListOrNull(dynamic value) =>
    value == null ? null : coerceStringList(value);

/// Structured comment blocks are kept as-is; legacy values are coerced to text.
CommentBody _commentBody(dynamic value) {
  if (value is List) return CommentBody.fromSource(value);
  return CommentBody.text(coerceString(value));
}

class Comment {
  final String userName;
  final String? avatar;
  final CommentBody body;
  final List<CommentAction> actions;
  final String? time;
  final int? replyCount;
  final String? id;
  int? score;
  final bool? isLiked;
  int? voteStatus; // 1: upvote, -1: downvote, 0: none

  /// Plain text projection of the comment body (structured blocks included).
  String get content => body.text;

  static String? parseTime(dynamic value) => coerceTime(value);

  Comment.fromJson(Map<String, dynamic> json)
    : userName = coerceString(json["userName"]),
      avatar = coerceNullableString(json["avatar"]),
      body = _commentBody(json["content"]),
      actions = CommentAction.listFromSource(json['actions']),
      time = parseTime(json["time"]),
      replyCount = coerceInt(json["replyCount"]),
      id = coerceNullableString(json["id"]),
      score = coerceInt(json["score"]),
      isLiked = coerceBool(json["isLiked"]),
      voteStatus = coerceInt(json["voteStatus"]);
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

  static Map<String, List<String>> _generateMap(dynamic value) {
    if (value is! Map) return const {};
    var res = <String, List<String>>{};
    value.forEach((key, item) {
      res[coerceString(key)] = coerceStringList(item);
    });
    return res;
  }

  ComicDetails.fromJson(Map<String, dynamic> json)
    : title = coerceString(json["title"]),
      subTitle = coerceNullableString(json["subtitle"]),
      cover = coerceString(json["cover"]),
      description = coerceString(json["description"]),
      tags = _generateMap(json["tags"]),
      chapters = ComicChapters.fromJsonOrNull(json["chapters"]),
      sourceKey = coerceString(json["sourceKey"]),
      comicId = coerceString(json["comicId"]),
      thumbnails = _asStringListOrNull(json["thumbnails"]),
      recommend = _asList(json["recommend"])
          ?.map(
            (e) => Comic.fromJson(_asMap(e), coerceString(json["sourceKey"])),
          )
          .toList(),
      isFavorite = coerceBool(json["isFavorite"]),
      subId = coerceNullableString(json["subId"]),
      likesCount = coerceInt(json["likesCount"]),
      isLiked = coerceBool(json["isLiked"]),
      commentCount = coerceInt(json["commentCount"]),
      uploader = coerceNullableString(json["uploader"]),
      uploadTime = coerceTime(json["uploadTime"]),
      updateTime = coerceTime(json["updateTime"]),
      url = coerceNullableString(json["url"]),
      stars = coerceDouble(json["stars"]),
      maxPage = coerceInt(json["maxPage"]),
      comments = _asList(
        json["comments"],
      )?.map((e) => Comment.fromJson(_asMap(e))).toList();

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

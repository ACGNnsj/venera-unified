import 'dart:async';
import 'dart:collection';
import 'package:flutter/widgets.dart';

import 'json_coercion.dart';
import 'res.dart';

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
    : title = coerceString(json["title"]),
      subtitle = coerceString(json["subtitle"] ?? json["subTitle"]),
      cover = coerceString(json["cover"]),
      id = coerceString(json["id"]),
      tags = coerceStringList(json["tags"]),
      description = coerceString(json["description"]),
      maxPage = coerceInt(json["maxPage"]),
      language = coerceNullableString(json["language"]),
      favoriteId = coerceNullableString(json["favoriteId"]),
      stars = coerceDouble(json["stars"]);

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

/// build comic list, [Res.subData] should be maxPage or null if there is no limit.
typedef ComicListBuilder = Future<Res<List<Comic>>> Function(int page);

/// build comic list with next param, [Res.subData] should be next page param or null if there is no next page.
typedef ComicListBuilderWithNext =
    Future<Res<List<Comic>>> Function(String? next);

class ExplorePageData {
  final String title;

  final ExplorePageType type;

  final ComicListBuilder? loadPage;

  final ComicListBuilderWithNext? loadNext;

  final Future<Res<List<ExplorePagePart>>> Function()? loadMultiPart;

  /// return a `List` contains `List<Comic>` or `ExplorePagePart`
  final Future<Res<List<Object>>> Function(int index)? loadMixed;

  final Listenable? changeListenable;

  final Future<void> Function()? onRefresh;

  ExplorePageData(
    this.title,
    this.type,
    this.loadPage,
    this.loadNext,
    this.loadMultiPart,
    this.loadMixed, {
    this.changeListenable,
    this.onRefresh,
  });
}

class ExplorePagePart {
  final String title;

  final List<Comic> comics;

  /// If this is not null, the [ExplorePagePart] will show a button to jump to new page.
  ///
  /// Value of this field should match the following format:
  ///   - search:keyword
  ///   - category:categoryName
  ///
  /// End with `@`+`param` if the category has a parameter.
  final PageJumpTarget? viewMore;

  const ExplorePagePart(this.title, this.comics, this.viewMore);
}

enum ExplorePageType {
  multiPageComicList,
  singlePageWithMultiPart,
  mixed,
  override,
}

typedef CategoryComicsLoader =
    Future<Res<List<Comic>>> Function(
      String category,
      String? param,
      List<String> options,
      int page,
    );

typedef CategoryOptionsLoader =
    Future<Res<List<CategoryComicsOptions>>> Function(
      String category,
      String? param,
    );

class CategoryComicsData {
  /// options
  final List<CategoryComicsOptions>? options;

  final CategoryOptionsLoader? optionsLoader;

  /// [category] is the one clicked by the user on the category page.
  ///
  /// if [BaseCategoryPart.categoryParams] is not null, [param] will be not null.
  ///
  /// [Res.subData] should be maxPage or null if there is no limit.
  final CategoryComicsLoader load;

  final RankingData? rankingData;

  const CategoryComicsData({
    this.options,
    this.optionsLoader,
    required this.load,
    this.rankingData,
  });
}

class RankingData {
  final Map<String, String> options;

  final Future<Res<List<Comic>>> Function(String option, int page)? load;

  final Future<Res<List<Comic>>> Function(String option, String?)? loadWithNext;

  const RankingData(this.options, this.load, this.loadWithNext);
}

class CategoryComicsOptions {
  // The label will not be displayed if it is empty.
  final String label;

  /// Use a [LinkedHashMap] to describe an option list.
  /// key is for loading comics, value is the name displayed on screen.
  /// Default value will be the first of the Map.
  final LinkedHashMap<String, String> options;

  /// If [notShowWhen] contains category's name, the option will not be shown.
  final List<String> notShowWhen;

  final List<String>? showWhen;

  const CategoryComicsOptions(
    this.label,
    this.options,
    this.notShowWhen,
    this.showWhen,
  );
}

bool _isScalar(dynamic value) =>
    value is String || value is num || value is bool;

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

  /// Whether the chapters came from an ordered array and must be serialized back
  /// as an array instead of a map.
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
    // 书源的章节字段偶尔会给出非 Map（null / 列表 / 字符串），旧实现直接抛
    // 非 Map 的标量（如字符串）按空章节处理；回调函数这类根本不是数据的值继续抛，
    // 由上层按「书源返回了无效结果」失败处理并释放引用。
    if (json == null) return ComicChapters(const {});
    if (json is! Map) {
      if (_isScalar(json)) return ComicChapters(const {});
      throw ArgumentError.value(json, 'json', '书源返回了无法转换的值');
    }
    var chapters = <String, String>{};
    var groupedChapters = <String, Map<String, String>>{};
    for (var entry in json.entries) {
      final rawKey = entry.key;
      if (rawKey == null) continue;
      final key = coerceString(rawKey);
      final value = entry.value;
      if (value is Map) {
        final group = <String, String>{};
        for (final item in value.entries) {
          if (item.key == null || item.value == null) continue;
          group[coerceString(item.key)] = coerceString(item.value);
        }
        if (group.isNotEmpty) groupedChapters[key] = group;
      } else if (value != null) {
        chapters[key] = coerceString(value);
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

  static ComicChapters? fromJsonOrNull(Object? json) {
    if (json == null) return null;
    return ComicChapters.fromJson(json);
  }

  /// Read an ordered chapter array (`[{id, title}]` or `[{title, chapters}]`).
  ///
  /// Ordered arrays keep the source order and are stricter than the legacy map
  /// format: malformed entries are rejected instead of being coerced.
  static ComicChapters _fromOrderedArray(List value) {
    final grouped =
        value.isNotEmpty &&
        value.first is Map &&
        (value.first as Map).containsKey('chapters');
    if (grouped) {
      if (value.length > 10000) {
        throw const FormatException(
          'Ordered chapter group count exceeds the limit',
        );
      }
      final groups = <String, Map<String, String>>{};
      for (final rawGroup in value) {
        if (rawGroup is! Map) {
          throw const FormatException(
            'Ordered chapter groups must contain title and chapters',
          );
        }
        final title = rawGroup['title'];
        final children = rawGroup['chapters'];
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
        groups[title] = _readOrderedChapters(children);
      }
      return ComicChapters._orderedGroups(groups);
    }
    return ComicChapters._ordered(_readOrderedChapters(value));
  }

  static Map<String, String> _readOrderedChapters(List value) {
    if (value.length > 100000) {
      throw const FormatException('Ordered chapter count exceeds the limit');
    }
    final result = <String, String>{};
    for (final rawChapter in value) {
      if (rawChapter is! Map || rawChapter.containsKey('chapters')) {
        throw const FormatException(
          'Ordered chapters must contain id and title',
        );
      }
      final id = rawChapter['id'];
      final title = rawChapter['title'];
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

  Object toJson() {
    if (_usesOrderedArray) {
      if (_chapters != null) {
        return _chapters.entries
            .map((entry) => {"id": entry.key, "title": entry.value})
            .toList();
      }
      return _groupedChapters!.entries
          .map(
            (entry) => {
              "title": entry.key,
              "chapters": entry.value.entries
                  .map((chapter) => {"id": chapter.key, "title": chapter.value})
                  .toList(),
            },
          )
          .toList();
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

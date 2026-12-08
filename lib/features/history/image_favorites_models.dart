/// Outcome of remapping saved chapters onto the current chapter order.
enum ImageFavoriteRemap {
  /// Every saved chapter already matches the current order and titles.
  unchanged,

  /// Saved chapters moved or adopted a new title.
  remapped,

  /// Two chapters would occupy the same position; the whole batch was dropped.
  conflict,
}

/// Locate a chapter ID that appears exactly once in the current order.
int _uniqueChapterIndex(List<String> ids, String id) {
  final index = ids.indexOf(id);
  if (index < 0) return -1;
  for (var i = index + 1; i < ids.length; i++) {
    if (ids[i] == id) return -1;
  }
  return index;
}

class ImageFavorite {
  final String eid;
  final String id; // 漫画id
  final int ep;
  final String epName;
  final String sourceKey;
  String imageKey;
  int page;
  bool? isAutoFavorite;

  ImageFavorite(
    this.page,
    this.imageKey,
    this.isAutoFavorite,
    this.eid,
    this.id,
    this.ep,
    this.sourceKey,
    this.epName,
  );

  Map<String, dynamic> toJson() {
    return {
      'page': page,
      'imageKey': imageKey,
      'isAutoFavorite': isAutoFavorite,
      'eid': eid,
      'id': id,
      'ep': ep,
      'sourceKey': sourceKey,
      'epName': epName,
    };
  }

  ImageFavorite.fromJson(Map<String, dynamic> json)
    : page = json['page'],
      imageKey = json['imageKey'],
      isAutoFavorite = json['isAutoFavorite'],
      eid = json['eid'],
      id = json['id'],
      ep = json['ep'],
      sourceKey = json['sourceKey'],
      epName = json['epName'];

  ImageFavorite copyWith({
    int? page,
    String? imageKey,
    bool? isAutoFavorite,
    String? eid,
    String? id,
    int? ep,
    String? sourceKey,
    String? epName,
  }) {
    return ImageFavorite(
      page ?? this.page,
      imageKey ?? this.imageKey,
      isAutoFavorite ?? this.isAutoFavorite,
      eid ?? this.eid,
      id ?? this.id,
      ep ?? this.ep,
      sourceKey ?? this.sourceKey,
      epName ?? this.epName,
    );
  }

  @override
  bool operator ==(Object other) {
    return other is ImageFavorite &&
        other.id == id &&
        other.sourceKey == sourceKey &&
        other.page == page &&
        other.eid == eid &&
        other.ep == ep;
  }

  @override
  int get hashCode => Object.hash(id, sourceKey, page, eid, ep);
}

bool canUncollectImageFavorite(ImageFavorite? imageFavorite) {
  return imageFavorite != null && imageFavorite.isAutoFavorite != true;
}

class ImageFavoritesEp {
  // 小心拷贝等多章节的可能更新章节顺序
  String eid;
  final int ep;
  int maxPage;
  String epName;
  List<ImageFavorite> imageFavorites;

  ImageFavoritesEp(
    this.eid,
    this.ep,
    this.imageFavorites,
    this.epName,
    this.maxPage,
  );

  Map<String, dynamic> toJson() {
    return {
      'eid': eid,
      'ep': ep,
      'maxPage': maxPage,
      'epName': epName,
      'imageFavorites': imageFavorites.map((e) => e.toJson()).toList(),
    };
  }
}

class ImageFavoritesComic {
  final String id;
  final String title;
  String subTitle;
  String author;
  final String sourceKey;

  // 不一定是真的这本漫画的所有页数, 如果是多章节的时候
  int maxPage;
  List<String> tags;
  List<String> translatedTags;
  final DateTime time;
  List<ImageFavoritesEp> imageFavoritesEp;
  final Map<String, dynamic> other;

  ImageFavoritesComic(
    this.id,
    this.imageFavoritesEp,
    this.title,
    this.sourceKey,
    this.tags,
    this.translatedTags,
    this.time,
    this.author,
    this.other,
    this.subTitle,
    this.maxPage,
  );

  int get maxPageFromEp {
    int temp = 0;
    for (var e in imageFavoritesEp) {
      temp += e.maxPage;
    }
    return temp;
  }

  Iterable<ImageFavorite> get images sync* {
    for (var e in imageFavoritesEp) {
      yield* e.imageFavorites;
    }
  }

  /// Move saved chapters to their current positions by source chapter ID.
  /// Unknown or duplicated IDs keep their old positions; any collision aborts
  /// the whole remap.
  ImageFavoriteRemap remapChaptersById(List<String> ids, List<String> titles) {
    if (ids.isEmpty) return ImageFavoriteRemap.unchanged;
    var changed = false;
    final taken = <int>{};
    final result = <ImageFavoritesEp>[];
    for (final chapter in imageFavoritesEp) {
      final index = chapter.eid.isEmpty
          ? -1
          : _uniqueChapterIndex(ids, chapter.eid);
      final ep = index < 0 ? chapter.ep : index + 1;
      if (!taken.add(ep)) return ImageFavoriteRemap.conflict;
      final name = index >= 0 && index < titles.length
          ? titles[index]
          : chapter.epName;
      if (ep == chapter.ep && name == chapter.epName) {
        result.add(chapter);
        continue;
      }
      changed = true;
      result.add(
        ImageFavoritesEp(
          chapter.eid,
          ep,
          [
            for (final image in chapter.imageFavorites)
              image.copyWith(ep: ep, epName: name),
          ],
          name,
          chapter.maxPage,
        ),
      );
    }
    if (!changed) return ImageFavoriteRemap.unchanged;
    imageFavoritesEp
      ..clear()
      ..addAll(result);
    return ImageFavoriteRemap.remapped;
  }

  @override
  bool operator ==(Object other) {
    return other is ImageFavoritesComic &&
        other.id == id &&
        other.sourceKey == sourceKey;
  }

  @override
  int get hashCode => Object.hash(id, sourceKey);
}

class TextWithCount {
  final String text;
  final int count;

  const TextWithCount(this.text, this.count);
}

class ImageFavoritesComputed {
  /// 基于收藏的标签数排序
  final List<TextWithCount> tags;

  /// 基于收藏的作者数排序
  final List<TextWithCount> authors;

  /// 基于喜欢的图片数排序
  final List<TextWithCount> comics;

  final int count;

  /// 计算后的图片收藏数据
  const ImageFavoritesComputed(
    this.tags,
    this.authors,
    this.comics,
    this.count,
  );

  bool get isEmpty => tags.isEmpty && authors.isEmpty && comics.isEmpty;
}

import 'package:venera_unified/features/comic_source/comic_source_api.dart';
import 'package:venera_unified/foundation/comic_archive_contract.dart';
import 'package:venera_unified/foundation/comic_type.dart';
import 'package:venera_unified/foundation/history_contract.dart';
import 'incomplete_chapter.dart';

export 'incomplete_chapter.dart';

class LocalComic with HistoryMixin, ArchiveComicMixin implements Comic {
  @override
  final String id;

  @override
  final String title;

  @override
  final String subtitle;

  @override
  final List<String> tags;

  /// The name of the directory where the comic is stored
  final String directory;

  /// key: chapter id, value: chapter title
  ///
  /// chapter id is the name of the directory in `LocalManager.path/$directory`
  final ComicChapters? chapters;

  bool get hasChapters => chapters != null;

  /// relative path to the cover image
  @override
  final String cover;

  @override
  final ComicType comicType;

  final List<String> downloadedChapters;

  final DateTime createdAt;

  final Map<String, IncompleteChapter> incompleteChapters;

  int get missingImageCount => incompleteChapters.values.fold(
    0,
    (count, chapter) => count + chapter.missing.length,
  );

  bool get isIncomplete => incompleteChapters.isNotEmpty;

  const LocalComic({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.tags,
    required this.directory,
    required this.chapters,
    required this.cover,
    required this.comicType,
    required this.downloadedChapters,
    required this.createdAt,
    this.incompleteChapters = const {},
  });

  @override
  String get description => "";

  @override
  String get sourceKey =>
      comicType == ComicType.local ? "local" : comicType.sourceKey;

  @override
  Map<String, dynamic> toJson() {
    return {
      "title": title,
      "cover": cover,
      "id": id,
      "subTitle": subtitle,
      "tags": tags,
      "description": description,
      "sourceKey": sourceKey,
      "chapters": chapters?.toJson(),
    };
  }

  @override
  int? get maxPage => null;

  @override
  HistoryType get historyType => comicType;

  @override
  String? get subTitle => subtitle;

  @override
  String? get language => null;

  @override
  String? get favoriteId => null;

  @override
  double? get stars => null;
}

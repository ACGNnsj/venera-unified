import 'package:venera_unified/features/comic_source/comic_source_api.dart';
import 'package:venera_unified/features/history/history_api.dart';
import 'package:venera_unified/features/local_comics/local_comics_api.dart';
import 'package:venera_unified/foundation/comic_type.dart';
import 'package:venera_unified/foundation/res.dart';
import 'package:venera_unified/network/request_scope.dart';

/// Resolves initial reader metadata without owning a route or global manager.
/// A missing source falls back to the local catalog; a failed source does not.
class ReaderEntryLoader {
  const ReaderEntryLoader({
    required this.resolveComicLoader,
    required this.findHistory,
    required this.findLocalComic,
  });

  /// Null means the source is absent. An installed source without a details
  /// capability must return a failing callback, not pretend to be absent.
  final LoadComicFunc? Function(String sourceKey) resolveComicLoader;
  final History? Function(String id, ComicType type) findHistory;
  final LocalComic? Function(String id, ComicType type) findLocalComic;

  /// The caller owns [scope]. Cancellation rejects the result only after an
  /// already-started source call settles; this service does not create retries.
  Future<Res<ReaderProps>> load({
    required String id,
    required String sourceKey,
    required RequestScope scope,
  }) async {
    scope.check();
    final loadComic = resolveComicLoader(sourceKey);
    final type = ComicType.fromKey(sourceKey);
    final history = findHistory(id, type);
    if (loadComic == null) {
      final localComic = findLocalComic(id, type);
      if (localComic == null) {
        return const Res.error('comic not found');
      }
      return Res(
        ReaderProps(
          type: type,
          cid: id,
          name: localComic.title,
          chapters: localComic.chapters,
          history:
              history ?? History.fromModel(model: localComic, ep: 0, page: 0),
          author: localComic.subtitle,
          tags: localComic.tags,
        ),
      );
    }
    final comic = await loadComic(id);
    scope.check();
    if (comic.error) return Res.fromErrorRes(comic);
    return Res(
      ReaderProps(
        type: type,
        cid: id,
        name: comic.data.title,
        chapters: comic.data.chapters,
        history:
            history ?? History.fromModel(model: comic.data, ep: 0, page: 0),
        author: comic.data.findAuthor() ?? '',
        tags: comic.data.plainTags,
      ),
    );
  }
}

/// Resolve a saved favorite by chapter ID after fresh metadata has loaded.
/// Unknown or legacy empty IDs deliberately retain the saved numeric position.
int resolveReaderInitialChapter({
  required int fallback,
  int? initialEp,
  String? initialEid,
  ComicChapters? chapters,
}) {
  if (initialEid != null && initialEid.isNotEmpty && chapters != null) {
    final ids = chapters.ids.toList(growable: false);
    final index = ids.indexOf(initialEid);
    // A chapter ID that appears twice cannot identify a single chapter.
    if (index >= 0 && ids.where((id) => id == initialEid).length == 1) {
      return index + 1;
    }
  }
  return initialEp ?? fallback;
}

/// Reader start resolved against the current catalog.
///
/// [unresolved] means history holds progress that the catalog can no longer
/// place; the caller must ask for a chapter instead of guessing one.
typedef ReaderChapterStart = ({int? chapter, int? group, bool unresolved});

ReaderChapterStart resolveReaderChapterStart({
  required History history,
  int? initialEp,
  String? initialEid,
  ComicChapters? chapters,
}) {
  // An explicit target (image favorite, external link) wins over saved state.
  if (initialEp != null || (initialEid != null && initialEid.isNotEmpty)) {
    return (
      chapter: resolveReaderInitialChapter(
        fallback: history.ep,
        initialEp: initialEp,
        initialEid: initialEid,
        chapters: chapters,
      ),
      // The target is a flattened index; a saved group would reapply on top.
      group: null,
      unresolved: false,
    );
  }
  // Without a catalog the saved coordinates are all there is.
  if (chapters == null) {
    return (chapter: history.ep, group: history.group, unresolved: false);
  }
  final chapter = history.resolveChapter(chapters);
  if (chapter != null) {
    // A resolved chapter is already flattened, so the group must not reapply.
    return (chapter: chapter, group: null, unresolved: false);
  }
  if (!history.hasReadingProgress) {
    return (chapter: 1, group: null, unresolved: false);
  }
  return (chapter: null, group: null, unresolved: true);
}

class ReaderProps {
  final ComicType type;

  final String cid;

  final String name;

  final ComicChapters? chapters;

  final History history;

  final String author;

  final List<String> tags;

  const ReaderProps({
    required this.type,
    required this.cid,
    required this.name,
    required this.chapters,
    required this.history,
    required this.author,
    required this.tags,
  });
}

import 'package:venera_unified/features/history/history.dart';
import 'package:venera_unified/features/history/history_scope.dart';
import 'package:venera_unified/features/local_comics/local_comics.dart';
import 'package:venera_unified/features/reader/reader.dart';
import 'package:venera_unified/routing/app_navigation.dart';
import 'package:venera_unified/foundation/animation_policy.dart';
import 'package:venera_unified/foundation/context.dart';
import 'package:venera_unified/foundation/translations.dart';

void openLocalComic(LocalComic comic) {
  final context = appNavigation.rootContext;
  final history = HistoryScope.read(context).find(comic.id, comic.comicType);
  final chapters = comic.chapters;
  // Resolve the saved chapter by identity before trusting its number: an
  // import or chapter rename can move it. An unresolvable row keeps its page
  // and lets the first downloaded chapter start, without silently resuming a
  // different chapter as if it were the saved one.
  int? historyChapter = history?.ep;
  int? historyGroup = history?.group;
  if (history != null && chapters != null && history.hasReadingProgress) {
    final resolved = history.resolveChapter(chapters);
    if (resolved == null) {
      context.showMessage(message: historyChapterUnavailableMessage.tl);
      historyChapter = null;
      historyGroup = null;
    } else {
      historyChapter = resolved;
      // A resolved chapter is flattened, so the saved group must not reapply.
      historyGroup = null;
    }
  }
  final start = resolveLocalReadingStart(
    chapters: chapters,
    downloadedChapters: comic.downloadedChapters,
    historyChapter: historyChapter,
    historyPage: history?.page,
    historyGroup: historyGroup,
  );
  context.to(
    () => Reader(
      onClosed: ReaderSessionScope.onClosedOf(context),
      type: comic.comicType,
      cid: comic.id,
      name: comic.title,
      chapters: comic.chapters,
      initialChapter: start.chapter,
      initialPage: start.page,
      initialChapterGroup: start.group,
      history: history ?? History.fromModel(model: comic, ep: 0, page: 0),
      author: comic.subtitle,
      tags: comic.tags,
    ),
    animationsDisabled: readerMotionPreference(comic.id, comic.sourceKey),
  );
}

import 'package:flutter/widgets.dart';
import 'package:venera_unified/features/comic_details/comic_details.dart';
import 'package:venera_unified/features/comic_source/comic_source_api.dart';
import 'package:venera_unified/features/favorites/favorites_api.dart';
import 'package:venera_unified/features/history/history_scope.dart';
import 'package:venera_unified/features/local_comics/local.dart';
import 'package:venera_unified/features/reader/reader.dart';
import 'package:venera_unified/features/source_migration/source_migration_dialogs.dart';
import 'package:venera_unified/features/source_migration/source_migration_page.dart';
import 'package:venera_unified/foundation/animation_policy.dart';
import 'package:venera_unified/foundation/appdata.dart';
import 'package:venera_unified/foundation/application_preferences.dart';
import 'package:venera_unified/foundation/comic_type.dart';
import 'package:venera_unified/foundation/context.dart';
import 'package:venera_unified/foundation/global_preference_store.dart';
import 'package:venera_unified/routing/app_navigation.dart';
import 'package:venera_unified/routing/local_reading.dart';

/// Cross-feature navigation entries for comic details, reader, and source
/// migration. The caller-supplied [BuildContext] decides which Navigator
/// receives the route, matching the previous direct `context.to(...)` and
/// main/root navigator call sites.

Future<T?> openComicPage<T>(
  BuildContext context, {
  required String id,
  required String sourceKey,
  String? cover,
  String? title,
  int? heroID,
  int? initialPage,
  bool useListCover = false,
}) {
  return context.to<T>(
    () => ComicPage(
      id: id,
      sourceKey: sourceKey,
      cover: cover,
      title: title,
      heroID: heroID,
      initialPage: initialPage,
      useListCover: useListCover,
    ),
  );
}

Future<T?> openComicReader<T>(
  BuildContext context, {
  required String id,
  required String sourceKey,
  int? initialEp,
  String? initialEid,
  int? initialPage,
  WidgetBuilder? detailsBuilder,
}) {
  return context.to<T>(
    () => ReaderWithLoading(
      id: id,
      sourceKey: sourceKey,
      initialEp: initialEp,
      initialEid: initialEid,
      initialPage: initialPage,
      detailsBuilder: detailsBuilder,
    ),
    animationsDisabled: readerMotionPreference(id, sourceKey),
  );
}

/// Returns true when [comic] has every known chapter downloaded with no missing
/// images, so direct-open reading can skip network metadata loading.
bool isCompleteLocalCopy(LocalComic comic) {
  if (comic.isIncomplete) return false;
  final chapters = comic.chapters;
  if (chapters == null) return true;
  final ids = chapters.allChapters.keys;
  if (ids.isEmpty) return false;
  final downloaded = comic.downloadedChapters.toSet();
  return ids.every(downloaded.contains);
}

bool _hasUnresolvedLocalHistory(BuildContext context, LocalComic comic) {
  final chapters = comic.chapters;
  if (chapters == null) return false;
  final history = HistoryScope.read(context).find(comic.id, comic.comicType);
  if (history == null || !history.hasReadingProgress) return false;
  return history.resolveChapter(chapters) == null;
}

/// Opens a comic from a list/card entry, honoring the global `directOpenComic`
/// preference (or an explicit [directRead] override).
///
/// Collections always open their details page. When direct reading is active,
/// a complete local copy opens offline immediately; otherwise, sources with
/// `loadComicInfo` open [ReaderWithLoading] on the root navigator with a
/// details escape action, and unsupported/missing sources fall back to
/// [openComicPage].
Future<T?> openComicFromEntry<T>(
  BuildContext context, {
  required String id,
  required String sourceKey,
  String? cover,
  String? title,
  int? heroID,
  int? initialPage,
  bool useListCover = false,
  bool directRead = false,
}) {
  if (sourceKey == 'local') {
    final local = LocalManager().find(id, ComicType.local);
    if (local != null && !_hasUnresolvedLocalHistory(context, local)) {
      openLocalComic(local);
      return Future<T?>.value(null);
    }
  }
  if (isComicCollectionSourceKey(sourceKey)) {
    return openComicPage<T>(
      context,
      id: id,
      sourceKey: sourceKey,
      cover: cover,
      title: title,
      heroID: heroID,
      initialPage: initialPage,
      useListCover: useListCover,
    );
  }
  final directOpenEnabled = GlobalPreferenceStore(appdata.settings)
      .read(AppPreferences.directOpenComic);
  final shouldDirectRead = directRead || directOpenEnabled;
  if (!shouldDirectRead) {
    return openComicPage<T>(
      context,
      id: id,
      sourceKey: sourceKey,
      cover: cover,
      title: title,
      heroID: heroID,
      initialPage: initialPage,
      useListCover: useListCover,
    );
  }
  final local = LocalManager().find(id, ComicType.fromKey(sourceKey));
  if (directOpenEnabled &&
      local != null &&
      isCompleteLocalCopy(local) &&
      !_hasUnresolvedLocalHistory(context, local)) {
    openLocalComic(local);
    return Future<T?>.value(null);
  }
  final source = ComicSource.find(sourceKey);
  final canOpenReader = source != null
      ? source.loadComicInfo != null
      : local != null;
  if (!canOpenReader) {
    return openComicPage<T>(
      context,
      id: id,
      sourceKey: sourceKey,
      cover: cover,
      title: title,
      heroID: heroID,
      initialPage: initialPage,
      useListCover: useListCover,
    );
  }
  final target = appNavigation.rootNavigatorKey.currentContext ?? context;
  return openComicReader<T>(
    target,
    id: id,
    sourceKey: sourceKey,
    initialPage: initialPage,
    detailsBuilder: (_) => ComicPage(
      id: id,
      sourceKey: sourceKey,
      cover: cover,
      title: title,
      useListCover: useListCover,
    ),
  );
}

void openSourceMigrationDialog(BuildContext context, FavoriteItem comic) {
  showSourceMigrationDialog(context, comic);
}

void openBatchSourceMigrationDialog(
  BuildContext context, {
  required String folder,
  required List<FavoriteItem> comics,
  VoidCallback? onStarted,
}) {
  showBatchSourceMigrationDialog(
    context,
    folder: folder,
    comics: comics,
    onStarted: onStarted,
  );
}

void openSourceMigrationTasksPage(BuildContext context) {
  SourceMigrationTasksPage.open(context);
}

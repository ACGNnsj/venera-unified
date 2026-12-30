import 'package:venera_unified/features/comic_source/comic_source.dart';
import 'package:venera_unified/features/favorites/favorites_manager.dart';
import 'package:venera_unified/features/follow_updates/follow_updates.dart';
import 'package:venera_unified/features/history/history.dart';
import 'package:venera_unified/features/local_comics/local_comics.dart';
import 'package:venera_unified/foundation/appdata.dart';
import 'package:venera_unified/foundation/application_preferences.dart';
import 'package:venera_unified/foundation/comic_type.dart';
import 'package:venera_unified/foundation/content_guard.dart';
import 'package:venera_unified/foundation/context.dart';
import 'package:venera_unified/foundation/favorite_item.dart';
import 'package:venera_unified/foundation/global_preference_store.dart';
import 'package:venera_unified/foundation/keyword_filter.dart';
import 'package:venera_unified/foundation/log.dart';
import 'package:venera_unified/foundation/reading_widget_contract.dart';
import 'package:venera_unified/foundation/translations.dart';
import 'package:venera_unified/routing/app_navigation.dart';
import 'package:venera_unified/routing/comic_navigation.dart';
import 'package:venera_unified/routing/local_reading.dart';

ComicType readingWidgetComicType(Comic comic) => switch (comic) {
  History() => comic.type,
  FavoriteItem() => comic.type,
  LocalComic() => comic.comicType,
  _ => ComicType.fromKey(comic.sourceKey),
};

String readingWidgetComicUri(
  Comic comic, [
  ReadingWidgetKind kind = ReadingWidgetKind.history,
]) => readingWidgetComicUriFor(
  id: comic.id,
  type: readingWidgetComicType(comic),
  kind: kind,
);

String? readingWidgetSafeSourceKey(Comic comic) {
  try {
    return comic.sourceKey;
  } catch (_) {
    return null;
  }
}

/// Returns true when the comic's source is masked by ContentGuard (blur or hide)
/// so unaltered cover artwork is never published to the home screen.
bool isReadingWidgetCoverMasked(Comic comic) {
  final sourceKey = readingWidgetSafeSourceKey(comic);
  if (sourceKey == null) return false;
  try {
    return ContentGuard().shouldMask(sourceKey);
  } catch (_) {
    return true;
  }
}

/// Evaluates source visibility, content guard, and personal keyword hide rules
/// before exposing a comic on a home-screen widget or reopening it from one.
bool isReadingWidgetComicVisible(Comic comic) {
  try {
    final type = readingWidgetComicType(comic);
    final source = type.comicSource ?? ComicSource.fromIntKey(type.value);
    if (source?.hidden == true) return false;
    final hasLocal =
        comic is LocalComic || LocalManager().find(comic.id, type) != null;
    if (!hasLocal && source == null) return false;
    final sourceKey = readingWidgetSafeSourceKey(comic);
    final guard = ContentGuard();
    if (sourceKey != null &&
        guard.strength == ContentMaskStrength.hide &&
        guard.shouldMask(sourceKey)) {
      return false;
    }
    if (!comicKeywordFilteringEnabled(
      appdata.settings,
      ComicKeywordScope.personal,
    )) {
      return true;
    }
    final filter = KeywordFilter.fromSettings(appdata.settings);
    if (filter.rules.isEmpty) return true;
    final match = filter.comicMatch(
      title: comic.title,
      subtitle: comic.subtitle,
      description: comic.description,
      tags: comic.tags ?? const [],
      comicId: sourceKey == null ? comic.id : '$sourceKey@${comic.id}',
    );
    return match == null || match.rule.action != KeywordRuleAction.hide;
  } catch (_) {
    return false;
  }
}

List<FavoriteItemWithUpdateInfo> readingWidgetFollowedComics() {
  final folder = GlobalPreferenceStore(appdata.settings)
      .read(FavoritePreferences.followUpdatesFolder);
  if (folder == null || folder.isEmpty) return [];
  final items = LocalFavoritesManager().getComicsWithUpdatesInfo(folder);
  items.sort((a, b) {
    final unread = (b.hasNewUpdate ? 1 : 0) - (a.hasNewUpdate ? 1 : 0);
    if (unread != 0) return unread;
    final updated = (b.updateTime ?? '').compareTo(a.updateTime ?? '');
    if (updated != 0) return updated;
    return b.time.compareTo(a.time);
  });
  return items;
}

bool isReadingWidgetLocalReadable(LocalComic comic) {
  try {
    if (!comic.directory.isNotEmpty) return false;
    if (comic.comicType == ComicType.local) {
      return comic.coverFile.parent.existsSync();
    }
    return (comic.chapters == null || comic.downloadedChapters.isNotEmpty) &&
        comic.coverFile.parent.existsSync();
  } catch (_) {
    return false;
  }
}

int _latestReadingWidgetTap = 0;

Future<bool> handleReadingWidgetLink(
  Uri uri, {
  bool Function()? isActive,
  Future<bool> Function({bool Function()? isActive})? dismissReader,
}) async {
  final target = resolveReadingWidgetLink(uri);
  if (target == null) return false;
  final tap = ++_latestReadingWidgetTap;

  Future<bool> open() async {
    if (isActive?.call() == false || tap != _latestReadingWidgetTap) {
      return true;
    }
    if (!appNavigation.isReadyForNavigation) return false;
    if (dismissReader != null && !await dismissReader(isActive: isActive)) {
      return false;
    }
    if (isActive?.call() == false || tap != _latestReadingWidgetTap) {
      return true;
    }
    final rootContext = appNavigation.rootNavigatorKey.currentContext;
    final mainContext = appNavigation.mainNavigatorKey?.currentContext;
    if (rootContext == null ||
        !rootContext.mounted ||
        mainContext == null ||
        !mainContext.mounted) {
      return false;
    }

    if (target.id != null) {
      final type = ComicType(target.type!);
      final local = LocalManager().find(target.id!, type);
      final comic = switch (target.kind) {
        ReadingWidgetKind.history =>
          HistoryManager().isInitialized
              ? HistoryManager()
                    .getRecent()
                    .where((item) => item.id == target.id && item.type == type)
                    .firstOrNull
              : null,
        ReadingWidgetKind.local => local,
        ReadingWidgetKind.following || ReadingWidgetKind.updates =>
          readingWidgetFollowedComics()
              .where(
                (item) =>
                    item.id == target.id &&
                    item.type == type &&
                    (target.kind != ReadingWidgetKind.updates ||
                        item.hasNewUpdate),
              )
              .firstOrNull,
      };
      // A stale card must not reopen an item that was hidden, removed or blocked.
      if (comic != null && isReadingWidgetComicVisible(comic)) {
        if (local != null && isReadingWidgetLocalReadable(local)) {
          openLocalComic(local);
          return true;
        }
        if (target.kind != ReadingWidgetKind.local &&
            type.comicSource?.loadComicInfo != null) {
          openComicReader(
            rootContext,
            id: comic.id,
            sourceKey: comic.sourceKey,
          );
          return true;
        }
      }
      mainContext.showMessage(message: 'This comic is no longer available'.tl);
    }

    appNavigation.rootNavigatorKey.currentState?.popUntil(
      (route) => route.isFirst,
    );
    mainContext.to(
      () => switch (target.kind) {
        ReadingWidgetKind.history => const HistoryPage(),
        ReadingWidgetKind.local => const LocalComicsPage(),
        ReadingWidgetKind.following ||
        ReadingWidgetKind.updates => const FollowUpdatesPage(),
      },
    );
    return true;
  }

  if (!appNavigation.isReadyForNavigation) {
    appNavigation.deferUntilReady(
      () async {
        await open();
      },
      isActive: isActive,
      onError: (error, stack) => Log.error('Reading widget link', error, stack),
    );
    return true;
  }
  appNavigation.clearPendingNavigation();
  return open();
}

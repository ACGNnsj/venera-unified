import 'package:flutter/widgets.dart';
import 'package:venera_unified/features/comic_details/comic_details.dart';
import 'package:venera_unified/features/favorites/favorites_api.dart';
import 'package:venera_unified/features/reader/reader.dart';
import 'package:venera_unified/features/source_migration/source_migration_dialogs.dart';
import 'package:venera_unified/features/source_migration/source_migration_page.dart';
import 'package:venera_unified/foundation/context.dart';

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
}) {
  return context.to<T>(
    () => ReaderWithLoading(
      id: id,
      sourceKey: sourceKey,
      initialEp: initialEp,
      initialEid: initialEid,
      initialPage: initialPage,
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

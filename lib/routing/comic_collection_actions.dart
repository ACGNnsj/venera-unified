import 'package:flutter/widgets.dart';
import 'package:venera_unified/features/comic_collection/add_to_collection_dialog.dart'
    as collection_dialog;
import 'package:venera_unified/features/comic_source/comic_source_api.dart';
import 'package:venera_unified/features/favorites/favorites_api.dart';
import 'package:venera_unified/features/favorites/favorites_manager.dart';
import 'package:venera_unified/features/history/history_manager.dart';
import 'package:venera_unified/foundation/comic_type.dart';

/// Cross-feature actions involving comic collections, favorites and
/// history. Lives in routing so the features never import each other for
/// these operations; the implementations stay singletons in their home
/// features, so behavior is identical to calling them directly.

void showAddToCollectionDialog(BuildContext context, List<Comic> comics) =>
    collection_dialog.showAddToCollectionDialog(context, comics);

List<String> favoriteFolderNames() => LocalFavoritesManager().folderNames;

List<String> favoriteFoldersContaining(String id, ComicType type) =>
    LocalFavoritesManager().find(id, type);

Future<void> removeComicFromAllFavoriteFolders(
  String id,
  ComicType type,
) async {
  for (final folder in LocalFavoritesManager().find(id, type)) {
    await LocalFavoritesManager().deleteComicWithId(folder, id, type);
  }
}

FavoriteItem _favoriteItem({
  required String id,
  required String name,
  required String coverPath,
  required ComicType type,
}) => FavoriteItem(
  id: id,
  name: name,
  coverPath: coverPath,
  author: '',
  type: type,
  tags: const [],
);

Future<bool> addComicToFavoriteFolder(
  String folder, {
  required String id,
  required String name,
  required String coverPath,
  required ComicType type,
}) => LocalFavoritesManager().addComic(
  folder,
  _favoriteItem(id: id, name: name, coverPath: coverPath, type: type),
);

Future<void> setComicReadLater({
  required String id,
  required String name,
  required String coverPath,
  required ComicType type,
  required bool included,
  required String folderName,
}) => LocalFavoritesManager().setReadLater(
  _favoriteItem(id: id, name: name, coverPath: coverPath, type: type),
  included: included,
  folderName: folderName,
);

Future<void> removeComicFromHistory(String id, ComicType type) =>
    HistoryManager().remove(id, type);

import 'favorite_folder_codec.dart';
import 'favorite_models.dart';
import 'favorites_repository.dart';
import 'package:venera_unified/foundation/sqlite_transaction.dart';

/// Import a decoded folder atomically; publish no partial folder on error.
(String, List<FavoriteItem>) importFavoriteFolder(
  String json,
  FavoritesRepository repository, {
  required bool append,
  required String Function(List<String>) translateTags,
}) {
  final (name, comics) = decodeFavoriteFolder(json);
  final translations = comics
      .map((comic) => translateTags(comic.tags))
      .toList();
  return runSqliteTransaction(repository.db, () {
    final folders = repository.folderNames().toSet();
    var folder = name;
    var suffix = 0;
    while (folders.contains(folder)) {
      folder = '$name(${suffix++})';
    }
    repository.createFolder(folder);
    for (var index = 0; index < comics.length; index++) {
      repository.addComic(
        folder,
        comics[index],
        translatedTags: translations[index],
        append: append,
      );
    }
    return (folder, comics);
  });
}

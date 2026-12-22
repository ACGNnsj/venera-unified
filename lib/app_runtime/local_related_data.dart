import 'package:sqlite3/sqlite3.dart';
import 'package:venera_unified/features/history/history_api.dart';
import 'package:venera_unified/features/history/history_manager.dart';
import 'package:venera_unified/features/local_comics/local_comic_model.dart';
import 'package:venera_unified/features/local_comics/local_deletion_storage.dart';
import 'package:venera_unified/features/local_comics/local_related_data.dart';
import 'package:venera_unified/foundation/favorites_store_contract.dart';

/// The managed cross-library adapter: coordinates the local, history and
/// favorites databases for deletions and publishes cache refreshes on the
/// captured stores. Identity and generation are snapshot-checked inside
/// deleteRecords; never adopt a reopened favorites database.
LocalComicRelatedData createManagedLocalComicRelatedData({
  required FavoritesStore favorites,
  required HistoryManager history,
}) => _ManagedLocalComicRelatedData(favorites: favorites, history: history);

class _ManagedLocalComicRelatedData implements LocalComicRelatedData {
  _ManagedLocalComicRelatedData({
    required FavoritesStore favorites,
    required HistoryManager history,
  }) : _favorites = favorites,
       _history = history;

  final FavoritesStore _favorites;
  final HistoryManager _history;

  @override
  Future<void> saveMigratedHistory(History history) =>
      _history.addHistory(history);

  @override
  Future<void> deleteRecords({
    required Database localDatabase,
    required List<LocalComic> comics,
    required void Function() markCommitted,
    required void Function() validate,
  }) async {
    final favoritesPath = _favorites.databasePath;
    final generation = _favorites.connectionGeneration;
    var removed = <String, List<(String, int)>>{};
    // Serialize with accepted reading writes; all SQL and publication finish
    // before the next history writer runs. Never adopt a reopened favorites DB.
    await _history.importStorage((historyPath) {
      validate();
      if (_favorites.databasePath != favoritesPath ||
          _favorites.connectionGeneration != generation) {
        throw StateError('Favorites storage changed during deletion');
      }
      removed = deleteLocalComicRecords(
        localDatabase: localDatabase,
        favoritesPath: favoritesPath,
        historyPath: historyPath,
        favoriteFolders: _favorites.folderNames,
        comics: comics,
        onCommit: markCommitted,
        validate: validate,
      );
    }, onCommitted: () => _favorites.refreshDeletedFavorites(removed));
  }
}

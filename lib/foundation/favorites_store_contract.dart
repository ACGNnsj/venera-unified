import 'package:flutter/foundation.dart';

import 'comic_type.dart';
import 'favorite_item.dart';

/// The favorites operations other features may use. The favorites feature
/// implements this on its manager; the local library depends only on this
/// contract so the two features share no import edge.
abstract interface class FavoritesStore implements Listenable {
  int get connectionGeneration;

  String get databasePath;

  List<String> get folderNames;

  bool existsFolder(String name);

  Future<String> createFolder(String name, [bool renameWhenInvalidName]);

  /// Runs [commit] inside this store's mutation queue on its connection, so
  /// the callback can commit a coordinated cross-database transaction
  /// synchronously. Returns the committed favorite's identity via [commit].
  Future<void> addComicWithStorage(
    String folder,
    List<String> tags,
    FavoriteItem Function(
      String databasePath,
      String translatedTags,
      bool append,
    )
    commit,
  );

  bool isInReadLater(String id, ComicType type);

  Future<void> setReadLater(
    FavoriteItem comic, {
    required bool included,
    required String folderName,
  });

  /// Publishes deletions committed by a coordinated transaction.
  void refreshDeletedFavorites(Map<String, List<(String, int)>> removed);
}

part of 'favorites_repository.dart';

extension FavoritesRepositorySearch on FavoritesRepository {
  List<(String, int)> identities(
    String folder, {
    bool updatedOnly = false,
  }) => db
      .select(
        'SELECT id, type FROM ${FavoritesRepository._table(folder)}${updatedOnly ? " WHERE has_new_update = 1" : ""};',
      )
      .map((row) => (row['id'] as String, row['type'] as int))
      .toList();

  List<FavoriteItem> exportComics(String folder) => db
      .select('SELECT * FROM ${FavoritesRepository._table(folder)};')
      .map(favoriteItemFromRow)
      .toList();

  void editTags(String folder, String id, List<String> tags) {
    db.execute(
      'UPDATE ${FavoritesRepository._table(folder)} SET tags = ? WHERE id = ?;',
      [tags.join(','), id],
    );
  }

  /// Returns folders actually changed, only after all writes commit.
  List<String> recordRead(
    Iterable<String> folders,
    String id,
    int type, {
    required String time,
    required String? movement,
    required String? trackingFolder,
  }) => _transaction(() {
    final changed = <String>[];
    for (final folder in folders) {
      if (!comicExists(folder, id, type)) continue;
      final position = switch (movement) {
        'start' => minValue(folder) - 1,
        'end' => maxValue(folder) + 1,
        _ => null,
      };
      db.execute(
        'UPDATE ${FavoritesRepository._table(folder)} SET ${position == null ? "" : "display_order = ?, "}${folder == trackingFolder ? "has_new_update = 0, " : ""}time = ? WHERE id = ? AND type = ?;',
        [?position, time, id, type],
      );
      changed.add(folder);
    }
    return changed;
  });

  bool updateUpdateTime(
    String folder,
    String id,
    int type,
    String updateTime,
    int checkedAt,
  ) => _transaction(() {
    final oldTime = db.select(
      'SELECT last_update_time FROM ${FavoritesRepository._table(folder)} WHERE id = ? AND type = ?;',
      [id, type],
    ).first['last_update_time'];
    final changed = oldTime != updateTime;
    db.execute(
      'UPDATE ${FavoritesRepository._table(folder)} SET last_update_time = ?, has_new_update = ?, last_check_time = ? WHERE id = ? AND type = ?;',
      [updateTime, changed ? 1 : 0, checkedAt, id, type],
    );
    return changed;
  });

  void updateCheckTime(String folder, String id, int type, int checkedAt) {
    db.execute(
      'UPDATE ${FavoritesRepository._table(folder)} SET last_check_time = ? WHERE id = ? AND type = ?;',
      [checkedAt, id, type],
    );
  }

  int countUpdates(String folder) =>
      db
              .select(
                'SELECT COUNT(*) AS c FROM ${FavoritesRepository._table(folder)} WHERE has_new_update = 1;',
              )
              .first['c']
          as int;

  List<FavoriteItemWithUpdateInfo> getComicsWithUpdatesInfo(
    String folder, {
    bool updatedOnly = false,
  }) => db
      .select(
        'SELECT * FROM ${FavoritesRepository._table(folder)}${updatedOnly ? " WHERE has_new_update = 1" : ""};',
      )
      .map(favoriteItemWithUpdateInfoFromRow)
      .toList();

  void markAsRead(String folder, String id, int type) {
    db.execute(
      'UPDATE ${FavoritesRepository._table(folder)} SET has_new_update = 0 WHERE id = ? AND type = ?;',
      [id, type],
    );
  }

  void markComicsAsRead(String folder, Iterable<(String, int)> identities) =>
      _transaction(() {
        for (final (id, type) in identities.toSet()) {
          markAsRead(folder, id, type);
        }
      });

  void reorder(
    String folder,
    Iterable<(String, int)> identities,
  ) => _transaction(() {
    var order = 0;
    for (final (id, type) in identities) {
      db.execute(
        'UPDATE ${FavoritesRepository._table(folder)} SET display_order = ? WHERE id = ? AND type = ?;',
        [order++, id, type],
      );
    }
  });

  List<FavoriteItem> _searchFirstToken(String folder, String token) => db
      .select(
        'SELECT * FROM ${FavoritesRepository._table(folder)} WHERE name LIKE ? OR author LIKE ? OR tags LIKE ? OR translated_tags LIKE ?;',
        List.filled(4, '%$token%'),
      )
      .map(favoriteItemFromRow)
      .toList();

  List<FavoriteItem> searchInFolder(String folder, String keyword) {
    final tokens = keyword.split(' ');
    return _searchFirstToken(folder, tokens.first)
        .where(
          (item) => tokens
              .skip(1)
              .every((token) => FavoritesRepository._matches(item, token)),
        )
        .toList();
  }

  List<FavoriteItem> search(Iterable<String> folders, String keyword) {
    final tokens = keyword.split(' ');
    final candidates = <FavoriteItem>{};
    for (final folder in folders) {
      candidates.addAll(_searchFirstToken(folder, tokens.first));
      // Preserve the existing folder-level cutoff before secondary filtering.
      if (candidates.length > 200) break;
    }
    return candidates.where((item) {
      return tokens.skip(1).every((token) {
        token = token.trim();
        return token.isEmpty || FavoritesRepository._matches(item, token);
      });
    }).toList();
  }

  bool comicExists(
    String folder,
    String id,
    int type, {
    String? schema,
  }) => db.select(
    'SELECT 1 FROM ${FavoritesRepository._qualifiedTable(folder, schema)} WHERE id = ? AND type = ? LIMIT 1;',
    [id, type],
  ).isNotEmpty;

  FavoriteItem? findComic(String folder, String id, int type) {
    final rows = db.select(
      'SELECT * FROM ${FavoritesRepository._table(folder)} WHERE id = ? AND type = ?;',
      [id, type],
    );
    return rows.isEmpty ? null : favoriteItemFromRow(rows.first);
  }

  List<String> findFolders(Iterable<String> folders, String id, int type) => [
    for (final folder in folders)
      if (comicExists(folder, id, type)) folder,
  ];
}

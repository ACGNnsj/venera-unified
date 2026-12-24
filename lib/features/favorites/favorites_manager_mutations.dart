part of 'favorites_manager.dart';

extension LocalFavoritesManagerMutations on LocalFavoritesManager {
  Future<void> addTagTo(String folder, String id, String tag) =>
      _mutate(() => _addTagTo(folder, id, tag));

  Future<String> createChildFolder(String name, String? parentId) =>
      _mutate(() => _createFolder(name, false, parentId));

  Future<void> moveFolder(String name, String? parentId) => _mutate(() {
    _commitFavoriteTransaction(() => _repository.moveFolder(name, parentId));
    _notify();
  });

  Future<void> linkFolderToNetwork(
    String folder,
    String source,
    String networkFolder,
  ) => _mutate(() => _linkFolderToNetwork(folder, source, networkFolder));

  Future<void> moveFavorite(
    String sourceFolder,
    String targetFolder,
    String id,
    ComicType type,
  ) => _mutate(() => _moveFavorite(sourceFolder, targetFolder, id, type));

  Future<void> batchMoveFavorites(
    String sourceFolder,
    String targetFolder,
    List<FavoriteItem> items,
  ) {
    final captured = items.map((item) => item.detached()).toList();
    return _mutate(
      () => _batchMoveFavorites(sourceFolder, targetFolder, captured),
    );
  }

  Future<void> batchCopyFavorites(
    String sourceFolder,
    String targetFolder,
    List<FavoriteItem> items,
  ) {
    final captured = items.map((item) => item.detached()).toList();
    return _mutate(
      () => _batchCopyFavorites(sourceFolder, targetFolder, captured),
    );
  }

  Future<int> removeInvalid({
    required bool Function(String id) localComicExists,
  }) => _mutate(() => _removeInvalid(localComicExists));

  Future<void> editTags(String id, String folder, List<String> tags) {
    final captured = List<String>.of(tags);
    return _mutate(() => _editTags(id, folder, captured));
  }

  List<String> find(String id, ComicType type) =>
      _repository.findFolders(folderNames, id, type.value);

  Future<List<String>> findWithModel(FavoriteItem item) {
    final id = item.id;
    final type = item.type;
    return _mutate(() => find(id, type));
  }

  void _updateOrder(List<String> folders) {
    _repository.updateOrder(folders);
    _notify();
  }

  int count(String folderName) => _repository.count(folderName);

  int maxValue(String folder) => _repository.maxValue(folder);

  int minValue(String folder) => _repository.minValue(folder);

  Future<T> _runRead<T>(Future<T> Function(String path) read) =>
      _mutate(() => _startRead(read));

  Future<T> _startRead<T>(Future<T> Function(String path) read) {
    if (_database == null || _isClosed) {
      return Future.error(StateError('Favorites database is closed'));
    }
    final generation = _connectionGeneration;
    final path = _dbPath;
    final result = Future<T>.sync(() => read(path)).then((value) {
      if (generation != _connectionGeneration || _isClosed) {
        throw StateError('Favorites read belongs to a closed connection');
      }
      return value;
    });
    // Observe completion for draining without consuming the caller's error.
    late Future<void> settled;
    settled = result
        .then<void>((_) {}, onError: (Object error, StackTrace stack) {})
        .whenComplete(() => _pendingReads.remove(settled));
    _pendingReads.add(settled);
    return result;
  }

  void _addTagTo(String folder, String id, String tag) {
    _repository.addTagTo(folder, id, tag);
    _notify();
  }

  List<FavoriteItemWithFolderInfo> allComics() =>
      _repository.allComics(folderNames);

  /// create a folder
  String _createFolder(
    String name, [
    bool renameWhenInvalidName = false,
    String? parentId,
  ]) {
    if (name.isEmpty) {
      if (renameWhenInvalidName) {
        int i = 0;
        while (existsFolder(i.toString())) {
          i++;
        }
        name = i.toString();
      } else {
        throw OperationFailure.message("name is empty!");
      }
    }
    if (hasFavoriteFolderName(folderNames, name)) {
      if (renameWhenInvalidName) {
        var prevName = name;
        int i = 0;
        do {
          name = prevName + (i++).toString();
        } while (hasFavoriteFolderName(folderNames, name));
      } else {
        throw Exception("Folder is existing");
      }
    }
    _commitFavoriteTransaction(
      () => _repository.createFolder(name, parentId: parentId),
    );
    counts[name] = 0;
    _notify();
    return name;
  }

  void _linkFolderToNetwork(
    String folder,
    String source,
    String networkFolder,
  ) => _repository.linkFolderToNetwork(folder, source, networkFolder);

  bool isLinkedToNetworkFolder(
    String folder,
    String source,
    String networkFolder,
  ) => _repository.isLinkedToNetworkFolder(folder, source, networkFolder);

  bool comicExists(String folder, String id, ComicType type) =>
      _repository.comicExists(folder, id, type.value);

  FavoriteItem getComic(String folder, String id, ComicType type) =>
      _repository.findComic(folder, id, type.value) ??
      (throw Exception("Comic not found"));

  String _translateTags(List<String> tags) {
    var res = <String>[];
    for (var tag in tags) {
      var translated = tag.translateTagsToCN;
      if (translated != tag) {
        res.add(translated);
      }
    }
    return res.join(",");
  }

  /// add comic to a folder.
  /// return true if success, false if already exists
  bool _addComic(
    String folder,
    FavoriteItem comic, [
    int? order,
    String? updateTime,
  ]) {
    if (!existsFolder(folder)) {
      throw Exception("Folder does not exists");
    }
    final added = _repository.addComic(
      folder,
      comic,
      translatedTags: _translateTags(comic.tags),
      append:
          GlobalPreferenceStore(
            appdata.settings,
          ).read(FavoritePreferences.newFavoriteAddTo) ==
          "end",
      order: order,
      updateTime: updateTime,
    );
    if (!added) return false;
    _publishCommittedFavorites([folder], [(comic.id, comic.type.value)]);
    return true;
  }

  void _moveFavorite(
    String sourceFolder,
    String targetFolder,
    String id,
    ComicType type,
  ) {
    if (!existsFolder(sourceFolder)) {
      throw Exception("Source folder does not exist");
    }
    if (!existsFolder(targetFolder)) {
      throw Exception("Target folder does not exist");
    }

    if (!_repository.moveFavorite(sourceFolder, targetFolder, id, type.value)) {
      return;
    }

    _publishCommittedFavorites(
      [sourceFolder, targetFolder],
      [(id, type.value)],
    );
  }

  void _batchMoveFavorites(
    String sourceFolder,
    String targetFolder,
    List<FavoriteItem> items,
  ) {
    if (!existsFolder(sourceFolder)) {
      throw Exception("Source folder does not exist");
    }
    if (!existsFolder(targetFolder)) {
      throw Exception("Target folder does not exist");
    }
    if (items.isEmpty || sourceFolder == targetFolder) {
      return;
    }

    try {
      _repository.moveMany(
        sourceFolder,
        targetFolder,
        items.map((item) => (item.id, item.type.value)),
      );
    } catch (e) {
      Log.error("Batch Move Favorites", e.toString());
      rethrow;
    }

    _publishCommittedFavorites([
      sourceFolder,
      targetFolder,
    ], items.map((item) => (item.id, item.type.value)));
  }

  void _batchCopyFavorites(
    String sourceFolder,
    String targetFolder,
    List<FavoriteItem> items,
  ) {
    if (!existsFolder(sourceFolder)) {
      throw Exception("Source folder does not exist");
    }
    if (!existsFolder(targetFolder)) {
      throw Exception("Target folder does not exist");
    }
    if (items.isEmpty || sourceFolder == targetFolder) {
      return;
    }

    try {
      _repository.copyMany(
        sourceFolder,
        targetFolder,
        items.map((item) => (item.id, item.type.value)),
      );
    } catch (e) {
      Log.error("Batch Copy Favorites", e.toString());
      rethrow;
    }

    _publishCommittedFavorites([
      targetFolder,
    ], items.map((item) => (item.id, item.type.value)));
  }

  /// delete a folder
  Future<void> _deleteFolder(String name) async {
    final removedIdentities = _repository.identities(name);
    _commitFavoriteTransaction(() => _repository.deleteFolder(name));
    try {
      counts.remove(name);
      _refreshIdentityCounts(removedIdentities);
      var followChanged = false;
      await _finishFolderMutation(
        () => appdata.updateSettings((draft) {
          for (final key in [
            FavoritePreferences.readLaterFolder.key,
            FavoritePreferences.quickFavorite.key,
            FavoritePreferences.followUpdatesFolder.key,
          ]) {
            if (draft[key] == name) {
              draft[key] = null;
              if (key == FavoritePreferences.followUpdatesFolder.key) {
                followChanged = true;
              }
            }
          }
        }),
        () => followChanged,
      );
    } catch (error, stack) {
      _throwCommittedFailure(error, stack);
    }
  }

  void _applyDeletedComics(Map<String, List<(String, int)>> removed) {
    if (removed.isEmpty) return;
    final identities = removed.values.expand((items) => items).toSet();
    _publishFavoriteChanges([
      for (final folder in removed.keys) () => counts[folder] = count(folder),
      () => _refreshIdentityCounts(identities),
      () {
        // Covers are shared across folders and cannot participate in rollback.
        // Release them only after commit and after checking the last reference.
        final folders = folderNames;
        for (final (id, type) in identities) {
          if (_repository.findFolders(folders, id, type).isNotEmpty) continue;
          try {
            deleteFavoriteCover(
              dataDirectory: App.dataPath,
              id: id,
              intKey: type,
            );
          } catch (error, stack) {
            Log.error('Favorite cover cleanup', error, stack);
          }
        }
      },
      () => _syncFollowUpdatesIfAffected(removed.keys),
      _notify,
    ]);
  }

  void _deleteComicWithId(String folder, String id, ComicType type) {
    _applyDeletedComics(_repository.deleteComics([folder], [(id, type.value)]));
  }

  void _batchDeleteComics(String folder, List<FavoriteItem> comics) {
    if (comics.isEmpty) return;
    late Map<String, List<(String, int)>> removed;
    try {
      removed = _commitFavoriteTransaction(
        () => _repository.deleteComics([
          folder,
        ], comics.map((comic) => (comic.id, comic.type.value))),
      );
    } catch (error) {
      Log.error('Batch Delete Comics', error.toString());
      rethrow;
    }
    try {
      _applyDeletedComics(removed);
    } catch (error, stack) {
      _throwCommittedFailure(error, stack);
    }
  }

  Future<int> _removeInvalid(bool Function(String id) localComicExists) async {
    int count = 0;
    await Future.microtask(() {
      var all = allComics();
      for (var c in all) {
        var comicSource = c.type.comicSource;
        if ((c.type == ComicType.local && !localComicExists(c.id)) ||
            (c.type != ComicType.local && comicSource == null)) {
          _deleteComicWithId(c.folder, c.id, c.type);
          count++;
        }
      }
    });
    return count;
  }

  void _reorder(List<FavoriteItem> newFolder, String folder) {
    if (!existsFolder(folder)) {
      throw Exception("Failed to reorder: folder not found");
    }
    try {
      _repository.reorder(
        folder,
        newFolder.map((item) => (item.id, item.type.value)),
      );
    } catch (e) {
      Log.error("Reorder", e.toString());
      rethrow;
    }
    _notify();
  }

  Future<void> _rename(String before, String after) async {
    if (before == after) return;
    // Folder tables are matched case-insensitively by SQLite, so the exact
    // case-sensitive folder list cannot decide collisions on its own. Compare
    // the way the storage does, ignoring the folder being renamed itself:
    // "ABC" -> "abc" must stay allowed, "ABC" -> "aBc" of another folder must
    // not.
    final renamesOnlyCase = before.toLowerCase() == after.toLowerCase();
    if (!renamesOnlyCase &&
        folderNames.any((name) => name.toLowerCase() == after.toLowerCase())) {
      throw OperationFailure.message("Name already exists!");
    }
    if (after.contains('"')) {
      throw OperationFailure.message("Invalid name");
    }
    _repository.renameFolder(before, after);
    counts[after] = counts[before] ?? 0;
    counts.remove(before);
    var followChanged = false;
    await _finishFolderMutation(
      () => appdata.updateSettings((draft) {
        for (final key in [
          FavoritePreferences.readLaterFolder.key,
          FavoritePreferences.quickFavorite.key,
          FavoritePreferences.followUpdatesFolder.key,
        ]) {
          if (draft[key] == before) {
            draft[key] = after;
            if (key == FavoritePreferences.followUpdatesFolder.key) {
              followChanged = true;
            }
          }
        }
      }),
      () => followChanged,
    );
  }

  List<FavoriteItem> searchInFolder(String folder, String keyword) =>
      _repository.searchInFolder(folder, keyword);

  List<FavoriteItem> search(String keyword) =>
      _repository.search(folderNames, keyword);

  void _editTags(String id, String folder, List<String> tags) {
    _repository.editTags(folder, id, tags);
    _notify();
  }
}

Future<List<FavoriteItem>> _getFolderComicsAsync(String folder, String dbPath) {
  return Isolate.run(() {
    var db = sqlite3.open(dbPath, mode: OpenMode.readOnly);
    try {
      return FavoritesRepository(db).getFolderComics(folder);
    } finally {
      db.close();
    }
  });
}

Future<List<FavoriteItem>> _getAllComicsAsync(
  List<String> folders,
  String dbPath,
) {
  return Isolate.run(() {
    var db = sqlite3.open(dbPath, mode: OpenMode.readOnly);
    try {
      return FavoritesRepository(db).getAllComics(folders);
    } finally {
      db.close();
    }
  });
}

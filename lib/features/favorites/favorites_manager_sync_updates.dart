part of 'favorites_manager.dart';

extension LocalFavoritesManagerSyncUpdates on LocalFavoritesManager {
  Future<void> fromJson(String json) => _mutate(() => _fromJson(json));

  Future<bool> prepareTableForFollowUpdates(
    String table, {
    bool clearData = true,
    int? generation,
    bool Function()? isCurrent,
  }) => _mutate(() {
    if (generation != null) _checkSourceGeneration(generation);
    if (isCurrent?.call() == false) return false;
    _prepareTableForFollowUpdates(table, clearData);
    return true;
  });

  Future<void> updateUpdateTime(
    String folder,
    String id,
    ComicType type,
    String updateTime,
  ) => _mutate(() => _updateUpdateTime(folder, id, type, updateTime));

  Future<void> updateCheckTime(String folder, String id, ComicType type) =>
      _mutate(() => _updateCheckTime(folder, id, type));

  Future<void> setFollowUpdatesFolder(
    String? folder, {
    required int generation,
  }) => _mutate(() async {
    _checkSourceGeneration(generation);
    if (folder != null && !existsFolder(folder)) {
      throw StateError('Favorite folder no longer exists');
    }
    await _finishFolderMutation(
      () => appdata.updateSettings((draft) {
        _checkSourceGeneration(generation);
        if (folder != null && !existsFolder(folder)) {
          throw StateError('Favorite folder no longer exists');
        }
        draft[FavoritePreferences.followUpdatesFolder.key] = folder;
      }),
      () => true,
      commitState: PersistenceCommitState.unknown,
    );
  });

  /// Recheck a stale preview at the settings queue head. A newer selection or
  /// a folder restored while admission was blocked must remain untouched.
  Future<void> clearMissingFollowUpdatesFolder(
    String expected, {
    required int generation,
  }) => _mutate(() async {
    _checkSourceGeneration(generation);
    var changed = false;
    await _finishFolderMutation(
      () => appdata.updateSettings((draft) {
        _checkSourceGeneration(generation);
        if (draft[FavoritePreferences.followUpdatesFolder.key] == expected &&
            !existsFolder(expected)) {
          draft[FavoritePreferences.followUpdatesFolder.key] = null;
          changed = true;
        }
      }),
      () => changed,
      commitState: PersistenceCommitState.unknown,
    );
  });

  String? get readLaterFolder => _readLater.folder;

  List<FavoriteItem> getReadLaterComics({int? limit}) =>
      _readLater.comics(limit: limit);

  void refreshUpdateIds() => _updates.refresh();

  void _syncFollowUpdatesIfAffected(Iterable<String> folders) {
    var folder = GlobalPreferenceStore(
      appdata.settings,
    ).read(FavoritePreferences.followUpdatesFolder);
    if (folder == null || !folders.contains(folder)) {
      return;
    }
    refreshUpdateIds();
    _notifyFollowUpdatesChanged();
  }

  void _onRead(String id, ComicType type) {
    final movement = GlobalPreferenceStore(
      appdata.settings,
    ).read(FavoritePreferences.moveFavoriteAfterRead);
    if (movement == "none") {
      _markAsRead(id, type);
      return;
    }
    var followUpdatesFolder = GlobalPreferenceStore(
      appdata.settings,
    ).read(FavoritePreferences.followUpdatesFolder);
    final changed = _repository.recordRead(
      folderNames.where((folder) => folder != readLaterFolder),
      id,
      type.value,
      time: DateTime.now()
          .toIso8601String()
          .replaceFirst('T', ' ')
          .substring(0, 19),
      movement: movement,
      trackingFolder: followUpdatesFolder,
    );
    _publishFavoriteChanges([
      if (changed.contains(followUpdatesFolder)) ...[
        () => _updates.recordCommittedRead(id, type.value),
        _notifyFollowUpdatesChanged,
      ],
      _notify,
    ]);
  }

  void _updateInfo(String folder, FavoriteItem comic, [bool notify = true]) {
    _commitFavoriteTransaction(() => _repository.updateInfo(folder, comic));
    if (notify) {
      try {
        _notify();
      } catch (error, stack) {
        _throwCommittedFailure(error, stack);
      }
    }
  }

  NetworkFavoriteImportCommit _importNetworkFavorites(
    String folder,
    String source,
    String folderId,
    List<FavoriteItem> items, {
    required bool oldToNew,
  }) {
    final added = commitNetworkFavorites(
      _repository,
      folder: folder,
      source: source,
      folderId: folderId,
      items: items,
      append:
          GlobalPreferenceStore(
            appdata.settings,
          ).read(FavoritePreferences.newFavoriteAddTo) ==
          'end',
      oldToNew: oldToNew,
      translateTags: _translateTags,
    );
    return NetworkFavoriteImportCommit(
      folder,
      added,
      owner: this,
      generation: _connectionGeneration,
    );
  }

  void _fromJson(String json) {
    final (folder, comics) = importFavoriteFolder(
      json,
      _repository,
      append:
          GlobalPreferenceStore(
            appdata.settings,
          ).read(FavoritePreferences.newFavoriteAddTo) ==
          'end',
      translateTags: _translateTags,
    );
    _publishFavoriteChanges([
      () => refreshImportedFavorites({folder: comics}),
      () => _syncFollowUpdatesIfAffected([folder]),
      _notify,
    ]);
  }

  void _prepareTableForFollowUpdates(String table, [bool clearData = true]) {
    _repository.prepareForFollowUpdates(table, clearData: clearData);
    if (GlobalPreferenceStore(
          appdata.settings,
        ).read(FavoritePreferences.followUpdatesFolder) ==
        table) {
      refreshUpdateIds();
    }
  }

  void _updateUpdateTime(
    String folder,
    String id,
    ComicType type,
    String updateTime,
  ) {
    final hasNewUpdate = _repository.updateUpdateTime(
      folder,
      id,
      type.value,
      updateTime,
      DateTime.now().millisecondsSinceEpoch,
    );
    _updates.recordCommittedUpdate(folder, id, type.value, hasNewUpdate);
  }

  void _updateCheckTime(String folder, String id, ComicType type) =>
      _repository.updateCheckTime(
        folder,
        id,
        type.value,
        DateTime.now().millisecondsSinceEpoch,
      );

  void _markAsRead(String id, ComicType type, {bool notify = true}) {
    var folder = GlobalPreferenceStore(
      appdata.settings,
    ).read(FavoritePreferences.followUpdatesFolder);
    if (folder == null || !existsFolder(folder)) {
      return;
    }
    _repository.markAsRead(folder, id, type.value);
    if (notify) {
      _publishFavoriteChanges([
        () => _updates.recordCommittedRead(id, type.value),
        _notifyFollowUpdatesChanged,
        _notify,
      ]);
    } else {
      _updates.recordCommittedRead(id, type.value);
    }
  }
}

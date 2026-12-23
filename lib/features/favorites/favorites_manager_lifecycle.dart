part of 'favorites_manager.dart';

extension LocalFavoritesManagerLifecycle on LocalFavoritesManager {
  /// Reconcile external additions before any import completion notifications.
  void refreshImportedFavorites(Map<String, List<FavoriteItem>> folders) {
    for (final folder in folders.keys) {
      counts[folder] = count(folder);
    }
    _refreshIdentityCounts(
      folders.values
          .expand((items) => items)
          .map((item) => (item.id, item.type.value)),
    );
    refreshUpdateIds();
  }

  void notifyImportedFavorites(Iterable<String> folders) {
    _publishFavoriteChanges([
      () => _syncFollowUpdatesIfAffected(folders),
      _notify,
    ]);
  }

  Future<void> init({void Function(void Function())? publishChange}) =>
      AppDataOperations.instance.access(
        () => _initializeAfterTransitions(
          '${App.dataPath}/local_favorite.db',
          publishChange: publishChange,
        ),
      );

  Future<void> _initializeAfterTransitions(
    String path, {
    void Function(void Function())? publishChange,
  }) {
    final clearing = _clearing;
    if (clearing != null) {
      if (path != _dbPath) {
        return Future.error(
          StateError('Favorites is clearing a different data path'),
        );
      }
      return clearing;
    }
    final closing = _closing;
    if (closing != null) {
      return closing.then(
        (_) => _initializeAfterTransitions(path, publishChange: publishChange),
      );
    }
    return _startInitialization(path, publishChange: publishChange);
  }

  Future<void> _startInitialization(
    String path, {
    void Function(void Function())? publishChange,
    bool retryPendingSettings = true,
  }) {
    final existing = _initialization;
    if (existing != null) {
      if (_dbPath != path) {
        return Future.error(
          StateError('Close favorites before changing its data path'),
        );
      }
      return existing;
    }
    final attempt = Completer<void>();
    _initialization = attempt.future;
    _dbPath = path;
    final generation = ++_connectionGeneration;
    Future<void>.sync(
      () => _initialize(
        path,
        generation,
        publishChange: publishChange,
        retryPendingSettings: retryPendingSettings,
      ),
    ).then(
      (_) {
        if (generation != _connectionGeneration) {
          attempt.completeError(
            StateError('Favorites initialization was closed'),
          );
        } else {
          attempt.complete();
        }
      },
      onError: (Object error, StackTrace stack) {
        if (identical(_initialization, attempt.future)) {
          _initialization = null;
        }
        attempt.completeError(error, stack);
      },
    );
    return attempt.future;
  }

  void _checkInitialization(int generation) {
    if (_connectionGeneration != generation) {
      throw StateError('Favorites initialization was closed');
    }
  }

  Future<void> _initialize(
    String path,
    int generation, {
    void Function(void Function())? publishChange,
    bool retryPendingSettings = true,
  }) async {
    Database? database;
    var published = false;
    try {
      if (App.isInitialized) await appdata.ensureInit();
      _checkInitialization(generation);
      final databaseExisted = File(path).existsSync();
      database = openSqliteDatabase(path);
      final repository = FavoritesRepository(database);
      if (databaseExisted && repository.needsHierarchyMigration) {
        final backup = await File(
          path,
        ).parent.createTemp('.favorite_hierarchy_backup_');
        await createSqliteSnapshot(path, '${backup.path}/local_favorite.db');
        _checkInitialization(generation);
      }
      repository.initializeMetadata();
      repository.initializeHierarchy();
      final folders = repository.folderNames();
      repository.migrateTranslatedTags(folders, _translateTags);
      if (!databaseExisted && folders.isEmpty) {
        repository.createFolder(LocalFavoritesManager.trackingFolderName);
        folders.add(LocalFavoritesManager.trackingFolderName);
      }
      void prepareTracking(Object? folder) {
        if (folder is String && repository.folderNames().contains(folder)) {
          repository.prepareForFollowUpdates(folder, clearData: false);
        }
      }

      prepareTracking(
        appdata.settings[FavoritePreferences.followUpdatesFolder.key],
      );
      if (!databaseExisted) {
        prepareTracking(LocalFavoritesManager.trackingFolderName);
      }
      _checkInitialization(generation);
      _database = database;
      published = true;
      _isClosed = false;
      _identityIndex.clear();
      counts = {};
      final retryingWrite =
          retryPendingSettings && _pendingSettingsRepairs.contains(path);
      var changed = false;
      try {
        while (true) {
          final unprepared = await appdata.updateSettings(
            (draft) {
              _checkInitialization(generation);
              final available = repository.folderNames();
              String? resolve(Object? value) =>
                  value is String && available.contains(value)
                  ? value
                  : !databaseExisted &&
                        available.contains(
                          LocalFavoritesManager.trackingFolderName,
                        )
                  ? LocalFavoritesManager.trackingFolderName
                  : null;
              final tracking = resolve(
                draft[FavoritePreferences.followUpdatesFolder.key],
              );
              final quick = resolve(
                draft[FavoritePreferences.quickFavorite.key],
              );
              // A preceding queued edit may select another valid folder. Prepare
              // its schema outside the draft before publishing any repaired value.
              if (tracking != null &&
                  !repository.isPreparedForFollowUpdates(tracking)) {
                return tracking;
              }
              changed =
                  draft[FavoritePreferences.followUpdatesFolder.key] !=
                      tracking ||
                  draft[FavoritePreferences.quickFavorite.key] != quick;
              if (draft[FavoritePreferences.followUpdatesFolder.key] !=
                  tracking) {
                draft[FavoritePreferences.followUpdatesFolder.key] = tracking;
              }
              if (draft[FavoritePreferences.quickFavorite.key] != quick) {
                draft[FavoritePreferences.quickFavorite.key] = quick;
              }
              return null;
            },
            sync: false,
            persistIfUnchanged: false,
          );
          _checkInitialization(generation);
          if (unprepared == null) break;
          prepareTracking(unprepared);
        }
        if (retryingWrite && !changed) await appdata.saveData(false);
        if (changed || retryingWrite) _pendingSettingsRepairs.remove(path);
      } catch (_) {
        _pendingSettingsRepairs.add(path);
        rethrow;
      }
      _checkInitialization(generation);
      await _initCounts(publishChange: publishChange);
    } catch (_) {
      if (!published) {
        database?.close();
      } else if (identical(_database, database)) {
        close();
      }
      rethrow;
    }
  }

  Future<void> _initCounts({
    void Function(void Function())? publishChange,
  }) async {
    for (var folder in folderNames) {
      counts[folder] = count(folder);
    }
    refreshUpdateIds();
    await _refreshHashedIds(publishChange: publishChange);
  }

  Future<void> refreshHashedIds() => _refreshHashedIds();

  Future<void> _refreshHashedIds({
    void Function(void Function())? publishChange,
  }) {
    late Future<void> refresh;
    refresh = _mutate(() async {
      final folders = folderNames;
      final generation = _identityIndex.beginRefresh();
      try {
        if (folders.isEmpty) {
          _identityIndex.completeRefresh(generation, {});
          return;
        }
        final value = await _startRead((path) => _initHashedIds(folders, path));
        if (_isClosed || !_identityIndex.completeRefresh(generation, value)) {
          return;
        }
        if (publishChange == null) {
          _notify();
        } else {
          AppDataOperations.instance.publish(() => publishChange(_notify));
        }
      } catch (_) {
        _identityIndex.failRefresh(generation);
        rethrow;
      }
    });
    refresh.then<void>(
      (_) {},
      onError: (Object error, StackTrace stack) {
        if (!_isClosed && identical(_hashedIdsRefresh, refresh)) {
          Log.error('LocalFavoritesManager', error, stack);
        }
      },
    );
    _hashedIdsRefresh = refresh;
    return refresh;
  }

  @visibleForTesting
  Future<void> debugWaitForHashedIdsRefresh() async {
    // Initialization may still be queued behind settings before starting its
    // identity read. Do not accidentally await the previous connection's read.
    await _initialization;
    await _hashedIdsRefresh;
  }

  void _refreshIdentityCounts(Iterable<(String, int)> identities) {
    final requested = identities.toSet();
    final counts = _repository.referenceCounts(folderNames, requested);
    for (final identity in requested) {
      _identityIndex.setCount(identity, counts[identity] ?? 0);
    }
  }

  Future<void> clearAll() {
    final existing = _clearRequest;
    if (existing != null) return existing;
    if (_database == null || _isClosed) {
      return Future.error(StateError('Favorites database is closed'));
    }
    final path = _dbPath;
    final attempt = Completer<void>();
    _clearRequest = attempt.future;
    AppDataOperations.instance
        .run(() async {
          if (_dbPath != path) {
            throw StateError('Favorites clear belongs to another data path');
          }
          _clearing = attempt.future;
          await _clearDatabase(path);
        })
        .then(
          (_) {
            _clearing = null;
            _clearRequest = null;
            attempt.complete();
          },
          onError: (Object error, StackTrace stack) {
            _clearing = null;
            _clearRequest = null;
            attempt.completeError(error, stack);
          },
        );
    return attempt.future;
  }

  Future<void> _clearDatabase(String path) async {
    final previousTracking =
        appdata.settings[FavoritePreferences.followUpdatesFolder.key];
    final previousQuick =
        appdata.settings[FavoritePreferences.quickFavorite.key];
    await _closeAndWait();
    Directory? backupDirectory;
    FileReplacement? replacement;
    var prepared = false;
    try {
      backupDirectory = File(path).parent.createTempSync('.favorite_clear_');
      replacement = FileReplacement(
        path,
        '${backupDirectory.path}/local_favorite.db',
      );
      replacement.backup();
      prepared = true;
      await _startInitialization(path);
    } catch (error, stack) {
      final failures = <({Object error, StackTrace stackTrace})>[];
      Future<bool> recover(FutureOr<void> Function() action) async {
        try {
          await action();
          return true;
        } catch (error, stack) {
          failures.add((error: error, stackTrace: stack));
          return false;
        }
      }

      final closed = await recover(_closeAndWait);
      final restored =
          closed && (!prepared || await recover(() => replacement!.restore()));
      await recover(
        () => appdata.restoreSettingsFields({
          FavoritePreferences.followUpdatesFolder.key: previousTracking,
          FavoritePreferences.quickFavorite.key: previousQuick,
        }, persist: false),
      );
      if (restored) {
        // An unavailable settings file must not prevent reopening the restored
        // database. The separate flush below still reports durability failure.
        await recover(
          () => _startInitialization(path, retryPendingSettings: false),
        );
      }
      if (await recover(() => appdata.saveData(false))) {
        _pendingSettingsRepairs.remove(path);
      } else {
        _pendingSettingsRepairs.add(path);
      }
      // An unsuccessful restore must retain its backup for manual recovery.
      if (replacement == null || !replacement.backupFile.existsSync()) {
        await recover(() => _removeClearBackupDirectory(backupDirectory));
      }
      if (failures.isNotEmpty) {
        Error.throwWithStackTrace(
          PersistenceFailure(
            commitState: PersistenceCommitState.unknown,
            cause: error,
            stackTrace: stack,
            cleanupFailures: failures,
          ),
          stack,
        );
      }
      Error.throwWithStackTrace(error, stack);
    }
    final failures = <({Object error, StackTrace stackTrace})>[];
    try {
      replacement.commit();
    } catch (error, stack) {
      failures.add((error: error, stackTrace: stack));
    }
    try {
      _removeClearBackupDirectory(backupDirectory);
    } catch (error, stack) {
      failures.add((error: error, stackTrace: stack));
    }
    if (failures.isNotEmpty) {
      // Clearing succeeded; cleanup failures must not roll back the new DB.
      Error.throwWithStackTrace(
        PersistenceFailure(
          commitState: PersistenceCommitState.committed,
          cause: failures.first.error,
          stackTrace: failures.first.stackTrace,
          cleanupFailures: failures.skip(1),
        ),
        failures.first.stackTrace,
      );
    }
  }

  void _removeClearBackupDirectory(Directory? directory) {
    if (directory == null || !directory.existsSync()) return;
    directory.deleteSync();
  }

  /// Freeze new accesses and wait for accepted reads/writes before closing.
  Future<void> closeAndWait() =>
      AppDataOperations.instance.run(() => _closeAfterClear());

  Future<void> _closeAfterClear() {
    final clearing = _clearing;
    if (clearing != null) {
      return clearing.then(
        (_) => _closeAndWait(),
        onError: (Object error, StackTrace stack) => _closeAndWait(),
      );
    }
    return _closeAndWait();
  }

  Future<void> _closeAndWait() {
    final existing = _closing;
    if (existing != null) return existing;
    close();
    late Future<void> closing;
    closing = Future.wait(List<Future<void>>.of(_pendingReads))
        .then<void>((_) {})
        .whenComplete(() {
          if (identical(_closing, closing)) _closing = null;
        });
    _closing = closing;
    return closing;
  }

  void close() => AppDataOperations.instance.accessSync(_closeImmediately);

  void _closeImmediately() {
    _connectionGeneration++;
    _initialization = null;
    _isClosed = true;
    _identityIndex.clear();
    _updates.clear();
    counts.clear();
    final database = _database;
    _database = null;
    database?.close();
  }
}

Future<Map<(String, int), int>> _initHashedIds(
  List<String> folders,
  String dbPath,
) {
  return Isolate.run(() {
    var db = sqlite3.open(dbPath, mode: OpenMode.readOnly);
    try {
      var identities = <(String, int), int>{};
      for (var folder in folders) {
        for (final (id, type) in FavoritesRepository(db).identities(folder)) {
          final identity = (id, type);
          identities[identity] = (identities[identity] ?? 0) + 1;
        }
      }
      return identities;
    } finally {
      db.close();
    }
  });
}

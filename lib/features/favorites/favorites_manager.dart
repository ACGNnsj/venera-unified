import 'package:venera_unified/foundation/operation_failure.dart';
import 'package:venera_unified/foundation/global_preference_store.dart';
import 'package:venera_unified/foundation/application_preferences.dart';
import 'network_favorite_import.dart';
import 'favorite_folder_import.dart';
import 'favorite_folder_name.dart';
import 'favorite_updates_service.dart';
import 'read_later_service.dart';
import 'package:venera_unified/foundation/app_data_operations.dart';
import 'package:venera_unified/foundation/persistence_failure.dart';
import 'package:venera_unified/foundation/sqlite_transaction.dart';
import 'favorite_identity_index.dart';
import 'package:venera_unified/foundation/file_replacement.dart';
import 'favorites_repository.dart';
import 'favorite_models.dart';
import 'favorite_folder.dart';
import 'package:venera_unified/foundation/sqlite_snapshot.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:venera_unified/foundation/appdata.dart';
import 'favorite_cover_cache.dart';
import 'package:venera_unified/foundation/log.dart';
import 'package:venera_unified/foundation/sqlite_connection.dart';
import 'dart:io';

import 'package:venera_unified/foundation/app.dart';
import 'package:venera_unified/features/comic_source/comic_source_api.dart';
import 'package:venera_unified/foundation/comic_type.dart';
import 'package:venera_unified/foundation/favorites_store_contract.dart';
part 'favorites_manager_lifecycle.dart';
part 'favorites_manager_mutations.dart';
part 'favorites_manager_sync_updates.dart';

typedef FollowUpdatesChangeListener = void Function();

FollowUpdatesChangeListener? _followUpdatesChangeListener;

void registerFollowUpdatesChangeListener(
  FollowUpdatesChangeListener? listener,
) {
  _followUpdatesChangeListener = listener;
}

void _notifyFollowUpdatesChanged() {
  AppDataOperations.instance.publish(
    () => _followUpdatesChangeListener?.call(),
  );
}

class LocalFavoritesManager with ChangeNotifier implements FavoritesStore {
  factory LocalFavoritesManager() => _cache ??= LocalFavoritesManager._create();

  LocalFavoritesManager._create();

  /// An independently owned store; it does not replace the default application store.
  factory LocalFavoritesManager.independent() =>
      LocalFavoritesManager._create();

  Future<void>? _mutationTail;

  /// Acquire global admission before joining this owner's local mutation queue.
  /// Paths and connection generations belong to admission, never late execution.
  Future<T> _mutate<T>(FutureOr<T> Function() action) =>
      AppDataOperations.instance.access(() {
        if (_database == null || _isClosed) {
          throw StateError('Favorites database is closed');
        }
        final generation = _connectionGeneration;
        final path = _dbPath;
        final result = Completer<T>();
        void execute() {
          Future<T>.sync(() {
            if (generation != _connectionGeneration ||
                path != _dbPath ||
                _isClosed) {
              throw StateError(
                'Favorites mutation belongs to a closed connection',
              );
            }
            return action();
          }).then(result.complete, onError: result.completeError);
        }

        final previous = _mutationTail;
        late Future<void> settled;
        settled = result.future
            .then<void>((_) {}, onError: (Object error, StackTrace stack) {})
            .whenComplete(() {
              if (identical(_mutationTail, settled)) _mutationTail = null;
            });
        _mutationTail = settled;
        if (previous == null) {
          execute();
        } else {
          previous.then((_) => execute());
        }
        return result.future;
      });

  Future<void> updateOrder(List<String> folders) {
    final captured = List<String>.of(folders);
    return _mutate(() => _updateOrder(captured));
  }

  @override
  Future<String> createFolder(
    String name, [
    bool renameWhenInvalidName = false,
  ]) => _mutate(() => _createFolder(name, renameWhenInvalidName));

  Future<bool> addComic(
    String folder,
    FavoriteItem comic, [
    int? order,
    String? updateTime,
  ]) {
    final captured = comic.detached();
    return _mutate(() => _addComic(folder, captured, order, updateTime));
  }

  /// One accepted selection commits atomically, then publishes its exact result.
  Future<int> addComics(String folder, Iterable<FavoriteItem> comics) {
    final captured = comics.map((comic) => comic.detached()).toList();
    return _mutate(() {
      final added = _commitFavoriteTransaction(
        () => runSqliteTransaction(_db, () {
          if (!existsFolder(folder)) {
            throw StateError('Favorite folder no longer exists');
          }
          final append =
              GlobalPreferenceStore(
                appdata.settings,
              ).read(FavoritePreferences.newFavoriteAddTo) ==
              'end';
          return [
            for (final comic in captured)
              if (_repository.addComic(
                folder,
                comic,
                translatedTags: _translateTags(comic.tags),
                append: append,
              ))
                comic,
          ];
        }),
      );
      if (added.isNotEmpty) {
        _publishCommittedFavorites([
          folder,
        ], added.map((comic) => (comic.id, comic.type.value)));
      }
      return added.length;
    });
  }

  /// Borrow this connection's path while holding its mutation queue. The
  /// callback commits an addition in a coordinated SQLite transaction and
  /// returns its exact identity; caches and notifications are published here.
  @override
  Future<void> addComicWithStorage(
    String folder,
    List<String> tags,
    FavoriteItem Function(
      String databasePath,
      String translatedTags,
      bool append,
    )
    commit,
  ) {
    final capturedTags = List<String>.of(tags);
    return _mutate(() {
      if (!existsFolder(folder)) {
        throw const FormatException('Favorite folder no longer exists');
      }
      final comic = commit(
        _dbPath,
        _translateTags(capturedTags),
        GlobalPreferenceStore(
              appdata.settings,
            ).read(FavoritePreferences.newFavoriteAddTo) ==
            'end',
      );
      // Read the committed count; do not increment a possibly stale cache after
      // a transaction that also changed another database.
      _publishCommittedFavorites([folder], [(comic.id, comic.type.value)]);
    });
  }

  Future<void> deleteFolder(String name) => _mutate(() => _deleteFolder(name));

  Future<void> transferFavorites(
    String source,
    Iterable<String> targets,
    List<FavoriteItem> items, {
    required bool move,
  }) {
    final destinations = targets
        .where((folder) => folder != source)
        .toSet()
        .toList();
    final identities = items.map((item) => (item.id, item.type.value)).toList();
    return _mutate(() {
      if (destinations.isEmpty || identities.isEmpty) return;
      _commitFavoriteTransaction(
        () => _repository.transferToFolders(
          source,
          destinations,
          identities,
          move: move,
        ),
      );
      _publishCommittedFavorites([source, ...destinations], identities);
    });
  }

  Future<void> deleteComicWithId(String folder, String id, ComicType type) =>
      _mutate(() => _deleteComicWithId(folder, id, type));

  Future<void> batchDeleteComics(String folder, List<FavoriteItem> comics) {
    final captured = comics.map((item) => item.detached()).toList();
    return _mutate(() => _batchDeleteComics(folder, captured));
  }

  Future<void> reorder(List<FavoriteItem> newFolder, String folder) {
    final captured = newFolder.map((item) => item.detached()).toList();
    return _mutate(() => _reorder(captured, folder));
  }

  Future<void> rename(String before, String after) =>
      _mutate(() => _rename(before, after));

  Future<void> onRead(
    String id,
    ComicType type, {
    int? generation,
    void Function()? checkActive,
  }) => _mutate(() {
    if (generation != null) _checkSourceGeneration(generation);
    checkActive?.call();
    _onRead(id, type);
  });

  @override
  int get connectionGeneration => _connectionGeneration;

  void _checkSourceGeneration(int generation) {
    if (generation != _connectionGeneration) {
      throw StateError(
        'Favorite source response belongs to a replaced database',
      );
    }
  }

  Future<void> updateInfo(
    String folder,
    FavoriteItem comic, {
    required int generation,
    void Function()? checkActive,
  }) {
    final captured = comic.detached();
    return _mutate(() {
      _checkSourceGeneration(generation);
      checkActive?.call();
      _updateInfo(folder, captured);
    });
  }

  Future<bool> applyFollowUpdate(
    String folder,
    FavoriteItem comic,
    String? updateTime, {
    required int generation,
    required void Function() checkActive,
    int? chapterCount,
  }) {
    final captured = comic.detached();
    return _mutate(() {
      _checkSourceGeneration(generation);
      checkActive();
      final updated = _repository.applyFollowUpdate(
        folder,
        captured,
        updateTime,
        DateTime.now().millisecondsSinceEpoch,
        chapterCount: chapterCount,
      );
      if (updated) {
        _updates.recordCommittedUpdate(
          folder,
          captured.id,
          captured.type.value,
          true,
        );
      }
      return updated;
    });
  }

  Future<NetworkFavoriteImportCommit> importNetworkFavorites(
    String folder,
    String source,
    String folderId,
    List<FavoriteItem> items, {
    required bool oldToNew,
    void Function()? checkActive,
    int? generation,
  }) {
    final captured = items.map((item) => item.detached()).toList();
    return _mutate(() {
      if (generation != null) _checkSourceGeneration(generation);
      checkActive?.call();
      return _importNetworkFavorites(
        folder,
        source,
        folderId,
        captured,
        oldToNew: oldToNew,
      );
    });
  }

  Future<void> markAsRead(String id, ComicType type, {bool notify = true}) =>
      _mutate(() => _markAsRead(id, type, notify: notify));

  /// The confirmation owns a folder and immutable identities. A later tracking
  /// selection must not redirect these writes to a different folder.
  Future<void> markAllAsRead(String folder, List<FavoriteItem> comics) {
    final identities = comics
        .map((comic) => (comic.id, comic.type.value))
        .toList();
    return _mutate(() async {
      _commitFavoriteTransaction(
        () => _repository.markComicsAsRead(folder, identities),
      );
      await _finishFolderMutation(() => appdata.saveData(), () => false);
    });
  }

  @override
  void notifyListeners() =>
      AppDataOperations.instance.publish(super.notifyListeners);

  void _notify() => notifyListeners();

  static LocalFavoritesManager? _cache;

  static LocalFavoritesManager? get cache => _cache;

  Database? _database;

  Database get _db =>
      _database ?? (throw StateError('Favorites database is closed'));

  Future<void>? _initialization;

  Future<void>? _closing;

  Future<void>? _clearing;

  Future<void>? _clearRequest;

  final _pendingReads = <Future<void>>{};

  int _connectionGeneration = 0;

  FavoritesRepository get _repository => FavoritesRepository(_db);

  late String _dbPath;

  @override
  String get databasePath {
    if (_database == null || _isClosed) {
      throw StateError('Favorites database is closed');
    }
    return _dbPath;
  }

  Map<String, int> counts = {};

  final _identityIndex = FavoriteIdentityIndex();

  late final _updates = FavoriteUpdatesService(
    repository: () => _repository,
    folder: () => GlobalPreferenceStore(
      appdata.settings,
    ).read(FavoritePreferences.followUpdatesFolder),
  );

  Future<void>? _hashedIdsRefresh;

  final _pendingSettingsRepairs = <String>{};

  bool _isClosed = true;

  int get totalComics {
    return _identityIndex.length;
  }

  int folderComics(String folder) {
    return counts[folder] ?? 0;
  }

  static const String trackingFolderName = "追更";

  late final _readLater = ReadLaterService(
    repository: () => _repository,
    configuredFolder: () => GlobalPreferenceStore(
      appdata.settings,
    ).read(FavoritePreferences.readLaterFolder),
    translateTags: _translateTags,
  );

  @override
  bool isInReadLater(String id, ComicType type) =>
      _readLater.contains(id, type);

  @override
  Future<void> setReadLater(
    FavoriteItem comic, {
    required bool included,
    required String folderName,
  }) {
    final captured = comic.detached();
    // This short compound operation changes SQL and its settings reference.
    // Acquire exclusion before the local queue; no network work occurs here.
    return AppDataOperations.instance.run(
      () => _mutate(() async {
        final generation = _connectionGeneration;
        late ReadLaterCommit commit;
        try {
          commit = _readLater.set(
            captured,
            included: included,
            folderName: folderName,
          );
        } on SqliteTransactionRollbackError catch (error, stack) {
          Error.throwWithStackTrace(
            PersistenceFailure(
              commitState: PersistenceCommitState.unknown,
              cause: error.operationError,
              stackTrace: error.operationStack,
              cleanupFailures: [
                (error: error.rollbackError, stackTrace: error.rollbackStack),
              ],
            ),
            stack,
          );
        }
        final failures = <({Object error, StackTrace stackTrace})>[];
        try {
          await appdata.updateSettings((draft) {
            _checkSourceGeneration(generation);
            if (commit.created) {
              draft[FavoritePreferences.readLaterFolder.key] = commit.folder;
            }
          });
        } catch (error, stack) {
          failures.add((error: error, stackTrace: stack));
        }
        try {
          final folder = commit.folder;
          if (folder != null && (commit.created || commit.added)) {
            _publishCommittedFavorites(
              [folder],
              [(captured.id, captured.type.value)],
            );
          } else if (folder != null && commit.removed) {
            _applyDeletedComics({
              folder: [(captured.id, captured.type.value)],
            });
          }
        } catch (error, stack) {
          failures.add((error: error, stackTrace: stack));
        }
        if (failures.isNotEmpty) {
          if (failures.length == 1) {
            _throwCommittedFailure(
              failures.single.error,
              failures.single.stackTrace,
            );
          }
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
      }),
    );
  }

  @override
  List<String> get folderNames => _repository.folderNames();

  FavoriteFolderTree get folderTree => _repository.folderTree();

  List<FavoriteItem> getFolderComics(
    String folder, {
    int? limit,
    int offset = 0,
  }) => _repository.getFolderComics(folder, limit: limit, offset: offset);

  /// Start a new isolate to get the comics in the folder
  Future<List<FavoriteItem>> getFolderComicsAsync(String folder) {
    return _runRead((path) => _getFolderComicsAsync(folder, path));
  }

  List<FavoriteItem> getAllComics() => _repository.getAllComics(folderNames);

  /// Start a new isolate to get all the comics
  Future<List<FavoriteItem>> getAllComicsAsync() {
    return _runRead((path) => _getAllComicsAsync(folderNames, path));
  }

  @override
  bool existsFolder(String name) {
    return folderNames.contains(name);
  }

  (String?, String?) findLinked(String folder) =>
      _repository.findLinked(folder);

  T _commitFavoriteTransaction<T>(T Function() commit) {
    try {
      return commit();
    } on SqliteTransactionRollbackError catch (error, stack) {
      Error.throwWithStackTrace(
        PersistenceFailure(
          commitState: PersistenceCommitState.unknown,
          cause: error.operationError,
          stackTrace: error.operationStack,
          cleanupFailures: [
            (error: error.rollbackError, stackTrace: error.rollbackStack),
          ],
        ),
        stack,
      );
    } catch (error, stack) {
      Error.throwWithStackTrace(
        PersistenceFailure(
          commitState: PersistenceCommitState.notCommitted,
          cause: error,
          stackTrace: stack,
        ),
        stack,
      );
    }
  }

  Never _throwCommittedFailure(Object error, StackTrace stack) {
    if (error is PersistenceFailure &&
        error.commitState == PersistenceCommitState.committed) {
      Error.throwWithStackTrace(error, stack);
    }
    Error.throwWithStackTrace(
      PersistenceFailure(
        commitState: PersistenceCommitState.committed,
        cause: error,
        stackTrace: stack,
      ),
      stack,
    );
  }

  void _publishCommittedFavorites(
    Iterable<String> folders,
    Iterable<(String, int)> identities,
  ) {
    final affected = folders.toSet();
    _publishFavoriteChanges([
      for (final folder in affected) () => counts[folder] = count(folder),
      () => _refreshIdentityCounts(identities),
      () => _syncFollowUpdatesIfAffected(affected),
      notifyListeners,
    ]);
  }

  /// A committed write is not undone by an observer failure. Attempt each
  /// independent publication and preserve all failures for the original owner.
  void _publishFavoriteChanges(
    Iterable<void Function()> actions, {
    Iterable<({Object error, StackTrace stackTrace})> priorFailures = const [],
    PersistenceCommitState commitState = PersistenceCommitState.committed,
  }) {
    final failures = [...priorFailures];
    for (final action in actions) {
      try {
        action();
      } catch (error, stack) {
        failures.add((error: error, stackTrace: stack));
      }
    }

    if (failures.isNotEmpty) {
      final first = failures.first;
      Error.throwWithStackTrace(
        PersistenceFailure(
          commitState: commitState,
          cause: first.error,
          stackTrace: first.stackTrace,
          cleanupFailures: failures.skip(1),
        ),
        first.stackTrace,
      );
    }
  }

  /// SQL may already be committed. Publish the resulting state even if the
  /// settings draft cannot persist, retaining the outcome and all failures.
  Future<void> _finishFolderMutation(
    Future<void> Function() saveSettings,
    bool Function() followChanged, {
    PersistenceCommitState commitState = PersistenceCommitState.committed,
  }) async {
    final failures = <({Object error, StackTrace stackTrace})>[];
    try {
      await saveSettings();
    } catch (error, stack) {
      failures.add((error: error, stackTrace: stack));
    }
    _publishFavoriteChanges(
      [
        refreshUpdateIds,
        () {
          if (followChanged()) _notifyFollowUpdatesChanged();
        },
        notifyListeners,
      ],
      priorFailures: failures,
      commitState: commitState,
    );
  }

  /// Publish deletions committed by a coordinated database transaction.
  @override
  void refreshDeletedFavorites(Map<String, List<(String, int)>> removed) =>
      _applyDeletedComics(removed);

  bool isExist(String id, ComicType type) {
    return _identityIndex.contains(id, type.value);
  }

  bool hasNewUpdate(String id, ComicType type) =>
      _updates.contains(id, type.value);

  String folderToJson(String folder) {
    return jsonEncode({
      "info": "Generated by Venera Unified",
      "name": folder,
      "comics": _repository
          .exportComics(folder)
          .map((item) => item.toJson())
          .toList(),
    });
  }

  /// Retryable publication of an already committed import; never writes SQL.
  Future<void> publishNetworkFavoriteImport(
    NetworkFavoriteImportCommit result,
  ) => _mutate(() {
    // Reopening rebuilds the current cache. An old receipt has no authority to
    // publish into that connection, even when the path and folder are reused.
    if (!identical(result.owner, this) ||
        result.generation != _connectionGeneration) {
      return;
    }
    _publishFavoriteChanges([
      () => counts[result.folder] = count(result.folder),
      () => _refreshIdentityCounts(result.identities),
      refreshUpdateIds,
      () => _syncFollowUpdatesIfAffected([result.folder]),
      notifyListeners,
    ]);
  });

  int countUpdates(String folder) => _repository.countUpdates(folder);

  List<FavoriteItemWithUpdateInfo> getComicsWithUpdatesInfo(String folder) =>
      existsFolder(folder) ? _repository.getComicsWithUpdatesInfo(folder) : [];

  void notifyChanges() {
    refreshUpdateIds();
    notifyListeners();
  }
}

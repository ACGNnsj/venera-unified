part of 'local.dart';

extension LocalDeletion on LocalManager {
  Future<void> deleteComic(LocalComic c, [bool removeFileOnDisk = true]) =>
      runWithExclusiveStorage(() => _deleteComic(c, removeFileOnDisk));

  Future<void> _deleteComic(LocalComic c, bool removeFileOnDisk) async {
    final current = find(c.id, c.comicType);
    if (current == null) return;
    c = current;
    final snapshot = _repository.deletionSnapshot();
    final directories = removeFileOnDisk
        ? await _resolveDeletionDirectories(
            [Directory(c.baseDir)],
            excluding: [c],
          )
        : const <Directory>[];
    await _deletionJournal.run(
      directories,
      (markCommitted) => _deleteRecords(
        [c],
        c.comicType == ComicType.local,
        markCommitted: markCommitted,
        expectedSnapshot: snapshot,
      ),
    );
    LocalComicSizeCache.instance.invalidate(c.baseDir);
    unawaited(
      LocalCoverCache.instance.evict(baseDir: c.baseDir, cover: c.cover),
    );
    _notify();
  }

  Future<void> deleteComicChapters(LocalComic c, List<String> chapters) =>
      runWithExclusiveStorage(() => _deleteComicChapters(c, chapters));

  Future<void> _deleteComicChapters(LocalComic c, List<String> chapters) async {
    final current = find(c.id, c.comicType);
    if (current == null) return;
    c = current;
    if (chapters.isEmpty) {
      return;
    }
    final snapshot = _repository.deletionSnapshot();
    final remainingChapters = c.downloadedChapters
        .where((chapter) => !chapters.contains(chapter))
        .toList();
    final directories = localChapterDirectoriesToDelete(
      removed: chapters,
      retained: remainingChapters,
    );
    var shouldRemovedDirs = <Directory>[];
    for (final directory in directories) {
      var dir = Directory(FilePath.join(c.baseDir, directory));
      if (dir.existsSync()) {
        shouldRemovedDirs.add(dir);
      }
    }
    shouldRemovedDirs = await _resolveDeletionDirectories(
      shouldRemovedDirs,
      chapterOwner: c,
      retainedChapters: remainingChapters,
    );
    await _deletionJournal.run(shouldRemovedDirs, (markCommitted) async {
      runSqliteTransaction(_db, () {
        _validateDeletionSnapshot(snapshot);
        _repository.removeChapters(c.id, c.comicType, chapters);
        markCommitted();
      });
    });
    LocalComicSizeCache.instance.invalidate(c.baseDir);
    unawaited(
      LocalCoverCache.instance.evict(baseDir: c.baseDir, cover: c.cover),
    );
    final updated = find(c.id, c.comicType);
    if (updated != null) {
      await writeLocalChapterNames(updated, baseDir: updated.baseDir);
    } else {
      await deleteLocalChapterNames(c.baseDir);
    }
    _notify();
  }

  Future<void> batchDeleteComics(
    List<LocalComic> comics, [
    bool removeFileOnDisk = true,
    bool removeFavoriteAndHistory = true,
  ]) => runWithExclusiveStorage(
    () =>
        _batchDeleteComics(comics, removeFileOnDisk, removeFavoriteAndHistory),
  );

  Future<void> _batchDeleteComics(
    List<LocalComic> comics,
    bool removeFileOnDisk,
    bool removeFavoriteAndHistory,
  ) async {
    comics = [for (final comic in comics) ?find(comic.id, comic.comicType)];
    if (comics.isEmpty) {
      return;
    }

    final snapshot = _repository.deletionSnapshot();
    var shouldRemovedDirs = <Directory>[];
    try {
      for (final comic in comics) {
        if (removeFileOnDisk) {
          final dir = Directory(comic.baseDir);
          if (dir.existsSync()) {
            shouldRemovedDirs.add(dir);
          }
        }
      }
      if (removeFileOnDisk) {
        shouldRemovedDirs = await _resolveDeletionDirectories(
          shouldRemovedDirs,
          excluding: comics,
        );
      }
      await _deletionJournal.run(
        shouldRemovedDirs,
        (markCommitted) => _deleteRecords(
          comics,
          removeFavoriteAndHistory,
          markCommitted: markCommitted,
          expectedSnapshot: snapshot,
        ),
      );
    } catch (e, s) {
      Log.error("LocalManager", "Failed to batch delete comics: $e", s);
      rethrow;
    }

    for (final comic in comics) {
      LocalComicSizeCache.instance.invalidate(comic.baseDir);
      unawaited(
        LocalCoverCache.instance.evict(
          baseDir: comic.baseDir,
          cover: comic.cover,
        ),
      );
    }
    _notify();
  }

  Future<void> _deleteRecords(
    List<LocalComic> comics,
    bool removeFavoriteAndHistory, {
    required void Function() markCommitted,
    required String expectedSnapshot,
  }) async {
    if (!removeFavoriteAndHistory) {
      runSqliteTransaction(_db, () {
        _validateDeletionSnapshot(expectedSnapshot);
        _repository.removeAll(comics);
        markCommitted();
      });
      for (final comic in comics) {
        _comicDirectories.remove((comic.id, comic.comicType.value));
      }
      return;
    }
    await _relatedData.deleteRecords(
      localDatabase: _db,
      comics: comics,
      markCommitted: markCommitted,
      validate: () {
        _checkNotDisposed();
        _validateDeletionSnapshot(expectedSnapshot);
      },
    );
    for (final comic in comics) {
      _comicDirectories.remove((comic.id, comic.comicType.value));
    }
  }

  void _validateDeletionSnapshot(String expected) {
    if (_repository.deletionSnapshot() != expected) {
      throw StateError(
        'Local library changed during deletion; retry the operation',
      );
    }
  }

  LocalDeletionJournal get _deletionJournal => LocalDeletionJournal(
    _db,
    exists: (value) async => Directory(value) is AndroidDirectory
        ? Directory(value).exists()
        : await FileSystemEntity.type(value, followLinks: false) !=
              FileSystemEntityType.notFound,
  );

  /// Resolve the proposed retained records before staging any directories.
  Future<List<Directory>> _resolveDeletionDirectories(
    List<Directory> directories, {
    List<LocalComic> excluding = const [],
    LocalComic? chapterOwner,
    List<String>? retainedChapters,
  }) async {
    if (directories.isEmpty) return const [];
    final retained = _repository.directoryReferences(
      excludingMany: excluding.map((comic) => (comic.id, comic.comicType)),
      excluding: chapterOwner == null
          ? null
          : (chapterOwner.id, chapterOwner.comicType),
    );
    final remainingChapters =
        retainedChapters ??
        (chapterOwner == null
            ? const <String>[]
            : find(
                    chapterOwner.id,
                    chapterOwner.comicType,
                  )?.downloadedChapters ??
                  const <String>[]);
    final paths = await resolveLocalDirectoriesToDelete(
      candidates: directories.map((directory) => directory.path),
      retained: [
        ...retained.map((directory) => _resolveComicDirectory(directory, path)),
        for (final chapter in remainingChapters)
          FilePath.join(
            chapterOwner!.baseDir,
            localChapterDirectoryName(chapter),
          ),
      ],
      libraryPath: path,
      // SAF document paths have provider identity, not native symlink APIs.
      resolvePath: (value) => Directory(value) is AndroidDirectory
          ? Future.value(value)
          : resolveLocalNativePath(value),
    );
    return paths.map(Directory.new).toList();
  }
}

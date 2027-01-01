part of 'local.dart';

extension LocalStorageMigrationHelpers on LocalManager {
  /// Migration/recovery may not reinterpret directories owned by queued tasks.
  Future<T> runWithExclusiveStorage<T>(Future<T> Function() action) =>
      _runWithExclusiveStorage(action);

  Future<T> _runWithExclusiveStorage<T>(
    Future<T> Function() action, {
    bool recoverAuthority = false,
  }) => LocalComicStorageGuard.instance.runExclusive(() async {
    if (!recoverAuthority) _storageAccess.check();
    if (downloadingTasks.isNotEmpty || _downloadQueue.isSuspended) {
      throw const LocalComicStorageBusy(
        'Wait for downloads to finish or cancel them before changing the local library.',
      );
    }
    final stopped = _downloadQueue.suspend(notify: false);
    try {
      await stopped;
      if (recoverAuthority) {
        await _storageMigration.recover(
          _libraryPathFile,
          attempt: _storageAccess.pending,
        );
      }
      _storageAccess.check();
      await _deletionJournal.recover();
      return await action();
    } finally {
      _downloadQueue.releaseSuspension(stopped, notify: false);
    }
  });

  Future<String?> _setNewPath(String newPath) async {
    try {
      final result = await _storageMigration.migrate(
        source: directory,
        destination: Directory(newPath),
        pathFile: _libraryPathFile,
      );
      if (result != null) return result;
      try {
        await _checkNoMedia();
      } catch (error, stack) {
        Log.error('IO', error, stack);
      }
      return null;
    } catch (error, stack) {
      Log.error('IO', error, stack);
      return error.toString();
    }
  }

  void _publishStoragePath(String value) {
    for (final location in _comicDirectories.values) {
      location.library = value;
    }
    _path = value;
    _storageAccess.pending = null;
  }

  LocalStorageMigration get _storageMigration => LocalStorageMigration(
    copyContents: copyDirectoryIsolate,
    publishPath: _publishStoragePath,
    invalidateAuthority: (attempt) => _storageAccess.pending = attempt,
    publishRelocation: (state) {
      if (state.committed) {
        for (final change in state.references) {
          final location =
              _comicDirectories[(change[0] as String, change[1] as int)];
          if (location?.stored == change[2]) {
            location!.stored = change[3] as String;
          }
        }
      }
      _publishStoragePath(state.committed ? state.destination : state.source);
    },
    reportCleanupError: (error, stack) => Log.error('IO', error, stack),
    relocation: LocalStorageRelocation(_rawDatabase),
    checkCopyOwnership: checkExclusiveComicDirectory,
    resolveReference: (value) => Directory(value) is AndroidDirectory
        ? Future.value(value)
        : resolveLocalNativePath(value),
    clearContents: (source) async {
      final allowed = await _resolveDeletionDirectories([source]);
      if (allowed.isEmpty) {
        throw StateError(
          'Old library is still referenced; its files were kept',
        );
      }
      await source.deleteContents();
    },
    canonicalPath: (directory) => directory is AndroidDirectory
        ? Future.value(directory.path)
        : directory.resolveSymbolicLinks(),
  );

  Future<void> _checkPathValidation({bool allowFallback = true}) async {
    var testFile = File(FilePath.join(path, 'venera_test'));
    try {
      testFile.createSync();
      testFile.deleteSync();
    } catch (e) {
      if (!allowFallback) rethrow;
      Log.error(
        "IO",
        "Failed to create test file in local path: $e\nUsing default path instead.",
      );
      path = await findDefaultPath();
    }
  }

  /// Updates the stored title for a downloaded source comic after a live fetch.
  /// Returns false without throwing if storage is busy with another operation.
  bool updateDownloadedTitle(String id, ComicType type, String title) {
    if (_database == null ||
        _storageAccess.pending != null ||
        type == ComicType.local ||
        title.trim().isEmpty) {
      return false;
    }
    try {
      final changed = LocalComicStorageGuard.instance.write(
        () => _repository.updateDownloadedTitle(id, type, title),
      );
      if (changed) _notify();
      return changed;
    } on LocalComicStorageBusy {
      return false;
    } on AppDataBusyException {
      return false;
    }
  }
}

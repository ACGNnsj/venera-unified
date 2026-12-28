part of 'comic_import_service.dart';

extension _ComicImportRegistration on ComicImportOperation {
  Future<ComicImportResult> _registerComics(
    Map<String?, List<LocalComic>> comics,
    bool copy,
    List<ComicImportIssue> issues, {
    Map<LocalComic, ComicCopyRecord>? records,
    Iterable<PendingComicCopy> pendingCopies = const [],
    void Function(ComicDirectoryCopyProgress)? onCopyProgress,
    void Function()? onRegistering,
  }) async {
    var count = 0;
    final ownedRecords = records ?? <LocalComic, ComicCopyRecord>{};
    try {
      if (copy) {
        comics = await _copyComicsToLocalDir(
          comics,
          issues,
          ownedRecords,
          onProgress: onCopyProgress,
        );
      }
      onRegistering?.call();
      for (final entry in comics.entries) {
        for (final comic in entry.value) {
          ownedRecords[comic]?.checkUnchanged();
          await AppDataOperations.instance.access(
            () => _registerComic(comic, folder: entry.key),
          );
          count++;
          try {
            final record = ownedRecords[comic];
            if (record != null) {
              final registered = _copyRegistration(record);
              final snapshot = comicCopyRegistration(registered);
              await _manager.checkExclusiveComicDirectory(registered);
              if (comicCopyRegistration(_copyRegistration(record)) !=
                  snapshot) {
                throw StateError('Copy registration changed before cleanup');
              }
              record.removeAfterRegistration(snapshot);
            }
          } catch (error, stack) {
            issues.add(
              ComicImportIssue(
                ComicImportIssueKind.copyRecoveryRequired,
                error,
                stack,
              ),
            );
          }
        }
      }
    } catch (error, stack) {
      issues.add(
        ComicImportIssue(ComicImportIssueKind.registrationFailed, error, stack),
      );
      return ComicImportResult(
        succeeded: false,
        importedCount: count,
        issues: issues,
        pendingCopies: pendingCopies,
      );
    }
    return ComicImportResult(
      succeeded: true,
      importedCount: count,
      issues: issues,
      pendingCopies: pendingCopies,
    );
  }

  Future<Map<String?, List<LocalComic>>> _copyComicsToLocalDir(
    Map<String?, List<LocalComic>> comics,
    List<ComicImportIssue> issues,
    Map<LocalComic, ComicCopyRecord> records, {
    void Function(ComicDirectoryCopyProgress)? onProgress,
  }) async {
    final destination = _manager.path;
    final result = <String?, List<LocalComic>>{};
    for (final entry in comics.entries) {
      final existing = <LocalComic>[];
      final toCopy = <LocalComic>[];
      for (final comic in entry.value) {
        if (path.equals(destination, comic.directory) ||
            path.isWithin(destination, comic.directory)) {
          existing.add(comic);
        } else {
          toCopy.add(comic);
        }
      }
      result[entry.key] = existing;
      if (toCopy.isEmpty) continue;
      try {
        final metadata = <String, String>{};
        for (final comic in toCopy) {
          final encoded = encodeComicCopyMetadata(comic, entry.key);
          final earlier = metadata[comic.directory];
          if (earlier != null && earlier != encoded) {
            throw StateError('Conflicting metadata for the same copy source');
          }
          metadata[comic.directory] = encoded;
        }
        final progress = onProgress == null ? null : ReceivePort();
        final progressFinished = Completer<void>();
        final subscription = progress?.listen((message) {
          if (message == null) {
            progressFinished.complete();
          } else {
            onProgress!(message as ComicDirectoryCopyProgress);
          }
        });
        late final ComicDirectoryCopyResult copied;
        try {
          copied = await compute(
            copyComicDirectories,
            ComicDirectoryCopyRequest(
              directories: toCopy.map((comic) => comic.directory).toList(),
              destination: destination,
              metadata: metadata,
              progressPort: progress?.sendPort,
            ),
          );
          if (progress != null) await progressFinished.future;
        } finally {
          await subscription?.cancel();
          progress?.close();
        }
        final addedSources = <String>{};
        for (final comic in toCopy) {
          if (!addedSources.add(comic.directory)) continue;
          final directory = copied.copies[comic.directory];
          if (directory == null) {
            final failure = copied.failures[comic.directory];
            issues.add(
              ComicImportIssue(
                ComicImportIssueKind.copyFailed,
                failure,
                failure?.stackTrace,
              ),
            );
            continue;
          }
          final saved = decodeComicCopyMetadata(
            metadata[comic.directory]!,
            directory,
          ).comic;
          existing.add(saved);
          records[saved] = ComicCopyRecord.read(Directory(directory));
        }
      } catch (error, stack) {
        issues.add(
          ComicImportIssue(ComicImportIssueKind.copyFailed, error, stack),
        );
        return result;
      }
    }
    return result;
  }

  //Automatically search for cover image and chapters
  Future<LocalComic?> _checkSingleComic(
    Directory directory, {
    String? title,
    List<String>? tags,
    DateTime? createTime,
    bool useRelativePath = false,
    void Function(String reason)? onRejected,
  }) async {
    if (!(await directory.exists())) {
      onRejected?.call('Local path not found');
      return null;
    }
    if (ComicCopyRecord.exists(directory)) {
      throw StateError(
        'Recover the earlier comic copy before importing this directory: ${directory.path}',
      );
    }
    var name = title ?? directory.name;
    if (_manager.findByName(name) != null) {
      onRejected?.call('A comic with this title already exists');
      Log.info("Import Comic", "Comic already exists: $name");
      return null;
    }
    final layout = await ComicFileSystemLayout.inspectAsync(directory);
    if (layout.chapters.any(
      (chapter) => ComicCopyRecord.exists(chapter.directory),
    )) {
      throw StateError(
        'A chapter contains an unfinished comic import: ${directory.path}',
      );
    }
    if (layout.nestedDirectories.isNotEmpty) {
      onRejected?.call(
        'Expected images or chapter folders, but found additional directory levels',
      );
      final nested = layout.nestedDirectories.first;
      Log.info(
        "Import Comic",
        "Invalid Chapter: ${nested.parent.name}\nA directory is found in the chapter directory.",
      );
      return null;
    }
    final cover = layout.inferredCover;
    if (!layout.hasImages || cover == null) {
      onRejected?.call('No supported images found');
      Log.info("Import Comic", "Invalid Comic: $name\nNo cover image found.");
      return null;
    }
    final chapters = layout.useChapterDirectories
        ? layout.chapters.map((chapter) => chapter.title).toList()
        : const <String>[];
    final chapterNames = layout.useChapterDirectories
        ? await readLocalChapterNames(directory)
        : const <String, String>{};
    if (chapterNames.isNotEmpty) {
      sortChapterNamesBy(chapters, (chapter) => chapter, chapterNames);
    }
    final coverPath = layout.relativePath(cover);
    var directoryPath = useRelativePath ? directory.name : directory.path;
    return LocalComic(
      id: '0',
      title: name,
      subtitle: '',
      tags: tags ?? [],
      directory: directoryPath,
      chapters: layout.useChapterDirectories
          ? ComicChapters({
              for (final dirName in chapters)
                dirName: chapterNames[dirName] ?? dirName,
            })
          : null,
      cover: coverPath,
      comicType: ComicType.local,
      downloadedChapters: chapters,
      createdAt: createTime ?? DateTime.now(),
    );
  }

  Future<void> _registerComic(LocalComic comic, {String? folder}) async {
    _checkActive();
    if (folder != null) return _registerWithFavorite(comic, folder);
    late final String id;
    if (_hasAssignedId(comic)) {
      // Importers allocate the id before registration; reusing it keeps the
      // comic they return consistent with the persisted row.
      id = comic.id;
    } else {
      try {
        id = _manager.findValidId(comic.comicType);
      } catch (error, stack) {
        _registrationFailed(error, stack, PersistenceCommitState.notCommitted);
      }
    }
    try {
      await _manager.add(comic, id);
    } catch (error, stack) {
      var state = error is PersistenceFailure
          ? error.commitState
          : PersistenceCommitState.unknown;
      final diagnostics = <({Object error, StackTrace stackTrace})>[];
      if (error is! PersistenceFailure &&
          error is! SqliteTransactionRollbackError) {
        try {
          if (_manager.find(id, comic.comicType) == null) {
            state = PersistenceCommitState.notCommitted;
          }
        } catch (verificationError, verificationStack) {
          diagnostics.add((
            error: verificationError,
            stackTrace: verificationStack,
          ));
        }
      }
      _registrationFailed(error, stack, state, diagnostics);
    }
  }

  /// A '0' or empty id means the caller has not reserved one yet (copy
  /// restores decode to '0'); importers reserve theirs up front.
  bool _hasAssignedId(LocalComic comic) =>
      comic.id.isNotEmpty && comic.id != '0';

  Future<void> _registerWithFavorite(LocalComic comic, String folder) async {
    // The favorites queue may wait. Detach caller-owned lists and chapter maps
    // before admission to it, and reserve an ID only when the write executes
    // unless the importer already assigned one.
    final captured = LocalComic(
      id: comic.id,
      title: comic.title,
      subtitle: comic.subtitle,
      tags: List<String>.of(comic.tags),
      directory: comic.directory,
      chapters: ComicChapters.fromJsonOrNull(comic.chapters?.toJson()),
      cover: comic.cover,
      comicType: comic.comicType,
      downloadedChapters: List<String>.of(comic.downloadedChapters),
      createdAt: comic.createdAt,
      incompleteChapters: Map.unmodifiable(comic.incompleteChapters),
    );
    var startedWrite = false;
    var committed = false;
    PersistenceFailure? committedFailure;
    try {
      await _favoritesManager().addComicWithStorage(folder, captured.tags, (
        favoritesPath,
        translatedTags,
        append,
      ) {
        final id = _hasAssignedId(captured)
            ? captured.id
            : _manager.findValidId(captured.comicType);
        final favorite = FavoriteItem(
          id: id,
          name: captured.title,
          coverPath: captured.cover,
          author: captured.subtitle,
          type: captured.comicType,
          tags: captured.tags,
          favoriteTime: captured.createdAt,
        );
        startedWrite = true;
        try {
          _manager.addWithFavorite(
            captured,
            id,
            favoritesPath: favoritesPath,
            folder: folder,
            favorite: favorite,
            translatedTags: translatedTags,
            append: append,
          );
        } on PersistenceFailure catch (error) {
          if (error.commitState != PersistenceCommitState.committed) rethrow;
          committedFailure = error;
        }
        committed = true;
        return favorite;
      });
    } catch (error, stack) {
      _registrationFailed(
        committedFailure ?? error,
        committedFailure?.stackTrace ?? stack,
        committed
            ? PersistenceCommitState.committed
            : error is PersistenceFailure
            ? error.commitState
            : startedWrite
            ? PersistenceCommitState.unknown
            : PersistenceCommitState.notCommitted,
        [if (committedFailure != null) (error: error, stackTrace: stack)],
      );
    }
    if (committedFailure != null) {
      Error.throwWithStackTrace(
        committedFailure!,
        committedFailure!.stackTrace,
      );
    }
  }

  Never _registrationFailed(
    Object error,
    StackTrace stack,
    PersistenceCommitState state, [
    List<({Object error, StackTrace stackTrace})> cleanup = const [],
  ]) {
    final persistence = error is PersistenceFailure ? error : null;
    Error.throwWithStackTrace(
      PersistenceFailure(
        commitState: state,
        cause: persistence?.cause ?? error,
        stackTrace: persistence?.stackTrace ?? stack,
        cleanupFailures: [...?persistence?.cleanupFailures, ...cleanup],
      ),
      persistence?.stackTrace ?? stack,
    );
  }
}

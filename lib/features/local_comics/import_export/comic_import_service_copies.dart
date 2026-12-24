part of 'comic_import_service.dart';

extension ComicImportOperationCopies on ComicImportOperation {
  Future<ComicImportResult> localDownloads({
    required bool Function() isCancelled,
    void Function(int scanned)? onScanProgress,
    void Function()? onScanComplete,
  }) async {
    _checkActive();
    if (!_recovery) {
      throw StateError(
        'Local downloads require an exclusive recovery operation',
      );
    }
    final localDir = _manager.directory;
    final imported = <String?, List<LocalComic>>{null: []};
    final issues = <ComicImportIssue>[];
    final records = <LocalComic, ComicCopyRecord>{};
    final pendingCopies = <PendingComicCopy>[];
    try {
      if (!await localDir.exists()) {
        return ComicImportResult(
          succeeded: false,
          issues: [
            const ComicImportIssue(ComicImportIssueKind.localPathNotFound),
          ],
        );
      }
      final registeredDirectories = _manager.registeredComicDirectories;
      var scanned = 0;
      await for (final entry in localDir.list()) {
        if (isCancelled()) break;
        if (entry is Directory) {
          onScanProgress?.call(++scanned);
          if (registeredDirectories.any(
            (registered) => path.equals(
              path.absolute(registered),
              path.absolute(entry.path),
            ),
          )) {
            if (ComicCopyRecord.exists(entry)) {
              try {
                await _cleanupRegisteredCopy(entry);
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
            continue;
          }
          if (ComicCopyRecord.exists(entry)) {
            try {
              final record = ComicCopyRecord.read(entry);
              // Recovery performs the expensive payload verification off the UI
              // isolate. The exclusive storage owner stays held until it ends.
              final verified = await compute(_inspectCopyRecord, (
                directory: entry.path,
                library: localDir.path,
              ));
              if (verified.digest != record.intentDigest) {
                throw StateError('Copy intent changed during recovery');
              }
              final metadata = record.metadata;
              if (metadata == null) {
                throw StateError(
                  'Copy recovery is missing the original comic metadata',
                );
              }
              final saved = decodeComicCopyMetadata(metadata, entry.path);
              if (saved.folder != null ||
                  verified.kind == ComicCopyRecoveryKind.resumable) {
                pendingCopies.add(
                  PendingComicCopy._(
                    _manager,
                    directory: entry.path,
                    title: saved.comic.title,
                    folder: saved.folder,
                    intentDigest: record.intentDigest,
                    kind: verified.kind,
                  ),
                );
                continue;
              }
              if (_manager.findByName(saved.comic.title) != null) {
                throw StateError(
                  'Copy recovery title is already registered: ${saved.comic.title}',
                );
              }
              imported[null]!.add(saved.comic);
              records[saved.comic] = record;
            } catch (error, stack) {
              issues.add(
                ComicImportIssue(
                  ComicImportIssueKind.copyRecoveryRequired,
                  error,
                  stack,
                ),
              );
            }
            continue;
          }
          try {
            final digest = await compute(_unverifiedCopyDigest, (
              directory: entry.path,
              library: localDir.path,
            ));
            final comic = await _checkSingleComic(
              entry,
              createTime: validLocalModifiedTime((await entry.stat()).modified),
              useRelativePath: true,
            );
            if (comic != null) {
              pendingCopies.add(
                PendingComicCopy._(
                  _manager,
                  directory: entry.path,
                  title: comic.title,
                  folder: null,
                  intentDigest: digest,
                  kind: ComicCopyRecoveryKind.unverified,
                ),
              );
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
      if (!isCancelled() && imported[null]!.isEmpty && pendingCopies.isEmpty) {
        issues.add(const ComicImportIssue(ComicImportIssueKind.noValidComics));
      }
    } catch (error, stack) {
      issues.add(
        ComicImportIssue(ComicImportIssueKind.scanFailed, error, stack),
      );
    } finally {
      onScanComplete?.call();
    }
    if (isCancelled()) {
      return ComicImportResult(succeeded: false, issues: issues);
    }
    return _registerComics(
      imported,
      false,
      issues,
      records: records,
      pendingCopies: pendingCopies,
    );
  }

  LocalComic _copyRegistration(ComicCopyRecord record) {
    final registered = _manager.comicsAtDirectory(record.directory.path);
    if (registered.length != 1 || record.metadata == null) {
      throw StateError('Copy cleanup requires one exact local registration');
    }
    final intended = decodeComicCopyMetadata(
      record.metadata!,
      record.directory.path,
    ).comic;
    if (!matchesComicCopyMetadata(intended, registered.single)) {
      throw StateError(
        'Copy cleanup metadata differs from the registered comic',
      );
    }
    return registered.single;
  }

  Future<void> _cleanupRegisteredCopy(Directory directory) async {
    _checkCopyLocation(directory.path, _manager.path);
    final record = ComicCopyRecord.readForCleanup(directory);
    final registered = comicCopyRegistration(_copyRegistration(record));
    if (!record.hasRegistration(registered)) {
      // Version-1 leftovers have no cleanup receipt. Only a complete, unchanged
      // output matching the actual row can acquire one, never path/title alone.
      final verified = await compute(_verifyCopyRecord, (
        directory: directory.path,
        library: _manager.path,
      ));
      if (verified != record.intentDigest) {
        throw StateError('Copy intent changed during cleanup verification');
      }
    }
    await _manager.checkExclusiveComicDirectory(_copyRegistration(record));
    _checkCopyLocation(directory.path, _manager.path);
    if (comicCopyRegistration(_copyRegistration(record)) != registered) {
      throw StateError('Copy registration changed during cleanup verification');
    }
    record.removeAfterRegistration(registered);
  }

  /// An explicit new decision about the current favorites store. Never replay
  /// the old folder merely because a same-path database or name still exists.
  Future<ComicImportResult> recoverCopy(
    PendingComicCopy selection, {
    required String? folder,
    ComicCopyRecoveryFolders? favorites,
  }) async {
    _checkActive();
    if (!_recovery) {
      throw StateError('Copy recovery requires exclusive storage');
    }
    try {
      if (!identical(selection._owner, _manager) ||
          selection._library != _manager.path) {
        throw StateError('Local library changed after the recovery selection');
      }
      final directory = selection.directory;
      final intentDigest = selection.intentDigest;
      final kind = selection.kind;
      if (folder != null &&
          (favorites == null ||
              !identical(favorites._owner, _favoritesManager()) ||
              favorites._generation != favorites._owner.connectionGeneration ||
              !favorites.folders.contains(folder))) {
        throw StateError('Favorites changed after the recovery selection');
      }
      if (!path.equals(
        path.absolute(path.dirname(directory)),
        path.absolute(_manager.path),
      )) {
        throw StateError('Copy recovery belongs to a different library');
      }
      if (_manager.registeredComicDirectories.any(
        (registered) =>
            path.equals(path.absolute(registered), path.absolute(directory)),
      )) {
        return ComicImportResult(succeeded: true);
      }
      if (kind == ComicCopyRecoveryKind.unverified) {
        final entry = Directory(directory);
        final comic = await _checkSingleComic(
          entry,
          createTime: validLocalModifiedTime((await entry.stat()).modified),
          useRelativePath: true,
        );
        final verified = await compute(_unverifiedCopyDigest, (
          directory: directory,
          library: _manager.path,
        ));
        if (verified != intentDigest || comic == null) {
          throw StateError(
            'Available files changed after the recovery selection',
          );
        }
        if (_manager.findByName(comic.title) != null) {
          throw StateError(
            'Copy recovery title is already registered: ${comic.title}',
          );
        }
        return await _registerComics(
          {
            folder: [comic],
          },
          false,
          [],
        );
      }
      final record = ComicCopyRecord.read(Directory(directory));
      if (record.intentDigest != intentDigest) {
        throw StateError('Copy intent changed after the recovery selection');
      }
      if (kind == ComicCopyRecoveryKind.resumable && !record.hasCompletion) {
        await compute(_resumeCopyRecord, (
          directory: directory,
          library: _manager.path,
          digest: intentDigest,
        ));
      }
      final verified = await compute(_verifyCopyRecord, (
        directory: directory,
        library: _manager.path,
      ));
      if (verified != record.intentDigest || record.metadata == null) {
        throw StateError('Copy recovery intent is missing or changed');
      }
      final saved = decodeComicCopyMetadata(record.metadata!, directory);
      if (_manager.findByName(saved.comic.title) != null) {
        throw StateError(
          'Copy recovery title is already registered: ${saved.comic.title}',
        );
      }
      return await _registerComics(
        {
          folder: [saved.comic],
        },
        false,
        [],
        records: {saved.comic: record},
      );
    } catch (error, stack) {
      return ComicImportResult(
        succeeded: false,
        issues: [
          ComicImportIssue(
            ComicImportIssueKind.copyRecoveryRequired,
            error,
            stack,
          ),
        ],
      );
    }
  }

  ComicCopyRecoveryFolders copyRecoveryFolders() {
    _checkActive();
    if (!_recovery) {
      throw StateError('Copy recovery requires exclusive storage');
    }
    return ComicCopyRecoveryFolders._(_favoritesManager());
  }
}

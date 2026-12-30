import 'dart:async';
import 'dart:isolate';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:venera_saf/venera_saf.dart';
import 'package:path/path.dart' as path;
import 'package:sqlite3/sqlite3.dart' as sql;
import 'package:venera_unified/features/comic_source/comic_source_api.dart';
import 'package:venera_unified/features/comic_storage/comic_storage.dart';
import 'package:venera_unified/foundation/favorite_item.dart';
import 'package:venera_unified/foundation/favorites_store_contract.dart';
import 'package:venera_unified/foundation/app.dart';
import 'package:venera_unified/foundation/app_data_operations.dart';
import 'package:venera_unified/foundation/comic_type.dart';
import 'package:venera_unified/foundation/file_interaction.dart';
import 'package:venera_unified/foundation/log.dart';
import 'package:venera_unified/foundation/persistence_failure.dart';
import 'package:venera_unified/foundation/selection_operation.dart';
import 'package:venera_unified/foundation/sqlite_transaction.dart';

import '../local.dart';
import '../local_storage_guard.dart';
import 'comic_directory_copy.dart';
import 'comic_copy_metadata.dart';
import 'comic_copy_record.dart';
import 'cbz.dart';
import 'comic_collection_archive.dart';
import 'pdf_import.dart';

part 'comic_import_service_sources.dart';
part 'comic_import_service_copies.dart';
part 'comic_import_service_registration.dart';

/// Filesystems can report an unknown mtime as epoch zero; fall back to now
/// so refresh/restore metadata never records a bogus creation time.
DateTime validLocalModifiedTime(DateTime modified) =>
    modified.millisecondsSinceEpoch > 0 ? modified : DateTime.now();

void _checkCopyLocation(String directoryPath, String libraryPath) {
  final directory = Directory(directoryPath);
  final library = Directory(libraryPath);
  final actualDirectory = directory is AndroidDirectory
      ? directory.path
      : directory.resolveSymbolicLinksSync();
  final actualLibrary = library is AndroidDirectory
      ? library.path
      : library.resolveSymbolicLinksSync();
  if (!path.equals(
    actualDirectory,
    path.join(actualLibrary, path.basename(directoryPath)),
  )) {
    throw StateError('Copy recovery output is outside the original library');
  }
}

Future<String> _verifyCopyRecord(
  ({String directory, String library}) request,
) => overrideIO(() async {
  _checkCopyLocation(request.directory, request.library);
  final directory = Directory(request.directory);
  final record = ComicCopyRecord.read(directory);
  await record.verifyComplete();
  return record.intentDigest;
});

Future<({String digest, ComicCopyRecoveryKind kind})> _inspectCopyRecord(
  ({String directory, String library}) request,
) => overrideIO(() async {
  _checkCopyLocation(request.directory, request.library);
  final record = ComicCopyRecord.read(Directory(request.directory));
  final kind = record.canResume && !record.hasCompletion
      ? ComicCopyRecoveryKind.resumable
      : ComicCopyRecoveryKind.complete;
  if (kind == ComicCopyRecoveryKind.resumable) {
    await record.verifyResumable();
  } else {
    await record.verifyComplete();
  }
  _checkCopyLocation(request.directory, request.library);
  return (digest: record.intentDigest, kind: kind);
});

Future<String> _unverifiedCopyDigest(
  ({String directory, String library}) request,
) => overrideIO(() async {
  _checkCopyLocation(request.directory, request.library);
  final digest = await ComicCopyRecord.unverifiedDigest(
    Directory(request.directory),
  );
  _checkCopyLocation(request.directory, request.library);
  return digest;
});

Future<void> _resumeCopyRecord(
  ({String directory, String library, String digest}) request,
) => overrideIO(() async {
  _checkCopyLocation(request.directory, request.library);
  final record = ComicCopyRecord.read(Directory(request.directory));
  if (record.intentDigest != request.digest) {
    throw StateError('Copy intent changed after the recovery selection');
  }
  await record.resume();
  _checkCopyLocation(request.directory, request.library);
});

enum ComicImportIssueKind {
  invalidComic,
  localPathNotFound,
  noValidComics,
  scanFailed,
  copyFailed,
  registrationFailed,
  archiveFailed,
  directorySkipped,
  copyRecoveryRequired,
}

class ComicImportIssue {
  const ComicImportIssue(this.kind, [this.error, this.stackTrace])
    : sourceName = null;
  const ComicImportIssue.archive(String name, this.error, this.stackTrace)
    : kind = ComicImportIssueKind.archiveFailed,
      sourceName = name;
  const ComicImportIssue.directory(String name, this.error, [this.stackTrace])
    : kind = ComicImportIssueKind.directorySkipped,
      sourceName = name;
  final ComicImportIssueKind kind;
  final Object? error;
  final StackTrace? stackTrace;
  final String? sourceName;
}

class PendingComicCopy {
  PendingComicCopy._(
    this._owner, {
    required this.directory,
    required this.title,
    required this.folder,
    required this.intentDigest,
    this.kind = ComicCopyRecoveryKind.complete,
  }) : _library = _owner.path;
  final LocalManager _owner;
  final String _library;
  final String directory;
  final String title;
  final String? folder;
  final String intentDigest;
  final ComicCopyRecoveryKind kind;
}

class ComicCopyRecoveryFolders {
  ComicCopyRecoveryFolders._(this._owner)
    : _generation = _owner.connectionGeneration,
      folders = List.unmodifiable(_owner.folderNames);
  final FavoritesStore _owner;
  final int _generation;
  final List<String> folders;
}

class ComicImportResult {
  ComicImportResult({
    required this.succeeded,
    this.importedCount = 0,
    Iterable<ComicImportIssue> issues = const [],
    Iterable<PendingComicCopy> pendingCopies = const [],
  }) : issues = List.unmodifiable(issues),
       pendingCopies = List.unmodifiable(pendingCopies);

  /// The operation reached its normal end. A batch may still have skipped
  /// individual comics; callers must also inspect [importedCount] and [issues].
  final bool succeeded;
  final int importedCount;
  final List<ComicImportIssue> issues;
  final List<PendingComicCopy> pendingCopies;
}

typedef ArchivePdfImporter = Future<LocalComic> Function(
  File file, {
  Future<void> Function(LocalComic comic)? registerComic,
});

Future<LocalComic> _defaultArchivePdfImporter(
  File file, {
  Future<void> Function(LocalComic comic)? registerComic,
}) => PdfComicImporter.import(file, registerComic: registerComic);

/// Resolves dependencies only after data/storage admission, then keeps the same
/// local manager throughout scanning, copying, registration and compensation.
class ComicImportService {
  const ComicImportService({
    required this.localManager,
    required this.favoritesManager,
    this.importPdf = _defaultArchivePdfImporter,
  });

  final LocalManager Function() localManager;
  final FavoritesStore Function() favoritesManager;
  final ArchivePdfImporter importPdf;

  Future<ComicImportResult> archives(
    Directory directory, {
    String? folder,
    void Function()? checkStop,
  }) async {
    final files = (await directory.list().toList()).whereType<File>().where(
      (file) => isComicArchiveFileName(file.name),
    );
    final selections = files.map((file) => FileSelection(file.path)).toList();
    try {
      return await selectedArchives(
        selections,
        folder: folder,
        checkStop: checkStop,
      );
    } finally {
      await Future.wait(selections.map((selection) => selection.dispose()));
    }
  }

  Future<ComicImportResult> selectedArchives(
    Iterable<FileSelection> files, {
    String? folder,
    void Function()? checkStop,
  }) => runImport((operation) async {
    final issues = <ComicImportIssue>[];
    var count = 0;
    for (final file in files) {
      checkStop?.call();
      try {
        final result = await file.withFile(
          (source) =>
              operation.archive(source, folder: folder, checkStop: checkStop),
        );
        count += result.importedCount;
        issues.addAll(result.issues);
      } on SelectionCancelled {
        rethrow;
      } catch (error, stack) {
        issues.add(ComicImportIssue.archive(file.name, error, stack));
      }
    }
    if (count == 0) {
      issues.add(const ComicImportIssue(ComicImportIssueKind.noValidComics));
    }
    return ComicImportResult(
      succeeded: count > 0,
      importedCount: count,
      issues: issues,
    );
  });

  Future<ComicImportResult> archive(
    File file, {
    String? folder,
    void Function()? checkStop,
    ComicArchiveLimits limits = const ComicArchiveLimits(),
  }) => runImport(
    (operation) => operation.archive(
      file,
      folder: folder,
      checkStop: checkStop,
      limits: limits,
    ),
  );

  Future<T> _withOperation<T>(
    LocalManager manager,
    Future<T> Function(ComicImportOperation operation) action, {
    bool recovery = false,
  }) async {
    manager.requireStorageAccess();
    final operation = ComicImportOperation._(
      manager,
      favoritesManager,
      recovery,
      importPdf,
    );
    try {
      return await action(operation);
    } finally {
      operation._active = false;
    }
  }

  /// The caller may prepare a selected directory within this reservation.
  /// Await all work before returning; the operation cannot be reused afterward.
  Future<T> runImport<T>(
    Future<T> Function(ComicImportOperation operation) action,
  ) => LocalComicStorageGuard.instance.runImport(
    () => _withOperation(localManager(), action),
  );

  Future<T> runRecovery<T>(
    Future<T> Function(ComicImportOperation operation) action,
  ) => AppDataOperations.instance.access(() {
    final manager = localManager();
    return manager.runWithExclusiveStorage(
      () => _withOperation(manager, action, recovery: true),
    );
  });

  /// Document converters already hold their import reservation. The data
  /// barrier also protects callers that only need to register an existing file.
  Future<void> registerComic(LocalComic comic, {String? folder}) =>
      AppDataOperations.instance.access(
        () => _withOperation(
          localManager(),
          (operation) => operation._registerComic(comic, folder: folder),
        ),
      );
}

class ComicImportOperation {
  ComicImportOperation._(
    this._manager,
    this._favoritesManager,
    this._recovery,
    this._importPdf,
  );

  final LocalManager _manager;

  final FavoritesStore Function() _favoritesManager;

  final bool _recovery;

  final ArchivePdfImporter _importPdf;

  bool _active = true;

  void _checkActive() {
    if (!_active) throw StateError('Comic import operation has ended');
  }

  Future<ComicImportResult> archive(
    File source, {
    String? folder,
    void Function()? checkStop,
    ComicArchiveLimits limits = const ComicArchiveLimits(),
  }) async {
    _checkActive();
    checkStop?.call();
    final issues = <ComicImportIssue>[];
    var count = 0;
    Directory? workspace;
    try {
      final isZip = (await CBZ.checkType(source)).mime == 'application/zip';
      final index = isZip
          ? await inspectComicArchive(source, limits: limits)
          : null;
      checkStop?.call();
      final children = index?.volumeFiles;
      if (children == null) {
        await CBZ.import(
          source,
          registerComic: (comic) => _registerComic(comic, folder: folder),
        );
        count = 1;
      } else {
        if (children.length > limits.maxComics) {
          throw const FormatException('The archive exceeds import limits');
        }
        workspace = Directory(App.cachePath).createTempSync('cbz_collection_');
        await extractComicCollection(source, workspace, limits: limits);
        var entriesLeft = limits.maxEntries - index!.entryCount;
        var bytesLeft = limits.maxExpandedBytes - index.expandedBytes;
        for (final name in children) {
          checkStop?.call();
          final child = File(path.join(workspace.path, name));
          try {
            if (path.extension(name).toLowerCase() == '.pdf') {
              await _importPdf(
                child,
                registerComic: (comic) => _registerComic(comic, folder: folder),
              );
              count++;
              continue;
            }
            final remaining = ComicArchiveLimits(
              maxEntries: entriesLeft,
              maxExpandedBytes: bytesLeft,
            );
            final childIndex = await inspectComicArchive(
              child,
              limits: remaining,
            );
            // Charge declared expansion before extraction, even if this child
            // fails CRC validation or registration. Never recurse into it.
            entriesLeft -= childIndex.entryCount;
            bytesLeft -= childIndex.expandedBytes;
            checkStop?.call();
            await CBZ.import(
              child,
              extract: (file, output) => extractComicCollection(
                file,
                output,
                allowRootImages: true,
                limits: remaining,
              ),
              registerComic: (comic) => _registerComic(comic, folder: folder),
            );
            count++;
          } on SelectionCancelled {
            rethrow;
          } catch (error, stack) {
            issues.add(
              ComicImportIssue.archive(
                '${source.name} / ${path.basename(name)}',
                error,
                stack,
              ),
            );
          }
        }
      }
    } on SelectionCancelled {
      rethrow;
    } catch (error, stack) {
      issues.add(ComicImportIssue.archive(source.name, error, stack));
    } finally {
      await workspace?.deleteIgnoreError(recursive: true);
    }
    return ComicImportResult(
      succeeded: count > 0,
      importedCount: count,
      issues: issues,
    );
  }

  Future<ComicImportResult> registerComics(
    Map<String?, List<LocalComic>> comics, {
    required bool copy,
  }) {
    _checkActive();
    return _registerComics(comics, copy, []);
  }
}

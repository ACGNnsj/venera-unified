part of 'comic_import_service.dart';

extension ComicImportOperationSources on ComicImportOperation {
  Future<ComicImportResult> directory(
    Directory directory, {
    required bool single,
    required bool copy,
    String? folder,
    void Function(int scanned)? onScanProgress,
    void Function()? onScanComplete,
    void Function(ComicDirectoryCopyProgress)? onCopyProgress,
    void Function()? onRegistering,
  }) async {
    _checkActive();
    final imported = <String?, List<LocalComic>>{folder: []};
    final issues = <ComicImportIssue>[];
    try {
      if (single) {
        String? rejected;
        final comic = await _checkSingleComic(
          directory,
          onRejected: (reason) => rejected = reason,
        );
        if (comic == null) {
          return ComicImportResult(
            succeeded: false,
            issues: [
              ComicImportIssue(ComicImportIssueKind.invalidComic, rejected),
            ],
          );
        }
        imported[folder]!.add(comic);
      } else {
        var scanned = 0;
        await for (final entry in directory.list(followLinks: false)) {
          if (entry is Directory) {
            String? rejected;
            try {
              final comic = await _checkSingleComic(
                entry,
                onRejected: (reason) => rejected = reason,
              );
              if (comic != null) {
                imported[folder]!.add(comic);
              } else {
                issues.add(
                  ComicImportIssue.directory(
                    entry.name,
                    rejected ?? 'Invalid Comic',
                  ),
                );
              }
            } catch (error, stack) {
              issues.add(ComicImportIssue.directory(entry.name, error, stack));
            }
            onScanProgress?.call(++scanned);
          } else if (entry is Link) {
            issues.add(
              ComicImportIssue.directory(
                path.basename(entry.path),
                'Symbolic links are not imported',
              ),
            );
          }
        }
      }
    } catch (error, stack) {
      scanFailed = true;
      issues.add(
        ComicImportIssue(ComicImportIssueKind.scanFailed, error, stack),
      );
    } finally {
      onScanComplete?.call();
    }
    final result = await _registerComics(
      imported,
      copy,
      issues,
      onCopyProgress: onCopyProgress,
      onRegistering: onRegistering,
    );
    if (result.importedCount > 0) return result;
    return ComicImportResult(
      succeeded: false,
      issues: [
        ...result.issues,
        if (imported.values.every((comics) => comics.isEmpty))
          const ComicImportIssue(ComicImportIssueKind.noValidComics),
      ],
      pendingCopies: result.pendingCopies,
    );
  }

  Future<ComicImportResult> ehViewer(
    File database,
    Directory comicSource, {
    required String defaultFolder,
    required bool copy,
    required bool Function() isCancelled,
    void Function()? onScanComplete,
  }) async {
    _checkActive();
    final imported = <String?, List<LocalComic>>{};
    final issues = <ComicImportIssue>[];
    var scanFailed = false;
    try {
      final db = sql.sqlite3.open(database.path, mode: sql.OpenMode.readOnly);
      try {
        final labels = [
          '',
          ...db
              .select('SELECT * FROM DOWNLOAD_LABELS ORDER BY TIME DESC')
              .map((row) => row['LABEL'] as String),
        ];
        for (final label in labels) {
          if (isCancelled()) break;
          final folder = label.isEmpty ? defaultFolder : '(EhViewer)$label';
          final rows = db.select('''
            SELECT * FROM DOWNLOAD_DIRNAME DN
            LEFT JOIN DOWNLOADS DL ON DL.GID = DN.GID
            WHERE DL.LABEL ${label.isEmpty ? 'IS NULL' : '= ?'} AND DL.STATE = 3
            ORDER BY DL.TIME DESC
          ''', label.isEmpty ? const [] : [label]);
          final comics = <LocalComic>[];
          for (final row in rows) {
            if (isCancelled()) break;
            final titleJP = row['TITLE_JPN'] as String? ?? '';
            final time = row['TIME'] as int;
            final comic = await _checkSingleComic(
              Directory(
                FilePath.join(comicSource.path, row['DIRNAME'] as String),
              ),
              title: titleJP.isEmpty ? row['TITLE'] as String : titleJP,
              createTime: time == 0
                  ? DateTime.now()
                  : DateTime.fromMillisecondsSinceEpoch(time),
              tags: [
                const [
                  'MISC',
                  'DOUJINSHI',
                  'MANGA',
                  'ARTISTCG',
                  'GAMECG',
                  'IMAGE SET',
                  'COSPLAY',
                  'ASIAN PORN',
                  'NON-H',
                  'WESTERN',
                ][(log(row['CATEGORY'] as int) / ln2).floor()],
              ],
            );
            if (comic != null) comics.add(comic);
          }
          if (comics.isNotEmpty) {
            (imported[folder] ??= []).addAll(comics);
          }
        }
      } finally {
        db.close();
      }
    } catch (error, stack) {
      issues.add(
        ComicImportIssue(ComicImportIssueKind.scanFailed, error, stack),
      );
    } finally {
      onScanComplete?.call();
    }
    if (isCancelled() || scanFailed) {
      return ComicImportResult(succeeded: false, issues: issues);
    }
    final favorites = _favoritesManager();
    for (final entry in imported.entries) {
      final folder = entry.key;
      if (folder != null &&
          entry.value.isNotEmpty &&
          !favorites.existsFolder(folder)) {
        await favorites.createFolder(folder);
      }
    }
    return _registerComics(imported, copy, issues);
  }
}

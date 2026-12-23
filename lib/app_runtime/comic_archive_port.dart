import 'dart:io';

import 'package:venera_unified/features/local_comics/import_export/cbz.dart';
import 'package:venera_unified/features/local_comics/local.dart';
import 'package:venera_unified/foundation/comic_archive_contract.dart';

/// The managed comic archive port. Each callback forwards types only and
/// never catches errors, so CBZ import failures keep the caller's
/// PersistenceFailure/commitState classification intact.
ComicArchivePort createManagedComicArchivePort() => (
  exportComic: _exportComic,
  importComic: _importComic,
  registerImportedComic: _registerImportedComic,
);

Future<void> _exportComic(ArchiveComicMixin comic, String outputPath) async {
  await CBZ.export(comic as LocalComic, outputPath);
}

Future<ArchiveComicMixin> _importComic(
  File file, {
  ComicArchiveRegister? registerComic,
}) async {
  return CBZ.import(
    file,
    registerComic: registerComic == null
        ? null
        : (comic) => registerComic(comic),
  );
}

Future<void> _registerImportedComic(ArchiveComicMixin comic) {
  final manager = LocalManager();
  final localComic = comic as LocalComic;
  return manager.add(localComic, manager.findValidId(localComic.comicType));
}

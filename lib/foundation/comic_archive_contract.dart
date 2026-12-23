import 'dart:io';

import 'comic_type.dart';

/// Minimal identity a comic must expose to be written to or read from a
/// WebDAV comic archive. The concrete local comic model mixes this in; the
/// sync feature depends only on this contract, never on the local library.
abstract mixin class ArchiveComicMixin {
  String get id;

  String get title;

  ComicType get comicType;
}

/// Exports one comic archive to [outputPath].
typedef ComicArchiveExporter =
    Future<void> Function(ArchiveComicMixin comic, String outputPath);

/// Registers one imported comic in the local library.
typedef ComicArchiveRegister = Future<void> Function(ArchiveComicMixin comic);

/// Imports one archive [file]. When [registerComic] is supplied the importer
/// must invoke it with the imported comic before completing, and must let
/// registration failures propagate unchanged so the caller can classify the
/// commit state.
typedef ComicArchiveImporter =
    Future<ArchiveComicMixin> Function(
      File file, {
      ComicArchiveRegister? registerComic,
    });

/// The local-library operations the archive backup/restore actions need. The
/// composition root supplies the managed implementation; without one, backup
/// and restore fail at the export/import step (after the usual remote
/// checks) while listing, connection tests and deletes keep working.
/// Constructor-injected callbacks take precedence over this port.
typedef ComicArchivePort = ({
  ComicArchiveExporter exportComic,
  ComicArchiveImporter importComic,
  ComicArchiveRegister registerImportedComic,
});

ComicArchivePort? _comicArchivePort;

/// Installs the archive port, or clears it when null.
void configureComicArchivePort(ComicArchivePort? port) {
  _comicArchivePort = port;
}

/// The configured archive port, or null when local archiving is unavailable.
ComicArchivePort? get configuredComicArchivePort => _comicArchivePort;

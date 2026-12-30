import 'dart:convert';

import 'package:archive/archive_io.dart' as archive;
import 'package:flutter_test/flutter_test.dart';
import 'package:venera_unified/features/favorites/favorites_manager.dart';
import 'package:venera_unified/features/local_comics/import_export/comic_import_service.dart';
import 'package:venera_unified/features/local_comics/import_export/document_import.dart';
import 'package:venera_unified/features/local_comics/local.dart';
import 'package:venera_unified/foundation/app.dart';
import 'package:venera_unified/foundation/file_system.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late LocalManager manager;

  setUp(() async {
    root = Directory.systemTemp.createTempSync('archive-pdf-volumes-');
    App.dataPath = root.path;
    App.cachePath = (Directory('${root.path}/cache')..createSync()).path;
    LocalManager.current?.dispose();
    LocalManager(initializeSources: () async {});
    manager = LocalManager();
    await manager.init();
  });

  tearDown(() async {
    await manager.pendingDownloadTaskWrites;
    LocalManager.current?.dispose();
    root.deleteSync(recursive: true);
  });

  List<int> cbzBytes(String pageText) {
    final inner = archive.Archive();
    final bytes = utf8.encode(pageText);
    inner.addFile(archive.ArchiveFile('1.jpg', bytes.length, bytes));
    return archive.ZipEncoder().encodeBytes(inner);
  }

  Future<LocalComic> fakePdfImport(
    File file, {
    Future<void> Function(LocalComic comic)? registerComic,
  }) async {
    final session = DocumentImportSession.start(file.basenameWithoutExt);
    final pagePath = session.pagePath(pageIndex: 1, extension: 'jpg');
    File(pagePath).writeAsStringSync('page:${file.basenameWithoutExt}');
    File('${session.directory.path}/cover.jpg')
        .writeAsStringSync('cover:${file.basenameWithoutExt}');
    final comic = session.finish(
      author: '',
      tags: const [],
      cover: 'cover.jpg',
    );
    await session.output.register(comic, registerComic);
    return comic;
  }

  test(
    'archive restores multiple PDF volumes inside a common folder',
    () async {
      final bundle = archive.Archive()
        ..addFile(
          archive.ArchiveFile.bytes('Series/Vol 10.pdf', utf8.encode('p10')),
        )
        ..addFile(
          archive.ArchiveFile.bytes('Series/Vol 2.pdf', utf8.encode('p2')),
        )
        ..addFile(
          archive.ArchiveFile.bytes('__MACOSX/Series/._Vol 2.pdf', [1]),
        );
      final source = File('${root.path}/series.zip')
        ..writeAsBytesSync(archive.ZipEncoder().encodeBytes(bundle));

      final importedOrder = <String>[];
      final service = ComicImportService(
        localManager: () => manager,
        favoritesManager: LocalFavoritesManager.new,
        importPdf: (file, {registerComic}) {
          importedOrder.add(file.name);
          return fakePdfImport(file, registerComic: registerComic);
        },
      );

      final result = await service.archive(source);
      expect(result.succeeded, isTrue);
      expect(result.importedCount, 2);
      expect(result.issues, isEmpty);
      expect(importedOrder, ['Vol 2.pdf', 'Vol 10.pdf']);
      expect(manager.findByName('Vol 2'), isNotNull);
      expect(manager.findByName('Vol 10'), isNotNull);
      expect(Directory(App.cachePath).listSync(), isEmpty);
    },
  );

  test(
    'archive restores mixed CBZ and PDF volumes and isolates PDF errors',
    () async {
      final bundle = archive.Archive()
        ..addFile(archive.ArchiveFile.bytes('Vol 1.cbz', cbzBytes('cbz-page')))
        ..addFile(archive.ArchiveFile.bytes('Vol 2.pdf', utf8.encode('broken')))
        ..addFile(archive.ArchiveFile.bytes('Vol 3.pdf', utf8.encode('good')));
      final source = File('${root.path}/mixed.zip')
        ..writeAsBytesSync(archive.ZipEncoder().encodeBytes(bundle));

      final service = ComicImportService(
        localManager: () => manager,
        favoritesManager: LocalFavoritesManager.new,
        importPdf: (file, {registerComic}) async {
          if (file.name == 'Vol 2.pdf') {
            throw const FormatException('Corrupted PDF');
          }
          return fakePdfImport(file, registerComic: registerComic);
        },
      );

      final result = await service.archive(source);
      expect(result.succeeded, isTrue);
      expect(result.importedCount, 2);
      expect(result.issues, hasLength(1));
      expect(result.issues.single.kind, ComicImportIssueKind.archiveFailed);
      expect(result.issues.single.sourceName, 'mixed.zip / Vol 2.pdf');
      expect(manager.findByName('Vol 1'), isNotNull);
      expect(manager.findByName('Vol 2'), isNull);
      expect(manager.findByName('Vol 3'), isNotNull);
      expect(Directory(App.cachePath).listSync(), isEmpty);
    },
  );
}

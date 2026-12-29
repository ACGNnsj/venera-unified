import 'package:venera_unified/foundation/persistence_failure.dart';
import 'dart:convert';
import 'dart:async';
import 'package:archive/archive_io.dart' as archive;
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera_unified/app_runtime/comic_archive_port.dart';
import 'package:venera_unified/features/local_comics/import_export/cbz.dart';
import 'package:venera_unified/features/local_comics/import_export/comic_import_service.dart';
import 'package:venera_unified/features/local_comics/import_export/import_comic.dart';
import 'package:venera_unified/foundation/file_selection.dart';
import 'package:venera_unified/foundation/selection_operation.dart';
import 'package:venera_unified/features/favorites/favorites_manager.dart';
import 'package:venera_unified/foundation/comic_type.dart';
import 'package:venera_unified/features/local_comics/local.dart';
import 'package:venera_unified/features/local_comics/local_storage_guard.dart';
import 'package:venera_unified/features/reader/subtitles/archive.dart';
import 'package:venera_unified/features/reader/subtitles/binding.dart';
import 'package:venera_unified/features/reader/subtitles/document.dart';
import 'package:venera_unified/features/reader/subtitles/reading.dart';
import 'package:venera_unified/features/reader/subtitles/store.dart';
import 'package:xml/xml.dart';
import 'package:venera_unified/foundation/app.dart';
import 'package:venera_unified/features/sync/sync.dart';
import 'package:venera_unified/foundation/file_system.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late LocalManager manager;
  setUp(() async {
    root = Directory.systemTemp.createTempSync('cbz-lifecycle-');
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

  test(
    'chapter archive rebinds split translation and preserves unsubtitled originals',
    () async {
      final fixtures = Directory('spec/comic-subtitles/fixtures');
      final embedded = XmlDocument.parse(
        File('${fixtures.path}/three-pages.acbf').readAsStringSync(),
      );
      final binaries = embedded
          .findAllElements('binary', namespace: subtitleNamespace)
          .toList();
      final originals = [
        for (final binary in [binaries[1], binaries[0]])
          base64Decode(binary.innerText),
      ];
      final files = [
        for (final (index, data) in originals.indexed)
          File('${root.path}/source-$index.png')..writeAsBytesSync(data),
      ];
      final chapter = await fingerprintSubtitleImages([
        for (final file in files) 'file://${file.path}',
      ]);
      final revision = SubtitleRevision(
        File('${fixtures.path}/editorial.acbf').readAsBytesSync(),
        File('${fixtures.path}/editorial.pages.json').readAsBytesSync(),
        {},
        null,
      );
      final output = await writeSubtitleArchive(
        Directory('${root.path}/staging')..createSync(),
        revision,
        bindSubtitlePages(revision.parse(), chapter, {}),
        chapter,
      );
      final imported = await CBZ.import(
        output,
        registerComic: (comic) => manager.add(comic, comic.id),
      );
      final urls = await manager.getImages(imported.id, ComicType.local, 1);
      final restored = await fingerprintSubtitleImages(urls);
      expect(
        restored.map((file) => file.digest),
        chapter.map((file) => file.digest),
      );
      final sidecars = (await readArchivedSubtitles(
        File(restored.first.path).parent,
      ))!;
      final document = sidecars.parse();
      expect(document.pages.single.image, '0002.png');
      final hits = ChapterSubtitleIndex(
        '0',
        bindSubtitlePages(document, restored, {}),
      );
      expect(hits.search('Mountain foot', 'en').single.file.number, 2);
      expect(hits.search('peak', 'en-x-poetic').single.area.dialogue, 'foot');
      final invalid = jsonDecode(utf8.decode(sidecars.manifest!)) as Map;
      invalid['requires'] = ['future'];
      expect(
        () => SubtitleDocument.parse(
          sidecars.acbf,
          manifest: utf8.encode(jsonEncode(invalid)),
        ),
        throwsFormatException,
      );
    },
  );

  File book(String name, {int? chapterEnd, bool nested = false}) {
    final contents = archive.Archive();
    final prefix = nested ? 'wrapped/' : '';
    final entries = {
      '${prefix}1.jpg': name,
      '${prefix}metadata.json': jsonEncode({
        'title': name,
        'author': 'Author',
        'tags': ['tag'],
        if (chapterEnd != null)
          'chapters': [
            {'title': 'Chapter', 'start': 1, 'end': chapterEnd},
          ],
      }),
    };
    for (final entry in entries.entries) {
      final bytes = utf8.encode(entry.value);
      contents.addFile(archive.ArchiveFile(entry.key, bytes.length, bytes));
    }
    return File('${root.path}/$name.cbz')
      ..writeAsBytesSync(archive.ZipEncoder().encodeBytes(contents));
  }

  File ordinaryBook(String name, [Map<String, List<int>> extras = const {}]) {
    final contents = archive.Archive();
    for (final page in ['10.jpg', 'cover.png', '2.jpg', '1.jpg']) {
      contents.addFile(archive.ArchiveFile.bytes(page, utf8.encode(page)));
    }
    for (final entry in extras.entries) {
      contents.addFile(archive.ArchiveFile.bytes(entry.key, entry.value));
    }
    return File('${root.path}/$name.cbz')
      ..writeAsBytesSync(archive.ZipEncoder().encodeBytes(contents));
  }

  Future<LocalComic> importOrdinary(File input) async {
    final comic = await CBZ.import(
      input,
      registerComic: (comic) => manager.add(comic, comic.id),
    );
    final originals = await fingerprintSubtitleImages(
      await manager.getImages(comic.id, ComicType.local, 1),
    );
    expect(originals.map((file) => file.digest), [
      for (final page in ['1.jpg', '2.jpg', '10.jpg'])
        sha256.convert(utf8.encode(page)).toString(),
    ]);
    expect(await comic.coverFile.readAsBytes(), utf8.encode('cover.png'));
    final owner = manager.subtitleOwner(comic.id)!;
    expect(SubtitleStore('${root.path}/local.db').chapters(owner.key), isEmpty);
    return comic;
  }

  test(
    'ordinary CBZ round trip keeps natural order, cover and original bytes',
    () async {
      final comic = await importOrdinary(ordinaryBook('ordinary'));
      final exported = await CBZ.export(comic, '${root.path}/roundtrip.cbz');
      final bundle = archive.ZipDecoder().decodeBytes(
        exported.readAsBytesSync(),
      );
      expect(bundle.findFile('book.acbf'), isNull);
      expect(bundle.findFile('book.pages.json'), isNull);
      expect(bundle.findFile('cover.png')!.content, utf8.encode('cover.png'));
      for (final (index, page) in ['1.jpg', '2.jpg', '10.jpg'].indexed) {
        expect(
          bundle.findFile('000${index + 1}.jpg')!.content,
          utf8.encode(page),
        );
      }
      await Directory(comic.baseDir).rename('${root.path}/first-import');
      manager.remove(comic.id, ComicType.local);
      await importOrdinary(exported);
    },
  );

  test(
    'bad or missing sidecars cannot change pages or create a mount',
    () async {
      final acbf = File(
        'spec/comic-subtitles/fixtures/three-pages.acbf',
      ).readAsBytesSync();
      final mismatch = utf8.encode(jsonEncode({'acbfSha256': 'wrong'}));
      final missing = await importOrdinary(
        ordinaryBook('missing', {'book.pages.json': mismatch}),
      );
      expect(await readArchivedSubtitles(Directory(missing.baseDir)), isNull);
      final malformed = await importOrdinary(
        ordinaryBook('malformed', {'book.acbf': utf8.encode('<broken')}),
      );
      final damaged = await readArchivedSubtitles(Directory(malformed.baseDir));
      expect(damaged!.parse, throwsA(isA<Exception>()));
      final mismatched = await importOrdinary(
        ordinaryBook('mismatched', {
          'book.acbf': acbf,
          'book.pages.json': mismatch,
        }),
      );
      final preserved = await readArchivedSubtitles(
        Directory(mismatched.baseDir),
      );
      expect(preserved!.acbf, acbf);
      expect(preserved.manifest, mismatch);
      expect(preserved.parse, throwsFormatException);
      final exported = await CBZ.export(mismatched, '${root.path}/plain.cbz');
      final plain = archive.ZipDecoder().decodeBytes(
        exported.readAsBytesSync(),
      );
      expect(plain.findFile('book.acbf'), isNull);
      expect(plain.findFile('book.pages.json'), isNull);
    },
  );

  test(
    'an oversized subtitle file does not block an ordinary CBZ import',
    () async {
      final comic = await CBZ.import(
        File('${root.path}/oversized.cbz'),
        extract: (_, directory) async {
          File('${directory.path}/1.jpg').writeAsStringSync('original');
          final file = File(
            '${directory.path}/book.acbf',
          ).openSync(mode: FileMode.write);
          try {
            file.truncateSync(const SubtitleLimits().bytes + 1);
          } finally {
            file.closeSync();
          }
        },
        registerComic: (comic) => manager.add(comic, comic.id),
      );
      final images = await manager.getImages(comic.id, ComicType.local, 1);
      expect(
        File(CBZ.localFilePathFromImageUri(images.single)).readAsStringSync(),
        'original',
      );
      expect(await readArchivedSubtitles(Directory(comic.baseDir)), isNull);
    },
  );

  for (final cover in ['front.png', 'cover.png', '003.png']) {
    test(
      'an independent $cover survives CBZ import, chapter flattening and export',
      () async {
        final fixtures = Directory('spec/comic-subtitles/fixtures');
        final embedded = XmlDocument.parse(
          File('${fixtures.path}/three-pages.acbf').readAsStringSync(),
        );
        final pictures = embedded
            .findAllElements('binary', namespace: subtitleNamespace)
            .map((node) => base64Decode(node.innerText))
            .toList();
        final xml = XmlDocument.parse(
          File('${fixtures.path}/editorial.acbf').readAsStringSync(),
        );
        xml
            .findAllElements('coverpage', namespace: subtitleNamespace)
            .single
            .findElements('image', namespace: subtitleNamespace)
            .single
            .setAttribute('href', cover);
        final acbf = utf8.encode(xml.toXmlString());
        final manifest =
            jsonDecode(
                  File(
                    '${fixtures.path}/editorial.pages.json',
                  ).readAsStringSync(),
                )
                as Map;
        manifest['acbfSha256'] = sha256.convert(acbf).toString();
        final bundle = archive.Archive()
          ..addFile(archive.ArchiveFile.bytes('002.png', pictures[1]))
          ..addFile(archive.ArchiveFile.bytes('001.png', pictures.first))
          ..addFile(archive.ArchiveFile.bytes(cover, pictures.last))
          ..addFile(archive.ArchiveFile.bytes('book.acbf', acbf))
          ..addFile(
            archive.ArchiveFile.bytes(
              'book.pages.json',
              utf8.encode(jsonEncode(manifest)),
            ),
          );
        final input = File('${root.path}/cover-chapter.cbz')
          ..writeAsBytesSync(archive.ZipEncoder().encodeBytes(bundle));
        final comic = await CBZ.import(
          input,
          registerComic: (comic) => manager.add(comic, comic.id),
        );
        final chapter = await fingerprintSubtitleImages(
          await manager.getImages(comic.id, ComicType.local, 1),
        );
        expect(chapter.map((page) => page.digest), [
          for (final picture in pictures.take(2))
            sha256.convert(picture).toString(),
        ]);
        expect(await comic.coverFile.readAsBytes(), pictures.last);
        final revision = (await readArchivedSubtitles(
          File(chapter.first.path).parent,
        ))!;
        expect(revision.parse().covers, ['cover.png']);
        expect(
          revision.parse().pages.single.image,
          File(chapter.first.path).name,
        );
        final output = await writeSubtitleArchive(
          Directory('${root.path}/export')..createSync(),
          revision,
          bindSubtitlePages(revision.parse(), chapter, {}),
          chapter,
          libraryCoverPath: comic.coverFile.path,
        );
        final exported = archive.ZipDecoder().decodeBytes(
          output.readAsBytesSync(),
        );
        final published = SubtitleDocument.parse(
          exported.findFile('book.acbf')!.content,
          manifest: exported.findFile('book.pages.json')!.content,
        );
        expect(published.covers, ['cover.png']);
        expect(
          exported.findFile(published.covers.single)!.content,
          pictures.last,
        );
        expect(
          exported.findFile(published.pages.single.image)!.content,
          pictures.first,
        );
        expect(exported.findFile('0002.png')!.content, pictures[1]);
      },
    );
  }

  test(
    'a chapter with only ACBF retains its basic text for offline mounting',
    () async {
      final acbf = File(
        'spec/comic-subtitles/fixtures/three-pages.acbf',
      ).readAsBytesSync();
      final bundle = archive.Archive()
        ..addFile(archive.ArchiveFile.bytes('book.acbf', acbf));
      final images = XmlDocument.parse(
        utf8.decode(acbf),
      ).findAllElements('binary', namespace: subtitleNamespace);
      for (final (index, image) in images.indexed) {
        bundle.addFile(
          archive.ArchiveFile.bytes(
            '${index + 1}.png',
            base64Decode(image.innerText),
          ),
        );
      }
      final input = File('${root.path}/basic.cbz')
        ..writeAsBytesSync(archive.ZipEncoder().encodeBytes(bundle));
      final comic = await CBZ.import(
        input,
        registerComic: (comic) => manager.add(comic, comic.id),
      );
      final chapter = await fingerprintSubtitleImages(
        await manager.getImages(comic.id, ComicType.local, 1),
      );
      final revision = (await readArchivedSubtitles(
        File(chapter.first.path).parent,
      ))!;
      expect(revision.manifest, isNull);
      final index = ChapterSubtitleIndex(
        '0',
        bindSubtitlePages(revision.parse(), chapter, {}),
      );
      expect(index.search('脚下', 'zh').single.file.number, 1);
    },
  );

  for (final name in [
    '[Sample Artist \u2013 V.24 black and white part01 (53p).zip].zip',
    'Sample24.zip',
    '[Sample Artist .25 in the camping car part02 (51p).zip].zip',
  ]) {
    test(
      'archive display name $name stays visible and readable after reopening',
      () async {
        final contents = archive.Archive();
        for (final page in ['2.jpg', '1.jpg']) {
          final bytes = utf8.encode(page);
          contents.addFile(archive.ArchiveFile(page, bytes.length, bytes));
        }
        final input = File('${root.path}/$name')
          ..writeAsBytesSync(archive.ZipEncoder().encodeBytes(contents));
        final service = ComicImportService(
          localManager: () => manager,
          favoritesManager: LocalFavoritesManager.new,
        );
        await CBZ.import(input, registerComic: service.registerComic);
        final title = name.substring(0, name.lastIndexOf('.'));
        Future<void> readable() async {
          final saved = manager.getComics(LocalSortType.name).single;
          expect(saved.title, title);
          expect(manager.findByName(title), isNotNull);
          expect(saved.coverFile.readAsStringSync(), '1.jpg');
          final images = await manager.getImages(saved.id, ComicType.local, 1);
          expect(images, hasLength(2));
          expect(
            File(images.first.replaceFirst('file://', '')).readAsStringSync(),
            '1.jpg',
          );
        }

        await readable();
        await manager.pendingDownloadTaskWrites;
        manager.dispose();
        manager = LocalManager(initializeSources: () async {});
        await manager.init();
        await readable();
        expect(input.existsSync(), isTrue);
      },
    );
  }

  test('separate chapter export writes one cbz per chapter', () async {
    final contents = archive.Archive();
    void add(String name, String text) {
      final bytes = utf8.encode(text);
      contents.addFile(archive.ArchiveFile(name, bytes.length, bytes));
    }

    add('1.jpg', 'c1p1');
    add('2.jpg', 'c1p2');
    add('3.jpg', 'c2p1');
    add(
      'metadata.json',
      jsonEncode({
        'title': 'Split Book',
        'author': 'Author',
        'tags': ['tag'],
        'chapters': [
          {'title': 'Chapter A', 'start': 1, 'end': 2},
          {'title': 'Chapter B', 'start': 3, 'end': 3},
        ],
      }),
    );
    final input = File('${root.path}/split-source.cbz')
      ..writeAsBytesSync(archive.ZipEncoder().encodeBytes(contents));
    final service = ComicImportService(
      localManager: () => manager,
      favoritesManager: LocalFavoritesManager.new,
    );
    await CBZ.import(input, registerComic: service.registerComic);
    final comic = manager.getComics(LocalSortType.name).single;
    expect(comic.downloadedChapters, hasLength(2));

    final output = await CBZ.exportSeparate(comic, '${root.path}/split.zip');
    final volumes =
        archive.ZipDecoder()
            .decodeBytes(output.readAsBytesSync())
            .files
            .where((file) => file.name.endsWith('.cbz'))
            .toList()
          ..sort((a, b) => a.name.compareTo(b.name));
    expect(volumes, hasLength(2));

    final titles = <String>[];
    final pageCounts = <int>[];
    for (final volume in volumes) {
      final inner = archive.ZipDecoder().decodeBytes(
        volume.content as List<int>,
      );
      final meta =
          jsonDecode(
                utf8.decode(
                  inner.findFile('metadata.json')!.content as List<int>,
                ),
              )
              as Map;
      titles.add((meta['chapters'] as List).first['title'] as String);
      pageCounts.add(
        inner.files
            .where(
              (entry) =>
                  entry.name.endsWith('.jpg') &&
                  !entry.name.startsWith('cover.'),
            )
            .length,
      );
    }
    expect(titles, ['Chapter A', 'Chapter B']);
    expect(pageCounts, [2, 1]);
  });
  test(
    'WebDAV restore keeps the real archive importer guarded until registration',
    () async {
      final gate = Completer<void>();
      final registering = Completer<void>();
      final backup = ComicBackupManager(
        operations: _ArchiveDownloadOps(book('Restored')),
        readConfig: _backupConfig,
        importComic: (file, {registerComic}) => CBZ.import(
          file,
          registerComic: registerComic == null
              ? null
              : (comic) => registerComic(comic),
        ),
        registerImportedComic: (comic) async {
          registering.complete();
          await gate.future;
          await manager.add(comic as LocalComic, comic.id);
        },
      );
      final restoring = backup.restore([
        BackupFile(name: 'Restored.cbz', size: 1, modified: DateTime(2024)),
      ]);
      try {
        await registering.future;
        await expectLater(
          manager.runWithExclusiveStorage(() async {}),
          throwsA(isA<LocalComicStorageBusy>()),
        );
        gate.complete();
        final result = await restoring;
        expect(result.success, 1);
        expect(result.failed, 0);
        expect(manager.findByName('Restored'), isNotNull);
        expect(Directory(App.cachePath).listSync(), isEmpty);
      } finally {
        if (!gate.isCompleted) gate.complete();
        await restoring;
      }
    },
  );

  test(
    'storage protects archive extraction through awaited registration',
    () async {
      final migrationGate = Completer<void>();
      final registrationGate = Completer<void>();
      final registering = Completer<LocalComic>();
      final exclusive = manager.runWithExclusiveStorage(
        () => migrationGate.future,
      );
      final importing = CBZ.import(
        book('Guarded'),
        registerComic: (comic) async {
          registering.complete(comic);
          await registrationGate.future;
          await manager.add(comic, comic.id);
        },
      );
      addTearDown(() async {
        if (!migrationGate.isCompleted) migrationGate.complete();
        if (!registrationGate.isCompleted) registrationGate.complete();
        await exclusive;
        await importing;
      });
      await pumpEventQueue();
      expect(Directory(App.cachePath).listSync(), isEmpty);
      expect(registering.isCompleted, isFalse);
      migrationGate.complete();
      await exclusive;
      await registering.future;
      expect(manager.findByName('Guarded'), isNull);
      await expectLater(
        manager.runWithExclusiveStorage(() async {}),
        throwsA(isA<LocalComicStorageBusy>()),
      );
      registrationGate.complete();
      await importing;
      expect(manager.findByName('Guarded'), isNotNull);
      await manager.runWithExclusiveStorage(() async {});
    },
  );

  test('managed comic archive port round-trips a local comic', () async {
    final port = createManagedComicArchivePort();
    final imported = await port.importComic(
      book('PortBook'),
      registerComic: port.registerImportedComic,
    );
    expect(imported.title, 'PortBook');
    final saved = manager.findByName(imported.title);
    expect(saved, isNotNull);

    final exported = File('${root.path}/port-export.cbz');
    await port.exportComic(saved!, exported.path);
    expect(await exported.length(), greaterThan(0));
    final secondRoot = Directory('${root.path}/second')..createSync();
    App.dataPath = secondRoot.path;
    App.cachePath = secondRoot.path;
    LocalManager.current?.dispose();
    LocalManager(initializeSources: () async {});
    final secondManager = LocalManager();
    await secondManager.init();
    final exportedComic = await port.importComic(
      exported,
      registerComic: port.registerImportedComic,
    );
    expect(exportedComic.title, 'PortBook');
    expect(secondManager.findByName('PortBook'), isNotNull);
  });

  test(
    'backup restore reports a failed acknowledgement without deleting saved pages',
    () async {
      final error = StateError('restore acknowledgement failed');
      var registrations = 0;
      final backup = ComicBackupManager(
        operations: _ArchiveDownloadOps(book('Restored')),
        readConfig: _backupConfig,
        importComic: (file, {registerComic}) => CBZ.import(
          file,
          registerComic: registerComic == null
              ? null
              : (comic) => registerComic(comic),
        ),
        registerImportedComic: (comic) async {
          registrations++;
          await manager.add(comic as LocalComic, comic.id);
          throw error;
        },
      );
      final batch = backup.createRestoreBatch([
        BackupFile(name: 'Restored.cbz', size: 1, modified: DateTime(2024)),
      ]);
      addTearDown(batch.dispose);
      await batch.run();
      final result = BackupResult.fromBatch(batch);
      expect(result.success, 0);
      expect(result.failed, 1);
      expect(batch.items.single.canRetry, isFalse);
      await batch.run(retryFailed: true);
      await batch.run();
      expect(registrations, 1);
      expect(manager.getComics(LocalSortType.name), hasLength(1));
      expect(
        result.failures.single.error,
        isA<PersistenceFailure>()
            .having(
              (failure) => failure.commitState,
              'state',
              PersistenceCommitState.unknown,
            )
            .having((failure) => failure.cause, 'cause', same(error)),
      );
      final saved = manager.findByName('Restored')!;
      expect(
        File(
          '${manager.path}/${saved.directory}/${saved.cover}',
        ).readAsStringSync(),
        'Restored',
      );
      expect(Directory(App.cachePath).listSync(), isEmpty);
    },
  );

  test('registration error removes archive output and permits retry', () async {
    final error = PersistenceFailure(
      commitState: PersistenceCommitState.notCommitted,
      cause: StateError('registration rejected'),
      stackTrace: StackTrace.current,
    );
    await expectLater(
      CBZ.import(book('Register'), registerComic: (_) async => throw error),
      throwsA(same(error)),
    );
    expect(Directory('${manager.path}/Register').existsSync(), isFalse);
    expect(Directory(App.cachePath).listSync(), isEmpty);
    await manager.runWithExclusiveStorage(() async {});
    await CBZ.import(
      book('Register'),
      registerComic: (comic) => manager.add(comic, comic.id),
    );
    expect(manager.findByName('Register'), isNotNull);
  });

  test(
    'concurrent archives retain separate workspaces, pages and awaited covers',
    () async {
      final comics = await Future.wait([
        CBZ.import(book('First', nested: true)),
        CBZ.import(book('Second', chapterEnd: 1)),
      ]);
      for (final comic in comics) {
        final output = '${manager.path}/${comic.directory}';
        expect(File('$output/${comic.cover}').readAsStringSync(), comic.title);
        final page = comic.hasChapters ? '0/1.jpg' : '1.jpg';
        expect(File('$output/$page').readAsStringSync(), comic.title);
        expect(comic.subtitle, 'Author');
        expect(comic.tags, ['tag']);
      }
      expect(comics.last.chapters!.ids, ['0']);
      expect(Directory(App.cachePath).listSync(), isEmpty);
    },
  );

  test(
    'failure after cover copy cleans owned output and permits retry',
    () async {
      await expectLater(
        CBZ.import(book('Retry', chapterEnd: 2)),
        throwsRangeError,
      );
      expect(Directory('${manager.path}/Retry').existsSync(), isFalse);
      expect(Directory(App.cachePath).listSync(), isEmpty);
      final comic = await CBZ.import(book('Retry', chapterEnd: 1));
      expect(
        File(
          '${manager.path}/${comic.directory}/${comic.cover}',
        ).readAsStringSync(),
        'Retry',
      );
    },
  );

  test(
    'existing empty directory or file is never adopted or removed',
    () async {
      final directory = Directory('${manager.path}/Occupied')..createSync();
      await expectLater(
        CBZ.import(book('Occupied')),
        throwsA(isA<FileSystemException>()),
      );
      expect(directory.existsSync(), isTrue);
      expect(directory.listSync(), isEmpty);
      directory.deleteSync();
      final existing = File(directory.path)..writeAsStringSync('keep');
      await expectLater(
        CBZ.import(book('Occupied')),
        throwsA(isA<FileSystemException>()),
      );
      expect(existing.readAsStringSync(), 'keep');
      expect(Directory(App.cachePath).listSync(), isEmpty);
    },
  );

  test(
    'single file CBZ stages the document before the asynchronous extraction',
    () async {
      final document = book('Staged');
      final revocable = _RevocableDocument(document);
      final selection = _DocumentSelection(revocable);
      final importer = ImportComic(
        service: ComicImportService(
          localManager: () => manager,
          favoritesManager: LocalFavoritesManager.new,
        ),
      );
      final operation = SelectionOperation();
      final imported = await operation.run((operation) async {
        await operation.pickFile(() async => selection);
        return importer.importSingleCbz(operation, selection);
      });
      expect(imported, isTrue);
      // The grant was revoked right after the stable copy was taken, so
      // the extraction could only succeed from the staged copy.
      expect(revocable.revoked, isTrue);
      expect(document.existsSync(), isFalse);
      expect(manager.findByName('Staged'), isNotNull);
      expect(Directory(App.cachePath).listSync(), isEmpty);
    },
  );

  test(
    'a failed single file CBZ import still removes the staged copy',
    () async {
      final document = File('${root.path}/Broken.cbz')
        ..writeAsStringSync('not an archive');
      final revocable = _RevocableDocument(document);
      final selection = _DocumentSelection(revocable);
      final importer = ImportComic(
        service: ComicImportService(
          localManager: () => manager,
          favoritesManager: LocalFavoritesManager.new,
        ),
      );
      final operation = SelectionOperation();
      final imported = await operation.run((operation) async {
        await operation.pickFile(() async => selection);
        return importer.importSingleCbz(operation, selection);
      });
      expect(imported, isFalse);
      expect(revocable.revoked, isTrue);
      expect(Directory(App.cachePath).listSync(), isEmpty);
    },
  );

  test('the batch import still reads the picked archives in place', () async {
    final directory = Directory('${root.path}/batch')..createSync();
    book('Batch').copySync('${directory.path}/Batch.cbz');
    final service = ComicImportService(
      localManager: () => manager,
      favoritesManager: LocalFavoritesManager.new,
    );
    final result = await service.archives(directory);
    expect(result.importedCount, 1);
    expect(File('${directory.path}/Batch.cbz').existsSync(), isTrue);
    expect(Directory(App.cachePath).listSync(), isEmpty);
  });
}

BackupConfig _backupConfig() => BackupConfig(
  url: 'https://backup.example.test',
  user: 'test',
  pass: 'test',
  remotePath: '/backup',
);

/// A SAF document whose grant disappears as soon as it is read or copied.
class _RevocableDocument extends Fake implements File {
  _RevocableDocument(this.source);

  final File source;
  bool revoked = false;

  void _revoke() {
    if (revoked) return;
    revoked = true;
    if (source.existsSync()) source.deleteSync();
  }

  @override
  String get path => source.path;

  @override
  bool existsSync() => source.existsSync();

  @override
  int lengthSync() => source.lengthSync();

  @override
  Future<File> copy(String newPath) async {
    final copied = await source.copy(newPath);
    _revoke();
    return copied;
  }

  @override
  Stream<List<int>> openRead([int? start, int? end]) {
    _revoke();
    return source.openRead(start, end);
  }
}

/// A document selection that hands out the revocable SAF proxy path.
class _DocumentSelection extends FileSelection {
  _DocumentSelection(this.document)
    : super.androidDocument(uri: 'content://book.cbz', name: 'book.cbz');

  final File document;

  @override
  Future<File> prepare() async => document;
}

class _ArchiveDownloadOps implements ComicBackupWebDavOps {
  _ArchiveDownloadOps(this.archiveFile);
  final File archiveFile;

  @override
  Future<void> downloadFile(
    BackupConfig config,
    String remotePath,
    String localPath,
  ) async {
    await archiveFile.copy(localPath);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

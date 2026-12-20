import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:venera_unified/features/comic_source/models.dart';
import 'package:venera_unified/features/local_comics/import_export/export_chapters.dart';
import 'package:venera_unified/features/local_comics/local_chapter_storage.dart';
import 'package:venera_unified/features/local_comics/local_comic_model.dart';
import 'package:venera_unified/foundation/comic_type.dart';

LocalComic _comic({
  required Map<String, String> chapters,
  required List<String> downloaded,
}) => LocalComic(
  id: 'book',
  title: 'Book',
  subtitle: '',
  tags: const [],
  directory: 'book',
  chapters: ComicChapters(chapters),
  cover: 'cover.jpg',
  comicType: ComicType.local,
  downloadedChapters: downloaded,
  createdAt: DateTime(2026, 1, 1),
);

void main() {
  late Directory root;

  setUp(() {
    root = Directory.systemTemp.createTempSync('export-chapters-');
  });

  tearDown(() {
    if (root.existsSync()) root.deleteSync(recursive: true);
  });

  void makeChapterDir(String id) {
    Directory('${root.path}/${localChapterDirectoryName(id)}').createSync();
  }

  test('keeps canonical chapter order and skips missing directories', () {
    makeChapterDir('c1');
    makeChapterDir('c2');
    final comic = _comic(
      chapters: {'c1': 'One', 'c2': 'Two', 'c3': 'Three'},
      // Completion order, not chapter order; c3 is marked but gone on disk.
      downloaded: ['c3', 'c2', 'c1'],
    );
    expect(availableExportChapters(comic, baseDir: root.path, format: 'EPUB'), [
      'c1',
      'c2',
    ]);
  });

  test('ignores downloaded ids that are not in the chapter list', () {
    makeChapterDir('c1');
    final comic = _comic(chapters: {'c1': 'One'}, downloaded: ['orphan', 'c1']);
    expect(availableExportChapters(comic, baseDir: root.path, format: 'CBZ'), [
      'c1',
    ]);
  });

  test('throws with the comic title when nothing is left on disk', () {
    final comic = _comic(
      chapters: {'c1': 'One', 'c2': 'Two'},
      downloaded: ['c1', 'c2'],
    );
    expect(
      () => availableExportChapters(comic, baseDir: root.path, format: 'PDF'),
      throwsA(
        isA<StateError>().having(
          (error) => error.message,
          'message',
          allOf(contains('Book'), contains('re-download')),
        ),
      ),
    );
  });

  test('returns a repeated chapter id once', () {
    makeChapterDir('c1');
    final comic = LocalComic(
      id: 'book',
      title: 'Book',
      subtitle: '',
      tags: const [],
      directory: 'book',
      chapters: ComicChapters.grouped({
        'Group A': {'c1': 'One'},
        'Group B': {'c1': 'Again'},
      }),
      cover: 'cover.jpg',
      comicType: ComicType.local,
      downloadedChapters: ['c1'],
      createdAt: DateTime(2026, 1, 1),
    );
    expect(availableExportChapters(comic, baseDir: root.path, format: 'CBZ'), [
      'c1',
    ]);
  });
}

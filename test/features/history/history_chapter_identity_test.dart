import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:venera_unified/features/comic_source/comic_source_api.dart';
import 'package:venera_unified/features/history/history_api.dart';
import 'package:venera_unified/features/history/history_repository.dart';
import 'package:venera_unified/features/reader/reader_entry_loader.dart';

History history({int ep = 1, int page = 1, int? group, String? chapterId}) =>
    History.fromMap({
      'id': 'comic',
      'type': 0,
      'title': 'Book',
      'subtitle': 'Author',
      'cover': 'cover',
      'time': 1000,
      'ep': ep,
      'page': page,
      'readEpisode': <String>[],
      'chapter_group': group,
      'chapter_id': chapterId,
    });

void main() {
  test('a chapter id survives a catalog reorder', () {
    const before = ComicChapters({'a': 'A', 'b': 'B', 'c': 'C'});
    const after = ComicChapters({'new': 'New', 'a': 'A', 'b': 'B'});
    final saved = history(ep: 2, page: 7, chapterId: 'b');

    expect(saved.resolveChapter(before), 2);
    expect(saved.resolveChapter(after), 3);
  });

  test('a missing chapter id is unresolved instead of guessed', () {
    const chapters = ComicChapters({'a': 'A', 'b': 'B'});
    expect(history(ep: 2, chapterId: 'gone').resolveChapter(chapters), isNull);
    // An id that appears twice cannot identify one chapter.
    expect(
      history(chapterId: 'dup').resolveChapter(
        const ComicChapters.grouped({
          'one': {'dup': 'D'},
          'two': {'dup': 'D'},
        }),
      ),
      isNull,
    );
  });

  test('legacy rows without an id flatten their saved group', () {
    const chapters = ComicChapters.grouped({
      'one': {'a': 'A', 'b': 'B'},
      'two': {'c': 'C'},
    });
    expect(history(ep: 1, group: 2).resolveChapter(chapters), 3);
    expect(history(ep: 9).resolveChapter(chapters), isNull);
    expect(history(ep: 1).resolveChapter(null), isNull);
  });

  test('the reader start prefers identity and flags an unresolvable row', () {
    const chapters = ComicChapters({'a': 'A', 'b': 'B', 'c': 'C'});
    final saved = history(ep: 1, page: 4, chapterId: 'c');

    final start = resolveReaderChapterStart(history: saved, chapters: chapters);
    expect(start, (chapter: 3, group: null, unresolved: false));

    final lost = resolveReaderChapterStart(
      history: history(ep: 2, page: 4, chapterId: 'gone'),
      chapters: chapters,
    );
    expect(lost, (chapter: null, group: null, unresolved: true));

    // An explicit target wins over saved state.
    expect(
      resolveReaderChapterStart(
        history: saved,
        initialEp: 1,
        chapters: chapters,
      ),
      (chapter: 1, group: null, unresolved: false),
    );
    // Nothing saved means the first chapter, not an error.
    expect(
      resolveReaderChapterStart(
        history: History.fromMap({
          'id': 'comic',
          'type': 0,
          'title': 'Book',
          'subtitle': '',
          'cover': '',
          'time': 0,
          'ep': 0,
          'page': 0,
          'readEpisode': <String>[],
        }),
        chapters: chapters,
      ),
      (chapter: 1, group: null, unresolved: false),
    );
  });

  test('chapter identity round-trips through storage', () {
    final db = sqlite3.openInMemory();
    addTearDown(db.close);
    final repository = HistoryRepository(db)..initialize();

    repository.writeProgress(history(ep: 2, page: 5, chapterId: 'b'));
    expect(repository.find('comic', 0)!.chapterId, 'b');

    // The migration must add the column to an existing table without losing
    // rows written by the older schema.
    final legacy = sqlite3.openInMemory();
    addTearDown(legacy.close);
    legacy.execute('''
      CREATE TABLE history (
        id TEXT, type INT, title TEXT, subtitle TEXT, cover TEXT, time INT,
        ep INT, page INT, readEpisode TEXT, max_page INT,
        PRIMARY KEY (id, type)
      );
    ''');
    legacy.execute('''
      INSERT INTO history VALUES ('old', 0, 'Old', '', '', 1, 3, 2, '', 9);
    ''');
    final migrated = HistoryRepository(legacy)..initialize();
    final row = migrated.find('old', 0)!;
    expect(row.ep, 3);
    expect(row.page, 2);
    expect(row.chapterId, isNull);
  });
}

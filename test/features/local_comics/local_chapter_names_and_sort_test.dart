import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:venera_saf/venera_saf.dart';
import 'package:venera_unified/features/comic_source/comic_source_api.dart';
import 'package:venera_unified/features/local_comics/local.dart';
import 'package:venera_unified/foundation/comic_type.dart';
import 'package:venera_unified/foundation/file_system.dart' show FilePath;
import 'package:venera_unified/foundation/history_model.dart';
import 'package:venera_unified/foundation/history_repository.dart';

LocalComic _comic({
  required String id,
  required String title,
  required DateTime createdAt,
  ComicType comicType = ComicType.local,
  ComicChapters? chapters,
  List<String> downloadedChapters = const [],
}) {
  return LocalComic(
    id: id,
    title: title,
    subtitle: '',
    tags: const [],
    directory: 'comic_$id',
    chapters: chapters,
    cover: 'cover.jpg',
    comicType: comicType,
    downloadedChapters: downloadedChapters,
    createdAt: createdAt,
  );
}

void main() {
  group('venera_chapters.json persistence', () {
    late Directory tempDir;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('venera_chapters_test_');
    });

    tearDown(() {
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    });

    test('writes, reads, and orders chapter names from JSON', () async {
      final comic = _comic(
        id: '1',
        title: 'Demo',
        createdAt: DateTime(2026, 1, 1),
        chapters: const ComicChapters({
          'ch:10': 'Prologue',
          'ch:2': 'Chapter 2: Arrival',
          'ch:1': 'Chapter 1: Start',
        }),
        downloadedChapters: const ['ch:10', 'ch:1'],
      );

      await writeLocalChapterNames(comic, baseDir: tempDir.path);
      final read = await readLocalChapterNames(tempDir);
      expect(read, equals({'ch_10': 'Prologue', 'ch_1': 'Chapter 1: Start'}));

      final discovered = ['extra_2', 'ch_1', 'extra_1', 'ch_10'];
      sortChapterNamesBy(discovered, (name) => name, read);
      expect(discovered, equals(['ch_10', 'ch_1', 'extra_1', 'extra_2']));
    });

    test('deletes mapping file when no downloaded chapters remain', () async {
      final comic = _comic(
        id: '2',
        title: 'Cleanup',
        createdAt: DateTime(2026, 1, 1),
        chapters: const ComicChapters({'1': 'First'}),
        downloadedChapters: const ['1'],
      );
      await writeLocalChapterNames(comic, baseDir: tempDir.path);
      final file = File(FilePath.join(tempDir.path, localChapterMapFileName));
      expect(await file.exists(), isTrue);

      final empty = _comic(
        id: '2',
        title: 'Cleanup',
        createdAt: DateTime(2026, 1, 1),
        chapters: const ComicChapters({'1': 'First'}),
        downloadedChapters: const [],
      );
      await writeLocalChapterNames(empty, baseDir: tempDir.path);
      expect(await file.exists(), isFalse);
    });

    test('ignores malformed or non-map JSON safely', () async {
      final file = File(FilePath.join(tempDir.path, localChapterMapFileName));
      await file.writeAsString('{broken json');
      expect(await readLocalChapterNames(tempDir), isEmpty);

      await file.writeAsString('["not", "a", "map"]');
      expect(await readLocalChapterNames(tempDir), isEmpty);
    });
  });

  group('local comic sorting by effective time', () {
    test('defaults unknown sort value to timeDesc', () {
      expect(
        LocalSortType.fromString('unknown'),
        equals(LocalSortType.timeDesc),
      );
      expect(LocalSortType.fromString('name'), equals(LocalSortType.name));
      expect(
        LocalSortType.fromString('time_asc'),
        equals(LocalSortType.timeAsc),
      );
    });

    test('sorts by last read time with createdAt fallback', () {
      final a = _comic(
        id: '10',
        title: 'Alpha',
        createdAt: DateTime(2026, 1, 1),
      );
      final b = _comic(
        id: '20',
        title: 'Beta',
        createdAt: DateTime(2026, 1, 5),
      );
      final c = _comic(
        id: '30',
        title: 'Gamma',
        createdAt: DateTime(2026, 1, 3),
      );

      final historyTimes = <(String, int), DateTime>{
        ('10', ComicType.local.value): DateTime(2026, 1, 10),
      };

      final desc = LocalManager.sortComicsByDisplayTime(
        [a, b, c],
        descending: true,
        historyTimes: historyTimes,
      );
      expect(desc.map((item) => item.id).toList(), equals(['10', '20', '30']));

      final asc = LocalManager.sortComicsByDisplayTime(
        [a, b, c],
        descending: false,
        historyTimes: historyTimes,
      );
      expect(asc.map((item) => item.id).toList(), equals(['30', '20', '10']));
    });

    test('formats display timestamp as YYYY-MM-DD HH:MM', () {
      final dt = DateTime(2026, 4, 7, 9, 5);
      expect(formatLocalComicTime(dt), equals('2026-04-07 09:05'));
    });

    test('HistoryRepository.getAllTimes returns latest time per comic', () {
      final db = sqlite3.openInMemory();
      addTearDown(db.close);
      final repo = HistoryRepository(db)..initialize();
      final t1 = DateTime(2026, 2, 1, 10, 0);
      final t2 = DateTime(2026, 2, 2, 15, 30);
      repo.writeProgress(
        History.fromModel(
          model: _comic(id: '1', title: 'One', createdAt: t1),
          ep: 1,
          page: 1,
          time: t1,
        ),
      );
      repo.writeProgress(
        History.fromModel(
          model: _comic(id: '2', title: 'Two', createdAt: t2),
          ep: 1,
          page: 2,
          time: t2,
        ),
      );

      final times = repo.getAllTimes();
      expect(times[('1', ComicType.local.value)], equals(t1));
      expect(times[('2', ComicType.local.value)], equals(t2));
    });
  });
}

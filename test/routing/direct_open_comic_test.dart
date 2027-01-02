import 'package:flutter_test/flutter_test.dart';
import 'package:venera_unified/features/comic_source/comic_source_api.dart';
import 'package:venera_unified/features/local_comics/local_comic_model.dart';
import 'package:venera_unified/foundation/application_preferences.dart';
import 'package:venera_unified/foundation/comic_type.dart';
import 'package:venera_unified/routing/comic_navigation.dart';

LocalComic _comic({
  ComicChapters? chapters,
  List<String> downloadedChapters = const [],
  Map<String, IncompleteChapter> incompleteChapters = const {},
}) => LocalComic(
  id: 'c1',
  title: 'Test Comic',
  subtitle: 'Author',
  tags: const [],
  directory: 'dir',
  chapters: chapters,
  cover: 'cover.jpg',
  comicType: ComicType.local,
  downloadedChapters: downloadedChapters,
  createdAt: DateTime(2026),
  incompleteChapters: incompleteChapters,
);

void main() {
  test('directOpenComic preference defaults to false', () {
    expect(AppPreferences.directOpenComic.key, 'directOpenComic');
    expect(AppPreferences.directOpenComic.storageDefault, isFalse);
    expect(AppPreferences.all, contains(AppPreferences.directOpenComic));
  });

  group('isCompleteLocalCopy', () {
    test('returns true for chapterless complete comic', () {
      expect(isCompleteLocalCopy(_comic()), isTrue);
    });

    test('returns false when any chapter has missing images', () {
      final comic = _comic(
        incompleteChapters: {
          '0': IncompleteChapter(missing: const [1], pageCount: 10),
        },
      );
      expect(isCompleteLocalCopy(comic), isFalse);
    });

    test('requires all flat chapters to be downloaded', () {
      const chapters = ComicChapters({'1': 'Ch 1', '2': 'Ch 2'});
      expect(
        isCompleteLocalCopy(
          _comic(chapters: chapters, downloadedChapters: const ['1']),
        ),
        isFalse,
      );
      expect(
        isCompleteLocalCopy(
          _comic(chapters: chapters, downloadedChapters: const ['1', '2']),
        ),
        isTrue,
      );
    });

    test('requires all grouped chapters to be downloaded', () {
      const chapters = ComicChapters.grouped({
        'Main': {'1': 'Ch 1'},
        'Extra': {'2': 'Extra 1'},
      });
      expect(
        isCompleteLocalCopy(
          _comic(chapters: chapters, downloadedChapters: const ['1']),
        ),
        isFalse,
      );
      expect(
        isCompleteLocalCopy(
          _comic(chapters: chapters, downloadedChapters: const ['1', '2']),
        ),
        isTrue,
      );
    });

    test('returns false for empty chapter map', () {
      expect(
        isCompleteLocalCopy(_comic(chapters: const ComicChapters({}))),
        isFalse,
      );
    });
  });
}

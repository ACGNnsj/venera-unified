import 'package:flutter_test/flutter_test.dart';
import 'package:venera_unified/features/comic_details/comic_page.dart';
import 'package:venera_unified/features/comic_source/models.dart';

void main() {
  group('comic fallback preview', () {
    test('is not offered when the comic has no chapters', () {
      expect(resolveComicFallbackPreview(null, const ['p1']), isNull);
      expect(
        resolveComicFallbackPreview(const ComicChapters({}), const ['p1']),
        isNull,
      );
    });

    test('resolves the first chapter of the comic', () {
      const chapters = ComicChapters({'c1': 'Chapter 1', 'c2': 'Chapter 2'});
      final preview = resolveComicFallbackPreview(chapters, const ['p1', 'p2']);
      expect(preview, isNotNull);
      expect(preview!.chapterId, 'c1');
      expect(preview.chapterIndex, 1);
      expect(preview.pages, const ['p1', 'p2']);
    });

    test('resolves the first chapter of a grouped comic', () {
      const chapters = ComicChapters.grouped({
        'Group 1': {'c1': 'Chapter 1'},
        'Group 2': {'c2': 'Chapter 2'},
      });
      final preview = resolveComicFallbackPreview(chapters, const ['p1']);
      expect(preview!.chapterId, 'c1');
      expect(preview.chapterIndex, 1);
    });

    test('caps the preview at ten pages plus the view more card', () {
      const chapters = ComicChapters({'c1': 'Chapter 1'});
      final pages = List.generate(12, (index) => 'p${index + 1}');
      final preview = resolveComicFallbackPreview(chapters, pages)!;
      expect(preview.pages.length, 10);
      expect(preview.pages.first, 'p1');
      expect(preview.pages.last, 'p10');
      expect(preview.itemCount, 11);
    });

    test('is not offered when the first chapter has no pages', () {
      const chapters = ComicChapters({'c1': 'Chapter 1'});
      expect(resolveComicFallbackPreview(chapters, const []), isNull);
    });
  });
}

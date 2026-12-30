import 'package:flutter_test/flutter_test.dart';
import 'package:venera_unified/foundation/comic_type.dart';
import 'package:venera_unified/foundation/reading_widget_contract.dart';

void main() {
  group('resolveReadingWidgetLink', () {
    test('parses list URIs for all widget kinds', () {
      for (final kind in ReadingWidgetKind.values) {
        final uri = Uri.parse(readingWidgetListUri(kind));
        expect(resolveReadingWidgetLink(uri), (
          kind: kind,
          id: null,
          type: null,
        ));
      }
    });

    test('parses item URIs for history and non-history kinds', () {
      final historyUri = Uri.parse(
        readingWidgetComicUriFor(
          id: 'comic-1',
          type: ComicType.local,
          kind: ReadingWidgetKind.history,
        ),
      );
      expect(historyUri.path, '/read');
      expect(resolveReadingWidgetLink(historyUri), (
        kind: ReadingWidgetKind.history,
        id: 'comic-1',
        type: ComicType.local.value,
      ));

      final followingUri = Uri.parse(
        readingWidgetComicUriFor(
          id: 'comic-2',
          type: const ComicType(42),
          kind: ReadingWidgetKind.following,
        ),
      );
      expect(followingUri.path, '/following/read');
      expect(resolveReadingWidgetLink(followingUri), (
        kind: ReadingWidgetKind.following,
        id: 'comic-2',
        type: 42,
      ));
    });

    test('rejects invalid schemes, hosts, fragments, and query parameters', () {
      expect(
        resolveReadingWidgetLink(Uri.parse('venerax://reading-widget/history')),
        isNull,
      );
      expect(
        resolveReadingWidgetLink(
          Uri.parse('venera-unified://other-host/history'),
        ),
        isNull,
      );
      expect(
        resolveReadingWidgetLink(
          Uri.parse('venera-unified://reading-widget/history?extra=1'),
        ),
        isNull,
      );
      expect(
        resolveReadingWidgetLink(
          Uri.parse('venera-unified://reading-widget/read?id=1'),
        ),
        isNull,
      );
      expect(
        resolveReadingWidgetLink(
          Uri.parse('venera-unified://reading-widget/read?id=1&type=abc'),
        ),
        isNull,
      );
      expect(
        resolveReadingWidgetLink(
          Uri.parse('venera-unified://reading-widget/history#frag'),
        ),
        isNull,
      );
      expect(
        resolveReadingWidgetLink(
          Uri.parse('venera-unified://user@reading-widget/history'),
        ),
        isNull,
      );
    });
  });
}

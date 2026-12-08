import 'package:flutter_test/flutter_test.dart';
import 'package:venera_unified/foundation/keyword_filter.dart';

KeywordFilter filterOf(List<String> words) =>
    KeywordFilter.rules(words.map(KeywordRule.new));

void main() {
  group('exactId rules', () {
    test('match the source and id pair only', () {
      final filter = filterOf(const ['exactId:demo@42']);

      expect(
        filter
            .comicMatch(title: 'Any title', description: '', comicId: 'demo@42')
            ?.field,
        KeywordMatchField.exactId,
      );
      expect(
        filter.comicMatch(
          title: 'Any title',
          description: '',
          comicId: 'demo@43',
        ),
        isNull,
      );
      expect(filter.comicMatch(title: 'Any title', description: ''), isNull);
    });

    test('do not leak into title matching', () {
      final filter = filterOf(const ['exactId:demo@42']);

      expect(
        filter.comicMatch(title: 'exactId:demo@42', description: ''),
        isNull,
      );
    });
  });

  group('artist rules', () {
    test('match author tags only', () {
      final filter = filterOf(const ['artist:Painter']);

      expect(
        filter
            .comicMatch(
              title: 'Any title',
              description: '',
              tags: const ['artist:painter'],
            )
            ?.field,
        KeywordMatchField.artist,
      );
      expect(
        filter.comicMatch(
          title: 'Any title',
          description: '',
          tags: const ['tag:painter'],
        ),
        isNull,
      );
    });

    test('accept every author namespace', () {
      final filter = filterOf(const ['artist:painter']);

      for (final tag in ['author:painter', '画师:painter', 'Artists:painter']) {
        expect(
          filter
              .comicMatch(title: 'Any title', description: '', tags: [tag])
              ?.field,
          KeywordMatchField.artist,
          reason: tag,
        );
      }
    });
  });

  group('detail tags', () {
    test('flatten into namespace tags', () {
      expect(
        flattenTagNamespaces(const {
          'artist': ['painter', 'writer'],
          'tag': ['drama'],
        }),
        ['artist:painter', 'artist:writer', 'tag:drama'],
      );
    });

    test('feed the same matcher as list tags', () {
      final filter = filterOf(const ['artist:painter']);
      final tags = flattenTagNamespaces(const {
        'artist': ['painter'],
      });

      expect(
        filter
            .comicMatch(title: 'Any title', description: '', tags: tags)
            ?.field,
        KeywordMatchField.artist,
      );
    });
  });
}

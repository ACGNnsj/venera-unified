import 'package:flutter_test/flutter_test.dart';
import 'package:venera_unified/features/comic_source/comic_source.dart';
import 'package:venera_unified/features/search/search_query.dart';
import 'package:venera_unified/features/search/search_tag_query.dart';

Comic _comic({
  String title = 'title',
  String? subtitle,
  List<String>? tags,
  String description = '',
}) {
  return Comic(
    title,
    '',
    'id-$title',
    subtitle,
    tags,
    description,
    'test',
    null,
    null,
  );
}

void main() {
  group('composeTagQuery', () {
    test('keeps the keyword in front of the tag tokens', () {
      expect(
        composeTagQuery(['fullcolor', 'married'], 'sister'),
        'sister tag:fullcolor tag:married',
      );
    });

    test('returns only tag tokens when the keyword is empty', () {
      expect(composeTagQuery(['fullcolor'], ''), 'tag:fullcolor');
    });

    test('quotes values that contain whitespace', () {
      expect(composeTagQuery(['big ass'], ''), 'tag:"big ass"');
    });

    test('skips blank tags', () {
      expect(composeTagQuery(['  ', ''], 'sister'), 'sister');
    });
  });

  group('parseTagTokens', () {
    test('collects tag values from free text', () {
      expect(parseTagTokens('sister tag:fullcolor tag:married'), [
        'fullcolor',
        'married',
      ]);
    });

    test('ignores exclude filters and other fields', () {
      expect(parseTagTokens('tag:fullcolor -tag:ntr author:someone'), [
        'fullcolor',
      ]);
    });

    test('unquotes values that contain whitespace', () {
      expect(parseTagTokens('tag:"big ass" sister'), ['big ass']);
    });

    test('lowercases values like SearchQuery does', () {
      expect(parseTagTokens('tag:FullColor'), ['fullcolor']);
    });
  });

  group('compose and parse round trip', () {
    test('keeps every tag', () {
      const tags = ['fullcolor', 'married'];
      expect(parseTagTokens(composeTagQuery(tags, 'sister')), tags);
    });

    test('keeps quoted multi word tags', () {
      const tags = ['big ass'];
      expect(parseTagTokens(composeTagQuery(tags, '')), tags);
    });
  });

  group('stripTagTokens', () {
    test('removes only tag tokens', () {
      expect(
        stripTagTokens('sister tag:fullcolor -tag:ntr author:someone'),
        'sister -tag:ntr author:someone',
      );
    });
  });

  group('SearchQuery.tagFilters', () {
    test('returns every tag filter in parse order', () {
      final query = SearchQuery.parse('tag:fullcolor tag:married');
      expect(query.tagFilters, ['fullcolor', 'married']);
      expect(query.firstTagFilter, 'fullcolor');
    });

    test('is empty when there is no tag filter', () {
      expect(SearchQuery.parse('sister').tagFilters, isEmpty);
    });

    test('keeps a quoted tag value as one filter', () {
      final query = SearchQuery.parse('tag:"big ass"');
      expect(query.tagFilters, ['big ass']);
      expect(query.firstTagFilter, 'big ass');
    });
  });

  group('multiple tags use AND semantics', () {
    test('a comic must carry every selected tag', () {
      final query = SearchQuery.parse('tag:fullcolor tag:married');
      expect(query.matches(_comic(tags: ['fullcolor', 'married'])), isTrue);
      expect(query.matches(_comic(tags: ['fullcolor'])), isFalse);
      expect(query.matches(_comic(tags: ['married'])), isFalse);
    });
  });
}

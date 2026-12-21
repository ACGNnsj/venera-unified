import 'package:flutter_test/flutter_test.dart';
import 'package:venera_unified/features/comic_source/comic_source_api.dart';
import 'package:venera_unified/features/comic_source/search_sources.dart';
import 'package:venera_unified/foundation/appdata.dart';
import '../../support/comic_source_fixture.dart';

class _SearchableSource extends ComicSourceFixture {
  _SearchableSource(String key) : super(key: key);

  @override
  SearchPageData? get searchPageData => const SearchPageData(null, null, null);
}

void main() {
  final sources = <ComicSource>[];
  setUp(() {
    configureComicSourceRegistry(
      all: () => sources,
      find: (key) => sources.where((source) => source.key == key).firstOrNull,
      fromIntKey: (_) => null,
      isEmpty: () => sources.isEmpty,
    );
  });
  tearDown(() {
    sources.clear();
    appdata.settings['searchSources'] = <String>[];
  });

  test(
    'enabled search sources follow configuration order without duplicates',
    () {
      final first = _SearchableSource('first');
      final second = _SearchableSource('second');
      final plain = ComicSourceFixture(key: 'plain');
      sources.addAll([first, second, plain]);
      appdata.settings['searchSources'] = [
        'second',
        'plain',
        'second',
        'missing',
        'first',
      ];
      expect(enabledSearchSources(), [second, first]);
    },
  );
}

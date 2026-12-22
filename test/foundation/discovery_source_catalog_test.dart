import 'package:flutter_test/flutter_test.dart';
import 'package:venera_unified/foundation/comic_descriptor.dart';
import 'package:venera_unified/foundation/discovery_source_catalog.dart';

void main() {
  tearDown(() => configureDiscoverySourceCatalog(null));

  test('unconfigured catalog is empty like ComicSource.all/isEmpty', () {
    final snapshot = discoverySources();
    expect(snapshot.sources, isEmpty);
    expect(snapshot.isEmpty, isTrue);
  });

  test('provider supplies live entries on every call', () {
    var explorePages = <ExplorePageData>[];
    configureDiscoverySourceCatalog(
      () => [
        DiscoverySourceEntry(name: 'A', key: 'a', explorePages: explorePages),
        const DiscoverySourceEntry(name: 'B', key: 'b'),
      ],
    );
    expect(discoverySources().sources.map((e) => e.key), ['a', 'b']);
    expect(discoverySources().isEmpty, isFalse);
    // Live projection: mutating the backing data shows on the next call.
    explorePages = [
      ExplorePageData('T', ExplorePageType.mixed, null, null, null, null),
    ];
    expect(discoverySources().sources.first.explorePages, hasLength(1));
  });

  test('resetting the provider restores the empty fallback', () {
    configureDiscoverySourceCatalog(
      () => const [DiscoverySourceEntry(name: 'A', key: 'a')],
    );
    expect(discoverySources().isEmpty, isFalse);
    configureDiscoverySourceCatalog(null);
    expect(discoverySources().isEmpty, isTrue);
  });
}

import 'category_descriptor.dart';
import 'comic_descriptor.dart';

/// One registered comic source as the discovery feature needs it: identity
/// plus the descriptor data its pages render. Foundation cannot reference
/// the comic_source feature, so the manager projects each source into this
/// entry instead of publishing the sources themselves.
class DiscoverySourceEntry {
  const DiscoverySourceEntry({
    required this.name,
    required this.key,
    this.categoryData,
    this.categoryComicsData,
    this.explorePages = const [],
  });

  final String name;
  final String key;
  final CategoryData? categoryData;
  final CategoryComicsData? categoryComicsData;
  final List<ExplorePageData> explorePages;
}

/// Immutable view of the registered sources at call time.
class DiscoverySourceSnapshot {
  const DiscoverySourceSnapshot(this.sources);

  final List<DiscoverySourceEntry> sources;

  bool get isEmpty => sources.isEmpty;
}

/// Computes the current entries. Mirrors the comic_source registry: the
/// manager registers a live projection (fresh list per call, like
/// ComicSource.all) instead of snapshots, so no mutation site can go stale.
typedef DiscoverySourceProvider = List<DiscoverySourceEntry> Function();

DiscoverySourceProvider? _discoverySourceProvider;

void configureDiscoverySourceCatalog(DiscoverySourceProvider? provider) {
  _discoverySourceProvider = provider;
}

/// The registered sources, or an empty snapshot when no manager has
/// registered (before startup completes or after teardown) — matching
/// ComicSource.all/isEmpty fallback semantics.
DiscoverySourceSnapshot discoverySources() =>
    DiscoverySourceSnapshot(_discoverySourceProvider?.call() ?? const []);

import 'package:venera_unified/foundation/res.dart';
import "package:flutter/material.dart";
import 'package:shimmer_animation/shimmer_animation.dart';
import "package:venera_unified/components/appbar.dart";
import "package:venera_unified/components/gesture.dart";
import "package:venera_unified/components/scroll.dart";
import "package:venera_unified/features/comic_widgets/comic_widgets.dart";
import "package:venera_unified/foundation/appdata.dart";
import "package:venera_unified/foundation/context.dart";
import "package:venera_unified/foundation/log.dart";
import "package:venera_unified/features/comic_source/comic_source.dart";
import "package:venera_unified/foundation/translations.dart";
import "package:venera_unified/foundation/widget_utils.dart";

import "search_result_page.dart";
import 'package:venera_unified/features/comic_source/search_sources.dart';
import "search_query.dart";

class CrossSourceSearchButton extends StatelessWidget {
  const CrossSourceSearchButton({
    super.key,
    required this.title,
    required this.sourceKey,
  });

  final String title;
  final String sourceKey;

  @override
  Widget build(BuildContext context) {
    final keyword = title.trim();
    if (keyword.isEmpty) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: Listenable.merge([
        appdata.settings,
        ComicSourceManager.current,
      ]),
      builder: (context, _) {
        if (!enabledSearchSources().any((source) => source.key != sourceKey)) {
          return const SizedBox.shrink();
        }
        return TextButton.icon(
          icon: const Icon(Icons.travel_explore, size: 18),
          label: Text('Search across sources'.tl),
          onPressed: () => context.to(
            () => AggregatedSearchPage(keyword: keyword, literal: true),
          ),
        );
      },
    );
  }
}

class AggregatedSearchPage extends StatefulWidget {
  const AggregatedSearchPage({
    super.key,
    required this.keyword,
    this.literal = false,
  });

  final String keyword;

  /// Whether [keyword] is a comic title that must not be parsed as query syntax.
  final bool literal;

  @override
  State<AggregatedSearchPage> createState() => _AggregatedSearchPageState();
}

class _AggregatedSearchPageState extends State<AggregatedSearchPage> {
  final _changes = Listenable.merge([
    appdata.settings,
    ComicSourceManager.current,
  ]);

  late final SearchBarController controller;

  var _keyword = "";
  late bool _literal;

  @override
  void initState() {
    super.initState();
    _keyword = widget.keyword.trim();
    _literal = widget.literal;
    controller = SearchBarController(
      currentText: _keyword,
      onSearch: (text) {
        final query = text.trim();
        if (query.isEmpty || (query == _keyword && !_literal)) return;
        setState(() {
          _keyword = query;
          _literal = false;
          controller.currentText = query;
        });
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return SmoothCustomScrollView(
      slivers: [
        SliverSearchBar(controller: controller),
        ListenableBuilder(
          listenable: _changes,
          builder: (context, _) {
            final sources = enabledSearchSources();
            if (sources.isEmpty || _keyword.isEmpty) {
              return SliverFillRemaining(
                hasScrollBody: false,
                child: Center(
                  child: Text(
                    sources.isEmpty ? 'No Search Sources'.tl : 'Search'.tl,
                  ),
                ),
              );
            }
            return SliverList.builder(
              key: ValueKey((_keyword, _literal)),
              itemCount: sources.length,
              findChildIndexCallback: (key) {
                if (key is! ObjectKey) return null;
                final index = sources.indexWhere(
                  (source) => identical(source, key.value),
                );
                return index < 0 ? null : index;
              },
              itemBuilder: (context, index) => _SliverSearchResult(
                key: ObjectKey(sources[index]),
                source: sources[index],
                keyword: _keyword,
                literal: _literal,
              ),
            );
          },
        ),
      ],
    );
  }
}

class _SliverSearchResult extends StatefulWidget {
  const _SliverSearchResult({
    required this.source,
    required this.keyword,
    required this.literal,
    super.key,
  });

  final ComicSource source;

  final String keyword;
  final bool literal;

  @override
  State<_SliverSearchResult> createState() => _SliverSearchResultState();
}

class _SliverSearchResultState extends State<_SliverSearchResult>
    with AutomaticKeepAliveClientMixin {
  bool isLoading = true;

  static const _kComicHeight = 162.0;

  double get _comicWidth => _kComicHeight * 0.7;

  static const _kLeftPadding = 16.0;

  List<Comic>? comics;

  String? error;

  Future<void> load() async {
    final data = widget.source.searchPageData!;
    final query = widget.literal
        ? SearchQuery.literal(widget.keyword)
        : SearchQuery.parse(widget.keyword);
    var options = (data.searchOptions ?? const <SearchOptions>[])
        .map((e) => e.defaultValue)
        .toList();
    try {
      if (data.loadPage != null) {
        // 搜索词含 `tag:` 且书源实现了精确标签搜索 → 走书源实现层；
        // 否则维持「全文搜索 + 客户端过滤」
        final tag = query.firstTagFilter;
        SearchQuery effectiveQuery = query;
        Res<List<Comic>> res;
        if (tag != null && data.tagSearch != null) {
          res = await data.tagSearch!(tag, query.plainKeyword, 1, options);
          // 已下推的标签由书源服务器端过滤，客户端剥离该过滤器，
          // 只用剩余过滤器兜底（避免把服务器命中的结果滤空）
          effectiveQuery = query.stripFirstTagFilter();
        } else {
          res = await data.loadPage!(query.cleanKeyword, 1, options);
        }
        if (!mounted) return;
        if (!res.error) {
          setState(() {
            comics = effectiveQuery.hasFilters
                ? res.data.where(effectiveQuery.matches).toList()
                : res.data;
            isLoading = false;
          });
        } else {
          setState(() {
            error = res.errorMessage ?? "Unknown error".tl;
            isLoading = false;
          });
        }
      } else if (data.loadNext != null) {
        var res = await data.loadNext!(query.cleanKeyword, null, options);
        if (!mounted) return;
        if (!res.error) {
          setState(() {
            comics = query.hasFilters
                ? res.data.where(query.matches).toList()
                : res.data;
            isLoading = false;
          });
        } else {
          setState(() {
            error = res.errorMessage ?? "Unknown error".tl;
            isLoading = false;
          });
        }
      }
    } catch (exception, stack) {
      if (!mounted) return;
      Log.error('Aggregated search', exception, stack);
      setState(() {
        error = 'Unknown error'.tl;
        isLoading = false;
      });
    }
  }

  @override
  void initState() {
    super.initState();
    load();
  }

  Widget buildPlaceHolder() {
    return Container(
      height: _kComicHeight,
      width: _comicWidth,
      margin: const EdgeInsets.only(left: _kLeftPadding),
      decoration: BoxDecoration(
        color: context.colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(8),
      ),
    );
  }

  Widget buildComic(Comic c) {
    return SimpleComicTile(
      comic: c,
      withTitle: true,
    ).paddingLeft(_kLeftPadding).paddingBottom(2);
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final message = error?.startsWith('CloudflareException') == true
        ? 'Cloudflare verification required'.tl
        : error;
    return ClickInkWell(
      onTap: () {
        if (!enabledSearchSources().contains(widget.source)) return;
        context.to(
          () => SearchResultPage(
            text: widget.keyword,
            sourceKey: widget.source.key,
          ),
        );
      },
      child: Column(
        children: [
          ListTile(
            mouseCursor: SystemMouseCursors.click,
            title: Text(widget.source.name),
          ),
          if (isLoading)
            SizedBox(
              height: _kComicHeight,
              width: double.infinity,
              child: Shimmer(
                child: LayoutBuilder(
                  builder: (context, constrains) {
                    var itemWidth = _comicWidth + _kLeftPadding;
                    var items = (constrains.maxWidth / itemWidth).ceil();
                    return Stack(
                      children: [
                        Positioned(
                          left: 0,
                          top: 0,
                          bottom: 0,
                          child: Row(
                            children: List.generate(
                              items,
                              (index) => buildPlaceHolder(),
                            ),
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
            )
          else if (error != null || comics == null || comics!.isEmpty)
            SizedBox(
              height: _kComicHeight,
              child: Column(
                children: [
                  Row(
                    children: [
                      const Icon(Icons.error_outline),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          message ?? "No search results found".tl,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                  const Spacer(),
                ],
              ).paddingHorizontal(16),
            )
          else
            SizedBox(
              height: _kComicHeight,
              child: ListView(
                scrollDirection: Axis.horizontal,
                children: [for (var c in comics!) buildComic(c)],
              ),
            ),
        ],
      ).paddingBottom(16),
    );
  }

  @override
  bool get wantKeepAlive => true;
}

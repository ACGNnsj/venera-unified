import 'package:venera_unified/features/history/history_scope.dart';
import 'package:venera_unified/features/favorites/favorites_scope.dart';
import 'package:venera_unified/components/comic_cover.dart';
import 'package:venera_unified/components/file_save_task.dart';
import 'package:venera_unified/network/request_scope.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shimmer_animation/shimmer_animation.dart';
import 'package:sliver_tools/sliver_tools.dart';
import 'package:venera_unified/routing/local_reading.dart';
import 'package:venera_unified/routing/page_replacement.dart';
import 'package:venera_unified/components/appbar.dart';
import 'package:venera_unified/components/gesture.dart';
import 'package:venera_unified/components/image_save_binding.dart';
import 'package:venera_unified/components/image.dart';
import 'package:venera_unified/components/layout.dart';
import 'package:venera_unified/components/loading.dart';
import 'package:venera_unified/components/menu.dart';
import 'package:venera_unified/components/scroll.dart';
import 'package:venera_unified/features/comic_widgets/comic_widgets.dart';
import 'package:venera_unified/features/comic_collection/collection_tab_menu.dart';
import 'package:venera_unified/features/comic_collection/collection_source.dart';
import 'package:venera_unified/features/comic_collection/comic_collection_store.dart';
import 'package:venera_unified/features/comic_details/action_button.dart';
import 'package:venera_unified/features/comic_details/actions.dart';
import 'package:venera_unified/features/comic_details/chapters.dart';
import 'package:venera_unified/features/comic_details/comments_preview.dart';
import 'package:venera_unified/features/comic_details/cover_viewer.dart';
import 'package:venera_unified/features/comic_details/thumbnails.dart';
import 'package:venera_unified/foundation/app_locale.dart';
import 'package:venera_unified/features/comic_source/comic_source.dart';
import 'package:venera_unified/foundation/comic_cover.dart';
import 'package:venera_unified/foundation/comic_type.dart';
import 'package:venera_unified/foundation/consts.dart';
import 'package:venera_unified/foundation/opencc.dart';
import 'package:venera_unified/foundation/context.dart';
import 'package:venera_unified/features/history/history.dart';
import 'package:venera_unified/foundation/image_provider/cached_image.dart';
import 'package:venera_unified/foundation/image_provider/reader_image.dart';
import 'package:venera_unified/features/local_comics/local_comics.dart';
import 'package:venera_unified/foundation/res.dart';
import 'package:venera_unified/features/reader/reader.dart';
import 'package:venera_unified/foundation/image_provider/read_image.dart';
import 'package:venera_unified/foundation/image_save_work.dart';
import 'package:venera_unified/foundation/appdata.dart';
import 'package:venera_unified/foundation/keyword_filter.dart';
import 'package:venera_unified/foundation/log.dart';
import 'package:venera_unified/foundation/translations.dart';
import 'package:venera_unified/foundation/widget_utils.dart';

bool isReadOnlyComicInfoNamespace(String namespace) {
  final key = namespace.trim().toLowerCase();
  const readOnlyNamespaces = {
    'views',
    'view',
    'view count',
    'view_count',
    'viewcount',
    '浏览量',
    '浏览次数',
    '观看数',
    '觀看數',
    '阅读量',
    '閱讀量',
    '更新',
    '最後更新',
    '最后更新',
    'update',
    'last update',
  };
  return readOnlyNamespaces.contains(key);
}

/// Maximum number of first-chapter pages rendered by the fallback preview.
const int comicFallbackPreviewPageLimit = 10;

/// Preview built from the first chapter when a comic has no thumbnails.
class ComicFallbackPreview {
  const ComicFallbackPreview({
    required this.chapterId,
    required this.chapterIndex,
    required this.pages,
  });

  /// Source id of the previewed chapter.
  final String chapterId;

  /// One-based chapter number of the previewed chapter.
  final int chapterIndex;

  /// Page image keys, capped at [comicFallbackPreviewPageLimit].
  final List<String> pages;

  /// Page count plus the trailing "view more" card.
  int get itemCount => pages.length + 1;
}

/// Resolve the fallback preview of a comic without thumbnails.
///
/// Returns null when the comic has no chapter, when the first chapter cannot
/// be determined, or when that chapter has no page to preview.
ComicFallbackPreview? resolveComicFallbackPreview(
  ComicChapters? chapters,
  List<String> pageImages,
) {
  if (chapters == null || chapters.length == 0) return null;
  if (pageImages.isEmpty) return null;
  final first = chapters.positionAt(1);
  return ComicFallbackPreview(
    chapterId: first.id,
    chapterIndex: first.index,
    pages: pageImages.take(comicFallbackPreviewPageLimit).toList(),
  );
}

/// Preview of the first chapter, shown when the source has no thumbnails.
class _ComicFallbackPreview extends StatefulWidget {
  const _ComicFallbackPreview({
    required this.comicId,
    required this.sourceKey,
    required this.chapters,
    required this.chapterId,
    required this.loadPages,
    required this.readPage,
    required this.readChapter,
  });

  final String comicId;

  final String sourceKey;

  final ComicChapters chapters;

  final String chapterId;

  final Future<Res<List<String>>> Function(String comicId, String? chapterId)
  loadPages;

  final void Function(int page) readPage;

  final VoidCallback readChapter;

  @override
  State<_ComicFallbackPreview> createState() => _ComicFallbackPreviewState();
}

class _ComicFallbackPreviewState extends State<_ComicFallbackPreview> {
  ComicFallbackPreview? _preview;

  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final res = await widget.loadPages(widget.comicId, widget.chapterId);
      if (!mounted) return;
      final preview = res.error
          ? null
          : resolveComicFallbackPreview(widget.chapters, res.data);
      setState(() {
        _preview = preview;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final preview = _preview;
    if (preview == null) {
      if (!_loading) return const SliverPadding(padding: EdgeInsets.zero);
      return MultiSliver(children: const [SliverListLoadingIndicator()]);
    }
    return MultiSliver(
      children: [
        SliverToBoxAdapter(child: ListTile(title: Text("Preview".tl))),
        SliverGrid(
          delegate: SliverChildBuilderDelegate((context, index) {
            if (index == preview.pages.length) return _buildMoreCard(context);
            return _buildPage(context, preview, index);
          }, childCount: preview.itemCount),
          gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
            maxCrossAxisExtent: 200,
            childAspectRatio: 0.68,
          ),
        ),
      ],
    );
  }

  Widget _buildPage(
    BuildContext context,
    ComicFallbackPreview preview,
    int index,
  ) {
    final page = preview.pages[index];
    return Padding(
      padding: context.width < changePoint
          ? const EdgeInsets.all(4)
          : const EdgeInsets.all(8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Expanded(
            child: ClickInkWell(
              onTap: () => widget.readPage(index + 1),
              borderRadius: const BorderRadius.all(Radius.circular(8)),
              child: Container(
                foregroundDecoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: Theme.of(context).colorScheme.outline,
                  ),
                ),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(8),
                ),
                width: double.infinity,
                height: double.infinity,
                clipBehavior: Clip.antiAlias,
                child: AnimatedImage(
                  image: ReaderImageProvider(
                    page,
                    widget.sourceKey,
                    widget.comicId,
                    widget.chapterId,
                    index + 1,
                  ),
                  fit: BoxFit.contain,
                  width: double.infinity,
                  height: double.infinity,
                ),
              ),
            ),
          ),
          const SizedBox(height: 4),
          Text((index + 1).toString()),
        ],
      ),
    );
  }

  Widget _buildMoreCard(BuildContext context) {
    return Padding(
      padding: context.width < changePoint
          ? const EdgeInsets.all(4)
          : const EdgeInsets.all(8),
      child: ClickInkWell(
        onTap: widget.readChapter,
        borderRadius: const BorderRadius.all(Radius.circular(8)),
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(8),
            color: Theme.of(context).colorScheme.surfaceContainerHighest,
          ),
          width: double.infinity,
          height: double.infinity,
          clipBehavior: Clip.antiAlias,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(Icons.auto_stories),
              const SizedBox(height: 8),
              Text("View More".tl, textAlign: TextAlign.center),
            ],
          ),
        ),
      ),
    );
  }
}

class ComicPage extends StatefulWidget {
  const ComicPage({
    super.key,
    required this.id,
    required this.sourceKey,
    this.cover,
    this.title,
    this.heroID,
    this.initialPage,
    this.useListCover = false,
  });

  final String id;

  final String sourceKey;

  /// Open the reader at this page once details land (external-link
  /// page-forward; null keeps the details page without auto-reading).
  final int? initialPage;

  final String? cover;

  final String? title;

  final int? heroID;

  /// The details cover reuses the list URL when the tile came from a source list.
  final bool useListCover;

  @override
  State<ComicPage> createState() => _ComicPageState();
}

class _ComicPageState extends LoadingState<ComicPage, ComicDetails>
    with ComicPageActions, ContextMenuOwner {
  @override
  Object? get contextMenuIdentity => data;
  late final _saves = ImageSaveWork(
    deliver: (bytes, filename, checkStop) => saveFileForWindow(
      context,
      data: bytes,
      filename: filename,
      checkStop: checkStop,
    ),
    onError: (error, stack) {
      Log.error('Image save', error, stack);
      if (mounted) context.showMessage(message: 'Error'.tl);
    },
  );

  @override
  Widget build(BuildContext context) {
    contextMenus.revalidate();
    return ImageSaveBinding(work: _saves, child: super.build(context));
  }

  @override
  History? history;

  /// One-shot: external-link page-forward fires only for the first load.
  bool _pageForwarded = false;

  bool showAppbarTitle = false;

  var scrollController = ScrollController();

  bool showFAB = false;

  @override
  void onReadEnd() {
    history ??= HistoryScope.read(
      context,
    ).find(widget.id, ComicType(widget.sourceKey.hashCode));
    update();
  }

  @override
  History? latestHistory() => HistoryScope.read(
    context,
  ).find(widget.id, ComicType.fromKey(widget.sourceKey));

  @override
  Widget buildLoading() {
    return _ComicPageLoadingPlaceHolder(
      cover: widget.cover,
      title: widget.title,
      sourceKey: widget.sourceKey,
      cid: widget.id,
      heroID: widget.heroID,
    );
  }

  @override
  Widget buildError() {
    final isDownloaded =
        LocalManager().find(widget.id, ComicType.fromKey(widget.sourceKey)) !=
        null;
    Widget? action;
    if (isDownloaded) {
      action = FilledButton.tonal(
        child: Text("Read".tl),
        onPressed: () {
          final localComic = LocalManager().find(
            widget.id,
            ComicType.fromKey(widget.sourceKey),
          );
          if (localComic == null) {
            context.showMessage(message: "Local comic not found".tl);
            return;
          }
          openLocalComic(localComic);
        },
      );
    }
    return NetworkError(message: error!, retry: retry, action: action);
  }

  @override
  void initState() {
    scrollController.addListener(onScroll);
    ComicCollectionStore.changes.addListener(_onCollectionChanged);
    super.initState();
    _armComments();
  }

  @override
  void didUpdateWidget(ComicPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.id != widget.id || oldWidget.sourceKey != widget.sourceKey) {
      isFirst = true;
      _pageForwarded = false;
      _recommendVisible = _recommendWindow;
      _armComments();
      retry();
    }
  }

  @override
  void dispose() {
    scrollController.removeListener(onScroll);
    ComicCollectionStore.changes.removeListener(_onCollectionChanged);
    scrollController.dispose();
    super.dispose();
  }

  @override
  bool isComicActive(ComicDetails value) => mounted && identical(data, value);

  @override
  void update() {
    if (mounted) setState(() {});
  }

  @override
  ComicDetails get comic => data!;

  /// The collection this page shows, or null for an ordinary comic. Keyed off
  /// the widget (not the loaded data) so it is safe before the fetch lands.
  String? get _collectionId =>
      ComicCollectionStore.isCollectionSourceKey(widget.sourceKey)
      ? widget.id
      : null;

  void _onCollectionChanged() {
    if (mounted && _collectionId != null) setState(() {});
  }

  void _toggleCollectionDetailMode() {
    final id = _collectionId;
    if (id == null || ComicCollectionStore.find(id) == null) return;
    final mode =
        ComicCollectionStore.detailDisplayMode ==
            CollectionDetailDisplayMode.chapters
        ? CollectionDetailDisplayMode.covers
        : CollectionDetailDisplayMode.chapters;
    ComicCollectionStore.setDetailDisplayMode(mode);
    refreshCollectionSources();
  }

  @override
  void reloadDetails() {
    if (!mounted) return;
    retry();
  }

  void onScroll() {
    var offset =
        scrollController.position.pixels -
        scrollController.position.minScrollExtent;
    var showFAB = offset > 0;
    if (showFAB != this.showFAB) {
      setState(() {
        this.showFAB = showFAB;
      });
    }
    if (offset > 100) {
      if (!showAppbarTitle) {
        setState(() {
          showAppbarTitle = true;
        });
      }
    } else {
      if (showAppbarTitle) {
        setState(() {
          showAppbarTitle = false;
        });
      }
    }
  }

  var isFirst = true;

  /// Related grid shows [_recommendWindow] at a time; the edge sentinel
  /// ([SliverGridComics.onLastItemBuild]) grows it instead of a size key.
  static const _recommendWindow = 6;
  var _recommendVisible = _recommendWindow;

  /// Comments render ~1s after the page so the first batch stays
  /// details + related only.
  var _commentsArmed = false;

  void _armComments() {
    _commentsArmed = false;
    Future.delayed(const Duration(seconds: 1), () {
      if (mounted) setState(() => _commentsArmed = true);
    });
  }

  @override
  Widget buildContent(BuildContext context, ComicDetails data) {
    return Scaffold(
      floatingActionButton: showFAB
          ? FloatingActionButton(
              onPressed: () {
                scrollController.animateTo(
                  0,
                  duration: const Duration(milliseconds: 200),
                  curve: Curves.ease,
                );
              },
              child: const Icon(Icons.arrow_upward),
            )
          : null,
      body: SmoothCustomScrollView(
        controller: scrollController,
        slivers: [
          ...buildTitle(),
          buildActions(),
          buildDescription(),
          buildInfo(),
          buildChapters(),
          buildComments(),
          buildThumbnails(),
          buildRecommend(),
          SliverPadding(
            padding: EdgeInsets.only(
              bottom: context.padding.bottom + 80,
            ), // Add additional padding for FAB
          ),
        ],
      ),
    );
  }

  @override
  Future<Res<ComicDetails>> loadData(RequestScope scope) async {
    if (widget.sourceKey == 'local') {
      var localComic = LocalManager().find(widget.id, ComicType.local);
      if (localComic == null) {
        return const Res.error('Local comic not found');
      }
      var history = HistoryScope.read(context).find(widget.id, ComicType.local);
      // Auto-open only where the saved chapter still exists: resuming a
      // different chapter would look like the progress was lost.
      var resumeChapter = history?.ep;
      int? resumeGroup = history?.group;
      var resumable = true;
      if (history != null && history.hasReadingProgress) {
        final resolved = history.resolveChapter(localComic.chapters);
        if (resolved == null) {
          resumable = false;
        } else {
          resumeChapter = resolved;
          resumeGroup = null;
        }
      }
      // Not resumable: stay on this page, whose Last Reading row already
      // reports the missing chapter, instead of opening a wrong chapter.
      if (isFirst && resumable) {
        final pageContext = context;
        Future.microtask(() {
          if (!pageContext.mounted || scope.isCancelled) return;
          final onClosed = ReaderSessionScope.onClosedOf(pageContext);
          replaceWithRootPage(pageContext, (_) {
            return Reader(
              onClosed: onClosed,
              type: ComicType.local,
              cid: localComic.id,
              name: localComic.title,
              chapters: localComic.chapters,
              initialPage: history?.page,
              initialChapter: resumeChapter,
              initialChapterGroup: resumeGroup,
              history:
                  history ??
                  History.fromModel(model: localComic, ep: 0, page: 0),
              author: localComic.subTitle ?? '',
              tags: localComic.tags,
            );
          });
        });
        isFirst = false;
      }
      await scope.wait(const Duration(milliseconds: 200));
      return const Res.error('Local comic');
    }
    var comicSource = ComicSource.find(widget.sourceKey);
    if (comicSource == null) {
      return const Res.error('Comic source not found');
    }
    isAddToLocalFav = FavoritesScope.read(
      context,
    ).isExist(widget.id, ComicType(widget.sourceKey.hashCode));
    history = HistoryScope.read(
      context,
    ).find(widget.id, ComicType(widget.sourceKey.hashCode));
    return comicSource.loadComicInfo!(widget.id);
  }

  @override
  Future<void> onDataLoaded(RequestScope scope) async {
    final forwardedPage = widget.initialPage;
    if (forwardedPage != null && !_pageForwarded) {
      _pageForwarded = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) read(null, forwardedPage);
      });
    }
    isLiked = comic.isLiked ?? false;
    isFavorite = comic.isFavorite ?? false;
    // For sources with multi-folder favorites, prefer querying folders to get accurate favorite status
    // Some sources may not set isFavorite reliably when multi-folder is enabled
    if (comicSource.favoriteData?.loadFolders != null && comicSource.isLogged) {
      var res = await comicSource.favoriteData!.loadFolders!(comic.id);
      scope.check();
      if (!res.error) {
        if (res.subData is List) {
          var list = List<String>.from(res.subData);
          isFavorite = list.isNotEmpty;
          update();
        }
      }
    }
  }

  Iterable<Widget> buildTitle() sync* {
    yield SliverAppbar(
      title: AnimatedOpacity(
        opacity: showAppbarTitle ? 1.0 : 0.0,
        duration: const Duration(milliseconds: 200),
        child: Text(comic.title.displayText),
      ),
      actions: [
        if (_collectionId != null)
          IconButton(
            icon: Icon(
              ComicCollectionStore.detailDisplayMode ==
                      CollectionDetailDisplayMode.covers
                  ? Icons.view_list_outlined
                  : Icons.grid_view_outlined,
            ),
            tooltip:
                (ComicCollectionStore.detailDisplayMode ==
                            CollectionDetailDisplayMode.covers
                        ? 'Show chapters'
                        : 'Show covers')
                    .tl,
            onPressed: _toggleCollectionDetailMode,
          ),
        IconButton(
          onPressed: showMoreActions,
          icon: const Icon(Icons.more_horiz),
        ),
      ],
    );

    yield const SliverPadding(padding: EdgeInsets.only(top: 8));

    yield SliverLazyToBoxAdapter(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(width: 16),
          GestureDetector(
            onTap: () => _viewCover(context),
            onLongPress: () => _saveCover(context),
            child: Hero(
              tag: "cover${widget.heroID}",
              child: Container(
                decoration: BoxDecoration(
                  color: context.colorScheme.primaryContainer,
                  borderRadius: BorderRadius.circular(8),
                  boxShadow: [
                    BoxShadow(
                      color: context.colorScheme.outlineVariant,
                      blurRadius: 1,
                      offset: const Offset(0, 1),
                    ),
                  ],
                ),
                height: 144,
                width: 144 * 0.72,
                clipBehavior: Clip.antiAlias,
                child: _cover == null
                    ? const SizedBox()
                    : ComicCoverImage(
                        sourceKey: comic.sourceKey,
                        id: comic.id,
                        url: _cover!,
                        useListCover: widget.useListCover,
                        image: CachedImageProvider(
                          _cover!,
                          sourceKey: comic.sourceKey,
                          cid: comic.id,
                        ),
                        builder: (image) => AnimatedImage(
                          image: image,
                          width: double.infinity,
                          height: double.infinity,
                        ),
                      ),
              ),
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SelectableText(comic.title.displayText, style: ts.s18),
                if (comic.subTitle != null)
                  SelectableText(
                    comic.subTitle!.displayText,
                    style: ts.s14,
                  ).paddingVertical(4),
                Text(
                  (ComicSource.find(comic.sourceKey)?.name) ?? '',
                  style: ts.s12,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget buildActions() {
    bool hasHistory =
        history != null &&
        (history!.ep > 1 || history!.page > 1 || history!.chapterId != null);
    bool hasUpdate = FavoritesScope.read(
      context,
    ).hasNewUpdate(comic.id, comic.comicType);

    Widget buildMainButtonChild(IconData icon, String text) {
      return Row(
        mainAxisAlignment: MainAxisAlignment.center,
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 20),
          const SizedBox(width: 8),
          Flexible(
            child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
        ],
      );
    }

    return SliverLazyToBoxAdapter(
      child: Column(
        children: [
          ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            children: [
              if (data!.isLiked != null)
                ComicDetailActionButton(
                  icon: const Icon(Icons.favorite_border),
                  activeIcon: const Icon(Icons.favorite),
                  isActive: isLiked,
                  text:
                      ((data!.likesCount != null)
                              ? (data!.likesCount! + (isLiked ? 1 : 0))
                              : (isLiked ? 'Liked'.tl : 'Like'.tl))
                          .toString(),
                  isLoading: isLiking,
                  onPressed: likeOrUnlike,
                  iconColor: context.useTextColor(Colors.red),
                ),
              ComicDetailActionButton(
                icon: const Icon(Icons.bookmark_outline_outlined),
                activeIcon: const Icon(Icons.bookmark),
                isActive: isFavorite || isAddToLocalFav,
                text: 'Favorite'.tl,
                onPressed: openFavPanel,
                onLongPressed: quickFavorite,
                iconColor: context.useTextColor(Colors.purple),
              ),
              buildReadLaterAction(),
              if (comicSource.commentsLoader != null)
                ComicDetailActionButton(
                  icon: const Icon(Icons.comment),
                  text: (comic.commentCount ?? 'Comments'.tl).toString(),
                  onPressed: showComments,
                  iconColor: context.useTextColor(Colors.green),
                ),
              ComicDetailActionButton(
                icon: const Icon(Icons.share),
                text: 'Share'.tl,
                onPressed: share,
                iconColor: context.useTextColor(Colors.blue),
              ),
            ],
          ).fixHeight(48),
          Align(
            alignment: Alignment.centerLeft,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: Row(
                children: [
                  Expanded(
                    child: FilledButton.tonal(
                      onPressed: download,
                      child: buildMainButtonChild(
                        Icons.download,
                        "Download".tl,
                      ),
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: hasHistory
                        ? FilledButton(
                            onPressed: continueRead,
                            child: buildMainButtonChild(
                              Icons.menu_book,
                              "Continue".tl,
                            ),
                          )
                        : FilledButton(
                            onPressed: read,
                            child: buildMainButtonChild(
                              Icons.play_circle_outline,
                              "Read".tl,
                            ),
                          ),
                  ),
                ],
              ),
            ),
          ).paddingHorizontal(16).paddingVertical(8),
          if (hasUpdate)
            _StatusPill(
              icon: Icons.update,
              iconColor: context.useTextColor(Colors.deepOrange),
              text: "Updated since last reading".tl,
            ).toAlign(Alignment.centerLeft),
          if (hasHistory)
            _StatusPill(
              icon: Icons.history,
              iconColor: context.useTextColor(Colors.teal),
              text: _buildLastReadingText(),
            ).toAlign(Alignment.centerLeft),
          const Divider(),
        ],
      ).paddingTop(16),
    );
  }

  String _buildLastReadingText() {
    final currentHistory = history!;
    final page = currentHistory.page <= 0 ? 1 : currentHistory.page;
    final chapters = comic.chapters;
    if (chapters == null || chapters.length == 0) {
      return "${"Last Reading".tl}: P$page";
    }

    // Resolve by chapter identity first: a catalog reorder moves the number.
    final chapter = currentHistory.resolveChapter(chapters);
    if (chapter == null) {
      return "${"Last Reading".tl}: ${"Chapter unavailable".tl} - P$page";
    }
    final position = chapters.positionAt(chapter);
    final groupName = position.group == null
        ? null
        : chapters.groups.elementAt(position.group! - 1);
    final parts = [
      "Chapter @ep".tlParams({"ep": "$chapter/${chapters.length}"}),
      ?groupName?.displayText,
      chapters.titles.elementAt(chapter - 1).displayText,
      "P$page",
    ];
    return "${"Last Reading".tl}: ${parts.join(" - ")}";
  }

  Widget buildDescription() {
    if (comic.description == null || comic.description!.trim().isEmpty) {
      return const SliverPadding(padding: EdgeInsets.zero);
    }
    return SliverLazyToBoxAdapter(
      child: Column(
        children: [
          ListTile(title: Text("Description".tl)),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: SelectableText(
              comic.description!.displayText,
            ).fixWidth(double.infinity),
          ),
          const SizedBox(height: 16),
          const Divider(),
        ],
      ),
    );
  }

  Widget buildInfo() {
    if (comic.tags.isEmpty &&
        comic.uploader == null &&
        comic.uploadTime == null &&
        comic.uploadTime == null &&
        comic.maxPage == null) {
      return const SliverPadding(padding: EdgeInsets.zero);
    }

    int i = 0;

    Widget buildTag({
      required String text,
      VoidCallback? onTap,
      void Function(BuildContext context)? onLongPress,
      bool isTitle = false,
    }) {
      Color color;
      if (isTitle) {
        const colors = [
          Colors.blue,
          Colors.cyan,
          Colors.red,
          Colors.pink,
          Colors.purple,
          Colors.indigo,
          Colors.teal,
          Colors.green,
          Colors.lime,
          Colors.yellow,
        ];
        color = context.useBackgroundColor(colors[(i++) % (colors.length)]);
      } else {
        color = context.colorScheme.surfaceContainerLow;
      }

      final borderRadius = BorderRadius.circular(12);

      const padding = EdgeInsets.symmetric(horizontal: 16, vertical: 6);

      if (onTap != null) {
        return Builder(
          builder: (tagContext) {
            return Material(
              color: color,
              borderRadius: borderRadius,
              child: ClickInkWell(
                borderRadius: borderRadius,
                onTap: onTap,
                onLongPress: () {
                  if (onLongPress != null) {
                    onLongPress(tagContext);
                  } else {
                    Clipboard.setData(ClipboardData(text: text));
                    context.showMessage(message: "Copied".tl);
                  }
                },
                onSecondaryTapDown: (details) {
                  contextMenus.show(tagContext, details.globalPosition, [
                    MenuEntry(
                      icon: Icons.remove_red_eye,
                      text: "View".tl,
                      onClick: onTap,
                    ),
                    MenuEntry(
                      icon: Icons.copy,
                      text: "Copy".tl,
                      onClick: () {
                        Clipboard.setData(ClipboardData(text: text));
                        context.showMessage(message: "Copied".tl);
                      },
                    ),
                  ]);
                },
                child: Text(text).padding(padding),
              ),
            );
          },
        );
      } else {
        return Container(
          decoration: BoxDecoration(color: color, borderRadius: borderRadius),
          child: Text(text).padding(padding),
        );
      }
    }

    String formatTime(String time) {
      if (int.tryParse(time) != null) {
        var t = int.tryParse(time);
        if (t! > 1000000000000) {
          return DateTime.fromMillisecondsSinceEpoch(
            t,
          ).toString().substring(0, 19);
        } else {
          return DateTime.fromMillisecondsSinceEpoch(
            t * 1000,
          ).toString().substring(0, 19);
        }
      }
      if (time.contains('T') || time.contains('Z')) {
        var t = DateTime.parse(time);
        return t.toString().substring(0, 19);
      }
      return time;
    }

    /// Dims a tag that a keyword rule blocks, keeping the row readable.
    Widget dimBlockedTag({required bool blocked, required Widget child}) {
      if (!blocked) return child;
      return Opacity(
        opacity: 0.35,
        child: Tooltip(message: 'Hidden by keyword filters'.tl, child: child),
      );
    }

    Widget buildWrap({required List<Widget> children}) {
      return Wrap(
        runSpacing: 8,
        spacing: 8,
        children: children,
      ).paddingHorizontal(16).paddingBottom(8);
    }

    bool enableTranslation =
        appLocale.languageCode == 'zh' && comicSource.enableTagsTranslate;

    // The details tags arrive as a namespace map; flattening them lets the
    // same keyword rules that hide list items also mark a single tag here.
    final keywordFilter = KeywordFilter.fromSettings(appdata.settings);
    final comicKey = '${comic.sourceKey}@${comic.comicId}';
    bool isBlockedTag(String namespace, String tag) =>
        keywordFilter.blocksTag('$namespace:$tag', comicId: comicKey);

    return SliverLazyToBoxAdapter(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ListTile(title: Text("Information".tl)),
          if (comic.stars != null)
            Row(
              children: [
                StarRating(value: comic.stars!, size: 24, onTap: starRating),
                const SizedBox(width: 8),
                Text(comic.stars!.toStringAsFixed(2)),
              ],
            ).paddingLeft(16).paddingVertical(8),
          for (var e in comic.tags.entries)
            buildWrap(
              children: [
                if (e.value.isNotEmpty)
                  buildTag(text: e.key.ts(comicSource.key), isTitle: true),
                for (var tag in e.value)
                  dimBlockedTag(
                    blocked: isBlockedTag(e.key, tag),
                    child: buildTag(
                      text: enableTranslation
                          ? TagsTranslation.translationTagWithNamespace(
                              tag,
                              e.key.toLowerCase(),
                            )
                          : tag,
                      onTap: isReadOnlyComicInfoNamespace(e.key)
                          ? null
                          : () => onTapTag(tag, e.key),
                      onLongPress: isReadOnlyComicInfoNamespace(e.key)
                          ? null
                          : (tagContext) =>
                                onLongPressTag(tag, e.key, tagContext),
                    ),
                  ),
              ],
            ),
          if (comic.uploader != null)
            buildWrap(
              children: [
                buildTag(text: 'Uploader'.tl, isTitle: true),
                buildTag(text: comic.uploader!),
              ],
            ),
          if (comic.uploadTime != null)
            buildWrap(
              children: [
                buildTag(text: 'Upload Time'.tl, isTitle: true),
                buildTag(text: formatTime(comic.uploadTime!)),
              ],
            ),
          if (comic.updateTime != null)
            buildWrap(
              children: [
                buildTag(text: 'Update Time'.tl, isTitle: true),
                buildTag(text: formatTime(comic.updateTime!)),
              ],
            ),
          if (comic.maxPage != null)
            buildWrap(
              children: [
                buildTag(text: 'Pages'.tl, isTitle: true),
                buildTag(text: comic.maxPage.toString()),
              ],
            ),
          const SizedBox(height: 12),
          const Divider(),
        ],
      ),
    );
  }

  Widget _buildCollectionCovers(String collectionId) {
    final collection = ComicCollectionStore.find(collectionId);
    if (collection == null || collection.members.isEmpty) {
      return const SliverPadding(padding: EdgeInsets.zero);
    }
    final comics = [
      for (final member in collection.members)
        Comic(
          member.label,
          member.cachedCover,
          member.comicId,
          member.cachedSubtitle.isEmpty ? null : member.cachedSubtitle,
          const ['Collection member'],
          '',
          member.sourceKey,
          null,
          null,
        ),
    ];
    return SliverMainAxisGroup(
      slivers: [
        SliverToBoxAdapter(
          child: ListTile(
            title: Text('Comics in collection'.tl),
            trailing: Text(comics.length.toString()),
          ),
        ),
        SliverGridComics(
          comics: comics,
          onTap: (comic, heroID) {
            final member = collection.members.firstWhere(
              (item) =>
                  item.sourceKey == comic.sourceKey && item.comicId == comic.id,
            );
            context.to(
              () => ComicPage(
                id: member.comicId,
                sourceKey: member.sourceKey,
                cover: member.cachedCover,
                title: member.label,
                heroID: heroID,
              ),
            );
          },
          badgeBuilder: (comic) => ComicSource.find(comic.sourceKey)?.name,
        ),
        const SliverPadding(padding: EdgeInsets.only(bottom: 12)),
      ],
    );
  }

  Widget buildChapters() {
    final collectionId = _collectionId;
    if (collectionId != null &&
        ComicCollectionStore.detailDisplayMode ==
            CollectionDetailDisplayMode.covers) {
      return _buildCollectionCovers(collectionId);
    }
    if (comic.chapters == null) {
      return const SliverPadding(padding: EdgeInsets.zero);
    }
    return ComicChaptersView(
      chapters: comic.chapters!,
      history: history,
      downloaded:
          LocalManager().find(comic.id, comic.comicType)?.downloadedChapters ??
          const [],
      readChapter: (chapter) => read(chapter),
      collectionId: collectionId,
      onCollectionTabAction: collectionId == null
          ? null
          : (tabIndex, position) => showCollectionTabMenu(
              context: context,
              menus: contextMenus,
              location: position,
              collectionId: collectionId,
              tabIndex: tabIndex,
              isValid: () => mounted,
              onEdited: () {
                refreshCollectionSources();
                if (mounted) retry();
              },
            ),
    );
  }

  Widget buildThumbnails() {
    if (comic.thumbnails == null && comicSource.loadComicThumbnail == null) {
      return buildFallbackPreview();
    }
    return ComicThumbnails(
      comicId: comic.id,
      sourceKey: widget.sourceKey,
      initialThumbnails: comic.thumbnails ?? const [],
      loadComicThumbnail: comicSource.loadComicThumbnail,
      readPage: (page) => read(null, page),
    );
  }

  /// Sources without thumbnails still get a preview: the opening pages of
  /// the first chapter, plus a trailing card that opens the reader.
  Widget buildFallbackPreview() {
    final chapters = comic.chapters;
    final loader = comicSource.loadComicPages;
    if (chapters == null || chapters.length == 0 || loader == null) {
      return const SliverPadding(padding: EdgeInsets.zero);
    }
    final first = chapters.positionAt(1);
    return _ComicFallbackPreview(
      comicId: comic.id,
      sourceKey: widget.sourceKey,
      chapters: chapters,
      chapterId: first.id,
      loadPages: (comicId, chapterId) => loader(comicId, chapterId),
      readPage: (page) => read(null, page),
      readChapter: () => read(first.index),
    );
  }

  Widget buildRecommend() {
    if (comic.recommend == null || comic.recommend!.isEmpty) {
      return const SliverPadding(padding: EdgeInsets.zero);
    }
    final total = comic.recommend!;
    final visible = total.take(_recommendVisible).toList();
    return SliverMainAxisGroup(
      slivers: [
        SliverToBoxAdapter(child: ListTile(title: Text("Related".tl))),
        SliverGridComics(
          comics: visible,
          onLastItemBuild: _recommendVisible < total.length
              ? _growRecommendWindow
              : null,
        ),
      ],
    );
  }

  void _growRecommendWindow() {
    if (_recommendVisible >= (comic.recommend?.length ?? 0)) return;
    // onLastItemBuild fires mid-build; expand on the next frame.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_recommendVisible >= (comic.recommend?.length ?? 0)) return;
      setState(() => _recommendVisible += _recommendWindow);
    });
  }

  Widget buildComments() {
    if (!_commentsArmed || comic.comments == null || comic.comments!.isEmpty) {
      return const SliverPadding(padding: EdgeInsets.zero);
    }
    return ComicCommentsPreview(
      comments: comic.comments!,
      showMore: showComments,
      spoiler: ComicSource.find(widget.sourceKey)?.commentCapabilities?.spoiler,
    );
  }

  void _viewCover(BuildContext context) {
    final cover = _cover;
    if (cover == null) {
      return;
    }
    final identity = _coverIdentity;
    final manager = ComicCoverManager.instance;
    final imageProvider =
        validatedComicCoverProvider(
          manager,
          identity,
          manager?.snapshotFor(identity),
        ) ??
        CachedImageProvider(cover, sourceKey: comic.sourceKey, cid: comic.id);

    context.to(
      () => ComicCoverViewer(
        imageProvider: imageProvider,
        title: comic.title.displayText,
        heroTag: "cover${widget.heroID}",
      ),
    );
  }

  void _saveCover(BuildContext context) {
    final cover = _cover;
    if (cover == null) return;
    final provider = CachedImageProvider(
      cover,
      sourceKey: comic.sourceKey,
      cid: comic.id,
    );
    unawaited(
      _saves.save(
        read: (scope) => readImageProvider(provider, scope: scope),
        name: 'cover',
      ),
    );
  }

  ComicCoverIdentity get _coverIdentity => ComicCoverIdentity(
    comic.sourceKey,
    comic.id,
    listUrl:
        widget.useListCover &&
            _cover != null &&
            _cover!.isNotEmpty &&
            !_cover!.startsWith('file://')
        ? _cover
        : null,
  );

  String? get _cover {
    // A collection borrows its cover from the store, re-read on every build:
    // edits elsewhere (rename, reorder, custom cover) change the image.
    if (ComicCollectionStore.isCollectionSourceKey(comic.sourceKey)) {
      final current = ComicCollectionStore.find(comic.id)?.displayCover;
      if (current != null && current.trim().isNotEmpty) return current;
    }
    final cover = widget.cover?.trim().isNotEmpty == true
        ? widget.cover
        : comic.cover;
    if (cover == null || cover.trim().isEmpty) {
      return null;
    }
    return cover;
  }
}

class _StatusPill extends StatelessWidget {
  const _StatusPill({
    required this.icon,
    required this.iconColor,
    required this.text,
  });

  final IconData icon;

  final Color iconColor;

  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: context.colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(24),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, color: iconColor),
          const SizedBox(width: 8),
          Flexible(
            child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
          const SizedBox(width: 4),
        ],
      ),
    );
  }
}

class _ComicPageLoadingPlaceHolder extends StatelessWidget {
  const _ComicPageLoadingPlaceHolder({
    this.cover,
    this.title,
    required this.sourceKey,
    required this.cid,
    this.heroID,
  });

  final String? cover;

  final String? title;

  final String sourceKey;

  final String cid;

  final int? heroID;

  @override
  Widget build(BuildContext context) {
    Widget buildContainer(
      double? width,
      double? height, {
      Color? color,
      double? radius,
    }) {
      return Container(
        height: height,
        width: width,
        decoration: BoxDecoration(
          color: color ?? context.colorScheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(radius ?? 4),
        ),
      );
    }

    return Shimmer(
      color: context.isDarkMode ? Colors.grey.shade700 : Colors.white,
      child: Column(
        children: [
          Appbar(title: Text(""), backgroundColor: context.colorScheme.surface),
          const SizedBox(height: 8),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SizedBox(width: 16),
              buildImage(context),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (title != null)
                      Text((title ?? "").displayText, style: ts.s18)
                    else
                      buildContainer(200, 25),
                    const SizedBox(height: 8),
                    buildContainer(80, 20),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (context.width < changePoint)
            Row(
              children: [
                Expanded(child: buildContainer(null, 36, radius: 18)),
                const SizedBox(width: 16),
                Expanded(child: buildContainer(null, 36, radius: 18)),
              ],
            ).paddingHorizontal(16),
          const Divider(),
          const SizedBox(height: 8),
          Center(
            child: CircularProgressIndicator(
              strokeWidth: 2.4,
            ).fixHeight(24).fixWidth(24),
          ),
        ],
      ),
    );
  }

  Widget buildImage(BuildContext context) {
    Widget child;
    if (cover?.trim().isNotEmpty == true) {
      child = AnimatedImage(
        image: CachedImageProvider(cover!, sourceKey: sourceKey, cid: cid),
        width: double.infinity,
        height: double.infinity,
        fit: BoxFit.cover,
      );
    } else {
      child = const SizedBox();
    }

    return Hero(
      tag: "cover$heroID",
      child: Container(
        decoration: BoxDecoration(
          color: context.colorScheme.primaryContainer,
          borderRadius: BorderRadius.circular(8),
          boxShadow: [
            BoxShadow(
              color: context.colorScheme.outlineVariant,
              blurRadius: 1,
              offset: const Offset(0, 1),
            ),
          ],
        ),
        height: 144,
        width: 144 * 0.72,
        clipBehavior: Clip.antiAlias,
        child: child,
      ),
    );
  }
}

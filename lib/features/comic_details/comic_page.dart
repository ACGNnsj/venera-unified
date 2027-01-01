import 'package:venera_unified/features/history/history_scope.dart';
import 'package:venera_unified/features/favorites/favorites_scope.dart';
import 'package:venera_unified/components/comic_cover.dart';
import 'package:venera_unified/components/file_save_task.dart';
import 'package:venera_unified/network/request_scope.dart';

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:venera_unified/routing/local_reading.dart';
import 'package:venera_unified/routing/page_replacement.dart';
import 'package:venera_unified/components/appbar.dart';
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
import 'package:venera_unified/features/comic_details/actions.dart';
import 'package:venera_unified/features/comic_details/chapters.dart';
import 'package:venera_unified/features/comic_details/comments_preview.dart';
import 'package:venera_unified/features/comic_details/cover_viewer.dart';
import 'package:venera_unified/features/comic_details/thumbnails.dart';
import 'package:venera_unified/foundation/app_locale.dart';
import 'package:venera_unified/features/comic_source/comic_source.dart';
import 'package:venera_unified/foundation/comic_cover.dart';
import 'package:venera_unified/foundation/comic_cover_store.dart';
import 'package:venera_unified/foundation/comic_type.dart';
import 'package:venera_unified/foundation/opencc.dart';
import 'package:venera_unified/foundation/context.dart';
import 'package:venera_unified/features/history/history.dart';
import 'package:venera_unified/foundation/image_provider/cached_image.dart';
import 'package:venera_unified/features/local_comics/local_comics.dart';
import 'package:venera_unified/foundation/res.dart';
import 'package:venera_unified/features/reader/reader.dart';
import 'package:venera_unified/features/search/search.dart'
    show CrossSourceSearchButton;
import 'package:venera_unified/foundation/image_provider/read_image.dart';
import 'package:venera_unified/foundation/image_save_work.dart';
import 'package:venera_unified/foundation/appdata.dart';
import 'package:venera_unified/foundation/keyword_filter.dart';
import 'package:venera_unified/foundation/log.dart';
import 'package:venera_unified/foundation/translations.dart';
import 'package:venera_unified/foundation/widget_utils.dart';
import 'package:venera_unified/features/comic_details/comic_fallback_preview.dart';
import 'package:venera_unified/features/comic_details/comic_info_section.dart';
import 'package:venera_unified/features/comic_details/comic_page_widgets.dart';

export 'package:venera_unified/features/comic_details/comic_fallback_preview.dart'
    show
        ComicFallbackPreview,
        comicFallbackPreviewPageLimit,
        resolveComicFallbackPreview;
export 'package:venera_unified/features/comic_details/comic_info_section.dart'
    show isReadOnlyComicInfoNamespace;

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
    history ??= HistoryScope.read(context)
        .find(widget.id, ComicType(widget.sourceKey.hashCode));
    update();
  }

  @override
  History? latestHistory() =>
      HistoryScope.read(context)
          .find(widget.id, ComicType.fromKey(widget.sourceKey));

  @override
  Widget buildLoading() {
    return ComicPageLoadingPlaceHolder(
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
          ComicActionsBar(
            comic: comic,
            comicSource: comicSource,
            history: history,
            dataIsLiked: data.isLiked,
            likesCount: data.likesCount,
            isLiked: isLiked,
            isLiking: isLiking,
            isFavorite: isFavorite,
            isAddToLocalFav: isAddToLocalFav,
            readLaterAction: buildReadLaterAction(),
            likeOrUnlike: likeOrUnlike,
            openFavPanel: openFavPanel,
            quickFavorite: quickFavorite,
            showComments: showComments,
            share: share,
            download: download,
            continueRead: continueRead,
            read: read,
            onPreTranslate: preTranslate,
            onTranslationMenu: showTranslationMenu,
          ),
          buildDescription(),
          // The details tags arrive as a namespace map; flattening them lets the
          // same keyword rules that hide list items also mark a single tag here.
          ComicInfoSection(
            comic: comic,
            comicSource: comicSource,
            contextMenus: contextMenus,
            starRating: starRating,
            onTapTag: onTapTag,
            onLongPressTag: onLongPressTag,
            enableTranslation:
                appLocale.languageCode == 'zh' &&
                comicSource.enableTagsTranslate,
            keywordFilter: KeywordFilter.fromSettings(appdata.settings),
            comicKey: '${comic.sourceKey}@${comic.comicId}',
          ),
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
    isAddToLocalFav = FavoritesScope.read(context)
        .isExist(widget.id, ComicType(widget.sourceKey.hashCode));
    history = HistoryScope.read(context)
        .find(widget.id, ComicType(widget.sourceKey.hashCode));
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
    if (widget.sourceKey != 'local') syncStoredSourceTitle(context, comic);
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
                child: ListenableBuilder(
                  listenable: ComicCoverStore.changes,
                  builder: (context, _) {
                    final customFile = ComicCoverStore.fileForComic(
                      comic.sourceKey,
                      comic.id,
                    );
                    if (_cover == null && customFile == null) {
                      return const SizedBox();
                    }
                    final coverUrl = _cover ?? 'file://${customFile!.path}';
                    return ComicCoverImage(
                      sourceKey: comic.sourceKey,
                      id: comic.id,
                      url: coverUrl,
                      useListCover: widget.useListCover,
                      image: CachedImageProvider(
                        coverUrl,
                        sourceKey: comic.sourceKey,
                        cid: comic.id,
                        maxWidth: 360,
                        maxHeight: 480,
                      ),
                      builder: (image) => AnimatedImage(
                        image: image,
                        width: double.infinity,
                        height: double.infinity,
                      ),
                    );
                  },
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
                Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 8,
                  children: [
                    if (ComicSource.find(comic.sourceKey) case final source?)
                      Text(source.name, style: ts.s12),
                    CrossSourceSearchButton(
                      title: comic.title,
                      sourceKey: comic.sourceKey,
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 16),
        ],
      ),
    );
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
            child: SelectableText(comic.description!.displayText)
                .fixWidth(double.infinity),
          ),
          const SizedBox(height: 16),
          const Divider(),
        ],
      ),
    );
  }

  Widget buildChapters() {
    final collectionId = _collectionId;
    if (collectionId != null &&
        ComicCollectionStore.detailDisplayMode ==
            CollectionDetailDisplayMode.covers) {
      return ComicCollectionCovers(
        collectionId: collectionId,
        onOpenMember: (member, heroID) => context.to(
          () => ComicPage(
            id: member.comicId,
            sourceKey: member.sourceKey,
            cover: member.cachedCover,
            title: member.label,
            heroID: heroID,
          ),
        ),
      );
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
    return ComicFallbackPreviewWidget(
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
    final customFile = ComicCoverStore.fileForComic(comic.sourceKey, comic.id);
    final cover = _cover;
    if (customFile == null && cover == null) {
      return;
    }
    final identity = _coverIdentity;
    final manager = ComicCoverManager.instance;
    final ImageProvider imageProvider;
    if (customFile != null) {
      imageProvider = CachedImageProvider(
        'file://${customFile.path}',
        sourceKey: comic.sourceKey,
        cid: comic.id,
      );
    } else {
      imageProvider =
          validatedComicCoverProvider(
            manager,
            identity,
            manager?.snapshotFor(identity),
          ) ??
          CachedImageProvider(
            cover!,
            sourceKey: comic.sourceKey,
            cid: comic.id,
          );
    }

    context.to(
      () => ComicCoverViewer(
        imageProvider: imageProvider,
        title: comic.title.displayText,
        heroTag: "cover${widget.heroID}",
      ),
    );
  }

  void _saveCover(BuildContext context) {
    final customFile = ComicCoverStore.fileForComic(comic.sourceKey, comic.id);
    final cover = _cover;
    if (customFile == null && cover == null) return;
    final provider = CachedImageProvider(
      customFile != null ? 'file://${customFile.path}' : cover!,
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

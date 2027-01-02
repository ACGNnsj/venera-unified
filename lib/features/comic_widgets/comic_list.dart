import 'dart:async';
import 'dart:collection';

import 'package:venera_unified/foundation/application_preferences.dart';
import 'package:venera_unified/foundation/global_preference_store.dart';
import 'package:venera_unified/foundation/content_guard.dart';
import 'package:venera_unified/foundation/keyword_filter.dart';
export 'package:venera_unified/foundation/keyword_filter.dart'
    show ComicKeywordScope;

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/services.dart';
import 'package:venera_unified/components/appbar.dart';
import 'package:venera_unified/components/button.dart';
import 'package:venera_unified/components/gesture.dart';
import 'package:venera_unified/components/layout.dart';
import 'package:venera_unified/components/loading.dart';
import 'package:venera_unified/components/menu.dart';
import 'package:venera_unified/components/message.dart';
import 'package:venera_unified/components/scroll.dart';
import 'package:venera_unified/features/comic_source/comic_source_api.dart';
import 'package:venera_unified/routing/app_navigation.dart';
import 'package:venera_unified/foundation/appdata.dart';
import 'package:venera_unified/foundation/context.dart';
import 'package:venera_unified/foundation/log.dart';
import 'package:venera_unified/foundation/res.dart';
import 'package:venera_unified/foundation/translations.dart';
import 'package:venera_unified/foundation/widget_utils.dart';

import 'comic_tile.dart';
import 'cover_hero_ids.dart';
import 'keyword_hidden_notice.dart';

part 'comic_list_selection.dart';
part 'comic_list_loading.dart';

class SliverGridComics extends StatefulWidget {
  const SliverGridComics({
    super.key,
    required this.comics,
    this.visibleComics,
    this.onLastItemBuild,
    this.badgeBuilder,
    this.itemWrapper,
    this.menuBuilder,
    this.onTap,
    this.onLongPressed,
    void Function(int index, Comic comic, int heroID)? onTapIndex,
    void Function(int index, Comic comic, int heroID)? onLongPressedIndex,
    this.selections,
    this.showSelectionIndicator = false,
    this.selectionIndicatorEndInset,
    this.keywordScope = ComicKeywordScope.discovery,
    this.useFavoriteDisplaySettings = false,
    this.galleryColumns,
    this.galleryProgressBuilder,
    this.showHiddenCount = true,
    this.enableContextMenu = true,
  }) : _onTapIndex = onTapIndex,
       _onLongPressedIndex = onLongPressedIndex;

  final List<Comic> comics;

  /// A caller-owned filtering result. Its owner refreshes it when metadata or
  /// rules change. Keep [comics] for the hidden count and reason dialog.
  final List<Comic>? visibleComics;

  final Map<Comic, bool>? selections;
  final bool showSelectionIndicator;

  /// Places the check at the trailing edge instead of over the status badges.
  final double? selectionIndicatorEndInset;
  final ComicKeywordScope keywordScope;

  final void Function()? onLastItemBuild;

  final String? Function(Comic)? badgeBuilder;

  /// Wraps each tile, e.g. to append a size footer below the cover.
  final Widget Function(Comic comic, Widget child)? itemWrapper;

  final List<MenuEntry> Function(Comic)? menuBuilder;

  final void Function(Comic, int heroID)? onTap;

  final void Function(Comic, int heroID)? onLongPressed;

  final void Function(int index, Comic comic, int heroID)? _onTapIndex;

  final void Function(int index, Comic comic, int heroID)? _onLongPressedIndex;

  final bool useFavoriteDisplaySettings;

  /// A page-specific gallery. Zero chooses automatic columns, null follows
  /// the usual comic display mode.
  final int? galleryColumns;
  final String Function(Comic)? galleryProgressBuilder;
  final bool showHiddenCount;

  /// Whether tiles may open their context menu at all. When false, neither
  /// the built-in entries nor [menuBuilder] entries are shown.
  final bool enableContextMenu;

  @override
  State<SliverGridComics> createState() => _SliverGridComicsState();
}

class _SliverGridComicsState extends State<SliverGridComics> {
  List<Comic> comics = [];
  List<int> heroIDs = [];
  List<Comic> _inputSnapshot = [];
  late var _filter = KeywordFilter.fromSettings(appdata.settings);
  late bool _keywordFilteringEnabled;
  late var _presentation = _readPresentation();
  bool _tickerEnabled = true;
  final _parentRoutes = <ModalRoute<dynamic>>[];

  Object _readPresentation() {
    final preferences = GlobalPreferenceStore(appdata.settings);
    final favorite = comicFavoriteDisplayState();
    return (
      preferences.read(DiscoveryPreferences.comicDisplayMode),
      preferences.read(DiscoveryPreferences.comicTileScale),
      preferences.read(DiscoveryPreferences.showFavoriteStatusOnTile),
      preferences.read(DiscoveryPreferences.showHistoryStatusOnTile),
      preferences.read(DiscoveryPreferences.showDetailedReadingProgress),
      preferences.read(DiscoveryPreferences.showUpdateStatusOnTile),
      preferences.read(FavoritePreferences.onClickFavorite),
      preferences.read(FavoritePreferences.favoriteOpenDetails),
      preferences.read(AppPreferences.directOpenComic),
      appdata.settings['language'],
      favorite.isGallery,
      favorite.galleryColumns,
    );
  }

  void _refreshComics() {
    _inputSnapshot = List.of(widget.visibleComics ?? widget.comics);
    _keywordFilteringEnabled = comicKeywordFilteringEnabled(
      appdata.settings,
      widget.keywordScope,
    );
    final previousIDs = <(String, String), Queue<int>>{};
    for (var i = 0; i < comics.length; i++) {
      (previousIDs[(comics[i].sourceKey, comics[i].id)] ??= Queue<int>()).add(
        heroIDs[i],
      );
    }
    final guard = ContentGuard();
    final hideFlagged = guard.strength == ContentMaskStrength.hide;
    comics = widget.visibleComics != null
        ? _inputSnapshot
        : comicsVisibleByKeyword(
                widget.comics,
                widget.keywordScope,
                filter: _filter,
              )
              .where(
                (comic) => !hideFlagged || !guard.shouldMask(comic.sourceKey),
              )
              .toList();
    heroIDs = [
      for (final comic in comics)
        switch (previousIDs[(comic.sourceKey, comic.id)]) {
          final ids? when ids.isNotEmpty => ids.removeFirst(),
          _ => ComicCoverHeroIds.allocate(),
        },
    ];
  }

  @override
  void didUpdateWidget(covariant SliverGridComics oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Equality on Comic only compares identity, so replacement metadata must
    // refresh too. Keep a snapshot to detect callers mutating the input list.
    final input = widget.visibleComics ?? widget.comics;
    if (oldWidget.keywordScope != widget.keywordScope ||
        (oldWidget.visibleComics == null) != (widget.visibleComics == null) ||
        input.length != _inputSnapshot.length ||
        Iterable<int>.generate(input.length)
            .any((index) => !identical(input[index], _inputSnapshot[index]))) {
      if (widget.visibleComics == null) {
        _filter = KeywordFilter.fromSettings(appdata.settings);
      }
      _refreshComics();
    }
  }

  @override
  void initState() {
    _refreshComics();
    _presentation = _readPresentation();
    addComicWidgetStateListener(_onComicStatusChanged);
    appdata.settings.addListener(_onSettingsChanged);
    super.initState();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Becoming visible rebuilds the cards with the latest badge state.
    _tickerEnabled = TickerMode.valuesOf(context).enabled;
    _parentRoutes.clear();
    var route = ModalRoute.of(context);
    while (route != null && !_parentRoutes.contains(route)) {
      _parentRoutes.add(route);
      final navigatorContext = route.navigator?.context;
      route = navigatorContext == null ? null : ModalRoute.of(navigatorContext);
    }
  }

  @override
  void dispose() {
    removeComicWidgetStateListener(_onComicStatusChanged);
    appdata.settings.removeListener(_onSettingsChanged);
    super.dispose();
  }

  void _onSettingsChanged() {
    if (!mounted) return;
    final filter = widget.visibleComics == null
        ? KeywordFilter.fromSettings(appdata.settings)
        : _filter;
    final presentation = _readPresentation();
    final rulesChanged = !listEquals(filter.rules, _filter.rules);
    final filteringChanged =
        widget.visibleComics == null &&
        _keywordFilteringEnabled !=
            comicKeywordFilteringEnabled(appdata.settings, widget.keywordScope);
    if (!rulesChanged && !filteringChanged && presentation == _presentation) {
      return;
    }
    setState(() {
      _presentation = presentation;
      if (rulesChanged || filteringChanged) {
        _filter = KeywordFilter.fromSettings(appdata.settings);
        _keywordFilteringEnabled = comicKeywordFilteringEnabled(
          appdata.settings,
          widget.keywordScope,
        );
        _refreshComics();
      }
    });
  }

  void _onComicStatusChanged() {
    // Favorite/history badges change independently of list membership. The
    // caller supplies replacement metadata through didUpdateWidget.
    if (mounted &&
        _tickerEnabled &&
        _parentRoutes.every((route) => route.isCurrent)) {
      setState(() {});
    }
  }

  void update() {
    if (mounted) setState(_refreshComics);
  }

  @override
  Widget build(BuildContext context) {
    var galleryColumns = widget.galleryColumns;
    var displayMode = galleryColumns == null
        ? null
        : ComicTileDisplayMode.gallery;
    if (widget.useFavoriteDisplaySettings) {
      final favorite = comicFavoriteDisplayState();
      displayMode = favorite.isGallery
          ? ComicTileDisplayMode.gallery
          : ComicTileDisplayMode.detailed;
      galleryColumns = favorite.isGallery ? favorite.galleryColumns : null;
    }
    final grid = _SliverGridComics(
      comics: comics,
      heroIDs: heroIDs,
      selection: widget.selections,
      showSelectionIndicator: widget.showSelectionIndicator,
      selectionIndicatorEndInset: widget.selectionIndicatorEndInset,
      onLastItemBuild: widget.onLastItemBuild,
      badgeBuilder: widget.badgeBuilder,
      itemWrapper: widget.itemWrapper,
      menuBuilder: widget.menuBuilder,
      enableContextMenu: widget.enableContextMenu,
      onTap: widget.onTap,
      onLongPressed: widget.onLongPressed,
      onTapIndex: widget._onTapIndex,
      onLongPressedIndex: widget._onLongPressedIndex,
      onBlocked: update,
      displayMode: displayMode,
      galleryColumns: galleryColumns,
      galleryProgressBuilder: widget.galleryProgressBuilder,
    );
    final hidden = widget.comics.length - comics.length;
    if (!widget.showHiddenCount || hidden == 0) return grid;
    return SliverMainAxisGroup(
      slivers: [
        SliverToBoxAdapter(
          child: KeywordHiddenNotice(
            count: hidden,
            comics: () => mounted ? widget.comics : const [],
          ),
        ),
        grid,
      ],
    );
  }
}

class _SliverGridComics extends StatelessWidget {
  const _SliverGridComics({
    required this.comics,
    required this.heroIDs,
    this.onLastItemBuild,
    this.badgeBuilder,
    this.itemWrapper,
    this.menuBuilder,
    this.enableContextMenu = true,
    this.onTap,
    this.onLongPressed,
    this.onTapIndex,
    this.onLongPressedIndex,
    this.onBlocked,
    this.selection,
    required this.showSelectionIndicator,
    required this.selectionIndicatorEndInset,
    this.displayMode,
    this.galleryColumns,
    this.galleryProgressBuilder,
  });

  final List<Comic> comics;

  final List<int> heroIDs;

  final Map<Comic, bool>? selection;
  final bool showSelectionIndicator;
  final double? selectionIndicatorEndInset;

  final void Function()? onLastItemBuild;

  final String? Function(Comic)? badgeBuilder;

  final Widget Function(Comic comic, Widget child)? itemWrapper;

  final List<MenuEntry> Function(Comic)? menuBuilder;

  final bool enableContextMenu;

  final void Function(Comic, int heroID)? onTap;

  final void Function(Comic, int heroID)? onLongPressed;

  final void Function(int index, Comic comic, int heroID)? onTapIndex;

  final void Function(int index, Comic comic, int heroID)? onLongPressedIndex;

  final VoidCallback? onBlocked;

  final ComicTileDisplayMode? displayMode;

  final int? galleryColumns;
  final String Function(Comic)? galleryProgressBuilder;

  @override
  Widget build(BuildContext context) {
    return SliverGrid(
      delegate: SliverChildBuilderDelegate((context, index) {
        if (index == comics.length - 1) {
          onLastItemBuild?.call();
        }
        var badge = badgeBuilder?.call(comics[index]);
        var isSelected = selection == null
            ? false
            : selection![comics[index]] ?? false;
        Widget comic = ComicTile(
          comic: comics[index],
          enableLongPressed:
              !showSelectionIndicator ||
              onLongPressed != null ||
              onLongPressedIndex != null,
          enableContextMenu: enableContextMenu && !showSelectionIndicator,
          badge: badge,
          menuOptions: menuBuilder?.call(comics[index]),
          onTap: onTapIndex != null
              ? () => onTapIndex!(index, comics[index], heroIDs[index])
              : (onTap != null
                    ? () => onTap!(comics[index], heroIDs[index])
                    : null),
          onLongPressed: onLongPressedIndex != null
              ? () => onLongPressedIndex!(index, comics[index], heroIDs[index])
              : (onLongPressed != null
                    ? () => onLongPressed!(comics[index], heroIDs[index])
                    : null),
          onBlocked: onBlocked,
          heroID: heroIDs[index],
          displayMode: displayMode,
          galleryProgress: galleryProgressBuilder?.call(comics[index]),
        );
        final wrapper = itemWrapper;
        if (wrapper != null) {
          comic = wrapper(comics[index], comic);
        }
        if (selection == null) {
          return comic;
        }
        return AnimatedContainer(
          key: ValueKey(heroIDs[index]),
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 150),
          decoration: BoxDecoration(
            color: isSelected
                ? Theme.of(context).colorScheme.secondaryContainer
                      .toOpacity(0.72)
                : null,
            borderRadius: BorderRadius.circular(12),
          ),
          margin: const EdgeInsets.all(4),
          child: showSelectionIndicator
              ? Semantics(
                  selected: isSelected,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      comic,
                      PositionedDirectional(
                        start: selectionIndicatorEndInset == null ? 8 : null,
                        end: selectionIndicatorEndInset,
                        top: 8,
                        child: IgnorePointer(
                          child: ExcludeSemantics(
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: Theme.of(context).colorScheme.surface,
                              ),
                              child: Icon(
                                isSelected
                                    ? Icons.check_circle
                                    : Icons.radio_button_unchecked,
                                color: isSelected
                                    ? Theme.of(context).colorScheme.primary
                                    : Theme.of(context).colorScheme.onSurface,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                )
              : comic,
        );
      }, childCount: comics.length),
      gridDelegate: SliverGridDelegateWithComics(
        galleryColumns: galleryColumns,
        // Leave room for the progress text and for two status icons beside
        // the selection circle. The stored column preference stays intact.
        galleryMinWidth: galleryProgressBuilder == null
            ? 0
            : (MediaQuery.textScalerOf(context).scale(12) * 8).clamp(
                96.0,
                120.0,
              ),
        galleryExtraHeight: galleryProgressBuilder == null
            ? 0
            : ComicTile.galleryProgressHeight(context),
        forceDetailed: displayMode == ComicTileDisplayMode.detailed,
        // Q2A：传窗宽供宽窗档列数反推；手机档 delegate 内保持容器实测。
        windowWidth: context.width,
      ),
    );
  }
}

/// Return the first blocked keyword, or null if not blocked.
/// Blur rules keep the comic in the list, so only hide rules report here.
String? isBlocked(Comic item, {KeywordFilter? filter}) {
  final match = comicKeywordMatch(item, filter: filter);
  if (match == null || match.rule.action != KeywordRuleAction.hide) {
    return null;
  }
  return match.rule.keyword;
}

/// Comics visible under the active keyword-filter scope.
List<T> comicsVisibleByKeyword<T extends Comic>(
  List<T> comics,
  ComicKeywordScope scope, {
  KeywordFilter? filter,
}) {
  if (!comicKeywordFilteringEnabled(appdata.settings, scope)) return comics;
  final rules = filter ?? KeywordFilter.fromSettings(appdata.settings);
  if (rules.rules.isEmpty) return comics;
  return comics
      .where((comic) => isBlocked(comic, filter: rules) == null)
      .toList();
}

class ComicList extends StatefulWidget {
  const ComicList({
    super.key,
    this.loadPage,
    this.loadNext,
    this.leadingSliver,
    this.buildFavoriteSelectionLeading,
    this.keywordScope = ComicKeywordScope.discovery,
    this.trailingSliver,
    this.errorLeading,
    this.menuBuilder,
    this.controller,
    this.refreshHandlerCallback,
    this.reloadHandlerCallback,
    this.enablePageStorage = false,
    this.useFavoriteDisplaySettings = false,
    this.initialPage = 1,
    this.onPageChanged,
  });

  final Future<Res<List<Comic>>> Function(int page)? loadPage;

  final Future<Res<List<Comic>>> Function(String? next)? loadNext;

  final Widget? leadingSliver;
  final Widget Function(VoidCallback? selectComics)?
  buildFavoriteSelectionLeading;
  final ComicKeywordScope keywordScope;

  final Widget? trailingSliver;

  final Widget? errorLeading;

  final List<MenuEntry> Function(Comic)? menuBuilder;

  final ScrollController? controller;

  final void Function(VoidCallback c)? refreshHandlerCallback;

  final void Function(VoidCallback c)? reloadHandlerCallback;

  final bool enablePageStorage;

  final bool useFavoriteDisplaySettings;

  /// First page to show; search history entries reopen at their saved page.
  /// Defaults to 1, preserving existing behavior everywhere else.
  final int initialPage;

  /// Fired on page jumps in paging mode so callers can persist the page.
  final ValueChanged<int>? onPageChanged;

  @override
  State<ComicList> createState() => ComicListState();
}

class ComicListState extends State<ComicList> {
  void _setState(VoidCallback fn) => setState(fn);

  int? _maxPage;

  final Map<int, List<Comic>> _data = {};

  int _page = 1;

  String? _error;

  final Map<int, bool> _loading = {};

  bool _isReloading = false;

  int _generation = 0;

  String? _nextUrl;

  _SearchSelection? _favoriteSelection;

  bool _addingFavorites = false;

  late bool enablePageStorage = widget.enablePageStorage;

  void _onSearchSettingsChanged() => _handleSearchSettingsChanged();

  @override
  void initState() {
    super.initState();
    appdata.settings.addListener(_onSearchSettingsChanged);
    // ponytail: restore loads the saved page directly without backfilling
    // earlier pages; full continuity would need multi-page preloading.
    if (widget.initialPage > 1) {
      _page = widget.initialPage;
    }
  }

  void storeState() {
    if (mounted && enablePageStorage) {
      PageStorage.of(context).writeState(
        context,
        _ComicListSnapshot(
          maxPage: _maxPage,
          data: _data,
          page: _page,
          error: _error,
          nextUrl: _nextUrl,
        ),
      );
    }
  }

  void refresh() {
    if (!mounted) return;
    _generation++;
    _isReloading = false;
    _favoriteSelection = null;
    _data.clear();
    _page = 1;
    _maxPage = null;
    _error = null;
    _nextUrl = null;
    _loading.clear();
    storeState();
    setState(() {});
  }

  Future<void> reload() async {
    if (!mounted || _isReloading) return;
    final loadPage = widget.loadPage;
    if (loadPage == null || _data.isEmpty) {
      refresh();
      return;
    }
    _isReloading = true;
    final generation = _generation;
    final pages = _data.keys.toList()..sort();
    try {
      final results = await Future.wait([
        for (final page in pages) loadPage(page),
      ]);
      if (!_isCurrent(generation)) return;
      setState(() {
        _favoriteSelection = null;
        for (var index = 0; index < pages.length; index++) {
          final result = results[index];
          if (!result.success) continue;
          _data[pages[index]] = List<Comic>.from(result.data);
          if (result.subData is int) {
            _maxPage = result.subData as int;
          }
        }
        final maxPage = _maxPage;
        if (maxPage != null) {
          _data.removeWhere((page, _) => page > maxPage);
        }
      });
      storeState();
    } finally {
      if (_isCurrent(generation)) _isReloading = false;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _restoreState(PageStorage.of(context).readState(context));
    widget.refreshHandlerCallback?.call(refresh);
    widget.reloadHandlerCallback?.call(() {
      unawaited(reload());
    });
  }

  @override
  void dispose() {
    appdata.settings.removeListener(_onSearchSettingsChanged);
    _generation++;
    super.dispose();
  }

  void remove(Comic c) {
    _favoriteSelection?.items.remove(c);
    if (_favoriteSelection?.anchor == c) _favoriteSelection?.resetRange();
    if (_data[_page] == null || !_data[_page]!.remove(c)) {
      for (var page in _data.values) {
        if (page.remove(c)) {
          break;
        }
      }
    }
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final type = GlobalPreferenceStore(appdata.settings)
        .read(DiscoveryPreferences.comicListDisplayMode);
    final result = type == 'paging' ? buildPagingMode() : buildContinuousMode();
    if (widget.buildFavoriteSelectionLeading == null) return result;
    return PopScope(
      canPop: _favoriteSelection == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _favoriteSelection != null) _stopFavoriteSelection();
      },
      child: CallbackShortcuts(
        bindings: {
          if (_favoriteSelection != null && !_addingFavorites)
            const SingleActivator(LogicalKeyboardKey.escape):
                _stopFavoriteSelection,
        },
        child: result,
      ),
    );
  }

  Widget buildContinuousMode() {
    if (_error != null && _data.isEmpty) {
      return Column(
        children: [
          if (widget.errorLeading != null) widget.errorLeading!,
          _buildPageSelector(),
          Expanded(
            child: NetworkError(
              withAppbar: false,
              message: _error!,
              retry: () {
                setState(() {
                  _error = null;
                });
              },
            ),
          ),
        ],
      );
    }
    if (_data[1] == null) {
      _loadPage(1);
      return Column(
        children: [
          if (widget.errorLeading != null) widget.errorLeading!,
          Expanded(
            child: Center(
              child: CircularProgressIndicator(
                value: MediaQuery.disableAnimationsOf(context) ? 0.5 : null,
              ),
            ),
          ),
        ],
      );
    }
    final comics = _data.values.expand((element) => element).toList();
    final visible = widget.buildFavoriteSelectionLeading == null
        ? null
        : _visibleComics(comics);
    final leading = _buildResultsLeading(visible);
    return SmoothCustomScrollView(
      key: enablePageStorage ? PageStorageKey('scroll$_page') : null,
      controller: widget.controller,
      slivers: [
        ?leading,
        _buildResultsGrid(
          comics,
          visible,
          onLastItemBuild: () {
            if (_error == null &&
                (_maxPage == null || _data.length < _maxPage!)) {
              _loadPage(_data.length + 1);
            }
          },
        ),
        if (_error != null)
          SliverToBoxAdapter(
            child: Column(
              children: [
                Row(
                  children: [
                    const Icon(Icons.error_outline),
                    const SizedBox(width: 8),
                    Expanded(child: Text(_error!, maxLines: 3)),
                  ],
                ),
                const SizedBox(height: 8),
                Center(
                  child: OutlinedButton(
                    onPressed: () {
                      setState(() {
                        _error = null;
                      });
                    },
                    child: Text("Retry".tl),
                  ),
                ),
              ],
            ).paddingHorizontal(16).paddingVertical(8),
          )
        else if ((_maxPage == null || _data.length < _maxPage!) &&
            (visible == null || visible.isNotEmpty))
          const SliverListLoadingIndicator(),
        if (widget.trailingSliver != null) widget.trailingSliver!,
      ],
    );
  }
}

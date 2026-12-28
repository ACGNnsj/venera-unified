import 'dart:async';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:venera_unified/components/appbar.dart';
import 'package:venera_unified/components/button.dart';
import 'package:venera_unified/components/flyout.dart';
import 'package:venera_unified/components/menu.dart';
import 'package:venera_unified/components/message.dart';
import 'package:venera_unified/components/scroll.dart';
import 'package:venera_unified/components/window_selection_task.dart';
import 'package:venera_unified/features/comic_source/comic_source.dart';
import 'package:venera_unified/features/comic_widgets/comic_widgets.dart';
import 'package:venera_unified/features/history/history.dart';
import 'package:venera_unified/features/history/history_grouping.dart';
import 'package:venera_unified/features/history/history_scope.dart';
import 'package:venera_unified/foundation/appdata.dart';
import 'package:venera_unified/foundation/application_preferences.dart';
import 'package:venera_unified/foundation/comic_type.dart';
import 'package:venera_unified/foundation/content_guard.dart';
import 'package:venera_unified/foundation/context.dart';
import 'package:venera_unified/foundation/global_preference_store.dart';
import 'package:venera_unified/foundation/log.dart';
import 'package:venera_unified/foundation/translations.dart';
import 'package:venera_unified/routing/comic_collection_actions.dart';

class HistoryPage extends StatelessWidget {
  const HistoryPage({super.key, this.manager, this.favoritedIdentities});

  final HistoryManager? manager;

  /// Favorite identities to preserve when clearing unfavorited history,
  /// captured by the caller (the home page reads them from the favorites
  /// store). Null disables the Clear Unfavorited action entirely: an empty
  /// snapshot would delete the whole history.
  final Set<(String, int)> Function()? favoritedIdentities;

  @override
  Widget build(BuildContext context) {
    final owner =
        manager ??
        context.dependOnInheritedWidgetOfExactType<HistoryScope>()?.manager ??
        HistoryManager();
    return _HistoryView(
      key: ObjectKey(owner),
      manager: owner,
      favoritedIdentities: favoritedIdentities,
    );
  }
}

class _HistoryView extends StatefulWidget {
  const _HistoryView({
    super.key,
    required this.manager,
    this.favoritedIdentities,
  });

  final HistoryManager manager;
  final Set<(String, int)> Function()? favoritedIdentities;

  @override
  State<_HistoryView> createState() => _HistoryPageState();
}

class _HistoryPageState extends State<_HistoryView> {
  HistoryManager get _manager => widget.manager;
  late int _generation;

  int? _readGalleryColumns() {
    final store = GlobalPreferenceStore(appdata.settings);
    return store.read(HistoryPreferences.displayMode) == 'gallery'
        ? store.read(HistoryPreferences.galleryColumns)
        : null;
  }

  late int? _galleryColumns = _readGalleryColumns();

  @override
  void initState() {
    super.initState();
    _generation = _manager.connectionGeneration;
    _manager.addListener(onUpdate);
    SourceVisibility.instance.addListener(onUpdate);
    appdata.settings.addListener(_onSettingsChanged);
  }

  @override
  void dispose() {
    _manager.removeListener(onUpdate);
    SourceVisibility.instance.removeListener(onUpdate);
    appdata.settings.removeListener(_onSettingsChanged);
    _cancelRefresh?.call();
    _searchController.dispose();
    super.dispose();
  }

  List<History> _filterAllowed(List<History> source) {
    final query = _query.trim().toLowerCase();
    final matched = query.isEmpty
        ? source
        : source
              .where(
                (c) =>
                    c.title.toLowerCase().contains(query) ||
                    c.subtitle.toLowerCase().contains(query),
              )
              .toList();
    final guard = ContentGuard();
    if (guard.strength != ContentMaskStrength.hide) return matched;
    return matched.where((c) => !guard.shouldMask(c.sourceKey)).toList();
  }

  List<History> _filterVisible(List<History> source) {
    return comicsVisibleByKeyword(
      _filterAllowed(source),
      ComicKeywordScope.personal,
    );
  }

  void onUpdate() {
    if (!mounted) return;
    setState(() {
      if (_generation != _manager.connectionGeneration) {
        _generation = _manager.connectionGeneration;
        _clearSelection();
      }
      if (!_manager.isInitialized) return;
      comics = _manager.getAll();
      _updateVisibility(_filterVisible(comics));
    });
  }

  void _onSettingsChanged() {
    final next = _filterVisible(comics);
    final columns = _readGalleryColumns();
    final changed = !listEquals(next, _visibleComics);
    if (!changed && columns == _galleryColumns) return;
    setState(() {
      _galleryColumns = columns;
      if (changed) _updateVisibility(next);
    });
  }

  void _updateVisibility(List<History> next) {
    _visibleComics = next;
    if (selectedComics.isEmpty) return;
    selectedComics = {
      for (final comic in next)
        if (selectedComics.containsKey(comic)) comic: true,
    };
    if (selectedComics.isEmpty) multiSelectMode = false;
  }

  late var comics = _manager.getAll();
  late List<History> _visibleComics = _filterVisible(comics);
  final controller = FlyoutController();

  /// 标题搜索。空串表示不过滤。
  bool _searching = false;
  String _query = '';
  final _searchController = TextEditingController();

  static const _buckets = HistoryBucket.values;

  String _bucketLabel(HistoryBucket bucket) => switch (bucket) {
    HistoryBucket.today => 'Today'.tl,
    HistoryBucket.yesterday => 'Yesterday'.tl,
    HistoryBucket.lastWeek => 'Last 7 Days'.tl,
    HistoryBucket.earlier => 'Earlier'.tl,
  };

  bool multiSelectMode = false;
  bool _addingFavorites = false;
  Map<History, bool> selectedComics = {};

  void _clearSelection() {
    multiSelectMode = false;
    selectedComics = {};
  }

  void selectAll() {
    setState(() {
      selectedComics = {for (final comic in _visibleComics) comic: true};
    });
  }

  void deSelect() {
    setState(() {
      selectedComics = {};
    });
  }

  void invertSelection() {
    setState(() {
      selectedComics = {
        for (final comic in _visibleComics)
          if (!selectedComics.containsKey(comic)) comic: true,
      };
    });
  }

  void _toggleSelection(History comic) {
    if (!multiSelectMode || !_visibleComics.contains(comic)) return;
    setState(() {
      selectedComics = Map.of(selectedComics);
      if (selectedComics.remove(comic) == null) selectedComics[comic] = true;
      if (selectedComics.isEmpty) multiSelectMode = false;
    });
  }

  Future<void> _favoriteSelection(Map<History, bool> selection) async {
    if (!mounted || selection.isEmpty || _addingFavorites) return;
    final owner = WindowSelectionTask(context);
    bool isCurrent() =>
        mounted &&
        multiSelectMode &&
        identical(selectedComics, selection) &&
        _manager.connectionGeneration == _generation;
    if (!owner.canPresent || !isCurrent()) return;
    setState(() => _addingFavorites = true);
    try {
      await addComicsToFavorites(
        context,
        selection.keys.toList(),
        isCurrent: isCurrent,
        onAdded: () {
          if (isCurrent() && owner.canPresent) setState(_clearSelection);
        },
      );
    } catch (error, stack) {
      Log.error('Add history favorites', error, stack);
      if (mounted && isCurrent() && owner.canPresent) {
        context.showMessage(message: 'Error'.tl);
      }
    } finally {
      if (mounted) setState(() => _addingFavorites = false);
    }
  }

  void _removeHistory(History comic) => _manager.remove(comic.id, comic.type);

  void _deleteSelection(Map<History, bool> selection) {
    if (!mounted || !identical(selection, selectedComics)) return;
    setState(_clearSelection);
    for (final comic in selection.keys) {
      _removeHistory(comic);
    }
  }

  final _refreshing = <(String, int)>{};
  bool _refreshingAll = false;
  VoidCallback? _cancelRefresh;

  void _refreshHistory(History comic) async {
    final identity = (comic.id, comic.type.value);
    if (_refreshingAll || !_refreshing.add(identity)) return;
    try {
      final result = await _manager.refreshHistoryInfo(comic);
      if (mounted) {
        context.showMessage(
          message: result ? 'Refresh Success'.tl : 'Refresh Failed'.tl,
        );
      }
    } catch (error, stack) {
      Log.error('Refresh history', error, stack);
      if (mounted) context.showMessage(message: error.toString());
    } finally {
      _refreshing.remove(identity);
    }
  }

  void _refreshAllHistories() async {
    if (_refreshingAll || _refreshing.isNotEmpty) return;
    _refreshingAll = true;
    var cancelled = false;
    StreamIterator<RefreshProgress>? iterator;
    void cancel() {
      cancelled = true;
      unawaited(iterator?.cancel() ?? Future<void>.value());
    }

    _cancelRefresh = cancel;
    final loading = showLoadingDialog(
      context,
      withProgress: true,
      cancelButtonText: 'Cancel'.tl,
      onCancel: cancel,
      message: 'Refreshing Histories'.tl,
    );
    try {
      iterator = StreamIterator(_manager.refreshAllHistoriesStream());
      var success = 0;
      var failed = 0;
      var skipped = 0;
      while (await iterator.moveNext()) {
        if (cancelled || !mounted) return;
        final progress = iterator.current;
        if (progress.total > 0) {
          loading.setProgress(progress.current / progress.total);
        }
        success = progress.success;
        failed = progress.failed;
        skipped = progress.skipped;
      }
      if (mounted && !cancelled) {
        context.showMessage(
          message:
              'Refresh Completed: Success @success, Failed @failed, Skipped @skipped'
                  .tlParams({
                    'success': success,
                    'failed': failed,
                    'skipped': skipped,
                  }),
        );
      }
    } catch (error, stack) {
      Log.error('Refresh histories', error, stack);
      if (mounted && !cancelled) context.showMessage(message: error.toString());
    } finally {
      try {
        await iterator?.cancel();
      } finally {
        loading.close();
        _cancelRefresh = null;
        _refreshingAll = false;
      }
    }
  }

  List<Widget> _selectionActions(bool compact) {
    final selection = selectedComics;
    final canAddToCollection = !selection.keys.any(
      (e) => isComicCollectionSourceKey(e.sourceKey),
    );
    return [
      IconButton(
        icon: const Icon(Icons.select_all),
        tooltip: 'Select All'.tl,
        onPressed: _visibleComics.isEmpty ? null : selectAll,
      ),
      if (!compact) ...[
        IconButton(
          icon: const Icon(Icons.deselect),
          tooltip: 'Deselect'.tl,
          onPressed: deSelect,
        ),
        IconButton(
          icon: const Icon(Icons.flip),
          tooltip: 'Invert Selection'.tl,
          onPressed: invertSelection,
        ),
      ],
      IconButton(
        icon: const Icon(Icons.favorite_border),
        tooltip: 'Add to favorites'.tl,
        onPressed: selection.isEmpty || _addingFavorites
            ? null
            : () => _favoriteSelection(selection),
      ),
      if (canAddToCollection && !compact)
        IconButton(
          icon: const Icon(Icons.library_add),
          tooltip: 'Add to collection'.tl,
          onPressed: selection.isEmpty
              ? null
              : () => showAddToCollectionDialog(
                  context,
                  List<Comic>.of(selection.keys),
                ),
        ),
      if (compact)
        MenuButton(
          menuIdentity: selection,
          entries: [
            MenuEntry(
              icon: Icons.deselect,
              text: 'Deselect'.tl,
              onClick: deSelect,
            ),
            MenuEntry(
              icon: Icons.flip,
              text: 'Invert Selection'.tl,
              onClick: invertSelection,
            ),
            if (canAddToCollection && selection.isNotEmpty)
              MenuEntry(
                icon: Icons.library_add,
                text: 'Add to collection'.tl,
                onClick: () => showAddToCollectionDialog(
                  context,
                  List<Comic>.of(selection.keys),
                ),
              ),
            if (selection.isNotEmpty)
              MenuEntry(
                icon: Icons.delete,
                color: context.colorScheme.error,
                text: 'Delete'.tl,
                onClick: () => _deleteSelection(selection),
              ),
          ],
        )
      else
        IconButton(
          icon: const Icon(Icons.delete),
          tooltip: 'Delete'.tl,
          onPressed: selection.isEmpty
              ? null
              : () => _deleteSelection(selection),
        ),
    ];
  }

  void _toggleSearch() {
    setState(() {
      _searching = !_searching;
      if (!_searching) {
        _query = '';
        _searchController.clear();
        _updateVisibility(_filterVisible(comics));
      }
    });
  }

  List<Widget> _normalActions(bool compact) {
    void stats() => context.to(() => ReadingStatsPage(manager: _manager));
    return [
      if (!compact) ...[
        IconButton(
          icon: Icon(_searching ? Icons.search_off : Icons.search),
          tooltip: _searching ? 'Close'.tl : 'Search'.tl,
          onPressed: _toggleSearch,
        ),
        IconButton(
          icon: const Icon(Icons.query_stats),
          tooltip: 'Reading statistics'.tl,
          onPressed: stats,
        ),
        IconButton(
          icon: const Icon(Icons.refresh),
          tooltip: 'Refresh All Histories'.tl,
          onPressed: _refreshAllHistories,
        ),
      ],
      const ComicDisplayButton.history(),
      IconButton(
        icon: const Icon(Icons.checklist),
        tooltip: 'Multi-Select'.tl,
        onPressed: () => setState(() => multiSelectMode = true),
      ),
      Flyout(
        controller: controller,
        flyoutBuilder: (context) {
          return FlyoutContent(
            title: 'Clear History'.tl,
            content: Text('Are you sure you want to clear your history?'.tl),
            actions: [
              if (widget.favoritedIdentities != null) ...[
                Button.outlined(
                  onPressed: () {
                    _manager.clearUnfavoritedHistory(
                      favoritedIdentities: widget.favoritedIdentities!(),
                    );
                    context.pop();
                  },
                  child: Text('Clear Unfavorited'.tl),
                ),
                const SizedBox(width: 4),
              ],
              Button.filled(
                color: context.colorScheme.error,
                onPressed: () {
                  _manager.clearHistory();
                  context.pop();
                },
                child: Text('Clear'.tl),
              ),
            ],
          );
        },
        child: compact
            ? MenuButton(
                menuIdentity: (_manager, _generation, _searching),
                entries: [
                  MenuEntry(
                    icon: _searching ? Icons.search_off : Icons.search,
                    text: _searching ? 'Close'.tl : 'Search'.tl,
                    onClick: _toggleSearch,
                  ),
                  MenuEntry(
                    icon: Icons.query_stats,
                    text: 'Reading statistics'.tl,
                    onClick: stats,
                  ),
                  MenuEntry(
                    icon: Icons.refresh,
                    text: 'Refresh All Histories'.tl,
                    onClick: _refreshAllHistories,
                  ),
                  MenuEntry(
                    icon: Icons.clear_all,
                    text: 'Clear History'.tl,
                    onClick: controller.show,
                  ),
                ],
              )
            : IconButton(
                icon: const Icon(Icons.clear_all),
                tooltip: 'Clear History'.tl,
                onPressed: controller.show,
              ),
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final query = _query.trim().toLowerCase();
    final now = DateTime.now();
    final allowed = _filterAllowed(comics);
    final groupedAll = groupByHistoryBucket(
      allowed,
      (History h) => h.time,
      now: now,
    );
    final groupedVisible = groupByHistoryBucket(
      _visibleComics,
      (History h) => h.time,
      now: now,
    );
    final orderedBuckets = _buckets.where(groupedAll.containsKey).toList();

    Widget grid(List<History> items, {List<History>? visibleItems}) =>
        SliverGridComics(
          comics: items,
          visibleComics: visibleItems,
          keywordScope: ComicKeywordScope.personal,
          galleryColumns: _galleryColumns,
          galleryProgressBuilder: _galleryColumns == null
              ? null
              : (comic) =>
                    (comic as History).progressDescription(compact: true),
          selections: selectedComics,
          showSelectionIndicator: multiSelectMode,
          // The detailed layout already leaves a 24dp gutter after the title.
          selectionIndicatorEndInset: _galleryColumns == null ? 0 : 8,
          onTap: multiSelectMode
              ? (comic, _) => _toggleSelection(comic as History)
              : null,
          badgeBuilder: (c) {
            return ComicSource.find(c.sourceKey)?.name;
          },
          menuBuilder: (c) {
            return [
              MenuEntry(
                icon: Icons.refresh,
                text: 'Refresh Info'.tl,
                onClick: () {
                  _refreshHistory(c as History);
                },
              ),
              MenuEntry(
                icon: Icons.library_add,
                text: 'Add to collection'.tl,
                onClick: () {
                  showAddToCollectionDialog(context, [c]);
                },
              ),
              MenuEntry(
                icon: Icons.remove,
                text: 'Remove'.tl,
                color: context.colorScheme.error,
                onClick: () {
                  _removeHistory(c as History);
                },
              ),
            ];
          },
        );

    return PopScope(
      canPop: !multiSelectMode,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop && multiSelectMode) setState(_clearSelection);
      },
      child: Scaffold(
        body: SmoothCustomScrollView(
          slivers: [
            SliverLayoutBuilder(
              builder: (context, constraints) {
                final compact = constraints.crossAxisExtent < 420;
                return SliverAppbar(
                  leading: IconButton(
                    tooltip: multiSelectMode ? 'Cancel'.tl : 'Back'.tl,
                    onPressed: () {
                      if (multiSelectMode) {
                        setState(_clearSelection);
                      } else {
                        context.pop();
                      }
                    },
                    icon: Icon(
                      multiSelectMode ? Icons.close : Icons.arrow_back,
                    ),
                  ),
                  title: multiSelectMode
                      ? FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: AlignmentDirectional.centerStart,
                          child: Text(selectedComics.length.toString()),
                        )
                      : (_searching
                            ? TextField(
                                controller: _searchController,
                                autofocus: true,
                                decoration: InputDecoration(
                                  hintText: 'Search History'.tl,
                                  border: InputBorder.none,
                                ),
                                onChanged: (value) => setState(() {
                                  _query = value;
                                  _updateVisibility(_filterVisible(comics));
                                }),
                              )
                            : FittedBox(
                                fit: BoxFit.scaleDown,
                                alignment: AlignmentDirectional.centerStart,
                                child: Text('History'.tl),
                              )),
                  actions: multiSelectMode
                      ? _selectionActions(compact)
                      : _normalActions(compact),
                );
              },
            ),
            if (orderedBuckets.isEmpty && query.isNotEmpty)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 48),
                  child: Center(child: Text('No results'.tl)),
                ),
              )
            else if (orderedBuckets.isEmpty)
              grid(allowed, visibleItems: _visibleComics)
            else
              for (final bucket in orderedBuckets) ...[
                SliverToBoxAdapter(
                  child: _HistorySectionHeader(_bucketLabel(bucket)),
                ),
                grid(
                  groupedAll[bucket]!,
                  visibleItems: groupedVisible[bucket] ?? const <History>[],
                ),
              ],
          ],
        ),
      ),
    );
  }
}

class _HistorySectionHeader extends StatelessWidget {
  const _HistorySectionHeader(this.label);

  final String label;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
      child: Text(
        label,
        style: Theme.of(
          context,
        ).textTheme.titleSmall?.copyWith(color: context.colorScheme.primary),
      ),
    );
  }
}

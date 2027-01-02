part of 'comic_list.dart';

enum _SelectionAction { all, none, invert, clear, range }

class _SearchSelection {
  // Comic equality is (sourceKey, id). A repeated result counts only once,
  // on the page where it was first selected.
  final items = <Comic, int>{};
  Comic? anchor;
  int? anchorIndex;
  bool pickingEnd = false;

  void resetRange() {
    anchor = null;
    anchorIndex = null;
    pickingEnd = false;
  }

  void apply(_SelectionAction action, List<Comic> visible, int page) {
    switch (action) {
      case _SelectionAction.all:
        for (final comic in visible) {
          items.putIfAbsent(comic, () => page);
        }
      case _SelectionAction.none:
        visible.forEach(items.remove);
      case _SelectionAction.invert:
        for (final comic in visible.toSet()) {
          if (items.remove(comic) == null) items[comic] = page;
        }
      case _SelectionAction.clear:
        items.clear();
      case _SelectionAction.range:
        pickingEnd = anchor != null && !pickingEnd;
        return;
    }
    resetRange();
  }

  void select(
    Comic comic,
    List<Comic> visible,
    int page, {
    required bool extend,
    int? index,
  }) {
    final from = anchor;
    final fromIndex = anchorIndex;
    final end =
        index != null &&
            index >= 0 &&
            index < visible.length &&
            visible[index] == comic
        ? index
        : visible.indexOf(comic);
    final start = from != null && (extend || pickingEnd)
        ? (fromIndex != null &&
                  fromIndex >= 0 &&
                  fromIndex < visible.length &&
                  visible[fromIndex] == from
              ? fromIndex
              : -1)
        : -1;
    if (start >= 0) {
      if (end < 0) return;
      final first = start < end ? start : end;
      final last = start > end ? start : end;
      for (var i = first; i <= last; i++) {
        items.putIfAbsent(visible[i], () => page);
      }
    } else if (items.remove(comic) == null) {
      items[comic] = page;
    }
    if (items.containsKey(comic)) {
      anchor = comic;
      anchorIndex = end >= 0 ? end : null;
    } else if (anchor == comic) {
      anchor = null;
      anchorIndex = null;
    }
    pickingEnd = false;
  }
}

extension _ComicListSelection on ComicListState {
  void _handleSearchSettingsChanged() {
    if (!mounted || widget.buildFavoriteSelectionLeading == null) return;
    final selection = _favoriteSelection;
    _setState(() {
      if (selection == null) return;
      selection.resetRange();
      final visible = _visibleComics(selection.items.keys.toList());
      if (visible.length != selection.items.length) {
        final kept = visible.toSet();
        selection.items.removeWhere((comic, _) => !kept.contains(comic));
      }
    });
  }

  List<Comic> _allowedComics(List<Comic> comics) {
    final guard = ContentGuard();
    if (guard.strength != ContentMaskStrength.hide) return comics;
    return comics.where((c) => !guard.shouldMask(c.sourceKey)).toList();
  }

  List<Comic> _visibleComics(List<Comic> comics) =>
      comicsVisibleByKeyword(_allowedComics(comics), widget.keywordScope);

  void _stopFavoriteSelection() {
    _setState(() {
      if (_favoriteSelection?.pickingEnd == true) {
        _favoriteSelection!.pickingEnd = false;
      } else {
        _favoriteSelection = null;
      }
    });
  }

  void _showPage(int page) {
    _setState(() {
      if (_page != page) _favoriteSelection?.resetRange();
      _error = null;
      _page = page;
    });
  }

  Widget _pagingStatus(Widget body, {bool showPages = false}) {
    // Previous pages remain actionable while the next page is unavailable.
    if (_favoriteSelection != null) {
      return SmoothCustomScrollView(
        slivers: [
          ?_buildResultsLeading(const []),
          if (showPages) _buildSliverPageSelector(),
          SliverFillRemaining(hasScrollBody: false, child: body),
        ],
      );
    }
    return Column(
      children: [
        ?widget.errorLeading,
        if (showPages) _buildPageSelector(),
        Expanded(child: body),
      ],
    );
  }

  Future<void> _addFavoriteSelection(List<Comic> comics) async {
    final selection = _favoriteSelection;
    if (selection == null || _addingFavorites || comics.isEmpty) return;
    bool isCurrent() {
      if (!mounted || !identical(_favoriteSelection, selection)) return false;
      return listEquals(_visibleComics(selection.items.keys.toList()), comics);
    }

    if (!isCurrent()) return;
    _setState(() => _addingFavorites = true);
    try {
      await addComicsToFavorites(
        context,
        comics,
        isCurrent: isCurrent,
        onAdded: () {
          if (mounted && identical(_favoriteSelection, selection)) {
            _stopFavoriteSelection();
          }
        },
      );
    } catch (error, stack) {
      Log.error('Add search favorites', error, stack);
      if (mounted) context.showMessage(message: 'Error'.tl);
    } finally {
      if (mounted) _setState(() => _addingFavorites = false);
    }
  }

  Widget? _buildResultsLeading(List<Comic>? visible) {
    final buildSelectionLeading = widget.buildFavoriteSelectionLeading;
    if (buildSelectionLeading == null || visible == null) {
      return widget.leadingSliver;
    }
    final selection = _favoriteSelection;
    if (selection == null) {
      return buildSelectionLeading(
        visible.isEmpty || _addingFavorites
            ? null
            : () => _setState(() => _favoriteSelection = _SearchSelection()),
      );
    }
    final page = _page;
    final selected = selection.items;
    final pages = selected.values.toSet().length;
    final paging = _isPaging;
    final hasSelection = visible.any(selected.containsKey);
    final allSelected = hasSelection && visible.every(selected.containsKey);
    final selectAll = paging ? 'Select this page'.tl : 'Select all'.tl;
    final deselect = paging ? 'Deselect this page'.tl : 'Deselect all'.tl;
    final rangeLabel = selection.pickingEnd ? 'Cancel'.tl : 'Select range'.tl;
    final inlineRange = MediaQuery.sizeOf(context).width >= 380;
    void apply(_SelectionAction action) {
      if (!mounted ||
          _favoriteSelection != selection ||
          _addingFavorites ||
          page != _page) {
        return;
      }
      _setState(() => selection.apply(action, _visibleComics(visible), page));
    }

    final title = selection.pickingEnd
        ? 'Select the end of the range'.tl
        : paging && pages > 1
        ? 'Selected: @c · Pages: @p'.tlParams({
            'c': selected.length,
            'p': pages,
          })
        : 'Selected @c comics'.tlParams({'c': selected.length});
    return SliverAppbar(
      leading: IconButton(
        autofocus: true,
        tooltip: 'Cancel'.tl,
        icon: const Icon(Icons.close),
        onPressed: _addingFavorites ? null : _stopFavoriteSelection,
      ),
      title: FittedBox(
        fit: BoxFit.scaleDown,
        alignment: AlignmentDirectional.centerStart,
        child: Semantics(liveRegion: true, child: Text(title)),
      ),
      actions: [
        IconButton(
          tooltip: allSelected ? deselect : selectAll,
          icon: Icon(allSelected ? Icons.deselect : Icons.select_all),
          onPressed: _addingFavorites || visible.isEmpty
              ? null
              : () => apply(
                  allSelected ? _SelectionAction.none : _SelectionAction.all,
                ),
        ),
        if (selection.anchor != null && inlineRange)
          IconButton(
            tooltip: rangeLabel,
            isSelected: selection.pickingEnd,
            icon: const Icon(Icons.linear_scale),
            onPressed: _addingFavorites
                ? null
                : () => apply(_SelectionAction.range),
          ),
        IconButton(
          tooltip: 'Add to favorites'.tl,
          icon: const Icon(Icons.favorite_border),
          onPressed:
              _addingFavorites || selected.isEmpty || selection.pickingEnd
              ? null
              : () => _addFavoriteSelection(selected.keys.toList()),
        ),
        PopupMenuButton<_SelectionAction>(
          enabled: !_addingFavorites,
          onSelected: apply,
          itemBuilder: (_) => [
            if (selection.anchor != null && !inlineRange)
              PopupMenuItem(
                value: _SelectionAction.range,
                child: Text(rangeLabel),
              ),
            if (hasSelection && !allSelected)
              PopupMenuItem(
                value: _SelectionAction.none,
                child: Text(deselect),
              ),
            PopupMenuItem(
              value: _SelectionAction.invert,
              enabled: visible.isNotEmpty,
              child: Text(
                paging ? 'Invert this page'.tl : 'Invert Selection'.tl,
              ),
            ),
            if (paging)
              PopupMenuItem(
                value: _SelectionAction.clear,
                enabled: selected.isNotEmpty,
                child: Text('Clear all pages'.tl),
              ),
          ],
        ),
      ],
    );
  }

  Widget _buildResultsGrid(
    List<Comic> comics,
    List<Comic>? visible, {
    VoidCallback? onLastItemBuild,
  }) {
    final selection = _favoriteSelection;
    final page = _page;
    void select(int index, Comic comic, {required bool extend}) {
      if (selection == null ||
          _favoriteSelection != selection ||
          _addingFavorites ||
          page != _page) {
        return;
      }
      _setState(
        () => selection.select(
          comic,
          visible!,
          page,
          extend: extend,
          index: index,
        ),
      );
    }

    return SliverGridComics(
      comics: visible != null ? _allowedComics(comics) : comics,
      visibleComics: visible,
      keywordScope: widget.keywordScope,
      menuBuilder: widget.menuBuilder,
      useFavoriteDisplaySettings: widget.useFavoriteDisplaySettings,
      onLastItemBuild: onLastItemBuild,
      selections: selection == null
          ? null
          : {for (final c in visible!) c: selection.items.containsKey(c)},
      showSelectionIndicator: selection != null,
      onTapIndex: selection == null
          ? null
          : (index, comic, _) => select(
              index,
              comic,
              extend: HardwareKeyboard.instance.isShiftPressed,
            ),
      onLongPressedIndex: selection == null
          ? null
          : (index, comic, _) => select(index, comic, extend: true),
    );
  }

  Widget _buildPageSelector() {
    return Row(
      children: [
        ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 72),
          child: FilledButton(
            style: FilledButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 12),
            ),
            onPressed: _page > 1 ? () => _showPage(_page - 1) : null,
            child: Text(
              "Back".tl,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ),
        Expanded(
          child: Center(
            child: Material(
              color: Theme.of(context).colorScheme.surfaceContainer,
              borderRadius: BorderRadius.circular(8),
              child: ClickInkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: () {
                  String value = '';
                  showDialog(
                    context: appNavigation.rootContext,
                    animationStyle:
                        MediaQuery.disableAnimationsOf(
                          appNavigation.rootContext,
                        )
                        ? AnimationStyle.noAnimation
                        : null,
                    builder: (context) {
                      return ContentDialog(
                        title: "Jump to page".tl,
                        content: TextField(
                          keyboardType: TextInputType.number,
                          decoration: InputDecoration(labelText: "Page".tl),
                          inputFormatters: <TextInputFormatter>[
                            FilteringTextInputFormatter.digitsOnly,
                          ],
                          onChanged: (v) {
                            value = v;
                          },
                        ).paddingHorizontal(16),
                        actions: [
                          Button.filled(
                            onPressed: () {
                              Navigator.of(context).pop();
                              var page = int.tryParse(value);
                              if (page == null) {
                                context.showMessage(message: "Invalid page".tl);
                              } else {
                                if (page > 0 &&
                                    (_maxPage == null || page <= _maxPage!)) {
                                  _showPage(page);
                                  widget.onPageChanged?.call(page);
                                } else {
                                  context.showMessage(
                                    message: "Invalid page".tl,
                                  );
                                }
                              }
                            },
                            child: Text("Jump".tl),
                          ),
                        ],
                      );
                    },
                  );
                },
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 6,
                  ),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      "Page @page".tlParams({
                        "page": "$_page / ${_maxPage ?? '?'}",
                      }),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 72),
          child: FilledButton(
            style: FilledButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 12),
            ),
            onPressed: _page < (_maxPage ?? (_page + 1))
                ? () => _showPage(_page + 1)
                : null,
            child: Text(
              "Next".tl,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ),
      ],
    ).paddingVertical(8).paddingHorizontal(16);
  }

  Widget _buildSliverPageSelector() {
    return SliverToBoxAdapter(child: _buildPageSelector());
  }

  Widget buildPagingMode() {
    if (_error != null) {
      return _pagingStatus(
        NetworkError(
          withAppbar: false,
          message: _error!,
          retry: () => _setState(() => _error = null),
        ),
        showPages: true,
      );
    }
    if (_data[_page] == null) {
      _loadPage(_page);
      return _pagingStatus(
        Center(
          child: CircularProgressIndicator(
            value: MediaQuery.disableAnimationsOf(context) ? 0.5 : null,
          ),
        ),
      );
    }
    final comics = _data[_page]!;
    final visible = widget.buildFavoriteSelectionLeading == null
        ? null
        : _visibleComics(comics);
    final leading = _buildResultsLeading(visible);
    return SmoothCustomScrollView(
      key: enablePageStorage ? PageStorageKey('scroll$_page') : null,
      controller: widget.controller,
      slivers: [
        ?leading,
        if (_maxPage != 1) _buildSliverPageSelector(),
        _buildResultsGrid(comics, visible),
        if (_data[_page]!.length > 6 && _maxPage != 1)
          _buildSliverPageSelector(),
        if (widget.trailingSliver != null) widget.trailingSliver!,
      ],
    );
  }
}

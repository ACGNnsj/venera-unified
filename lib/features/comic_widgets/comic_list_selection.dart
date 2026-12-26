part of 'comic_list.dart';

extension _ComicListSelection on ComicListState {
  List<Comic> _visibleComics(List<Comic> comics) =>
      comicsVisibleByKeyword(comics, widget.keywordScope);

  List<Comic> _selectedComics(List<Comic> visible) {
    final selection = _favoriteSelection;
    if (selection == null) return const [];
    return visible.where(selection.contains).toSet().toList();
  }

  void _stopFavoriteSelection() {
    _setState(() => _favoriteSelection = null);
  }

  void _showPage(int page) {
    _setState(() {
      if (_page != page) _favoriteSelection = null;
      _error = null;
      _page = page;
    });
  }

  Future<void> _addFavoriteSelection(List<Comic> comics) async {
    final selection = _favoriteSelection;
    if (selection == null || _addingFavorites || comics.isEmpty) return;
    bool isCurrent() {
      if (!mounted || !identical(_favoriteSelection, selection)) return false;
      final loaded = _isPaging
          ? _data[_page] ?? const <Comic>[]
          : _data.values.expand((page) => page).toList();
      return _selectedComics(
        _visibleComics(loaded),
      ).toSet().containsAll(comics);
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
            : () => _setState(() => _favoriteSelection = <Comic>{}),
      );
    }
    final selected = _selectedComics(visible);
    final allSelected = visible.isNotEmpty && visible.every(selection.contains);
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
        child: Semantics(
          liveRegion: true,
          child: Text('Selected @c comics'.tlParams({'c': selected.length})),
        ),
      ),
      actions: [
        IconButton(
          tooltip: (allSelected ? 'Deselect all' : 'Select all').tl,
          icon: Icon(allSelected ? Icons.deselect : Icons.select_all),
          onPressed: _addingFavorites || visible.isEmpty
              ? null
              : () => _setState(() {
                  if (allSelected) {
                    selection.clear();
                  } else {
                    selection.addAll(visible);
                  }
                }),
        ),
        IconButton(
          tooltip: 'Add to favorites'.tl,
          icon: const Icon(Icons.favorite_border),
          onPressed: _addingFavorites || selected.isEmpty
              ? null
              : () => _addFavoriteSelection(selected),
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
    return SliverGridComics(
      comics: comics,
      visibleComics: visible,
      keywordScope: widget.keywordScope,
      menuBuilder: widget.menuBuilder,
      useFavoriteDisplaySettings: widget.useFavoriteDisplaySettings,
      onLastItemBuild: onLastItemBuild,
      selections: selection == null
          ? null
          : {for (final c in selection) c: true},
      showSelectionIndicator: selection != null,
      onTap: selection == null
          ? null
          : (comic, _) {
              if (_addingFavorites) return;
              _setState(() {
                if (!selection.remove(comic)) selection.add(comic);
              });
            },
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
}

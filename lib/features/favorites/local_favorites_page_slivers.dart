part of 'local_favorites_page.dart';

extension _LocalFavoritesSlivers on _LocalFavoritesPageState {
  Widget _buildSelectionAppbar(
    BuildContext context, {
    required LocalFavoritesPage target,
    required List<FavoriteItem> Function() selectedItems,
    required List<FavoriteItem> selection,
    required bool inlineSelectionActions,
    required bool canSelect,
    required bool Function() isCurrentSelection,
  }) {
    return SliverAppbar(
      style: context.width < changePoint
          ? AppbarStyle.shadow
          : AppbarStyle.blur,
      leading: Tooltip(
        message: "Cancel".tl,
        child: IconButton(icon: const Icon(Icons.close), onPressed: _cancel),
      ),
      title: Text(
        _pickingRangeEnd
            ? 'Select the end of the range'.tl
            : "Selected @c comics".tlParams({"c": selectedComics.length}),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      actions: [
        if (_rangeStart != null && canSelect)
          IconButton(
            key: const ValueKey('favorites-select-range'),
            tooltip: _pickingRangeEnd ? 'Cancel'.tl : 'Select range'.tl,
            isSelected: _pickingRangeEnd,
            icon: const Icon(Icons.linear_scale),
            selectedIcon: Icon(
              Icons.linear_scale,
              color: context.colorScheme.primary,
            ),
            onPressed: () =>
                _setState(() => _pickingRangeEnd = !_pickingRangeEnd),
          ),
        if (inlineSelectionActions) ...[
          IconButton(
            key: const ValueKey('favorites-select-all'),
            tooltip: 'Select All'.tl,
            icon: const Icon(Icons.select_all),
            onPressed: canSelect ? selectAll : null,
          ),
          IconButton(
            key: const ValueKey('favorites-invert-selection'),
            tooltip: 'Invert Selection'.tl,
            icon: const Icon(Icons.flip),
            onPressed: canSelect ? invertSelection : null,
          ),
          IconButton(
            key: const ValueKey('favorites-deselect'),
            tooltip: 'Deselect'.tl,
            icon: const Icon(Icons.deselect),
            onPressed: _cancel,
          ),
        ],
        MenuButton(
          menuIdentity: (
            _observedManager,
            _observedGeneration,
            target.folder,
            Object.hashAll(selectedComics.keys),
          ),
          entries: [
            if (!isAllFolder && selectedComics.isNotEmpty)
              MenuEntry(
                icon: Icons.drive_file_move,
                text: "Move to folder".tl,
                onClick: () {
                  if (_queryOwner?.canPresent != true ||
                      !isCurrentSelection()) {
                    return;
                  }
                  showFavoriteTransferDialog(
                    context: context,
                    manager: _observedManager,
                    source: target.folder,
                    comics: selectedItems(),
                    move: true,
                    isCurrent: isCurrentSelection,
                    onCommitted: _cancel,
                  );
                },
              ),
            if (!isAllFolder && selectedComics.isNotEmpty)
              MenuEntry(
                icon: Icons.copy,
                text: "Copy to folder".tl,
                onClick: () {
                  if (_queryOwner?.canPresent != true ||
                      !isCurrentSelection()) {
                    return;
                  }
                  showFavoriteTransferDialog(
                    context: context,
                    manager: _observedManager,
                    source: target.folder,
                    comics: selectedItems(),
                    move: false,
                    isCurrent: isCurrentSelection,
                    onCommitted: _cancel,
                  );
                },
              ),
            if (!isAllFolder)
              MenuEntry(
                icon: Icons.swap_horiz,
                text: "Migrate Source".tl,
                onClick: () {
                  if (_queryOwner?.canPresent != true ||
                      !isCurrentSelection()) {
                    return;
                  }
                  openBatchSourceMigrationDialog(
                    context,
                    folder: target.folder,
                    comics: selectedItems(),
                    onStarted: () {
                      _cancel();
                      openSourceMigrationTasksPage(context);
                    },
                  );
                },
              ),
            if (!inlineSelectionActions) ...[
              MenuEntry(
                icon: Icons.select_all,
                text: "Select All".tl,
                onClick: selectAll,
              ),
              MenuEntry(
                icon: Icons.deselect,
                text: "Deselect".tl,
                onClick: _cancel,
              ),
              MenuEntry(
                icon: Icons.flip,
                text: "Invert Selection".tl,
                onClick: invertSelection,
              ),
            ],
            if (!isAllFolder && selectedComics.isNotEmpty)
              MenuEntry(
                icon: Icons.delete_outline,
                text: "Delete Comic".tl,
                color: context.colorScheme.error,
                onClick: () {
                  if (_queryOwner?.canPresent != true ||
                      !isCurrentSelection()) {
                    return;
                  }
                  confirmFavoriteMutation(
                    context: context,
                    manager: _observedManager,
                    folder: target.folder,
                    title: "Delete".tl,
                    content: "Delete @c comics?".tlParams({
                      "c": selectedItems().length,
                    }),
                    btnColor: context.colorScheme.error,
                    isCurrent: isCurrentSelection,
                    mutate: () => _observedManager.batchDeleteComics(
                      target.folder,
                      selectedItems(),
                    ),
                    onCommitted: _cancel,
                  );
                },
              ),
            if (widget.downloadToLocal != null)
              MenuEntry(
                icon: Icons.download,
                text: "Download".tl,
                onClick: downloadSelected,
              ),
            // Hidden when the selection contains a collection, since
            // collections cannot nest.
            if (!selection.any((e) => isComicCollectionSourceKey(e.sourceKey)))
              MenuEntry(
                icon: Icons.library_add,
                text: "Add to collection".tl,
                onClick: () {
                  if (selectedItems().isEmpty) return;
                  showAddToCollectionDialog(
                    context,
                    List<Comic>.of(selectedItems()),
                  );
                },
              ),
            if (selectedComics.length == 1)
              MenuEntry(
                icon: Icons.copy,
                text: "Copy Title".tl,
                onClick: () {
                  Clipboard.setData(
                    ClipboardData(text: selectedComics.keys.first.title),
                  );
                  context.showMessage(message: "Copied".tl);
                },
              ),
            if (selectedComics.length == 1)
              MenuEntry(
                icon: Icons.chrome_reader_mode_outlined,
                text: "Read".tl,
                onClick: () {
                  final c = selectedComics.keys.first as FavoriteItem;
                  openComicReader(
                    appNavigation.rootContext,
                    id: c.id,
                    sourceKey: c.sourceKey,
                  );
                },
              ),
            if (selectedComics.length == 1)
              MenuEntry(
                icon: Icons.arrow_forward_ios,
                text: "Jump to Detail".tl,
                onClick: () {
                  final c = selectedComics.keys.first as FavoriteItem;
                  final openContext =
                      appNavigation.mainNavigatorKey?.currentContext;
                  if (openContext != null) {
                    openComicPage(
                      openContext,
                      id: c.id,
                      sourceKey: c.sourceKey,
                    );
                  }
                },
              ),
            if (selectedComics.length == 1)
              MenuEntry(
                icon: Icons.swap_horiz,
                text: "Migrate Source".tl,
                onClick: () {
                  final c = selectedComics.keys.first as FavoriteItem;
                  openSourceMigrationDialog(context, c);
                },
              ),
          ],
        ),
      ],
    );
  }

  Widget _buildComicGrid(
    BuildContext context,
    LocalFavoritesPage target,
    List<FavoriteItem> displayedComics,
    List<FavoriteItem> visibleComics,
  ) {
    return SliverGridComics(
      comics: displayedComics,
      visibleComics: visibleComics,
      keywordScope: ComicKeywordScope.personal,
      showHiddenCount: true,
      selections: _gridSelection,
      enableContextMenu: _canUseGrid,
      useFavoriteDisplaySettings: true,
      menuBuilder: (c) {
        if (!_canUseGrid) return [];
        return [
          if (!isAllFolder)
            MenuEntry(
              icon: Icons.delete,
              text: "Delete".tl,
              onClick: () async {
                if (!_canReadObservedFolder ||
                    _queryOwner?.canPresent != true ||
                    widget.folder != target.folder) {
                  return;
                }
                final item = (c as FavoriteItem).detached();
                final owner = WindowSelectionTask(context);
                try {
                  await owner.run<void>((operation) async {
                    operation.checkActive();
                    await AppDataOperations.instance.access(() async {
                      // An accepted deletion may outlive its page, but
                      // cannot enter a replacement database after queuing.
                      if (!_store.isCurrent ||
                          _observedManager.connectionGeneration !=
                              _observedGeneration ||
                          App.dataPath != _observedDataPath ||
                          !_observedManager.existsFolder(target.folder)) {
                        throw const SelectionCancelled();
                      }
                      await _observedManager.deleteComicWithId(
                        target.folder,
                        item.id,
                        item.type,
                      );
                    });
                  }, reportFailureOnClose: true);
                } on SelectionCancelled {
                  // The original caller or database retired before admission.
                } catch (error, stack) {
                  Log.error('Delete favorite', error, stack);
                  if (context.mounted &&
                      owner.canPresent &&
                      _canReadObservedFolder &&
                      widget.folder == target.folder) {
                    context.showMessage(message: error.toString());
                  }
                }
              },
            ),
          MenuEntry(
            icon: Icons.check,
            text: "Select".tl,
            onClick: () => _selectComic(c as FavoriteItem),
          ),
          if (widget.downloadToLocal != null)
            MenuEntry(
              icon: Icons.download,
              text: "Download".tl,
              onClick: () {
                downloadComic(c as FavoriteItem);
                context.showMessage(message: "Download started".tl);
              },
            ),
          MenuEntry(
            icon: Icons.library_add,
            text: "Add to collection".tl,
            onClick: () {
              showAddToCollectionDialog(context, [c]);
            },
          ),
          if (GlobalPreferenceStore(
                appdata.settings,
              ).read(FavoritePreferences.onClickFavorite) ==
              "viewDetail")
            MenuEntry(
              icon: Icons.menu_book_outlined,
              text: "Read".tl,
              onClick: () {
                final openContext =
                    appNavigation.mainNavigatorKey?.currentContext;
                if (openContext != null) {
                  openComicReader(
                    openContext,
                    id: c.id,
                    sourceKey: c.sourceKey,
                  );
                }
              },
            ),
        ];
      },
      onTap: (c, heroID) {
        if (!_canUseGrid) return;
        if (multiSelectMode) {
          _selectComic(c as FavoriteItem);
        } else if (GlobalPreferenceStore(
              appdata.settings,
            ).read(FavoritePreferences.onClickFavorite) ==
            "viewDetail") {
          final openContext = appNavigation.mainNavigatorKey?.currentContext;
          if (openContext != null) {
            openComicPage(
              openContext,
              id: c.id,
              sourceKey: c.sourceKey,
              cover: c.cover,
              title: c.title,
              heroID: heroID,
            );
          }
        } else {
          final openContext = appNavigation.mainNavigatorKey?.currentContext;
          if (openContext != null) {
            openComicReader(openContext, id: c.id, sourceKey: c.sourceKey);
          }
        }
      },
      onLongPressed: (c, heroID) {
        if (!_canUseGrid) return;
        _selectComic(c as FavoriteItem, extend: true);
      },
    );
  }
}

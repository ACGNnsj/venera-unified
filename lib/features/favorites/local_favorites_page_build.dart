part of 'local_favorites_page.dart';

extension _CompactFilterBadge on Widget {
  Widget compactFilterBadge(bool active) => active
      ? Badge(
          label: Text('•', semanticsLabel: 'Filter active'.tl),
          child: this,
        )
      : this;
}

extension _LocalFavoritesBuild on _LocalFavoritesPageState {
  Widget _build(BuildContext context, double availableWidth) {
    final target = widget;
    final selection = selectedComics.keys.cast<FavoriteItem>().toList();
    // Snapshot metadata only when an action opens, before any queued writes.
    late final selectedItems = selection
        .map((comic) => comic.detached())
        .toList();
    bool isCurrentSelection() =>
        _canReadObservedFolder &&
        !isLoading &&
        !_isFiltering &&
        !_hasListError &&
        widget.folder == target.folder &&
        multiSelectMode &&
        selection.isNotEmpty &&
        listEquals(selectedComics.keys.toList(), selection);
    var title = widget.folder;
    if (title == localAllFolderLabel) {
      title = "All".tl;
    }
    final folderTree = _canReadObservedFolder
        ? _observedManager.folderTree
        : FavoriteFolderTree.flat(const []);
    final currentFolder = folderTree.named(widget.folder);
    final childFolders = currentFolder == null
        ? const <FavoriteFolder>[]
        : folderTree.childrenOf(currentFolder.id);
    final parentFolder = currentFolder?.parentId == null
        ? null
        : folderTree.identified(currentFolder!.parentId!);
    void goToParent() {
      if (!_canReadObservedFolder ||
          _queryOwner?.canPresent != true ||
          widget.folder != target.folder ||
          currentFolder == null ||
          parentFolder == null) {
        return;
      }
      final latest = _observedManager.folderTree;
      final child = latest.named(target.folder);
      final parent = latest.identified(parentFolder.id);
      if (child?.id != currentFolder.id ||
          child?.parentId != parent?.id ||
          parent == null) {
        return;
      }
      target.onFolderSelected(false, parent.name);
    }

    final displayedComics = _displayedComics;
    final allowedComics = _allowedComics;
    final visibleComics = _visibleComics;
    _prepareComicGrid(allowedComics, visibleComics);
    final compactActions = context.width < changePoint && !isAllFolder;
    final canSelect = _canUseGrid && visibleComics.isNotEmpty;
    final inlineSelectionActions =
        availableWidth >= 440 + MediaQuery.textScalerOf(context).scale(20) * 4;
    void enterSelection() {
      if (!_canReadObservedFolder ||
          _queryOwner?.canPresent != true ||
          widget.folder != target.folder ||
          isLoading ||
          _isFiltering ||
          _hasListError ||
          _visibleComics.isEmpty) {
        return;
      }
      _setState(() {
        selectedComics.clear();
        _resetRange();
        multiSelectMode = true;
      });
    }

    void openFilterDialog() {
      final folder = widget.folder;
      final request = ++_filterRequest;
      showDialog(
        context: context,
        animationStyle: MediaQuery.disableAnimationsOf(context)
            ? AnimationStyle.noAnimation
            : null,
        builder: (context) {
          return _LocalFavoritesFilterDialog(
            initReadFilterSelect: readFilterSelect,
            updateConfig: (readFilter) {
              if (!mounted ||
                  widget.folder != folder ||
                  request != _filterRequest) {
                return;
              }
              _setState(() {
                readFilterSelect = readFilter;
                _invalidateDisplay();
                _refreshReadingFilter();
                _reconcileSelection();
              });
            },
          );
        },
      );
    }

    // An empty loading sliver would clamp the saved offset to zero before
    // the async query (or reading-status filter) can populate the grid.
    final awaitingGrid =
        displayedComics.isEmpty &&
        (isLoading || _isFiltering || _hasListError || _comicsDirty);
    Widget body = SmoothCustomScrollView(
      key: awaitingGrid
          ? const ValueKey('loading-favorites')
          : PageStorageKey('local-favorites-scroll-${widget.folder}'),
      controller: scrollController,
      slivers: [
        if (!searchMode && !multiSelectMode)
          SliverAppbar(
            style: context.width < changePoint
                ? AppbarStyle.shadow
                : AppbarStyle.blur,
            leading: Tooltip(
              message: "Folders".tl,
              child: favoritesUsesSplitPane(context.width)
                  ? const SizedBox()
                  : IconButton(
                      icon: const Icon(Icons.menu),
                      color: context.colorScheme.primary,
                      onPressed: widget.showFolders,
                    ),
            ),
            title: FavoriteFolderPath(
              currentName: title,
              parentName: parentFolder?.name,
              onParentSelected: parentFolder == null ? null : goToParent,
              onCurrentSelected: favoritesUsesSplitPane(context.width)
                  ? null
                  : () {
                      if (_queryOwner?.canPresent == true &&
                          widget.folder == target.folder) {
                        target.showFolders();
                      }
                    },
            ),
            actions: [
              if (networkSource != null && !isAllFolder)
                Tooltip(
                  message: "Sync".tl,
                  child: Flyout(
                    flyoutBuilder: (context) {
                      final source = networkSource;
                      final remoteFolder = networkFolder;
                      if (source == null || remoteFolder == null) {
                        return const SizedBox.shrink();
                      }
                      final folder = widget.folder;
                      final importFolder = widget.importFolder;
                      final generation = _observedManager.connectionGeneration;
                      final route = ModalRoute.of(context);
                      if (!identical(_updateFlyoutRoute, route)) {
                        _updateFlyoutRoute = route;
                        route?.completed.then((_) {
                          if (identical(_updateFlyoutRoute, route)) {
                            _updateFlyoutRoute = null;
                          }
                        });
                      }
                      bool isCurrent() =>
                          _canReadObservedFolder &&
                          widget.folder == folder &&
                          widget.importFolder == importFolder &&
                          _observedManager.connectionGeneration == generation &&
                          _observedManager.findLinked(folder) ==
                              (source, remoteFolder) &&
                          NavigationAdmission.allows(this.context);
                      return _FavoriteFolderSyncPanel(
                        networkSource: source,
                        networkFolder: remoteFolder,
                        onUpdate: (pages) async {
                          if (!isCurrent()) return;
                          await importFolder(
                            this.context,
                            source,
                            pages,
                            folder,
                            remoteFolder,
                          );
                          if (isCurrent()) updateComics();
                        },
                      );
                    },
                    child: Builder(
                      builder: (context) {
                        return IconButton(
                          icon: const Icon(Icons.sync),
                          onPressed: () {
                            if (_updateFlyoutRoute == null &&
                                NavigationAdmission.allows(context)) {
                              Flyout.of(context).show();
                            }
                          },
                        );
                      },
                    ),
                  ),
                ),
              const FavoriteDisplayButton(),
              if (!compactActions)
                Tooltip(
                  message: "Filter".tl,
                  child: IconButton(
                    icon: const Icon(Icons.sort_rounded),
                    color: readFilterSelect != readFilterList[0]
                        ? context.colorScheme.primaryContainer
                        : null,
                    onPressed: openFilterDialog,
                  ),
                ),
              Tooltip(
                message: "Search".tl,
                child: IconButton(
                  icon: const Icon(Icons.search),
                  onPressed: () {
                    _setState(() {
                      keyword = "";
                      searchHasUpper = false;
                      _searchController.clear();
                      searchMode = true;
                      _refreshSearchResults();
                    });
                  },
                ),
              ),
              if (!compactActions)
                IconButton(
                  tooltip: 'Select comics'.tl,
                  icon: const Icon(Icons.checklist_rounded),
                  onPressed: canSelect ? enterSelection : null,
                ),
              if (!isAllFolder)
                MenuButton(
                  menuIdentity: (
                    _observedManager,
                    _observedGeneration,
                    target.folder,
                    currentFolder?.id,
                    currentFolder?.parentId,
                    childFolders.length,
                    compactActions,
                    canSelect,
                    readFilterSelect,
                  ),
                  entries: [
                    if (compactActions)
                      MenuEntry(
                        icon: Icons.sort_rounded,
                        text: "Filter".tl,
                        onClick: openFilterDialog,
                      ),
                    if (compactActions && canSelect)
                      MenuEntry(
                        icon: Icons.checklist_rounded,
                        text: 'Select comics'.tl,
                        onClick: enterSelection,
                      ),
                    if (currentFolder?.parentId == null)
                      MenuEntry(
                        icon: Icons.create_new_folder_outlined,
                        text: 'Create subfolder'.tl,
                        onClick: () {
                          if (!_canReadObservedFolder ||
                              currentFolder == null ||
                              _queryOwner?.canPresent != true) {
                            return;
                          }
                          newFolder(
                            context,
                            parentId: currentFolder.id,
                            onChanged: (_) => target.updateFolderList(),
                          );
                        },
                      ),
                    MenuEntry(
                      icon: Icons.drive_file_move_outline,
                      text: 'Move folder'.tl,
                      onClick: () {
                        if (!_canReadObservedFolder ||
                            _queryOwner?.canPresent != true) {
                          return;
                        }
                        moveFavoriteFolder(
                          context,
                          folder: target.folder,
                          isCurrent: () =>
                              _canReadObservedFolder &&
                              widget.folder == target.folder,
                          onCommitted: target.updateFolderList,
                        );
                      },
                    ),
                    MenuEntry(
                      icon: Icons.edit_outlined,
                      text: "Rename".tl,
                      onClick: () {
                        _ownFolderMutations++;
                        renameFavoriteFolder(
                          context,
                          manager: _observedManager,
                          folder: target.folder,
                          isCurrent: () =>
                              _canReadObservedFolder &&
                              widget.folder == target.folder,
                          onRenamed: (name) {
                            target.updateFolderList();
                            if (_canReadObservedFolder &&
                                _queryOwner?.canPresent == true &&
                                widget.folder == target.folder) {
                              _pagePublishedSelection = true;
                              target.onFolderSelected(false, name);
                            }
                          },
                        ).whenComplete(() {
                          _ownFolderMutations--;
                        });
                      },
                    ),
                    if (childFolders.isNotEmpty)
                      MenuEntry(
                        icon: Icons.folder_copy_outlined,
                        text: 'Sort subfolders'.tl,
                        onClick: () {
                          if (!_canReadObservedFolder ||
                              currentFolder == null ||
                              widget.folder != target.folder ||
                              _queryOwner?.canPresent != true) {
                            return;
                          }
                          sortFolders(
                            context,
                            initialParentId: currentFolder.id,
                            isCurrent: () =>
                                _canReadObservedFolder &&
                                widget.folder == target.folder,
                          ).then<void>(
                            (_) {
                              if (_canReadObservedFolder &&
                                  widget.folder == target.folder &&
                                  _queryOwner?.canPresent == true) {
                                target.updateFolderList();
                              }
                            },
                            onError: (Object error, StackTrace stack) {
                              Log.error(
                                'Favorite subfolder order',
                                error,
                                stack,
                              );
                            },
                          );
                        },
                      ),
                    MenuEntry(
                      icon: Icons.reorder,
                      text: 'Reorder comics'.tl,
                      onClick: () {
                        if (_queryOwner?.canPresent != true) return;
                        reorderFavoriteComics(
                          context,
                          manager: _observedManager,
                          folder: target.folder,
                          isCurrent: () =>
                              _canReadObservedFolder &&
                              widget.folder == target.folder,
                        );
                      },
                    ),
                    MenuEntry(
                      icon: Icons.upload_file,
                      text:
                          (childFolders.isEmpty
                                  ? 'Export'
                                  : 'Export this folder only (no subfolders)')
                              .tl,
                      onClick: () {
                        if (!_canReadObservedFolder ||
                            _queryOwner?.canPresent != true ||
                            widget.folder != target.folder) {
                          return;
                        }
                        final json = _observedManager.folderToJson(
                          target.folder,
                        );
                        saveFileForWindow(
                          context,
                          data: utf8.encode(json),
                          filename: "${target.folder}.json",
                        );
                      },
                    ),
                    MenuEntry(
                      icon: Icons.update,
                      text: "Update Comics Info".tl,
                      onClick: () {
                        if (_queryOwner?.canPresent != true ||
                            !_canReadObservedFolder ||
                            widget.folder != target.folder) {
                          return;
                        }
                        _refreshMetadata(context, target.folder);
                      },
                    ),
                    MenuEntry(
                      icon: Icons.swap_horiz,
                      text: "Migrate Source".tl,
                      onClick: () async {
                        if (_queryOwner?.canPresent != true ||
                            !_canReadObservedFolder ||
                            widget.folder != target.folder) {
                          return;
                        }
                        final comics = await _observedManager
                            .getFolderComicsAsync(target.folder);
                        if (!context.mounted) return;
                        openBatchSourceMigrationDialog(
                          context,
                          folder: target.folder,
                          comics: comics,
                          onStarted: () =>
                              openSourceMigrationTasksPage(context),
                        );
                      },
                    ),
                    MenuEntry(
                      icon: Icons.delete_outline,
                      text: "Delete Folder".tl,
                      color: context.colorScheme.error,
                      onClick: () {
                        if (_queryOwner?.canPresent != true) return;
                        if (childFolders.isNotEmpty) {
                          context.showMessage(
                            message:
                                'Move subfolders before deleting this folder'
                                    .tl,
                          );
                          return;
                        }
                        _ownFolderMutations++;
                        confirmFavoriteMutation(
                          context: context,
                          manager: _observedManager,
                          folder: target.folder,
                          title: "Delete".tl,
                          content:
                              '${"Delete folder '@f' ?".tlParams({"f": target.folder})}\n${'Only favorite records in this folder are removed; comic files are kept.'.tl}',
                          btnColor: context.colorScheme.error,
                          isCurrent: () =>
                              _canReadObservedFolder &&
                              widget.folder == target.folder,
                          mutate: () =>
                              _observedManager.deleteFolder(target.folder),
                          onCommitted: () {
                            target.updateFolderList();
                            if (_canReadObservedFolder &&
                                _queryOwner?.canPresent == true &&
                                widget.folder == target.folder) {
                              _pagePublishedSelection = true;
                              target.onFolderSelected(false, null);
                            }
                          },
                        ).whenComplete(() {
                          _ownFolderMutations--;
                        });
                      },
                    ),
                  ],
                ).compactFilterBadge(
                  compactActions && readFilterSelect != readFilterList[0],
                ),
            ],
          )
        else if (multiSelectMode)
          _buildSelectionAppbar(
            context,
            target: target,
            selectedItems: () => selectedItems,
            selection: selection,
            inlineSelectionActions: inlineSelectionActions,
            canSelect: canSelect,
            isCurrentSelection: isCurrentSelection,
          )
        else if (searchMode)
          SliverAppbar(
            style: context.width < changePoint
                ? AppbarStyle.shadow
                : AppbarStyle.blur,
            leading: Tooltip(
              message: "Cancel".tl,
              child: IconButton(
                icon: const Icon(Icons.close),
                onPressed: _exitSearch,
              ),
            ),
            title: TextField(
              controller: _searchController,
              autofocus: true,
              decoration: InputDecoration(
                hintText: "Search".tl,
                border: UnderlineInputBorder(),
              ),
              onChanged: (v) {
                keyword = v;
                searchHasUpper = keyword.contains(RegExp(r'[A-Z]'));
                updateSearchResult();
              },
            ).paddingBottom(8).paddingRight(8),
          ),
        if (!searchMode && !multiSelectMode && childFolders.isNotEmpty) ...[
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Text(
                'Subfolders are separate. Comics below belong directly to this folder.'
                    .tl,
              ),
            ),
          ),
          SliverList.builder(
            itemCount: childFolders.length,
            itemBuilder: (context, index) {
              final folder = childFolders[index];
              return ListTile(
                leading: const Icon(Icons.folder_outlined),
                title: Text(folder.name),
                trailing: const Icon(Icons.chevron_right),
                onTap: () {
                  if (_canReadObservedFolder &&
                      _queryOwner?.canPresent == true) {
                    target.onFolderSelected(false, folder.name);
                  }
                },
              );
            },
          ),
        ],
        if (_hasListError)
          SliverToBoxAdapter(
            child: Column(
              children: [
                Text((_loadError ?? _readingError).toString()),
                TextButton(
                  onPressed: () {
                    if (_loadError != null) {
                      updateComics();
                    } else {
                      _setState(() {
                        _invalidateCompletion();
                        _refreshReadingFilter();
                      });
                    }
                  },
                  child: Text('Retry'.tl),
                ),
              ],
            ),
          ),
        if ((isLoading || _isFiltering) && displayedComics.isEmpty)
          SliverToBoxAdapter(
            child: SizedBox(
              height: 200,
              child: Center(
                child: CircularProgressIndicator(
                  value: MediaQuery.disableAnimationsOf(context) ? 0.5 : null,
                ),
              ),
            ),
          )
        else if (!_hasListError || displayedComics.isNotEmpty) ...[
          if (!searchMode && displayedComics.length < comics.length)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 8,
                ),
                child: Text(
                  'Hidden by reading-status filter: @a comics'.tlParams({
                    'a': comics.length - displayedComics.length,
                  }),
                ),
              ),
            ),
          _comicGrid ??= _buildComicGrid(
            context,
            target,
            allowedComics,
            visibleComics,
          ),
        ],
      ],
    );
    body = AppScrollBar(
      topPadding: 48,
      controller: scrollController,
      child: ScrollConfiguration(
        behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
        child: body,
      ),
    );
    // A progress sliver would move every tile on each background refresh.
    body = Stack(
      children: [
        body,
        if ((isLoading || _isFiltering) && displayedComics.isNotEmpty)
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: LinearProgressIndicator(
              value: MediaQuery.disableAnimationsOf(context) ? 0.5 : null,
            ),
          ),
      ],
    );
    // Changing modes must not insert/remove an ancestor of the whole grid.
    body = Focus(
      autofocus: multiSelectMode || searchMode,
      skipTraversal: true,
      onKeyEvent: (node, event) {
        if (event is KeyDownEvent &&
            event.logicalKey == LogicalKeyboardKey.escape &&
            _dismissLocalMode()) {
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: body,
    );
    return PopScope(
      canPop: !multiSelectMode && !searchMode && parentFolder == null,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        if (!_dismissLocalMode()) {
          goToParent();
        }
      },
      child: body,
    );
  }
}

part of 'local_favorites_page.dart';

extension _LocalFavoritesState on _LocalFavoritesPageState {
  bool get isAllFolder => widget.folder == localAllFolderLabel;

  bool get _canReadObservedFolder =>
      mounted &&
      _queryOwner?.active == true &&
      _store.isCurrent &&
      _observedManager.connectionGeneration == _observedGeneration &&
      App.dataPath == _observedDataPath;

  bool get _canRefresh =>
      _tickerEnabled &&
      _queryOwner?.canPresent == true &&
      _parentRoutes.every((route) => route.isCurrent);

  bool get _hasReadingFilter =>
      readFilterSelect == 'UnCompleted' || readFilterSelect == 'Completed';

  bool get _usesReadingFilter => !searchMode && _hasReadingFilter;

  bool get _isFiltering => _usesReadingFilter && _readingLoading;

  bool get _hasListError =>
      _loadError != null || (_usesReadingFilter && _readingError != null);

  bool get _canUseGrid =>
      _canReadObservedFolder && !isLoading && !_isFiltering && !_hasListError;

  void _invalidateDisplay() {
    _displayedCache = null;
    _allowedCache = null;
    _allowedInput = null;
    _visibleCache = null;
    _visibleInput = null;
  }

  List<FavoriteItem> get _displayedComics => searchMode
      ? searchResults
      : _hasReadingFilter
      ? _displayedCache ?? const []
      : comics;

  void updateSearchResult() {
    _setState(_refreshSearchResults);
  }

  void _refreshSearchResults() {
    if (keyword.trim().isEmpty) {
      searchResults = comics;
    } else {
      final variants =
          <String>{
                keyword,
                if (OpenCC.hasChineseSimplified(keyword))
                  OpenCC.simplifiedToTraditional(keyword),
                if (OpenCC.hasChineseTraditional(keyword))
                  OpenCC.traditionalToSimplified(keyword),
              }
              .map(
                (value) =>
                    value.split(' ').where((word) => word.isNotEmpty).toList(),
              )
              .toList();
      searchResults = [];
      for (var comic in comics) {
        if (variants.any((words) => _matchSearchWords(words, comic))) {
          searchResults.add(comic);
        }
      }
    }
  }

  void _replaceComics(List<FavoriteItem> value) {
    comics = value;
    _blockedCache.clear();
    _invalidateCompletion();
    // Keep the last filtered grid until its replacement is ready. Folder
    // changes and explicit filter changes clear it before starting a read.
    if (!_usesReadingFilter) _invalidateDisplay();
    if (searchMode) _refreshSearchResults();
    _refreshReadingFilter();
    _reconcileSelection();
  }

  List<FavoriteItem> get _allowedComics {
    final displayed = _displayedComics;
    if (identical(_allowedInput, displayed) && _allowedCache != null) {
      return _allowedCache!;
    }
    _allowedInput = displayed;
    final guard = ContentGuard();
    if (guard.strength != ContentMaskStrength.hide) {
      return _allowedCache = displayed;
    }
    final allowed = displayed
        .where((comic) => !guard.shouldMask(comic.sourceKey))
        .toList();
    return _allowedCache = allowed.length == displayed.length
        ? displayed
        : allowed;
  }

  List<FavoriteItem> get _visibleComics {
    final allowed = _allowedComics;
    if (identical(_visibleInput, allowed) && _visibleCache != null) {
      return _visibleCache!;
    }
    _visibleInput = allowed;
    if (!_filterPersonalLists || _keywordFilter.rules.isEmpty) {
      return _visibleCache = allowed;
    }
    final visible = allowed
        .where(
          (comic) => !_blockedCache.putIfAbsent(
            comic,
            () => isBlocked(comic, filter: _keywordFilter) != null,
          ),
        )
        .toList();
    return _visibleCache = visible.length == allowed.length ? allowed : visible;
  }

  void _prepareComicGrid(List<FavoriteItem> input, List<FavoriteItem> visible) {
    if (!identical(input, _gridInput) ||
        !identical(visible, _gridVisibleInput) ||
        _gridFolder != widget.folder ||
        _gridCanUse != _canUseGrid ||
        !mapEquals(selectedComics, _gridSelection)) {
      _gridInput = input;
      _gridVisibleInput = visible;
      _gridFolder = widget.folder;
      _gridCanUse = _canUseGrid;
      _gridSelection = Map<Comic, bool>.unmodifiable(selectedComics);
      _comicGrid = null;
    }
  }

  void _reconcileSelection() {
    if (!_canRefresh || _isFiltering) return;
    if (selectedComics.isEmpty) {
      _resetRange();
      return;
    }
    selectedComics = {
      for (final comic in _visibleComics)
        if (selectedComics[comic] == true) comic: true,
    };
    // Returning from a menu or refreshing covers does not change the anchor.
    if (!selectedComics.containsKey(_rangeStart)) {
      _pickingRangeEnd = false;
      _rangeStart = selectedComics.keys.lastOrNull;
    }
    if (selectedComics.isEmpty) multiSelectMode = false;
  }

  /// Persists the fallback to the overview after the open folder disappears.
  ///
  /// Emptying the list is not enough: the selected folder lives in the page's
  /// preferences, so a restart would reopen a folder that no longer exists.
  /// The callback goes through [LocalFavoritesPage.onFolderSelected] (the
  /// page's setFolder) after the frame that emptied the list, and only while
  /// this page still observes the same missing folder, so a restore that
  /// recreates the folder first wins.
  void _leaveMissingFolder(String folder) {
    if (_leavingMissingFolder) return;
    _leavingMissingFolder = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _leavingMissingFolder = false;
      if (_pagePublishedSelection || _ownFolderMutations > 0) return;
      if (!mounted || widget.folder != folder || !_canReadObservedFolder) {
        return;
      }
      if (folder == localAllFolderLabel) return;
      if (_observedManager.existsFolder(folder)) return;
      widget.onFolderSelected(false, null);
    });
  }

  void _loadComics() {
    _comicsDirty = false;
    final manager = _observedManager;
    final generation = ++_queryGeneration;
    final folder = widget.folder;
    bool acceptResult() {
      if (generation != _queryGeneration) return false;
      if (!_canReadObservedFolder || widget.folder != folder) {
        // This read is still the latest; dropping it must not leave the
        // loading flag set for a later reopen of the same owner.
        isLoading = false;
        return false;
      }
      isLoading = false;
      if (!_comicsDirty) return true;
      if (_canRefresh) _loadComics();
      return false;
    }

    _loadError = null;
    isLoading = false;
    try {
      final count = isAllFolder
          ? manager.totalComics
          : manager.folderComics(folder);
      if (!isAllFolder && !manager.existsFolder(folder)) {
        _replaceComics([]);
        _leaveMissingFolder(folder);
      } else if (count < _asyncDataFetchLimit) {
        _replaceComics(
          isAllFolder
              ? manager.getAllComics()
              : manager.getFolderComics(folder),
        );
      } else {
        isLoading = true;
        final reading = isAllFolder
            ? manager.getAllComicsAsync()
            : manager.getFolderComicsAsync(folder);
        unawaited(
          reading.then<void>(
            (value) {
              if (!acceptResult()) return;
              _store.rememberFolder(folder, _observedDataPath, value);
              if (_canRefresh) {
                _setState(() => _replaceComics(value));
              } else {
                _pendingComics = value;
              }
            },
            onError: (Object error, StackTrace stack) {
              Log.error('Favorites query', error, stack);
              if (!acceptResult()) return;
              _loadError = error;
              if (_canRefresh) _setState(() {});
            },
          ),
        );
      }
    } catch (error, stack) {
      Log.error('Favorites query', error, stack);
      isLoading = false;
      _loadError = error;
    }
    _setState(() {});
  }

  void _invalidateCompletion() {
    ++_readingGeneration;
    _completed = null;
    _completionInput = null;
    _readingLoading = false;
    _readingError = null;
  }

  void _applyReadingFilter() {
    final completed = _completed!;
    final showCompleted = readFilterSelect == 'Completed';
    _displayedCache = comics
        .where(
          (comic) =>
              completed.contains((comic.id, comic.type.value)) == showCompleted,
        )
        .toList();
    _visibleCache = null;
    _visibleInput = null;
  }

  void _refreshReadingFilter() {
    if (!_canReadObservedFolder ||
        !_canRefresh ||
        !_usesReadingFilter ||
        _comicsDirty ||
        isLoading) {
      return;
    }
    if (identical(_completionInput, comics) && _completed != null) {
      if (_displayedCache == null) _applyReadingFilter();
      return;
    }
    if (_readingLoading || _readingError != null) return;
    final input = comics;
    final history = _history;
    if (input.isEmpty || history?.isInitialized != true) {
      _completionInput = input;
      _completed = const {};
      _applyReadingFilter();
      return;
    }
    final request = ++_readingGeneration;
    final historyGeneration = history!.connectionGeneration;
    _readingLoading = true;
    bool isCurrent() =>
        _canReadObservedFolder &&
        request == _readingGeneration &&
        identical(input, comics) &&
        identical(history, _history) &&
        history.connectionGeneration == historyGeneration;
    unawaited(
      history
          .completedAmongAsync(
            input.map((comic) => (comic.id, comic.type.value)),
          )
          .then<void>(
            (completed) {
              if (!isCurrent()) return;
              _readingLoading = false;
              _completionInput = input;
              _completed = completed;
              if (_canRefresh && _usesReadingFilter) {
                _setState(() {
                  _applyReadingFilter();
                  _reconcileSelection();
                });
              } else {
                _displayedCache = null;
              }
            },
            onError: (Object error, StackTrace stack) {
              if (!isCurrent()) return;
              Log.error('Favorite reading filter', error, stack);
              _readingLoading = false;
              _readingError = error;
              if (_canRefresh && _usesReadingFilter) _setState(() {});
            },
          ),
    );
  }

  void _resumeVisibleWork() {
    if (!_canReadObservedFolder || !_canRefresh) return;
    _parentWasCovered = false;
    if (_comicsDirty) {
      if (!isLoading) _loadComics();
      return;
    }
    final pending = _pendingComics;
    if (pending != null) {
      _pendingComics = null;
      _replaceComics(pending);
    }
    _refreshReadingFilter();
    _reconcileSelection();
  }

  bool _matchSearchWords(Iterable<String> words, FavoriteItem comic) {
    for (var k in words) {
      if (k.isEmpty) continue;
      if (checkKeyWordMatch(k, comic.title, false)) {
        continue;
      } else if (comic.subtitle != null &&
          checkKeyWordMatch(k, comic.subtitle!, false)) {
        continue;
      } else if (comic.tags.any((tag) {
        if (checkKeyWordMatch(k, tag, true)) {
          return true;
        } else if (tag.contains(':') &&
            checkKeyWordMatch(k, tag.split(':')[1], true)) {
          return true;
        } else if (appLocale.languageCode != 'en' &&
            checkKeyWordMatch(k, tag.translateTagsToCN, true)) {
          return true;
        }
        return false;
      })) {
        continue;
      } else if (checkKeyWordMatch(k, comic.author, true)) {
        continue;
      }
      return false;
    }
    return true;
  }

  bool checkKeyWordMatch(String keyword, String compare, bool needEqual) {
    String temp = compare;
    // 没有大写的话, 就转成小写比较, 避免搜索需要注意大小写
    if (!searchHasUpper) {
      temp = temp.toLowerCase();
    }
    if (needEqual) {
      return keyword == temp;
    }
    return temp.contains(keyword);
  }

  void invertSelection() {
    if (!_canReadObservedFolder || isLoading || _isFiltering || _hasListError) {
      return;
    }
    _setState(() {
      selectedComics = {
        for (final comic in _visibleComics)
          if (selectedComics[comic] != true) comic: true,
      };
      _pickingRangeEnd = false;
      _rangeStart = selectedComics.keys.lastOrNull;
    });
  }

  bool _dismissLocalMode() {
    if (!_canReadObservedFolder || _queryOwner?.canPresent != true) {
      return false;
    }
    if (_pickingRangeEnd) {
      _setState(() => _pickingRangeEnd = false);
      return true;
    }
    if (multiSelectMode) {
      _cancel();
      return true;
    }
    if (searchMode) {
      _exitSearch();
      return true;
    }
    return false;
  }

  void _exitSearch() {
    _setState(() {
      searchMode = false;
      keyword = '';
      searchHasUpper = false;
      _searchController.clear();
      _refreshReadingFilter();
      _reconcileSelection();
    });
  }

  bool downloadComic(FavoriteItem c) =>
      widget.downloadToLocal?.call(c) ?? false;

  void downloadSelected() {
    int count = 0;
    for (var c in selectedComics.keys) {
      if (downloadComic(c as FavoriteItem)) {
        count++;
      }
    }
    if (count > 0) {
      context.showMessage(
        message: "Added @c comics to download queue.".tlParams({"c": count}),
      );
    }
  }

  void _cancelMetadataUpdates() {
    for (final task in _metadataTasks.toList()) {
      task.cancel();
    }
  }

  void _refreshMetadata(BuildContext context, String folder) {
    final owner = WindowSelectionTask(context);
    _metadataTasks.add(owner);
    final result = showFavoriteMetadataDialog(
      context: context,
      owner: owner,
      manager: _observedManager,
      folder: folder,
      isCurrent: () => _canReadObservedFolder && widget.folder == folder,
    );
    unawaited(
      result.then<void>(
        (_) {
          _metadataTasks.remove(owner);
        },
        onError: (Object error, StackTrace stack) {
          // Presentation reports its original error and host; consume this page's
          // completion without transferring that failure to another page.
          _metadataTasks.remove(owner);
        },
      ),
    );
  }

  void _cancel() {
    _setState(() {
      selectedComics.clear();
      _resetRange();
      multiSelectMode = false;
    });
  }
}

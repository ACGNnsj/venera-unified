part of 'continuous_view.dart';

extension _ContinuousWaterfall on ContinuousModeState {
  WaterfallController _createWaterfall() => WaterfallController(
    imageWork: widget.imageWork,
    maxChapter: data.maxChapter,
    load: widget.loadChapter,
    chapterId: widget.chapterId,
    onChanged: () {
      if (mounted) _setState(() {});
    },
    onPreviousError: widget.onPreviousError,
  );

  WaterfallFlowView get _waterfallFlow => _waterfall.flow;

  VoidCallback _holdWaterfallLoading(bool needsLoading) {
    _releaseWaterfallLoading?.call();
    if (!needsLoading) return () {};
    final onLoading = widget.onContentLoading;
    var active = true;
    void release({bool notify = true}) {
      if (!active) return;
      active = false;
      if (identical(_releaseWaterfallLoading, release)) {
        _releaseWaterfallLoading = null;
      }
      if (notify) onLoading(false);
    }

    _releaseWaterfallLoading = release;
    onLoading(true);
    return () => release();
  }

  int get _flowImageCount => crossChapter ? _waterfallFlow.imageCount : maxPage;

  int get _flowItemCount => _flowImageCount + 2;

  void _initSegments() {
    if (!crossChapter ||
        !_waterfallFlow.isEmpty ||
        navigation.content.images == null) {
      return;
    }
    _waterfall.initialize(
      WaterfallChapterSegment(
        chapter: currentChapter,
        eid: widget.chapterId(currentChapter),
        images: images,
      ),
    );
  }

  WaterfallChapterSegment? _segmentOfChapter(int chapter) {
    return _waterfallFlow.segmentOfChapter(chapter);
  }

  WaterfallImageRef? _imageRefAt(int index) {
    if (!crossChapter) {
      if (index <= 0 || index > images.length) return null;
      return WaterfallImageRef(
        position: ReaderImagePosition(
          chapter: currentChapter,
          imageNumber: index,
          chapterId: widget.chapterId(currentChapter),
        ),
        imageKey: images[index - 1],
        isFirstInSegment: index == 1,
      );
    }
    return _waterfallFlow.imageRefAt(index);
  }

  Future<void> _ensureWaterfallImagesAfter(int current) async {
    if (!crossChapter || !mounted) return;
    await _waterfall.ensureAfter(
      current: current,
      threshold: math.max(preCacheCount, 1),
    );
  }

  Future<void> _ensureWaterfallImagesBefore(int current) async {
    if (!crossChapter || !mounted) return;
    final waterfall = _waterfall;
    final revision = waterfall.revision;
    bool isCurrent() =>
        mounted &&
        identical(_waterfall, waterfall) &&
        revision == waterfall.revision;
    final insertedCount = await waterfall.ensureBefore(
      current: current,
      threshold: math.max(preCacheCount, 1),
      beforeInsert: _waitForScrollIdle,
    );
    if (!isCurrent() || insertedCount == 0) {
      return;
    }
    // The fetch may finish after the user has moved to a different page.
    // Item positions still describe the old list until its next layout.
    ItemPosition? anchor;
    for (final item in itemPositionsListener.itemPositions.value) {
      if (item.index > 0 &&
          item.itemTrailingEdge > 0 &&
          item.itemLeadingEdge < 1 &&
          (anchor == null || item.index < anchor.index)) {
        anchor = item;
      }
    }
    final anchorIndex = anchor?.index ?? current;
    final anchorAlignment = anchor?.itemLeadingEdge ?? 0;
    _scrollController?.resetLayoutAnchor();
    _isRestoringPrependedSegmentPosition = true;
    _setState(() {});
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (!isCurrent()) return;
      itemScrollController.jumpTo(
        index: anchorIndex + insertedCount,
        alignment: anchorAlignment,
      );
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (isCurrent()) {
          _isRestoringPrependedSegmentPosition = false;
        }
      });
    });
  }

  Future<void> _waitForScrollIdle(RequestScope scope) async {
    while (mounted && _scrollController?.hasClients == true) {
      scope.check();
      final scrolling = _scrollController!.position.isScrollingNotifier;
      if (!scrolling.value) return;
      final idle = Completer<void>();
      void changed() {
        if (!scrolling.value && !idle.isCompleted) idle.complete();
      }

      scrolling.addListener(changed);
      try {
        await scope.run(() => idle.future);
      } finally {
        scrolling.removeListener(changed);
      }
      // Drag-to-ballistic transitions can publish a transient idle state.
    }
    scope.check();
  }

  bool _canAnchorFlowImage(int index) {
    if (_isRestoringPrependedSegmentPosition ||
        _isNavigatingWaterfallLocation) {
      return false;
    }
    final ref = _imageRefAt(index);
    if (ref == null) return false;
    final pending = navigation.state.pendingPage;
    if (pending != null &&
        (ref.position.chapter != currentChapter ||
            ref.position.imageNumber != pending)) {
      return false;
    }
    final isTarget =
        ref.position.chapter == currentChapter &&
        ref.position.imageNumber == (pending ?? currentPage);
    return imageStates.whereType<ComicImageState>().any((state) {
      final image = (state.widget.image as ReaderDisplayImageProvider).image;
      return (state.readyForAutoReading || isTarget) &&
          image.eid == ref.position.chapterId &&
          image.page == ref.position.imageNumber &&
          image.imageKey == ref.imageKey;
    });
  }

  void _setReaderLocation(WaterfallImageRef imageRef) {
    var segment = _segmentOfChapter(imageRef.position.chapter);
    var chapterChanged = currentChapter != imageRef.position.chapter;
    if (segment != null && chapterChanged) {
      navigation.restoreChapter(imageRef.position.chapter);
      navigation.replaceChapterImages(segment.images);
      // Wait until the scroll/layout callback has finished before updating UI.
      final waterfall = _waterfall;
      Future.microtask(() {
        if (mounted && identical(_waterfall, waterfall)) {
          widget.onActiveChapterChanged();
        }
      });
    }
    if (chapterChanged || currentPage != imageRef.position.imageNumber) {
      navigation.reportPage(imageRef.position.imageNumber);
    }
  }

  int? _waterfallIndexOfChapterPage(int chapter, int page) {
    if (!crossChapter) return page;
    final segment = _segmentOfChapter(chapter);
    if (segment == null) return null;
    return _waterfallFlow.imageIndexOf(
      ReaderImagePosition(
        chapter: chapter,
        chapterId: segment.eid,
        imageNumber: page,
      ),
    );
  }

  Future<bool> _loadWaterfallNavigationChapter(
    WaterfallController waterfall,
    int chapter,
  ) async {
    try {
      return await waterfall.navigate(chapter);
    } catch (e, stack) {
      if (!mounted || !identical(_waterfall, waterfall)) return false;
      widget.onNavigationError(chapter, e, stack);
      return false;
    }
  }

  Future<void> _navigateToWaterfallChapter(
    int chapter, {
    required bool toLastPage,
  }) async {
    final waterfall = _waterfall;
    final needsLoading = _segmentOfChapter(chapter) == null;
    final releaseLoading = _holdWaterfallLoading(needsLoading);
    _isRestoringPrependedSegmentPosition = false;
    _isNavigatingWaterfallLocation = false;
    final loading = _loadWaterfallNavigationChapter(waterfall, chapter);
    final revision = waterfall.revision;
    bool isCurrent() =>
        mounted &&
        identical(_waterfall, waterfall) &&
        revision == waterfall.revision;
    try {
      if (!await loading || !isCurrent()) {
        return;
      }
    } finally {
      if (isCurrent()) {
        releaseLoading();
      }
    }
    var segment = _segmentOfChapter(chapter);
    if (segment == null || segment.images.isEmpty) return;
    var page = toLastPage ? segment.images.length : 1;
    var index = _waterfallIndexOfChapterPage(chapter, page);
    if (index == null) return;
    var imageRef = _imageRefAt(index);
    if (imageRef == null) return;
    _scrollController?.resetLayoutAnchor();
    _isNavigatingWaterfallLocation = true;
    _setState(() {
      _setReaderLocation(imageRef);
      navigation.setJumpToLastPage(false);
    });
    widget.onUpdate();
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (!isCurrent()) return;
      itemScrollController.jumpTo(index: index);
      _futurePosition = null;
      cacheImages(index, index);
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (isCurrent()) {
          _isNavigatingWaterfallLocation = false;
        }
      });
    });
  }

  bool _predownload(
    WaterfallImageRef image, {
    void Function(bool success)? onDone,
  }) {
    if (image.imageKey.startsWith('file://')) return true;
    return _imageDownloads.preload(
      image.imageKey,
      data.sourceKey,
      data.comicId,
      image.position.chapterId,
      onDone: onDone,
    );
  }

  /// Decoded-image lookahead, decoupled from the encoded prefetch count.
  /// TV low memory arrives as a decode budget (see images_host) and only
  /// precaches a single neighbour; regular devices take two. Zero disables
  /// decoded prefetch while encoded prefetch keeps running.
  int get _decodedAhead {
    final cap = data.decodePixelBudget != null ? 1 : 2;
    if (preCacheCount <= 0) return 0;
    return preCacheCount < cap ? preCacheCount : cap;
  }

  void _precacheDecode(WaterfallImageRef image) {
    final key = image.imageKey;
    // Error-page gate: placeholders and local files need no decoded prefetch.
    if (key.startsWith('file://') ||
        key.startsWith(missingDownloadPagePrefix)) {
      return;
    }
    // Pixel guards live inside the provider (TV decodeSize, maxImagePixel,
    // 8192 absolute edge); byte-size gating needs decoded dimensions this
    // view does not hold, so no ImageInfo is retained here by design.
    final translation = ReaderImageProvider.translationFor(
      sourceKey: data.sourceKey,
      cid: data.comicId,
      eid: image.position.chapterId,
      page: image.position.imageNumber,
    );
    final provider = ReaderImageProvider(
      key,
      data.sourceKey,
      data.comicId,
      image.position.chapterId,
      image.position.imageNumber,
      enableResize: true,
      decodePixelBudget: data.decodePixelBudget,
      diagnostics: widget.imageWork.diagnostics,
      translationKey: translation.key,
      translationConfig: translation.config,
      translated: translation.translated,
    );
    final diagnostics = widget.imageWork.diagnostics;
    if (diagnostics != null) {
      final before = PaintingBinding.instance.imageCache.statusForKey(provider);
      diagnostics.recordCache(
        provider.hashCode,
        pending: before.pending,
        keepAlive: before.keepAlive,
        live: before.live,
      );
    }
    _imagePrecache.preload(provider, createLocalImageConfiguration(context));
    if (diagnostics != null) {
      final after = PaintingBinding.instance.imageCache.statusForKey(provider);
      diagnostics.recordCache(
        provider.hashCode,
        pending: after.pending,
        keepAlive: after.keepAlive,
        live: after.live,
      );
    }
  }

  void _precacheNeighbour(int index) {
    final imageRef = _imageRefAt(index);
    if (imageRef == null) return;
    if (!crossChapter && index > maxPage) return;
    // Decoded entries are deduplicated by ImageCache key and released by the
    // existing post-frame release + LRU, so segment.cached stays encoded-only.
    _precacheDecode(imageRef);
  }

  void _cacheImages(int firstVisible, int lastVisible) {
    if (!mounted) return;
    for (int i = firstVisible - _decodedAhead; i < firstVisible; i++) {
      _precacheNeighbour(i);
    }
    for (int i = lastVisible + 1; i <= lastVisible + _decodedAhead; i++) {
      _precacheNeighbour(i);
    }
    for (
      int i = lastVisible + _decodedAhead + 1;
      i <= lastVisible + preCacheCount;
      i++
    ) {
      if (crossChapter) {
        var imageRef = _imageRefAt(i);
        if (imageRef == null) continue;
        var segment = _segmentOfChapter(imageRef.position.chapter);
        if (segment != null &&
            !segment.cached.contains(imageRef.position.imageNumber) &&
            _predownload(
              imageRef,
              onDone: (success) {
                if (!success) {
                  segment.cached.remove(imageRef.position.imageNumber);
                }
              },
            )) {
          segment.cached.add(imageRef.position.imageNumber);
        }
      } else if (i <= maxPage &&
          !cached[i] &&
          _predownload(
            _imageRefAt(i)!,
            onDone: (success) {
              if (!success && i < cached.length) cached[i] = false;
            },
          )) {
        cached[i] = true;
      }
    }
  }
}

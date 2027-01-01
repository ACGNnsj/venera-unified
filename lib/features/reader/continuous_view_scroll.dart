part of 'continuous_view.dart';

extension _ContinuousScroll on ContinuousModeState {
  void _schedulePositionUpdate() {
    if (_disposed || !mounted || _positionUpdateScheduled) return;
    _positionUpdateScheduled = true;
    final owner = widget.imageWork;
    final controller = navigation;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _positionUpdateScheduled = false;
      if (mounted &&
          identical(widget.imageWork, owner) &&
          identical(navigation, controller)) {
        onPositionChanged();
      }
    }, debugLabel: 'reader current image position');
    SchedulerBinding.instance.ensureVisualUpdate();
  }

  Iterable<
    ({
      int index,
      Rect bounds,
      ReaderImageProvider image,
      bool loading,
      bool fullyVisible,
      bool sizeKnown,
    })
  >
  _visibleImageBounds(RenderBox viewport) sync* {
    // A distant scroll can mount a second, hidden list for its crossfade.
    // Match the active scroll owner, not cached indices that can predate a resize.
    final controller = _scrollController;
    if (controller == null || !controller.hasClients) return;
    final segments = crossChapter
        ? _waterfallFlow.segments
        : const <WaterfallChapterSegment>[];
    for (final state in imageStates) {
      if (!state.mounted) continue;
      final scrollable = state.context
          .findAncestorStateOfType<ScrollableState>();
      if (scrollable == null ||
          !controller.positions.contains(scrollable.position)) {
        continue;
      }
      final box = state.context.findRenderObject();
      if (box is! RenderBox || !box.attached || !box.hasSize) continue;
      final RenderObject? listViewport = RenderAbstractViewport.maybeOf(box);
      if (listViewport is! RenderBox || !listViewport.hasSize) continue;
      final image = (state.widget.image as ReaderDisplayImageProvider).image;
      if (image.cid != data.comicId || image.sourceKey != data.sourceKey) {
        continue;
      }
      final chapter = crossChapter
          ? segments
                .where((segment) => segment.eid == image.eid)
                .firstOrNull
                ?.chapter
          : image.eid == widget.chapterId(currentChapter)
          ? currentChapter
          : null;
      if (chapter == null) continue;
      final index = _waterfallIndexOfChapterPage(chapter, image.page);
      if (index == null || _imageRefAt(index)?.imageKey != image.imageKey) {
        continue;
      }
      final imageBounds = MatrixUtils.transformRect(
        box.getTransformTo(listViewport),
        Offset.zero & box.size,
      );
      final clipped = imageBounds.intersect(Offset.zero & listViewport.size);
      if (clipped.isEmpty) continue;
      final transform = listViewport.getTransformTo(viewport);
      final fullBounds = MatrixUtils.transformRect(transform, imageBounds);
      final bounds = MatrixUtils.transformRect(transform, clipped);
      final visible = bounds.intersect(Offset.zero & viewport.size);
      yield (
        index: index,
        bounds: bounds,
        image: image,
        loading:
            state is ComicImageState &&
            state.autoReadingImageState == AutoReadingImageState.loading,
        sizeKnown: state is ComicImageState && state.hasKnownImageSize,
        fullyVisible:
            fullBounds.isFinite &&
            !fullBounds.isEmpty &&
            visible.width >= fullBounds.width - 0.001 &&
            visible.height >= fullBounds.height - 0.001,
      );
    }
  }

  void _onPositionChanged() {
    if (_disposed || !mounted) return;
    _scrollController?.syncPosition();
    final viewport = context.findRenderObject();
    if (viewport is! RenderBox || !viewport.attached || !viewport.hasSize) {
      return;
    }
    final viewportBounds = Offset.zero & viewport.size;
    final visible = _visibleImageBounds(viewport)
        .where(
          (image) =>
              image.bounds.isFinite &&
              !image.bounds.intersect(viewportBounds).isEmpty,
        )
        .toList();
    final currentIndex = _waterfallIndexOfChapterPage(
      currentChapter,
      navigation.state.pendingPage ?? currentPage,
    );
    final current = visible
        .where((image) => image.index == currentIndex)
        .firstOrNull;
    // Loading placeholders have arbitrary dimensions. Do not let one replace
    // a decoded requested page before its real image geometry is known.
    // A probe-sized placeholder still counts as arbitrary here: only a
    // decoded frame (or the requested page itself) may compete.
    final keepDecodedPage =
        current != null &&
        !current.loading &&
        (current.fullyVisible ||
            current.bounds.intersect(viewportBounds).height >=
                viewportBounds.height * 0.5);
    final scrolling =
        _scrollController?.hasClients == true &&
        _scrollController!.position.isScrollingNotifier.value;
    if (_reserveResumeSpace &&
        (scrolling ||
            (current != null && visible.every((image) => !image.loading)))) {
      _setState(() => _reserveResumeSpace = false);
    }
    // A loading placeholder must not rewrite the requested page from
    // temporary dimensions: while the scroll position is still settling
    // (initial layout, jumps) or before the target page's real size is
    // known (header probe or decode), keep the requested page. Gestures
    // and explicit navigation can still change location.
    final keepLoadingPage =
        current?.loading == true &&
        fingers == 0 &&
        (scrolling || !(current?.sizeKnown ?? false));
    final page = keepLoadingPage
        ? currentIndex
        : resolveCurrentReaderImage(
            images: visible
                .where(
                  (image) =>
                      // A decoded requested page keeps out every loading
                      // neighbor; otherwise a neighbor still sized by the
                      // placeholder (neither probe nor decode has landed)
                      // must not win on arbitrary dimensions.
                      (!keepDecodedPage || !image.loading) &&
                      (!image.loading ||
                          image.sizeKnown ||
                          image.index == currentIndex),
                )
                .map((image) => (index: image.index, bounds: image.bounds)),
            viewport: viewportBounds,
            currentIndex: currentIndex,
          );
    void updateCenter(int? fallbackPage) {
      if (!data.vertical) return;
      // Menu actions use the center, independently of the progress anchor.
      // Keep the owning segment when an adjacent chapter straddles the center.
      final index = resolveCenteredReaderImage(
        images: visible.map(
          (image) => (index: image.index, bounds: image.bounds),
        ),
        viewport: viewportBounds,
        currentIndex: fallbackPage ?? currentIndex,
      );
      final targetIndex = index ?? fallbackPage;
      final position = targetIndex == null
          ? null
          : _imageRefAt(targetIndex)?.position;
      final owner = position == null
          ? null
          : position.chapter == currentChapter
          ? images
          : _segmentOfChapter(position.chapter)?.images;
      _center = position == null || owner == null
          ? null
          : (
              chapter: position.chapter,
              chapterId: position.chapterId,
              images: owner,
              index: position.imageNumber - 1,
            );
      _centerContent = _center == null ? null : navigation.content;
    }

    final previousCenter = centeredImage;
    if (page == null) {
      if (!(crossChapter &&
          (_isRestoringPrependedSegmentPosition ||
              _isNavigatingWaterfallLocation))) {
        updateCenter(null);
        if (previousCenter != centeredImage) widget.onUpdate();
      }
      return;
    }
    var imageRef = _imageRefAt(page);
    if (imageRef == null) {
      if (!(crossChapter &&
          (_isRestoringPrependedSegmentPosition ||
              _isNavigatingWaterfallLocation))) {
        updateCenter(null);
        if (previousCenter != centeredImage) widget.onUpdate();
      }
      return;
    }
    if (crossChapter &&
        (_isRestoringPrependedSegmentPosition ||
            _isNavigatingWaterfallLocation)) {
      // The update dropped here would be lost once the flag clears and
      // no further layout change fires it; retry on the next frame.
      _schedulePositionUpdate();
      return;
    }
    final progressChanged =
        imageRef.position.chapter != currentChapter ||
        imageRef.position.imageNumber != currentPage;
    if (progressChanged) {
      if (crossChapter) {
        _setReaderLocation(imageRef);
      } else {
        navigation.reportPage(page);
      }
    }
    updateCenter(page);
    if (progressChanged || previousCenter != centeredImage) widget.onUpdate();
    // Equal-sized short pages can keep the current page away from either edge.
    // Prefetch from the visible range instead of relying on page selection.
    var firstVisible = page;
    var lastVisible = page;
    for (final image in visible) {
      firstVisible = math.min(firstVisible, image.index);
      lastVisible = math.max(lastVisible, image.index);
    }
    cacheImages(firstVisible, lastVisible);
    if (crossChapter) {
      _ensureWaterfallImagesBefore(firstVisible);
      _ensureWaterfallImagesAfter(lastVisible);
    }
  }

  AutoReadingImageReadiness get _autoReadingImages {
    final controller = _scrollController;
    if (_disposed ||
        !mounted ||
        controller == null ||
        !controller.hasClients ||
        isLongPressing ||
        fingers > 0 ||
        _isRestoringPrependedSegmentPosition ||
        _isNavigatingWaterfallLocation ||
        controller.position.isScrollingNotifier.value) {
      return AutoReadingImageReadiness(
        AutoReadingImageState.blocked,
        navigation.content,
      );
    }
    final visible = imageStates
        .whereType<ComicImageState>()
        .where((image) => image.visibleInReader)
        .toList();
    final state = combineAutoReadingImageStates(
      visible.map((image) => image.autoReadingImageState),
    );
    return AutoReadingImageReadiness(state, <Object>{
      for (final image in visible) image.widget.image,
    });
  }

  AutoReadingStep _autoScroll(
    double distance, {
    required bool acrossChapters,
    bool skipUnavailableImages = false,
  }) {
    final images = autoReadingImages;
    if (images.state == AutoReadingImageState.blocked ||
        (!skipUnavailableImages &&
            images.state != AutoReadingImageState.ready)) {
      return AutoReadingStep.waiting;
    }
    final position = scrollController.position;
    final scale = (photoViewController.scale ?? 1.0).clamp(1.0, _maxScale);
    final pan = photoViewController.position;
    final direction = data.reverse ? -1.0 : 1.0;
    final panAlongAxis = data.vertical ? pan.dy : pan.dx;
    final zoomOverflow = position.viewportDimension * (scale - 1) / 2;
    final lastIndex = crossChapter && !acrossChapters
        ? _waterfallIndexOfChapterPage(currentChapter, maxPage)!
        : _flowImageCount;
    final last = itemPositionsListener.itemPositions.value
        .where((item) => item.index == lastIndex)
        .firstOrNull;
    var available = position.maxScrollExtent - position.pixels;
    double? remaining;
    if (last != null) {
      // Item positions are unscaled. Include the clipped zoomed tail and pan
      // before deciding that the chapter has reached the physical viewport end.
      remaining =
          (last.itemTrailingEdge - 1) * position.viewportDimension * scale +
          zoomOverflow +
          direction * panAlongAxis;
      available = math.min(available, math.max(0.0, remaining / scale));
      if (remaining <= 0.5) {
        if (crossChapter &&
            acrossChapters &&
            _waterfallFlow.lastChapter! < data.maxChapter) {
          if (_waterfall.afterError != null) return AutoReadingStep.finished;
          _ensureWaterfallImagesAfter(_flowImageCount);
          return AutoReadingStep.waiting;
        }
        if (!crossChapter &&
            acrossChapters &&
            currentChapter < data.maxChapter) {
          navigation.toChapter(currentChapter + 1);
          return AutoReadingStep.waiting;
        }
        if (crossChapter && acrossChapters && skipUnavailableImages) {
          final finalImage = _imageRefAt(lastIndex);
          if (finalImage != null &&
              finalImage.position.chapter != currentChapter) {
            // Short error placeholders can expose the final chapter before
            // scrolling moves the active location into that chapter.
            _scrollController?.resetLayoutAnchor();
            itemScrollController.jumpTo(index: lastIndex);
            _setReaderLocation(finalImage);
            return AutoReadingStep.advanced;
          }
        }
        return AutoReadingStep.finished;
      }
    }
    if (available <= 0) {
      final tail = math.min(
        remaining ?? 0.0,
        zoomOverflow + direction * panAlongAxis,
      );
      if (tail <= 0.5) return AutoReadingStep.waiting;
      final shift = math.min(distance, tail) * direction;
      photoViewController.updateMultiple(
        position: data.vertical
            ? pan.translate(0, -shift)
            : pan.translate(-shift, 0),
      );
      return AutoReadingStep.advanced;
    }
    _futurePosition = null;
    scrollController.jumpTo(
      position.pixels + math.min(distance / scale, available),
    );
    return AutoReadingStep.advanced;
  }

  void _smoothTo(double offset) {
    final original = _scrollController;
    if (_disposed ||
        !mounted ||
        original == null ||
        original.positions.length != 1 ||
        HardwareKeyboard.instance.isShiftPressed) {
      return;
    }
    final position = original.position;
    if (!position.hasPixels || !position.hasContentDimensions) return;
    if (!identical(_smoothPosition, position)) {
      _smoothPosition = position;
      _futurePosition = null;
    }
    var currentLocation = position.pixels;
    var old = _futurePosition;
    _futurePosition ??= currentLocation;
    double k = (_futurePosition! - currentLocation).abs() / 1600 + 1;
    final customSpeed = data.scrollSpeed;
    k *= customSpeed;
    _futurePosition = _futurePosition! + offset * k;
    var beforeOffset = (_futurePosition! - currentLocation).abs();
    _futurePosition = _futurePosition!.clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    var afterOffset = (_futurePosition! - currentLocation).abs();
    if (_futurePosition == old) return;
    var target = _futurePosition!;
    var duration = const Duration(milliseconds: 160);
    if (afterOffset < beforeOffset) {
      duration = duration * (afterOffset / beforeOffset);
      if (duration < Duration(milliseconds: 10)) {
        duration = Duration(milliseconds: 10);
      }
    }
    final generation = ++_smoothGeneration;
    original
        .animateTo(_futurePosition!, duration: duration, curve: Curves.linear)
        .then((_) {
          if (_disposed ||
              !mounted ||
              generation != _smoothGeneration ||
              !identical(_scrollController, original) ||
              original.positions.length != 1 ||
              !identical(original.position, position)) {
            return;
          }
          var current = position.pixels;
          if (current == target && current == _futurePosition) {
            _futurePosition = null;
          }
        });
  }

  void onPointerSignal(PointerSignalEvent event) {
    if (_disposed || !mounted) return;
    if (event is PointerScrollEvent) {
      if (!ContinuousModeState._isMouseScrolling) {
        _setState(() {
          ContinuousModeState._isMouseScrolling = true;
        });
      }
      if (isCTRLPressed) {
        return;
      }
      smoothTo(event.scrollDelta.dy);
    }
  }

  void onScroll() {
    if (_disposed || !mounted || _scrollController?.hasClients != true) return;
    if (prepareToPrevChapter) {
      jumpToNextChapter = false;
      jumpToPrevChapter =
          scrollController.offset <
          scrollController.position.minScrollExtent - chapterSwipeThreshold;
    } else if (prepareToNextChapter) {
      jumpToNextChapter =
          scrollController.offset >
          scrollController.position.maxScrollExtent + chapterSwipeThreshold;
      jumpToPrevChapter = false;
    }
  }

  bool _onScaleUpdate([double? scale]) {
    if (_disposed || !mounted) return true;
    if (prepareToNextChapter || prepareToPrevChapter) {
      _setState(() {
        prepareToPrevChapter = false;
        prepareToNextChapter = false;
      });
      widget.onFloatingButton(0);
    }
    var isZoomedIn = (scale ?? photoViewController.scale) != 1.0;
    if (isZoomedIn != this.isZoomedIn) {
      _setState(() {
        this.isZoomedIn = isZoomedIn;
      });
    }
    return false;
  }

  bool _scrollPage(bool forward, {required bool animated}) {
    if (_disposed || !mounted || navigation.isDisposed || !scrollsByPage) {
      return false;
    }
    final scroll = _scrollController;
    // A temporarily unavailable viewport is not the end of a chapter. Consume
    // the turn so volume input cannot fall through to chapter navigation.
    if (scroll == null ||
        scroll.positions.length != 1 ||
        navigation.content.isLoading ||
        _isRestoringPrependedSegmentPosition ||
        _isNavigatingWaterfallLocation ||
        isLongPressing ||
        fingers > 1) {
      return true;
    }
    final position = scroll.position;
    if (!position.hasPixels ||
        !position.hasContentDimensions ||
        position.viewportDimension <= 0) {
      return true;
    }
    final scale = (photoViewController.scale ?? 1.0).clamp(1.0, _maxScale);
    final distance = position.viewportDimension * 0.85;
    final target = (position.pixels + (forward ? distance : -distance) / scale)
        .clamp(position.minScrollExtent, position.maxScrollExtent);
    _smoothGeneration++;
    _futurePosition = null;
    if ((target - position.pixels).abs() <= 0.5) {
      if (imageStates.whereType<ComicImageState>().any(
        (image) =>
            image.visibleInReader &&
            image.autoReadingImageState == AutoReadingImageState.loading,
      )) {
        return true;
      }
      // Zoom clips the list's top/bottom even at a scroll boundary. Reveal that
      // remaining part before acknowledging the end to volume navigation.
      final pan = photoViewController.position;
      final overflow = position.viewportDimension * (scale - 1) / 2;
      final remaining = overflow + (forward ? pan.dy : -pan.dy);
      if (remaining > 0.5) {
        final shift = math.min(distance, remaining);
        photoViewController.updateMultiple(
          position: pan.translate(0, forward ? -shift : shift),
        );
        return true;
      }
      if (forward &&
          crossChapter &&
          _waterfallFlow.lastChapter! < data.maxChapter &&
          _waterfall.afterError == null) {
        unawaited(_ensureWaterfallImagesAfter(_flowImageCount));
        return true;
      }
      return false;
    }
    if (!animated || MediaQuery.disableAnimationsOf(context)) {
      scroll.jumpTo(target);
    } else {
      final chapter = currentChapter;
      unawaited(
        position
            .animateTo(
              target,
              duration: const Duration(milliseconds: 200),
              curve: Curves.easeOut,
            )
            .then<void>(
              (_) {},
              onError: (Object error, StackTrace stack) {
                if (!_disposed &&
                    mounted &&
                    identical(scroll, _scrollController) &&
                    scroll.positions.contains(position)) {
                  widget.onNavigationError(chapter, error, stack);
                }
              },
            ),
      );
    }
    return true;
  }

  void _handleKeyEvent(KeyEvent event) {
    if (_disposed || !mounted) return;
    if (event.logicalKey == LogicalKeyboardKey.controlLeft ||
        event.logicalKey == LogicalKeyboardKey.controlRight) {
      _setState(() {
        if (event is KeyDownEvent) {
          isCTRLPressed = true;
        } else if (event is KeyUpEvent) {
          isCTRLPressed = false;
        }
      });
    }
    if (event is KeyUpEvent) {
      return;
    }
    bool? forward;
    if ((!data.vertical && !data.reverse) &&
        event.logicalKey == LogicalKeyboardKey.arrowRight) {
      forward = true;
    } else if (data.reverse &&
        event.logicalKey == LogicalKeyboardKey.arrowLeft) {
      forward = true;
    } else if (data.vertical &&
        event.logicalKey == LogicalKeyboardKey.arrowDown) {
      forward = true;
    } else if (data.vertical &&
        event.logicalKey == LogicalKeyboardKey.arrowUp) {
      forward = false;
    } else if ((!data.vertical && !data.reverse) &&
        event.logicalKey == LogicalKeyboardKey.arrowLeft) {
      forward = false;
    } else if (data.reverse &&
        event.logicalKey == LogicalKeyboardKey.arrowRight) {
      forward = false;
    }
    if (forward == true) {
      scrollController.animateTo(
        scrollController.offset + context.height * 0.25,
        duration: const Duration(milliseconds: 200),
        curve: Curves.ease,
      );
    } else if (forward == false) {
      scrollController.animateTo(
        scrollController.offset - context.height * 0.25,
        duration: const Duration(milliseconds: 200),
        curve: Curves.ease,
      );
    }
  }

  ReaderImageProvider? _imageAt(Offset offset) {
    if (_disposed || !mounted) return null;
    final viewport = context.findRenderObject();
    if (viewport is! RenderBox || !viewport.attached || !viewport.hasSize) {
      return null;
    }
    final point = viewport.globalToLocal(offset);
    final viewportBounds = Offset.zero & viewport.size;
    if (!viewportBounds.contains(point)) return null;
    // A direct hit uses the widget's own geometry; only the blank sides of a
    // narrowed flow fall back to the visible-bounds scan below.
    for (final imageState in imageStates) {
      if ((imageState as ComicImageState).containsPoint(offset)) {
        final image =
            (imageState.widget.image as ReaderDisplayImageProvider).image;
        if (image.cid == data.comicId && image.sourceKey == data.sourceKey) {
          return image;
        }
      }
    }

    ReaderImageProvider? marginImage;
    for (final candidate in _visibleImageBounds(viewport)) {
      final bounds = candidate.bounds.intersect(viewportBounds);
      if (!bounds.isFinite || bounds.isEmpty) continue;
      if (bounds.contains(point)) return candidate.image;
      // A narrowed flow still owns the blank sides of its visible image row.
      // Do not select across chapter dividers or outside the active viewport.
      final alongImage = data.vertical
          ? point.dy >= bounds.top && point.dy < bounds.bottom
          : point.dx >= bounds.left && point.dx < bounds.right;
      if (alongImage) {
        if (marginImage != null) return null;
        marginImage = candidate.image;
      }
    }
    return marginImage;
  }
}

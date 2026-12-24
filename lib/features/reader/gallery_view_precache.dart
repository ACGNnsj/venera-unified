part of 'gallery_view.dart';

extension _GalleryViewPrecache on GalleryModeState {
  void _bindPrecacheResume() {
    _removePrecacheResumeListener?.call();
    _removePrecacheResumeListener = widget.imageWork.addResumeListener(() {
      _lastPrecache = null;
      if (mounted && !_disposed) _schedulePrecache(page);
    });
  }

  PageController _createController(int initialPage) {
    final result = PageController(
      initialPage: initialPage,
      onAttach: (position) =>
          position.isScrollingNotifier.addListener(_onDiagnosticScrollState),
      onDetach: (position) =>
          position.isScrollingNotifier.removeListener(_onDiagnosticScrollState),
    );
    result.addListener(_onScroll);
    return result;
  }

  void _replaceController() {
    final oldController = controller;
    oldController.removeListener(_onScroll);
    controller = _createController(page);
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => oldController.dispose(),
    );
  }

  void _measureImages(int start, int end) {
    for (var i = start; i < end; i++) {
      _measureImage(i);
    }
  }

  /// Measures an image's orientation once, so a landscape image can be given a
  /// screen of its own. Images already cached resolve without another fetch.
  void _measureImage(int index) {
    final onWideImage = widget.onWideImage;
    if (onWideImage == null) return;
    if (data.layout.imagesPerPage <= 1) return;
    if (index < 0 || index >= data.images.length) return;
    if (!_measuredImages.add(index)) return;
    final image = _displayImage(data.images[index]);
    final stream = image.resolve(createLocalImageConfiguration(context));
    late final ImageStreamListener listener;
    listener = ImageStreamListener(
      (info, _) {
        stream.removeListener(listener);
        final landscape = info.image.width > info.image.height;
        info.dispose();
        if (!mounted || _disposed) return;
        if (landscape && onWideImage(index)) {
          _regroupPending = true;
          _scheduleRegroup();
        }
      },
      onError: (error, stackTrace) {
        stream.removeListener(listener);
        _measuredImages.remove(index);
      },
    );
    stream.addListener(listener);
  }

  void _scheduleRegroup({bool later = false}) {
    if (_regroupScheduled || _disposed) return;
    _regroupScheduled = true;
    void run() {
      _regroupScheduled = false;
      _regroup();
    }

    if (later) {
      Future<void>.delayed(const Duration(milliseconds: 100), () {
        if (!mounted || _disposed) return;
        run();
      });
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _disposed) return;
        run();
      });
    }
  }

  void _schedulePrecache(int target) {
    if (_disposed || !mounted) return;
    _scheduledPrecachePage = target;
    if (_precacheScheduled) return;
    _precacheScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _precacheScheduled = false;
      final requested = _scheduledPrecachePage;
      _scheduledPrecachePage = null;
      if (_disposed || !mounted || requested == null) return;
      // Intermediate viewport positions must not supersede an accepted command.
      cache(navigation.state.pendingPage ?? requested);
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _onScroll() {
    if (_disposed || !mounted || !controller.hasClients) return;
    if (!controller.position.hasContentDimensions) return;
    final value = controller.page;
    if (value == null) return;
    _recordDiagnosticViewport(value);
    final delta = value - (_lastScrollPage ?? page.toDouble());
    _lastScrollPage = value;
    if (delta.abs() < .0001) return;
    _notePageRequest(
      navigation.state.pendingPage ??
          (delta > 0 ? value.ceil() : value.floor()),
      delta.sign.toInt(),
    );
  }

  double? get _diagnosticViewportPage =>
      !_disposed &&
          controller.hasClients &&
          controller.position.hasContentDimensions
      ? controller.page
      : null;

  void _onDiagnosticScrollState() {
    if (widget.imageWork.diagnostics?.isRecording != true) return;
    final value = _diagnosticViewportPage;
    if (value != null) _recordDiagnosticViewport(value, force: true);
  }

  void _recordDiagnosticViewport(double value, {bool force = false}) {
    final diagnostics = widget.imageWork.diagnostics;
    final generation = diagnostics?.captureGeneration;
    if (generation == null) return;
    if (_diagnosticGeneration != generation) {
      _diagnosticGeneration = generation;
      _diagnosticPositionBucket = null;
    }
    // Record quarter-page crossings and scroll boundaries, not every tick.
    final bucket = (value * 4).round();
    if (!force && _diagnosticPositionBucket == bucket) return;
    _diagnosticPositionBucket = bucket;
    diagnostics!.recordNavigation(
      ReaderDiagnosticNavigation.viewport,
      page: page,
      chapter: navigation.state.chapter,
      viewportPage: value,
      scrolling: controller.position.isScrollingNotifier.value,
    );
  }

  void _notePageRequest(int target, int direction) {
    if (target < 1 || target > totalPages) return;
    if (target == _requestedPrecachePage && direction == _precacheDirection) {
      return;
    }
    _requestedPrecachePage = target;
    _precacheDirection = direction;
    _schedulePrecache(target);
  }

  void _downloadPage(int page) {
    if (page < 1 || page > totalPages || isChapterCommentsPage(page)) return;
    var (startIndex, endIndex) = getPageImagesRange(page);
    for (int i = startIndex; i < endIndex; i++) {
      _measureImage(i);
      final key = data.images[i];
      if (!key.startsWith('file://')) {
        _imageDownloads.preload(
          key,
          data.sourceKey,
          data.comicId,
          data.chapterId,
        );
      }
    }
  }
}

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:photo_view/photo_view.dart';
import 'package:scrollable_positioned_list/scrollable_positioned_list.dart';
import 'package:venera_unified/components/gesture.dart';
import 'package:venera_unified/features/reader/image_downloads.dart';
import 'package:venera_unified/features/reader/image_precache.dart';
import 'package:venera_unified/foundation/missing_download_page.dart';
import 'package:venera_unified/foundation/image_work.dart';
import 'package:venera_unified/features/reader/image_position.dart';
import 'package:venera_unified/features/reader/comic_image.dart';
import 'package:venera_unified/features/reader/auto_reading.dart';
import 'package:venera_unified/features/reader/waterfall_flow.dart';
import 'package:venera_unified/foundation/animation_policy.dart';
import 'package:venera_unified/foundation/context.dart';
import 'package:venera_unified/foundation/appdata.dart';
import 'package:venera_unified/foundation/image_provider/reader_image.dart';
import 'package:venera_unified/foundation/image_translation/translation_models.dart';
import 'package:venera_unified/foundation/image_translation/translation_service.dart';
import 'package:venera_unified/foundation/translations.dart';
import 'package:venera_unified/foundation/widget_utils.dart';
import 'package:venera_unified/features/reader/waterfall_controller.dart';

import 'continuous_data.dart';
import 'continuous_scroll.dart';
import 'current_image.dart';
import 'page_margin.dart';
import 'image_read.dart';
import 'display_image_provider.dart';
import 'white_border_crop.dart';
import 'reader_controller.dart';
import 'reader_viewport.dart';

import 'package:venera_unified/network/request_scope.dart';

import 'chapter_swipe_indicator.dart';
part 'continuous_view_waterfall.dart';
part 'continuous_view_scroll.dart';
part 'continuous_view_build.dart';

const Set<PointerDeviceKind> _kTouchLikeDeviceTypes = <PointerDeviceKind>{
  PointerDeviceKind.touch,
  PointerDeviceKind.mouse,
  PointerDeviceKind.stylus,
  PointerDeviceKind.invertedStylus,
  PointerDeviceKind.unknown,
};

class ReaderContinuousView extends StatefulWidget {
  const ReaderContinuousView({
    super.key,
    required this.data,
    required this.imageWork,
    required this.navigation,
    required this.loadChapter,
    required this.chapterId,
    required this.chapterTitle,
    required this.onViewportChanged,
    required this.onUpdate,
    required this.onFloatingButton,
    required this.onCollectImage,
    required this.onActiveChapterChanged,
    required this.onContentLoading,
    required this.onPreviousError,
    required this.onNavigationError,
    required this.readerSize,
    required this.readImage,
  });

  final ReaderContinuousData data;
  final ImageWork imageWork;
  final ReaderController navigation;
  final Future<List<String>> Function(int, RequestScope) loadChapter;
  final String Function(int) chapterId;
  final String Function(int) chapterTitle;
  final void Function(ReaderImageViewController, bool) onViewportChanged;
  final VoidCallback onUpdate;
  final void Function(int) onFloatingButton;
  final VoidCallback onCollectImage;
  final VoidCallback onActiveChapterChanged;
  final void Function(bool) onContentLoading;
  final void Function(Object, StackTrace) onPreviousError;
  final void Function(int, Object, StackTrace) onNavigationError;
  final Size Function() readerSize;
  final Future<Uint8List?> Function(ReaderImageAddress) readImage;

  @override
  State<ReaderContinuousView> createState() => ContinuousModeState();
}

class ContinuousModeState extends State<ReaderContinuousView>
    implements
        ReaderImageViewController,
        ReaderCenteredViewport,
        ReaderScrollNavigationViewport,
        AutoReadingViewport,
        AutoReadingImageViewport {
  void _setState(VoidCallback fn) => setState(fn);

  late var _imageDownloads = ReaderImageDownloads(work: widget.imageWork);

  late var _borderCrop = data.borderCrop;

  late var _whiteBorderCrop = ReaderWhiteBorderCrop(
    widget.imageWork,
    crop: _borderCrop,
  );

  late var _imagePrecache = ReaderImagePrecache(work: widget.imageWork);

  ReaderActionImage? _center;
  ReaderContentState? _centerContent;

  @override
  ReaderActionImage? get centeredImage =>
      !_disposed &&
          data.vertical &&
          identical(navigation.content, _centerContent)
      ? _center
      : null;

  @override
  (int, int) get currentImageRange => (currentPage - 1, currentPage);

  ReaderContinuousData get data => widget.data;

  ReaderController get navigation => widget.navigation;

  int get currentPage => navigation.state.page;

  int get currentChapter => navigation.state.chapter;

  List<String> get images => navigation.content.images ?? const [];

  int get maxPage => images.length;

  var itemScrollController = ItemScrollController();

  var itemPositionsListener = ItemPositionsListener.create();

  var photoViewController = PhotoViewController();

  double get _maxScale => data.vertical ? 5.0 : 2.5;

  StreamSubscription<PhotoViewControllerValue>? _photoPositionSubscription;

  bool _positionUpdateScheduled = false;

  ContinuousScrollController? _scrollController;

  late bool _reserveResumeSpace;

  bool _disposed = false;

  Timer? _initialCacheTimer;

  VoidCallback? _removeCacheResumeListener;

  Timer? _scrollActivityTimer;

  ScrollPosition? _smoothPosition;

  int _smoothGeneration = 0;

  ScrollController get scrollController => _scrollController!;

  var isCTRLPressed = false;

  static var _isMouseScrolling = false;

  var fingers = 0;

  bool disableScroll = false;

  Object? _lastPreload;

  late var _waterfall = _createWaterfall();

  bool _isRestoringPrependedSegmentPosition = false;

  bool _isNavigatingWaterfallLocation = false;

  void Function({bool notify})? _releaseWaterfallLoading;

  int get preCacheCount => data.preloadCount;

  /// Whether the user was scrolling the page.
  /// The gesture detector has a delay to detect tap event.
  /// To handle the tap event, we need to know if the user was scrolling before the delay.
  bool delayedIsScrolling = false;

  var imageStates = <State<ComicImage>>{};

  void delayedSetIsScrolling(bool value) {
    _scrollActivityTimer?.cancel();
    if (value) {
      delayedIsScrolling = true;
      return;
    }
    _scrollActivityTimer = Timer(const Duration(milliseconds: 300), () {
      if (mounted && !_disposed) delayedIsScrolling = false;
    });
  }

  bool prepareToPrevChapter = false;

  bool prepareToNextChapter = false;

  bool jumpToNextChapter = false;

  bool jumpToPrevChapter = false;

  bool isZoomedIn = false;

  bool isLongPressing = false;

  bool get crossChapter => data.crossChapter;

  bool get _splitWideImages => data.vertical && data.splitWideImages;

  bool get _splitWideImagesInvert => data.invertSplit;

  @override
  void initState() {
    _reserveResumeSpace = currentPage > 1;
    _scrollController = ContinuousScrollController(
      itemPositionsListener.itemPositions,
      canAnchor: _canAnchorFlowImage,
      onPositionChanged: () {
        _smoothPosition = null;
        _smoothGeneration++;
        _futurePosition = null;
      },
    )..addListener(onScroll);
    widget.onViewportChanged(this, true);
    _initSegments();
    itemPositionsListener.itemPositions.addListener(onPositionChanged);
    _photoPositionSubscription = photoViewController.outputStateStream.listen(
      (_) => _schedulePositionUpdate(),
    );
    _initialCacheTimer = Timer(
      const Duration(milliseconds: 100),
      () => cacheImages(currentPage, currentPage),
    );
    _bindCacheResume();
    ImageTranslationService.instance.addListener(_onTranslationChanged);
    TranslationModelStore.instance.addListener(_onTranslationChanged);
    _upscaleEnabled = ReaderImageProvider.currentUpscaleEnabled;
    appdata.settings.addListener(_onSettingsChanged);
    super.initState();
  }

  late bool _upscaleEnabled;

  void _onSettingsChanged() {
    final enabled = ReaderImageProvider.currentUpscaleEnabled;
    if (enabled == _upscaleEnabled) return;
    _upscaleEnabled = enabled;
    _onTranslationChanged();
  }

  void _onTranslationChanged() {
    if (!mounted) return;
    _lastPreload = null;
    setState(() {});
  }

  @override
  void didUpdateWidget(covariant ReaderContinuousView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.imageWork, widget.imageWork) ||
        !identical(oldWidget.navigation, widget.navigation) ||
        continuousDataChanged(oldWidget.data, widget.data)) {
      unawaited(_imageDownloads.dispose());
      unawaited(_imagePrecache.dispose());
      _imageDownloads = ReaderImageDownloads(work: widget.imageWork);
      _lastPreload = null;
      _center = null;
      _imagePrecache = ReaderImagePrecache(work: widget.imageWork);
      _bindCacheResume();
      _borderCrop = data.borderCrop;
      _whiteBorderCrop.dispose();
      _whiteBorderCrop = ReaderWhiteBorderCrop(
        widget.imageWork,
        crop: _borderCrop,
      );
      unawaited(_waterfall.dispose());
      _waterfall = _createWaterfall();
      _scrollController?.resetLayoutAnchor();
      _reserveResumeSpace = currentPage > 1;
      _isRestoringPrependedSegmentPosition = false;
      _isNavigatingWaterfallLocation = false;
      _releaseWaterfallLoading?.call();
      _initSegments();
    }
    if (_borderCrop != data.borderCrop) {
      _borderCrop = data.borderCrop;
      _whiteBorderCrop.setCrop(_borderCrop);
    }
    if (oldWidget.onViewportChanged != widget.onViewportChanged) {
      oldWidget.onViewportChanged(this, false);
      widget.onViewportChanged(this, true);
    }
    if (oldWidget.data.preloadCount != preCacheCount) _schedulePositionUpdate();
  }

  @override
  void dispose() {
    _disposed = true;
    ImageTranslationService.instance.removeListener(_onTranslationChanged);
    TranslationModelStore.instance.removeListener(_onTranslationChanged);
    appdata.settings.removeListener(_onSettingsChanged);
    _whiteBorderCrop.dispose();
    _smoothGeneration++;
    _smoothPosition = null;
    _initialCacheTimer?.cancel();
    _removeCacheResumeListener?.call();
    _removeCacheResumeListener = null;
    _scrollActivityTimer?.cancel();
    _scrollController?.removeListener(onScroll);
    _scrollController?.dispose();
    _scrollController = null;
    widget.onViewportChanged(this, false);
    // A parent content reload may already have marked its replacement loading.
    // Retire this view's notification without publishing readiness on disposal.
    _releaseWaterfallLoading?.call(notify: false);
    unawaited(_waterfall.dispose());
    unawaited(_imageDownloads.dispose());
    unawaited(_imagePrecache.dispose());
    itemPositionsListener.itemPositions.removeListener(onPositionChanged);
    unawaited(_photoPositionSubscription?.cancel());
    photoViewController.dispose();
    super.dispose();
  }

  void onPositionChanged() => _onPositionChanged();

  @visibleForTesting
  bool isPreloadStarted(int page) {
    final ref = _imageRefAt(page);
    return ref != null && _imageDownloads.isDownloadStarted(ref.imageKey);
  }

  void _bindCacheResume() {
    _removeCacheResumeListener?.call();
    _removeCacheResumeListener = widget.imageWork.addResumeListener(() {
      if (mounted && !_disposed) {
        _lastPreload = null;
        cacheImages(currentPage, currentPage);
      }
    });
  }

  @override
  bool get autoReadingReady =>
      autoReadingImages.state == AutoReadingImageState.ready;

  @override
  AutoReadingImageReadiness get autoReadingImages => _autoReadingImages;

  @override
  AutoReadingStep autoScroll(
    double distance, {
    required bool acrossChapters,
    bool skipUnavailableImages = false,
  }) => _autoScroll(
    distance,
    acrossChapters: acrossChapters,
    skipUnavailableImages: skipUnavailableImages,
  );

  double? _futurePosition;

  void smoothTo(double offset) => _smoothTo(offset);

  void cacheImages(int firstVisible, int lastVisible) =>
      _cacheImages(firstVisible, lastVisible);

  bool onScaleUpdate([double? scale]) => _onScaleUpdate(scale);

  @override
  Widget build(BuildContext context) => _build(context);

  @override
  Future<void> animateToPage(int page) async {
    if (_disposed || !mounted) return;
    _scrollController?.resetLayoutAnchor();
    final controller = navigation;
    var index = _waterfallIndexOfChapterPage(currentChapter, page) ?? page;
    await itemScrollController.scrollTo(
      index: index,
      duration: const Duration(milliseconds: 200),
      curve: Curves.ease,
    );
    if (_disposed || !mounted || !identical(navigation, controller)) return;
    // Keep the requested page pending until the final geometry is reported.
    await SchedulerBinding.instance.endOfFrame;
    if (_disposed || !mounted || !identical(navigation, controller)) return;
    // Flutter 3.50 scroll animation can finish slightly short of the exact
    // leading edge; snap sub-pixel drift so equal-area page selection agrees.
    final position = _scrollController?.hasClients == true
        ? _scrollController!.position
        : null;
    if (itemScrollController.isAttached &&
        position != null &&
        position.pixels < position.maxScrollExtent - 0.001) {
      final target = itemPositionsListener.itemPositions.value
          .where((item) => item.index == index)
          .firstOrNull;
      if (target != null && target.itemLeadingEdge.abs() < 0.01) {
        itemScrollController.jumpTo(index: index);
        await SchedulerBinding.instance.endOfFrame;
        if (_disposed || !mounted || !identical(navigation, controller)) return;
      }
    }
    if (identical(navigation, controller)) onPositionChanged();
  }

  @override
  void handleDoubleTap(Offset location) {
    if (_disposed || !mounted) return;
    if (data.doubleTapCollect) {
      widget.onCollectImage();
      return;
    }
    final initial = photoViewController.getInitialScale?.call();
    if (initial == null) return;
    double target;
    if (photoViewController.scale != initial) {
      target = initial;
    } else {
      target = initial * 1.75;
    }
    var size = MediaQuery.of(context).size;
    photoViewController.animateScale?.call(
      target,
      Offset(size.width / 2 - location.dx, size.height / 2 - location.dy),
    );
    onScaleUpdate(target);
  }

  @override
  void handleLongPressDown(Offset location) {
    if (_disposed || !mounted) return;
    if (delayedIsScrolling) {
      return;
    }
    final initial = photoViewController.getInitialScale?.call();
    if (initial == null) return;
    final target = initial * 1.75;
    var size = widget.readerSize();
    Offset zoomPosition;
    if (!data.centerLongPressZoom) {
      zoomPosition = Offset(
        size.width / 2 - location.dx,
        size.height / 2 - location.dy,
      );
    } else {
      zoomPosition = Offset(0, 0);
    }
    photoViewController.animateScale?.call(target, zoomPosition);
    onScaleUpdate(target);
    isLongPressing = true;
  }

  @override
  void handleLongPressUp(Offset location) {
    if (_disposed || !mounted) return;
    if (!isLongPressing) {
      return;
    }
    final target = photoViewController.getInitialScale?.call();
    isLongPressing = false;
    if (target == null) return;
    photoViewController.animateScale?.call(target);
    onScaleUpdate(target);
  }

  @override
  void toPage(int page) {
    if (_disposed || !mounted) return;
    _scrollController?.resetLayoutAnchor();
    var index = _waterfallIndexOfChapterPage(currentChapter, page) ?? page;
    itemScrollController.jumpTo(index: index);
    _futurePosition = null;
  }

  @override
  bool get scrollsByPage => data.vertical;

  @override
  bool scrollPage(bool forward, {required bool animated}) =>
      _scrollPage(forward, animated: animated);

  @override
  bool toChapter(int chapter, {bool toLastPage = false}) {
    if (_disposed || !mounted) return false;
    if (!crossChapter) return false;
    _navigateToWaterfallChapter(chapter, toLastPage: toLastPage);
    return true;
  }

  @override
  void cancelKeyboardInput() {
    if (!_disposed && mounted && isCTRLPressed) {
      setState(() => isCTRLPressed = false);
    }
  }

  @override
  void handleKeyEvent(KeyEvent event) => _handleKeyEvent(event);

  @override
  bool handleOnTap(Offset location) {
    if (delayedIsScrolling) {
      return true;
    }
    return false;
  }

  @override
  Future<Uint8List?> getImageByOffset(Offset offset) async {
    return getImageReadByOffset(offset)?.read();
  }

  @override
  ReaderImageRead? getImageReadByOffset(Offset offset) {
    final image = _imageAt(offset);
    if (image == null) return null;
    return ReaderImageRead(
      address: ReaderImageAddress(
        imageKey: image.imageKey,
        sourceKey: image.sourceKey,
        comicId: image.cid,
        chapterId: image.eid,
      ),
      imageNumber: image.page,
      readBytes: widget.readImage,
    );
  }

  @override
  int? getImageIndexByOffset(Offset offset) {
    final image = _imageAt(offset);
    if (image == null || image.eid != widget.chapterId(currentChapter)) {
      return null;
    }
    final index = image.page - 1;
    return index >= 0 &&
            index < images.length &&
            images[index] == image.imageKey
        ? index
        : null;
  }
}

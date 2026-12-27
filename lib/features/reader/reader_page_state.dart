// ignore_for_file: deprecated_member_use
import 'package:venera_unified/features/history/history_scope.dart';

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_memory_info/flutter_memory_info.dart';
import 'package:venera_unified/components/window_frame.dart';
import 'package:venera_unified/features/history/history.dart';
import 'package:venera_unified/features/local_comics/local_comics.dart';
import 'package:venera_unified/features/reader/auto_reading.dart';
import 'package:venera_unified/features/reader/image_cache_policy.dart';
import 'package:venera_unified/features/reader/reader_session.dart';
import 'package:venera_unified/foundation/appdata.dart';
import 'package:venera_unified/foundation/image_work.dart';
import 'package:venera_unified/foundation/reader_diagnostics.dart';

import 'package:venera_unified/foundation/selection_operation.dart';
import 'package:venera_unified/features/reader/exit_guard.dart';
import 'package:venera_unified/features/reader/reader_controller.dart';
import 'package:venera_unified/features/reader/reader_viewport.dart';
import 'package:venera_unified/features/reader/page_order_migration.dart';

import 'package:venera_unified/features/reader/chapter_navigation.dart';

import 'package:venera_unified/features/reader/scaffold.dart';

import 'package:venera_unified/features/reader/volume_controller.dart';
import 'package:venera_unified/features/reader/window_controller.dart';
import 'package:venera_unified/features/reader/platform_effects.dart';
import 'package:venera_unified/foundation/tv_reader_policy.dart';
import 'package:venera_unified/foundation/appdata.dart';
import 'package:venera_unified/foundation/reader_preferences.dart';
import 'package:venera_unified/foundation/log.dart';
import 'reader_page_types.dart';
import 'reader_page_contract.dart';

mixin ReaderStateFields<S extends ReaderStateHost>
    on State<S>, WidgetsBindingObserver, ReaderStateContract<S> {
  final readerDiagnostics = ReaderDiagnostics();

  @protected
  late String readerImageRetrySource;

  @protected
  final readerAutomaticImageRetry = ValueNotifier(true);

  late final imageWork = ImageWork(
    diagnostics: readerDiagnostics,
    automaticImageRetry: readerAutomaticImageRetry,
  );

  @protected
  void syncImageRetry() {
    readerAutomaticImageRetry.value = appdata.settings.sourceImageAutoRetry(
      readerImageRetrySource,
    );
  }

  late final imageFavorites = HistoryScope.readImages(context);

  @protected
  final readerTargetValidity = ValueNotifier(0);

  @protected
  final readerShellChanges = ValueNotifier(0);

  @protected
  ReaderImageViewController? readerPublishedViewport;

  @protected
  bool readerViewportPublicationPending = false;

  @protected
  int readerDiagnosticsRequest = 0;

  @protected
  bool readerTranslatingPage = false;

  late final chapterNavigation = ReaderChapterNavigationController(
    onChanged: update,
  );

  late final controller = ReaderController(
    pageCount: () => totalPages,
    chapterCount: () => maxChapter,
    animationEnabled: () =>
        readerActivePreferences.read(ReaderPreferences.enablePageAnimation),
    viewport: () => imageViewController,
    onChanged: update,
    onPageNavigationChanged: readerOnPageNavigationChanged,
    onPageChanged: onPageChanged,
    onError: (error, stack) =>
        Log.error('Reader', 'Page navigation failed: $error', stack),
  );

  final viewportBinding = ReaderViewportBinding();

  @override
  late ReaderMode mode;

  History? history;

  @protected
  late final readerPageOrderMigration = ReaderPageOrderMigration(
    migrate: () async {
      final saved = history;
      if (saved == null) return null;
      final previousPage = saved.page;
      final savedChapter = saved.ep;
      await LocalManager().migrateLegacyPageOrder(saved);
      return MigratedReaderPosition(
        chapter: savedChapter,
        previousPage: previousPage,
        imagePage: saved.page,
      );
    },
    initialChapter: widget.initialChapter ?? 1,
    initialPage: widget.initialPage,
    currentChapter: () => chapter,
    displayPage: (imagePage) => pageLayout.pageForImage(imagePage),
    restorePage: controller.restorePage,
  );

  @protected
  bool readerReportedMissingLocalFiles = false;

  @override
  @protected
  late final ReaderSession readerSession;

  @protected
  SelectionTaskRegistry? readerSessionRegistry;

  @protected
  void Function()? readerReleaseSessionHost;

  @protected
  Future<void>? readerSessionClosing;

  @protected
  bool readerSessionFrozen = false;

  @protected
  bool readerStateDisposed = false;

  @protected
  bool readerHasPresentedImages = false;

  @protected
  ReaderLayoutAttempt? readerLayoutAttempt;

  @protected
  final readerSampledChapters = <String>{};

  @protected
  int readerLayoutSaveRevision = 0;

  @protected
  int readerSuccessfulLayoutSaveRevision = 0;

  @protected
  int readerFailedLayoutSaveRevision = 0;

  @protected
  bool readerAutomaticReadingRefreshQueued = false;

  @protected
  bool readerScreenAwakePaused = false;

  late final autoReading = AutoReadingController(
    settings: () {
      final current = preferences;
      return AutoReadingSettings(
        gallery: mode.isGallery,
        pageInterval: current.autoPageTurningInterval,
        pixelsPerSecond: current.autoScrollSpeedPersist
            ? current.autoScrollSpeed
            : (AutoScrollSession.speedPx ?? current.autoScrollSpeed),
        stepped: current.autoScrollStyle == 'stepped',
        stepsPerSecond: current.autoScrollFrequency,
        pixelsPerStep: current.autoScrollDistance,
        skipUnavailableImages: current.autoReadingSkipUnavailableImages,
        imageWaitSeconds: current.autoReadingImageWaitSeconds,
      );
    },
    canAdvance: () {
      final viewport = imageViewController;
      return mounted &&
          readerSession.contentReady &&
          !isLoading &&
          !isPageAnimating &&
          (ModalRoute.of(context)?.isCurrent ?? true) &&
          viewport is AutoReadingViewport &&
          (viewport is AutoReadingImageViewport
              ? (viewport as AutoReadingImageViewport)
                        .autoReadingImages
                        .state !=
                    AutoReadingImageState.blocked
              : (viewport as AutoReadingViewport).autoReadingReady);
    },
    imageReadiness: () {
      final viewport = imageViewController;
      return viewport is AutoReadingImageViewport
          ? (viewport as AutoReadingImageViewport).autoReadingImages
          : const AutoReadingImageReadiness(AutoReadingImageState.ready, 0);
    },
    advance: (distance) {
      final across = preferences.autoReadingAcrossChapters;
      if (!mode.isGallery) {
        return (imageViewController as AutoReadingViewport).autoScroll(
          distance,
          acrossChapters: across,
          skipUnavailableImages: preferences.autoReadingSkipUnavailableImages,
        );
      }
      if (page < maxPage) {
        return toNextPage()
            ? AutoReadingStep.advanced
            : AutoReadingStep.waiting;
      }
      if (across && chapter < maxChapter) {
        return toNextChapter()
            ? AutoReadingStep.advanced
            : AutoReadingStep.waiting;
      }
      return AutoReadingStep.finished;
    },
  )..addListener(readerAutomaticReadingChanged);

  late final focusNode = FocusNode()..addListener(readerKeyboardFocusChanged);

  final scaffoldKey = GlobalKey<ReaderScaffoldState>();

  @protected
  bool readerIsInitialized = false;

  @protected
  late final readerImageCachePolicy = ReaderImageCachePolicy(
    maximumBytes: () =>
        appdata.settings.tvLowMemoryEnabled ? TvReaderPolicy.cacheBytes : null,
    readAvailableMemory: MemoryInfo.getFreePhysicalMemorySize,
    setLimit: (bytes) =>
        PaintingBinding.instance.imageCache.maximumSizeBytes = bytes,
    onConfigured: (memory, limit) => Log.info(
      'Reader',
      'Detect available RAM: $memory, set image cache size to $limit',
    ),
    onError: (error, stack) =>
        Log.error('Reader', 'Failed to size image cache: $error', stack),
  );

  @protected
  late final readerVolumeController = ReaderVolumeController(
    connect: createVolumeConnection,
    onInput: (forward) {
      if (!readerDiagnostics.isRecording || !readerCanReceiveVolume) return;
      readerDiagnostics.recordNavigation(
        forward
            ? ReaderDiagnosticNavigation.volumeNext
            : ReaderDiagnosticNavigation.volumePrevious,
        page: page,
        targetPage: readerTargetPage + (forward ? 1 : -1),
        chapter: chapter,
      );
    },
    nextPage: () {
      return readerCanReceiveVolume && toNextPage();
    },
    previousPage: () {
      return readerCanReceiveVolume && toPrevPage();
    },
    nextChapter: () {
      if (readerCanReceiveVolume) toNextChapter();
    },
    previousChapter: () {
      if (readerCanReceiveVolume) toPrevChapter(toLastPage: true);
    },
    onError: (error, stack) =>
        Log.error('Reader', 'Volume navigation failed: $error', stack),
  );

  @protected
  bool readerVolumeRequested = false;

  @protected
  bool readerVolumeForeground = true;

  @protected
  bool readerVolumeCurrent = false;

  @protected
  ModalRoute<dynamic>? readerVolumeRoute;

  @protected
  bool readerVolumeWindowHeld = false;

  @protected
  bool readerVolumeClosed = false;

  @protected
  Future<void>? readerVolumeClosing;

  @protected
  void Function()? readerReleaseVolumeHost;

  @protected
  ReaderPlatformEffectsBinding? readerPlatformEffects;

  @protected
  ReaderWindowController? readerWindowController;

  @protected
  Future<void>? readerWindowClosing;

  @protected
  // Fullscreen state from before the reader attached. The coordinator only
  // tracks what it set itself, so entering from a root-toggle fullscreen
  // needs this snapshot to leave (and restore) the outside state alone.
  bool? readerFullscreenBeforeReading;

  @protected
  void Function()? readerReleaseWindowHost;

  @protected
  WindowFrameController? readerExitFrame;

  @protected
  final readerExitGuardKey = GlobalKey<ReaderExitGuardState>();

  @protected
  void Function()? readerWindowSessionHold;

  @protected
  final Set<void Function()> readerPreparedSessionReleases = {};

  @protected
  ReaderScaffoldState? readerScaffoldState;

  @protected
  DateTime readerLastShortcutTurn = DateTime.fromMillisecondsSinceEpoch(0);
}

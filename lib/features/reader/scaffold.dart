import 'dart:async';
import 'package:venera_unified/components/settings_save_state.dart';
import 'package:venera_unified/components/tv_navigation.dart';
import 'tv_input.dart';

import 'package:venera_unified/features/reader/status_info.dart';
import 'package:venera_unified/foundation/image_translation/translation_config.dart';
import 'package:venera_unified/foundation/image_translation/translation_service.dart';
import 'package:flutter/material.dart';
import 'package:venera_unified/features/reader/progress_bar.dart';
import 'package:venera_unified/features/reader/bottom_actions.dart';
import 'package:venera_unified/features/reader/top_bar.dart';
import 'package:venera_unified/components/message.dart';
import 'package:venera_unified/features/reader/sidebar_binding.dart';
import 'package:venera_unified/features/history/history_api.dart'
    show ImageFavoriteResult;
import 'package:venera_unified/features/reader/image_favorite_controller.dart';
import 'package:venera_unified/features/reader/brightness.dart';
import 'package:venera_unified/features/reader/auto_reading.dart';
import 'package:venera_unified/features/reader/chapter_comments.dart';
import 'package:venera_unified/features/reader/comments_controller.dart';
import 'package:venera_unified/features/reader/chapter_navigation.dart';
import 'package:venera_unified/features/reader/chapter_navigation_button.dart';
import 'package:venera_unified/features/reader/chapters.dart';
import 'package:venera_unified/features/reader/chapter_menu.dart';
import 'package:venera_unified/features/reader/eink_refresh.dart';
import 'package:venera_unified/features/reader/eink_refresh_controller.dart';
import 'package:venera_unified/features/reader/eink_ripple.dart';
import 'page_margin.dart';
import 'package:venera_unified/features/reader/gesture_port.dart';
import 'package:venera_unified/features/reader/image_favorite_swipe.dart';
import 'package:venera_unified/features/reader/platform_effects_controller.dart';
import 'shell_data.dart';
import 'progress_navigation.dart';
import 'package:venera_unified/foundation/context.dart';
import 'package:venera_unified/features/reader/image_export.dart';
import 'package:venera_unified/features/reader/image_export_binding.dart';
import 'package:venera_unified/foundation/image_work.dart';
import 'package:venera_unified/foundation/reader_diagnostics.dart';
import 'package:venera_unified/features/reader/settings_effects.dart';
import 'package:venera_unified/features/reader/settings_panel.dart';
import 'package:venera_unified/features/reader/menu_lock_control.dart';
import 'package:venera_unified/foundation/reader_menu_lock.dart';
import 'package:venera_unified/features/reader/image_selection.dart';
import 'package:venera_unified/features/reader/image_picker.dart';
import 'package:venera_unified/foundation/log.dart';
import 'package:venera_unified/foundation/reader_settings.dart' as preferences;
import 'package:venera_unified/foundation/translations.dart';
import 'package:venera_unified/foundation/app_locale.dart';
import 'package:venera_unified/routing/settings.dart';

class ReaderScaffold extends StatefulWidget {
  const ReaderScaffold({
    super.key,
    required this.data,
    required this.progress,
    required this.onExit,
    required this.onFullscreen,
    required this.onToggleAutomaticReading,
    required this.acquireSidebarPause,
    required this.readImagePickContext,
    required this.imageWork,
    required this.orientation,
    required this.onRotate,
    required this.onSystemUiChanged,
    required this.createChapterMenu,
    required this.favoriteChanges,
    required this.createFavoriteQuery,
    required this.createImageFavorite,
    required this.createImageExport,
    required this.createSettings,
    required this.createChapterComments,
    required this.chapterNavigation,
    required this.child,
    this.readBrightnessSettings,
    this.brightnessChanges,
    this.onDiagnostics,
    this.onScaffoldChanged,
    this.onTranslatePage,
    this.onRemoteKey,
    this.onCancelRemoteKeys,
    this.readMenuLockPreferences,
    this.saveMenuLockPosition,
    this.markMenuLockHintShown,
  });

  final ReaderShellData data;
  final ReaderProgressRequest progress;
  final Future<void> Function() onExit;
  final VoidCallback? onFullscreen;
  final bool Function() onToggleAutomaticReading;
  final VoidCallback Function() acquireSidebarPause;
  final ReaderImagePickContext? Function() readImagePickContext;
  final ImageWork imageWork;
  final ReaderOrientation orientation;
  final VoidCallback? onRotate;
  final void Function(bool menuOpen) onSystemUiChanged;
  final ReaderChapterMenuRequest? Function() createChapterMenu;
  final Listenable favoriteChanges;
  final ReaderImageFavoriteQuery? Function() createFavoriteQuery;
  final ReaderImageFavoriteRequest? Function() createImageFavorite;
  final ReaderImageExportRequest? Function() createImageExport;
  final ReaderSettingsRequest? Function() createSettings;
  final ReaderChapterCommentsRequest? Function() createChapterComments;
  final ReaderChapterNavigationAction? chapterNavigation;
  final Widget child;
  final preferences.ReaderSettings Function()? readBrightnessSettings;
  final Listenable? brightnessChanges;
  final VoidCallback? onDiagnostics;
  final ValueChanged<KeyEvent>? onRemoteKey;
  final VoidCallback? onCancelRemoteKeys;
  final ReaderMenuLockPreferences Function()? readMenuLockPreferences;
  final ReaderMenuLockPositionWriter? saveMenuLockPosition;
  final Future<void> Function()? markMenuLockHintShown;

  /// Reports this state for keyboard-shortcut dispatch (menu/collect).
  /// Wired by composition only; the scaffold never imports the reader.
  final void Function(ReaderScaffoldState?)? onScaffoldChanged;

  /// Translates the current page. Null when the reader cannot resolve one.
  final Future<void> Function(BuildContext context)? onTranslatePage;

  @override
  State<ReaderScaffold> createState() => ReaderScaffoldState();
}

class ReaderScaffoldState extends State<ReaderScaffold> {
  var _brightnessPreview = ReaderBrightnessPreview();
  Listenable? _brightnessSignals;
  Object? _topBarInputs, _bottomActionInputs, _brightnessOverlayInputs;
  Widget? _topBar, _brightnessPanel, _brightnessOverlay;
  List<Widget>? _bottomActions;

  Listenable get _brightnessChanges => _brightnessSignals ??= Listenable.merge([
    _brightnessPreview,
    widget.brightnessChanges,
  ]);

  preferences.ReaderSettings get _brightnessSettings =>
      widget.readBrightnessSettings?.call() ?? widget.data.preferences;

  bool _isOpen = false;

  bool _isMenuLocked = false;

  final _menuLockKey = GlobalKey<ReaderMenuLockControlState>();

  bool _brightnessPanelOpen = false;

  final EInkRefreshController _eInkRefreshController = EInkRefreshController();

  /// Dedicated flash controller so the every-turn white flash never disturbs
  /// the E-Ink interval cadence.
  final EInkRefreshController _pageTurnFlashController =
      EInkRefreshController();

  static const kTopBarHeight = 56.0;

  /// Compact landscape chrome keeps more of the page visible on short
  /// landscape windows.
  static const kCompactTopBarHeight = 48.0;

  /// Whether the reader chrome should collapse into compact mode.
  ///
  /// Thresholds mirror upstream Venera Prime: wide enough, landscape and
  /// short enough that the bars would eat the page.
  static bool useCompactLayout(Size size) =>
      size.width >= 520 && size.width > size.height && size.height <= 600;

  bool get isOpen => _isOpen;

  bool get isMenuLocked => _isMenuLocked;

  ReaderGesturePort? _gesturePort;
  ReaderGesturePort? get gestureDetectorState => _gesturePort;
  void onGesturePortChanged(ReaderGesturePort port, bool attached) {
    if (!attached && !identical(_gesturePort, port)) return;
    _gesturePort = attached ? port : null;
    _imageFavoriteSwipe.attach(_gesturePort);
    if (attached && mounted) addDragListener();
  }

  late final _imageFavoriteSwipe = ImageFavoriteSwipeBinding(
    isVertical: () => widget.data.vertical,
    collect: addImageFavorite,
  );

  void addDragListener() {
    if (!mounted) return;
    _imageFavoriteSwipe.setEnabled(widget.data.swipeToCollect);
  }

  @override
  void initState() {
    super.initState();
    widget.favoriteChanges.addListener(_imageFavoritesChanged);
    widget.onScaffoldChanged?.call(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Text scale, theme and platform accessibility can change while closed.
    _topBarInputs = _bottomActionInputs = null;
  }

  @override
  void dispose() {
    widget.onScaffoldChanged?.call(null);
    _brightnessPreview.dispose();
    widget.favoriteChanges.removeListener(_imageFavoritesChanged);
    unawaited(_favorites.dispose());
    _sidebarBinding.dispose();
    _imageFavoriteSwipe.dispose();
    _gesturePort = null;
    unawaited(_exporter?.dispose());
    _imagePicker.dispose();
    _selectionOverlay.dispose();
    _eInkRefreshController.dispose();
    _pageTurnFlashController.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(ReaderScaffold oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.brightnessChanges, widget.brightnessChanges)) {
      _brightnessSignals = null;
      _brightnessOverlayInputs = null;
    }
    if (!identical(oldWidget.favoriteChanges, widget.favoriteChanges)) {
      oldWidget.favoriteChanges.removeListener(_imageFavoritesChanged);
      widget.favoriteChanges.addListener(_imageFavoritesChanged);
      _favorites.invalidate();
    }
    if (oldWidget.data.comicId != widget.data.comicId ||
        oldWidget.data.sourceKey != widget.data.sourceKey ||
        !identical(oldWidget.imageWork, widget.imageWork)) {
      _replaceBrightnessPreview();
      _isMenuLocked = false;
      _gesturePort?.cancelMenuRequests();
    }
    if (oldWidget.data.swipeToCollect != widget.data.swipeToCollect) {
      addDragListener();
    }
    if (!identical(oldWidget.imageWork, widget.imageWork)) {
      unawaited(_favorites.dispose());
      _favorites = _createFavorites();
      unawaited(_exporter?.dispose());
      _exporter = null;
    }
  }

  void _replaceBrightnessPreview() {
    _sidebarBinding.close();
    _brightnessPreview.dispose();
    _brightnessPreview = ReaderBrightnessPreview();
    _brightnessSignals = null;
    _brightnessPanel = _brightnessOverlay = null;
    _topBarInputs = _bottomActionInputs = _brightnessOverlayInputs = null;
  }

  void _applySystemUiMode() {
    widget.onSystemUiChanged(_isOpen);
  }

  void lockMenu() {
    if (!mounted || _isMenuLocked) return;
    setState(() {
      _isMenuLocked = true;
      _isOpen = false;
      _brightnessPanelOpen = false;
    });
    _gesturePort?.cancelMenuRequests();
    _sidebarBinding.close();
    _applySystemUiMode();
  }

  void unlockMenu() {
    if (!mounted || !_isMenuLocked) return;
    // A tap accepted while locked must not open a menu after unlocking.
    _gesturePort?.cancelMenuRequests();
    setState(() => _isMenuLocked = false);
  }

  void _toggleMenuFromRemote() {
    if (_isMenuLocked) {
      unlockMenu();
    } else {
      openOrClose();
    }
  }

  void openOrClose() {
    if (!mounted || _isMenuLocked) return;
    setState(() {
      _isOpen = !_isOpen;
      if (!_isOpen) {
        _brightnessPanelOpen = false;
      }
    });
    _applySystemUiMode();
  }

  void update() {
    if (mounted) setState(() {});
  }

  /// Returns whether a full refresh was armed for this turn, so the ripple
  /// can stand down (it would be invisible under the flash anyway).
  bool requestEInkRefresh() {
    if (!mounted || !widget.data.gallery) {
      return false;
    }

    final settings = widget.data.preferences;
    if (!settings.eInkRefreshEnabled) {
      _eInkRefreshController.reset();
      return false;
    }
    return _eInkRefreshController.onPageChanged(
      interval: settings.eInkRefreshInterval,
      durationMilliseconds: settings.eInkRefreshDuration,
      style: EInkRefreshStyle.fromKey(settings.eInkRefreshStyle),
    );
  }

  /// Arms the iReader panel ripple for a settled gallery page turn, unless a
  /// full refresh covers this turn. Fire-and-forget: the command only primes
  /// the next native screen update.
  void requestEInkRipple(RippleSweep sweep, {required bool flashed}) {
    if (!mounted || !widget.data.gallery || flashed) {
      return;
    }
    final settings = widget.data.preferences;
    if (!settings.eInkRipplePageTurn || !EinkPanel.rippleSupported) {
      return;
    }
    unawaited(
      EinkPanel.queueRipple(
        sweep,
        speed: RippleSpeed.fromKey(settings.eInkRippleSpeed),
      ),
    );
  }

  void resetEInkRefreshCounter() {
    _eInkRefreshController.reset();
  }

  /// White flash before the E-Ink refresh on a real page turn. Paged modes
  /// only; continuous readers have no discrete page turns. Prime uses 90 ms;
  /// the shared controller clamps to a 100 ms minimum.
  void requestPageTurnFlash() {
    if (!mounted) return;
    if (!shouldFlashOnPageTurn(
      enabled: widget.data.preferences.flashOnPageTurn,
      gallery: widget.data.gallery,
    )) {
      _pageTurnFlashController.reset();
      return;
    }
    _pageTurnFlashController.onPageChanged(
      interval: 1,
      durationMilliseconds: 100,
      style: EInkRefreshStyle.white,
    );
  }

  @override
  Widget build(BuildContext context) {
    final isOnChapterCommentsPage = widget.data.onCommentsPage;
    final brightnessPanelVisible = _isOpen && _brightnessPanelOpen;
    final menuDuration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 180);
    final scaler = MediaQuery.textScalerOf(context);
    final titleScale = [12.0, 16.0, 18.0]
        .map((size) => scaler.scale(size) / size)
        .fold(1.0, (largest, scale) => scale > largest ? scale : largest);
    final compact = useCompactLayout(MediaQuery.sizeOf(context));
    final topBarHeight =
        (compact ? kCompactTopBarHeight : kTopBarHeight) * titleScale;
    final bottomBarHeight = compact
        ? ReaderBottomBar.compactHeight
        : ReaderBottomBar.height;
    return TvReaderInput(
      menuOpen: _isOpen,
      contentInteractive: isOnChapterCommentsPage,
      onToggleMenu: _toggleMenuFromRemote,
      onReadKey: widget.onRemoteKey ?? (_) {},
      onCancelReadKeys: widget.onCancelRemoteKeys ?? () {},
      onExit: widget.onExit,
      child: Stack(
        children: [
          Positioned.fill(
            child: AbsorbPointer(
              absorbing: widget.data.animating,
              child: ExcludeFocus(
                excluding: _isOpen && TvNavigation.enabledOf(context),
                child: widget.child,
              ),
            ),
          ),
          if (!isOnChapterCommentsPage)
            Positioned.fill(child: _buildBrightnessOverlay()),
          if (!isOnChapterCommentsPage) _buildInformation(),
          ReaderChapterNavigationButton(action: widget.chapterNavigation),
          AnimatedPositioned(
            duration: menuDuration,
            top: _isOpen ? 0 : -(topBarHeight + context.padding.top),
            left: 0,
            right: 0,
            // Insets change immediately when the native/custom frame changes.
            // Keep content height in sync; animate only its entrance position.
            child: SizedBox(
              height: topBarHeight + context.padding.top,
              child: _menuRegion(visible: _isOpen, child: buildTop()),
            ),
          ),
          AnimatedPositioned(
            duration: menuDuration,
            bottom: _isOpen
                ? 0
                : -(bottomBarHeight + MediaQuery.of(context).padding.bottom),
            left: 0,
            right: 0,
            child: _menuRegion(
              visible: _isOpen,
              child: ListenableBuilder(
                listenable: _brightnessChanges,
                builder: (context, _) => buildBottom(),
              ),
            ),
          ),
          AnimatedPositioned(
            duration: menuDuration,
            curve: Curves.easeOut,
            right: 16 + context.padding.right,
            bottom: brightnessPanelVisible
                ? bottomBarHeight + context.padding.bottom + 12
                : -context.height,
            child: _menuRegion(
              visible: brightnessPanelVisible,
              child: buildBrightnessPanel(),
            ),
          ),
          if (_isMenuLocked)
            Positioned.fill(
              child: ReaderMenuLockControl(
                key: _menuLockKey,
                visible: true,
                identity: widget.data.comicId,
                onUnlock: unlockMenu,
                readPreferences: widget.readMenuLockPreferences,
                savePosition: widget.saveMenuLockPosition,
                markHintShown: widget.markMenuLockHintShown,
                bottomClearance: bottomBarHeight + context.padding.bottom,
              ),
            ),
          Positioned.fill(
            child: EInkRefreshOverlay(controller: _eInkRefreshController),
          ),
          Positioned.fill(
            child: EInkRefreshOverlay(controller: _pageTurnFlashController),
          ),
        ],
      ),
    );
  }

  Widget _menuRegion({required bool visible, required Widget child}) =>
      ExcludeFocus(
        excluding: !visible,
        child: ExcludeSemantics(
          excluding: !visible,
          child: IgnorePointer(
            ignoring: !visible,
            child: TickerMode(enabled: visible, child: child),
          ),
        ),
      );

  Widget _buildBrightnessOverlay() {
    final inputs = (
      _brightnessChanges,
      widget.readBrightnessSettings,
      widget.data.preferences.readerBrightnessEnabled,
      widget.data.preferences.readerBrightness,
    );
    if (_brightnessOverlay != null && _brightnessOverlayInputs == inputs) {
      return _brightnessOverlay!;
    }
    _brightnessOverlayInputs = inputs;
    return _brightnessOverlay = ListenableBuilder(
      listenable: _brightnessChanges,
      builder: (context, _) {
        // The live settings listener remains active between page reports.
        final settings = _brightnessSettings;
        return ReaderBrightnessOverlay(
          enabled:
              _brightnessPreview.enabled ?? settings.readerBrightnessEnabled,
          brightness:
              _brightnessPreview.brightness ?? settings.readerBrightness,
        );
      },
    );
  }

  Widget buildTop() {
    final showComments = shouldShowChapterComments();
    final inputs = (
      widget.data.title,
      widget.data.chapterTitle,
      showComments,
      widget.imageWork,
      widget.onDiagnostics != null,
      appLocale,
    );
    if (_topBar != null && _topBarInputs == inputs) return _topBar!;
    _topBarInputs = inputs;
    return _topBar = ReaderTopBar(
      title: widget.data.title,
      chapterTitle: widget.data.chapterTitle,
      onBack: () => unawaited(widget.onExit()),
      actions: [
        if (widget.onDiagnostics != null &&
            widget.imageWork.diagnostics != null)
          ListenableBuilder(
            listenable: widget.imageWork.diagnostics!,
            builder: (context, _) => Tooltip(
              message: widget.imageWork.diagnostics!.isRecording
                  ? 'Stop and review'.tl
                  : 'Reading diagnostics'.tl,
              child: IconButton(
                icon: Icon(
                  widget.imageWork.diagnostics!.isRecording
                      ? Icons.stop_circle_outlined
                      : Icons.speed,
                ),
                onPressed: () {
                  if (_isOpen) openOrClose();
                  widget.onDiagnostics!();
                },
              ),
            ),
          ),
        if (showComments)
          Tooltip(
            message: "Chapter Comments".tl,
            child: IconButton(
              icon: const Icon(Icons.comment),
              onPressed: openChapterComments,
            ),
          ),
        Tooltip(
          message: 'Lock reader menu'.tl,
          child: IconButton(
            key: const ValueKey('reader-menu-lock'),
            icon: const Icon(Icons.lock_outline),
            onPressed: lockMenu,
          ),
        ),
        _TranslationToggle(data: widget.data, update: update),
        if (widget.onTranslatePage != null)
          Tooltip(
            message: "Translate page".tl,
            child: IconButton(
              icon: const Icon(Icons.translate),
              onPressed: () => unawaited(widget.onTranslatePage!(context)),
            ),
          ),
        Tooltip(
          message: "Settings".tl,
          child: IconButton(
            icon: const Icon(Icons.settings),
            onPressed: openSetting,
          ),
        ),
      ],
    );
  }

  late var _favorites = _createFavorites();

  ReaderImageFavoriteController
  _createFavorites() => ReaderImageFavoriteController(
    work: widget.imageWork,
    onChanged: () {
      // Keep background status reads available to quick collection. Only
      // visible controls need repainting; invalidation still rebinds a query.
      if (mounted &&
          (isOpen ||
              _favorites.status == ReaderImageFavoriteStatus.unavailable)) {
        update();
      }
    },
    cancelSelection: _selectionOverlay.cancel,
    onUnsupported: () => showToast(
      message: 'Local comic collection is not supported at present'.tl,
      context: context,
    ),
    onResult: (result) => showToast(
      message: switch (result) {
        ImageFavoriteResult.protectedCover =>
          'The cover cannot be uncollected here'.tl,
        ImageFavoriteResult.chapterOrderChanged =>
          'The chapter order of the comic may have changed, temporarily not supported for collection'
              .tl,
        ImageFavoriteResult.collected => 'Successfully collected'.tl,
        ImageFavoriteResult.uncollected => 'Uncollected the image'.tl,
      },
      context: context,
      seconds: 1,
    ),
    onError: (error, stack) {
      Log.error('Image Favorite', error, stack);
      showToast(message: error.toString(), context: context, seconds: 1);
    },
  );

  void _imageFavoritesChanged() => _favorites.invalidate();

  void addImageFavorite() =>
      unawaited(_favorites.collect(widget.createImageFavorite(), _pickImage));

  Future<int?> _pickImage() async {
    final selection = await _imagePicker.pick();
    return selection != null &&
            selection.isCurrent(widget.readImagePickContext())
        ? selection.index
        : null;
  }

  Widget buildBottom() {
    _favorites.bind(widget.createFavoriteQuery());
    return _buildBottom();
  }

  Future<void> _showKeyboardShortcuts() async {
    final release = widget.acquireSidebarPause();
    try {
      await showDialog<void>(
        context: context,
        builder: (_) => const ReaderShortcutsDialog(),
      );
    } finally {
      release();
    }
  }

  Widget _buildBottom() {
    // Use maxPage for display (excluding chapter comments page)
    final progress = widget.progress;
    final work = widget.imageWork;
    final displayPage = progress.maxPage > 0
        ? progress.page.clamp(1, progress.maxPage)
        : null;
    final text = displayPage == null
        ? null
        : widget.data.hasChapters
        ? "E${progress.chapter} : P$displayPage"
        : "P$displayPage";
    String edgeLabel(int direction) {
      final target = progress.chapter + direction;
      if (target >= 1 && target <= progress.maxChapter) {
        return direction < 0 ? 'Previous chapter'.tl : 'Next chapter'.tl;
      }
      return 'Page @page'.tlParams({
        'page': direction < 0 ? '1' : '${progress.maxPage}',
      });
    }

    final brightnessEnabled =
        _brightnessPreview.enabled ??
        _brightnessSettings.readerBrightnessEnabled;
    final showShortcuts =
        widget.onFullscreen != null && !TvNavigation.enabledOf(context);
    final actionInputs = (
      work,
      Theme.of(context),
      appLocale,
      MediaQuery.disableAnimationsOf(context),
      _favorites.status,
      _favorites.collecting,
      _favorites.canCollect,
      widget.onFullscreen != null,
      showShortcuts,
      widget.onRotate != null,
      widget.orientation,
      brightnessEnabled,
      widget.data.automaticReading,
      widget.data.hasChapters,
    );
    if (_bottomActions == null || _bottomActionInputs != actionInputs) {
      _bottomActionInputs = actionInputs;
      _bottomActions = buildReaderBottomActions(
        context,
        imageFavoriteStatus: _favorites.status,
        imageCollecting: _favorites.collecting,
        onCollect: _favorites.canCollect ? addImageFavorite : null,
        onRetryImageStatus: _favorites.retry,
        onKeyboardShortcuts: showShortcuts ? _showKeyboardShortcuts : null,
        onFullscreen: widget.onFullscreen == null
            ? null
            : () {
                if (!mounted || !identical(widget.imageWork, work)) return;
                widget.onFullscreen?.call();
              },
        orientation: widget.orientation,
        onRotate: widget.onRotate == null
            ? null
            : () {
                if (!mounted || !identical(widget.imageWork, work)) return;
                widget.onRotate?.call();
              },
        brightnessEnabled: brightnessEnabled,
        onBrightness: () =>
            setState(() => _brightnessPanelOpen = !_brightnessPanelOpen),
        automaticReading: ReaderAutomaticReadingAction(
          tooltip: switch (widget.data.automaticReading) {
            AutoReadingStatus.waiting =>
              'Automatic reading is waiting for content'.tl,
            AutoReadingStatus.paused => 'Automatic reading is paused'.tl,
            _ => 'Start or stop automatic reading'.tl,
          },
          active: widget.data.automaticReadingActive,
          playing: widget.data.automaticReadingActive,
          onPressed: () {
            if (!mounted || !identical(widget.imageWork, work)) return;
            final active = widget.onToggleAutomaticReading();
            if (mounted && active && isOpen) openOrClose();
            update();
          },
        ),
        onChapters: widget.data.hasChapters ? openChapterDrawer : null,
        onSave: saveCurrentImage,
        onSaveAs: saveCurrentImageAs,
        onShare: share,
      );
    }

    return ReaderBottomBar(
      compact: useCompactLayout(MediaQuery.sizeOf(context)),
      label: text,
      actions: _bottomActions!,
      page: progress.page,
      maxPage: progress.maxPage,
      reversed: progress.reversed,
      isOpen: isOpen,
      progressIdentity: progress.identity,
      onPageChanged: progress.selectPage,
      onPrevious: progress.previous,
      onNext: progress.next,
      previousTooltip: edgeLabel(progress.reversed ? 1 : -1),
      nextTooltip: edgeLabel(progress.reversed ? -1 : 1),
    );
  }

  Widget buildBrightnessPanel() => _brightnessPanel ??= SettingsSaveScope(
    work: widget.imageWork,
    child: ReaderBrightnessSetting(
      comicId: widget.data.comicId,
      sourceKey: widget.data.sourceKey,
      preview: _brightnessPreview,
      panel: true,
      onChanged: _onSettingChanged,
    ),
  );

  Widget _buildInformation() {
    final preferences = widget.data.preferences;
    final progress = widget.progress;
    final showPage = preferences.showPageNumberInReader && progress.maxPage > 0;
    final showStatus = preferences.enableClockAndBatteryInfoInReader;
    if (!showPage && !showStatus) return const SizedBox.shrink();
    final padding = context.padding;
    return Positioned(
      bottom: 13 + padding.bottom,
      left: 25 + padding.left,
      right: 25 + padding.right,
      child: IgnorePointer(
        child: OverflowBar(
          alignment: showPage
              ? MainAxisAlignment.spaceBetween
              : MainAxisAlignment.end,
          spacing: 12,
          overflowSpacing: 4,
          overflowAlignment: OverflowBarAlignment.end,
          children: [
            if (showPage)
              ReaderPageInfo(
                page: progress.page,
                maxPage: progress.maxPage,
                chapterTitle: widget.data.hasChapters
                    ? widget.data.chapterTitle ?? 'E${progress.chapter}'
                    : null,
              ),
            if (showStatus)
              const ReaderStatusInfo(
                key: ValueKey('reader-status-information'),
              ),
          ],
        ),
      ),
    );
  }

  void openChapterDrawer() {
    if (!mounted || _isMenuLocked) return;
    final request = widget.createChapterMenu();
    if (request == null) return;
    ReaderSidebarHandle? handle;
    handle = _sidebarBinding.show(
      context,
      ReaderChaptersView(
        data: request.data,
        onSelect: (chapter) {
          if (handle?.isCurrent != true) return;
          request.select(chapter);
          handle?.close();
        },
        onClose: () => handle?.close(),
      ),
    );
  }

  ReaderImageExportBinding? _exporter;
  ReaderImageExportBinding get _imageExporter =>
      _exporter ??= ReaderImageExportBinding(
        context: context,
        work: widget.imageWork,
        cancelSelection: _selectionOverlay.cancel,
        createRequest: () => widget.createImageExport(),
        pick: _pickImage,
      );

  void saveCurrentImage() => unawaited(_imageExporter.export(sharing: false));
  void saveCurrentImageAs() =>
      unawaited(_imageExporter.export(sharing: false, chooseLocation: true));
  void share() => unawaited(_imageExporter.export(sharing: true));

  void openSetting() {
    if (!mounted || _isMenuLocked) return;
    widget.imageWork.diagnostics?.stop(ReaderDiagnosticStop.interrupted);
    final request = widget.createSettings();
    if (request == null || !request.isCurrent()) return;
    final work = widget.imageWork;
    bool isCurrent() =>
        mounted && identical(widget.imageWork, work) && request.isCurrent();
    setState(() {
      _brightnessPanelOpen = false;
    });
    _openSideBar(
      ReaderSettingsPanel(
        request: request,
        work: work,
        isCurrent: isCurrent,
        onChanged: (key) {
          if (isCurrent()) {
            request.apply(key, applyShellEffect: _applyShellEffect);
          }
        },
        brightnessPreview: _brightnessPreview,
        configureMenuLock: _menuLockKey.currentState?.openPositionPanel,
      ),
      width: 400,
    );
  }

  void _onSettingChanged(String key) {
    if (!mounted) return;
    widget.createSettings()?.apply(key, applyShellEffect: _applyShellEffect);
  }

  void _applyShellEffect(ReaderSettingEffect effect) {
    if (!mounted) return;
    switch (effect) {
      case ReaderSettingEffect.rebindImageGesture:
        addDragListener();
      case ReaderSettingEffect.resetEInk:
        resetEInkRefreshCounter();
      case ReaderSettingEffect.updateSystemUi:
        _applySystemUiMode();
      case ReaderSettingEffect.rebuildShell:
        update();
      default:
        throw ArgumentError.value(effect, 'effect', 'Not a shell effect');
    }
  }

  late final _sidebarBinding = ReaderSidebarBinding(
    canOpen: () => mounted && !_isMenuLocked,
    acquireInteraction: () {
      final releasePause = widget.acquireSidebarPause();
      final gesture = gestureDetectorState;
      gesture?.ignoreNextTap();
      return () {
        try {
          releasePause();
        } finally {
          gesture?.clearIgnoreNextTap();
        }
      };
    },
    onError: (error, stack) {
      Log.error('Reader', 'Failed to open sidebar: $error', stack);
      if (mounted) context.showMessage(message: error.toString());
    },
  );

  void _openSideBar(Widget widget, {double width = 400}) =>
      _sidebarBinding.show(context, widget, width: width);

  bool shouldShowChapterComments() {
    return widget.createChapterComments() != null;
  }

  void openChapterComments() {
    if (!mounted || _isMenuLocked) return;
    final request = widget.createChapterComments();
    if (request == null || !request.isCurrent()) return;
    ReaderSidebarHandle? handle;
    handle = _sidebarBinding.show(
      context,
      ChapterCommentsPage(
        request: request,
        work: widget.imageWork,
        onRetired: () => handle?.close(),
      ),
      width: 500,
      isRequestCurrent: request.isCurrent,
    );
  }

  late final _imagePicker = ReaderImagePicker(
    current: () => mounted ? widget.readImagePickContext() : null,
    selectPosition: _showSelectImageOverlay,
  );

  final _selectionOverlay = ReaderImageSelectionOverlay();

  Future<Offset?> _showSelectImageOverlay() {
    // The menu (and its sidebar pause) is already closed here, so hold auto
    // reading across the overlay the same way the sidebar does.
    final releasePause = widget.acquireSidebarPause();
    if (_isOpen) openOrClose();
    return _selectionOverlay.show(context).whenComplete(releasePause);
  }
}

/// Per-comic image-translation switch, next to the page-translation action.
///
/// Turning it on swaps the reader to stored translations (providers pick the
/// key up on rebuild) and schedules background translation for displayed
/// pages; turning it off falls back to the originals. Failures retry with
/// backoff on rebuild, so no manual retry is exposed. The icon is tinted
/// while on, and the tooltip warns when the source-language OCR models are
/// not downloaded yet.
class _TranslationToggle extends StatelessWidget {
  const _TranslationToggle({required this.data, required this.update});

  final ReaderShellData data;
  final VoidCallback update;

  @override
  Widget build(BuildContext context) {
    final enabled = ImageTranslationService.isEnabledForComic(
      data.comicId,
      data.sourceKey,
    );
    var ready = true;
    if (enabled) {
      final config = TranslationConfig.of(data.comicId, data.sourceKey);
      ready = ImageTranslationService.isReadyForLang(config.sourceLang);
    }
    final scheme = context.colorScheme;
    return Tooltip(
      message: !enabled
          ? "Image translation off".tl
          : ready
          ? "Image translation on".tl
          : "Translation models missing".tl,
      child: IconButton(
        icon: Icon(
          Icons.translate,
          color: !enabled
              ? null
              : ready
              ? scheme.primary
              : scheme.error,
        ),
        onPressed: () {
          ImageTranslationService.setEnabledForComic(
            data.comicId,
            data.sourceKey,
            !enabled,
          );
          update();
        },
      ),
    );
  }
}

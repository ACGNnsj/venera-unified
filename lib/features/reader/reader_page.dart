// ignore_for_file: deprecated_member_use
import 'package:venera_unified/features/history/history_scope.dart';
import 'package:venera_unified/features/favorites/favorites_scope.dart';

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:venera_unified/components/message.dart';
import 'package:venera_unified/components/window_frame.dart';
import 'package:venera_unified/components/window_selection_task.dart';
import 'package:venera_unified/features/reader/gesture_host.dart';
import 'package:venera_unified/features/reader/images_host.dart';
import 'package:venera_unified/features/reader/reading_session.dart';
import 'package:venera_unified/features/reader/reader_session.dart';
import 'package:venera_unified/foundation/image_work.dart';
import 'package:venera_unified/foundation/animation_policy.dart';
import 'package:venera_unified/foundation/reader_diagnostics.dart';

import 'package:venera_unified/features/reader/history_writer.dart';
import 'package:venera_unified/features/reader/exit_guard.dart';

import 'package:venera_unified/features/reader/scaffold.dart';

import 'shell_host.dart';

import 'package:venera_unified/features/reader/platform_effects.dart';
import 'package:venera_unified/foundation/app_profile.dart';
import 'package:venera_unified/foundation/appdata.dart';
import 'package:venera_unified/foundation/log.dart';
import 'package:venera_unified/foundation/app_shortcuts.dart';
import 'package:venera_unified/foundation/translations.dart';
import 'package:venera_unified/foundation/volume_navigation.dart';

export 'reader_page_types.dart';
import 'reader_page_types.dart';
import 'reader_page_state.dart';
import 'reader_page_state_helpers.dart';
import 'reader_page_contract.dart';
import 'reader_page_diagnostics.dart';
import 'reader_page_requests.dart';
import 'reader_page_navigation.dart';
import 'reader_page_session.dart';
import 'reader_page_layout_detection.dart';
import 'reader_page_environment.dart';

extension ReaderContext on BuildContext {
  ReaderState get reader => findAncestorStateOfType<ReaderState>()!;

  ReaderScaffoldState get readerScaffold =>
      findAncestorStateOfType<ReaderScaffoldState>()!;
}

class Reader extends ReaderStateHost {
  const Reader({
    super.key,
    required super.type,
    required super.cid,
    required super.name,
    required super.chapters,
    required super.history,
    required super.onClosed,
    super.initialPage,
    super.initialChapter,
    super.initialChapterGroup,
    required super.author,
    required super.tags,
  });

  @override
  State<Reader> createState() => ReaderState();
}

class ReaderState extends State<Reader>
    with
        WidgetsBindingObserver,
        ReaderImagePerPageHandler,
        ReaderStateContract<Reader>,
        ReaderStateFields<Reader>,
        ReaderStateHelpers<Reader>,
        ReaderPageDiagnostics<Reader>,
        ReaderPageRequests<Reader>,
        ReaderPageNavigation<Reader>,
        ReaderPageSession<Reader>,
        ReaderPageLayoutDetection<Reader>,
        ReaderPageEnvironment<Reader>,
        WidgetsBindingObserver {
  @override
  bool get isLoading => controller.content.isLoading;

  @override
  void readerKeyboardFocusChanged() {
    if (!readerStateDisposed && !focusNode.hasPrimaryFocus) {
      imageViewController?.cancelKeyboardInput();
    }
  }

  @override
  void initState() {
    readerImageRetrySource = type.sourceKey;
    syncImageRetry();
    appdata.settings.addListener(syncImageRetry);
    page = widget.initialPage ?? 1;
    if (page < 1) {
      page = 1;
    }
    final initialChapter = widget.initialChapter ?? 1;
    controller.restoreChapter(initialChapter < 1 ? 1 : initialChapter);
    // Legacy callers may supply a default group even without grouped chapters.
    final chapters = widget.chapters;
    if (chapters != null &&
        chapters.isGrouped &&
        widget.initialChapterGroup != null) {
      controller.restoreChapter(
        chapters.chapterIndex(chapter, group: widget.initialChapterGroup),
      );
    }
    if (widget.initialPage != null) {
      page = widget.initialPage!;
      if (page < 1) {
        page = 1;
      }
    }
    mode = ReaderMode.fromKey(
      appdata.settings.readerSettings(cid, type.sourceKey).readerMode,
    );
    history = widget.history;
    final historyManager = HistoryScope.read(context);
    final durationHistory = widget.history;
    readerSessionRegistry = context
        .getInheritedWidgetOfExactType<SelectionTasksScope>()
        ?.registry;
    readerExitFrame = context
        .getInheritedWidgetOfExactType<WindowFrameController>();
    final admitted = readerSessionRegistry?.isClosing != true;
    final onClosed = widget.onClosed;
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    readerVolumeForeground =
        lifecycle == null || lifecycle == AppLifecycleState.resumed;
    readerScreenAwakePaused = !readerVolumeForeground;
    readerSession = ReaderSession(
      imageWork: imageWork,
      durations: ReadingSessionTracker(
        onDuration: (duration) =>
            historyManager.addReadDuration(durationHistory, duration),
        onError: (error, stack) => Log.error(
          'Reader',
          'Failed to save reading duration: $error',
          stack,
        ),
      ),
      progress: ReaderHistoryWriter(
        write: () async {
          final item = history;
          if (item != null) await historyManager.addHistory(item);
        },
        onError: (error, stack) => Log.error(
          'Reader',
          'Failed to save reading progress: $error',
          stack,
        ),
      ),
      pauseAutoReading: (paused) {
        if (paused) imageViewController?.cancelKeyboardInput();
        readerScreenAwakePaused = paused;
        autoReading.pause('lifecycle', paused);
        readerUpdateScreenAwake();
        readerObserveVolume(readerUpdateVolume());
      },
      onClosed: () {
        if (admitted) onClosed();
      },
      foreground: lifecycle == null || lifecycle == AppLifecycleState.resumed,
    );
    readerBindSessionOwner();
    if (readerSessionFrozen) {
      super.initState();
      return;
    }
    readerPlatformEffects = ReaderPlatformEffectsBinding(
      context,
      systemBarsVisible: preferences.showSystemStatusBar,
    );
    if (appdata.settings
        .readerSettings(cid, type.sourceKey)
        .enableTurnPageByVolumeKey) {
      handleVolumeEvent();
    }
    setImageCacheSize();
    final favorites = FavoritesScope.read(context);
    final favoriteGeneration = favorites.connectionGeneration;
    final comicId = cid;
    final comicType = type;
    final readingDelay = Completer<void>();
    Timer? readingTimer;
    final readingTask = imageWork.start(
      onCancel: () {
        readingTimer?.cancel();
        if (!readingDelay.isCompleted) readingDelay.complete();
      },
    );
    if (readingTask != null) {
      readingTimer = Timer(
        const Duration(milliseconds: 200),
        readingDelay.complete,
      );
      unawaited(() async {
        try {
          // Retain the original post-navigation delay, but own it through exit.
          await readingDelay.future;
          readingTask.check();
          await favorites.onRead(
            comicId,
            comicType,
            generation: favoriteGeneration,
            checkActive: readingTask.check,
          );
        } on ImageWorkTaskCancelled {
          // Leaving before admission does not start another write.
        } catch (error, stack) {
          readingTask.recordFailure(error, stack);
          Log.error('Reader favorites', error, stack);
        } finally {
          readingTask.finish();
        }
      }());
    }
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final registry = context
        .dependOnInheritedWidgetOfExactType<SelectionTasksScope>()
        ?.registry;
    final frame = context
        .dependOnInheritedWidgetOfExactType<WindowFrameController>();
    ReaderPlatformEffectsScope.watch(context);
    if (readerPlatformEffects?.belongsTo(context) == false ||
        registry != readerSessionRegistry ||
        frame?.trackExitTask != readerExitFrame?.trackExitTask) {
      unawaited(readerCloseSession());
    }
    readerVolumeRoute = ModalRoute.of(context);
    readerVolumeCurrent = readerVolumeRoute?.isCurrent ?? true;
    if (!readerVolumeCurrent) {
      readerDiagnostics.stop(ReaderDiagnosticStop.interrupted);
    }
    readerObserveVolume(readerUpdateVolume());
    if (!readerIsInitialized) {
      initImagesPerPage(widget.initialPage ?? 1);
      readerIsInitialized = true;
    } else {
      // For orientation changed
      checkImagesPerPageChange();
    }
    if (!readerSessionFrozen) initReaderWindow();
  }

  @override
  void didUpdateWidget(covariant Reader oldWidget) {
    super.didUpdateWidget(oldWidget);
    readerDiagnosticsRequest++;
    if (oldWidget.type != widget.type) {
      readerImageRetrySource = type.sourceKey;
      syncImageRetry();
    }
    if (oldWidget.cid != widget.cid || oldWidget.type != widget.type) {
      readerDiagnostics.stop(ReaderDiagnosticStop.interrupted);
    }
    readerTargetValidity.value++;
  }

  @override
  void dispose() {
    readerStateDisposed = true;
    readerPublishedViewport = null;
    appdata.settings.removeListener(syncImageRetry);
    readerAutomaticImageRetry.dispose();
    readerDiagnostics.dispose();
    readerTargetValidity.value++;
    viewportBinding.dispose();
    controller.dispose();
    readerLayoutAttempt?.task.cancel();
    readerLayoutAttempt = null;
    WidgetsBinding.instance.removeObserver(this);
    unawaited(readerCloseSession());
    autoReading.dispose();
    focusNode.dispose();
    readerPlatformEffects?.dispose();
    readerBeginCloseVolume();
    readerImageCachePolicy.dispose();
    disposeReaderWindow();
    readerTargetValidity.dispose();
    readerShellChanges.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) {
      readerDiagnosticsRequest++;
      readerDiagnostics.stop(ReaderDiagnosticStop.background);
    }
    readerVolumeForeground = state == AppLifecycleState.resumed;
    readerSession.setForeground(state == AppLifecycleState.resumed);
    readerObserveVolume(readerUpdateVolume());
  }

  @override
  Widget build(BuildContext context) {
    checkImagesPerPageChange();
    return VolumePageScope.suppress(
      child: ReaderExitGuard(
        key: readerExitGuardKey,
        onBackRequested: () {
          final shell = scaffoldKey.currentState;
          if (!AppProfile.current.isTv || shell?.isOpen != true) return false;
          shell!.openOrClose();
          return true;
        },
        prepare: readerPrepareReaderExit,
        holdForLeave: readerSession.holdForExit,
        onError: (error, stack) {
          Log.error('Reader', 'Failed to save before leaving: $error', stack);
          if (mounted) {
            showToast(
              message: 'Unable to close. Please try again.'.tl,
              context: context,
              seconds: 10,
              trailing: TextButton(
                onPressed: () =>
                    readerExitGuardKey.currentState?.leaveWithoutSaving(),
                child: Text('Leave without saving'.tl),
              ),
            );
          }
        },
        child: ExcludeFocus(
          excluding: readerSessionFrozen,
          child: AbsorbPointer(
            absorbing: readerSessionFrozen,
            child: KeyboardListener(
              focusNode: focusNode,
              autofocus: true,
              onKeyEvent: onKeyEvent,
              child: AnimationPolicy(
                listenable: appdata.settings,
                animationsDisabled: readerMotionPreference(cid, type.sourceKey),
                child: Overlay.wrap(
                  child: Material(
                    color: Theme.of(context).colorScheme.surface,
                    child: ReaderShellHost(
                      reader: this,
                      child: ReaderGestureHost(
                        reader: this,
                        child: ReaderImagesHost(
                          reader: this,
                          key: Key(
                            mode.isWaterfall ? mode.key : chapter.toString(),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  void onKeyEvent(KeyEvent event) {
    if (AppProfile.current.isTv) return;
    if (readerSessionFrozen) return;
    if (event is! KeyUpEvent) {
      final action = AppShortcuts.match(event, const {
        ShortcutScope.app,
        ShortcutScope.reader,
      });
      // App-scope actions run from the root handler; either way the key is
      // taken, so the built-in keys never act on it as well.
      if (action != null) {
        if (action.scope == ShortcutScope.reader) {
          readerRunShortcut(action, event is KeyRepeatEvent);
        }
        return;
      }
    }
    if (!focusNode.hasPrimaryFocus) return;
    if (event is KeyDownEvent && readerHandleNavigationKey(event.logicalKey)) {
      return;
    }
    imageViewController?.handleKeyEvent(event);
  }

  @override
  void onTvKeyEvent(KeyEvent event) {
    if (!mounted ||
        readerStateDisposed ||
        readerSessionFrozen ||
        readerSession.isHeld ||
        ModalRoute.of(context)?.isCurrent == false) {
      return;
    }
    imageViewController?.handleKeyEvent(event);
  }

  @override
  /// Get the size of the reader.
  /// The size is not always the same as the size of the screen.
  Size get size {
    var renderBox = context.findRenderObject() as RenderBox;
    return renderBox.size;
  }
}

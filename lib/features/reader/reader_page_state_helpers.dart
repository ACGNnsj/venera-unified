// ignore_for_file: deprecated_member_use

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/scheduler.dart';
import 'package:venera_unified/components/message.dart';
import 'package:venera_unified/components/window_frame.dart';
import 'package:venera_unified/features/comic_source/comic_source.dart';
import 'package:venera_unified/features/reader/reader_key_action.dart';
import 'package:venera_unified/features/reader/reader_mode_labels.dart';
import 'package:venera_unified/features/reader/reader_session.dart';

import 'package:venera_unified/features/reader/reader_controller.dart';

import 'package:venera_unified/features/reader/window_controller.dart';
import 'package:venera_unified/foundation/appdata.dart';
import 'package:venera_unified/foundation/reader_preferences.dart';
import 'package:venera_unified/foundation/comic_layout.dart';
import 'package:venera_unified/foundation/log.dart';
import 'package:venera_unified/foundation/app_shortcuts.dart';
import 'package:venera_unified/foundation/translations.dart';
import 'reader_page_types.dart';
import 'reader_page_state.dart';
import 'reader_page_contract.dart';

mixin ReaderStateHelpers<S extends ReaderStateHost>
    on ReaderStateFields<S>, WidgetsBindingObserver, ReaderStateContract<S> {
  VoidCallback readerObserveCommentsValidity(
    VoidCallback listener,
    ComicSourceManager? sources,
    bool Function() isCurrent,
  ) {
    if (readerStateDisposed || readerSessionFrozen) return () {};
    readerTargetValidity.addListener(listener);
    void sourceChanged() {
      if (mounted && !readerStateDisposed && !isCurrent()) update();
    }

    sources?.addListener(sourceChanged);
    return () {
      readerTargetValidity.removeListener(listener);
      sources?.removeListener(sourceChanged);
    };
  }

  @override
  int get readerTargetPage => controller.state.pendingPage ?? page;

  /// Continuous vertical reading scrolls by a viewport; other modes chain from
  /// the in-flight target so rapid volume-key presses advance.
  bool readerTurnPage(bool forward) {
    final view = controller.viewport();
    if (view is ReaderScrollNavigationViewport && view.scrollsByPage) {
      return controller.turnPage(forward);
    }
    return toPage(readerTargetPage + (forward ? 1 : -1));
  }

  @override
  void readerOnPageNavigationChanged() {
    if (!mode.isGallery) {
      update();
      return;
    }
    if (!readerStateDisposed) readerTargetValidity.value++;
    if (readerSessionClosing != null || readerSessionFrozen) return;
    readerUpdateScreenAwake();
    readerCancelOutdatedLayout();
    updateShell();
  }

  bool get readerShouldShowChapterCommentsAtEnd {
    if (mode != ReaderMode.galleryLeftToRight &&
        mode != ReaderMode.galleryRightToLeft) {
      return false;
    }
    if (widget.chapters == null) return false;
    var source = ComicSource.find(type.sourceKey);
    if (source?.chapterCommentsLoader == null) return false;
    final settings = readerActivePreferences;
    return settings.read(ReaderPreferences.showChapterComments) &&
        settings.read(ReaderPreferences.showChapterCommentsAtEnd);
  }

  void readerFreezeSession() {
    if (readerSessionFrozen) return;
    readerSessionFrozen = true;
    readerTargetValidity.value++;
    chapterNavigation.dispose();
    readerBeginCloseVolume();
    readerPlatformEffects?.dispose();
    disposeReaderWindow();
    controller.dispose();
    autoReading.pause('session closed', true);
    autoReading.stop();
    readerLayoutAttempt?.task.cancel();
    // A host can close from inside a child's callback or dependency rebuild.
    // Admission freezes now; the visual update waits until that build ends.
    scheduleMicrotask(() {
      if (mounted && !readerStateDisposed) setState(() {});
    });
  }

  Future<void> readerCloseSession() {
    if (readerSessionClosing case final closing?) return closing;
    readerFreezeSession();
    final closing = readerSessionClosing = readerSession.dispose();
    readerExitFrame?.removeCloseStartListener(readerHoldWindowSession);
    readerExitFrame?.removeCloseFailureListener(readerResumeWindowSession);
    readerExitFrame?.removeExitTask(readerPrepareWindowSession);
    readerExitFrame?.trackExitTask(closing);
    readerResumeWindowSession();
    unawaited(
      closing.then<void>(
        (_) {
          readerReleaseSessionHost?.call();
          readerReleaseSessionHost = null;
        },
        onError: (Object error, StackTrace stack) {
          Log.error('Reader', 'Failed to close reading session: $error', stack);
        },
      ),
    );
    return closing;
  }

  void readerBindSessionOwner() {
    readerBindVolumeOwner();
    final registry = readerSessionRegistry;
    if (registry != null) {
      // Every shared image/settings task keeps independent error evidence even
      // after a reversible page drain has already reported the failure.
      imageWork.retainTasks(
        (task) =>
            registry.retain(cancel: task.cancel, close: task.closeAndWait),
      );
      readerReleaseSessionHost = registry.retain(
        cancel: () {
          unawaited(readerCloseSession());
        },
        close: readerCloseSession,
      );
    }
    final frame = readerExitFrame;
    if (readerSessionFrozen || frame == null) return;
    frame.addCloseStartListener(readerHoldWindowSession);
    frame.addCloseFailureListener(readerResumeWindowSession);
    frame.addExitTask(readerPrepareWindowSession);
    if (frame.isClosing) {
      readerHoldWindowSession();
      frame.trackExitTask(readerPrepareWindowSession());
    }
  }

  bool get readerNeedsLayoutSaveRetry =>
      readerFailedLayoutSaveRevision > readerSuccessfulLayoutSaveRevision;

  void readerUpdateScreenAwake() {
    final effects = readerPlatformEffects;
    if (effects == null) return;
    effects.setScreenAwake(
      !readerSessionFrozen &&
          !readerScreenAwakePaused &&
          (autoReading.isActive &&
                  preferences.read(ReaderPreferences.autoReadingKeepScreenOn) ||
              preferences.read(ReaderPreferences.readerKeepScreenOn)),
    );
  }

  @override
  void readerAutomaticReadingChanged() {
    if (readerStateDisposed) return;
    readerUpdateScreenAwake();
    // Input ownership can end while a replacement gesture widget is built.
    // Release the pause synchronously; defer only the ancestor's UI refresh.
    if (WidgetsBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      if (readerAutomaticReadingRefreshQueued) return;
      readerAutomaticReadingRefreshQueued = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        readerAutomaticReadingRefreshQueued = false;
        if (mounted && !readerStateDisposed) update();
      });
    } else {
      update();
    }
  }

  bool get readerUsesAutomaticReadingMode =>
      preferences.autoReaderMode &&
      appdata.settings.comicReaderModeOverride(cid, type.sourceKey) == null;

  bool get readerShouldDetectLayout =>
      readerUsesAutomaticReadingMode &&
      (appdata.settings.comicLayout(cid, type.sourceKey) ==
              ComicLayout.unknown ||
          readerNeedsLayoutSaveRetry);

  bool readerMatchesLayoutInput(ReaderLayoutAttempt attempt) =>
      mounted &&
      identical(images, attempt.images) &&
      chapter == attempt.chapter &&
      eid == attempt.chapterId &&
      cid == attempt.comicId &&
      type.sourceKey == attempt.sourceKey;

  void readerCancelOutdatedLayout() {
    final attempt = readerLayoutAttempt;
    if (attempt != null && !readerMatchesLayoutInput(attempt)) {
      attempt.task.cancel();
    }
  }

  bool readerCanPublishLayout(ReaderLayoutAttempt attempt) =>
      identical(readerLayoutAttempt, attempt) &&
      readerMatchesLayoutInput(attempt) &&
      !attempt.task.isCancelled &&
      !attempt.probe.isCancelled;

  Future<void> readerRunLayoutDetection(ReaderLayoutAttempt attempt) async {
    final reported = Set<Object>.identity();
    void report(Object error, StackTrace stack) {
      if (!reported.add(error)) return;
      attempt.task.recordFailure(error, stack);
      Log.error('Reader', 'Layout detection failed: $error', stack);
    }

    // Observe cleanup immediately, even if the presentation result is still
    // pending. Both channels may report the same original failure.
    var cleanupFailed = false;
    final cleanup = attempt.probe.done.then<void>(
      (_) {},
      onError: (Object error, StackTrace stack) {
        cleanupFailed = true;
        report(error, stack);
      },
    );
    try {
      final detection = await attempt.probe.detect(
        images: List.of(attempt.images),
        sourceKey: attempt.networkSourceKey,
        comicId: attempt.comicId,
        chapterId: attempt.chapterId,
      );
      if (!readerCanPublishLayout(attempt)) return;
      await cleanup;
      if (cleanupFailed || !readerCanPublishLayout(attempt)) return;
      final saveRevision = ++readerLayoutSaveRevision;
      var applied = false;
      try {
        await saveReadingSettings((draft) {
          if (!readerCanPublishLayout(attempt)) return;
          draft.setComicLayout(attempt.comicId, attempt.sourceKey, detection);
          applied = true;
        });
      } catch (_) {
        // Saving can fail after part of the global settings is persisted.
        // The layout belongs to this comic, even if a different chapter or
        // probe now owns the UI. A newer successful save repairs old failures.
        if (saveRevision > readerFailedLayoutSaveRevision) {
          readerFailedLayoutSaveRevision = saveRevision;
        }
        rethrow;
      }
      if (!applied) return;
      if (saveRevision > readerSuccessfulLayoutSaveRevision) {
        readerSuccessfulLayoutSaveRevision = saveRevision;
      }
      if (!readerCanPublishLayout(attempt)) return;
      readerSampledChapters.add(attempt.chapterId);
      if (detection.layout == ComicLayout.unknown ||
          !readerUsesAutomaticReadingMode) {
        return;
      }
      final next = ReaderMode.fromKey(preferences.readerMode);
      if (!mounted || next == mode) return;
      applyReadingMode(next);
      showToast(
        context: context,
        message: 'Switched to @mode'.tlParams({
          'mode': readerModeLabels[next.key] ?? next.key,
        }),
      );
    } catch (error, stack) {
      report(error, stack);
      attempt.task.cancel();
    } finally {
      if (identical(readerLayoutAttempt, attempt)) {
        readerLayoutAttempt = null;
        if (mounted) update();
      }
      // Cancellation/timeout releases the UI budget while the original work
      // and any accepted settings save remain owned by the reading session.
      attempt.completeResult();
      await cleanup;
      attempt.task.finish();
    }
  }

  @override
  void readerKeyboardFocusChanged() {
    if (!readerStateDisposed && !focusNode.hasPrimaryFocus) {
      imageViewController?.cancelKeyboardInput();
    }
  }

  @override
  bool get readerCanReceiveVolume =>
      supportsVolumeKeys &&
      readerVolumeRequested &&
      readerVolumeForeground &&
      readerVolumeCurrent &&
      (readerVolumeRoute?.isCurrent ?? true) &&
      !readerVolumeWindowHeld &&
      !readerVolumeClosed &&
      !readerSessionFrozen &&
      !readerSession.isHeld;

  Future<void> readerUpdateVolume() => readerVolumeClosed
      ? Future.value()
      : readerVolumeController.setEnabled(readerCanReceiveVolume);

  void readerObserveVolume(Future<void> operation) {
    // The controller reports the error; the retained close callback owns retry.
    unawaited(
      operation.then<void>((_) {}, onError: (Object _, StackTrace _) {}),
    );
  }

  void readerBindVolumeOwner() {
    readerReleaseVolumeHost = readerSessionRegistry?.retain(
      cancel: readerBeginCloseVolume,
      close: readerCloseVolume,
    );
    final frame = readerExitFrame;
    if (frame == null) return;
    frame.addCloseStartListener(readerHoldVolume);
    frame.addCloseFailureListener(readerResumeVolume);
    frame.addExitTask(readerPrepareVolume);
    if (frame.isClosing) readerHoldVolume();
  }

  void readerHoldVolume() {
    readerVolumeWindowHeld = true;
    readerObserveVolume(readerUpdateVolume());
  }

  void readerResumeVolume() {
    readerVolumeWindowHeld = false;
    readerObserveVolume(readerUpdateVolume());
  }

  Future<void> readerPrepareVolume() => readerVolumeClosed
      ? readerCloseVolume()
      : readerVolumeController.setEnabled(false);

  void readerBeginCloseVolume() => readerObserveVolume(readerCloseVolume());

  Future<void> readerCloseVolume() {
    if (readerVolumeClosing case final closing?) return closing;
    readerVolumeClosed = true;
    final closing = readerVolumeClosing = readerVolumeController.dispose();
    unawaited(
      closing.then<void>(
        (_) {
          readerReleaseVolumeHost?.call();
          readerReleaseVolumeHost = null;
          readerExitFrame?.removeCloseStartListener(readerHoldVolume);
          readerExitFrame?.removeCloseFailureListener(readerResumeVolume);
          readerExitFrame?.removeExitTask(readerPrepareVolume);
        },
        onError: (Object _, StackTrace _) {
          readerVolumeClosing = null;
        },
      ),
    );
    return closing;
  }

  Future<void Function()> readerPrepareReaderExit() async {
    final effects = readerPlatformEffects?.prepareForExit();
    void Function()? release;
    final failures =
        <({String operation, Object error, StackTrace stackTrace})>[];
    Future<void> attempt(
      String operation,
      Future<void> Function() action,
    ) async {
      try {
        await action();
      } catch (error, stackTrace) {
        failures.add((
          operation: operation,
          error: error,
          stackTrace: stackTrace,
        ));
      }
    }

    await Future.wait([
      attempt('reading preparation', () async {
        release = await readerSession.prepareForExit();
        await readerUpdateVolume();
      }),
      if (effects != null) attempt('platform restoration', () => effects.ready),
    ]);
    if (failures.isNotEmpty) {
      await attempt('resume platform effects', () async => effects?.release());
      await attempt('resume reading', () async => release?.call());
      if (failures.length == 1) {
        Error.throwWithStackTrace(
          failures.single.error,
          failures.single.stackTrace,
        );
      }
      throw ReaderWindowFailure(failures);
    }
    return () {
      effects?.release();
      release?.call();
    };
  }

  void readerHoldWindowSession() {
    if (readerSessionFrozen) return;
    readerWindowSessionHold ??= readerSession.holdForExit();
    readerTargetValidity.value++;
  }

  Future<void> readerPrepareWindowSession() async {
    if (readerSessionFrozen) {
      await readerCloseSession();
      return;
    }
    final frame = readerExitFrame;
    final release = await readerSession.prepareForExit();
    if (!mounted || readerSessionFrozen || !identical(readerExitFrame, frame)) {
      release();
      return;
    }
    readerPreparedSessionReleases.add(release);
  }

  void readerResumeWindowSession() {
    final releases = readerPreparedSessionReleases.toList();
    final hold = readerWindowSessionHold;
    readerPreparedSessionReleases.clear();
    readerWindowSessionHold = null;
    final failures =
        <({String operation, Object error, StackTrace stackTrace})>[];
    for (final release in [...releases, ?hold]) {
      try {
        release();
      } catch (error, stackTrace) {
        failures.add((
          operation: 'resume',
          error: error,
          stackTrace: stackTrace,
        ));
      }
    }
    if (failures.isNotEmpty) throw ReaderSessionFailure(failures);
  }

  void readerObserveWindow(Future<void> operation) {
    unawaited(
      operation.then<void>((_) {}, onError: (Object _, StackTrace _) {}),
    );
  }

  void readerHoldWindowEffects() {
    final window = readerWindowController;
    if (window != null) readerObserveWindow(window.setHeld(true));
  }

  void readerResumeWindowEffects() {
    final window = readerWindowController;
    if (window != null) readerObserveWindow(window.setHeld(false));
  }

  Future<void> readerPrepareWindowEffects() => readerSessionFrozen
      ? readerCloseReaderWindow()
      : readerWindowController?.setHeld(true) ?? Future.value();

  Future<void> readerCloseReaderWindow() {
    if (readerWindowClosing case final closing?) return closing;
    final window = readerWindowController;
    if (window == null) return Future.value();
    final closing = readerWindowClosing = window.dispose();
    unawaited(
      closing.then<void>(
        (_) {
          readerReleaseWindowHost?.call();
          readerReleaseWindowHost = null;
          readerExitFrame?.removeCloseStartListener(readerHoldWindowEffects);
          readerExitFrame?.removeCloseFailureListener(
            readerResumeWindowEffects,
          );
          readerExitFrame?.removeExitTask(readerPrepareWindowEffects);
          // The coordinator leaves the window windowed once the last reader
          // owner detaches; if the reader entered from fullscreen, put back
          // the outside state. set() skips native calls when already there.
          final restoreFullscreen = readerFullscreenBeforeReading;
          readerFullscreenBeforeReading = null;
          if (restoreFullscreen == true) {
            unawaited(WindowFullscreen.set(true));
          }
        },
        onError: (Object _, StackTrace _) {
          readerWindowClosing = null;
        },
      ),
    );
    return closing;
  }

  void readerRunShortcut(ShortcutAction action, bool isRepeat) {
    final turnsPage =
        action == ShortcutAction.nextPage || action == ShortcutAction.prevPage;
    // Held keys turn pages at the arrow keys' pace; other actions fire once.
    if (isRepeat) {
      if (!turnsPage) return;
      final gap = preferences.enablePageAnimation
          ? const Duration(milliseconds: 200)
          : const Duration(milliseconds: 50);
      if (DateTime.now().difference(readerLastShortcutTurn) < gap) return;
    }
    if (turnsPage) readerLastShortcutTurn = DateTime.now();
    final scaffold = readerScaffoldState;
    switch (action) {
      // Same as the volume keys: past the last page, on to the next chapter.
      // A held key stops at the chapter end instead of racing through them.
      case ShortcutAction.nextPage:
        if (isRepeat) {
          toNextPage();
        } else {
          readerHandleNavigationKey(LogicalKeyboardKey.pageDown);
        }
      case ShortcutAction.prevPage:
        if (isRepeat) {
          toPrevPage();
        } else {
          readerHandleNavigationKey(LogicalKeyboardKey.pageUp);
        }
      case ShortcutAction.nextChapter:
        toNextChapter();
      case ShortcutAction.prevChapter:
        toPrevChapter(toLastPage: true);
      case ShortcutAction.toggleReaderMenu:
        if (scaffold?.mounted == true) scaffold!.openOrClose();
      case ShortcutAction.toggleAutomaticReading:
        toggleAutomaticReading();
      case ShortcutAction.collectImage:
        if (scaffold?.mounted == true) scaffold!.addImageFavorite();
      case ShortcutAction.toggleFullscreen:
        break;
    }
  }

  /// 桌面端的翻页快捷键。返回 true 表示这次按键已被消化，不再交给图片视图。
  ///
  /// 连续阅读模式不支持按页跳转，[toPage] 会返回 false，此时按键落回
  /// [imageViewController] 的原有处理，行为与之前一致。
  bool readerHandleNavigationKey(LogicalKeyboardKey key) {
    final action = readerKeyAction(
      key,
      page: page,
      maxPage: maxPage,
      isFirstChapterOfGroup: isFirstChapterOfGroup,
      isLastChapterOfGroup: isLastChapterOfGroup,
    );
    switch (action) {
      case null:
        return false;
      case ReaderKeyAction.firstPage:
        return toPage(0);
      case ReaderKeyAction.lastPage:
        return toPage(maxPage - 1);
      case ReaderKeyAction.nextPage:
        return toPage(page + 1);
      case ReaderKeyAction.previousPage:
        return toPage(page - 1);
      case ReaderKeyAction.nextChapter:
        toNextChapter();
        return true;
      case ReaderKeyAction.previousChapter:
        toPrevChapter(toLastPage: true);
        return true;
    }
  }
}

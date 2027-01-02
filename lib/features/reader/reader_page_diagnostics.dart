// ignore_for_file: deprecated_member_use

import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/services.dart';
import 'package:venera_unified/features/comic_source/comic_source.dart';
import 'package:venera_unified/features/reader/gesture_request.dart';
import 'package:venera_unified/foundation/reader_diagnostics.dart';
import 'package:venera_unified/foundation/global_preference_store.dart';
import 'package:venera_unified/foundation/application_preferences.dart';

import 'diagnostics_dialog.dart';

import 'package:venera_unified/features/reader/reader_viewport.dart';

import 'package:venera_unified/features/reader/image_export.dart';
import 'package:venera_unified/features/reader/page_translation.dart';

import 'progress_navigation.dart';
import 'image_picker.dart';

import 'package:venera_unified/foundation/app.dart';
import 'package:venera_unified/foundation/appdata.dart';
import 'package:venera_unified/foundation/context.dart';
import 'package:venera_unified/foundation/translations.dart';

import 'reader_page_types.dart';
import 'reader_page_state.dart';
import 'reader_page_state_helpers.dart';
import 'reader_page_contract.dart';

mixin ReaderPageDiagnostics<S extends ReaderStateHost>
    on
        ReaderStateFields<S>,
        ReaderStateHelpers<S>,
        WidgetsBindingObserver,
        ReaderStateContract<S> {
  @override
  Listenable get shellChanges => readerShellChanges;

  @override
  Future<void> openDiagnostics() async {
    if (readerStateDisposed || readerSessionFrozen || readerSession.isHeld) {
      return;
    }
    final request = ++readerDiagnosticsRequest;
    readerDiagnostics.stop(ReaderDiagnosticStop.review);
    final comic = cid, comicType = type, currentMode = mode, ep = chapter;
    final source = ComicSource.find(comicType.sourceKey);
    final release = acquireAutomaticReadingPause();
    bool? start;
    try {
      start = await showDialog<bool>(
        context: context,
        animationStyle: MediaQuery.disableAnimationsOf(context)
            ? AnimationStyle.noAnimation
            : null,
        builder: (_) => ReaderDiagnosticsDialog(diagnostics: readerDiagnostics),
      );
    } finally {
      release();
    }
    if (start != true) return;
    await Future<void>.delayed(const Duration(milliseconds: 350));
    if (!mounted ||
        readerStateDisposed ||
        readerSessionFrozen ||
        readerSession.isHeld ||
        request != readerDiagnosticsRequest ||
        cid != comic ||
        type != comicType ||
        chapter != ep ||
        mode != currentMode ||
        !identical(ComicSource.find(comicType.sourceKey), source) ||
        !readerVolumeForeground ||
        ModalRoute.of(context)?.isCurrent == false) {
      return;
    }
    readerDiagnostics.start(
      mode: mode.isGallery
          ? ReaderDiagnosticMode.paged
          : mode.isWaterfall
          ? ReaderDiagnosticMode.waterfall
          : ReaderDiagnosticMode.continuous,
      processingEnabled: GlobalPreferenceStore(appdata.settings)
          .read(ImageProcessingPreferences.enabled),
      appVersion: App.buildVersion,
      refreshRate: View.of(context).display.refreshRate,
    );
  }

  @override
  void updateShell() {
    if (!readerStateDisposed && mounted) readerShellChanges.value++;
  }

  @override
  void onViewportChanged(ReaderImageViewController viewport, bool attached) {
    viewportBinding.update(viewport, attached);
    if (readerViewportPublicationPending || readerStateDisposed) return;
    readerViewportPublicationPending = true;
    // Attachment happens while building content. Refresh input after the tree
    // has installed the final owner. Replacing callbacks may detach and attach
    // the same viewport in one frame without changing the shell's input.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      readerViewportPublicationPending = false;
      if (readerStateDisposed || !mounted) return;
      final current = imageViewController;
      if (identical(readerPublishedViewport, current)) return;
      readerPublishedViewport = current;
      updateShell();
    });
  }

  @override
  ReaderImagePickContext? readImagePickContext() {
    if (!mounted ||
        readerStateDisposed ||
        readerSessionFrozen ||
        readerSession.isHeld) {
      return null;
    }
    final viewport = imageViewController;
    final target = readerActionImage;
    final currentImages = target?.images ?? images;
    if (viewport == null || currentImages == null) return null;
    return ReaderImagePickContext(
      viewport: viewport,
      images: currentImages,
      chapter: target?.chapter ?? chapter,
      centeredIndex: target?.index,
    );
  }

  @override
  /// Caller-owned copy of the decoded page nearest the screen center, for
  /// the upscaling preview. Null when no page has been decoded yet.
  Future<ui.Image?> snapshotCurrentPageImage() async {
    if (!mounted ||
        readerStateDisposed ||
        readerSessionFrozen ||
        readerSession.isHeld) {
      return null;
    }
    final viewport = imageViewController;
    if (viewport == null) return null;
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return null;
    final center = box.localToGlobal(box.size.center(Offset.zero));
    try {
      final bytes = await viewport.getImageByOffset(center);
      if (bytes == null) return null;
      return await decodeImageFromList(bytes);
    } catch (_) {
      return null;
    }
  }

  @override
  /// Translates whatever image sits under the screen center: gallery resolves
  /// the current page (a spread resolves its centered half), continuous
  /// resolves the centered image. Runs on its own page so reader gestures
  /// keep working; the flag only guards double taps on the action itself.
  Future<void> translateCurrentPage(BuildContext navContext) async {
    if (!mounted ||
        readerStateDisposed ||
        readerSessionFrozen ||
        readerSession.isHeld ||
        readerTranslatingPage) {
      return;
    }
    final viewport = imageViewController;
    if (viewport == null) {
      navContext.showMessage(message: 'No Image'.tl);
      return;
    }
    readerTranslatingPage = true;
    Uint8List? bytes;
    try {
      final box = context.findRenderObject() as RenderBox?;
      final center = box == null
          ? Offset.zero
          : box.localToGlobal(box.size.center(Offset.zero));
      bytes = await viewport.getImageByOffset(center);
    } catch (_) {
      bytes = null;
    } finally {
      readerTranslatingPage = false;
    }
    if (!mounted || readerStateDisposed || !navContext.mounted) return;
    if (bytes == null) {
      navContext.showMessage(message: 'No Image'.tl);
      return;
    }
    final target = preferences.translationTargetLanguage;
    final label = 'P$page';
    navContext.to(
      () => PageTranslationPage(
        imageBytes: bytes!,
        targetLang: target,
        pageLabel: label,
      ),
    );
  }

  @override
  bool toggleAutomaticReading() {
    if (!mounted ||
        readerStateDisposed ||
        readerSessionFrozen ||
        readerSession.isHeld) {
      return false;
    }
    autoReading.toggle();
    return autoReading.isActive;
  }

  @override
  VoidCallback acquireAutomaticReadingPause() {
    if (!mounted || readerStateDisposed || readerSessionFrozen) return () {};
    final original = autoReading;
    final reason = Object();
    original.pause(reason, true);
    var released = false;
    return () {
      if (released) return;
      released = true;
      if (!readerStateDisposed) original.pause(reason, false);
    };
  }

  @override
  ReaderProgressRequest createProgressRequest() {
    final content = controller.content;
    final route = ModalRoute.of(context);
    final viewport = imageViewController;
    final comic = cid, comicType = type, ep = chapter, currentMode = mode;
    final chapters = widget.chapters;
    final ids = chapters?.ids.toList(growable: false);
    final titles = chapters?.titles.toList(growable: false);
    final source = ComicSource.find(comicType.sourceKey);
    final layout = pageLayout;
    final count =
        !content.isLoading &&
            content.error == null &&
            content.images?.isNotEmpty == true
        ? layout.pageCount(content.images!.length)
        : 0;
    return ReaderProgressRequest(
      identity: ReaderInputTarget(
        (
          content,
          viewport,
          comic,
          comicType,
          source,
          chapters,
          ep,
          currentMode,
          count,
          layout.imagesPerPage,
          layout.singleImageOnFirstPage,
        ),
        ids,
        titles,
      ),
      page: page,
      maxPage: count,
      chapter: ep,
      maxChapter: maxChapter,
      reversed:
          currentMode == ReaderMode.galleryRightToLeft ||
          currentMode == ReaderMode.continuousRightToLeft,
      isCurrent: () {
        if (!mounted ||
            readerStateDisposed ||
            readerSessionFrozen ||
            readerSession.isHeld ||
            !(route?.isCurrent ?? true) ||
            controller.isDisposed ||
            !identical(controller.content, content) ||
            content.isLoading ||
            viewport == null ||
            !identical(imageViewController, viewport) ||
            cid != comic ||
            type != comicType ||
            chapter != ep ||
            mode != currentMode) {
          return false;
        }
        final currentLayout = pageLayout;
        return currentLayout.pageCount(images?.length) == count &&
            currentLayout.sameScreensAs(layout) &&
            identical(widget.chapters, chapters) &&
            identical(ComicSource.find(comicType.sourceKey), source) &&
            listEquals(chapters?.ids.toList(growable: false), ids) &&
            listEquals(chapters?.titles.toList(growable: false), titles);
      },
      toPage: toPage,
      toChapter: toChapter,
    );
  }

  @override
  ReaderGestureRequest? createGestureRequest() {
    if (!mounted ||
        readerStateDisposed ||
        readerSessionFrozen ||
        readerSession.isHeld) {
      return null;
    }
    final content = controller.content, viewport = imageViewController;
    final viewportSize = size;
    final route = ModalRoute.of(context);
    final comic = cid,
        comicType = type,
        ep = chapter,
        imagePage = page,
        currentMode = mode;
    final source = ComicSource.find(comicType.sourceKey);
    final sources = ComicSourceManager.current;
    final chapters = widget.chapters;
    final ids = chapters?.ids.toList(growable: false);
    final titles = chapters?.titles.toList(growable: false);
    final settings = preferences;
    final layout = pageLayout;
    final bookTitle = widget.name;
    bool targetCurrent() =>
        mounted &&
        !readerStateDisposed &&
        !readerSessionFrozen &&
        !readerSession.isHeld &&
        !controller.isDisposed &&
        identical(controller.content, content) &&
        identical(imageViewController, viewport) &&
        cid == comic &&
        type == comicType &&
        chapter == ep &&
        page == imagePage &&
        size == viewportSize &&
        mode == currentMode &&
        identical(ComicSource.find(comicType.sourceKey), source) &&
        (sources == null || identical(ComicSourceManager.current, sources)) &&
        listEquals(widget.chapters?.ids.toList(growable: false), ids) &&
        listEquals(widget.chapters?.titles.toList(growable: false), titles) &&
        pageLayout.sameScreensAs(layout) &&
        preferences.enableDoubleTapToZoom == settings.enableDoubleTapToZoom &&
        preferences.enableTapToTurnPages == settings.enableTapToTurnPages &&
        preferences.reverseTapToTurnPages == settings.reverseTapToTurnPages &&
        preferences.tapZoneGrid == settings.tapZoneGrid &&
        preferences.longPressAction == settings.longPressAction &&
        preferences.imageMenuHaptics == settings.imageMenuHaptics;
    bool current() => targetCurrent() && (route?.isCurrent ?? true);
    void turn(bool forward) {
      if (current() && viewport != null && !content.isLoading) {
        controller.turnPage(forward);
      }
    }

    return ReaderGestureRequest(
      identity: ReaderInputTarget(
        (
          content,
          viewport,
          source,
          comic,
          comicType,
          ep,
          imagePage,
          viewportSize,
          currentMode,
          layout.imagesPerPage,
          layout.singleImageOnFirstPage,
          settings.enableDoubleTapToZoom,
          settings.enableTapToTurnPages,
          settings.reverseTapToTurnPages,
          settings.tapZoneGrid,
          settings.longPressAction,
          settings.imageMenuHaptics,
        ),
        ids,
        titles,
      ),
      isCurrent: current,
      isTargetCurrent: targetCurrent,
      targetChanges: Listenable.merge([sources, readerTargetValidity]),
      viewport: viewport,
      imageSelection: (image) {
        final address = image.address;
        final imageChapter = ids == null
            ? (address.chapterId == '0' ? 1 : 0)
            : ids.indexOf(address.chapterId) + 1;
        if (!targetCurrent() ||
            imageChapter < 1 ||
            image.imageNumber < 1 ||
            address.comicId != comic ||
            address.sourceKey != source?.key) {
          return null;
        }
        return ReaderImageSelection(
          imageKey: address.imageKey,
          sourceKey: address.sourceKey,
          coverSourceKey: comicType.sourceKey,
          comicId: comic,
          chapterId: address.chapterId,
          title: bookTitle,
          chapter: imageChapter,
          imageNumber: image.imageNumber,
        );
      },
      preferences: settings,
      vertical: currentMode.isTopToBottom,
      reversed:
          currentMode == ReaderMode.galleryRightToLeft ||
          currentMode == ReaderMode.continuousRightToLeft,
      onCommentsPage: isOnChapterCommentsPage,
      canUseImage: !content.isLoading && viewport != null,
      turnPage: turn,
      turnWheel: (forward) {
        if (!current() ||
            viewport == null ||
            content.isLoading ||
            !currentMode.isGallery) {
          return;
        }
        if (!toPage(imagePage + (forward ? 1 : -1)) && current()) {
          if (forward && !isLastChapterOfGroup) toNextChapter();
          if (!forward && !isFirstChapterOfGroup) {
            toPrevChapter(toLastPage: true);
          }
        }
      },
      toggleAutomaticReading: () {
        if (current()) toggleAutomaticReading();
      },
      stopAutomaticReading: () {
        if (current()) autoReading.stop();
      },
      acquirePause: () => current() ? acquireAutomaticReadingPause() : () {},
      fullscreen: () {
        if (current()) fullscreen();
      },
      exit: () => current() ? requestExit() : Future.value(),
    );
  }
}

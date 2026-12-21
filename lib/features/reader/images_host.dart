import 'dart:async';

import 'package:flutter/material.dart';
import 'package:venera_unified/components/loading.dart';
import 'images.dart';
import 'chapter_request.dart';
import 'reader_viewport.dart';
import 'package:venera_unified/features/reader/reader_page.dart';
import 'package:venera_unified/features/reader/reader_controller.dart';
import 'package:venera_unified/features/comic_source/comic_source.dart';
import 'package:venera_unified/features/reader/chapter_comments.dart';
import 'package:venera_unified/foundation/appdata.dart';
import 'package:venera_unified/foundation/tv_reader_policy.dart';
import 'package:venera_unified/foundation/wide_page_split.dart';
import 'image_read.dart';
import 'preparation_frame.dart';

import 'gallery_view.dart';
import 'gallery_data.dart';
import 'eink_ripple.dart';
import 'continuous_data.dart';
import 'page_margin.dart';
import 'package:venera_unified/foundation/log.dart';
import 'package:venera_unified/foundation/context.dart';
import 'package:venera_unified/foundation/translations.dart';
import 'package:venera_unified/network/request_scope.dart';
import 'continuous_view.dart';

/// How the page content moves when a gallery turns [forward]; null outside
/// gallery modes. Lives here (not in eink_ripple.dart) because it reads
/// [ReaderMode]: eink_ripple.dart must stay import-light to keep the
/// architecture gate's business graph acyclic.
RippleSweep? galleryRippleSweep(ReaderMode mode, {required bool forward}) {
  final sweep = switch (mode) {
    ReaderMode.galleryLeftToRight => RippleSweep.leftward,
    ReaderMode.galleryRightToLeft => RippleSweep.rightward,
    ReaderMode.galleryTopToBottom => RippleSweep.upward,
    _ => null,
  };
  return forward ? sweep : sweep?.opposite;
}

/// Application composition for reader content, view inputs and shell actions.
class ReaderImagesHost extends StatelessWidget {
  const ReaderImagesHost({super.key, required this.reader});
  final ReaderState reader;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([ComicSourceManager.current]),
    builder: (context, _) => _buildImages(context),
  );

  Widget _buildImages(BuildContext context) {
    final chapters = reader.createChapterRequest();
    final chapter = reader.chapter;
    final shell = context.readerScaffold;
    bool current() => context.mounted && chapters.isCurrent();
    return ReaderImages(
      key: ValueKey(chapters.identity),
      imageWork: reader.imageWork,
      controller: reader.controller,
      beforeLoad: (scope) async {
        if (!current()) scope.cancel();
        scope.check();
        await reader.prepareLocalPageOrder(
          () => scope.isCancelled || !current(),
        );
        if (!current()) scope.cancel();
        scope.check();
      },
      loadImages: (scope) => chapters.load(chapter, scope),
      prepareMode: () async {
        if (!current()) throw const RequestCancelled();
        await reader.prepareReadingMode();
        if (!current()) throw const RequestCancelled();
      },
      onLoading: reader.onReaderContentLoading,
      onCommitted: () {
        if (!current()) return;
        if (reader.jumpToLastPageOnLoad) {
          reader.controller.restorePage(reader.maxPage);
          reader.controller.setJumpToLastPage(false);
        }
      },
      onReady: () {
        if (!current()) return;
        reader.updateHistory();
        reader.onReaderContentReady();
      },
      onSettled: () {
        if (!current()) return;
        if (reader.controller.content.error != null ||
            reader.images?.isEmpty == true) {
          reader.autoReading.stop();
        }
        reader.updateShell();
      },
      loadingBuilder: (context) => ReaderPreparationFrame(
        title: reader.widget.name,
        onBack: () => unawaited(reader.requestExit()),
      ),
      errorBuilder: (context, error, retry) => GestureDetector(
        onTap: () {
          if (current() && shell.mounted && chapters.canInteract()) {
            shell.openOrClose();
          }
        },
        child: ReaderPreparationFrame(
          title: reader.widget.name,
          onBack: () => unawaited(reader.requestExit()),
          child: NetworkError(
            message: error.tl,
            retry: retry,
            withAppbar: false,
          ),
        ),
      ),
      contentBuilder: (context, content) =>
          _buildContent(context, content, chapters),
    );
  }

  Widget _buildContent(
    BuildContext context,
    ReaderContentState content,
    ReaderChapterRequest chapters,
  ) {
    final chapterNavigation = reader.createChapterNavigationRequest(content);
    final shell = context.readerScaffold;
    final mode = reader.mode;
    ReaderImageViewController? originalViewport;
    void viewportChanged(ReaderImageViewController viewport, bool attached) {
      if (attached) originalViewport = viewport;
      reader.onViewportChanged(viewport, attached);
    }

    bool current() => context.mounted && shell.mounted && chapters.isCurrent();
    bool canAct() =>
        current() &&
        chapters.canInteract() &&
        reader.mode == mode &&
        originalViewport != null &&
        identical(reader.imageViewController, originalViewport);
    void collect() {
      if (canAct() &&
          (!mode.isGallery || identical(reader.controller.content, content))) {
        shell.addImageFavorite();
      }
    }

    if (reader.mode.isGallery) {
      var showComments = reader.preferences.showChapterComments == true;
      var showCommentsAtEnd =
          reader.preferences.showChapterCommentsAtEnd == true;
      final preferences = reader.preferences;
      final source = reader.type.comicSource;
      final comments = reader.createChapterCommentsRequest();
      final marginFraction = pageMarginFraction(
        enabled: preferences.readerPageMarginEnabled,
        percent: preferences.readerPageMarginPercent,
      );
      return ReaderGalleryView(
        imageWork: reader.imageWork,
        key: Key(
          '${reader.mode.key}_${reader.imagesPerPage}_${showComments}_$showCommentsAtEnd',
        ),
        data: ReaderGalleryData(
          content: content,
          layout: reader.pageLayout,
          vertical: reader.mode == ReaderMode.galleryTopToBottom,
          reverse: reader.mode == ReaderMode.galleryRightToLeft,
          commentsAtEnd: reader.totalPages > reader.maxPage,
          firstChapter: reader.isFirstChapterOfGroup,
          lastChapter: reader.isLastChapterOfGroup,
          preloadCount: appdata.settings.globalReaderSettings.preloadImageCount,
          decodePixelBudget: appdata.settings.tvLowMemoryEnabled
              ? TvReaderPolicy.decodePixels
              : null,
          doubleTapCollect:
              appdata.settings.globalReaderSettings.quickCollectImage ==
              'DoubleTap',
          centerLongPressZoom: preferences.longPressZoomPosition == 'center',
          pageAnimation: preferences.enablePageAnimation,
          sourceKey: source?.key,
          comicId: reader.cid,
          chapterId: reader.eid,
          showImageDimensions: preferences.showImageDimensions,
          observeImageReadiness: preferences.autoReadingSkipUnavailableImages,
          pageMargin: resolveGalleryPageMargin(
            fraction: marginFraction,
            viewport: reader.size,
          ),
        ),
        navigation: reader.controller,
        onViewportChanged: viewportChanged,
        onReady: () => reader.chapterNavigation.report(chapterNavigation, 0),
        onPageReported: (comments, refreshEInk, forward) {
          if (!canAct() || !identical(reader.controller.content, content)) {
            return;
          }
          reader.updateShell();
          if (comments && shell.isOpen) shell.openOrClose();
          if (refreshEInk) {
            shell.requestPageTurnFlash();
            final flashed = shell.requestEInkRefresh();
            final sweep = galleryRippleSweep(reader.mode, forward: forward);
            if (sweep != null) {
              shell.requestEInkRipple(sweep, flashed: flashed);
            }
          }
        },
        onChapterChanged: () {
          if (canAct()) shell.requestEInkRefresh();
        },
        onCollectImage: collect,
        onWideImage: reader.noteWideImage,
        onRegroup: () {
          if (!identical(reader.controller.content, content)) return null;
          final newPage = reader.regroupGallery();
          if (newPage == null) return null;
          reader.page = newPage;
          reader.update();
          return newPage;
        },
        readerSize: () => reader.size,
        readImage: readReaderImageBytes,
        commentsBuilder: comments == null
            ? null
            : (_) => EmbeddedChapterCommentsPage(
                request: comments,
                work: reader.imageWork,
                onExit: reader.requestExit,
              ),
      );
    } else {
      final preferences = reader.preferences;
      final marginFraction = pageMarginFraction(
        enabled: preferences.readerPageMarginEnabled,
        percent: preferences.readerPageMarginPercent,
      );
      var splitWideImages = preferences.splitDualPage == true;
      var invertSplit = preferences.splitDualPageInvert == true;
      final widePageSplit = reader.mode == ReaderMode.continuousTopToBottom
          ? WidePageSplit.fromSetting(preferences.splitWidePages)
          : WidePageSplit.off;
      if (widePageSplit != WidePageSplit.off) {
        splitWideImages = true;
        invertSplit = widePageSplit == WidePageSplit.leftFirst;
      }
      return ReaderContinuousView(
        imageWork: reader.imageWork,
        key: Key(reader.mode.key),
        data: ReaderContinuousData(
          vertical: reader.mode.isTopToBottom,
          reverse: reader.mode == ReaderMode.continuousRightToLeft,
          crossChapter: reader.mode.isWaterfall,
          firstChapter: reader.isFirstChapterOfGroup,
          lastChapter: reader.isLastChapterOfGroup,
          maxChapter: reader.maxChapter,
          preloadCount: appdata.settings.globalReaderSettings.preloadImageCount,
          decodePixelBudget: appdata.settings.tvLowMemoryEnabled
              ? TvReaderPolicy.decodePixels
              : null,
          splitWideImages: splitWideImages,
          invertSplit: invertSplit,
          scrollSpeed: preferences.readerScrollSpeed,
          limitImageWidth: preferences.limitImageWidth == true,
          sideMargin: preferences.readerSideMargin,
          cropWhiteBorders: preferences.cropWhiteBorders,
          borderCrop: preferences.borderCrop,
          showChapterDividers: preferences.showChapterDividers,
          pageMargin: marginFraction,
          showImageDimensions: preferences.showImageDimensions,
          doubleTapCollect:
              appdata.settings.globalReaderSettings.quickCollectImage ==
              'DoubleTap',
          centerLongPressZoom: preferences.longPressZoomPosition == 'center',
          sourceKey: reader.type.comicSource?.key,
          comicId: reader.cid,
        ),
        navigation: reader.controller,
        loadChapter: chapters.load,
        chapterId: chapters.chapterId,
        chapterTitle: (chapter) =>
            chapters.chapterTitle(chapter) ?? '${'Chapter'.tl} $chapter',
        onViewportChanged: viewportChanged,
        onUpdate: () {
          if (current()) reader.updateShell();
        },
        onFloatingButton: (value) =>
            reader.chapterNavigation.report(chapterNavigation, value),
        onCollectImage: collect,
        onActiveChapterChanged: () {
          if (current()) reader.detectLayout();
        },
        onContentLoading: (loading) {
          if (!current()) return;
          if (loading) {
            reader.onReaderContentLoading();
          } else {
            reader.onReaderContentReady();
          }
        },
        onPreviousError: (error, stack) => Log.error(
          'Reader',
          'Failed to load previous chapter: $error',
          stack,
        ),
        onNavigationError: (chapter, error, stack) {
          Log.error('Reader', 'Failed to load chapter $chapter: $error', stack);
          if (canAct()) context.showMessage(message: error.toString().tl);
        },
        readerSize: () => reader.size,
        readImage: readReaderImageBytes,
      );
    }
  }
}

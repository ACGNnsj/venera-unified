// ignore_for_file: deprecated_member_use

import 'package:flutter/material.dart';
import 'package:venera_unified/features/comic_source/comic_source.dart';
import 'package:venera_unified/features/local_comics/local_comics.dart';

import 'package:venera_unified/features/reader/reader_viewport.dart';
import 'package:venera_unified/features/reader/chapter_menu.dart';

import 'package:venera_unified/features/reader/history_progress.dart';
import 'package:venera_unified/features/reader/scaffold.dart';

import 'shell_host.dart';

import 'package:venera_unified/foundation/comic_type.dart';
import 'reader_page_types.dart';
import 'reader_page_state.dart';
import 'reader_page_state_helpers.dart';
import 'reader_page_contract.dart';

mixin ReaderPageNavigation<S extends ReaderStateHost>
    on
        ReaderStateFields<S>,
        ReaderStateHelpers<S>,
        WidgetsBindingObserver,
        ReaderStateContract<S> {
  @override
  int get page => controller.state.page;

  @override
  set page(int value) => controller.setPage(value);

  @override
  int get chapter => controller.state.chapter;

  @override
  bool get jumpToLastPageOnLoad => controller.state.jumpToLastPageOnLoad;

  @override
  ReaderImageViewController? get imageViewController => viewportBinding.current;

  @override
  void setPage(int page) => controller.reportPage(page);

  @override
  void resetPageAnimation() => controller.resetAnimation();

  @override
  bool get isPageAnimating => controller.state.isAnimating;

  @override
  bool toPage(int page, {bool animated = true}) =>
      controller.toPage(page, animated: animated);

  @override
  bool toNextPage() => readerTurnPage(true);

  @override
  bool toPrevPage() => readerTurnPage(false);

  @override
  /// Consecutive turns chain from the in-flight target, not the settled page,
  /// so rapid volume-key presses advance instead of re-requesting one step.
  bool toChapter(int chapter, {bool toLastPage = false}) =>
      controller.toChapter(chapter, toLastPage: toLastPage);

  @override
  bool toNextChapter() => toChapter(chapter + 1);

  @override
  bool toPrevChapter({bool toLastPage = false}) =>
      toChapter(chapter - 1, toLastPage: toLastPage);

  @override
  ReaderChapterMenuRequest? createChapterMenu() {
    final chapters = widget.chapters;
    if (chapters == null || readerSessionFrozen || controller.isDisposed) {
      return null;
    }
    final comic = cid, comicType = type;
    final source = ComicSource.find(comicType.sourceKey);
    final data = ReaderChapterMenuData(
      chapters,
      currentChapter: chapter,
      downloaded:
          LocalManager().find(comic, comicType)?.downloadedChapters ?? const [],
      read: history?.readEpisode ?? const [],
    );
    return ReaderChapterMenuRequest(
      data: data,
      isCurrent: () =>
          mounted &&
          !readerSessionFrozen &&
          !controller.isDisposed &&
          cid == comic &&
          type == comicType &&
          identical(widget.chapters, chapters) &&
          identical(ComicSource.find(comicType.sourceKey), source) &&
          data.matches(chapters),
      select: toChapter,
    );
  }

  @override
  void update() {
    if (!readerStateDisposed) readerTargetValidity.value++;
    if (readerSessionClosing != null || readerSessionFrozen) return;
    readerUpdateScreenAwake();
    readerCancelOutdatedLayout();
    if (mounted) setState(() {});
  }

  @override
  /// The maximum page number for images only (excluding chapter comments page).
  /// This is used for display purposes and history recording.
  int get maxPage => pageLayout.pageCount(images?.length);

  @override
  /// Total pages including chapter comments page (used for internal page control).
  int get totalPages {
    var pages = maxPage;
    if (readerShouldShowChapterCommentsAtEnd) pages++;
    return pages;
  }

  @override
  /// Whether the current page is the chapter comments page.
  bool get isOnChapterCommentsPage {
    return readerShouldShowChapterCommentsAtEnd && page > maxPage;
  }

  @override
  ComicType get type => widget.type;

  @override
  String get cid => widget.cid;

  @override
  String get eid => widget.chapters?.ids.elementAtOrNull(chapter - 1) ?? '0';

  @override
  List<String>? get images => controller.content.images;

  @override
  bool get isPortrait =>
      MediaQuery.of(context).orientation == Orientation.portrait;

  @override
  /// Wired by [ReaderShellHost]; see [ReaderScaffold.onScaffoldChanged].
  void setScaffoldState(ReaderScaffoldState? state) =>
      readerScaffoldState = state;

  @override
  int get maxChapter => widget.chapters?.length ?? 1;

  @override
  void onPageChanged() {
    updateHistory();
    if (!readerStateDisposed) readerTargetValidity.value++;
  }

  @override
  void updateHistory() {
    // Initial layout and orientation can update the viewport before images
    // arrive. Keep the saved image index intact until loading/migration ends.
    if (readerSessionFrozen || isLoading || images == null) return;
    if (history != null) {
      applyReaderHistoryProgress(
        history: history!,
        page: page,
        imageCount: images!.length,
        chapter: chapter,
        chapters: widget.chapters,
        layout: pageLayout,
        time: DateTime.now(),
      );
      readerSession.scheduleProgress();
      // A content/animation completion can arrive after the reader's own exit
      // task returned while another owner is still preparing. Register the
      // fresh drain so the window joins it before proceeding or restoring UI.
      if (readerWindowSessionHold != null) {
        readerExitFrame?.trackExitTask(readerPrepareWindowSession());
      }
    }
  }

  @override
  bool get isFirstChapterOfGroup => widget.chapters?.isGrouped == true
      ? widget.chapters!.positionAt(chapter).isFirstInGroup
      : chapter == 1;

  @override
  bool get isLastChapterOfGroup => widget.chapters?.isGrouped == true
      ? widget.chapters!.positionAt(chapter).isLastInGroup
      : chapter == maxChapter;
}

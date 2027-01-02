// ignore_for_file: deprecated_member_use
import 'package:venera_unified/features/history/history_scope.dart';

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:venera_unified/features/comic_source/comic_source.dart';
import 'package:venera_unified/features/history/history.dart';
import 'package:venera_unified/features/local_comics/local_comics.dart';
import 'package:venera_unified/foundation/image_work.dart';
import 'package:venera_unified/foundation/image_provider/reader_image.dart';
import 'package:venera_unified/features/reader/display_image_provider.dart';
import 'package:venera_unified/features/reader/border_crop_dialog.dart';

import 'package:venera_unified/features/reader/reader_controller.dart';

import 'chapter_loader.dart';
import 'chapter_request.dart';

import 'package:venera_unified/features/reader/image_favorite_controller.dart';
import 'package:venera_unified/features/reader/image_export.dart';
import 'package:venera_unified/features/reader/settings_effects.dart';
import 'package:venera_unified/features/reader/comments_controller.dart';
import 'package:venera_unified/features/reader/chapter_navigation.dart';

import 'package:venera_unified/foundation/app_profile.dart';
import 'package:venera_unified/foundation/reader_preferences.dart';
import 'package:venera_unified/foundation/comic_type.dart';

import 'reader_page_types.dart';
import 'reader_page_state.dart';
import 'reader_page_state_helpers.dart';
import 'reader_page_contract.dart';

mixin ReaderPageRequests<S extends ReaderStateHost>
    on
        ReaderStateFields<S>,
        ReaderStateHelpers<S>,
        WidgetsBindingObserver,
        ReaderStateContract<S> {
  @override
  ReaderChapterCommentsRequest? createChapterCommentsRequest() {
    if (readerSessionFrozen ||
        controller.isDisposed ||
        !readerActivePreferences.read(ReaderPreferences.showChapterComments)) {
      return null;
    }
    final chapters = widget.chapters;
    if (chapters == null) return null;
    final comic = cid, comicType = type, ep = chapter, chapterId = eid;
    final sourceKey = comicType.sourceKey;
    final source = ComicSource.find(sourceKey);
    final load = source?.chapterCommentsLoader;
    if (source == null || load == null || ep < 1 || ep > chapters.length) {
      return null;
    }
    final ids = chapters.ids.toList(growable: false);
    final titles = chapters.titles.toList(growable: false);
    final send = source.sendChapterCommentFunc,
        like = source.likeCommentFunc,
        vote = source.voteCommentFunc;
    final capabilities = source.commentCapabilities;
    final accountRevision = source.accountRevision;
    final sources = ComicSourceManager.current;
    final comicTitle = widget.name;
    bool current() =>
        mounted &&
        !readerStateDisposed &&
        !readerSessionFrozen &&
        !controller.isDisposed &&
        preferences.showChapterComments &&
        cid == comic &&
        type == comicType &&
        chapter == ep &&
        eid == chapterId &&
        widget.name == comicTitle &&
        identical(widget.chapters, chapters) &&
        identical(ComicSource.find(sourceKey), source) &&
        source.accountRevision == accountRevision &&
        (sources == null || identical(ComicSourceManager.current, sources)) &&
        listEquals(chapters.ids.toList(growable: false), ids) &&
        listEquals(chapters.titles.toList(growable: false), titles);
    return ReaderChapterCommentsRequest(
      identity: (
        this,
        source,
        comic,
        chapterId,
        ep,
        widget.name,
        titles[ep - 1],
        accountRevision,
      ),
      sourceKey: sourceKey,
      comicTitle: widget.name,
      chapterTitle: titles[ep - 1],
      isCurrent: current,
      observeValidity: (listener) => current()
          ? readerObserveCommentsValidity(listener, sources, current)
          : () {},
      load: (page, reply) => load(comic, chapterId, page, reply),
      send: send == null
          ? null
          : (text, reply) => send(comic, chapterId, text, reply),
      spoiler: capabilities?.spoiler,
      sendWithOptions: capabilities?.sendChapter == null
          ? null
          : (text, reply, options) => capabilities!.sendChapter!(
              comic,
              chapterId,
              text,
              reply,
              options,
            ),
      act: capabilities?.actChapter == null
          ? null
          : (id, action) =>
                capabilities!.actChapter!(comic, chapterId, id, action),
      like: like == null
          ? null
          : (id, liked) => like(comic, chapterId, id, liked),
      vote: vote == null
          ? null
          : (id, up, cancel) => vote(comic, chapterId, id, up, cancel),
    );
  }

  @override
  ReaderSettingsRequest? createSettingsRequest() {
    if (readerSessionFrozen || controller.isDisposed) return null;
    final comic = cid, comicType = type;
    final sourceKey = comicType.sourceKey;
    final source = ComicSource.find(sourceKey);
    ReaderCropPreview? cropPreview;
    final contentImages = controller.content.images;
    if (!readerSessionFrozen &&
        !controller.content.isLoading &&
        contentImages != null &&
        contentImages.isNotEmpty) {
      final keys = List<String>.unmodifiable(contentImages);
      final work = imageWork;
      final chapterId = eid;
      cropPreview = (
        page: page.clamp(1, keys.length).toInt(),
        pageCount: keys.length,
        image: (number) => ReaderDisplayImageProvider(
          ReaderImageProvider(
            keys[number - 1],
            source?.key,
            comic,
            chapterId,
            number,
            enableResize: true,
            diagnostics: work.diagnostics,
            upscaleEnabled: ReaderImageProvider.currentUpscaleEnabled,
          ),
          work,
        ),
      );
    }
    return ReaderSettingsRequest(
      comicId: comic,
      sourceKey: sourceKey,
      sourceName: comicType == ComicType.local ? null : source?.name,
      isCurrent: () =>
          mounted &&
          !readerSessionFrozen &&
          !controller.isDisposed &&
          cid == comic &&
          type == comicType &&
          identical(ComicSource.find(sourceKey), source),
      currentPageImage: snapshotCurrentPageImage,
      cropPreview: cropPreview,
      isCropTargetCurrent: () =>
          mounted &&
          !readerSessionFrozen &&
          !controller.isDisposed &&
          cid == comic &&
          type == comicType,
      editManualCrop: (context, crop) =>
          showReaderBorderCropDialog(context, crop, cropPreview),
      currentMode: () => mode.key,
      isDetectingLayout: () => isDetectingLayout,
      detectLayout: () => detectLayout(force: true),
      applyReaderEffect: (effect) {
        switch (effect) {
          case ReaderSettingEffect.applyMode:
            if (AppProfile.current.isTv) setImageCacheSize();
            applyReadingMode(ReaderMode.fromKey(preferences.readerMode));
          case ReaderSettingEffect.detectLayout:
            unawaited(detectLayout());
          case ReaderSettingEffect.updateVolumeListener:
            if (preferences.enableTurnPageByVolumeKey) {
              handleVolumeEvent();
            } else {
              stopVolumeEvent();
            }
          case ReaderSettingEffect.rebuildReader:
            update();
          default:
            throw ArgumentError.value(effect, 'effect', 'Not a reader effect');
        }
      },
    );
  }

  @override
  ReaderImageExportRequest? createImageExportRequest() {
    final content = controller.content;
    final target = readerActionImage;
    final originalImages = target?.images ?? content.images;
    if (readerSessionFrozen ||
        content.isLoading ||
        originalImages == null ||
        originalImages.isEmpty ||
        isOnChapterCommentsPage) {
      return null;
    }
    final snapshot = List<String>.unmodifiable(originalImages);
    final comic = cid,
        comicType = type,
        chapterId = target?.chapterId ?? eid,
        ep = target?.chapter ?? chapter;
    final sourceKey = comicType.sourceKey;
    final source = ComicSource.find(sourceKey);
    final chapters = widget.chapters;
    final ids = chapters?.ids.toList(growable: false);
    final titles = chapters?.titles.toList(growable: false);
    return ReaderImageExportRequest(
      images: snapshot,
      sourceKey: sourceKey,
      comicId: comic,
      chapterId: chapterId,
      title: widget.name,
      chapter: ep,
      isCurrent: () =>
          mounted &&
          !readerSessionFrozen &&
          !controller.isDisposed &&
          identical(controller.content, content) &&
          cid == comic &&
          type == comicType &&
          (target != null || (chapter == ep && eid == chapterId)) &&
          identical(widget.chapters, chapters) &&
          listEquals(chapters?.ids.toList(growable: false), ids) &&
          listEquals(chapters?.titles.toList(growable: false), titles) &&
          listEquals(target?.images ?? images, snapshot) &&
          identical(ComicSource.find(sourceKey), source),
    );
  }

  @override
  ReaderImageFavoriteQuery? createImageFavoriteQuery() {
    final target = readerActionImage;
    final currentImages = target?.images ?? images;
    if (readerSessionFrozen ||
        currentImages == null ||
        currentImages.isEmpty ||
        isOnChapterCommentsPage) {
      return null;
    }
    final access = imageFavorites.capture();
    final comic = cid,
        comicType = type,
        chapterId = target?.chapterId ?? eid,
        imagePage = target == null ? page : target.index + 1;
    final layout = pageLayout;
    final currentMode = mode;
    final range = target == null
        ? layout.imageRange(imagePage, currentImages.length)
        : (target.index, target.index + 1);
    final sourcePage = range.$2 - range.$1 == 1 ? range.$1 + 1 : null;
    final source = ComicSource.find(comicType.sourceKey);
    return ReaderImageFavoriteQuery(
      key: (
        access.identity,
        comic,
        comicType,
        source,
        chapterId,
        imagePage,
        currentImages,
        currentMode,
        range,
      ),
      isCurrent: () {
        if (!mounted ||
            readerSessionFrozen ||
            !access.isCurrent ||
            !identical(HistoryScope.readImages(context), imageFavorites) ||
            cid != comic ||
            type != comicType ||
            readerActionImage != target ||
            (target == null && (eid != chapterId || page != imagePage)) ||
            mode != currentMode) {
          return false;
        }
        return pageLayout.sameScreensAs(layout) &&
            identical(target?.images ?? images, currentImages) &&
            identical(ComicSource.find(comicType.sourceKey), source);
      },
      read: () => sourcePage == null
          ? Future.value()
          : access.isCollected(
              comic,
              comicType.sourceKey,
              chapterId,
              sourcePage,
            ),
    );
  }

  @override
  ReaderImageFavoriteRequest? createImageFavoriteRequest() {
    final content = controller.content;
    final target = readerActionImage;
    final originalImages = target?.images ?? images;
    if (readerSessionFrozen ||
        originalImages == null ||
        originalImages.isEmpty) {
      return null;
    }
    final access = imageFavorites.capture();
    final comic = cid,
        comicType = type,
        chapterId = target?.chapterId ?? eid,
        ep = target?.chapter ?? chapter;
    final source = ComicSource.find(comicType.sourceKey);
    final chapters = widget.chapters;
    final ids = chapters?.ids.toList(growable: false);
    final titles = chapters?.titles.toList(growable: false);
    final snapshot = List<String>.unmodifiable(originalImages);
    final title = history?.title ?? widget.name,
        subtitle = history?.subtitle ?? '';
    final author = widget.author;
    final tags = List<String>.unmodifiable(widget.tags);
    final translatedTags = tags
        .map((tag) => tag.translateTagsToCN)
        .toList(growable: false);
    final epName = titles?.elementAtOrNull(ep - 1) ?? 'E$ep';
    bool current() =>
        mounted &&
        !readerSessionFrozen &&
        access.isCurrent &&
        identical(HistoryScope.readImages(context), imageFavorites) &&
        identical(controller.content, content) &&
        cid == comic &&
        type == comicType &&
        (target != null || (eid == chapterId && chapter == ep)) &&
        identical(target?.images ?? images, originalImages) &&
        listEquals(target?.images ?? images, snapshot) &&
        identical(widget.chapters, chapters) &&
        listEquals(chapters?.ids.toList(growable: false), ids) &&
        listEquals(chapters?.titles.toList(growable: false), titles) &&
        identical(ComicSource.find(comicType.sourceKey), source);
    return ReaderImageFavoriteRequest(
      supported: !snapshot.first.startsWith('file://'),
      isCurrent: current,
      toggle: (index, checkActive) {
        checkActive();
        if (!current() || index < 0 || index >= snapshot.length) {
          throw const ImageWorkTaskCancelled();
        }
        return access.toggle(
          ImageFavoriteInput(
            id: comic,
            sourceKey: comicType.sourceKey,
            eid: chapterId,
            ep: ep,
            epName: epName,
            title: title,
            subtitle: subtitle,
            author: author,
            tags: tags,
            translatedTags: translatedTags,
            maxPage: snapshot.length,
            page: index + 1,
            imageKey: snapshot[index],
            coverKey: snapshot.first,
            chapterIds: ids ?? const [],
            chapterTitles: titles ?? const [],
          ),
          checkActive: checkActive,
        );
      },
    );
  }

  @override
  ReaderChapterNavigationRequest? createChapterNavigationRequest(
    ReaderContentState content,
  ) {
    final chapters = widget.chapters;
    if (chapters == null || readerSessionFrozen || controller.isDisposed) {
      return null;
    }
    final comic = cid, comicType = type, ep = chapter, currentMode = mode;
    final sourceKey = comicType.sourceKey;
    final source = ComicSource.find(sourceKey);
    final ids = chapters.ids.toList(growable: false);
    final titles = chapters.titles.toList(growable: false);
    final supported = !currentMode.isGallery && !currentMode.isWaterfall;
    return ReaderChapterNavigationRequest(
      identity: (
        this,
        content,
        chapters,
        source,
        comic,
        comicType,
        ep,
        currentMode,
      ),
      isCurrent: () =>
          mounted &&
          !readerStateDisposed &&
          !readerSessionFrozen &&
          !readerSession.isHeld &&
          !controller.isDisposed &&
          identical(controller.content, content) &&
          !content.isLoading &&
          cid == comic &&
          type == comicType &&
          chapter == ep &&
          mode == currentMode &&
          type.sourceKey == sourceKey &&
          identical(widget.chapters, chapters) &&
          identical(ComicSource.find(sourceKey), source) &&
          listEquals(chapters.ids.toList(growable: false), ids) &&
          listEquals(chapters.titles.toList(growable: false), titles),
      canPrevious: supported && !isFirstChapterOfGroup,
      canNext: supported && !isLastChapterOfGroup,
      reversed: currentMode == ReaderMode.continuousRightToLeft,
      select: (direction) => controller.toChapter(ep + direction),
    );
  }

  @override
  ReaderChapterRequest createChapterRequest() {
    final comic = cid, comicType = type, chapters = widget.chapters;
    final source = comicType == ComicType.local
        ? null
        : ComicSource.find(comicType.sourceKey);
    final sources = comicType == ComicType.local
        ? null
        : ComicSourceManager.current;
    final local = LocalManager();
    final ids = chapters?.ids.toList(growable: false);
    final titles = chapters?.titles.toList(growable: false);
    final route = ModalRoute.of(context);
    bool current() =>
        mounted &&
        !readerStateDisposed &&
        !readerSessionFrozen &&
        !controller.isDisposed &&
        cid == comic &&
        type == comicType &&
        identical(widget.chapters, chapters) &&
        identical(LocalManager(), local) &&
        (comicType == ComicType.local ||
            (identical(ComicSource.find(comicType.sourceKey), source) &&
                identical(ComicSourceManager.current, sources))) &&
        listEquals(chapters?.ids.toList(growable: false), ids);
    return ReaderChapterRequest(
      identity: ReaderInputTarget(
        (this, comic, comicType, chapters, source, sources, local),
        ids,
        null,
      ),
      chapters: chapters,
      isCurrent: current,
      canInteract: () =>
          current() &&
          !readerSession.isHeld &&
          (route?.isCurrent ?? true) &&
          listEquals(chapters?.titles.toList(growable: false), titles),
      load: (chapter, snapshot, scope) => loadReaderChapterImages(
        comicId: comic,
        type: comicType,
        chapter: chapter,
        chapters: snapshot,
        scope: scope,
        onOnlineFallback: () {
          if (current()) onLocalChapterRecoveredOnline();
        },
      ),
    );
  }
}

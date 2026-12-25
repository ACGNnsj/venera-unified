// ignore_for_file: deprecated_member_use

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:venera_unified/features/comic_source/comic_source.dart';
import 'package:venera_unified/features/history/history.dart';
import 'package:venera_unified/features/reader/layout_detection.dart';
import 'package:venera_unified/foundation/gallery_layout.dart';
import 'package:venera_unified/foundation/image_work.dart';

import 'package:venera_unified/features/reader/page_layout.dart';

import 'package:venera_unified/foundation/appdata.dart';
import 'package:venera_unified/foundation/reader_preferences.dart';
import 'package:venera_unified/foundation/reader_preference_store.dart';
import 'package:venera_unified/foundation/comic_type.dart';

/// Value identity for captured progress and gesture targets, including mutable chapter maps.
class ReaderInputTarget {
  const ReaderInputTarget(this.key, this.ids, this.titles);
  final Object key;
  final List<String>? ids, titles;

  @override
  bool operator ==(Object other) =>
      other is ReaderInputTarget &&
      other.key == key &&
      listEquals(ids, other.ids) &&
      listEquals(titles, other.titles);

  @override
  int get hashCode => Object.hash(
    key,
    Object.hashAll(ids ?? const []),
    Object.hashAll(titles ?? const []),
  );
}

abstract mixin class ReaderImagePerPageHandler {
  late int _lastImagesPerPage;

  late bool _lastOrientation;

  bool get isPortrait;

  int get page;

  set page(int value);

  ReaderMode get mode;

  String get cid;

  ComicType get type;

  /// Images used to bound page remapping
  List<String>? get images;

  void initImagesPerPage(int initialPage) {
    _lastImagesPerPage = imagesPerPage;
    _lastOrientation = isPortrait;
    if (imagesPerPage != 1) page = pageLayout.pageForImage(initialPage);
  }

  /// Zero-based indices of the landscape images found for this chapter. They
  /// stand alone on their screen, so the page count and ranges depend on them.
  final _wideImages = <int>{};

  /// The chapter [_wideImages] describe. A new chapter starts over.
  List<String>? _wideImagesChapter;

  /// A grouping computed when a landscape image turned up under the reader,
  /// keeping the screen being read where it is; see [regroupGallery].
  GalleryLayout? _regroupedLayout;

  void _syncWideImages() {
    final current = images;
    if (!identical(_wideImagesChapter, current)) {
      _wideImagesChapter = current;
      _wideImages.clear();
      _regroupedLayout = null;
    }
  }

  /// A snapshot of the landscape images, safe to keep in a stored layout.
  Set<int> get _wideImageSnapshot =>
      _wideImages.isEmpty ? const {} : Set.unmodifiable(_wideImages);

  ReaderPageLayout get pageLayout {
    _syncWideImages();
    final preferences = readerActivePreferences;
    final perPage = _readImagesPerPage(preferences);
    final singleFirst = preferences.read(
      ReaderPreferences.showSingleImageOnFirstPage,
    );
    final regrouped = _regroupedLayout;
    final imageCount = images?.length ?? 0;
    final validRegrouped =
        regrouped != null &&
        regrouped.imagesPerScreen == perPage &&
        regrouped.singleFirst == singleFirst &&
        regrouped.imageCount == imageCount;
    return ReaderPageLayout(
      imagesPerPage: perPage,
      singleImageOnFirstPage: singleFirst,
      wideImages: _wideImageSnapshot,
      grouping: validRegrouped ? regrouped : null,
    );
  }

  /// Records that image [index] (zero-based) is landscape and so must stand
  /// alone. Returns whether this is new information.
  bool noteWideImage(int index) {
    if (mode.isContinuous) return false;
    if (imagesPerPage <= 1) return false;
    final count = images?.length ?? 0;
    if (index < 0 || index >= count) return false;
    _syncWideImages();
    return _wideImages.add(index);
  }

  /// Regroups the chapter around the page being read so a landscape image
  /// found late does not move the screen under the reader. Returns the page to
  /// show, or null when the screens would not change.
  int? regroupGallery() {
    _syncWideImages();
    final count = images?.length ?? 0;
    if (count == 0 || mode.isContinuous || imagesPerPage <= 1) return null;
    final before = pageLayout.galleryLayout(count);
    final screen = page > before.screenCount ? before.screenCount + 1 : page;
    final after = before.regroupedAround(screen, _wideImages);
    final layout = ReaderPageLayout(
      imagesPerPage: imagesPerPage,
      singleImageOnFirstPage: showSingleImageOnFirstPage(),
      wideImages: _wideImageSnapshot,
      grouping: after,
    );
    if (layout.sameScreensAs(pageLayout)) return null;
    _regroupedLayout = after;
    if (page > before.screenCount) return after.screenCount + 1;
    return after.screenOf(before.imagesOf(screen).$1);
  }

  ReaderPreferenceStore get readerActivePreferences => ReaderPreferenceStore(
    settings: appdata.settings,
    comicId: cid,
    sourceKey: type.sourceKey,
  );

  bool showSingleImageOnFirstPage() => readerActivePreferences.read(
    ReaderPreferences.showSingleImageOnFirstPage,
  );

  /// The number of images displayed on one screen
  int get imagesPerPage => _readImagesPerPage(readerActivePreferences);

  int _readImagesPerPage(ReaderPreferenceStore preferences) {
    if (mode.isContinuous || appdata.settings.tvLowMemoryEnabled) return 1;
    return preferences
        .read(
          isPortrait
              ? ReaderPreferences.readerScreenPicNumberForPortrait
              : ReaderPreferences.readerScreenPicNumberForLandscape,
        )
        .toInt();
  }

  /// Check if the number of images per page has changed.
  void checkImagesPerPageChange() {
    final currentImagesPerPage = imagesPerPage;
    final currentOrientation = isPortrait;
    if (_lastImagesPerPage != currentImagesPerPage ||
        _lastOrientation != currentOrientation) {
      // A page animation can be interrupted by the platform relayout that
      // accompanies a rotation. Clear its pending target before remapping the
      // page, otherwise automatic reading remains blocked by isAnimating until
      // the user performs another page turn.
      resetPageAnimation();
      final previousLayout = ReaderPageLayout(
        imagesPerPage: _lastImagesPerPage,
        singleImageOnFirstPage: showSingleImageOnFirstPage(),
        wideImages: _wideImageSnapshot,
      );
      page = previousLayout.remapPage(
        page,
        pageLayout,
        imageCount: images?.length,
      );
      _lastImagesPerPage = currentImagesPerPage;
      _lastOrientation = currentOrientation;
    }
  }

  /// Invalidates a navigation animation before a layout remaps the page.
  void resetPageAnimation();
}

class ReaderLayoutAttempt {
  ReaderLayoutAttempt({
    required this.probe,
    required this.task,
    required this.images,
    required this.comicId,
    required this.sourceKey,
    required this.networkSourceKey,
    required this.chapter,
    required this.chapterId,
  });
  final ComicLayoutProbe probe;
  final ImageWorkTask task;
  final List<String> images;
  final String comicId;
  final String sourceKey;
  final String? networkSourceKey;
  final int chapter;
  final String chapterId;
  final result = Completer<void>();

  void completeResult() {
    if (!result.isCompleted) result.complete();
  }
}

enum ReaderMode {
  waterfallTopToBottom('waterfallTopToBottom'),
  galleryLeftToRight('galleryLeftToRight'),
  galleryRightToLeft('galleryRightToLeft'),
  galleryTopToBottom('galleryTopToBottom'),
  continuousTopToBottom('continuousTopToBottom'),
  continuousLeftToRight('continuousLeftToRight'),
  continuousRightToLeft('continuousRightToLeft');

  final String key;

  bool get isGallery => key.startsWith('gallery');

  bool get isWaterfall => key.startsWith('waterfall');

  bool get isContinuous => key.startsWith('continuous') || isWaterfall;

  bool get isTopToBottom =>
      this == galleryTopToBottom ||
      this == continuousTopToBottom ||
      this == waterfallTopToBottom;

  const ReaderMode(this.key);

  static ReaderMode fromKey(String key) {
    for (var mode in values) {
      if (mode.key == key) {
        return mode;
      }
    }
    return waterfallTopToBottom;
  }
}

abstract class ReaderStateHost extends StatefulWidget {
  const ReaderStateHost({
    super.key,
    required this.type,
    required this.author,
    required this.tags,
    required this.cid,
    required this.name,
    required this.chapters,
    this.initialPage,
    this.initialChapter,
    this.initialChapterGroup,
    required this.history,
    required this.onClosed,
  });

  final ComicType type;
  final String author;
  final List<String> tags;
  final String cid;
  final String name;
  final ComicChapters? chapters;

  /// Starts from 1, invalid values equal to 1
  final int? initialPage;

  /// Starts from 1, invalid values equal to 1
  final int? initialChapter;

  /// Starts from 1, invalid values equal to 1
  final int? initialChapterGroup;
  final History history;
  final VoidCallback onClosed;
}

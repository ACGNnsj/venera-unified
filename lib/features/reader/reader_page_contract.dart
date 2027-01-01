// ignore_for_file: deprecated_member_use

import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:venera_unified/features/reader/gesture_request.dart';
import 'package:venera_unified/features/reader/layout_detection.dart';
import 'package:venera_unified/features/reader/reader_session.dart';

import 'package:venera_unified/features/reader/reader_controller.dart';
import 'package:venera_unified/features/reader/reader_viewport.dart';
import 'package:venera_unified/features/reader/chapter_menu.dart';

import 'chapter_request.dart';

import 'package:venera_unified/features/reader/image_favorite_controller.dart';
import 'package:venera_unified/features/reader/image_export.dart';
import 'package:venera_unified/features/reader/settings_effects.dart';
import 'package:venera_unified/features/reader/comments_controller.dart';
import 'package:venera_unified/features/reader/chapter_navigation.dart';

import 'package:venera_unified/features/reader/page_layout.dart';
import 'package:venera_unified/features/reader/scaffold.dart';

import 'progress_navigation.dart';
import 'image_picker.dart';

import 'package:venera_unified/features/reader/volume_controller.dart';
import 'package:venera_unified/features/reader/window_controller.dart';
import 'package:venera_unified/features/reader/platform_effects.dart';
import 'package:venera_unified/foundation/appdata.dart';
import 'package:venera_unified/foundation/reader_settings.dart';
import 'package:venera_unified/foundation/reader_preference_store.dart';
import 'package:venera_unified/foundation/comic_type.dart';

import 'reader_page_types.dart';

mixin ReaderStateContract<S extends ReaderStateHost>
    on State<S>, WidgetsBindingObserver {
  Listenable get shellChanges;

  Future<void> openDiagnostics();

  void updateShell();

  void onViewportChanged(ReaderImageViewController viewport, bool attached);

  ReaderActionImage? get readerActionImage {
    final viewport = imageViewController;
    return viewport is ReaderCenteredViewport && !mode.isGallery
        ? (viewport as ReaderCenteredViewport).centeredImage
        : null;
  }

  ReaderImagePickContext? readImagePickContext();

  Future<ui.Image?> snapshotCurrentPageImage();

  Future<void> translateCurrentPage(BuildContext navContext);

  bool toggleAutomaticReading();

  VoidCallback acquireAutomaticReadingPause();

  ReaderProgressRequest createProgressRequest();

  ReaderGestureRequest? createGestureRequest();

  ReaderChapterCommentsRequest? createChapterCommentsRequest();

  ReaderSettingsRequest? createSettingsRequest();

  ReaderImageExportRequest? createImageExportRequest();

  ReaderImageFavoriteQuery? createImageFavoriteQuery();

  ReaderImageFavoriteRequest? createImageFavoriteRequest();

  ReaderChapterNavigationRequest? createChapterNavigationRequest(
    ReaderContentState content,
  );

  ReaderChapterRequest createChapterRequest();

  int get page;

  set page(int value);

  int get chapter;

  bool get jumpToLastPageOnLoad;

  ReaderImageViewController? get imageViewController;

  void setPage(int page);

  void resetPageAnimation();

  bool get isPageAnimating;

  bool toPage(int page, {bool animated = true});

  bool toNextPage();

  bool toPrevPage();

  bool toChapter(int chapter, {bool toLastPage = false});

  bool toNextChapter();

  bool toPrevChapter({bool toLastPage = false});

  ReaderChapterMenuRequest? createChapterMenu();

  void update();

  int get maxPage;

  int get totalPages;

  bool get isOnChapterCommentsPage;

  ComicType get type;

  String get cid;

  String get eid;

  List<String>? get images;

  bool get isPortrait;

  Future<void> prepareLocalPageOrder(bool Function() isCancelled);

  void onLocalChapterRecoveredOnline();

  ReaderSettings get preferences;

  ReaderSettings readBrightnessSettings();

  bool get isDetectingLayout;

  @protected
  ComicLayoutProbe createLayoutProbe();

  @protected
  Future<void> saveReadingSettings(void Function(Settings draft) edit);

  Future<void> prepareReadingMode();

  Future<void> detectLayout({bool force = false});

  void applyReadingMode(ReaderMode next);

  bool get isLoading;

  void setImageCacheSize();

  bool get supportsVolumeKeys;

  ReaderVolumeConnection createVolumeConnection(void Function(Object?) onEvent);

  void handleVolumeEvent();

  void stopVolumeEvent();

  ReaderOrientation get readerOrientation;

  void cycleReaderOrientation();

  void updateSystemUi(bool menuOpen);

  Future<void> requestExit();

  void initReaderWindow();

  ReaderWindowCoordinator get windowCoordinator;

  void fullscreen();

  void disposeReaderWindow();

  void onReaderContentLoading();

  void onReaderContentReady();

  void onKeyEvent(KeyEvent event);

  void onTvKeyEvent(KeyEvent event);

  void setScaffoldState(ReaderScaffoldState? state);

  int get maxChapter;

  void onPageChanged();

  void updateHistory();

  bool get isFirstChapterOfGroup;

  bool get isLastChapterOfGroup;

  Size get size;

  void readerOnPageNavigationChanged();

  ReaderSession get readerSession;

  void readerAutomaticReadingChanged();

  void readerKeyboardFocusChanged();

  bool get readerCanReceiveVolume;

  int get readerTargetPage;

  ReaderPageLayout get pageLayout;

  int get imagesPerPage;

  bool showSingleImageOnFirstPage();

  bool noteWideImage(int index);

  int? regroupGallery();

  void initImagesPerPage(int initialPage);

  void checkImagesPerPageChange();

  ReaderPreferenceStore get readerActivePreferences;

  ReaderMode get mode;
}

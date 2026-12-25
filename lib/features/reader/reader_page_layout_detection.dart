// ignore_for_file: deprecated_member_use

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:venera_unified/features/comic_source/comic_source.dart';
import 'package:venera_unified/features/reader/layout_detection.dart';
import 'package:venera_unified/foundation/reader_diagnostics.dart';

import 'package:venera_unified/foundation/appdata.dart';
import 'package:venera_unified/foundation/log.dart';
import 'reader_page_types.dart';
import 'reader_page_state.dart';
import 'reader_page_state_helpers.dart';
import 'reader_page_contract.dart';

mixin ReaderPageLayoutDetection<S extends ReaderStateHost>
    on
        ReaderStateFields<S>,
        ReaderStateHelpers<S>,
        WidgetsBindingObserver,
        ReaderStateContract<S> {
  @override
  bool get isDetectingLayout =>
      readerLayoutAttempt != null && !readerLayoutAttempt!.task.isCancelled;

  @override
  @protected
  ComicLayoutProbe createLayoutProbe() => ComicLayoutProbe();

  @override
  @protected
  Future<void> saveReadingSettings(void Function(Settings draft) edit) =>
      appdata.updateSettings(edit, sync: false);

  @override
  /// Give first-open detection a small budget, then let reading proceed.
  Future<void> prepareReadingMode() async {
    if (readerShouldDetectLayout &&
        (!readerSampledChapters.contains(eid) || readerNeedsLayoutSaveRetry)) {
      final detection = detectLayout();
      if (!readerHasPresentedImages) {
        await Future.any([
          detection,
          Future<void>.delayed(const Duration(milliseconds: 700)),
        ]);
      }
    }
    readerHasPresentedImages = true;
  }

  @override
  Future<void> detectLayout({bool force = false}) {
    final currentImages = images;
    if (!mounted || currentImages == null) return Future.value();
    final previous = readerLayoutAttempt;
    if (previous != null) {
      if (!force &&
          readerMatchesLayoutInput(previous) &&
          !previous.task.isCancelled &&
          !previous.probe.isCancelled) {
        return previous.result.future;
      }
      previous.task.cancel();
    }
    if (!force &&
        (!readerShouldDetectLayout ||
            (readerSampledChapters.contains(eid) &&
                !readerNeedsLayoutSaveRetry))) {
      return Future.value();
    }
    ComicLayoutProbe? probe;
    ReaderLayoutAttempt? attempt;
    final task = imageWork.start(
      onCancel: () {
        try {
          probe?.cancel();
        } finally {
          attempt?.completeResult();
        }
      },
    );
    if (task == null) return Future.value();
    try {
      probe = createLayoutProbe();
      final started = ReaderLayoutAttempt(
        probe: probe,
        task: task,
        images: currentImages,
        comicId: cid,
        sourceKey: type.sourceKey,
        networkSourceKey: type.comicSource?.key,
        chapter: chapter,
        chapterId: eid,
      );
      attempt = started;
      readerLayoutAttempt = started;
      update();
      unawaited(readerRunLayoutDetection(started));
      return started.result.future;
    } catch (error, stack) {
      task.recordFailure(error, stack);
      task.finish();
      Log.error('Reader', 'Failed to start layout detection: $error', stack);
      return Future.value();
    }
  }

  @override
  void applyReadingMode(ReaderMode next) {
    if (!mounted || readerSessionFrozen || mode == next) return;
    readerDiagnosticsRequest++;
    readerDiagnostics.stop(ReaderDiagnosticStop.interrupted);
    resetPageAnimation();
    mode = next;
    // Convert the old display page to its source image before rebuilding.
    checkImagesPerPageChange();
    viewportBinding.clear();
    update();
  }
}

part of 'pre_translation_tasks.dart';

extension _PreTranslationPipeline on PreTranslationTaskManager {
  /// Re-runs only the pages that failed, across every chapter that has any.
  /// A success moves a page from failed→done (the chapter's failed count drops
  /// and its index leaves [PreTranslationChapter.failedPages]); a page that
  /// fails again stays recorded. Because this only shifts counts between failed
  /// and done — never changing done+failed — the forward resume cursor
  /// (startIndex = done + failed) stays valid.
  ///
  /// Called once automatically at the end of [_run], and again on each manual
  /// [retryFailed]. Chapters recorded before this feature existed have failures
  /// but no indices; those are re-scanned wholesale by zeroing their counters
  /// so the forward path redoes them (rendered pages skip cheaply).
  Future<void> _retryFailedPasses(PreTranslationTask task) async {
    var groupSize = _batchPages;
    for (var chapter in task.chapters) {
      if (_canceledIds.contains(task.id)) return;
      if (chapter.canceled) continue;
      if (chapter.failed <= 0) continue;

      // The retry sweep also walks one chapter at a time: point the activity at
      // it so the card names the right chapter, and clear any buffered credit
      // the forward pass left behind (an abandoned group can strand a later
      // group in the committer) so it cannot be attributed to this one.
      _activities[task.id]
        ?..chapterIndex = task.chapters.indexOf(chapter) + 1
        ..chapterTitle = chapter.title
        ..chapterEid = chapter.eid
        ..bufferedDone = 0
        ..bufferedFailed = 0;

      // Legacy task with failures but no recorded indices: reset the chapter so
      // the forward loop re-scans it. Cheap — already-rendered pages skip.
      if (chapter.failedPages.isEmpty) {
        chapter.done = 0;
        chapter.failed = 0;
        chapter.total = 0;
        await _runChapter(task, chapter);
        continue;
      }

      List<String> pageKeys;
      try {
        pageKeys = await _resolvePageKeys(task, chapter);
      } catch (e, s) {
        Log.error('Pre-translation', 'Retry failed to list pages: $e', s);
        continue;
      }

      // Only indices still in range and still marked failed. Sorted so grouping
      // is deterministic.
      var targets =
          chapter.failedPages
              .where((i) => i >= 0 && i < pageKeys.length)
              .toList()
            ..sort();
      for (var g = 0; g < targets.length; g += groupSize) {
        if (_canceledIds.contains(task.id)) return;
        if (chapter.canceled) break;
        await _waitWhilePaused(task);
        if (_canceledIds.contains(task.id)) return;
        if (chapter.canceled) break;
        var slice = targets.sublist(
          g,
          (g + groupSize).clamp(0, targets.length),
        );
        await _retryGroup(task, chapter, pageKeys, slice);
        _refreshKeepAlive(task);
        _saveActiveThrottled();
        _notify();
      }
    }
  }

  /// Re-translates the specific page [indices] of a chapter (a retry slice).
  /// Unlike [_runGroup] this operates on an explicit, possibly non-contiguous
  /// set and moves counts failed→done instead of appending to a prefix, so
  /// done+failed is preserved.
  Future<void> _retryGroup(
    PreTranslationTask task,
    PreTranslationChapter chapter,
    List<String> pageKeys,
    List<int> indices,
  ) async {
    // The retry sweep runs after the forward loop, so no other group holds a
    // slot; index 0 makes this the head one, and the card keeps naming a stage
    // instead of dropping back to a bare "running" for the whole sweep.
    var activity = _activities[task.id];
    var slot = PreTranslationGroupActivity(index: 0, pageCount: indices.length);
    activity?.groups[0] = slot;
    _notifyActivity();
    try {
      await _retrySlice(task, chapter, pageKeys, indices, slot);
    } finally {
      activity?.groups.remove(0);
      _notifyActivity();
    }
  }

  Future<void> _retrySlice(
    PreTranslationTask task,
    PreTranslationChapter chapter,
    List<String> pageKeys,
    List<int> indices,
    PreTranslationGroupActivity activity,
  ) async {
    var service = ImageTranslationService.instance;
    var settledBeforeBatch = 0;
    var pending =
        <
          ({
            int index,
            String cacheKey,
            String legacyCacheKey,
            Uint8List imageBytes,
          })
        >[];
    void reportFetchPhase() {
      activity
        ..completedPages =
            settledBeforeBatch + pending.length * fetchedPageWeight
        ..stage = TranslationStage.fetching;
      _notifyActivity();
    }

    for (var i in indices) {
      if (_canceledIds.contains(task.id) || chapter.canceled) return;
      var imageKey = pageKeys[i];
      var cacheKey = ImageTranslationService.cacheKeyFor(
        task.sourceKey,
        task.cid,
        chapter.eid,
        i + 1,
      );
      var legacyCacheKey = ImageTranslationService.legacyCacheKeyFor(
        imageKey,
        task.sourceKey,
        task.cid,
        chapter.eid,
      );
      try {
        if (await service.hasRenderedPage(cacheKey, task.config.mode)) {
          _markRetrySuccess(chapter, i);
          settledBeforeBatch++;
          reportFetchPhase();
          continue;
        }
        var bytes = await _fetchPageBytes(task, chapter.eid, imageKey);
        pending.add((
          index: i,
          cacheKey: cacheKey,
          legacyCacheKey: legacyCacheKey,
          imageBytes: bytes,
        ));
        reportFetchPhase();
      } catch (e, s) {
        Log.warning('Pre-translation', 'Retry page failed: $e\n$s');
        // Still failed; leave it recorded.
        settledBeforeBatch++;
        reportFetchPhase();
      }
    }
    if (pending.isEmpty) return;
    try {
      var config = task.config;
      var results = await service.translatePageGroup(
        pending
            .map(
              (p) => (
                cacheKey: p.cacheKey,
                legacyCacheKey: p.legacyCacheKey,
                imageBytes: p.imageBytes,
              ),
            )
            .toList(),
        task.comicKey,
        config,
        chapter: ImageTranslationService.chapterIdentity(
          cid: task.cid,
          sourceKey: task.sourceKey,
          eid: chapter.eid,
          config: config,
          comicTitle: task.title,
          comicCover: task.cover,
          chapterTitle: chapter.title,
        ),
        shouldCancel: () =>
            _canceledIds.contains(task.id) || chapter.canceled,
        onStage: (stage, completed) {
          activity.stage = stage;
          // The service scores only the pages it was handed, on the same scale.
          activity.completedPages = settledBeforeBatch + completed;
          _notifyActivity();
        },
      );
      for (var j = 0; j < pending.length; j++) {
        if (results[j]) {
          _markRetrySuccess(chapter, pending[j].index);
        }
      }
    } on PipelineCanceled {
      return;
    } catch (e, s) {
      Log.warning('Pre-translation', 'Retry group failed: $e\n$s');
      // Whole group still failed; leave every index recorded.
    }
  }

  /// Moves one page from failed→done after a successful retry, keeping
  /// done+failed (and thus the forward resume cursor) invariant.
  void _markRetrySuccess(PreTranslationChapter chapter, int index) {
    if (!chapter.failedPages.remove(index)) return;
    chapter.done++;
    if (chapter.failed > 0) chapter.failed--;
  }

  /// How many pages' bubbles to merge into one LLM request. 1 (default) keeps
  /// the historic per-page path; larger gives the model cross-page context and
  /// cuts request count. Clamped to a sane range so a bad stored value can't
  /// break the loop or overflow the model's context.
  int get _batchPages {
    return TranslationPerformanceConfig.effective.batchPages.clamp(1, 20);
  }

  /// Translates pages [start, end) of a chapter. For a single page this is the
  /// original per-page path (one page = one request); for several it fetches
  /// each page's bytes then hands the group to [translatePageGroup] so their
  /// bubbles share one request. Pages already rendered are skipped up front.
  Future<GroupResult?> _processGroup(
    PreTranslationTask task,
    PreTranslationChapter chapter,
    List<String> pageKeys,
    int start,
    int end,
    PreTranslationGroupActivity activity,
  ) async {
    var service = ImageTranslationService.instance;
    var pending =
        <
          ({
            int index,
            String cacheKey,
            String legacyCacheKey,
            Uint8List imageBytes,
          })
        >[];
    var done = 0;
    var failed = 0;
    // Page indices that failed this group, recorded so a later retry pass can
    // re-run exactly these. Collected locally and returned as a GroupResult so
    // the caller's committer merges them into the chapter in strict group
    // order (never mutating the chapter directly from here).
    var failedIndices = <int>{};
    // Pages this group settled before the batch call; the service reports its
    // own settled count relative to what it was handed, so the two add up.
    var preSettled = 0;
    activity.stage = TranslationStage.fetching;
    _notifyActivity();

    void reportFetchPhase() {
      activity.completedPages = preSettled + pending.length * fetchedPageWeight;
      _notifyActivity();
    }

    for (var i = start; i < end; i++) {
      // Cancel before the group is counted: return null so the caller leaves
      // the chapter counters at the group's start boundary and a resume redoes
      // the whole group. Every page is idempotent (rendered ones skip via
      // hasRenderedPage), so nothing is double-counted or skipped.
      if (_canceledIds.contains(task.id) || chapter.canceled) return null;
      var imageKey = pageKeys[i];
      var cacheKey = ImageTranslationService.cacheKeyFor(
        task.sourceKey,
        task.cid,
        chapter.eid,
        i + 1,
      );
      var legacyCacheKey = ImageTranslationService.legacyCacheKeyFor(
        imageKey,
        task.sourceKey,
        task.cid,
        chapter.eid,
      );
      try {
        if (await service.hasRenderedPage(cacheKey, task.config.mode)) {
          done++;
          preSettled++;
          reportFetchPhase();
          continue;
        }
        var bytes = await _fetchPageBytes(task, chapter.eid, imageKey);
        pending.add((
          index: i,
          cacheKey: cacheKey,
          legacyCacheKey: legacyCacheKey,
          imageBytes: bytes,
        ));
        reportFetchPhase();
      } catch (e, s) {
        Log.warning('Pre-translation', 'Page failed: $e\n$s');
        failed++;
        failedIndices.add(i);
        preSettled++;
        reportFetchPhase();
      }
    }
    if (pending.isNotEmpty) {
      try {
        var config = task.config;
        var results = await service.translatePageGroup(
          pending
              .map(
                (p) => (
                  cacheKey: p.cacheKey,
                  legacyCacheKey: p.legacyCacheKey,
                  imageBytes: p.imageBytes,
                ),
              )
              .toList(),
          task.comicKey,
          config,
          chapter: ImageTranslationService.chapterIdentity(
            cid: task.cid,
            sourceKey: task.sourceKey,
            eid: chapter.eid,
            config: config,
            comicTitle: task.title,
            comicCover: task.cover,
            chapterTitle: chapter.title,
          ),
          shouldCancel: () =>
              _canceledIds.contains(task.id) || chapter.canceled,
          onStage: (stage, completed) {
            activity.stage = stage;
            // The service scores only the pages it was handed, on the same
            // page-unit scale, so the two halves simply add up.
            activity.completedPages = preSettled + completed;
            _notifyActivity();
          },
        );
        for (var j = 0; j < pending.length; j++) {
          if (results[j]) {
            done++;
          } else {
            failed++;
            failedIndices.add(pending[j].index);
          }
        }
      } on PipelineCanceled {
        // Canceled mid-request: abandon this group's counts entirely (return
        // null). Pages rendered before the cancel are cached and get counted
        // (once) when the group is redone on resume.
        return null;
      } catch (e, s) {
        Log.warning('Pre-translation', 'Group failed: $e\n$s');
        for (var p in pending) {
          failed++;
          failedIndices.add(p.index);
        }
      }
    }
    // Return the whole contiguous group's counts so the caller applies them
    // atomically and in order, keeping done+failed a contiguous processed
    // prefix — the invariant the resume cursor (startIndex = done + failed)
    // relies on.
    return GroupResult(done, failed, failedIndices);
  }

  /// Resolves the ordered image keys of a chapter, from the local library when
  /// downloaded or from the comic source otherwise.
  Future<List<String>> _resolvePageKeys(
    PreTranslationTask task,
    PreTranslationChapter chapter,
  ) async {
    var downloaded = LocalManager().isDownloaded(
      task.cid,
      task.comicType,
      chapter.eid == '0' ? 0 : null,
    );
    if (downloaded) {
      return await LocalManager().getImages(
        task.cid,
        task.comicType,
        chapter.eid == '0' ? 0 : chapter.eid,
      );
    }
    var source = ComicSource.find(task.sourceKey);
    if (source?.loadComicPages == null) {
      throw 'Comic source not found';
    }
    var res = await source!.loadComicPages!(
      task.cid,
      chapter.eid == '0' ? null : chapter.eid,
    );
    if (res.error) {
      throw res.errorMessage ?? 'Failed to load pages';
    }
    return res.data;
  }

  Future<Uint8List> _fetchPageBytes(
    PreTranslationTask task,
    String eid,
    String imageKey,
  ) async {
    if (imageKey.startsWith('file://')) {
      return await File(imageKey.substring(7)).readAsBytes();
    }
    await _ImageRateLimit.gate.acquire(
      task.sourceKey,
      maxWait: PreTranslationTaskManager._slotWaitBackstop,
    );
    try {
      Uint8List? bytes;
      // Bounded two ways, because the fetch holds an image-concurrency slot and
      // an unbounded one would retire that slot for good (#176):
      //   - stream.timeout catches a transfer that goes completely silent,
      //   - the deadline catches one that trickles bytes forever without ending.
      var deadline = DateTime.now().add(
        PreTranslationTaskManager._pageFetchTimeout,
      );
      var stream = ImageDownloader.loadComicImage(
        imageKey,
        task.sourceKey,
        task.cid,
        eid,
      );
      await for (var event in stream.timeout(
        PreTranslationTaskManager._pageFetchTimeout,
        onTimeout: (sink) => sink.addError(
          TimeoutException(
            'Image fetch stalled',
            PreTranslationTaskManager._pageFetchTimeout,
          ),
        ),
      )) {
        if (event.imageBytes != null) {
          bytes = event.imageBytes;
          break;
        }
        if (DateTime.now().isAfter(deadline)) {
          throw TimeoutException(
            'Image fetch too slow',
            PreTranslationTaskManager._pageFetchTimeout,
          );
        }
      }
      if (bytes == null) {
        throw 'Empty image data';
      }
      return bytes;
    } finally {
      _ImageRateLimit.gate.release(task.sourceKey);
    }
  }

  void _moveToHistory(PreTranslationTask task) {
    if (!currentTasks.remove(task)) {
      return;
    }
    task.finishedAt ??= DateTime.now();
    historyTasks.insert(0, task);
    if (historyTasks.length > 50) {
      historyTasks.removeRange(50, historyTasks.length);
    }
    _saveActive();
    _saveHistory();
  }

  void _saveActiveThrottled() {
    var now = DateTime.now();
    if (now.difference(_lastSave) < const Duration(seconds: 1)) {
      return;
    }
    _lastSave = now;
    _saveActive();
  }

  void _saveActive() {
    appdata.implicitData[PreTranslationTaskManager._activeKey] = currentTasks
        .where((t) => t.isRunning)
        .map((t) => t.toJson())
        .toList();
    appdata.writeImplicitData();
  }

  void _saveHistory() {
    appdata.implicitData[PreTranslationTaskManager._historyKey] = historyTasks
        .map((t) => t.toJson())
        .toList();
    appdata.writeImplicitData();
  }

  void _load() {
    var active = appdata.implicitData[PreTranslationTaskManager._activeKey];
    if (active is List) {
      currentTasks
        ..clear()
        ..addAll(
          active.whereType<Map>().map((e) {
            var task = PreTranslationTask.fromJson(
              Map<String, dynamic>.from(e),
            );
            // Anything persisted as active is coerced back to running so it can
            // be resumed after a restart.
            task.status = PreTranslationTaskStatus.running;
            task.finishedAt = null;
            return task;
          }),
        );
    }
    var history = appdata.implicitData[PreTranslationTaskManager._historyKey];
    if (history is List) {
      historyTasks
        ..clear()
        ..addAll(
          history.whereType<Map>().map(
            (e) => PreTranslationTask.fromJson(Map<String, dynamic>.from(e)),
          ),
        );
    }
  }
}

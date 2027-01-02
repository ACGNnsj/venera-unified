part of 'translation_service.dart';

extension ImageTranslationServicePipeline on ImageTranslationService {
  /// Translates one page synchronously (awaitable), writing both cache levels,
  /// and returns whether a translated page was produced. Unlike [schedule]
  /// this does not go through the reader's bounded/LRU queue — the
  /// pre-translation task manager drives its own pacing and needs to await
  /// each page. Reuses the shared pipeline and language lock.
  ///
  /// Returns true when a translated page image is now cached (or already was),
  /// false when the page has no translatable text.
  Future<bool> translateOne(
    String cacheKey,
    String comicKey,
    Uint8List imageBytes,
    TranslationConfig config, {
    required TranslationChapterIdentity chapter,
    String? legacyCacheKey,
    bool Function()? shouldCancel,
  }) async {
    if (_exiting) throw const PipelineCanceled();
    _inFlightOperations++;
    try {
      var outcome = await _translateToCache(
        cacheKey,
        comicKey,
        imageBytes,
        config,
        chapter: chapter,
        legacyCacheKey: legacyCacheKey,
        shouldCancel: () => _exiting || (shouldCancel?.call() ?? false),
      );
      if (outcome == _TranslateOutcome.noContent) {
        return false;
      }
      _completed.add(
        ImageTranslationService.renderedKey(cacheKey, config.mode),
      );
      return true;
    } finally {
      _finishOperation();
    }
  }

  /// The shared translation core used by both the awaitable [translateOne]
  /// (pre-translation manager) and the queued [_process] (reader). It performs
  /// the cache probe, OCR/translation analysis (with the text-level cache),
  /// language lock + glossary updates and the final render, writing both cache
  /// levels. Callers layer their own bookkeeping (queue management, listener
  /// notification, failure tracking) on top of the returned outcome.
  Future<_TranslateOutcome> _translateToCache(
    String cacheKey,
    String comicKey,
    Uint8List imageBytes,
    TranslationConfig config, {
    required TranslationChapterIdentity chapter,
    String? legacyCacheKey,
    bool Function()? shouldCancel,
  }) async {
    TranslationStore().recordExistingChapter(chapter);
    var renderKey = ImageTranslationService.renderedKey(cacheKey, config.mode);
    if (await CacheManager().findCache(renderKey) != null) {
      return _TranslateOutcome.alreadyCached;
    }
    var pipeline = _pipeline ??= PageTranslationPipeline();
    // The store is the durable source of truth: a hit (local, or merged from
    // another device via WebDAV) skips OCR and the paid LLM request entirely.
    var regions = ImageTranslationService._storedRegions(
      cacheKey,
      legacyCacheKey,
    );
    if (regions == null) {
      var analysis = await pipeline.analyzePage(
        imageBytes,
        sourceLang: _effectiveSourceFor(comicKey, config),
        targetLang: config.targetLang,
        glossary: _glossaryFor(comicKey),
        shouldCancel: () => _exiting || (shouldCancel?.call() ?? false),
        cancelToken: _exitCancelToken,
      );
      _updateLanguageLock(comicKey, analysis.languageVotes, config);
      _mergeGlossary(comicKey, analysis.newGlossary);
      regions = analysis.regions;
      TranslationStore().put(cacheKey, regions, chapter: chapter);
    }
    if (shouldCancel?.call() ?? false) {
      throw const PipelineCanceled();
    }
    if (regions.isEmpty) {
      // Nothing translatable; the cached empty result keeps this page from
      // being re-analyzed, even across restarts.
      _noContent.add(cacheKey);
      return _TranslateOutcome.noContent;
    }
    var rendered = await pipeline.renderPage(
      imageBytes,
      regions,
      mode: config.mode,
    );
    await CacheManager().writeCache(
      renderKey,
      rendered,
      ImageTranslationService._imageCacheDuration,
    );
    return _TranslateOutcome.translated;
  }

  /// Translates a group of pages with ONE shared LLM request — used only by
  /// the background pre-translation manager (the reader keeps its per-page
  /// queue in [schedule]/[_process]). Pages already rendered, served from the
  /// text cache, or found to hold no translatable text need no request; the
  /// rest have their recognized bubbles concatenated into a single
  /// [LlmTranslator.translateBatch] call, so the model sees cross-page context
  /// and the comic spends one request per group instead of one per page.
  ///
  /// OCR, rendering and both cache levels stay per-page (only the translation
  /// request is grouped), so a partially finished group resumes cleanly. If the
  /// shared request fails, every page that needed it is reported failed for
  /// this run (to retry later) while pages resolved from cache still succeed.
  ///
  /// Returns a success flag per input page, aligned with [pages]; it only
  /// throws [PipelineCanceled] when [shouldCancel] fires between pages.
  Future<List<bool>> translatePageGroup(
    List<({String cacheKey, String? legacyCacheKey, Uint8List imageBytes})>
    pages,
    String comicKey,
    TranslationConfig config, {
    required TranslationChapterIdentity chapter,
    bool Function()? shouldCancel,
    void Function(TranslationStage stage, double completedPages)? onStage,
  }) async {
    var success = List.filled(pages.length, false);
    if (pages.isEmpty) return success;
    if (_exiting) throw const PipelineCanceled();
    bool isCanceled() => _exiting || (shouldCancel?.call() ?? false);
    _inFlightOperations++;
    try {
      TranslationStore().recordExistingChapter(chapter);
      var pipeline = _pipeline ??= PageTranslationPipeline();
      var sourceLang = _effectiveSourceFor(comicKey, config);

      // Final regions per page once known; null = a fresh-OCR page still awaiting
      // the LLM (composed in stage 2) or a page that failed and is skipped.
      var regionsOf = List<List<TranslatedRegion>?>.filled(pages.length, null);
      // Freshly OCR'd pages awaiting translation; null = resolved from cache,
      // already rendered, or failed during OCR.
      var pendingOcr = List<PageOcr?>.filled(pages.length, null);
      // Text cache is (re)written only for freshly OCR'd pages, matching
      // [_translateToCache]; cache-sourced regions are never rewritten.
      var freshOcr = List<bool>.filled(pages.length, false);
      // Pages needing no further work (rendered-cache hit or OCR failure).
      var settled = List<bool>.filled(pages.length, false);

      // How much of this group is done, in page units, weighted by the phase each
      // page has reached. Derived from the state above rather than counted up
      // separately so it cannot drift out of step with it. The caller's progress
      // bar needs this because a group's real counters commit all at once — with
      // 4-8 pages a group that is minutes from committing would otherwise read as
      // no progress at all.
      double completedPages() {
        var total = 0.0;
        for (var i = 0; i < pages.length; i++) {
          if (settled[i] || success[i]) {
            total += 1;
          } else if (regionsOf[i] != null) {
            total += 0.8; // translated, waiting to be drawn
          } else if (pendingOcr[i] != null) {
            total += 0.55; // recognized, waiting on the request
          } else {
            total += fetchedPageWeight; // downloaded, not recognized yet
          }
        }
        return total;
      }

      // Stage 1 — resolve each page as far as possible without the LLM.
      for (var i = 0; i < pages.length; i++) {
        if (isCanceled()) throw const PipelineCanceled();
        var p = pages[i];
        try {
          var renderKey = ImageTranslationService.renderedKey(
            p.cacheKey,
            config.mode,
          );
          if (await CacheManager().findCache(renderKey) != null) {
            _completed.add(renderKey);
            success[i] = true;
            settled[i] = true;
            continue;
          }
          var stored = ImageTranslationService._storedRegions(
            p.cacheKey,
            p.legacyCacheKey,
          );
          if (stored != null) {
            regionsOf[i] = stored;
            continue;
          }
          onStage?.call(
            pipeline.ocrIsWarm
                ? TranslationStage.recognizing
                : TranslationStage.loadingModel,
            completedPages(),
          );
          pendingOcr[i] = await pipeline.ocrPage(
            p.imageBytes,
            sourceLang: sourceLang,
            targetLang: config.targetLang,
          );
          freshOcr[i] = true;
        } catch (e, s) {
          Log.warning('Image Translation', 'Batch OCR failed: $e\n$s');
          settled[i] = true; // failed; success[i] stays false
        }
      }

      // Stage 2 — one request for the whole group's pending bubbles. Language
      // votes and glossary updates fold across the group, then results are
      // sliced back to each page.
      var votes = <String, int>{};
      for (var po in pendingOcr) {
        po?.languageVotes.forEach((k, v) => votes[k] = (votes[k] ?? 0) + v);
      }
      _updateLanguageLock(comicKey, votes, config);

      var texts = <String>[];
      var sliceAt = List<int>.filled(pages.length, 0);
      for (var i = 0; i < pages.length; i++) {
        var po = pendingOcr[i];
        if (po == null) continue;
        sliceAt[i] = texts.length;
        texts.addAll(po.pending.map((b) => b.text));
      }

      var batchOk = true;
      var translated = const <String>[];
      if (texts.isNotEmpty) {
        if (isCanceled()) throw const PipelineCanceled();
        onStage?.call(TranslationStage.translating, completedPages());
        try {
          var result = await LlmTranslator.translateBatch(
            texts,
            config.targetLang,
            glossary: _glossaryFor(comicKey),
            sourceLang: _effectiveSourceFor(comicKey, config),
            cancelToken: _exitCancelToken,
          );
          _mergeGlossary(comicKey, result.glossary);
          translated = result.texts;
        } on PipelineCanceled {
          rethrow;
        } catch (e, s) {
          Log.warning('Image Translation', 'Batch translate failed: $e\n$s');
          batchOk = false;
        }
      }

      for (var i = 0; i < pages.length; i++) {
        var po = pendingOcr[i];
        if (po == null) continue;
        if (!batchOk && po.pending.isNotEmpty) {
          settled[i] = true; // request failed; retry this page on a later run
          continue;
        }
        var slice = po.pending.isEmpty || !batchOk
            ? const <String>[]
            : translated.sublist(
                sliceAt[i].clamp(0, translated.length),
                (sliceAt[i] + po.pending.length).clamp(0, translated.length),
              );
        regionsOf[i] = [
          ...po.ready,
          ...pipeline.regionsFromTranslation(po.pending, slice),
        ];
      }

      // Stage 3 — render + cache each resolved page.
      for (var i = 0; i < pages.length; i++) {
        if (settled[i]) continue;
        var regions = regionsOf[i];
        if (regions == null) continue;
        if (isCanceled()) throw const PipelineCanceled();
        var p = pages[i];
        onStage?.call(TranslationStage.rendering, completedPages());
        try {
          if (freshOcr[i]) {
            TranslationStore().put(p.cacheKey, regions, chapter: chapter);
          }
          if (regions.isEmpty) {
            _noContent.add(p.cacheKey);
            success[i] = true; // no translatable text still counts as handled
            continue;
          }
          var rendered = await pipeline.renderPage(
            p.imageBytes,
            regions,
            mode: config.mode,
          );
          var renderKey = ImageTranslationService.renderedKey(
            p.cacheKey,
            config.mode,
          );
          await CacheManager().writeCache(
            renderKey,
            rendered,
            ImageTranslationService._imageCacheDuration,
          );
          _completed.add(renderKey);
          success[i] = true;
        } catch (e, s) {
          Log.warning('Image Translation', 'Batch render failed: $e\n$s');
          // success[i] stays false; mark it resolved so the group's reported
          // completion does not stall at this page's partial weight.
          settled[i] = true;
        }
      }
      onStage?.call(TranslationStage.rendering, completedPages());
      return success;
    } finally {
      _finishOperation();
    }
  }

  void _finishOperation() {
    _inFlightOperations--;
    if (_inFlightOperations == 0 && _active.isEmpty) {
      final idle = _idleCompleter;
      _idleCompleter = null;
      idle?.complete();
    }
  }

  /// Releases pipeline/model memory when no reader is scheduling and the
  /// pre-translation manager has finished a batch. Safe to call any time.
  void releaseIfIdle() {
    if (!_exiting &&
        _active.isEmpty &&
        _queue.isEmpty &&
        _inFlightOperations == 0) {
      _scheduleRelease();
    }
  }

  /// Queues a page for translation. [onTranslated] fires (once per caller)
  /// after the translated page is cached, right before listeners are
  /// notified — providers use it to evict their stale image cache entry.
  void schedule(
    String cacheKey,
    String cid,
    String? sourceKey,
    Uint8List imageBytes,
    TranslationConfig config,
    VoidCallback onTranslated, {
    required TranslationChapterIdentity chapter,
    String? legacyCacheKey,
  }) {
    if (_exiting || _noContent.contains(cacheKey)) {
      return;
    }
    var renderKey = ImageTranslationService.renderedKey(cacheKey, config.mode);
    var failedAt = _failures[renderKey];
    if (failedAt != null) {
      if (DateTime.now().difference(failedAt) <
          ImageTranslationService._failureRetryDelay) {
        return;
      }
      _failures.remove(renderKey);
    }
    var existing = _queue
        .where(
          (t) =>
              ImageTranslationService.renderedKey(t.cacheKey, t.config.mode) ==
              renderKey,
        )
        .firstOrNull;
    if (existing != null) {
      existing.listeners.add(onTranslated);
      return;
    }
    if (_queue.length >= ImageTranslationService._maxQueueLength) {
      // Prefer recent requests: the reader schedules pages in reading order,
      // so the oldest not-yet-started page is the one furthest behind.
      var oldest = _queue.where((t) => !_active.contains(t)).firstOrNull;
      if (oldest == null) {
        return;
      }
      _queue.remove(oldest);
    }
    _queue.add(
      _TranslationTask(
        cacheKey,
        cid,
        sourceKey,
        imageBytes,
        config,
        chapter,
        legacyCacheKey,
      )..listeners.add(onTranslated),
    );
    _releaseTimer?.cancel();
    _pump();
  }

  void _pump() {
    while (_active.length < _maxConcurrent) {
      var next = _queue.where((t) => !_active.contains(t)).firstOrNull;
      if (next == null) break;
      _active.add(next);
      unawaited(_process(next));
    }
  }

  Future<void> _process(_TranslationTask task) async {
    var renderKey = ImageTranslationService.renderedKey(
      task.cacheKey,
      task.config.mode,
    );
    try {
      // The comic's translation settings may have changed while this page sat
      // in the queue; its key then belongs to a superseded language pair, so
      // drop it rather than paying for a translation nothing will read.
      var current = TranslationConfig.of(task.cid, task.sourceKey);
      if (!task.cacheKey.startsWith(current.cachePrefix) ||
          current.mode != task.config.mode) {
        return;
      }
      var outcome = await _translateToCache(
        task.cacheKey,
        task.comicKey,
        task.imageBytes,
        task.config,
        chapter: task.chapter,
        legacyCacheKey: task.legacyCacheKey,
        shouldCancel: () => _exiting,
      );
      _errors.remove(renderKey);
      if (outcome != _TranslateOutcome.noContent) {
        _notifyDone(task);
      }
    } on PipelineCanceled {
      // ignore
    } catch (e, s) {
      _failures[renderKey] = DateTime.now();
      _errors[renderKey] = ImageTranslationService._briefError(e);
      Log.error('Image Translation', 'Failed to translate page: $e', s);
      // Let the reader surface a failure badge instead of silently showing the
      // untranslated page forever.
      _notify();
    } finally {
      _queue.remove(task);
      _active.remove(task);
      if (_active.isEmpty && _inFlightOperations == 0) {
        final idle = _idleCompleter;
        _idleCompleter = null;
        idle?.complete();
      }
      if (_exiting) {
        // Shutdown owns pipeline release once in-flight tasks drain.
      } else if (_queue.isEmpty && _active.isEmpty) {
        _scheduleRelease();
      } else {
        _pump();
      }
    }
  }

  Map<String, String> get _langLocks {
    if (_comicLangs == null) {
      var stored = appdata.implicitData[ImageTranslationService._comicLangsKey];
      _comicLangs = stored is Map
          ? stored.map((k, v) => MapEntry(k.toString(), v.toString()))
          : <String, String>{};
    }
    return _comicLangs!;
  }

  String _effectiveSourceFor(String comicKey, TranslationConfig config) {
    if (config.sourceLang != 'auto') {
      return config.sourceLang;
    }
    return _langLocks[comicKey] ?? 'auto';
  }

  void _updateLanguageLock(
    String comicKey,
    Map<String, int> votes,
    TranslationConfig config,
  ) {
    if (config.sourceLang != 'auto' || _langLocks.containsKey(comicKey)) {
      return;
    }
    var total = votes.values.fold(0, (a, b) => a + b);
    if (total < 4) return;
    var dominant = votes.entries.reduce((a, b) => a.value >= b.value ? a : b);
    if (dominant.value / total < 0.75) return;
    var locks = _langLocks;
    locks[comicKey] = dominant.key;
    // Bound the persisted map; entries are tiny but unbounded growth in
    // implicitData is never OK.
    while (locks.length > 300) {
      locks.remove(locks.keys.first);
    }
    appdata.implicitData[ImageTranslationService._comicLangsKey] = locks;
    appdata.writeImplicitData();
    Log.info(
      'Image Translation',
      'Locked language "${dominant.key}" for $comicKey',
    );
  }

  void _notifyDone(_TranslationTask task) {
    _completed.add(
      ImageTranslationService.renderedKey(task.cacheKey, task.config.mode),
    );
    for (var listener in task.listeners) {
      try {
        listener();
      } catch (_) {}
    }
    _notify();
  }

  /// Frees model memory after the reader has been idle for a while.
  void _scheduleRelease() {
    _releaseTimer?.cancel();
    _releaseTimer = Timer(ImageTranslationService._idleReleaseDelay, () {
      if (_active.isNotEmpty || _queue.isNotEmpty) return;
      var pipeline = _pipeline;
      _pipeline = null;
      unawaited(pipeline?.release());
    });
  }

  /// Drops queued-but-not-started work (e.g. when leaving the reader).
  void clearQueue() {
    _queue.removeWhere((task) => !_active.contains(task));
    if (_queue.isEmpty && _active.isEmpty) {
      _scheduleRelease();
    }
  }

  /// Stops scheduling new page translations, waits for in-flight tasks to
  /// unwind, and releases the native pipeline before application shutdown.
  /// Returns a callback that reopens scheduling if shutdown is aborted.
  Future<void Function()> prepareForExit() async {
    _exiting = true;
    if (!_exitCancelToken.isCancelled) {
      _exitCancelToken.cancel('Application shutting down');
    }
    _releaseTimer?.cancel();
    _releaseTimer = null;
    _queue.removeWhere((task) => !_active.contains(task));
    if (_active.isNotEmpty || _inFlightOperations > 0) {
      final idle = _idleCompleter ??= Completer<void>();
      await idle.future;
    }
    final pipeline = _pipeline;
    _pipeline = null;
    if (pipeline != null) {
      await pipeline.release();
    }
    var released = false;
    return () {
      if (released) return;
      released = true;
      _exitCancelToken = CancelToken();
      _exiting = false;
    };
  }
}

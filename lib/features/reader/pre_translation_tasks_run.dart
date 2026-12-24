part of 'pre_translation_tasks.dart';

extension _PreTranslationRun on PreTranslationTaskManager {
  /// Stage changes land per page across up to four concurrent groups, and each
  /// one rebuilds the whole task list. Coalesce them to a few frames a second;
  /// the trailing timer makes sure the final change is not swallowed.
  void _notifyActivity() {
    var now = DateTime.now();
    const window = Duration(milliseconds: 400);
    if (now.difference(_lastActivityNotify) >= window) {
      _lastActivityNotify = now;
      _activityNotifyTimer?.cancel();
      _activityNotifyTimer = null;
      _notify();
      return;
    }
    _activityNotifyTimer ??= Timer(window, () {
      _activityNotifyTimer = null;
      _lastActivityNotify = DateTime.now();
      _notify();
    });
  }

  void _refreshKeepAlive(PreTranslationTask task) {
    var activity = _activities[task.id];
    // Processed, not succeeded: a chapter whose pages keep failing would
    // otherwise leave the notification frozen on the last successful page.
    var processed = activity?.liveProcessed(task) ?? (task.done + task.failed);
    BackgroundKeepAlive.instance.update(
      BackgroundKeepAlive.tagPreTranslate,
      formatTaskStatus(
        title: task.title,
        detail: task.total == 0 ? null : '$processed/${task.total}',
      ),
    );
  }

  Future<void> _run(PreTranslationTask task) async {
    if (_runningIds.contains(task.id)) return;
    if (_canceledIds.contains(task.id) || !currentTasks.contains(task)) {
      return;
    }
    _runningIds.add(task.id);
    _activities[task.id] = PreTranslationActivity();
    _refreshKeepAlive(task);
    try {
      for (var chapter in task.chapters) {
        if (_canceledIds.contains(task.id)) break;
        if (chapter.canceled) continue;
        await _waitWhilePaused(task);
        if (_canceledIds.contains(task.id)) break;
        await _runChapter(task, chapter);
      }
      // Auto-retry the failed pages once: a transient error (network blip, rate
      // limit) on the first pass is common, and one automatic sweep clears most
      // of them without the user noticing. Only the pages that actually failed
      // are re-run; succeeded pages are untouched.
      if (!_canceledIds.contains(task.id) &&
          task.status == PreTranslationTaskStatus.running) {
        await _retryFailedPasses(task);
      }
      if (task.status == PreTranslationTaskStatus.running) {
        task.status = task.failed > 0 && task.done == 0
            ? PreTranslationTaskStatus.failed
            : PreTranslationTaskStatus.completed;
      }
    } catch (e, s) {
      Log.error('Pre-translation', '$e', s);
      task.status = PreTranslationTaskStatus.failed;
    } finally {
      _canceledIds.remove(task.id);
      _runningIds.remove(task.id);
      // The coalescing timer is shared by every running job, so it is not this
      // job's to cancel; the notifyListeners below already flushes this one.
      _activities.remove(task.id);
      _moveToHistory(task);
      if (currentTasks.every((t) => !t.isRunning)) {
        BackgroundKeepAlive.instance.remove(
          BackgroundKeepAlive.tagPreTranslate,
        );
      }
      onTaskFinished?.call(task);
      _notify();
    }
  }

  /// Suspends the loop while [task] is paused, returning as soon as it resumes
  /// or gets canceled. This keeps the running isolate alive without doing work.
  Future<void> _waitWhilePaused(PreTranslationTask task) async {
    while (task.status == PreTranslationTaskStatus.paused) {
      if (_canceledIds.contains(task.id)) return;
      // Poll every second. Resume() flips the status and the next iteration
      // exits immediately.
      await Future.delayed(const Duration(seconds: 1));
    }
  }

  Future<void> _runChapterImpl(
    PreTranslationTask task,
    PreTranslationChapter chapter,
    bool isMobile,
  ) async {
    var activity = _activities[task.id];
    activity
      ?..chapterIndex = task.chapters.indexOf(chapter) + 1
      ..chapterTitle = chapter.title
      ..chapterEid = chapter.eid
      ..bufferedDone = 0
      ..bufferedFailed = 0
      ..groups.clear();
    List<String> pageKeys;
    try {
      pageKeys = await _resolvePageKeys(task, chapter);
    } catch (e, s) {
      Log.error('Pre-translation', 'Failed to list pages: $e', s);
      chapter.failed = chapter.total == 0 ? 1 : chapter.total - chapter.done;
      _saveActiveThrottled();
      _notify();
      return;
    }
    chapter.total = pageKeys.length;
    _notify();

    // Resume across restart: pages already cached are skipped without any
    // network fetch or inference.
    var startIndex = chapter.done + chapter.failed;
    var groupSize = _batchPages;

    // Build the contiguous list of group [start,end) ranges to process.
    var ranges = <({int start, int end})>[];
    for (var i = startIndex; i < pageKeys.length; i += groupSize) {
      ranges.add((start: i, end: (i + groupSize).clamp(0, pageKeys.length)));
    }
    if (ranges.isEmpty) return;

    // Overlap groups so a group's image fetch + OCR can proceed while a prior
    // group waits on the LLM. Groups may finish out of order, but their counts
    // are applied via the committer in strict group order, preserving the
    // resume invariant that done+failed is always a contiguous prefix. The
    // committer starts at group 0 = the first range processed here (counts for
    // pages before startIndex are already in chapter.done/failed).
    var committer = OrderedGroupCommitter(0);
    var overlap = PreTranslationTaskManager.pipelineConcurrencyFor(
      TranslationPerformanceConfig.effective,
      isMobile: isMobile,
      sourceLang: task.config.sourceLang,
      hasJapaneseModel: TranslationModels.workerPaths().jaEncoder != null,
    );
    var next = 0;
    // Self-removing set: each launched future removes itself on completion, so
    // after `await Future.any(active)` the finished group is already gone and
    // the window slides forward by one. Earlier-registered listeners fire
    // first, so removal happens before Future.any's await returns.
    var active = <Future<void>>{};

    void commit(int groupIndex, GroupResult result) {
      PreTranslationTaskManager.applyGroupResult(
        committer,
        chapter,
        activity,
        groupIndex,
        result,
      );
      _refreshKeepAlive(task);
      _saveActiveThrottled();
      _notify();
    }

    void launch(int groupIndex) {
      late Future<void> f;
      var range = ranges[groupIndex];
      // Registered before the work starts so the card shows the group the
      // moment it is queued, and dropped in whenComplete whether it committed,
      // was abandoned or threw — a leftover entry would keep counting pages
      // that no longer exist toward the live progress. A committed group has
      // already been removed (and re-credited as buffered) inside commit; the
      // removal here is idempotent and covers the abandoned/threw paths, where
      // dropping the credit is the correct outcome.
      var groupActivity = PreTranslationGroupActivity(
        index: groupIndex,
        pageCount: range.end - range.start,
      );
      activity?.groups[groupIndex] = groupActivity;
      _notifyActivity();
      f =
          () async {
            try {
              var result = await _processGroup(
                task,
                chapter,
                pageKeys,
                range.start,
                range.end,
                groupActivity,
              );
              // A canceled/paused-out group returns null; skip committing it so
              // counts stay at the group boundary and a resume redoes it.
              if (result != null) commit(groupIndex, result);
            } catch (e, s) {
              // Never let a group future complete with an error: with groups
              // overlapping, an errored future would make `Future.any` rethrow and
              // abandon the other in-flight groups (and a second error would become
              // an unhandled async error). An uncommitted group simply stays at the
              // prefix boundary and is redone on resume.
              Log.error('Pre-translation', 'Group task failed: $e', s);
            }
          }().whenComplete(() {
            active.remove(f);
            activity?.groups.remove(groupIndex);
          });
      active.add(f);
    }

    while (next < ranges.length) {
      if (_canceledIds.contains(task.id) || chapter.canceled) break;
      await _waitWhilePaused(task);
      if (_canceledIds.contains(task.id) || chapter.canceled) break;
      launch(next++);
      if (active.length >= overlap) {
        await Future.any(active);
      }
    }
    await Future.wait(active);
  }
}

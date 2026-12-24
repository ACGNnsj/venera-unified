import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:venera_unified/features/comic_source/comic_source_api.dart';
import 'package:venera_unified/features/local_comics/local.dart';
import 'package:venera_unified/foundation/app.dart';
import 'package:venera_unified/foundation/appdata.dart';
import 'package:venera_unified/foundation/background_keepalive.dart';
import 'package:venera_unified/foundation/comic_type.dart';
import 'package:venera_unified/foundation/image_translation/ordered_group_committer.dart';
import 'package:venera_unified/foundation/image_translation/rate_limiter.dart';
import 'package:venera_unified/foundation/image_translation/translation_config.dart';
import 'package:venera_unified/foundation/image_translation/translation_models.dart';
import 'package:venera_unified/foundation/image_translation/translation_performance_config.dart';
import 'package:venera_unified/foundation/image_translation/translation_service.dart';
import 'package:venera_unified/foundation/image_translation/translation_types.dart';
import 'package:venera_unified/foundation/log.dart';
import 'package:venera_unified/network/images.dart';

part 'pre_translation_tasks_models.dart';
part 'pre_translation_tasks_run.dart';
part 'pre_translation_tasks_pipeline.dart';

/// Manages background pre-translation jobs. Mirrors the structure of the
/// other task managers (currentTasks / historyTasks / persistence) so the
/// tasks page can render it the same way.
class PreTranslationTaskManager with ChangeNotifier {
  PreTranslationTaskManager._() {
    _load();
  }

  static final PreTranslationTaskManager instance =
      PreTranslationTaskManager._();

  final currentTasks = <PreTranslationTask>[];

  final historyTasks = <PreTranslationTask>[];

  final _canceledIds = <String>{};

  final _runningIds = <String>{};

  final _activities = <String, PreTranslationActivity>{};

  /// Live stage detail for a running job; null once it stops. Not persisted —
  /// a restart resumes from the committed counters, not from mid-group state.
  PreTranslationActivity? activityOf(String taskId) => _activities[taskId];

  Timer? _activityNotifyTimer;

  DateTime _lastActivityNotify = DateTime.fromMillisecondsSinceEpoch(0);

  void _notify() => notifyListeners();

  Future<void> _runChapter(
    PreTranslationTask task,
    PreTranslationChapter chapter,
  ) => _runChapterImpl(task, chapter, App.isMobile);

  void Function(PreTranslationTask task)? onTaskFinished;

  /// Starts pre-translating [chapters] (source chapter ids) of a comic. Returns
  /// null when translation is not usable (models/endpoint not configured) or a
  /// job for the comic is already running.
  PreTranslationTask? start({
    required String cid,
    required String sourceKey,
    required ComicType comicType,
    required String title,
    required List<PreTranslationChapter> chapters,
    String cover = '',
  }) {
    if (!ImageTranslationService.isReadyForComic(cid, sourceKey) ||
        chapters.isEmpty) {
      return null;
    }
    var existing = currentTasks
        .where((t) => t.comicKey == '$cid@$sourceKey' && t.isRunning)
        .firstOrNull;
    if (existing != null) {
      return existing;
    }
    var task = PreTranslationTask(
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      cid: cid,
      sourceKey: sourceKey,
      comicType: comicType,
      title: title,
      cover: cover,
      chapters: chapters,
      createdAt: DateTime.now(),
    );
    currentTasks.insert(0, task);
    _saveActive();
    notifyListeners();
    unawaited(_run(task));
    return task;
  }

  /// Whether a running job exists for the comic (detail page badge).
  PreTranslationTask? runningTaskFor(String cid, String sourceKey) {
    return currentTasks
        .where((t) => t.comicKey == '$cid@$sourceKey' && t.isRunning)
        .firstOrNull;
  }

  /// Best-known progress of a chapter for a comic, looking first at a running
  /// job and then at the most recent finished job. Lets the chapter picker show
  /// a "translated" / progress marker even after the app restarts or the task
  /// moved to history, so already-done chapters are obvious and not re-queued
  /// blindly.
  PreTranslationChapter? chapterProgressFor(
    String cid,
    String sourceKey,
    String eid,
  ) {
    var comicKey = '$cid@$sourceKey';
    // A running/paused job owns the chapter: return it even before its page
    // count is known (total == 0) so the picker can show a "waiting" state for
    // queued-but-not-started chapters, not just active ones.
    for (var task in currentTasks) {
      if (task.comicKey != comicKey) continue;
      var chapter = task.chapters.where((c) => c.eid == eid).firstOrNull;
      // A per-chapter cancel leaves the chapter in the running job but no longer
      // being worked; fall through so the history/stored-text lookup can still
      // surface a "translated" marker if some pages were done before the cancel.
      if (chapter != null && !chapter.canceled) return chapter;
    }
    // Otherwise only report a finished chapter (all pages accounted for) so a
    // canceled/failed run does not masquerade as in-progress after restart.
    for (var task in historyTasks) {
      if (task.comicKey != comicKey) continue;
      var chapter = task.chapters.where((c) => c.eid == eid).firstOrNull;
      if (chapter != null &&
          chapter.total > 0 &&
          chapter.done + chapter.failed >= chapter.total) {
        return chapter;
      }
    }
    return null;
  }

  /// Live page counts for [chapter] of a comic: the committed counters plus a
  /// running job's finished-but-buffered groups.
  ({int done, int processed}) livePagesOf(
    String cid,
    String sourceKey,
    PreTranslationChapter chapter,
  ) {
    var task = runningTaskFor(cid, sourceKey);
    // Identity check, not eid: a per-chapter cancel makes chapterProgressFor
    // fall through to a history record for the same eid, and that record must
    // not be credited with the running job's buffered pages.
    if (task == null || !task.chapters.contains(chapter)) {
      return livePagesFor(chapter, null);
    }
    return livePagesFor(chapter, _activities[task.id]);
  }

  /// Credits [activity]'s buffered groups to [chapter] for display, when they
  /// belong to this chapter.
  ///
  /// Buffered pages cannot advance `done + failed` (that must stay a contiguous
  /// prefix for the resume cursor), but they are rendered and cached, so
  /// leaving them out makes the number sit still while work is plainly
  /// happening — which is what a slow head group looks like from the outside.
  /// Display only: never write these back into the chapter.
  @visibleForTesting
  static ({int done, int processed}) livePagesFor(
    PreTranslationChapter chapter,
    PreTranslationActivity? activity,
  ) {
    var committed = (
      done: chapter.done,
      processed: chapter.done + chapter.failed,
    );
    if (activity == null || activity.chapterEid != chapter.eid) {
      return committed;
    }
    return (
      done: committed.done + activity.bufferedDone,
      processed: committed.processed + activity.bufferedPages,
    );
  }

  /// Whether a chapter belongs to a currently running/paused job (so the picker
  /// can distinguish "queued/among this run" from a finished-in-history one).
  bool isChapterActive(String cid, String sourceKey, String eid) {
    var comicKey = '$cid@$sourceKey';
    for (var task in currentTasks) {
      if (task.comicKey != comicKey) continue;
      if (task.chapters.any((c) => c.eid == eid && !c.canceled)) return true;
    }
    return false;
  }

  void cancel(String id) {
    _canceledIds.add(id);
    var task = currentTasks.where((t) => t.id == id).firstOrNull;
    if (task == null) {
      notifyListeners();
      return;
    }
    task.status = PreTranslationTaskStatus.canceled;
    _moveToHistory(task);
    if (!_runningIds.contains(id)) {
      _canceledIds.remove(id);
    }
    notifyListeners();
  }

  /// Cancels just one chapter of a still-running job, leaving the other
  /// chapters to keep translating. The chapter is flagged [PreTranslationChapter.canceled]
  /// so both the forward pass and the retry pass skip it; an in-flight chapter
  /// stops at the next group boundary. If every remaining chapter is now
  /// canceled (or already finished), the whole job is canceled so it doesn't
  /// linger as "running" with nothing left to do.
  void cancelChapter(String taskId, String eid) {
    var task = currentTasks.where((t) => t.id == taskId).firstOrNull;
    if (task == null) return;
    var chapter = task.chapters.where((c) => c.eid == eid).firstOrNull;
    if (chapter == null || chapter.canceled) return;
    chapter.canceled = true;
    // If nothing is left to do, cancel the whole job. "Left to do" = a chapter
    // that isn't canceled and isn't already fully processed.
    var hasPending = task.chapters.any((c) {
      if (c.canceled) return false;
      return c.total <= 0 || (c.done + c.failed) < c.total;
    });
    if (!hasPending) {
      cancel(taskId);
      return;
    }
    _saveActive();
    notifyListeners();
  }

  /// Pauses a running pre-translation job. The worker loop checks this state
  /// between pages and waits until [resume] is called or the job is canceled.
  void pause(String id) {
    var task = currentTasks.where((t) => t.id == id).firstOrNull;
    if (task == null || !task.isRunning) return;
    task.status = PreTranslationTaskStatus.paused;
    _saveActive();
    notifyListeners();
  }

  /// Resumes a paused pre-translation job.
  void resume(String id) {
    var task = currentTasks.where((t) => t.id == id).firstOrNull;
    if (task == null || task.status != PreTranslationTaskStatus.paused) return;
    task.status = PreTranslationTaskStatus.running;
    _saveActive();
    notifyListeners();
    if (!_runningIds.contains(id)) {
      unawaited(_run(task));
    }
  }

  /// Manually re-runs the failed pages of a job. Works on a running job (the
  /// running loop's own auto-retry already covers it, so this is mainly for a
  /// finished one) or a finished/failed job in history: the job is moved back
  /// to the active list, set running, and re-driven — [_run]'s forward loop
  /// no-ops on already-processed chapters, then [_retryFailedPasses] re-runs
  /// just the failed pages. Succeeded pages are never re-requested (they skip
  /// via hasRenderedPage). Does nothing if the job has no failures.
  void retryFailed(String id) {
    var task =
        currentTasks.where((t) => t.id == id).firstOrNull ??
        historyTasks.where((t) => t.id == id).firstOrNull;
    if (task == null || !task.hasFailures) return;
    if (_runningIds.contains(task.id)) return;
    if (historyTasks.remove(task)) {
      currentTasks.insert(0, task);
    }
    task.status = PreTranslationTaskStatus.running;
    task.finishedAt = null;
    _canceledIds.remove(task.id);
    _saveActive();
    notifyListeners();
    unawaited(_run(task));
  }

  /// Applies one finished group's counts, keeping the display channel in step.
  ///
  /// The group leaves [activity]'s in-flight map and its pages become buffered
  /// credit; when [committer] releases a contiguous run, those pages move out of
  /// the buffer and into the chapter counters. Every group's pages therefore
  /// enter the buffer exactly once and leave exactly once, so the live figures
  /// never double-count a group and never dip while one waits behind a slower
  /// predecessor. A group that is abandoned instead of committed never gets
  /// here, so its in-flight credit is simply dropped — which is correct, since
  /// a resume will redo it.
  @visibleForTesting
  static void applyGroupResult(
    OrderedGroupCommitter committer,
    PreTranslationChapter chapter,
    PreTranslationActivity? activity,
    int groupIndex,
    GroupResult result,
  ) {
    activity?.groups.remove(groupIndex);
    if (activity != null) {
      activity.bufferedDone += result.done;
      activity.bufferedFailed += result.failed;
    }
    for (var r in committer.record(groupIndex, result)) {
      chapter.done += r.done;
      chapter.failed += r.failed;
      chapter.failedPages.addAll(r.failedPages);
      if (activity != null) {
        activity.bufferedDone -= r.done;
        activity.bufferedFailed -= r.failed;
      }
    }
  }

  /// How many pre-translation groups may be in flight at once. Bounded by the
  /// LLM concurrency setting (the pipeline's scarcest shared resource); the
  /// per-source image gate and OCR worker pool further shape actual parallelism.
  @visibleForTesting
  static int pipelineConcurrencyFor(
    TranslationPerformanceValues performance, {
    required bool isMobile,
    required String sourceLang,
    required bool hasJapaneseModel,
  }) {
    if (isMobile &&
        (sourceLang == 'ja' || (sourceLang == 'auto' && hasJapaneseModel))) {
      return 1;
    }
    return performance.llmConcurrency.clamp(1, 4);
  }

  /// Ceiling for fetching one page's bytes. Generous enough for a large page on
  /// a slow connection, but finite so a stalled transfer fails the page instead
  /// of holding an image-concurrency slot forever.
  static const _pageFetchTimeout = Duration(minutes: 2);

  /// Backstop for waiting on an image slot, not a congestion limit — queueing
  /// behind other pages is normal. Set far above any legitimate wait so it only
  /// fires when a slot was genuinely never released.
  static const _slotWaitBackstop = Duration(minutes: 30);

  // -------------------------------------------------------------------------
  // Persistence
  // -------------------------------------------------------------------------

  static const _activeKey = 'pre_translation_active_tasks';

  static const _historyKey = 'pre_translation_task_history';

  DateTime _lastSave = DateTime.fromMillisecondsSinceEpoch(0);

  /// Resumes jobs interrupted by app termination. Called once at startup.
  void resumePendingTasks() {
    for (var task in currentTasks.toList()) {
      if (task.isRunning && !_runningIds.contains(task.id)) {
        unawaited(_run(task));
      }
    }
  }

  void clearHistory() {
    historyTasks.clear();
    _saveHistory();
    notifyListeners();
  }

  /// Resets the pre-translation status the chapter picker reads from, so that
  /// after the user clears all translation results the "translated" ticks and
  /// progress markers go away too. Finished/canceled/failed jobs (history) are
  /// dropped entirely; a still-running job keeps running but its counters are
  /// zeroed so its chapters re-count from scratch against the now-empty cache.
  void clearAllChapterStatus() {
    historyTasks.clear();
    for (var task in currentTasks) {
      for (var c in task.chapters) {
        c.done = 0;
        c.failed = 0;
        c.total = 0;
        c.canceled = false;
        c.failedPages.clear();
      }
    }
    _saveActive();
    _saveHistory();
    notifyListeners();
  }

  /// Resets the recorded pre-translation status of specific chapters of a comic
  /// (used by the picker's selection-based re-translate). Zeroes their counters
  /// in both history and any running job so the picker stops showing them as
  /// "translated" and a fresh run re-counts them from scratch against the now
  /// cleared cache.
  void resetChapterStatus(String cid, String sourceKey, Set<String> eids) {
    if (eids.isEmpty) return;
    var comicKey = '$cid@$sourceKey';
    for (var task in [...historyTasks, ...currentTasks]) {
      if (task.comicKey != comicKey) continue;
      for (var c in task.chapters) {
        if (eids.contains(c.eid)) {
          c.done = 0;
          c.failed = 0;
          c.total = 0;
          c.canceled = false;
          c.failedPages.clear();
        }
      }
    }
    _saveActive();
    _saveHistory();
    notifyListeners();
  }

  /// Resets the recorded pre-translation status of every chapter of one comic
  /// (used by the detail page's whole-comic re-translate). Drops that comic's
  /// finished history entries and zeroes any running job's counters so the
  /// picker's "translated" ticks for it clear, leaving other comics untouched.
  void resetComicStatus(String cid, String sourceKey) {
    var comicKey = '$cid@$sourceKey';
    historyTasks.removeWhere((t) => t.comicKey == comicKey);
    for (var task in currentTasks) {
      if (task.comicKey != comicKey) continue;
      for (var c in task.chapters) {
        c.done = 0;
        c.failed = 0;
        c.total = 0;
        c.canceled = false;
        c.failedPages.clear();
      }
    }
    _saveActive();
    _saveHistory();
    notifyListeners();
  }

  void removeTask(String id) {
    historyTasks.removeWhere((t) => t.id == id);
    _saveHistory();
    notifyListeners();
  }
}

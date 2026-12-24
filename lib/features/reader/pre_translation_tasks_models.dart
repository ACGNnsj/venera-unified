part of 'pre_translation_tasks.dart';

enum PreTranslationTaskStatus { running, paused, completed, canceled, failed }

/// One chapter queued for background pre-translation.
class PreTranslationChapter {
  PreTranslationChapter({
    required this.eid,
    required this.title,
    this.total = 0,
    this.done = 0,
    this.failed = 0,
    this.canceled = false,
    Set<int>? failedPages,
  }) : failedPages = failedPages ?? <int>{};

  /// Source chapter id (the eid passed to loadComicPages / image keys). For a
  /// comic without chapters this is '0'.
  final String eid;
  final String title;

  /// Page count, resolved lazily when the chapter starts.
  int total;
  int done;
  int failed;

  /// Set when the user cancels just this chapter of a still-running job. The
  /// worker loop skips a canceled chapter (both the forward pass and the retry
  /// pass), so the rest of the job keeps going. Not persisted as "running": a
  /// canceled chapter is simply left where it stopped and never resumed.
  bool canceled;

  /// Indices (into the resolved page-key list) of the pages that failed this
  /// run, so a retry can re-run exactly those and leave the succeeded pages
  /// alone. Kept in lockstep with [failed]: a page enters here when it fails
  /// and leaves when a retry succeeds, so `failedPages.length == failed` for a
  /// chapter recorded by the current version. Persisted so a retry survives a
  /// restart. Older persisted tasks lack it (empty set) — a retry then falls
  /// back to re-scanning the whole chapter, which is cheap because rendered
  /// pages skip via hasRenderedPage.
  final Set<int> failedPages;

  Map<String, dynamic> toJson() => {
    'eid': eid,
    'title': title,
    'total': total,
    'done': done,
    'failed': failed,
    'canceled': canceled,
    'failedPages': failedPages.toList(),
  };

  factory PreTranslationChapter.fromJson(Map<String, dynamic> json) {
    return PreTranslationChapter(
      eid: json['eid']?.toString() ?? '0',
      title: json['title']?.toString() ?? '',
      total: json['total'] ?? 0,
      done: json['done'] ?? 0,
      failed: json['failed'] ?? 0,
      canceled: json['canceled'] == true,
      failedPages: (json['failedPages'] as List? ?? [])
          .map((e) => e is int ? e : int.tryParse('$e'))
          .whereType<int>()
          .toSet(),
    );
  }
}

/// A background job that pre-translates selected chapters of one comic so the
/// rendered pages are cached before the user opens the reader.
///
/// It reuses [ImageTranslationService.translateOne] and therefore writes to
/// the exact cache keys the reader reads from — a pre-translated page shows
/// instantly with no in-reader wait.
class PreTranslationTask {
  PreTranslationTask({
    required this.id,
    required this.cid,
    required this.sourceKey,
    required this.comicType,
    required this.title,
    required this.chapters,
    required this.createdAt,
    this.cover = '',
    this.status = PreTranslationTaskStatus.running,
    this.finishedAt,
  });

  final String id;
  final String cid;
  final String sourceKey;
  final ComicType comicType;
  final String title;
  final String cover;
  final List<PreTranslationChapter> chapters;
  final DateTime createdAt;
  PreTranslationTaskStatus status;
  DateTime? finishedAt;

  String get comicKey => '$cid@$sourceKey';

  /// This comic's own language pair + text-removal mode. Resolved live, exactly
  /// like [ImageTranslationService.cacheKeyFor] does, so the config and the
  /// cache keys a job writes to always describe the same generation.
  TranslationConfig get config => TranslationConfig.of(cid, sourceKey);

  bool get isRunning => status == PreTranslationTaskStatus.running;

  int get total => chapters.fold(0, (sum, c) => sum + c.total);
  int get done => chapters.fold(0, (sum, c) => sum + c.done);
  int get failed => chapters.fold(0, (sum, c) => sum + c.failed);

  /// Whether any chapter has failed pages that could be retried. A canceled
  /// chapter is excluded: both the forward loop and the retry sweep skip it, so
  /// its failures are unreachable and offering a retry for them would do
  /// nothing. Re-running such a chapter goes through the picker's re-translate.
  bool get hasFailures => chapters.any((c) => !c.canceled && c.failed > 0);

  /// Overall progress across the whole job, weighted by chapters rather than
  /// pages. Each chapter contributes an equal 1/N slice; a chapter whose page
  /// count is not resolved yet (total == 0) counts as 0% until it starts, and a
  /// fully processed chapter counts as 100%. This keeps the percentage
  /// representative of the entire comic (all selected chapters), and monotonic,
  /// instead of tracking only the page counts of chapters that have already
  /// begun — which made the earlier page-based ratio jump around as new
  /// chapters resolved their totals.
  double get progress {
    if (chapters.isEmpty) return 0;
    var sum = 0.0;
    for (var c in chapters) {
      if (c.total <= 0) continue;
      sum += ((c.done + c.failed) / c.total).clamp(0.0, 1.0);
    }
    return sum / chapters.length;
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'cid': cid,
    'sourceKey': sourceKey,
    'comicType': comicType.value,
    'title': title,
    'cover': cover,
    'createdAt': createdAt.toIso8601String(),
    'finishedAt': finishedAt?.toIso8601String(),
    'status': status.name,
    'chapters': chapters.map((c) => c.toJson()).toList(),
  };

  factory PreTranslationTask.fromJson(Map<String, dynamic> json) {
    return PreTranslationTask(
      id: json['id']?.toString() ?? '',
      cid: json['cid']?.toString() ?? '',
      sourceKey: json['sourceKey']?.toString() ?? '',
      comicType: ComicType(json['comicType'] ?? 0),
      title: json['title']?.toString() ?? '',
      cover: json['cover']?.toString() ?? '',
      createdAt: DateTime.tryParse(json['createdAt'] ?? '') ?? DateTime.now(),
      finishedAt: DateTime.tryParse(json['finishedAt'] ?? ''),
      status: PreTranslationTaskStatus.values.firstWhere(
        (e) => e.name == json['status'],
        orElse: () => PreTranslationTaskStatus.completed,
      ),
      chapters: (json['chapters'] as List? ?? [])
          .whereType<Map>()
          .map(
            (e) => PreTranslationChapter.fromJson(Map<String, dynamic>.from(e)),
          )
          .toList(),
    );
  }
}

/// Live view of one in-flight page group.
///
/// Never persisted and never folded into [PreTranslationChapter.done] /
/// `failed`: the resume cursor is `done + failed` and requires those to stay a
/// contiguous *committed* prefix, so a per-page stage change must not touch
/// them. This is the parallel, display-only channel instead.
class PreTranslationGroupActivity {
  PreTranslationGroupActivity({required this.index, required this.pageCount});

  /// Group order within the chapter, which is also its commit order.
  final int index;
  final int pageCount;
  TranslationStage stage = TranslationStage.fetching;

  /// Pages of this group already accounted for, in page units and weighted by
  /// the phase each page has reached — so a group that is minutes from
  /// committing still reads as partial progress rather than as nothing.
  double completedPages = 0;
}

/// What a running job is doing right now, beyond its committed counters.
class PreTranslationActivity {
  /// 1-based index of the chapter being processed; 0 before the first starts.
  int chapterIndex = 0;
  String chapterTitle = '';

  /// eid of the chapter being processed, so a per-chapter display can tell
  /// whether [bufferedPages] belongs to it.
  String chapterEid = '';

  final Map<int, PreTranslationGroupActivity> groups = {};

  /// Pages of groups that finished and handed their counts to the committer,
  /// but which are still buffered behind an earlier, slower group.
  ///
  /// These pages are genuinely rendered and cached; only the resume cursor
  /// cannot move past them yet, because `done + failed` has to stay a
  /// contiguous prefix. Keeping them here lets the display credit real work
  /// without touching the chapter counters. Reset per chapter, since each
  /// chapter gets its own committer.
  int bufferedDone = 0;
  int bufferedFailed = 0;

  int get bufferedPages => bufferedDone + bufferedFailed;

  /// Pages settled for display: committed plus buffered. Never write this back
  /// into [PreTranslationChapter.done] — that would break the resume cursor.
  int liveDone(PreTranslationTask task) => task.done + bufferedDone;

  int liveFailed(PreTranslationTask task) => task.failed + bufferedFailed;

  /// Pages the job is finished with, successes and failures alike — the same
  /// set [PreTranslationTask.progress] counts. Page counters must report this
  /// rather than [liveDone], or a failed page freezes the number while the bar
  /// keeps advancing.
  int liveProcessed(PreTranslationTask task) =>
      liveDone(task) + liveFailed(task);

  /// Stage of the lowest-numbered live group. Counts commit in group order, so
  /// that group is the one holding the cursor — it answers "why hasn't the
  /// number moved" better than whichever group changed stage most recently.
  TranslationStage? get headStage {
    PreTranslationGroupActivity? head;
    for (var g in groups.values) {
      if (head == null || g.index < head.index) head = g;
    }
    return head?.stage;
  }

  /// How many live groups sit in each stage, for the expanded breakdown.
  Map<TranslationStage, int> get stageCounts {
    var counts = <TranslationStage, int>{};
    for (var g in groups.values) {
      counts[g.stage] = (counts[g.stage] ?? 0) + 1;
    }
    return counts;
  }

  /// Pages finished inside groups that have not committed yet, weighted by how
  /// far each in-flight page has got, plus whole groups already waiting on the
  /// committer.
  double get uncommittedPages =>
      bufferedPages +
      groups.values.fold(0.0, (sum, g) => sum + g.completedPages);

  /// [PreTranslationTask.progress] plus those uncommitted pages. A group of
  /// 4-8 pages commits its counts at once, so the committed value can sit
  /// still for minutes — long enough to read as a stalled job. Falls back to
  /// the committed value whenever the running chapter is unknown or its page
  /// count is not resolved yet.
  double liveProgress(PreTranslationTask task) {
    var base = task.progress;
    var index = chapterIndex - 1;
    if (index < 0 || index >= task.chapters.length) return base;
    var chapter = task.chapters[index];
    if (chapter.total <= 0) return base;
    var extra = (uncommittedPages / chapter.total).clamp(0.0, 1.0);
    return (base + extra / task.chapters.length).clamp(0.0, 1.0);
  }
}

/// Per-source image-fetch concurrency for pre-translation. The effective limit
/// is min(user setting, AIMD estimate); AIMD halves on a 429/503 from the image
/// host and grows back on success, so a rate-limiting host is backed off
/// automatically without the user tuning anything.
class _ImageRateLimit {
  static final aimd = AimdController(min: 1, max: 6);
  static final gate = ConcurrencyGate((bucket) {
    var userMax = TranslationPerformanceConfig.effective.imageConcurrency.clamp(
      1,
      6,
    );
    return math.min(userMax, aimd.limitFor(bucket));
  });
}

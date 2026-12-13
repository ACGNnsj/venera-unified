import 'image_position.dart';

class WaterfallImageRef {
  final ReaderImagePosition position;
  final String imageKey;
  final bool isFirstInSegment;

  const WaterfallImageRef({
    required this.position,
    required this.imageKey,
    this.isFirstInSegment = false,
  });
}

class WaterfallChapterSegment {
  final int chapter;
  final String eid;
  final List<String> images;
  final Set<int> cached = {};

  WaterfallChapterSegment({
    required this.chapter,
    required this.eid,
    required this.images,
  });
}

/// Read access for view adapters; chapter insertion/reset belongs to the owner.
abstract interface class WaterfallFlowView {
  List<WaterfallChapterSegment> get segments;
  bool get isEmpty;
  int get imageCount;
  int? get firstChapter;
  int? get lastChapter;
  WaterfallChapterSegment? segmentOfChapter(int chapter);
  WaterfallImageRef? imageRefAt(int index);
  int? imageIndexOf(ReaderImagePosition position);
}

class WaterfallChapterFlow implements WaterfallFlowView {
  WaterfallChapterFlow({List<WaterfallChapterSegment>? segments}) {
    if (segments != null) {
      _segments.addAll(segments);
    }
  }

  final _segments = <WaterfallChapterSegment>[];

  // Cached prefix offsets / chapter index, invalidated on every mutation.
  // ponytail: rebuild O(S) on first use after mutation, at most once per
  // mutation burst; update-in-place would need per-segment dirty tracking.
  List<int>? _prefix;
  Map<int, int>? _chapterIndex;
  int? _totalImages;

  @override
  List<WaterfallChapterSegment> get segments => List.unmodifiable(_segments);

  @override
  bool get isEmpty => _segments.isEmpty;

  void _ensureCache() {
    if (_prefix != null) return;
    final prefix = List<int>.filled(_segments.length + 1, 0);
    final index = <int, int>{};
    for (var i = 0; i < _segments.length; i++) {
      prefix[i + 1] = prefix[i] + _segments[i].images.length;
      index.putIfAbsent(_segments[i].chapter, () => i);
    }
    _prefix = prefix;
    _chapterIndex = index;
    _totalImages = prefix.last;
  }

  @override
  int get imageCount {
    _ensureCache();
    return _totalImages!;
  }

  @override
  int? get firstChapter => _segments.firstOrNull?.chapter;

  @override
  int? get lastChapter => _segments.lastOrNull?.chapter;

  @override
  WaterfallChapterSegment? segmentOfChapter(int chapter) {
    _ensureCache();
    final i = _chapterIndex![chapter];
    return i == null ? null : _segments[i];
  }

  @override
  WaterfallImageRef? imageRefAt(int index) {
    if (index <= 0) return null;
    _ensureCache();
    final prefix = _prefix!;
    if (index > prefix.last) return null;
    var lo = 0;
    var hi = _segments.length - 1;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (prefix[mid + 1] >= index) {
        hi = mid;
      } else {
        lo = mid + 1;
      }
    }
    final segment = _segments[lo];
    final remaining = index - prefix[lo];
    return WaterfallImageRef(
      position: ReaderImagePosition(
        chapter: segment.chapter,
        imageNumber: remaining,
        chapterId: segment.eid,
      ),
      imageKey: segment.images[remaining - 1],
      isFirstInSegment: remaining == 1,
    );
  }

  @override
  int? imageIndexOf(ReaderImagePosition position) {
    if (position.imageNumber <= 0) return null;
    _ensureCache();
    final i = _chapterIndex![position.chapter];
    if (i == null) return null;
    final segment = _segments[i];
    if (segment.eid != position.chapterId ||
        position.imageNumber > segment.images.length) {
      return null;
    }
    return _prefix![i] + position.imageNumber;
  }

  bool shouldLoadAfter({
    required int current,
    required int threshold,
    required int maxChapter,
  }) {
    if (_segments.isEmpty) return false;
    if (imageCount - current >= threshold) return false;
    return _segments.last.chapter < maxChapter;
  }

  bool shouldLoadBefore({required int current, required int threshold}) {
    if (_segments.isEmpty) return false;
    if (current > threshold) return false;
    return _segments.first.chapter > 1;
  }

  void addAfter(WaterfallChapterSegment segment) {
    if (_segments.any((item) => item.chapter == segment.chapter)) return;
    _segments.add(segment);
    _segments.sort((a, b) => a.chapter.compareTo(b.chapter));
    _invalidateCache();
  }

  int addBefore(WaterfallChapterSegment segment) {
    if (_segments.any((item) => item.chapter == segment.chapter)) return 0;
    _segments.add(segment);
    _segments.sort((a, b) => a.chapter.compareTo(b.chapter));
    _invalidateCache();
    return segment.images.length;
  }

  void reset(WaterfallChapterSegment segment) {
    _segments
      ..clear()
      ..add(segment);
    _invalidateCache();
  }

  void _invalidateCache() {
    _prefix = null;
    _chapterIndex = null;
    _totalImages = null;
  }
}

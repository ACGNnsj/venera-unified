import 'package:venera_unified/foundation/reader_border_crop.dart';

/// Whether the continuous view must be rebuilt for [next].
///
/// The waterfall layout is cached in the view segments, so the page margin has
/// to be compared by value.
bool continuousDataChanged(
  ReaderContinuousData old,
  ReaderContinuousData next,
) =>
    old.comicId != next.comicId ||
    old.sourceKey != next.sourceKey ||
    old.maxChapter != next.maxChapter ||
    old.crossChapter != next.crossChapter ||
    old.pageMargin != next.pageMargin ||
    old.borderCrop != next.borderCrop;

/// Settings and comic identity captured for one continuous-view build.
/// Active chapter/content remain in the injected navigation controller.
class ReaderContinuousData {
  const ReaderContinuousData({
    required this.vertical,
    required this.reverse,
    required this.crossChapter,
    required this.firstChapter,
    required this.lastChapter,
    required this.maxChapter,
    required this.preloadCount,
    required this.splitWideImages,
    required this.invertSplit,
    required this.scrollSpeed,
    required this.limitImageWidth,
    required this.sideMargin,
    required this.doubleTapCollect,
    required this.centerLongPressZoom,
    required this.sourceKey,
    required this.comicId,
    this.showImageDimensions = false,
    this.showChapterDividers = true,
    this.pageMargin = 0,
    this.decodePixelBudget,
    this.cropWhiteBorders = false,
    this.borderCrop = ReaderBorderCrop.off,
  });

  final bool vertical;
  final bool reverse;
  final bool crossChapter;
  final bool firstChapter;
  final bool lastChapter;
  final int maxChapter;
  final int preloadCount;
  final bool splitWideImages;
  final bool invertSplit;
  final double scrollSpeed;
  final bool limitImageWidth;
  final double sideMargin;
  final bool doubleTapCollect;
  final bool centerLongPressZoom;
  final String? sourceKey;
  final String comicId;
  final bool showImageDimensions;
  final bool showChapterDividers;
  final int? decodePixelBudget;
  final bool cropWhiteBorders;
  final ReaderBorderCrop borderCrop;

  /// Fraction of the viewport reserved on each side across the scrolling
  /// axis, mirroring prime's readerPageMargin. Zero disables the margin.
  final double pageMargin;
}

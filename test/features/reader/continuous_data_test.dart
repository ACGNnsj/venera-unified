import 'package:flutter_test/flutter_test.dart';
import 'package:venera_unified/features/reader/continuous_data.dart';

ReaderContinuousData _data({
  String comicId = 'comic',
  double pageMargin = 0,
  double sideMargin = 0,
  bool limitImageWidth = false,
}) => ReaderContinuousData(
  vertical: true,
  reverse: false,
  crossChapter: false,
  firstChapter: true,
  lastChapter: false,
  maxChapter: 1,
  preloadCount: 1,
  splitWideImages: false,
  invertSplit: false,
  scrollSpeed: 1,
  limitImageWidth: limitImageWidth,
  sideMargin: sideMargin,
  doubleTapCollect: false,
  centerLongPressZoom: false,
  sourceKey: 'source',
  comicId: comicId,
  pageMargin: pageMargin,
);

void main() {
  test('identical continuous data needs no rebuild', () {
    expect(continuousDataChanged(_data(), _data()), isFalse);
  });

  test('a new page margin rebuilds the continuous view', () {
    expect(continuousDataChanged(_data(), _data(pageMargin: 0.2)), isTrue);
  });

  test('a new side margin rebuilds the continuous view', () {
    expect(continuousDataChanged(_data(), _data(sideMargin: 5)), isTrue);
  });

  test('a new image width cap rebuilds the continuous view', () {
    expect(
      continuousDataChanged(_data(), _data(limitImageWidth: true)),
      isTrue,
    );
  });

  test('a new comic rebuilds the continuous view', () {
    expect(continuousDataChanged(_data(), _data(comicId: 'other')), isTrue);
  });
}

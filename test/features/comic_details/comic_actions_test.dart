import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:venera_unified/features/comic_details/actions.dart';
import 'package:venera_unified/features/comic_source/comic_source_api.dart';
import 'package:venera_unified/features/history/history_api.dart';

void main() {
  test('continue reading uses the freshest history', () {
    final actions = _Actions(_history(chapter: 1, page: 1))
      ..latest = _history(chapter: 4, page: 12, group: 2);
    actions.continueRead();
    expect(actions.target, (chapter: 4, page: 12, group: 2));
  });

  test('a second read while the reader is open is ignored', () async {
    final actions = _Actions(null);
    final gate = Completer<void>();
    actions.gate = gate;
    actions.read(1, 1, null);
    actions.read(2, 2, null);
    expect(actions.opens, 1);
    gate.complete();
    await Future<void>.delayed(Duration.zero);
    actions.read(3, 3, null);
    expect(actions.opens, 2);
  });

  test('a failed open does not lock the page', () {
    final actions = _Actions(null)..throwOnOpen = true;
    expect(() => actions.read(1, 1, null), throwsA(isA<StateError>()));
    actions.throwOnOpen = false;
    actions.read(1, 1, null);
    expect(actions.opens, 1);
  });
}

History _history({required int chapter, required int page, int? group}) =>
    History.fromMap({
      'id': 'book',
      'type': 0,
      'time': 1000,
      'title': 'Book',
      'subtitle': '',
      'cover': '',
      'ep': chapter,
      'page': page,
      'chapter_group': group,
    });

class _Actions extends Fake with ComicPageActions {
  _Actions(this.history);

  @override
  final History? history;

  @override
  ComicDetails get comic => ComicDetails.fromJson(const {
    'title': 'Book',
    'cover': '',
    'sourceKey': 'test',
    'comicId': 'book',
  });

  @override
  void onReadEnd() {}

  History? latest;
  Completer<void>? gate;
  bool throwOnOpen = false;
  int opens = 0;

  ({int? chapter, int? page, int? group})? target;

  @override
  History? latestHistory() => latest ?? history;

  @override
  Future<void> openReader(int? ep, int? page, int? group) {
    if (throwOnOpen) throw StateError('cannot open the reader');
    opens++;
    target = (chapter: ep, page: page, group: group);
    return gate?.future ?? Future<void>.value();
  }
}

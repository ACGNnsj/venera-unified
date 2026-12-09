import 'package:flutter_test/flutter_test.dart';
import 'package:venera_unified/features/comic_details/actions.dart';
import 'package:venera_unified/features/comic_source/comic_source_api.dart';
import 'package:venera_unified/features/history/history_api.dart';

void main() {
  test('continue reading without history uses the first chapter and page', () {
    final actions = _Actions(null)..continueRead();
    expect(actions.target, (chapter: 1, page: 1, group: null));
  });

  for (final page in [2, 1001]) {
    test('continue reading preserves an absent group at page $page', () {
      final history = _history(chapter: 1, page: page);
      final actions = _Actions(history)..continueRead();
      expect(actions.target, (chapter: 1, page: page, group: null));
      expect(history.group, isNull);
      expect(history.page, page);
    });
  }

  test('continue reading preserves legacy flattened chapter coordinates', () {
    final actions = _Actions(_history(chapter: 21, page: 162))..continueRead();
    expect(actions.target, (chapter: 21, page: 162, group: null));
  });

  test('continue reading preserves group-relative chapter coordinates', () {
    final actions = _Actions(_history(chapter: 2, page: 3, group: 4))
      ..continueRead();
    expect(actions.target, (chapter: 2, page: 3, group: 4));
  });

  test('continue reading follows the chapter id after a reorder', () {
    // Saved as the second chapter of the old catalog, now third.
    final history = _history(chapter: 2, page: 5, chapterId: 'b');
    final actions = _Actions(
      history,
      catalog: const ComicChapters({'new': 'New', 'a': 'A', 'b': 'B'}),
    )..continueRead();
    expect(actions.target, (chapter: 3, page: 5, group: null));
  });

  test(
    'continue reading does not open a different chapter when it is gone',
    () {
      final history = _history(chapter: 2, page: 5, chapterId: 'gone');
      expect(
        continueReadingTarget(
          history: history,
          chapters: const ComicChapters({'a': 'A', 'b': 'B'}),
        ),
        isNull,
      );
      // The saved row is kept so a restored catalog resumes it.
      expect(history.chapterId, 'gone');
      expect(history.page, 5);
    },
  );
}

History _history({
  required int chapter,
  required int page,
  int? group,
  String? chapterId,
}) => History.fromMap({
  'id': 'book',
  'type': 0,
  'time': 1000,
  'title': 'Book',
  'subtitle': '',
  'cover': '',
  'ep': chapter,
  'page': page,
  'chapter_group': group,
  'chapter_id': chapterId,
});

class _Actions extends Fake with ComicPageActions {
  _Actions(this.history, {this.catalog});

  @override
  final History? history;

  final ComicChapters? catalog;

  @override
  ComicDetails get comic => ComicDetails.fromJson({
    'title': 'Book',
    'cover': '',
    'sourceKey': 'test',
    'comicId': 'book',
    if (catalog != null) 'chapters': _rawChapters(catalog!),
  });

  ({int? chapter, int? page, int? group})? target;

  @override
  void read([int? ep, int? page, int? group]) {
    target = (chapter: ep, page: page, group: group);
  }
}

/// ComicDetails only accepts the serialized chapter shape.
Object _rawChapters(ComicChapters chapters) => chapters.isGrouped
    ? <String, Map<String, String>>{
        for (var i = 0; i < chapters.groupCount; i++)
          chapters.groups.elementAt(i): chapters.getGroupByIndex(i),
      }
    : <String, String>{
        for (final entry in chapters.allChapters.entries)
          entry.key: entry.value,
      };

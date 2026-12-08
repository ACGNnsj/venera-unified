import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:venera_unified/features/history/image_favorite_actions.dart';
import 'package:venera_unified/features/history/image_favorites_models.dart';
import 'package:venera_unified/features/history/image_favorites_repository.dart';
import 'package:venera_unified/features/image_favorites/image_favorite_place.dart';

ImageFavoritesEp _chapter(String eid, int ep, {String? name}) =>
    ImageFavoritesEp(
      eid,
      ep,
      [
        ImageFavorite(
          2,
          'key-$eid',
          null,
          eid,
          'comic',
          ep,
          'source',
          name ?? 'Chapter $eid',
        ),
      ],
      name ?? 'Chapter $eid',
      20,
    );

ImageFavoritesComic _comic(List<ImageFavoritesEp> chapters) =>
    ImageFavoritesComic(
      'comic',
      chapters,
      'Title',
      'source',
      const [],
      const [],
      DateTime(2026),
      '',
      const {},
      '',
      20,
    );

ImageFavoriteInput _input({
  String eid = 'b',
  int ep = 2,
  int page = 3,
  List<String> ids = const [],
  List<String> titles = const [],
}) => ImageFavoriteInput(
  id: 'comic',
  sourceKey: 'source',
  eid: eid,
  ep: ep,
  epName: 'Current $eid',
  title: 'Title',
  subtitle: '',
  author: '',
  tags: const [],
  translatedTags: const [],
  maxPage: 20,
  page: page,
  imageKey: 'new-$eid-$page',
  coverKey: 'cover-$eid',
  chapterIds: ids,
  chapterTitles: titles,
);

void main() {
  test('saved chapters and images follow ids after insertion and moves', () {
    final comic = _comic([_chapter('a', 1), _chapter('b', 3)]);

    expect(
      comic.remapChaptersById(
        ['b', 'new', 'a'],
        ['Current B', 'New', 'Current A'],
      ),
      ImageFavoriteRemap.remapped,
    );
    expect(comic.imageFavoritesEp.map((e) => (e.eid, e.ep)), [
      ('a', 3),
      ('b', 1),
    ]);
    final b = comic.imageFavoritesEp.singleWhere((e) => e.eid == 'b');
    expect(b.epName, 'Current B');
    expect(b.imageFavorites.single.ep, 1);
    expect(b.imageFavorites.single.epName, 'Current B');
    expect(b.imageFavorites.single.page, 2);
  });

  test('missing and empty ids stay in place unless any target collides', () {
    final comic = _comic([
      _chapter('', 1),
      _chapter('gone', 2),
      _chapter('b', 3),
    ]);
    expect(
      comic.remapChaptersById(
        ['other', 'new', 'replacement', 'b'],
        ['Other', 'New', 'Replacement', 'Current B'],
      ),
      ImageFavoriteRemap.remapped,
    );
    expect(comic.imageFavoritesEp.map((e) => (e.eid, e.ep)), [
      ('', 1),
      ('gone', 2),
      ('b', 4),
    ]);
  });

  test('a target collision leaves the entire original batch unchanged', () {
    final comic = _comic([_chapter('gone', 1), _chapter('b', 2)]);
    final before = comic.imageFavoritesEp
        .expand((e) => e.imageFavorites)
        .map((image) => (image.eid, image.ep, image.epName))
        .toList();

    expect(
      comic.remapChaptersById(['b', 'other'], ['B', 'Other']),
      ImageFavoriteRemap.conflict,
    );
    expect(comic.imageFavoritesEp.map((e) => (e.eid, e.ep)), [
      ('gone', 1),
      ('b', 2),
    ]);
    expect(
      comic.imageFavoritesEp
          .expand((e) => e.imageFavorites)
          .map((image) => (image.eid, image.ep, image.epName)),
      before,
    );
  });

  test('a comic without source chapters keeps saved positions', () {
    final comic = _comic([_chapter('saved', 2)]);
    expect(
      comic.remapChaptersById(const [], const []),
      ImageFavoriteRemap.unchanged,
    );
    expect(comic.imageFavoritesEp.single.ep, 2);
  });

  test('collection remaps before matching the current position', () {
    final stored = _comic([_chapter('a', 1)]);
    var saves = 0;
    final service = ImageFavoriteActions(
      findComic: (_, _) => stored,
      save: (_) => saves++,
      remove: (_) {},
    );

    expect(
      service.toggle(
        _input(
          eid: 'a',
          ep: 2,
          ids: ['new', 'a'],
          titles: ['New', 'Current A'],
        ),
      ),
      ImageFavoriteResult.collected,
    );
    expect(saves, 1);
    expect(stored.imageFavoritesEp.single.ep, 2);
    expect(stored.imageFavoritesEp.single.epName, 'Current A');
    expect(stored.images.map((image) => (image.ep, image.page)), [
      (2, 2),
      (2, 3),
    ]);
  });

  test('a collision keeps the saved chapter and collects into it', () {
    final stored = _comic([_chapter('gone', 1), _chapter('b', 2)]);
    var saves = 0;
    final service = ImageFavoriteActions(
      findComic: (_, _) => stored,
      save: (_) => saves++,
      remove: (_) {},
    );

    expect(
      service.toggle(
        _input(eid: 'b', ep: 1, ids: ['b', 'other'], titles: ['B', 'Other']),
      ),
      ImageFavoriteResult.collected,
    );
    expect(saves, 1);
    expect(stored.imageFavoritesEp.map((e) => (e.eid, e.ep)), [
      ('gone', 1),
      ('b', 2),
    ]);
    expect(
      stored.images.where((image) => image.imageKey == 'new-b-3'),
      hasLength(1),
    );
  });

  test('place text shows the chapter and page identity', () {
    final chaptered = _comic([_chapter('a', 1, name: 'Chapter A')]);
    expect(imageFavoritePlaceText(chaptered.images.single), 'Chapter A - 2');

    final chapterless = _comic([_chapter('', 1, name: 'E1')]);
    expect(imageFavoritePlaceText(chapterless.images.single), 'E1 - 2');
  });

  test('remapped images support batch selection and deletion', () {
    final db = sqlite3.openInMemory();
    addTearDown(db.close);
    final repository = ImageFavoritesRepository(db)..initialize();
    final comic = _comic([_chapter('a', 1), _chapter('b', 2)]);
    repository.save(comic);

    expect(
      comic.remapChaptersById(
        ['b', 'new', 'a'],
        ['Current B', 'New', 'Current A'],
      ),
      ImageFavoriteRemap.remapped,
    );
    repository.save(comic);

    final selected = <ImageFavorite, bool>{};
    for (final image in comic.images) {
      if (selected.containsKey(image)) {
        selected.remove(image);
      } else {
        selected[image] = true;
      }
    }
    expect(selected, hasLength(2));
    expect(selected.keys.map((image) => image.ep).toSet(), {1, 3});

    repository.removeImages(selected.keys);
    expect(repository.find('comic', 'source'), isNull);
  });

  test(
    'a conflicting remap collects into the saved chapter of the same id',
    () {
      final stored = _comic([
        _chapter('a', 1),
        _chapter('b', 2),
        _chapter('c', 3),
      ]);
      var saves = 0;
      final service = ImageFavoriteActions(
        findComic: (_, _) => stored,
        save: (_) => saves++,
        remove: (_) {},
      );

      expect(
        service.toggle(
          _input(
            eid: 'c',
            ep: 4,
            page: 4,
            ids: ['b', 'x', 'y', 'c'],
            titles: ['B', 'X', 'Y', 'C'],
          ),
        ),
        ImageFavoriteResult.collected,
      );
      expect(saves, 1);
      expect(stored.imageFavoritesEp.where((e) => e.eid == 'c'), hasLength(1));
      expect(
        stored.images.where((image) => image.imageKey == 'new-c-4'),
        hasLength(1),
      );
    },
  );

  test('an unchanged position still refreshes the chapter title', () {
    final comic = _comic([_chapter('a', 1)]);

    comic.remapChaptersById(['a'], ['Renamed A']);

    expect(comic.imageFavoritesEp.single.epName, 'Renamed A');
    expect(
      comic.imageFavoritesEp.single.imageFavorites.single.epName,
      'Renamed A',
    );
  });

  test('a duplicated chapter id keeps the saved position', () {
    final comic = _comic([_chapter('b', 2)]);

    comic.remapChaptersById(['b', 'b'], ['B', 'B']);

    expect(comic.imageFavoritesEp.single.ep, 2);
  });

  test('a selection made before the remap is still deleted', () {
    final db = sqlite3.openInMemory();
    addTearDown(db.close);
    final repository = ImageFavoritesRepository(db)..initialize();
    final comic = _comic([_chapter('a', 1)]);
    repository.save(comic);
    final selected = comic.images.single;

    comic.remapChaptersById(['new', 'a'], ['New', 'Current A']);
    repository.save(comic);

    repository.removeImages([selected]);
    expect(repository.find('comic', 'source'), isNull);
  });
}

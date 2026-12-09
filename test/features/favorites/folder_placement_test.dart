import 'package:flutter_test/flutter_test.dart';
import 'package:venera_unified/features/favorites/favorite_folder.dart';

FavoriteFolderTree _tree() => FavoriteFolderTree([
  const FavoriteFolder(id: 'a', name: 'Alpha', order: 0),
  const FavoriteFolder(id: 'b', name: 'Beta', order: 1),
  const FavoriteFolder(id: 'c', name: 'Gamma', order: 2),
  const FavoriteFolder(id: 'a1', name: 'Alpha child', order: 0, parentId: 'a'),
]);

void main() {
  test('first places the folder ahead of its siblings', () {
    expect(
      placedFolderOrder(
        _tree(),
        name: 'New',
        parentId: null,
        placement: NewFolderPlacement.first,
      ),
      ['New', 'Alpha', 'Beta', 'Gamma', 'Alpha child'],
    );
  });

  test('last keeps the storage default and writes nothing', () {
    expect(
      placedFolderOrder(
        _tree(),
        name: 'New',
        parentId: null,
        placement: NewFolderPlacement.last,
      ),
      isNull,
    );
  });

  test('after current follows the anchor inside its own level', () {
    expect(
      placedFolderOrder(
        _tree(),
        name: 'New',
        parentId: null,
        placement: NewFolderPlacement.afterCurrent,
        afterName: 'Beta',
      ),
      ['Alpha', 'Beta', 'New', 'Gamma', 'Alpha child'],
    );
  });

  test('a child level reorders only its own siblings', () {
    expect(
      placedFolderOrder(
        _tree(),
        name: 'New',
        parentId: 'a',
        placement: NewFolderPlacement.first,
      ),
      ['Alpha', 'Beta', 'Gamma', 'New', 'Alpha child'],
    );
  });

  test('a missing anchor falls back to the front of its level', () {
    expect(
      placedFolderOrder(
        _tree(),
        name: 'New',
        parentId: null,
        placement: NewFolderPlacement.afterCurrent,
      ),
      ['New', 'Alpha', 'Beta', 'Gamma', 'Alpha child'],
    );
  });
}

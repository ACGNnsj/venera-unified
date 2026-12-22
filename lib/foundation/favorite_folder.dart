class FavoriteFolder {
  const FavoriteFolder({
    required this.id,
    required this.name,
    required this.order,
    this.parentId,
  });

  final String id;
  final String name;
  final String? parentId;
  final int order;
}

/// An immutable, validated two-level snapshot. Names remain storage keys;
/// stable IDs belong to hierarchy relationships, not display paths.
class FavoriteFolderTree {
  FavoriteFolderTree(Iterable<FavoriteFolder> folders) {
    for (final folder in folders) {
      if (folder.id.isEmpty ||
          folder.name.isEmpty ||
          _byId.containsKey(folder.id) ||
          _byName.containsKey(folder.name)) {
        throw const FormatException('Invalid favorite folder identity');
      }
      _byId[folder.id] = folder;
      _byName[folder.name] = folder;
    }
    for (final folder in _byId.values) {
      final parent = _byId[folder.parentId];
      if (folder.parentId != null &&
          (parent == null ||
              parent.id == folder.id ||
              parent.parentId != null)) {
        throw const FormatException('Invalid two-level favorite hierarchy');
      }
      (_children[folder.parentId] ??= []).add(folder);
    }
    for (final siblings in _children.values) {
      siblings.sort((a, b) {
        final order = a.order.compareTo(b.order);
        return order == 0 ? a.name.compareTo(b.name) : order;
      });
    }
  }

  factory FavoriteFolderTree.flat(Iterable<String> names) =>
      FavoriteFolderTree([
        for (final (index, name) in names.indexed)
          FavoriteFolder(id: name, name: name, order: index),
      ]);

  final _byId = <String, FavoriteFolder>{};
  final _byName = <String, FavoriteFolder>{};
  final _children = <String?, List<FavoriteFolder>>{};

  FavoriteFolder? named(String name) => _byName[name];
  FavoriteFolder? identified(String id) => _byId[id];

  List<FavoriteFolder> childrenOf(String? id) =>
      List.unmodifiable(_children[id] ?? const <FavoriteFolder>[]);

  List<FavoriteFolder> get roots => childrenOf(null);

  List<FavoriteFolder> get flattened => [
    for (final root in roots) ...[root, ...childrenOf(root.id)],
  ];

  String label(String name) {
    final folder = named(name);
    final parent = _byId[folder?.parentId];
    return parent == null ? name : '${parent.name} / $name';
  }
}

/// Where a newly created folder goes among its siblings.
enum NewFolderPlacement { first, last, afterCurrent }

/// The full folder order after inserting [name] at [placement] under
/// [parentId], computed from the tree as it was before creation.
///
/// Returns null when the folder already lands where it belongs: a new folder
/// is appended to its level by default, so only earlier placements reorder.
List<String>? placedFolderOrder(
  FavoriteFolderTree tree, {
  required String name,
  required String? parentId,
  required NewFolderPlacement placement,
  String? afterName,
}) {
  if (placement == NewFolderPlacement.last) return null;
  final siblings = [
    for (final folder in tree.childrenOf(parentId))
      if (folder.name != name) folder.name,
  ];
  // A changed parent or a retired anchor leaves no sibling to follow.
  final anchor =
      placement == NewFolderPlacement.afterCurrent && afterName != null
      ? siblings.indexOf(afterName)
      : -1;
  siblings.insert(anchor < 0 ? 0 : anchor + 1, name);
  return [
    for (final parent in <String?>[null, ...tree.roots.map((root) => root.id)])
      if (parent == parentId)
        ...siblings
      else
        for (final folder in tree.childrenOf(parent)) folder.name,
  ];
}

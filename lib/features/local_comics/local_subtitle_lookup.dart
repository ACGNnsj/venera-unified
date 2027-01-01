part of 'local.dart';

extension LocalSubtitleLookup on LocalManager {
  Future<({String key, bool legacy})?> subtitleOwnerAsync(String book) =>
      _subtitleLookup((repository) => repository.subtitleOwner(book));

  Future<LocalComic?> subtitleBook(String id, String owner) =>
      _subtitleLookup((repository) {
        final book = repository.find(id, ComicType.local);
        return repository.subtitleOwner(id)?.key == owner ? book : null;
      });

  /// A subtitle lookup can overlap a write to local.db. Keep both the
  /// connection and any time spent waiting for SQLite off the UI isolate.
  Future<T?> _subtitleLookup<T>(T? Function(LocalRepository) read) async {
    requireStorageAccess();
    final dataPath = App.dataPath;
    final value = await Isolate.run(() {
      final db = sqlite3.open('$dataPath/local.db', mode: OpenMode.readOnly);
      try {
        db.execute('PRAGMA busy_timeout=5000');
        return read(LocalRepository(db));
      } finally {
        db.close();
      }
    });
    requireStorageAccess();
    return dataPath == App.dataPath ? value : null;
  }
}

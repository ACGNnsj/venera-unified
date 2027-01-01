import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:venera_unified/features/local_comics/local_repository.dart';
import 'package:venera_unified/foundation/comic_type.dart';

void main() {
  test('updateDownloadedTitle refreshes downloaded source comics and skips local or unchanged rows', () {
    final db = sqlite3.openInMemory();
    try {
      final repo = LocalRepository(db);
      repo.initialize();
      final remoteType = ComicType.fromKey('demo_source');
      db.execute(
        '''
          INSERT INTO comics (
            id, title, subtitle, cover, directory, chapters,
            comic_type, downloadedChapters, tags, created_at, incomplete_pages
          ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
          ''',
        [
          'c1',
          'Old Title',
          'Author',
          'cover.jpg',
          'dir1',
          'null',
          remoteType.value,
          '["1"]',
          '["tag"]',
          1000,
          '{}',
        ],
      );
      db.execute(
        '''
          INSERT INTO comics (
            id, title, subtitle, cover, directory, chapters,
            comic_type, downloadedChapters, tags, created_at, incomplete_pages
          ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
          ''',
        [
          'local1',
          'Local Book',
          '',
          'cover.jpg',
          'dir2',
          'null',
          ComicType.local.value,
          '[]',
          '[]',
          2000,
          '{}',
        ],
      );

      expect(
        repo.updateDownloadedTitle('c1', remoteType, 'Updated Title'),
        isTrue,
      );
      expect(repo.find('c1', remoteType)?.title, 'Updated Title');
      expect(repo.find('c1', remoteType)?.downloadedChapters, ['1']);

      // Unchanged title returns false so listeners are not notified needlessly.
      expect(
        repo.updateDownloadedTitle('c1', remoteType, 'Updated Title'),
        isFalse,
      );
      // Blank title is ignored.
      expect(repo.updateDownloadedTitle('c1', remoteType, '   '), isFalse);
      expect(repo.find('c1', remoteType)?.title, 'Updated Title');
      // Pure local comics are never overwritten by source title refreshes.
      expect(
        repo.updateDownloadedTitle('local1', ComicType.local, 'Renamed'),
        isFalse,
      );
      expect(repo.find('local1', ComicType.local)?.title, 'Local Book');
    } finally {
      db.close();
    }
  });
}

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:archive/archive_io.dart' as archive_io;
import 'package:venera_unified/features/sync/app_data_transfer.dart';
import 'package:venera_unified/features/sync/data_sync_commit.dart';
import 'package:venera_unified/foundation/app.dart';
import 'package:venera_unified/foundation/appdata.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  late Object? previousCollections;

  setUp(() {
    directory = Directory.systemTemp.createTempSync('import-covers-');
    App.dataPath = (Directory('${directory.path}/data')..createSync()).path;
    App.cachePath = (Directory('${directory.path}/cache')..createSync()).path;
    previousCollections = appdata.settings['comicCollections'];
    appdata.settings['comicCollections'] = <Map<String, dynamic>>[];
  });

  tearDown(() async {
    await appdata.saveData(false);
    appdata.settings['comicCollections'] = previousCollections;
    directory.deleteSync(recursive: true);
  });

  File archive({
    required List<Map<String, dynamic>> collections,
    String? cover,
  }) {
    final output = archive_io.OutputMemoryStream();
    final encoder = archive_io.ZipEncoder()..startEncode(output);
    encoder.add(
      archive_io.ArchiveFile.bytes(
        'appdata.json',
        utf8.encode(
          jsonEncode({
            'settings': {'dataVersion': 7, 'comicCollections': collections},
            'searchHistory': ['remote'],
          }),
        ),
      ),
    );
    if (cover != null) {
      encoder.add(
        archive_io.ArchiveFile.bytes(
          'collection_covers/cover.png',
          utf8.encode(cover),
        ),
      );
    }
    encoder.endEncode();
    return File('${directory.path}/snapshot.venera')
      ..writeAsBytesSync(output.getBytes());
  }

  test('import restores the referenced collection cover', () async {
    final state = await importAppData(
      archive(
        collections: [
          {'id': 'a', 'customCover': 'collection://cover.png'},
        ],
        cover: 'cover bytes',
      ),
    );
    expect(state, DataSyncCommitState.applied);
    expect(
      File(
        p.join(App.dataPath, 'collection_covers', 'cover.png'),
      ).readAsStringSync(),
      'cover bytes',
    );
    final collections = appdata.settings['comicCollections'];
    expect(collections, isA<List>());
    expect(
      (collections as List).first['customCover'],
      'collection://cover.png',
    );
  });

  test('an unreferenced cover in the archive is dropped', () async {
    final local = Directory(p.join(App.dataPath, 'collection_covers'))
      ..createSync();
    File(p.join(local.path, 'local.png')).writeAsStringSync('local cover');
    final state = await importAppData(
      archive(
        collections: [
          {'id': 'a', 'customCover': 'collection://other.png'},
        ],
        cover: 'incoming cover',
      ),
    );
    expect(state, DataSyncCommitState.applied);
    expect(File(p.join(local.path, 'other.png')).existsSync(), isFalse);
    expect(
      File(p.join(local.path, 'local.png')).readAsStringSync(),
      'local cover',
    );
  });

  test('an archive without covers leaves the local cover in place', () async {
    final local = Directory(p.join(App.dataPath, 'collection_covers'))
      ..createSync();
    File(p.join(local.path, 'local.png')).writeAsStringSync('local cover');
    final state = await importAppData(
      archive(
        collections: [
          {'id': 'a', 'customCover': 'collection://cover.png'},
        ],
      ),
    );
    expect(state, DataSyncCommitState.applied);
    expect(
      File(p.join(local.path, 'local.png')).readAsStringSync(),
      'local cover',
    );
    expect(File(p.join(local.path, 'cover.png')).existsSync(), isFalse);
  });

  test(
    'an excluded collection field keeps the local covers and collections',
    () async {
      final local = Directory(p.join(App.dataPath, 'collection_covers'))
        ..createSync();
      File(p.join(local.path, 'local.png')).writeAsStringSync('local cover');
      appdata.settings['comicCollections'] = [
        {'id': 'local', 'customCover': 'collection://local.png'},
      ];
      final previousExcludedFields = appdata.settings['disableSyncFields'];
      appdata.settings['disableSyncFields'] = 'comicCollections';
      addTearDown(() {
        appdata.settings['disableSyncFields'] = previousExcludedFields;
      });
      final state = await importAppData(
        archive(
          collections: [
            {'id': 'a', 'customCover': 'collection://cover.png'},
          ],
          cover: 'incoming cover',
        ),
      );
      expect(state, DataSyncCommitState.applied);
      expect(
        File(p.join(local.path, 'local.png')).readAsStringSync(),
        'local cover',
      );
      expect(File(p.join(local.path, 'cover.png')).existsSync(), isFalse);
      final collections = appdata.settings['comicCollections'];
      expect(collections, isA<List>());
      expect((collections as List).first['id'], 'local');
    },
  );
}

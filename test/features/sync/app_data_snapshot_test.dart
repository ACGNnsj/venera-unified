import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:venera_unified/features/comic_source/source_transaction_journal.dart';
import 'package:venera_unified/features/favorites/favorites.dart';
import 'package:venera_unified/features/history/history.dart';
import 'package:venera_unified/features/sync/app_data_snapshot.dart';
import 'package:venera_unified/features/sync/app_data_transfer.dart';
import 'package:venera_unified/features/sync/data_sync_content_fingerprint.dart';
import 'package:venera_unified/foundation/app.dart';
import 'package:venera_unified/foundation/appdata.dart';
import 'package:venera_unified/foundation/comic_type.dart';
import 'package:venera_unified/foundation/selection_operation.dart';

Map<String, dynamic> _settings(Archive archive) =>
    (jsonDecode(utf8.decode(archive.findFile('appdata.json')!.content))
            as Map<String, dynamic>)['settings']
        as Map<String, dynamic>;

void main() {
  test(
    'keyword option changes follow the word-list sync exclusion fingerprint',
    () {
      for (final (words, options) in [
        ('blockedWords', 'blockedWordRules'),
        ('blockedCommentWords', 'blockedCommentWordRules'),
      ]) {
        final original = jsonEncode({
          'settings': {
            words: ['bl'],
            options: {'bl': 'wholeWord:insensitive'},
          },
        });
        final changed = jsonEncode({
          'settings': {
            words: ['bl'],
            options: {'bl': 'contains:insensitive'},
          },
        });
        expect(
          DataSyncContentFingerprint.settings(original, ''),
          isNot(DataSyncContentFingerprint.settings(changed, '')),
        );
        for (final excluded in [words, options]) {
          expect(
            DataSyncContentFingerprint.settings(original, excluded),
            DataSyncContentFingerprint.settings(changed, excluded),
          );
        }
      }
    },
  );

  test(
    'snapshot staging keeps normal files and excludes only lowercase tmp',
    () async {
      final root = Directory.systemTemp.createTempSync('app-data-staging-');
      final data = Directory('${root.path}/data')..createSync();
      final destination = Directory('${root.path}/destination')..createSync();
      for (final name in ['history.db', 'local_favorite.db', 'cookie.db']) {
        sqlite3.open('${data.path}/$name')
          ..execute('CREATE TABLE snapshot_probe (value TEXT);')
          ..close();
      }
      final sources = Directory('${data.path}/comic_source')..createSync();
      final names = [
        'example.data',
        'example.js',
        'example.bak',
        'example.TMP',
        'example.data.tmp',
        'example.js.tmp',
      ];
      for (final name in names) {
        File('${sources.path}/$name').writeAsStringSync(name);
      }
      try {
        final entries = await createAppDataSnapshot(
          data.path,
          destination.path,
          settingsJson: '{}',
        );
        final retained = names.where((name) => !name.endsWith('.tmp'));
        for (final name in retained) {
          expect(entries, contains('comic_source/$name'));
          expect(
            File('${destination.path}/comic_source/$name').readAsStringSync(),
            name,
          );
        }
        expect(entries.where((entry) => entry.endsWith('.tmp')), isEmpty);
        for (final name in names.where((name) => name.endsWith('.tmp'))) {
          expect(
            File('${destination.path}/comic_source/$name').existsSync(),
            isFalse,
          );
        }
      } finally {
        root.deleteSync(recursive: true);
      }
    },
  );

  test('snapshot stages only referenced collection covers', () async {
    final root = Directory.systemTemp.createTempSync('app-data-covers-');
    final data = Directory('${root.path}/data')..createSync();
    final destination = Directory('${root.path}/destination')..createSync();
    for (final name in ['history.db', 'local_favorite.db', 'cookie.db']) {
      sqlite3.open('${data.path}/$name')
        ..execute('CREATE TABLE snapshot_probe (value TEXT);')
        ..close();
    }
    Directory('${data.path}/comic_source').createSync();
    final covers = Directory('${data.path}/collection_covers')..createSync();
    File('${covers.path}/referenced.png').writeAsStringSync('referenced');
    File('${covers.path}/unreferenced.png').writeAsStringSync('unreferenced');
    File('${covers.path}/escaped.png').writeAsStringSync('escaped');
    try {
      final entries = await createAppDataSnapshot(
        data.path,
        destination.path,
        settingsJson: jsonEncode({
          'settings': {
            'comicCollections': [
              {'id': 'a', 'customCover': 'collection://referenced.png'},
              {'id': 'b', 'customCover': 'collection://../escaped.png'},
            ],
          },
        }),
      );
      expect(entries, contains('collection_covers/referenced.png'));
      expect(
        File(
          '${destination.path}/collection_covers/referenced.png',
        ).readAsStringSync(),
        'referenced',
      );
      expect(entries, isNot(contains('collection_covers/unreferenced.png')));
      expect(entries, isNot(contains('collection_covers/escaped.png')));
      expect(
        File(
          '${destination.path}/collection_covers/unreferenced.png',
        ).existsSync(),
        isFalse,
      );
    } finally {
      root.deleteSync(recursive: true);
    }
  });

  test(
    'export awaits accepted history and stages current filtered settings',
    () async {
      final root = Directory.systemTemp.createTempSync('app-data-snapshot-');
      final previous = {
        for (final key in [
          'followUpdatesFolder',
          'quickFavorite',
          'disableSyncFields',
          'language',
          'windowsWindowHotkey',
          'tvLowMemoryMode',
        ])
          key: appdata.settings[key],
      };
      final favorites = LocalFavoritesManager();
      final history = HistoryManager();
      try {
        App.dataPath = (Directory('${root.path}/data')..createSync()).path;
        App.cachePath = (Directory('${root.path}/cache')..createSync()).path;
        Directory('${App.dataPath}/comic_source').createSync();
        File(
          '${App.dataPath}/comic_source/example.js',
        ).writeAsStringSync('// source');
        final cookies = sqlite3.open('${App.dataPath}/cookie.db');
        cookies.execute('CREATE TABLE cookie (value TEXT);');
        cookies.close();
        await favorites.init();
        await history.init();
        final write = history.addHistory(
          History(
            type: ComicType.local,
            time: DateTime.now(),
            title: 'queued',
            subtitle: '',
            cover: '',
            ep: 1,
            page: 7,
            id: 'queued',
            readEpisode: {'1'},
            maxPage: 10,
            maxChapter: 3,
            readDurationMs: 0,
          ),
        );
        appdata.settings['language'] = 'zh-CN';
        appdata.settings['windowsWindowHotkey'] = {
          'enabled': true,
          'hotkey': {'modifiers': 3, 'keyCode': 72},
        };
        appdata.settings['tvLowMemoryMode'] = false;
        appdata.settings['readerImageSaveDirectory'] =
            'android://primary:Pictures';
        appdata.settings['blockedWords'] = ['bl'];
        appdata.settings['blockedWordRules'] = {'bl': 'wholeWord:insensitive'};
        appdata.settings['disableSyncFields'] = 'language, blockedWords';
        final pending = await SourceTransactionJournal.begin(
          dataPath: App.dataPath,
          script: File('${App.dataPath}/comic_source/example.js'),
          before: utf8.encode('// source'),
          after: utf8.encode('// changed'),
        );
        await pending.close();
        await expectLater(exportAppData(sync: false), throwsStateError);
        await SourceTransactionJournal.recover(App.dataPath);
        final committed = await SourceTransactionJournal.begin(
          dataPath: App.dataPath,
          script: File('${App.dataPath}/comic_source/example.js'),
          before: utf8.encode('// source'),
          after: utf8.encode('// source'),
        );
        committed.commit();
        final residue = committed.directory;
        await committed.close();
        final complete = ZipDecoder().decodeBytes(
          (await exportAppData(sync: false)).readAsBytesSync(),
        );
        await write;
        expect(residue.existsSync(), isFalse);
        expect(
          complete.files.any(
            (entry) => entry.name.contains('.source-transactions'),
          ),
          isFalse,
        );
        expect(_settings(complete)['language'], 'zh-CN');
        expect(_settings(complete)['blockedWords'], ['bl']);
        expect(_settings(complete)['blockedWordRules'], {
          'bl': 'wholeWord:insensitive',
        });
        expect(_settings(complete).containsKey('windowsWindowHotkey'), isFalse);
        expect(_settings(complete).containsKey('tvLowMemoryMode'), isFalse);
        expect(
          _settings(complete).containsKey('readerImageSaveDirectory'),
          isFalse,
        );
        expect(
          utf8.decode(complete.findFile('comic_source/example.js')!.content),
          '// source',
        );
        final exportedPath = '${root.path}/history.db';
        File(
          exportedPath,
        ).writeAsBytesSync(complete.findFile('history.db')!.content);
        final exported = sqlite3.open(exportedPath);
        try {
          expect(
            exported.select('SELECT page FROM history WHERE id = ?;', [
              'queued',
            ]).single['page'],
            7,
          );
          expect(
            exported.select('SELECT max_chapter FROM history WHERE id = ?;', [
              'queued',
            ]).single['max_chapter'],
            3,
          );
          expect(
            exported.select('PRAGMA integrity_check;').single.values.single,
            'ok',
          );
        } finally {
          exported.close();
        }
        final filtered = ZipDecoder().decodeBytes(
          (await exportAppData()).readAsBytesSync(),
        );
        expect(_settings(filtered).containsKey('language'), isFalse);
        expect(_settings(filtered).containsKey('blockedWords'), isFalse);
        expect(_settings(filtered).containsKey('blockedWordRules'), isFalse);
        expect(_settings(filtered).containsKey('windowsWindowHotkey'), isFalse);
        expect(_settings(filtered).containsKey('tvLowMemoryMode'), isFalse);
        // A prior filtered syncdata.json must not leak into a now-unfiltered export.
        appdata.settings['disableSyncFields'] = '';
        appdata.settings['language'] = 'en-US';
        final unfiltered = ZipDecoder().decodeBytes(
          (await exportAppData()).readAsBytesSync(),
        );
        expect(_settings(unfiltered)['language'], 'en-US');
        final saveOwner = SelectionOperation();
        var generations = 0;
        var saves = 0;
        late File unknown;
        late File generated;
        final saving = saveOwner.run(
          (operation) => operation.useTemporaryFile(
            cacheDirectory: Directory(App.cachePath),
            filename: 'data.venera',
            prepare: (file) async {
              generations++;
              generated = await exportAppData(sync: false, destination: file);
              expect(generated.path, file.path);
              expect(
                Directory('${file.parent.path}/export-staging').existsSync(),
                isFalse,
              );
            },
            consume: (file) async {
              saves++;
              final archive = ZipDecoder().decodeBytes(file.readAsBytesSync());
              expect(_settings(archive)['language'], 'en-US');
              expect(archive.findFile('history.db'), isNotNull);
              unknown = File('${file.parent.parent.path}/unknown')
                ..writeAsStringSync('keep');
            },
          ),
        );
        await expectLater(saving, throwsA(isA<SelectionCleanupFailure>()));
        expect(generated.existsSync(), isTrue);
        await expectLater(
          saveOwner.closeAndWait(),
          throwsA(isA<SelectionCleanupFailure>()),
        );
        unknown.deleteSync();
        await saveOwner.closeAndWait();
        expect(generated.existsSync(), isFalse);
        expect([generations, saves], [1, 1]);
        final owned = Directory('${App.dataPath}/owned-upload')..createSync();
        final destination = File('${owned.path}/snapshot.venera');
        appdata.settings['disableSyncFields'] = 'language';
        await exportSyncAppData(excludeFields: true, destination: destination);
        final ownedArchive = ZipDecoder().decodeBytes(
          destination.readAsBytesSync(),
        );
        expect(_settings(ownedArchive).containsKey('language'), isFalse);
        expect(ownedArchive.findFile('history.db'), isNotNull);
        expect(owned.listSync(), hasLength(1));
        expect(
          FileSystemEntity.identicalSync(
            owned.listSync().single.path,
            destination.path,
          ),
          isTrue,
        );
        File(
          '${App.dataPath}/cookie.db',
        ).writeAsBytesSync(List.filled(4096, 42));
        await expectLater(exportAppData(), throwsA(isA<SqliteException>()));
        final remaining = Directory(App.cachePath).listSync();
        expect(
          remaining.where((entry) => entry.path.contains('.app_data_export_')),
          isEmpty,
        );
        expect(
          remaining.where((entry) => entry.path.endsWith('.venera')),
          hasLength(3),
        );
      } finally {
        await history.waitForAsyncWrites();
        if (history.isInitialized) history.close();
        await favorites.closeAndWait();
        await appdata.saveData(false);
        for (final entry in previous.entries) {
          appdata.settings[entry.key] = entry.value;
        }
        root.deleteSync(recursive: true);
      }
    },
  );
}

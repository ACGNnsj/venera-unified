import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:venera_unified/foundation/portable_storage.dart';

void main() {
  late Directory tempRoot;
  late Directory appDir;
  late Directory systemData;
  late Directory systemCache;

  setUp(() {
    tempRoot = Directory.systemTemp.createTempSync('portable_storage_test_');
    appDir = Directory(p.join(tempRoot.path, 'app'))..createSync();
    systemData = Directory(p.join(tempRoot.path, 'sys_data'))..createSync();
    systemCache = Directory(p.join(tempRoot.path, 'sys_cache'))..createSync();
  });

  tearDown(() {
    if (tempRoot.existsSync()) {
      tempRoot.deleteSync(recursive: true);
    }
  });

  void writeValidAppdata(Directory dir, {Map<String, dynamic>? settings}) {
    File(p.join(dir.path, 'appdata.json')).writeAsStringSync(
      jsonEncode({
        'settings': settings ?? {'language': 'en'},
        'searchHistory': ['comic'],
      }),
    );
  }

  test('starts in system mode and can start fresh or toggle', () {
    final storage = PortableStorage(appDir);
    expect(storage.mode, PortableMode.system);

    storage.select(PortableMode.enabled);
    expect(storage.mode, PortableMode.enabled);
    expect(Directory(storage.paths.data).existsSync(), isTrue);
    expect(Directory(storage.paths.cache).existsSync(), isTrue);

    storage.usePortable();
    expect(storage.active, isTrue);

    storage.select(PortableMode.disabled);
    expect(storage.mode, PortableMode.disabled);

    storage.select(PortableMode.enabled);
    expect(storage.mode, PortableMode.enabled);
    storage.close();
  });

  test(
    'copyFrom copies and verifies files, SQLite DBs, and local_path',
    () async {
      writeValidAppdata(systemData);
      File(p.join(systemData.path, 'implicitData.json'))
          .writeAsStringSync(jsonEncode({'ok': true}));
      File(p.join(systemCache.path, 'thumb.bin'))
          .writeAsBytesSync(List<int>.generate(256, (i) => i));
      final defaultLocal = Directory(p.join(systemData.path, 'local'))
        ..createSync();
      File(p.join(systemData.path, 'local_path'))
          .writeAsStringSync(defaultLocal.path);

      final db = sqlite3.open(p.join(systemData.path, 'history.db'));
      db.execute('CREATE TABLE items (id TEXT PRIMARY KEY);');
      db.execute("INSERT INTO items VALUES ('a');");
      db.close();

      final storage = PortableStorage(appDir);
      storage.select(PortableMode.copy);
      expect(storage.mode, PortableMode.copy);

      final progressEvents = <CopyProgress>[];
      await storage.copyFrom((
        data: systemData.path,
        cache: systemCache.path,
      ), progressEvents.add);

      expect(storage.mode, PortableMode.enabled);
      expect(progressEvents.any((e) => !e.verifying), isTrue);
      expect(progressEvents.any((e) => e.verifying), isTrue);
      expect(
        File(p.join(storage.paths.data, 'appdata.json')).existsSync(),
        isTrue,
      );
      expect(
        File(p.join(storage.paths.cache, 'thumb.bin')).existsSync(),
        isTrue,
      );
      expect(
        File(p.join(storage.paths.data, 'history.db')).existsSync(),
        isTrue,
      );
      // Default local_path override is cleared so the copied library travels with the profile.
      expect(
        File(p.join(storage.paths.data, 'local_path')).existsSync(),
        isFalse,
      );

      storage.usePortable();
      expect(storage.active, isTrue);
      storage.close();
    },
  );

  test(
    'copyFrom rejects invalid appdata.json without publishing profile',
    () async {
      File(p.join(systemData.path, 'appdata.json'))
          .writeAsStringSync('{invalid');
      final storage = PortableStorage(appDir);
      storage.select(PortableMode.copy);

      await expectLater(
        storage.copyFrom((
          data: systemData.path,
          cache: systemCache.path,
        ), (_) {}),
        throwsA(PortableFailure.invalidSettings),
      );
      expect(storage.mode, PortableMode.copy);
    },
  );

  test(
    'copyFrom rejects overlapping source and portable directories',
    () async {
      writeValidAppdata(systemData);
      final nested = Directory(p.join(systemData.path, 'nested'))..createSync();
      final storage = PortableStorage(nested);
      storage.select(PortableMode.copy);

      await expectLater(
        storage.copyFrom((
          data: systemData.path,
          cache: systemCache.path,
        ), (_) {}),
        throwsA(PortableFailure.unsafeDirectory),
      );
    },
  );

  test(
    'cancelCopy removes pending request and returns to system mode',
    () async {
      final storage = PortableStorage(appDir);
      storage.select(PortableMode.copy);
      expect(storage.mode, PortableMode.copy);

      await storage.cancelCopy();
      expect(storage.mode, PortableMode.system);
    },
  );

  test('usePortable rejects missing settings when copied', () async {
    writeValidAppdata(systemData);
    final storage = PortableStorage(appDir);
    storage.select(PortableMode.copy);
    await storage.copyFrom((
      data: systemData.path,
      cache: systemCache.path,
    ), (_) {});

    File(p.join(storage.paths.data, 'appdata.json')).deleteSync();
    expect(
      () => storage.usePortable(),
      throwsA(PortableFailure.invalidSettings),
    );
    expect(storage.active, isFalse);
  });

  test(
    'usePortable preserves backup recovery when appdata.json.bak is valid',
    () async {
      writeValidAppdata(systemData);
      final storage = PortableStorage(appDir);
      storage.select(PortableMode.copy);
      await storage.copyFrom((
        data: systemData.path,
        cache: systemCache.path,
      ), (_) {});

      final primary = File(p.join(storage.paths.data, 'appdata.json'));
      primary.copySync('${primary.path}.bak');
      primary.writeAsStringSync('{corrupt');

      storage.usePortable();
      expect(storage.active, isTrue);
      storage.close();
    },
  );

  test(
    'copyFrom rejects corrupt SQLite database without publishing profile',
    () async {
      writeValidAppdata(systemData);
      File(
        p.join(systemData.path, 'history.db'),
      ).writeAsStringSync('not a valid sqlite database');
      final storage = PortableStorage(appDir);
      storage.select(PortableMode.copy);

      await expectLater(
        storage.copyFrom((
          data: systemData.path,
          cache: systemCache.path,
        ), (_) {}),
        throwsA(anything),
      );
      expect(storage.mode, PortableMode.copy);
    },
  );
}

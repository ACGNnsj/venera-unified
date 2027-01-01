import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:venera_unified/foundation/app.dart';
import 'package:venera_unified/foundation/appdata.dart';

String? _readDataPathOrNull() {
  try {
    return App.dataPath;
  } catch (_) {
    return null;
  }
}

void main() {
  test('preserves corrupt appdata.json untouched when quarantine rename fails', () async {
    final dataDir = Directory.systemTemp.createTempSync(
      'venera-appdata-corrupt-',
    );
    final previousDataPath = _readDataPathOrNull();
    final previousProxy = appdata.settings['proxy'];
    final previousHistory = List<String>.from(appdata.searchHistory);
    addTearDown(() async {
      appdata.debugPreserveCorruptFileHook = null;
      try {
        if (dataDir.existsSync()) {
          dataDir.deleteSync(recursive: true);
        }
        // Reset preserve flag by loading a clean directory if needed.
        final cleanDir = Directory.systemTemp.createTempSync(
          'venera-appdata-reset-',
        );
        try {
          await appdata.loadDataForTesting(cleanDir.path);
          await appdata.loadImplicitDataForTesting(cleanDir.path);
        } finally {
          cleanDir.deleteSync(recursive: true);
        }
      } finally {
        if (previousDataPath != null) {
          App.dataPath = previousDataPath;
        }
        appdata.settings['proxy'] = previousProxy;
        appdata.searchHistory = previousHistory;
      }
    });

    App.dataPath = dataDir.path;
    const corruptBytes = '{not valid json';
    final appdataFile = File(p.join(dataDir.path, 'appdata.json'));
    appdataFile.writeAsStringSync(corruptBytes);

    appdata.debugPreserveCorruptFileHook = (_) async => false;
    await appdata.loadDataForTesting(dataDir.path);

    expect(appdata.isPreservingCorruptAppdata, isTrue);

    await appdata.updateSettings((s) {
      s['proxy'] = 'http://127.0.0.1:7890';
    }, sync: false);
    await appdata.saveData(false);

    // In-memory state stays usable while the untouched corrupt file survives.
    expect(appdata.settings['proxy'], 'http://127.0.0.1:7890');
    expect(appdataFile.readAsStringSync(), corruptBytes);

    // Durable archive import must fail instead of committing unpersisted state.
    await expectLater(
      appdata.syncData({
        'settings': {'proxy': 'direct'},
        'searchHistory': ['imported'],
      }),
      throwsA(isA<StateError>()),
    );
    expect(appdataFile.readAsStringSync(), corruptBytes);
  });

  test('preserves corrupt implicitData.json untouched when quarantine rename fails', () async {
    final dataDir = Directory.systemTemp.createTempSync(
      'venera-implicit-corrupt-',
    );
    final previousDataPath = _readDataPathOrNull();
    final previousImplicit = Map<String, dynamic>.from(appdata.implicitData);
    addTearDown(() async {
      appdata.debugPreserveCorruptFileHook = null;
      try {
        if (dataDir.existsSync()) {
          dataDir.deleteSync(recursive: true);
        }
        final cleanDir = Directory.systemTemp.createTempSync(
          'venera-implicit-reset-',
        );
        try {
          await appdata.loadImplicitDataForTesting(cleanDir.path);
        } finally {
          cleanDir.deleteSync(recursive: true);
        }
      } finally {
        if (previousDataPath != null) {
          App.dataPath = previousDataPath;
        }
        appdata.implicitData = previousImplicit;
      }
    });

    App.dataPath = dataDir.path;
    const corruptBytes = 'corrupt-implicit';
    final implicitFile = File(p.join(dataDir.path, 'implicitData.json'));
    implicitFile.writeAsStringSync(corruptBytes);

    appdata.debugPreserveCorruptFileHook = (_) async => false;
    await appdata.loadImplicitDataForTesting(dataDir.path);

    expect(appdata.isPreservingCorruptImplicitData, isTrue);

    await appdata.updateImplicit((data) {
      data['probe'] = 'kept-in-memory';
    });
    await appdata.writeImplicitData();

    expect(appdata.implicitData['probe'], 'kept-in-memory');
    expect(implicitFile.readAsStringSync(), corruptBytes);

    // publishAfterPersist callers must receive a failure without publishing.
    await expectLater(
      appdata.updateImplicit((data) {
        data['durable'] = 'must-not-publish';
      }, publishAfterPersist: true),
      throwsA(isA<StateError>()),
    );
    expect(appdata.implicitData.containsKey('durable'), isFalse);
    expect(implicitFile.readAsStringSync(), corruptBytes);
  });
}

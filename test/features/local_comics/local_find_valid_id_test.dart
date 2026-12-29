import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:venera_unified/features/local_comics/local_comics.dart';
import 'package:venera_unified/foundation/app.dart';
import 'package:venera_unified/foundation/comic_type.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('local_find_valid_id_');
    App.dataPath = '${tempDir.path}/data';
    App.cachePath = '${tempDir.path}/cache';
    Directory(App.dataPath).createSync(recursive: true);
    Directory(App.cachePath).createSync(recursive: true);
    LocalManager.current?.dispose();
    LocalManager(initializeSources: () async {});
    await LocalManager().init();
  });

  tearDown(() async {
    LocalManager.configureHistoryTimes(readHistoryTimes: () => const {});
    LocalManager.current?.dispose();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('findValidId skips local comic IDs still present in history', () {
    final futureId = DateTime.now().millisecondsSinceEpoch + 1000000;
    LocalManager.configureHistoryTimes(
      readHistoryTimes: () => {
        ('$futureId', ComicType.local.value): DateTime.now(),
      },
    );

    final nextId = LocalManager().findValidId(ComicType.local);
    expect(nextId, '${futureId + 1}');
  });
}

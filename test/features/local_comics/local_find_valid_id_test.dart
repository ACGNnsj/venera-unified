import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera_unified/features/local_comics/local_comics.dart';
import 'package:venera_unified/foundation/app.dart';
import 'package:venera_unified/foundation/comic_type.dart';

class _TestHistoryNotifier extends ChangeNotifier {
  void trigger() => notifyListeners();
}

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

  test(
    'findValidId skips occupied history IDs without jumping to future IDs',
    () {
      final baseNow = DateTime.now().millisecondsSinceEpoch + 500000;
      final occupiedNow = baseNow;
      final farFuture = baseNow + 9999999;
      final notifier = _TestHistoryNotifier();
      addTearDown(notifier.dispose);
      var reads = 0;

      LocalManager.configureHistoryTimes(
        readHistoryTimes: () {
          reads++;
          return {
            ('$occupiedNow', ComicType.local.value): DateTime.now(),
            ('$farFuture', ComicType.local.value): DateTime.now(),
          };
        },
        historyChanges: notifier,
      );

      final first = LocalManager().findValidId(ComicType.local, nowMs: baseNow);
      expect(first, '${occupiedNow + 1}');
      expect(reads, 1);

      // Subsequent calls reuse the cached history ID set until history changes.
      final second = LocalManager().findValidId(
        ComicType.local,
        nowMs: baseNow + 5,
      );
      expect(second, '${baseNow + 5}');
      expect(reads, 1);

      // History change invalidates the cache.
      notifier.trigger();
      LocalManager().findValidId(ComicType.local, nowMs: baseNow + 10);
      expect(reads, 2);
    },
  );
}

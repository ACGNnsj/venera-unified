import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:venera_unified/features/local_comics/local_comic_model.dart';
import 'package:venera_unified/features/local_comics/local_comic_size_cache.dart';
import 'package:venera_unified/features/local_comics/local_cover_cache.dart';
import 'package:venera_unified/foundation/comic_type.dart';

LocalComic _comic(
  String id,
  String directory, {
  List<String> downloadedChapters = const ['c1'],
  String cover = 'cover.jpg',
}) {
  return LocalComic(
    id: id,
    title: 'Title $id',
    subtitle: '',
    tags: const [],
    directory: directory,
    chapters: null,
    cover: cover,
    comicType: ComicType.local,
    downloadedChapters: downloadedChapters,
    createdAt: DateTime(2026, 12, 1),
  );
}

void main() {
  test('LocalComicSizeCache persists across restart and invalidates', () async {
    final dir = Directory.systemTemp.createTempSync('local-size-cache-');
    addTearDown(() => dir.deleteSync(recursive: true));

    var calls = 0;
    final cache1 = LocalComicSizeCache(
      cachePathProvider: () => dir.path,
      flushDelay: const Duration(milliseconds: 10),
    );
    final baseDir = '${dir.path}/comic_1';
    final comic = _comic('1', baseDir);
    final first = await cache1.getOrCompute(
      comic,
      baseDir: baseDir,
      compute: (_) async {
        calls++;
        return 4096;
      },
    );
    expect(first, 4096);
    expect(calls, 1);
    await cache1.flush();

    // Fresh instance simulates app restart and reads persisted cache.
    final cache2 = LocalComicSizeCache(cachePathProvider: () => dir.path);
    final second = await cache2.getOrCompute(
      comic,
      baseDir: baseDir,
      compute: (_) async {
        calls++;
        return 9999;
      },
    );
    expect(second, 4096);
    expect(calls, 1);

    // Adding a chapter changes the signature and triggers recomputation.
    final updated = _comic(
      '1',
      baseDir,
      downloadedChapters: const ['c1', 'c2'],
    );
    final third = await cache2.getOrCompute(
      updated,
      baseDir: baseDir,
      compute: (_) async {
        calls++;
        return 8192;
      },
    );
    expect(third, 8192);
    expect(calls, 2);

    await cache2.clear();
    expect(cache2.cachedCount, 0);
  });

  test('LocalComicSizeCache enforces bounded concurrency', () async {
    final dir = Directory.systemTemp.createTempSync('local-size-conc-');
    addTearDown(() => dir.deleteSync(recursive: true));

    final cache = LocalComicSizeCache(
      cachePathProvider: () => dir.path,
      maxConcurrency: 2,
    );
    var active = 0;
    var peak = 0;
    final gates = List.generate(4, (_) => Completer<void>());
    final futures = <Future<int>>[];
    for (var i = 0; i < 4; i++) {
      final baseDir = '${dir.path}/c_$i';
      final comic = _comic('$i', baseDir);
      futures.add(
        cache.getOrCompute(
          comic,
          baseDir: baseDir,
          compute: (_) async {
            active++;
            if (active > peak) peak = active;
            await gates[i].future;
            active--;
            return (i + 1) * 100;
          },
        ),
      );
    }

    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(peak, 2);
    expect(active, 2);
    for (final gate in gates) {
      gate.complete();
    }
    final results = await Future.wait(futures);
    expect(results, [100, 200, 300, 400]);
    expect(peak, 2);
  });

  test('LocalCoverCache writes, reads, evicts, and clears covers', () async {
    final dir = Directory.systemTemp.createTempSync('local-cover-cache-');
    addTearDown(() => dir.deleteSync(recursive: true));

    final cache = LocalCoverCache(cachePathProvider: () => dir.path);
    const baseDir = 'android://primary:Comics/c1';
    const cover = 'cover.jpg';
    expect(await cache.read(baseDir: baseDir, cover: cover), isNull);

    final bytes = Uint8List.fromList([1, 2, 3, 4, 5]);
    await cache.write(baseDir: baseDir, cover: cover, bytes: bytes);
    expect(await cache.read(baseDir: baseDir, cover: cover), bytes);

    await cache.evict(baseDir: baseDir, cover: cover);
    expect(await cache.read(baseDir: baseDir, cover: cover), isNull);

    await cache.write(baseDir: baseDir, cover: cover, bytes: bytes);
    await cache.clear();
    expect(await cache.read(baseDir: baseDir, cover: cover), isNull);
  });
}

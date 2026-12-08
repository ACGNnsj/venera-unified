import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:venera_unified/foundation/cache_manager.dart';
import 'package:venera_unified/foundation/comic_cover.dart';
import 'package:venera_unified/foundation/cover_cache_record.dart';
import 'package:venera_unified/network/images.dart';

void main() {
  test('thumbnail request key ignores header order and casing', () {
    final a = ImageDownloader.thumbnailRequestKey('https://x/cover', 'GET', {
      'X-Token': 'abc',
      'Accept': 'image/webp',
    });
    final b = ImageDownloader.thumbnailRequestKey('https://x/cover', 'get', {
      'accept': 'image/webp',
      'x-token': 'abc',
    });
    expect(a, b);
    expect(
      ImageDownloader.thumbnailRequestKey('https://x/other', 'GET', {
        'X-Token': 'abc',
        'Accept': 'image/webp',
      }),
      isNot(a),
    );
  });

  test('list url is part of cover identity', () {
    final list = ComicCoverIdentity('src', '1', listUrl: 'https://x/list');
    final detail = ComicCoverIdentity('src', '1');
    expect(list, isNot(detail));
    expect(ComicCoverIdentity('src', '1', listUrl: 'https://x/list'), list);
    expect(list.storageKey, isNot(detail.storageKey));
  });

  test('validators survive a json round trip', () {
    const validators = ThumbnailValidators(
      requestKey: 'key',
      etag: '"v2"',
      lastModified: 'Mon, 01 Jan 2026 00:00:00 GMT',
    );
    expect(ThumbnailValidators.fromJson(validators.toJson()), validators);
  });

  group('validated cover cache', () {
    late Directory directory;
    late CacheManager cache;

    setUp(() {
      directory = Directory.systemTemp.createTempSync('comic-cover-test');
      cache = CacheManager.open(
        dataPath: directory.path,
        cacheRoot: directory.path,
        openDatabase: (_) => sqlite3.openInMemory(),
      );
    });

    tearDown(() async {
      await cache.dispose();
      directory.deleteSync(recursive: true);
    });

    test('stores and reads the last validated version', () async {
      final record = CoverCacheRecord(
        url: 'https://x/cover',
        cacheKey: 'cover:key:v1',
        checkedAt: DateTime(2026, 1, 2),
        validators: const ThumbnailValidators(requestKey: 'key', etag: 'e'),
      );
      await cache.writeCoverRecord('identity', record);
      final loaded = await cache.readCoverRecord('identity');
      expect(loaded?.url, record.url);
      expect(loaded?.cacheKey, record.cacheKey);
      expect(loaded?.checkedAt, record.checkedAt);
      expect(loaded?.validators, record.validators);
    });

    test('list cover reuse skips metadata and stores a version', () async {
      var metadataCalls = 0;
      final bytes = Uint8List.fromList([1, 2, 3, 4]);
      final manager = ComicCoverManager(
        cache: cache,
        loadMetadata: (identity, scope) async {
          metadataCalls++;
          return const ComicCoverMetadata(url: 'https://x/detail');
        },
        loadImage: (url, identity, scope, previous, cachedBytes, force) async {
          expect(url, 'https://x/list');
          expect(cachedBytes, isNull);
          return ThumbnailRefreshResult(
            bytes: bytes,
            validators: const ThumbnailValidators(requestKey: 'key'),
          );
        },
        validateImage: (candidate) async {
          expect(candidate, bytes);
        },
        now: () => DateTime(2026),
      );
      final identity = ComicCoverIdentity(
        'src',
        '1',
        listUrl: 'https://x/list',
      );
      await manager.refresh(identity, 'https://x/list');
      expect(metadataCalls, 0);
      final snapshot = manager.snapshotFor(identity);
      expect(snapshot?.url, 'https://x/list');
      expect(snapshot?.cacheKey, startsWith('cover:'));
      final record = await cache.readCoverRecord(identity.storageKey);
      expect(record?.cacheKey, snapshot?.cacheKey);
      await manager.dispose();
    });
  });
}

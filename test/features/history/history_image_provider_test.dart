import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/painting.dart' show ImageChunkEvent;
import 'package:flutter_test/flutter_test.dart';
import 'package:venera_unified/app_runtime/local_comic_image_reader.dart';
import 'package:venera_unified/features/comic_source/comic_source_api.dart';
import 'package:venera_unified/features/history/history_image_provider.dart';
import 'package:venera_unified/features/history/local_image_reader.dart';
import 'package:venera_unified/features/local_comics/local.dart';
import 'package:venera_unified/foundation/app.dart';
import 'package:venera_unified/foundation/comic_type.dart';
import 'package:venera_unified/foundation/history_model.dart';
import 'package:venera_unified/foundation/res.dart';
import 'package:venera_unified/network/images.dart';

const _remoteKey = 'history_provider_test';
final _remoteType = ComicType.fromKey(_remoteKey);

History _history({
  ComicType type = ComicType.local,
  String id = 'book',
  String cover = 'cover.jpg',
}) => History(
  type: type,
  time: DateTime(2026),
  title: 'Book',
  subtitle: '',
  cover: cover,
  ep: 1,
  page: 1,
  id: id,
  readEpisode: {},
  maxPage: 1,
  readDurationMs: 0,
);

class _RecordingHistoryProvider extends HistoryImageProvider {
  _RecordingHistoryProvider(super.history);

  final thumbnailRequests = <(String, String?, String)>[];

  @override
  Stream<ImageDownloadProgress> loadThumbnail(
    String url,
    String? sourceKey,
    String id,
  ) {
    thumbnailRequests.add((url, sourceKey, id));
    return Stream.value(
      ImageDownloadProgress(
        currentBytes: 1,
        totalBytes: 1,
        imageBytes: Uint8List.fromList([9]),
      ),
    );
  }
}

ComicSource _remoteSource() => ComicSource(
  'Test',
  _remoteKey,
  null,
  null,
  null,
  null,
  const [],
  null,
  null,
  (id) async => Res(
    ComicDetails.fromJson({
      'title': 'Refreshed Book',
      'cover': 'https://example.invalid/refreshed.jpg',
      'tags': <String, List<String>>{},
      'chapters': <String, dynamic>{},
      'sourceKey': _remoteKey,
      'comicId': id,
    }),
  ),
  null,
  null,
  null,
  null,
  '',
  '',
  '1.0.0',
  null,
  null,
  null,
  null,
  null,
  null,
  null,
  null,
  null,
  null,
  null,
  null,
  false,
  false,
  null,
  null,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temporary;
  late LocalManager manager;
  late String previousDataPath, previousCachePath;

  setUpAll(() {
    App.dataPath = Directory.systemTemp.path;
    App.cachePath = Directory.systemTemp.path;
  });

  setUp(() async {
    previousDataPath = App.dataPath;
    previousCachePath = App.cachePath;
    temporary = Directory.systemTemp.createTempSync('history-cover-');
    App.dataPath = temporary.path;
    App.cachePath = temporary.path;
    LocalManager.current?.dispose();
    LocalManager(initializeSources: () async {});
    manager = LocalManager();
    await manager.init();
  });

  tearDown(() {
    configureLocalImageReader(null);
    LocalManager.current?.dispose();
    App.dataPath = previousDataPath;
    App.cachePath = previousCachePath;
    temporary.deleteSync(recursive: true);
  });

  Future<void> addComic() async {
    final directory = Directory('${manager.path}/book')
      ..createSync(recursive: true);
    File('${directory.path}/cover.jpg').writeAsBytesSync([7, 8]);
    await manager.add(
      LocalComic(
        id: 'book',
        title: 'Book',
        subtitle: '',
        tags: const [],
        directory: 'book',
        chapters: null,
        cover: 'cover.jpg',
        comicType: ComicType.local,
        downloadedChapters: const [],
        createdAt: DateTime(2026),
      ),
    );
  }

  Future<Uint8List> load(HistoryImageProvider provider) {
    final events = StreamController<ImageChunkEvent>();
    return provider.load(events, () {});
  }

  test(
    'managed reader resolves a stored cover without touching the network',
    () async {
      await addComic();
      configureLocalImageReader(createManagedLocalImageReader());
      final provider = _RecordingHistoryProvider(_history());
      expect(await load(provider), [7, 8]);
      expect(provider.thumbnailRequests, isEmpty);
    },
  );

  test('unregistered reader falls back to the thumbnail network', () async {
    await addComic();
    configureLocalImageReader(null);
    final provider = _RecordingHistoryProvider(_history());
    expect(await load(provider), [9]);
    expect(provider.thumbnailRequests, [('cover.jpg', 'local', 'book')]);
  });

  test(
    'managed reader miss refreshes metadata and falls back to the thumbnail network',
    () async {
      configureLocalImageReader(createManagedLocalImageReader());
      ComicSourceManager().add(_remoteSource());
      addTearDown(() => ComicSourceManager().remove(_remoteKey));
      final history = _history(
        type: _remoteType,
        id: 'remote-book',
        cover: 'relative-cover.jpg',
      );
      final provider = _RecordingHistoryProvider(history);
      expect(await load(provider), [9]);
      expect(provider.thumbnailRequests, [
        ('https://example.invalid/refreshed.jpg', _remoteKey, 'remote-book'),
      ]);
      expect(history.cover, 'relative-cover.jpg');
    },
  );
}

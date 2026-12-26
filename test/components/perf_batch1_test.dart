import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera_unified/foundation/app.dart';
import 'package:venera_unified/components/effects.dart';
import 'package:venera_unified/components/image.dart';
import 'package:venera_unified/features/history/image_favorites_models.dart';
import 'package:venera_unified/features/image_favorites/image_favorites_item.dart';
import 'package:venera_unified/features/reader/comic_image.dart';

// 1x1 transparent PNG.
const _png = <int>[
  0x89,
  0x50,
  0x4e,
  0x47,
  0x0d,
  0x0a,
  0x1a,
  0x0a,
  0x00,
  0x00,
  0x00,
  0x0d,
  0x49,
  0x48,
  0x44,
  0x52,
  0x00,
  0x00,
  0x00,
  0x01,
  0x00,
  0x00,
  0x00,
  0x01,
  0x08,
  0x06,
  0x00,
  0x00,
  0x00,
  0x1f,
  0x15,
  0xc4,
  0x89,
  0x00,
  0x00,
  0x00,
  0x0a,
  0x49,
  0x44,
  0x41,
  0x54,
  0x78,
  0x9c,
  0x63,
  0x00,
  0x01,
  0x00,
  0x00,
  0x05,
  0x00,
  0x01,
  0x0d,
  0x0a,
  0x2d,
  0xb4,
  0x00,
  0x00,
  0x00,
  0x00,
  0x49,
  0x45,
  0x4e,
  0x44,
  0xae,
  0x42,
  0x60,
  0x82,
];

class _ChunkCompleter extends ImageStreamCompleter {
  final List<void Function(ImageChunkEvent)?> chunkListeners = [];

  @override
  void addListener(ImageStreamListener listener) {
    chunkListeners.add(listener.onChunk);
    super.addListener(listener);
  }

  void emitChunks(int count) {
    for (var i = 0; i < count; i++) {
      reportImageChunkEvent(
        ImageChunkEvent(
          cumulativeBytesLoaded: i + 1,
          expectedTotalBytes: count,
        ),
      );
    }
  }
}

class _StreamProvider extends ImageProvider<_StreamProvider> {
  const _StreamProvider(this.completer);

  final _ChunkCompleter completer;

  @override
  Future<_StreamProvider> obtainKey(ImageConfiguration configuration) async =>
      this;

  @override
  ImageStreamCompleter loadImage(
    _StreamProvider key,
    ImageDecoderCallback decode,
  ) => completer;
}

class _FrameCompleter extends ImageStreamCompleter {
  _FrameCompleter(ImageInfo info) {
    setImage(info);
  }
}

class _FrameProvider extends ImageProvider<_FrameProvider> {
  _FrameProvider(this.image);

  final ui.Image image;

  @override
  Future<_FrameProvider> obtainKey(ImageConfiguration configuration) async =>
      this;

  @override
  ImageStreamCompleter loadImage(
    _FrameProvider key,
    ImageDecoderCallback decode,
  ) => _FrameCompleter(ImageInfo(image: image.clone()));
}

void _setViewport(WidgetTester tester, {double dpr = 1.0}) {
  tester.view.physicalSize = Size(360 * dpr, 640 * dpr);
  tester.view.devicePixelRatio = dpr;
  addTearDown(tester.view.reset);
  addTearDown(() => tester.view.physicalSize = const Size(800, 600));
}

void main() {
  group('Perf Batch 1 image and render optimizations', () {
    testWidgets('BlurEffect skips BackdropFilter when blur is zero', (
      tester,
    ) async {
      await tester.pumpWidget(
        const MaterialApp(home: BlurEffect(blur: 0, child: SizedBox())),
      );
      expect(find.byType(BackdropFilter), findsNothing);
      expect(find.byType(ClipRRect), findsOneWidget);

      await tester.pumpWidget(
        MaterialApp(
          home: BlurEffect(
            blur: 0,
            borderRadius: BorderRadius.circular(8),
            child: const SizedBox(),
          ),
        ),
      );
      expect(find.byType(BackdropFilter), findsNothing);
      expect(find.byType(ClipRRect), findsOneWidget);

      await tester.pumpWidget(
        const MaterialApp(home: BlurEffect(blur: 15, child: SizedBox())),
      );
      expect(find.byType(BackdropFilter), findsOneWidget);
    });

    testWidgets('AnimatedImage does not subscribe to progress chunks', (
      tester,
    ) async {
      final completer = _ChunkCompleter();
      await tester.pumpWidget(
        MaterialApp(
          home: AnimatedImage(
            image: _StreamProvider(completer),
            width: 96,
            height: 128,
          ),
        ),
      );
      expect(completer.chunkListeners, isNotEmpty);
      expect(
        completer.chunkListeners.every((listener) => listener == null),
        isTrue,
      );
      completer.emitChunks(10);
      await tester.pump();
      expect(tester.takeException(), isNull);
      AnimatedImage.clear();
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('image favorites item decodes at grid cacheWidth', (
      tester,
    ) async {
      final cacheDir = Directory.systemTemp.createTempSync('perf_batch1_');
      App.cachePath = cacheDir.path;
      addTearDown(() => cacheDir.deleteSync(recursive: true));
      _setViewport(tester, dpr: 3.0);
      final favorite = ImageFavorite(
        1,
        'image-key',
        false,
        'eid',
        'comic-id',
        0,
        'source',
        'Chapter 1',
      );
      final comic = ImageFavoritesComic(
        'comic-id',
        [
          ImageFavoritesEp('eid', 0, [favorite], 'Chapter 1', 1),
        ],
        'Title',
        'source',
        const [],
        const [],
        DateTime(2026),
        '',
        const {},
        '',
        1,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ImageFavoritesItem(
              imageFavoritesComic: comic,
              selectedImageFavorites: const {},
              addSelected: (_) {},
              multiSelectMode: false,
            ),
          ),
        ),
      );
      final animated = tester.widget<AnimatedImage>(find.byType(AnimatedImage));
      expect(animated.image, isA<ResizeImage>());
      expect((animated.image as ResizeImage).width, 288);
      expect(
        coverCacheWidth(logicalWidth: 144 * 0.72, devicePixelRatio: 3.0),
        312,
      );
      // Dispose the item (cancels the network load attempt) and drain the
      // full 2s/4s/8s retry chain so no FakeAsync timer outlives the test.
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 20));
    });

    testWidgets('ComicImage static caches are bounded', (tester) async {
      ComicImageState.clear();
      final image = await tester.runAsync(() async {
        final codec = await ui.instantiateImageCodec(Uint8List.fromList(_png));
        final frame = await codec.getNextFrame();
        return frame.image;
      });
      expect(image, isNotNull);
      final providers = [for (var i = 0; i < 2060; i++) _FrameProvider(image!)];
      await tester.pumpWidget(
        MaterialApp(
          home: Wrap(
            children: [
              for (final provider in providers) ComicImage(image: provider),
            ],
          ),
        ),
      );
      await tester.pump();
      final stats = ComicImageState.cacheStats;
      expect(stats.$1, lessThanOrEqualTo(2048));
      expect(stats.$2, lessThanOrEqualTo(2048));
      expect(stats.$1, greaterThan(0));
      await tester.pumpWidget(const SizedBox());
      ComicImageState.clear();
      image!.dispose();
    });
  });
}

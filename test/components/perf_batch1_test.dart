import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera_unified/components/effects.dart';
import 'package:venera_unified/components/image.dart';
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

class _ErrorProvider extends ImageProvider<_ErrorProvider> {
  const _ErrorProvider();

  @override
  Future<_ErrorProvider> obtainKey(ImageConfiguration configuration) async =>
      this;

  @override
  ImageStreamCompleter loadImage(
    _ErrorProvider key,
    ImageDecoderCallback decode,
  ) {
    throw Exception('boom');
  }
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

void main() {
  group('Perf Batch 1 image and render optimizations', () {
    testWidgets('BlurEffect disables filter when blur is zero', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(home: BlurEffect(blur: 0, child: SizedBox())),
      );
      expect(find.byType(ClipRRect), findsOneWidget);
      expect(
        tester.widget<BackdropFilter>(find.byType(BackdropFilter)).enabled,
        isFalse,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: BlurEffect(
            blur: 0,
            borderRadius: BorderRadius.circular(8),
            child: const SizedBox(),
          ),
        ),
      );
      expect(find.byType(ClipRRect), findsOneWidget);
      expect(
        tester.widget<BackdropFilter>(find.byType(BackdropFilter)).enabled,
        isFalse,
      );

      await tester.pumpWidget(
        const MaterialApp(home: BlurEffect(blur: 15, child: SizedBox())),
      );
      expect(
        tester.widget<BackdropFilter>(find.byType(BackdropFilter)).enabled,
        isTrue,
      );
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

    testWidgets('AnimatedImage clears previous error when switching sources', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: AnimatedImage(
            image: const _ErrorProvider(),
            width: 96,
            height: 128,
          ),
        ),
      );
      await tester.pump();
      expect(find.byIcon(Icons.error), findsOneWidget);

      await tester.pumpWidget(
        MaterialApp(
          home: AnimatedImage(
            image: _StreamProvider(_ChunkCompleter()),
            width: 96,
            height: 128,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.error), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('ComicImage static caches are bounded and evict oldest', (
      tester,
    ) async {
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
      final caches = ComicImageState.debugCaches;
      expect(caches.$1.length, lessThanOrEqualTo(2048));
      expect(caches.$2.length, lessThanOrEqualTo(2048));
      expect(caches.$1.length, greaterThan(0));
      expect(caches.$1.containsKey(providers.first.hashCode), isFalse);
      expect(caches.$1.containsKey(providers.last.hashCode), isTrue);
      final cached = caches.$1.length;
      expect(
        () => caches.$1[providers.last.hashCode] = Size.zero,
        throwsUnsupportedError,
      );
      expect(
        () => caches.$2.add(providers.last.hashCode),
        throwsUnsupportedError,
      );
      expect(caches.$1.length, cached);
      await tester.pumpWidget(const SizedBox());
      ComicImageState.clear();
      image!.dispose();
    });
  });
}

import 'dart:async';
import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera_unified/foundation/file_type.dart';
import 'package:venera_unified/foundation/image_provider/android_avif.dart';
import 'package:venera_unified/foundation/image_provider/base_image_provider.dart';

Uint8List _minimalAvifHeader() => Uint8List.fromList([
  0x00, 0x00, 0x00, 0x14, // box size = 20
  0x66, 0x74, 0x79, 0x70, // 'ftyp'
  0x61, 0x76, 0x69, 0x66, // major brand 'avif'
  0x00, 0x00, 0x00, 0x00, // minor version
  0x6d, 0x69, 0x66, 0x31, // compatible brand 'mif1'
]);

Uint8List _minimalPng() => base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
);

class _MemoryTestImageProvider
    extends BaseImageProvider<_MemoryTestImageProvider> {
  const _MemoryTestImageProvider(this.key, this.bytes, {this.targetSize});

  @override
  final String key;

  final Uint8List bytes;

  final ui.TargetImageSize? targetSize;

  @override
  ui.TargetImageSize targetSizeForImage(int width, int height) =>
      targetSize ?? super.targetSizeForImage(width, height);

  @override
  Future<Uint8List> load(
    StreamController<ImageChunkEvent> chunkEvents,
    void Function() checkStop,
  ) async => bytes;

  @override
  Future<_MemoryTestImageProvider> obtainKey(
    ImageConfiguration configuration,
  ) => SynchronousFuture(this);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    androidAvifDecoderForTesting = null;
  });

  test('isAvifImage detects AVIF headers and rejects PNG', () {
    expect(isAvifImage(_minimalAvifHeader()), isTrue);
    expect(isAvifImage(_minimalPng()), isFalse);
  });

  test('premultiplyRgba premultiplies translucent pixels in place', () {
    final pixels = Uint8List.fromList([
      255, 100, 50, 255, // opaque
      255, 128, 64, 128, // semi-transparent
      200, 150, 100, 0, // fully transparent
    ]);
    premultiplyRgba(pixels);
    expect(pixels.sublist(0, 4), [255, 100, 50, 255]);
    expect(pixels.sublist(4, 8), [128, 64, 32, 128]);
    expect(pixels.sublist(8, 12), [0, 0, 0, 0]);
  });

  test(
    'Android AVIF decodes off-UI-thread and bypasses blocking engine decoder',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      final straightRgba = Uint8List.fromList([
        for (var i = 0; i < 4 * 2; i++) ...[255, 0, 0, 128],
      ]);
      androidAvifDecoderForTesting = (bytes, {required headerOnly}) {
        expect(headerOnly, isFalse);
        return (width: 4, height: 2, pixels: straightRgba);
      };

      var engineCalls = 0;
      Future<ui.Codec> decode(
        ui.ImmutableBuffer buffer, {
        ui.TargetImageSizeCallback? getTargetSize,
      }) {
        engineCalls++;
        return ui.instantiateImageCodecWithSize(
          buffer,
          getTargetSize: getTargetSize,
        );
      }

      final provider = _MemoryTestImageProvider(
        'android-avif',
        _minimalAvifHeader(),
        targetSize: const ui.TargetImageSize(width: 2, height: 1),
      );
      final completer = provider.loadImage(provider, decode);
      final ready = Completer<ImageInfo>();
      final listener = ImageStreamListener(
        (info, _) {
          if (!ready.isCompleted) ready.complete(info);
        },
        onError: (error, stack) {
          if (!ready.isCompleted) ready.completeError(error, stack);
        },
      );
      completer.addListener(listener);
      try {
        final info = await ready.future;
        try {
          expect(engineCalls, 0);
          expect((info.image.width, info.image.height), (2, 1));
          expect(
            (completer as OriginalImageSize).originalImageSize,
            const ui.Size(4, 2),
          );
          final rgba = (await info.image.toByteData())!;
          expect(rgba.getUint8(0), closeTo(128, 3));
          expect(rgba.getUint8(3), closeTo(128, 2));
        } finally {
          info.dispose();
        }
      } finally {
        completer.removeListener(listener);
      }

      // Non-AVIF images on Android still use Flutter's engine decoder.
      final pngCodec = await decodeAndroidAvifOffUiThread(
        _minimalPng(),
        getTargetSize: (w, h) => const ui.TargetImageSize(),
        isCancelled: () => false,
      );
      expect(pngCodec, isNull);
    },
  );

  test(
    'non-Android and unsupported Android AVIF fall back to engine decoder',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      androidAvifDecoderForTesting = (bytes, {required headerOnly}) =>
          throw StateError('Should not run Android decoder on Windows');

      expect(
        await decodeAndroidAvifOffUiThread(
          _minimalAvifHeader(),
          getTargetSize: (w, h) => const ui.TargetImageSize(),
          isCancelled: () => false,
        ),
        isNull,
      );

      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      androidAvifDecoderForTesting = (bytes, {required headerOnly}) => null;

      expect(
        await decodeAndroidAvifOffUiThread(
          _minimalAvifHeader(),
          getTargetSize: (w, h) => const ui.TargetImageSize(),
          isCancelled: () => false,
        ),
        isNull,
      );
    },
  );
}

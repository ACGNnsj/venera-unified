import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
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

Uint8List _minimalAnimatedAvisHeader() => Uint8List.fromList([
  0x00, 0x00, 0x00, 0x18, // box size = 24
  0x66, 0x74, 0x79, 0x70, // 'ftyp'
  0x61, 0x76, 0x69, 0x73, // major brand 'avis'
  0x00, 0x00, 0x00, 0x00, // minor version
  0x61, 0x76, 0x69, 0x66, // compatible brand 'avif'
  0x6d, 0x69, 0x66, 0x31, // compatible brand 'mif1'
]);

Uint8List _minimalPng() => base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
);

// Top-level worker stub executed inside Isolate.run. Verifies it runs off the
// UI isolate and respects forwarded decode bounds while preserving original
// encoded dimensions.
AndroidAvifPixels? _workerDownscaleStub(
  Uint8List bytes, {
  bool enableResize = false,
  int? maxWidth,
  int? maxHeight,
  int? pixelBudget,
}) {
  if (Isolate.current.debugName == 'main') {
    throw StateError('Android AVIF decode must run off the main isolate');
  }
  const sourceWidth = 8000;
  const sourceHeight = 4000;
  final target = computeAndroidAvifDecodeSize(
    sourceWidth,
    sourceHeight,
    enableResize: enableResize,
    maxWidth: maxWidth,
    maxHeight: maxHeight,
    pixelBudget: pixelBudget,
  );
  if (pixelBudget != 8) {
    throw StateError('Expected pixelBudget=8, got $pixelBudget');
  }
  final pixels = Uint8List.fromList([
    for (var i = 0; i < target.width * target.height; i++) ...[128, 0, 0, 128],
  ]);
  return (
    width: target.width,
    height: target.height,
    originalWidth: sourceWidth,
    originalHeight: sourceHeight,
    pixels: pixels,
  );
}

AndroidAvifPixels? _workerReturnNullStub(
  Uint8List bytes, {
  bool enableResize = false,
  int? maxWidth,
  int? maxHeight,
  int? pixelBudget,
}) => null;

AndroidAvifPixels? _workerShouldNotRunStub(
  Uint8List bytes, {
  bool enableResize = false,
  int? maxWidth,
  int? maxHeight,
  int? pixelBudget,
}) => throw StateError('Android AVIF worker should not run');

class _MemoryTestImageProvider
    extends BaseImageProvider<_MemoryTestImageProvider> {
  const _MemoryTestImageProvider(this.key, this.bytes, {this.pixelBudgetLimit});

  @override
  final String key;

  final Uint8List bytes;

  final int? pixelBudgetLimit;

  @override
  int? get decodePixelBudgetLimit => pixelBudgetLimit;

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

  test('isStillAvifImage accepts still AVIF and rejects animated AVIS/PNG', () {
    expect(isAvifImage(_minimalAvifHeader()), isTrue);
    expect(isStillAvifImage(_minimalAvifHeader()), isTrue);
    expect(isAvifImage(_minimalAnimatedAvisHeader()), isTrue);
    expect(isStillAvifImage(_minimalAnimatedAvisHeader()), isFalse);
    expect(isStillAvifImage(_minimalPng()), isFalse);
  });

  test(
    'computeAndroidAvifDecodeSize enforces TV budget, regular resize, max bounds, and 32MP cap',
    () {
      // TV low-memory pixelBudget takes precedence and caps before allocation.
      final budgeted = computeAndroidAvifDecodeSize(
        4096,
        6144,
        enableResize: true,
        pixelBudget: 1920 * 1080,
      );
      expect(budgeted.width * budgeted.height, lessThanOrEqualTo(1920 * 1080));

      // Regular reader resize limits standard aspect pages to ~3.7MP and
      // extreme-aspect strips to an 8192px longest edge.
      final regularPage = computeAndroidAvifDecodeSize(
        4096,
        6144,
        enableResize: true,
      );
      expect(
        regularPage.width * regularPage.height,
        lessThanOrEqualTo(2560 * 1440 + 4000),
      );
      final extremeStrip = computeAndroidAvifDecodeSize(
        1000,
        16384,
        enableResize: true,
      );
      expect(extremeStrip, (width: 500, height: 8192));

      // Provider maxWidth/maxHeight bounds preserve aspect ratio.
      final bounded = computeAndroidAvifDecodeSize(
        2000,
        1000,
        maxWidth: 500,
        maxHeight: 500,
      );
      expect(bounded, (width: 500, height: 250));

      // Oversized strips without explicit bounds still respect 32MP ceiling.
      final capped = computeAndroidAvifDecodeSize(8192, 8192);
      expect(
        capped.width * capped.height,
        lessThanOrEqualTo(maxAndroidAvifPixels),
      );
    },
  );

  test(
    'Android AVIF runs in worker isolate, applies budget, preserves originalImageSize, and bypasses engine decoder',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      androidAvifDecoderForTesting = _workerDownscaleStub;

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
        pixelBudgetLimit: 8,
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
          expect((info.image.width, info.image.height), (4, 2));
          expect(
            (completer as OriginalImageSize).originalImageSize,
            const ui.Size(8000, 4000),
          );
          final rgba = (await info.image.toByteData())!;
          expect(rgba.getUint8(0), 128);
          expect(rgba.getUint8(3), 128);
        } finally {
          info.dispose();
        }
      } finally {
        completer.removeListener(listener);
      }
    },
  );

  test(
    'animated AVIS, non-AVIF, non-Android, and unsupported profiles fall back to engine decoder',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      androidAvifDecoderForTesting = _workerShouldNotRunStub;

      expect(
        await decodeAndroidAvifOffUiThread(
          _minimalAnimatedAvisHeader(),
          getTargetSize: (w, h) => const ui.TargetImageSize(),
          isCancelled: () => false,
        ),
        isNull,
      );
      expect(
        await decodeAndroidAvifOffUiThread(
          _minimalPng(),
          getTargetSize: (w, h) => const ui.TargetImageSize(),
          isCancelled: () => false,
        ),
        isNull,
      );

      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      expect(
        await decodeAndroidAvifOffUiThread(
          _minimalAvifHeader(),
          getTargetSize: (w, h) => const ui.TargetImageSize(),
          isCancelled: () => false,
        ),
        isNull,
      );

      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      androidAvifDecoderForTesting = _workerReturnNullStub;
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

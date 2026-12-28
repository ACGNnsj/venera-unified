import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, visibleForTesting;
import 'package:venera_unified/foundation/file_type.dart';
import 'package:venera_unified/foundation/tv_reader_policy.dart';

typedef AndroidAvifPixels = ({
  int width,
  int height,
  int originalWidth,
  int originalHeight,
  Uint8List pixels,
});

typedef AndroidAvifDecodeCallback =
    AndroidAvifPixels? Function(
      Uint8List bytes, {
      bool enableResize,
      int? maxWidth,
      int? maxHeight,
      int? pixelBudget,
    });

const maxAndroidAvifPixels = 32 * 1024 * 1024;
const _regularMaxImagePixels = 2560 * 1440;
const _regularMaxSingleEdge = 8192;

/// Test seam for overriding Android native AVIF decoding inside [Isolate.run].
/// Must be a top-level or static function so it can cross isolate boundaries.
@visibleForTesting
AndroidAvifDecodeCallback? androidAvifDecoderForTesting;

/// Computes the native decode target size before allocating RGBA pixels.
@visibleForTesting
({int width, int height}) computeAndroidAvifDecodeSize(
  int width,
  int height, {
  bool enableResize = false,
  int? maxWidth,
  int? maxHeight,
  int? pixelBudget,
}) {
  if (width <= 0 || height <= 0) return (width: width, height: height);
  var targetWidth = width;
  var targetHeight = height;
  if (pixelBudget != null && pixelBudget > 0) {
    final sized = TvReaderPolicy.decodeSize(
      targetWidth,
      targetHeight,
      pixelBudget: pixelBudget,
    );
    targetWidth = sized.width;
    targetHeight = sized.height;
  } else {
    if (enableResize) {
      final imageRatio = targetWidth / targetHeight;
      if (imageRatio > 2 || imageRatio < 0.5) {
        final longest = math.max(targetWidth, targetHeight);
        if (longest > _regularMaxSingleEdge) {
          final ratio = _regularMaxSingleEdge / longest;
          targetWidth = math.max(1, (targetWidth * ratio).round());
          targetHeight = math.max(1, (targetHeight * ratio).round());
        }
      } else if (targetWidth * targetHeight > _regularMaxImagePixels) {
        final ratio = math.sqrt(
          _regularMaxImagePixels / (targetWidth * targetHeight),
        );
        targetWidth = math.max(1, (targetWidth * ratio).round());
        targetHeight = math.max(1, (targetHeight * ratio).round());
      }
    }
    if (maxWidth != null || maxHeight != null) {
      var scale = 1.0;
      if (maxWidth != null && maxWidth > 0 && targetWidth > maxWidth) {
        scale = math.min(scale, maxWidth / targetWidth);
      }
      if (maxHeight != null && maxHeight > 0 && targetHeight > maxHeight) {
        scale = math.min(scale, maxHeight / targetHeight);
      }
      if (scale < 1.0) {
        targetWidth = math.max(1, (targetWidth * scale).round());
        targetHeight = math.max(1, (targetHeight * scale).round());
      }
    }
  }
  if (targetWidth * targetHeight > maxAndroidAvifPixels) {
    final scale = math.sqrt(
      maxAndroidAvifPixels / (targetWidth * targetHeight),
    );
    targetWidth = math.max(1, (targetWidth * scale).floor());
    targetHeight = math.max(1, (targetHeight * scale).floor());
  }
  return (width: targetWidth, height: targetHeight);
}

/// Worker isolate only. Even opening the Android decoder can block on a codec.
/// Older Android versions, animated AVIFs, and unsupported AVIF profiles fall
/// back to Flutter's default decoder.
AndroidAvifPixels? decodeAndroidAvif(
  Uint8List bytes, {
  bool enableResize = false,
  int? maxWidth,
  int? maxHeight,
  int? pixelBudget,
}) {
  if (!Platform.isAndroid) return null;
  DynamicLibrary? library;
  try {
    final lib = DynamicLibrary.open('libjnigraphics.so');
    library = lib;
    final create = lib
        .lookupFunction<
          Int32 Function(Pointer<Uint8>, Size, Pointer<Pointer<Void>>),
          int Function(Pointer<Uint8>, int, Pointer<Pointer<Void>>)
        >('AImageDecoder_createFromBuffer');
    final dispose = lib
        .lookupFunction<
          Void Function(Pointer<Void>),
          void Function(Pointer<Void>)
        >('AImageDecoder_delete');
    return using((arena) {
      final data = arena<Uint8>(bytes.length);
      data.asTypedList(bytes.length).setAll(0, bytes);
      final out = arena<Pointer<Void>>();
      if (create(data, bytes.length, out) != 0 || out.value == nullptr) {
        return null;
      }
      final decoder = out.value;
      try {
        if (lib.providesSymbol('AImageDecoder_isAnimated')) {
          final isAnimated = lib
              .lookupFunction<
                Bool Function(Pointer<Void>),
                bool Function(Pointer<Void>)
              >('AImageDecoder_isAnimated');
          if (isAnimated(decoder)) return null;
        }
        final header = lib
            .lookupFunction<
              Pointer<Void> Function(Pointer<Void>),
              Pointer<Void> Function(Pointer<Void>)
            >('AImageDecoder_getHeaderInfo')(decoder);
        int dimension(String name) =>
            lib.lookupFunction<
              Int32 Function(Pointer<Void>),
              int Function(Pointer<Void>)
            >('AImageDecoderHeaderInfo_get$name')(header);
        final originalWidth = dimension('Width');
        final originalHeight = dimension('Height');
        if (originalWidth <= 0 || originalHeight <= 0) {
          throw const FormatException('Invalid AVIF dimensions');
        }

        int set(String name, int value) =>
            lib.lookupFunction<
              Int32 Function(Pointer<Void>, Int32),
              int Function(Pointer<Void>, int)
            >('AImageDecoder_set$name')(decoder, value);
        // Request premultiplied RGBA_8888 (the NDK default) so
        // ui.ImageDescriptor.raw consumes pixels directly and
        // AImageDecoder_setTargetSize works on images with alpha.
        // AImageDecoder_setDataSpace was added in API 31.
        if (set('AndroidBitmapFormat', 1) != 0) {
          return null;
        }
        if (lib.providesSymbol('AImageDecoder_setDataSpace') &&
            set('DataSpace', 142671872) != 0) {
          return null;
        }

        final target = computeAndroidAvifDecodeSize(
          originalWidth,
          originalHeight,
          enableResize: enableResize,
          maxWidth: maxWidth,
          maxHeight: maxHeight,
          pixelBudget: pixelBudget,
        );
        final width = target.width;
        final height = target.height;
        if (width != originalWidth || height != originalHeight) {
          final resize = lib
              .lookupFunction<
                Int32 Function(Pointer<Void>, Int32, Int32),
                int Function(Pointer<Void>, int, int)
              >('AImageDecoder_setTargetSize');
          if (width * height > maxAndroidAvifPixels ||
              resize(decoder, width, height) != 0) {
            return null;
          }
        }
        final decode = lib
            .lookupFunction<
              Int32 Function(Pointer<Void>, Pointer<Uint8>, Size, Size),
              int Function(Pointer<Void>, Pointer<Uint8>, int, int)
            >('AImageDecoder_decodeImage');
        final stride = width * 4;
        final length = stride * height;
        final pixels = arena<Uint8>(length);
        if (decode(decoder, pixels, stride, length) != 0) return null;
        return (
          width: width,
          height: height,
          originalWidth: originalWidth,
          originalHeight: originalHeight,
          pixels: Uint8List.fromList(pixels.asTypedList(length)),
        );
      } finally {
        dispose(decoder);
      }
    });
  } on ArgumentError {
    // The NDK image decoder API was added in Android 11 (API 30).
    return null;
  } finally {
    library?.close();
  }
}

// Serialize full-size buffers during reader prefetch. If Android stalls,
// do not queue more native workers behind the one still in flight.
Future<void> _androidAvifQueue = Future<void>.value();
bool _nativeBusy = false;

Future<AndroidAvifPixels?> _decodeAndroidAvifQueued(
  Uint8List bytes, {
  bool enableResize = false,
  int? maxWidth,
  int? maxHeight,
  int? pixelBudget,
  required bool Function() isCancelled,
}) async {
  final previous = _androidAvifQueue;
  final finished = Completer<void>();
  _androidAvifQueue = finished.future;
  await previous;
  try {
    if (isCancelled() || _nativeBusy) return null;
    final decoder = androidAvifDecoderForTesting ?? decodeAndroidAvif;
    _nativeBusy = true;
    return await Isolate.run(
          () => decoder(
            bytes,
            enableResize: enableResize,
            maxWidth: maxWidth,
            maxHeight: maxHeight,
            pixelBudget: pixelBudget,
          ),
        )
        .whenComplete(() => _nativeBusy = false)
        .timeout(const Duration(seconds: 5), onTimeout: () => null);
  } finally {
    finished.complete();
  }
}

/// Decodes still AVIF images off the UI thread on Android using NDK AImageDecoder.
///
/// Flutter's AndroidImageGenerator blocks the UI thread while probing headers
/// on the IO thread. Returns null on non-Android platforms, non-still-AVIF
/// payloads (including animated `avis` sequences), cancellation, or unsupported
/// Android/AVIF combinations so callers can fall back to Flutter's decoder.
Future<ui.Codec?> decodeAndroidAvifOffUiThread(
  Uint8List bytes, {
  required ui.TargetImageSizeCallback getTargetSize,
  required bool Function() isCancelled,
  bool enableResize = false,
  int? maxWidth,
  int? maxHeight,
  int? pixelBudget,
}) async {
  if (defaultTargetPlatform != TargetPlatform.android ||
      !isStillAvifImage(bytes)) {
    return null;
  }
  final page = await _decodeAndroidAvifQueued(
    bytes,
    enableResize: enableResize,
    maxWidth: maxWidth,
    maxHeight: maxHeight,
    pixelBudget: pixelBudget,
    isCancelled: isCancelled,
  );
  if (page == null || isCancelled()) return null;
  if (page.width <= 0 ||
      page.height <= 0 ||
      page.originalWidth <= 0 ||
      page.originalHeight <= 0 ||
      page.pixels.length != page.width * page.height * 4) {
    throw const FormatException('Invalid AVIF dimensions');
  }
  final raw = await ui.ImmutableBuffer.fromUint8List(page.pixels);
  ui.ImageDescriptor? descriptor;
  ui.Codec? codec;
  var transferred = false;
  try {
    if (isCancelled()) return null;
    descriptor = ui.ImageDescriptor.raw(
      raw,
      width: page.width,
      height: page.height,
      pixelFormat: ui.PixelFormat.rgba8888,
    );
    // Report the encoded source dimensions so OriginalImageSize stays accurate
    // even when the native worker downscaled an oversized AVIF.
    final size = getTargetSize(page.originalWidth, page.originalHeight);
    final targetWidth = size.width != null && size.width! < page.width
        ? size.width
        : null;
    final targetHeight = size.height != null && size.height! < page.height
        ? size.height
        : null;
    codec = await descriptor.instantiateCodec(
      targetWidth: targetWidth,
      targetHeight: targetHeight,
    );
    transferred = true;
    return _RawBackedCodec(codec, descriptor, raw);
  } finally {
    if (!transferred) {
      codec?.dispose();
      descriptor?.dispose();
      raw.dispose();
    }
  }
}

class _RawBackedCodec implements ui.Codec {
  _RawBackedCodec(this._inner, this._descriptor, this._raw);

  final ui.Codec _inner;
  ui.ImageDescriptor? _descriptor;
  ui.ImmutableBuffer? _raw;
  bool _disposed = false;
  bool _inFlight = false;

  @override
  int get frameCount => _inner.frameCount;

  @override
  int get repetitionCount => _inner.repetitionCount;

  @override
  Future<ui.FrameInfo> getNextFrame() {
    _inFlight = true;
    return _inner.getNextFrame().whenComplete(() {
      _inFlight = false;
      _releaseBacking();
    });
  }

  void _releaseBacking() {
    final descriptor = _descriptor;
    final raw = _raw;
    _descriptor = null;
    _raw = null;
    try {
      descriptor?.dispose();
    } finally {
      raw?.dispose();
    }
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    try {
      _inner.dispose();
    } finally {
      if (!_inFlight) {
        _releaseBacking();
      }
    }
  }
}

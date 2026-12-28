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

typedef AndroidAvifPixels = ({int width, int height, Uint8List pixels});

const maxAndroidAvifPixels = 32 * 1024 * 1024;

/// Test seam for overriding Android native AVIF decoding on host platforms.
@visibleForTesting
AndroidAvifPixels? Function(Uint8List bytes, {required bool headerOnly})?
androidAvifDecoderForTesting;

/// Worker isolate only. Even opening the Android decoder can block on a codec.
/// Older Android versions and unsupported AVIF profiles fall back to Flutter's
/// default decoder.
AndroidAvifPixels? decodeAndroidAvif(
  Uint8List bytes, {
  required bool headerOnly,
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
        var width = dimension('Width');
        var height = dimension('Height');
        if (width <= 0 || height <= 0) {
          throw const FormatException('Invalid AVIF dimensions');
        }
        if (headerOnly) {
          return (width: width, height: height, pixels: Uint8List(0));
        }

        int set(String name, int value) =>
            lib.lookupFunction<
              Int32 Function(Pointer<Void>, Int32),
              int Function(Pointer<Void>, int)
            >('AImageDecoder_set$name')(decoder, value);
        // Request straight RGBA_8888 in ADATASPACE_SRGB, then premultiply
        // inside the worker isolate for ui.ImageDescriptor.raw.
        final straight = lib
            .lookupFunction<
              Int32 Function(Pointer<Void>, Bool),
              int Function(Pointer<Void>, bool)
            >('AImageDecoder_setUnpremultipliedRequired');
        if (set('AndroidBitmapFormat', 1) != 0 ||
            set('DataSpace', 142671872) != 0 ||
            straight(decoder, true) != 0) {
          return null;
        }
        if (width * height > maxAndroidAvifPixels) {
          final scale = math.sqrt(maxAndroidAvifPixels / (width * height));
          width = math.max(1, (width * scale).floor());
          height = math.max(1, (height * scale).floor());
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
          pixels: Uint8List.fromList(pixels.asTypedList(length)),
        );
      } finally {
        dispose(decoder);
      }
    });
  } on ArgumentError {
    // The NDK image decoder API was added in Android 11.
    return null;
  } finally {
    library?.close();
  }
}

/// Premultiplies straight RGBA pixels in place for [ui.ImageDescriptor.raw].
@visibleForTesting
void premultiplyRgba(Uint8List pixels) {
  for (var i = 0; i + 3 < pixels.length; i += 4) {
    final alpha = pixels[i + 3];
    if (alpha == 255) continue;
    for (var channel = i; channel < i + 3; channel++) {
      pixels[channel] = (pixels[channel] * alpha + 127) ~/ 255;
    }
  }
}

// Serialize full-size buffers during reader prefetch. If Android stalls,
// do not queue more native workers behind the one still in flight.
Future<void> _androidAvifQueue = Future<void>.value();
bool _nativeBusy = false;

Future<AndroidAvifPixels?> _decodeAndroidAvifQueued(
  Uint8List bytes, {
  required bool Function() isCancelled,
}) async {
  final previous = _androidAvifQueue;
  final finished = Completer<void>();
  _androidAvifQueue = finished.future;
  await previous;
  try {
    if (isCancelled() || _nativeBusy) return null;
    final override = androidAvifDecoderForTesting;
    if (override != null) {
      final decoded = override(bytes, headerOnly: false);
      if (decoded == null) return null;
      final copy = Uint8List.fromList(decoded.pixels);
      premultiplyRgba(copy);
      return (width: decoded.width, height: decoded.height, pixels: copy);
    }
    _nativeBusy = true;
    return await Isolate.run(() {
          final decoded = decodeAndroidAvif(bytes, headerOnly: false);
          if (decoded != null) premultiplyRgba(decoded.pixels);
          return decoded;
        })
        .whenComplete(() => _nativeBusy = false)
        .timeout(const Duration(seconds: 5), onTimeout: () => null);
  } finally {
    finished.complete();
  }
}

/// Decodes AVIF images off the UI thread on Android using NDK AImageDecoder.
///
/// Flutter's AndroidImageGenerator blocks the UI thread while probing headers
/// on the IO thread. Returns null on non-Android platforms, non-AVIF payloads,
/// cancellation, or unsupported Android/AVIF combinations so callers can fall
/// back to Flutter's standard decoder.
Future<ui.Codec?> decodeAndroidAvifOffUiThread(
  Uint8List bytes, {
  required ui.TargetImageSizeCallback getTargetSize,
  required bool Function() isCancelled,
}) async {
  if (defaultTargetPlatform != TargetPlatform.android || !isAvifImage(bytes)) {
    return null;
  }
  final page = await _decodeAndroidAvifQueued(bytes, isCancelled: isCancelled);
  if (page == null || isCancelled()) return null;
  if (page.width <= 0 ||
      page.height <= 0 ||
      page.pixels.length != page.width * page.height * 4) {
    throw const FormatException('Invalid AVIF dimensions');
  }
  final raw = await ui.ImmutableBuffer.fromUint8List(page.pixels);
  ui.ImageDescriptor? descriptor;
  try {
    if (isCancelled()) return null;
    descriptor = ui.ImageDescriptor.raw(
      raw,
      width: page.width,
      height: page.height,
      pixelFormat: ui.PixelFormat.rgba8888,
    );
    final size = getTargetSize(page.width, page.height);
    return await descriptor.instantiateCodec(
      targetWidth: size.width,
      targetHeight: size.height,
    );
  } finally {
    descriptor?.dispose();
    raw.dispose();
  }
}

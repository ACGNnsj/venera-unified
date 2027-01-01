import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart'; // ponytail: malloc not calloc below; buffers fully overwritten pre-read

import 'inpaint.dart';
import 'translation_types.dart';

/// Hand-written dart:ffi binding to `native/inpaint` (venera_inpaint).
///
/// Zero-intrusion: [TextInpainter] in inpaint.dart is untouched and remains
/// the fallback. Every method here throws only when the native library cannot
/// be loaded; callers should catch and use the Dart pure functions instead.
/// No new dependencies (dart:ffi + package:ffi only, no FRB, no tokio).
abstract final class InpaintNative {
  static DynamicLibrary? _lib;
  static bool _tried = false;

  static DynamicLibrary _load() {
    if (_lib != null) return _lib!;
    if (_tried) throw StateError('inpaint native library unavailable');
    _tried = true;
    final override = Platform.environment['INPAINT_NATIVE_LIB'];
    final candidates = <String>[
      if (override != null && override.isNotEmpty) override,
      if (Platform.isWindows) 'native/target/release/venera_inpaint.dll',
      if (Platform.isAndroid) 'libvenera_inpaint.so',
      if (Platform.isLinux) 'libvenera_inpaint.so',
      if (Platform.isMacOS) 'libvenera_inpaint.dylib',
      // Release bundles: Linux ships the .so in bundle/lib, macOS in
      // Frameworks; a bare soname won't resolve there, so add the
      // exe-relative absolute path (missing files just fail this candidate).
      if (Platform.isLinux)
        '${File(Platform.resolvedExecutable).parent.path}/lib/libvenera_inpaint.so',
      if (Platform.isMacOS)
        '${File(Platform.resolvedExecutable).parent.path}/../Frameworks/libvenera_inpaint.dylib',
      if (Platform.isWindows) 'venera_inpaint.dll',
    ];
    Object? lastError;
    // iOS/macOS may statically link the crate into the process.
    if (Platform.isMacOS || Platform.isIOS) {
      try {
        final process = DynamicLibrary.process();
        if (process.providesSymbol('inpaint_version')) {
          return _lib = process;
        }
      } catch (e) {
        lastError = e;
      }
    }
    for (final name in candidates) {
      try {
        return _lib = DynamicLibrary.open(name);
      } catch (e) {
        lastError = e;
      }
    }
    throw StateError('Failed to load venera_inpaint: $lastError');
  }

  /// True when the Rust library loaded (version + v2 symbol check included).
  static bool get available {
    try {
      final lib = _load();
      return version() == 1 &&
          lib.providesSymbol('inpaint_compute_mask_v2') &&
          lib.providesSymbol('inpaint_erase_v2');
    } catch (_) {
      return false;
    }
  }

  static int Function()? _versionFn;
  static int version() {
    _versionFn ??= _load().lookupFunction<Uint32 Function(), int Function()>(
      'inpaint_version',
    );
    return _versionFn!();
  }

  static int Function(
    Pointer<Uint8>,
    int,
    int,
    int,
    int,
    int,
    int,
    int,
    Pointer<Int32>,
    int,
    int,
    Pointer<Uint8>,
    Pointer<Int32>,
  )?
  _maskV2Fn;

  static int Function(
    Pointer<Uint8>,
    int,
    int,
    int,
    int,
    int,
    int,
    int,
    Pointer<Int32>,
    int,
    int,
    Pointer<Uint8>,
    Pointer<Int32>,
  )
  _lookupMaskV2() {
    return _maskV2Fn ??= _load()
        .lookupFunction<
          Int32 Function(
            Pointer<Uint8>,
            Size,
            Int32,
            Int32,
            Int32,
            Int32,
            Int32,
            Int32,
            Pointer<Int32>,
            Int32,
            Int32,
            Pointer<Uint8>,
            Pointer<Int32>,
          ),
          int Function(
            Pointer<Uint8>,
            int,
            int,
            int,
            int,
            int,
            int,
            int,
            Pointer<Int32>,
            int,
            int,
            Pointer<Uint8>,
            Pointer<Int32>,
          )
        >('inpaint_compute_mask_v2');
  }

  static void Function(
    Pointer<Uint8>,
    int,
    int,
    int,
    int,
    int,
    int,
    Pointer<Uint8>,
    int,
  )?
  _eraseV2Fn;

  static void Function(
    Pointer<Uint8>,
    int,
    int,
    int,
    int,
    int,
    int,
    Pointer<Uint8>,
    int,
  )
  _lookupEraseV2() {
    return _eraseV2Fn ??= _load()
        .lookupFunction<
          Void Function(
            Pointer<Uint8>,
            Size,
            Int32,
            Int32,
            Int32,
            Int32,
            Int32,
            Pointer<Uint8>,
            Int32,
          ),
          void Function(
            Pointer<Uint8>,
            int,
            int,
            int,
            int,
            int,
            int,
            Pointer<Uint8>,
            int,
          )
        >('inpaint_erase_v2');
  }

  static Pointer<Int32> _packRegions(List<IntRect> regions) {
    if (regions.isEmpty) return nullptr;
    final ptr = malloc<Int32>(regions.length * 4);
    final view = ptr.asTypedList(regions.length * 4);
    for (var i = 0; i < regions.length; i++) {
      final r = regions[i];
      final base = i * 4;
      view[base] = r.left;
      view[base + 1] = r.top;
      view[base + 2] = r.right;
      view[base + 3] = r.bottom;
    }
    return ptr;
  }

  static TextMask? computeMask(
    RgbaImage image,
    IntRect region, {
    bool flatFill = false,
    List<IntRect> textRegions = const [],
  }) {
    final maskFn = _lookupMaskV2();
    final w = image.width;
    final h = image.height;
    final pixPtr = malloc<Uint8>(image.pixels.length);
    final maskPtr = malloc<Uint8>(w * h);
    final outPtr = malloc<Int32>(5);
    final regionsPtr = _packRegions(textRegions);
    try {
      pixPtr.asTypedList(image.pixels.length).setAll(0, image.pixels);
      final count = maskFn(
        pixPtr,
        image.pixels.length,
        w,
        h,
        region.left,
        region.top,
        region.right,
        region.bottom,
        regionsPtr,
        textRegions.length,
        flatFill ? 1 : 0,
        maskPtr,
        outPtr,
      );
      if (count < 0) return null;
      final left = outPtr[0], top = outPtr[1];
      final rw = outPtr[2], rh = outPtr[3];
      final bg = outPtr[4] >= 0 ? outPtr[4] : null;
      final mask = Uint8List.fromList(maskPtr.asTypedList(rw * rh));
      return TextMask(left, top, rw, rh, mask, backgroundColor: bg);
    } finally {
      malloc.free(pixPtr);
      malloc.free(maskPtr);
      malloc.free(outPtr);
      if (regionsPtr != nullptr) malloc.free(regionsPtr);
    }
  }

  /// Mirrors [TextInpainter.erase]: sequential compute+erase per region over
  /// one native pixel transfer (later masks see earlier erases, exactly like
  /// the Dart loop). One copy in/out per page instead of per region.
  static RgbaImage erase(RgbaImage image, List<IntRect> regions) {
    final maskFn = _lookupMaskV2();
    final eraseFn = _lookupEraseV2();
    final w = image.width;
    final h = image.height;
    final pixPtr = malloc<Uint8>(image.pixels.length);
    final maskPtr = malloc<Uint8>(w * h);
    final outPtr = malloc<Int32>(5);
    final regionsPtr = _packRegions(regions);
    try {
      pixPtr.asTypedList(image.pixels.length).setAll(0, image.pixels);
      for (final region in regions) {
        final count = maskFn(
          pixPtr,
          image.pixels.length,
          w,
          h,
          region.left,
          region.top,
          region.right,
          region.bottom,
          regionsPtr,
          regions.length,
          0,
          maskPtr,
          outPtr,
        );
        if (count < 0) continue;
        eraseFn(
          pixPtr,
          image.pixels.length,
          w,
          outPtr[0],
          outPtr[1],
          outPtr[2],
          outPtr[3],
          maskPtr,
          outPtr[4],
        );
      }
      image.pixels.setAll(0, pixPtr.asTypedList(image.pixels.length));
    } finally {
      malloc.free(pixPtr);
      malloc.free(maskPtr);
      malloc.free(outPtr);
      if (regionsPtr != nullptr) malloc.free(regionsPtr);
    }
    return image;
  }

  static void eraseWithMask(RgbaImage image, TextMask m) {
    final eraseFn = _lookupEraseV2();
    final pixPtr = malloc<Uint8>(image.pixels.length);
    final maskPtr = malloc<Uint8>(m.mask.length);
    try {
      pixPtr.asTypedList(image.pixels.length).setAll(0, image.pixels);
      maskPtr.asTypedList(m.mask.length).setAll(0, m.mask);
      eraseFn(
        pixPtr,
        image.pixels.length,
        image.width,
        m.left,
        m.top,
        m.rw,
        m.rh,
        maskPtr,
        m.backgroundColor ?? -1,
      );
      image.pixels.setAll(0, pixPtr.asTypedList(image.pixels.length));
    } finally {
      malloc.free(pixPtr);
      malloc.free(maskPtr);
    }
  }

  static void Function(
    Pointer<Uint8>,
    int,
    int,
    int,
    int,
    int,
    int,
    Pointer<Uint8>,
  )?
  _fillFn;
  static void fill(RgbaImage image, TextMask m) {
    _fillFn ??= _load()
        .lookupFunction<
          Void Function(
            Pointer<Uint8>,
            Size,
            Int32,
            Int32,
            Int32,
            Int32,
            Int32,
            Pointer<Uint8>,
          ),
          void Function(
            Pointer<Uint8>,
            int,
            int,
            int,
            int,
            int,
            int,
            Pointer<Uint8>,
          )
        >('inpaint_fill');
    _runWindow(_fillFn!, image, m, null);
  }

  static void Function(
    Pointer<Uint8>,
    int,
    int,
    int,
    int,
    int,
    int,
    Pointer<Uint8>,
    int,
  )?
  _relaxFn;
  static void relax(RgbaImage image, TextMask m, int passes) {
    _relaxFn ??= _load()
        .lookupFunction<
          Void Function(
            Pointer<Uint8>,
            Size,
            Int32,
            Int32,
            Int32,
            Int32,
            Int32,
            Pointer<Uint8>,
            Int32,
          ),
          void Function(
            Pointer<Uint8>,
            int,
            int,
            int,
            int,
            int,
            int,
            Pointer<Uint8>,
            int,
          )
        >('inpaint_relax');
    _runWindow(_relaxFn!, image, m, passes);
  }

  static void _runWindow(
    Function fn,
    RgbaImage image,
    TextMask m,
    int? passes,
  ) {
    final pixPtr = malloc<Uint8>(image.pixels.length);
    final maskPtr = malloc<Uint8>(m.mask.length);
    try {
      pixPtr.asTypedList(image.pixels.length).setAll(0, image.pixels);
      maskPtr.asTypedList(m.mask.length).setAll(0, m.mask);
      if (passes == null) {
        (fn
            as void Function(
              Pointer<Uint8>,
              int,
              int,
              int,
              int,
              int,
              int,
              Pointer<Uint8>,
            ))(
          pixPtr,
          image.pixels.length,
          image.width,
          m.left,
          m.top,
          m.rw,
          m.rh,
          maskPtr,
        );
      } else {
        (fn
            as void Function(
              Pointer<Uint8>,
              int,
              int,
              int,
              int,
              int,
              int,
              Pointer<Uint8>,
              int,
            ))(
          pixPtr,
          image.pixels.length,
          image.width,
          m.left,
          m.top,
          m.rw,
          m.rh,
          maskPtr,
          passes,
        );
      }
      image.pixels.setAll(0, pixPtr.asTypedList(image.pixels.length));
    } finally {
      malloc.free(pixPtr);
      malloc.free(maskPtr);
    }
  }
}

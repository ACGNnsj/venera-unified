import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:venera_unified/foundation/image_translation/inpaint.dart';
import 'package:venera_unified/foundation/image_translation/translation_types.dart';

RgbaImage _solidImage(int w, int h, int r, int g, int b) {
  final pixels = Uint8List(w * h * 4);
  for (var i = 0; i < pixels.length; i += 4) {
    pixels[i] = r;
    pixels[i + 1] = g;
    pixels[i + 2] = b;
    pixels[i + 3] = 255;
  }
  return RgbaImage(w, h, pixels);
}

void _fillRect(
  RgbaImage image,
  int left,
  int top,
  int right,
  int bottom,
  int r,
  int g,
  int b,
) {
  for (var y = top; y < bottom; y++) {
    for (var x = left; x < right; x++) {
      final i = (y * image.width + x) * 4;
      image.pixels[i] = r;
      image.pixels[i + 1] = g;
      image.pixels[i + 2] = b;
    }
  }
}

void main() {
  test('equal-luminance colored ink is masked and filled with paper color', () {
    // Green paper (0, 150, 0) ~ lum 88; red ink (255, 20, 0) ~ lum 88.
    final image = _solidImage(120, 80, 0, 150, 0);
    _fillRect(image, 30, 30, 44, 46, 255, 20, 0);
    _fillRect(image, 54, 30, 68, 46, 255, 20, 0);

    final rect = const IntRect(24, 24, 76, 52);
    final mask = TextInpainter.computeMask(image, rect);
    expect(mask, isNotNull);
    expect(mask!.backgroundColor, 0x009600);

    TextInpainter.eraseWithMask(image, mask);
    final center = (36 * image.width + 36) * 4;
    expect(image.pixels[center], 0);
    expect(image.pixels[center + 1], 150);
    expect(image.pixels[center + 2], 0);
  });

  test('crossing line is protected while attached glyph is masked', () {
    final image = _solidImage(140, 80, 250, 250, 250);
    // Thin horizontal line spanning the full window.
    _fillRect(image, 0, 40, 140, 42, 15, 15, 15);
    // Thick glyph touching the line in the middle.
    _fillRect(image, 55, 26, 72, 54, 15, 15, 15);

    final mask = TextInpainter.computeMask(
      image,
      const IntRect(25, 20, 115, 60),
    );
    expect(mask, isNotNull);
    final m = mask!;
    // Line pixel away from glyph must stay protected (0).
    expect(m.mask[(40 - m.top) * m.rw + (30 - m.left)], 0);
    // Glyph pixel away from the line trace must be masked (1).
    expect(m.mask[(28 - m.top) * m.rw + (62 - m.left)], 1);
  });

  test('dense adjacent columns exclude neighbor text from sampling ring', () {
    final image = _solidImage(120, 120, 255, 255, 255);
    const col1 = IntRect(20, 20, 46, 100);
    const col2 = IntRect(50, 20, 76, 100);
    _fillRect(image, 26, 30, 40, 44, 10, 10, 10);
    _fillRect(image, 26, 56, 40, 70, 10, 10, 10);
    _fillRect(image, 56, 30, 70, 44, 10, 10, 10);
    _fillRect(image, 56, 56, 70, 70, 10, 10, 10);

    final mask = TextInpainter.computeMask(
      image,
      col1,
      textRegions: const [col1, col2],
    );
    expect(mask, isNotNull);
    expect(mask!.backgroundColor, 0xffffff);
  });

  test('periodic screentone background is reconstructed via pattern fill', () {
    final image = _solidImage(160, 120, 245, 245, 245);
    for (var y = 0; y < 120; y++) {
      for (var x = 0; x < 160; x++) {
        if ((x % 8 < 3) && (y % 8 < 3)) {
          final i = (y * 160 + x) * 4;
          image.pixels[i] = 120;
          image.pixels[i + 1] = 120;
          image.pixels[i + 2] = 120;
        }
      }
    }
    _fillRect(image, 50, 45, 70, 65, 10, 10, 10);
    _fillRect(image, 80, 45, 100, 65, 10, 10, 10);

    final mask = TextInpainter.computeMask(
      image,
      const IntRect(40, 35, 115, 75),
    );
    expect(mask, isNotNull);
    expect(mask!.backgroundColor, isNull);

    TextInpainter.eraseWithMask(image, mask);
    // Dark ink (10) should be gone from inside the erased glyph.
    final erased = (55 * image.width + 60) * 4;
    expect(image.pixels[erased], greaterThan(100));
  });
}
